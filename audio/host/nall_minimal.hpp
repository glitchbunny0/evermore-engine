#pragma once

// soe-port audio module — minimal nall compatibility shim (host layer).
//
// Mission M090: the bsnes v115 SPC700 core (processor/spc700 + sfc/smp +
// sfc/dsp SPC_DSP) is embedded here WITHOUT bsnes' Thread/Scheduler/libco
// coroutine machinery (see soe_audio.cpp for the flat-clock replacement)
// and WITHOUT dragging the full nall library in. This header supplies the
// exact nall primitives the copied core sources use, with IDENTICAL
// semantics (bit widths, wrapping, Boolean::raise/lower edge returns,
// maybe<>, serializer byte layout) so the core's arithmetic and
// serialization behavior is bit-for-bit the upstream v115 behavior.
//
// Provenance: semantics mirrored from nall/ in bsnes v115
// (~/tools/src/bsnes @ 8e80d2f8a43e34a82931e25143b279e5fbcfaedc).
// This file is new code written for soe-port (LGPL up per repo plan;
// it carries no bsnes kernel code, only the primitive-type contracts).

#include <cstddef>
#include <cstdint>
#include <cassert>
#include <cstring>
#include <cstdlib>
#include <type_traits>
#include <new>

namespace nall {

using uint = unsigned;

// ---------------------------------------------------------------- Natural<N>
template<uint Precision> struct Integer;
template<uint Precision> struct Natural {
  static_assert(Precision >= 1 && Precision <= 64);
  static inline constexpr auto bits() -> uint { return Precision; }
  using utype =
    typename std::conditional<bits() <=  8,  uint8_t,
    typename std::conditional<bits() <= 16, uint16_t,
    typename std::conditional<bits() <= 32, uint32_t,
    typename std::conditional<bits() <= 64, uint64_t,
    void>::type>::type>::type>::type;
  static inline constexpr auto mask() -> utype { return ~0ull >> 64 - Precision; }

  inline Natural() : data(0) {}
  template<uint Bits> inline Natural(Natural<Bits> value) { data = cast((typename Natural<Bits>::utype)value); }
  template<typename T> inline Natural(const T& value) { data = cast(value); }

  inline operator utype() const { return data; }

  inline auto operator++(int) { auto value = *this; data = cast(data + 1); return value; }
  inline auto operator--(int) { auto value = *this; data = cast(data - 1); return value; }

  inline auto& operator++() { data = cast(data + 1); return *this; }
  inline auto& operator--() { data = cast(data - 1); return *this; }

  template<typename T> inline auto& operator  =(const T& value) { data = cast(        value); return *this; }
  template<typename T> inline auto& operator *=(const T& value) { data = cast(data  * value); return *this; }
  template<typename T> inline auto& operator /=(const T& value) { data = cast(data  / value); return *this; }
  template<typename T> inline auto& operator %=(const T& value) { data = cast(data  % value); return *this; }
  template<typename T> inline auto& operator +=(const T& value) { data = cast(data  + value); return *this; }
  template<typename T> inline auto& operator -=(const T& value) { data = cast(data  - value); return *this; }
  template<typename T> inline auto& operator<<=(const T& value) { data = cast(data << value); return *this; }
  template<typename T> inline auto& operator>>=(const T& value) { data = cast(data >> value); return *this; }
  template<typename T> inline auto& operator &=(const T& value) { data = cast(data  & value); return *this; }
  template<typename T> inline auto& operator ^=(const T& value) { data = cast(data  ^ value); return *this; }
  template<typename T> inline auto& operator |=(const T& value) { data = cast(data  | value); return *this; }

  inline auto mask(int index) const -> utype { return data & 1 << index; }
  inline auto mask(int lo, int hi) const -> utype {
    return data & (~0ull >> 64 - (hi - lo + 1) << lo);
  }

  inline auto serialize(class serializer& s) -> void;  //defined after serializer (completeness)

private:
  inline auto cast(utype value) const -> utype { return value & mask(); }
  utype data;
};

// ------------------------------------------------------------------ Integer<N>
template<uint Precision> struct Integer {
  static_assert(Precision >= 1 && Precision <= 64);
  static inline constexpr auto bits() -> uint { return Precision; }
  using stype =
    typename std::conditional<bits() <=  8,  int8_t,
    typename std::conditional<bits() <= 16, int16_t,
    typename std::conditional<bits() <= 32, int32_t,
    typename std::conditional<bits() <= 64, int64_t,
    void>::type>::type>::type>::type;
  static inline constexpr auto mask() -> stype { return ~0ull >> 64 - Precision; }

  inline Integer() : data(0) {}
  template<uint Bits> inline Integer(Integer<Bits> value) { data = cast((typename Integer<Bits>::stype)value); }
  template<typename T> inline Integer(const T& value) { data = cast(value); }

  inline operator stype() const { return data; }

  template<typename T> inline auto& operator=(const T& value) { data = cast(value); return *this; }
  template<typename T> inline auto& operator*=(const T& value) { data = cast(data * value); return *this; }
  template<typename T> inline auto& operator+=(const T& value) { data = cast(data + value); return *this; }
  template<typename T> inline auto& operator-=(const T& value) { data = cast(data - value); return *this; }

  inline auto serialize(class serializer& s) -> void;  //defined after serializer (completeness)

private:
  inline auto cast(stype value) const -> stype {
    if constexpr(Precision == 64) return value;
    //sign-extension mirror of nall Integer::cast
    auto shift = 64 - Precision;
    return (stype)(value << shift >> shift) & mask();
  }
  stype data;
};

// -------------------------------------------------------------------- Boolean
struct Boolean {
  static inline constexpr auto bits() -> uint { return 1; }
  using btype = bool;

  inline Boolean() : data(false) {}
  template<typename T> inline Boolean(const T& value) : data(value) {}

  inline operator bool() const { return data; }
  template<typename T> inline auto& operator=(const T& value) { data = value; return *this; }

  inline auto flip() { return data ^= 1; }
  inline auto raise() { return data == 0 ? data = 1, true : false; }
  inline auto lower() { return data == 1 ? data = 0, true : false; }

  inline auto flip(bool value) { return data != value ? (data = value, true) : false; }
  inline auto raise(bool value) { return !data && value ? (data = value, true) : (data = value, false); }
  inline auto lower(bool value) { return data && !value ? (data = value, true) : (data = value, false); }

  inline auto serialize(class serializer& s) -> void;  //defined after serializer (completeness)

private:
  btype data;
};

using boolean = Boolean;

// ---------------------------------------------------------------------- maybe
struct nothing_t {};
static nothing_t nothing;

template<typename T>
struct maybe {
  inline maybe() {}
  inline maybe(nothing_t) {}
  inline maybe(const T& source) { operator=(source); }
  inline maybe(const maybe& source) { operator=(source); }
  inline ~maybe() { reset(); }

  inline auto operator=(nothing_t) -> maybe& { reset(); return *this; }
  inline auto operator=(const T& source) -> maybe& { reset(); _valid = true; new(&_value) T(source); return *this; }
  inline auto operator=(const maybe& source) -> maybe& {
    if(this == &source) return *this;
    reset();
    if(_valid = source._valid) new(&_value) T(source.get());
    return *this;
  }

  inline explicit operator bool() const { return _valid; }
  inline auto reset() -> void { if(_valid) { _value.~T(); _valid = false; } }
  inline auto data() -> T* { return _valid ? &_value : nullptr; }
  inline auto get() -> T& { assert(_valid); return _value; }
  inline auto data() const -> const T* { return ((maybe*)this)->data(); }
  inline auto get() const -> const T& { return ((maybe*)this)->get(); }
  inline auto operator->() -> T* { return data(); }
  inline auto operator->() const -> const T* { return data(); }
  inline auto operator*() -> T& { return get(); }
  inline auto operator*() const -> const T& { return get(); }
  inline auto operator()() -> T& { return get(); }
  inline auto operator()() const -> const T& { return get(); }
  inline auto operator()(const T& invalid) const -> const T& { return _valid ? get() : invalid; }

private:
  bool _valid = false;
  //T is trivially copyable in every use inside the embedded core (uint16)
  struct alignas(alignof(T)) Wrap { char bytes[sizeof(T)]; } _w;
  T& _value = *reinterpret_cast<T*>(&_w);
};

// ----------------------------------------------------------------- serializer
struct serializer;
template<typename T>
struct has_serialize {
  template<typename C> static auto test(decltype(std::declval<C>().serialize(std::declval<serializer&>()))*) -> char;
  template<typename C> static auto test(...) -> long;
  static const bool value = sizeof(test<T>(0)) == sizeof(char);
};

struct serializer {
  enum Mode : uint { Load, Save, Size };

  explicit operator bool() const { return _size; }

  auto setMode(Mode mode) -> void { _mode = mode; _size = 0; }
  auto mode() const -> Mode { return _mode; }
  auto data() const -> const uint8_t* { return _data; }
  auto size() const -> uint { return _size; }
  auto capacity() const -> uint { return _capacity; }

  template<typename T> auto real(T& value) -> serializer& {
    enum : uint { size = sizeof(T) };
    auto p = (uint8_t*)&value;
    if(_mode == Save) { for(uint n = 0; n < size; n++) _data[_size++] = p[n]; }
    else if(_mode == Load) { for(uint n = 0; n < size; n++) p[n] = _data[_size++]; }
    else { _size += size; }
    return *this;
  }

  template<typename T> auto boolean(T& value) -> serializer& {
    if(_mode == Save) { _data[_size++] = (bool)value; }
    else if(_mode == Load) { value = (bool)_data[_size++]; }
    else if(_mode == Size) { _size += 1; }
    return *this;
  }

  template<typename T> auto integer(T& value) -> serializer& {
    enum : uint { size = std::is_same<bool, T>::value ? 1 : (uint)sizeof(T) };
    if(_mode == Save) {
      T copy = value;
      for(uint n = 0; n < size; n++) { _data[_size++] = (uint8_t)copy; copy >>= 8; }
    } else if(_mode == Load) {
      value = 0;
      for(uint n = 0; n < size; n++) value |= (T)_data[_size++] << (n << 3);
    } else if(_mode == Size) {
      _size += size;
    }
    return *this;
  }

  template<typename T, int N> auto array(T (&array)[N]) -> serializer& {
    for(uint n = 0; n < N; n++) operator()(array[n]);
    return *this;
  }

  template<typename T> auto array(T* array, uint size) -> serializer& {
    for(uint n = 0; n < size; n++) operator()(array[n]);
    return *this;
  }

  //optimized specializations (little-endian host assumed, as in nall)
  auto array(uint8_t* data, uint size) -> serializer& {
    if(_mode == Save) { memcpy(_data + _size, data, size); }
    else if(_mode == Load) { memcpy(data, _data + _size, size); }
    _size += size;
    return *this;
  }
  template<int N> auto array(uint8_t (&data)[N]) -> serializer& { return array(data, (uint)N); }
  auto array(uint16_t* data, uint size) -> serializer& { return array((uint8_t*)data, size * (uint)sizeof(uint16_t)); }
  auto array(uint32_t* data, uint size) -> serializer& { return array((uint8_t*)data, size * (uint)sizeof(uint32_t)); }
  auto array(uint64_t* data, uint size) -> serializer& { return array((uint8_t*)data, size * (uint)sizeof(uint64_t)); }
  template<int N> auto array(uint16_t (&data)[N]) -> serializer& { return array(data, (uint)N); }
  template<int N> auto array(uint32_t (&data)[N]) -> serializer& { return array(data, (uint)N); }
  template<int N> auto array(uint64_t (&data)[N]) -> serializer& { return array(data, (uint)N); }

  template<typename T> auto operator()(T& value, typename std::enable_if<has_serialize<T>::value>::type* = 0) -> serializer& { value.serialize(*this); return *this; }
  template<typename T> auto operator()(T& value, typename std::enable_if<std::is_integral<T>::value>::type* = 0) -> serializer& { return integer(value); }
  template<typename T> auto operator()(T& value, typename std::enable_if<std::is_floating_point<T>::value>::type* = 0) -> serializer& { return real(value); }
  template<typename T> auto operator()(T& value, typename std::enable_if<std::is_array<T>::value>::type* = 0) -> serializer& { return array(value); }
  template<typename T> auto operator()(T& value, uint size, typename std::enable_if<std::is_pointer<T>::value>::type* = 0) -> serializer& { return array(value, size); }

  serializer() = default;
  explicit serializer(uint capacity) {
    _mode = Save;
    _data = new uint8_t[capacity]();
    _size = 0;
    _capacity = capacity;
  }
  serializer(const uint8_t* data, uint capacity) {
    _mode = Load;
    _data = new uint8_t[capacity];
    _size = 0;
    _capacity = capacity;
    memcpy(_data, data, capacity);
  }
  serializer(const serializer& s) { operator=(s); }
  serializer(serializer&& s) { operator=(s); }
  auto operator=(const serializer& s) -> serializer& {
    if(_data) delete[] _data;
    _mode = s._mode;
    _data = new uint8_t[s._capacity];
    _size = s._size;
    _capacity = s._capacity;
    memcpy(_data, s._data, s._capacity);
    return *this;
  }
  auto operator=(serializer&& s) -> serializer& {
    if(_data) delete[] _data;
    _mode = s._mode;
    _data = s._data;
    _size = s._size;
    _capacity = s._capacity;
    s._data = nullptr;
    return *this;
  }
  ~serializer() { if(_data) delete[] _data; }

private:
  Mode _mode = Size;
  uint8_t* _data = nullptr;
  uint _size = 0;
  uint _capacity = 0;
};

// ----------------------------------------------------------------------- misc
inline constexpr auto operator"" _KiB(unsigned long long value) { return value * 1024; }

//out-of-line serialize bodies (serializer is complete here)
template<uint P> auto Natural<P>::serialize(class serializer& s) -> void { s(data); }
template<uint P> auto Integer<P>::serialize(class serializer& s) -> void { s(data); }
inline auto Boolean::serialize(class serializer& s) -> void { s(data); }

}

// ------------------------------------------------------- core-wide type aliases
// (mirror of bsnes emulator/types.hpp, restricted to what the embedded core
// uses; uint8/uint16/uint32/uint64/int8/int16/int64 map to the C fixed types
// exactly as emulator/types.hpp does)
using  int8 = int8_t;
using int16 = int16_t;
using int32 = int32_t;
using int64 = int64_t;
using  uint1 = nall::Natural< 1>;
using  uint2 = nall::Natural< 2>;
using  uint3 = nall::Natural< 3>;
using  uint4 = nall::Natural< 4>;
using  uint5 = nall::Natural< 5>;
using  uint6 = nall::Natural< 6>;
using  uint7 = nall::Natural< 7>;
using  uint8 = uint8_t;
using  uint9 = nall::Natural< 9>;
using uint10 = nall::Natural<10>;
using uint11 = nall::Natural<11>;
using uint12 = nall::Natural<12>;
using uint13 = nall::Natural<13>;
using uint14 = nall::Natural<14>;
using uint15 = nall::Natural<15>;
using uint16 = uint16_t;
using uint17 = nall::Natural<17>;
using uint18 = nall::Natural<18>;
using uint19 = nall::Natural<19>;
using uint20 = nall::Natural<20>;
using uint21 = nall::Natural<21>;
using uint22 = nall::Natural<22>;
using uint23 = nall::Natural<23>;
using uint24 = nall::Natural<24>;
using uint25 = nall::Natural<25>;
using uint26 = nall::Natural<26>;
using uint27 = nall::Natural<27>;
using uint28 = nall::Natural<28>;
using uint29 = nall::Natural<29>;
using uint30 = nall::Natural<30>;
using uint31 = nall::Natural<31>;
using uint32 = uint32_t;
using uint40 = nall::Natural<40>;
using uint48 = nall::Natural<48>;
using uint64 = uint64_t;
using  int1 = nall::Integer< 1>;
using  int2 = nall::Integer< 2>;
using  int3 = nall::Integer< 3>;
using  int4 = nall::Integer< 4>;
using  int5 = nall::Integer< 5>;
using  int6 = nall::Integer< 6>;
using  int7 = nall::Integer< 7>;

//upstream emulator.hpp does `using namespace nall;` globally — the embedded
//core sources rely on unqualified serializer/boolean/maybe/nothing
using namespace nall;

//bsnes sources use these macros; provide the same contracts
#define unreachable __builtin_unreachable()
#define alwaysinline inline __attribute__((always_inline))
#define noinline __attribute__((noinline))
