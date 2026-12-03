// soe-port audio — GDExtension host binding (M095, wave N).
//
// Origin law: this file is NEW host-side code (mission-095); it does not
// modify the embedded bsnes core (apu/, spc700/ untouched). It links
// libsoe_audio.a (the M090 module) through the flat C API declared in
// host/soe_audio.h — the boundary that header pre-declares as
// "GDExtension-shaped ... so the Godot binding (later lane) and the
// receipt drivers (ctypes) share one boundary" (M090 law; mission-095
// CP0 design decision).
//
// It is a thin wrapper: every method maps 1:1 onto the C API; no driver
// logic lives here (the host driver scene script carries the M092 r3
// replay method; parity tools stay Python). The embedded core keeps its
// own module-singleton state (M090 law), so ONE SoeAudio instance per
// process is the law the host driver follows.
//
// GPLv3 (module law; see ../LICENSE-bsnes.txt).

#include <gdextension_interface.h>
#include <godot_cpp/classes/audio_stream_generator_playback.hpp>
#include <godot_cpp/classes/object.hpp>
#include <godot_cpp/classes/ref.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/error_macros.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/godot.hpp>

#include "../../host/soe_audio.h"

#include <cstdint>
#include <cstring>
#include <vector>

using namespace godot;

class SoeAudio : public Object {
	GDCLASS(SoeAudio, Object)

private:
	std::vector<uint8_t> _last_state;

protected:
	static void _bind_methods();

public:
	SoeAudio() {}
	~SoeAudio() {}

	// -- power / boundary (hook contract §1/§5) --------------------------
	void power(const PackedByteArray &ipl64, const PackedByteArray &ram64k) {
		ERR_FAIL_COND_MSG(ipl64.size() != 64, "ipl must be 64 bytes");
		ERR_FAIL_COND_MSG(ram64k.size() != 65536, "ram must be 65536 bytes");
		soe_audio_power(ipl64.ptr(), ram64k.ptr());
	}

	void port_write(uint8_t port, uint8_t value) { soe_audio_port_write(port, value); }
	uint8_t port_read(uint8_t port) { return soe_audio_port_read(port); }

	// clock coordinate (contract §3): 65816-cycle batches debited at
	// smp.frequency by the C API (soe_audio_advance).
	void advance(int64_t cycles) { soe_audio_advance(cycles); }

	// instruction coordinate (contract §3): the oracle replay quantum.
	// returns 0 budget consumed, 1 breakpoint halt (hook), 2 wait/stop.
	int64_t run_instructions(int64_t count) { return (int64_t)soe_audio_run_instructions((uint64_t)count); }

	// bounded run: 0 consumed, 1 bp halt, 2 wait/stop, -1 not powered.
	int64_t run(int64_t cycles) { return soe_audio_run(cycles); }

	// -- receipt accessors (M067 accessor law) ---------------------------
	PackedByteArray spcram() {
		PackedByteArray out;
		out.resize(65536);
		soe_audio_spcram(out.ptrw());
		return out;
	}

	PackedByteArray dspregs() {
		PackedByteArray out;
		out.resize(128);
		soe_audio_dspregs(out.ptrw());
		return out;
	}

	Dictionary spc_state() {
		uint16_t pc;
		uint8_t a, x, y, s, p;
		soe_audio_spc_state(&pc, &a, &x, &y, &s, &p);
		Dictionary d;
		d["pc"] = (int64_t)pc;
		d["a"] = (int64_t)a;
		d["x"] = (int64_t)x;
		d["y"] = (int64_t)y;
		d["s"] = (int64_t)s;
		d["p"] = (int64_t)p;
		return d;
	}

	int64_t cycle_clock() { return soe_audio_cycle_clock(); }
	int64_t instruction_count() { return (int64_t)soe_audio_instruction_count(); }

	// -- state snapshot (byte layout = the M090 serializer layout) -------
	int64_t state_size() { return (int64_t)soe_audio_state_size(); }

	PackedByteArray state_save() {
		int32_t need = soe_audio_state_size();
		if(_last_state.size() != (size_t)need) _last_state.resize(need);
		int rc = soe_audio_state_save(_last_state.data(), need);
		PackedByteArray out;
		if(rc == need) {
			out.resize(need);
			std::memcpy(out.ptrw(), _last_state.data(), need);
		}
		return out; // empty on failure (host checks size)
	}

	int64_t state_load(const PackedByteArray &data) {
		ERR_FAIL_COND_V_MSG(data.size() != (int64_t)soe_audio_state_size(), -1,
			"state blob must be soe_audio_state_size bytes");
		return soe_audio_state_load(data.ptr(), (uint32_t)data.size());
	}

	// -- debug extras (contract §5) ---------------------------------------
	void port_log_arm(bool arm) { soe_audio_port_log_arm(arm ? 1 : 0); }
	int64_t port_log_count() { return (int64_t)soe_audio_port_log_count(); }

	// -- port-086: the live chip inside the port's run -------------------
	// DSP batching mode (1 = bsnes' Hacks/DSP/Fast, the oracle's mode); call
	// before power. Returns the previous mode.
	int64_t set_dsp_fast(int64_t fast) { return (int64_t)soe_audio_set_dsp_fast(fast != 0 ? 1 : 0); }

	// the comparison-point blob (smp.serialize + dsp.serialize minus the
	// sample buffer, audio/chipref's CRPT body); its smp part length is
	// point_smp_len() afterwards. Empty on failure.
	PackedByteArray point_blob() {
		if(_blob.empty()) _blob.resize(1 << 20);
		uint32_t sl = 0, dl = 0;
		uint32_t total = soe_audio_point_blob(_blob.data(), (uint32_t)_blob.size(), &sl, &dl);
		PackedByteArray out;
		_smp_len = 0;
		if(total) {
			out.resize(total);
			std::memcpy(out.ptrw(), _blob.data(), total);
			_smp_len = sl;
		}
		return out;
	}
	int64_t point_smp_len() { return (int64_t)_smp_len; }

	// bounded instruction run (soe_audio_run_bounded): 0 done, 1 hook halt,
	// 2 wait/stop flag set, 3 stalled (the guard ended a spin; stall_pc()
	// names the instruction), -1 not powered. sample_limit 0 = no guard.
	int64_t run_bounded(int64_t count, int64_t sample_limit) {
		uint16_t pc = 0;
		int rc = soe_audio_run_bounded((uint64_t)count, (uint32_t)sample_limit, &pc);
		if(rc == 3) _stall_pc = pc;
		return (int64_t)rc;
	}
	int64_t stall_pc() { return (int64_t)_stall_pc; }
	int64_t guard_max_samples() { return (int64_t)soe_audio_guard_max_samples(); }

	// -- port-090: the sample tap (soe_audio_tap_*, module state) ----------
	// Every sample the chip makes, in order: a FIFO this process drains and an
	// optional raw dump (int16 left, int16 right, little-endian). The tap is
	// module state like the chip: any SoeAudio handle reads the same FIFO, so
	// the play scene drains with a handle of its own that never powers.
	// arm: 0 ok (-1 = arm(false) without a tap installed)
	int64_t tap_arm(bool on) { return (int64_t)soe_audio_tap_arm(on ? 1 : 0); }
	// dump: path "" closes (flushes); 0 ok, -1 the file could not be opened
	int64_t tap_dump(const String &path) {
		CharString p = path.utf8();
		return (int64_t)soe_audio_tap_dump(path.is_empty() ? nullptr : p.get_data());
	}
	int64_t tap_total() { return (int64_t)soe_audio_tap_total(); }
	int64_t tap_pending() { return (int64_t)soe_audio_tap_pending(); }

	// the next pairs from the FIFO as frames (v / 32768), at most max_pairs
	PackedVector2Array tap_take(int64_t max_pairs) {
		PackedVector2Array out;
		if(max_pairs <= 0) return out;
		std::vector<int16_t> raw((size_t)max_pairs * 2);
		uint32_t n = soe_audio_tap_read(raw.data(), (uint32_t)max_pairs);
		_tap_taken += n;
		out.resize(n);
		Vector2 *w = out.ptrw();
		for(uint32_t i = 0; i < n; i++) w[i] = Vector2(raw[2 * i] / 32768.0f, raw[2 * i + 1] / 32768.0f);
		return out;
	}

	// straight into a generator: the next pairs from the FIFO, as many as the
	// playback has room for (and at most max_pairs), pushed as one buffer.
	// Returns the frames pushed. The test switch (tap_test) applies here
	// only: drop = the tap pair with that index is taken but never pushed;
	// zero = every pushed frame is (0, 0). The FIFO and the dump keep every
	// sample either way.
	int64_t tap_push(const Ref<AudioStreamGeneratorPlayback> &playback, int64_t max_pairs) {
		ERR_FAIL_COND_V_MSG(playback.is_null(), -1, "tap_push needs an AudioStreamGeneratorPlayback");
		int64_t room = playback->get_frames_available();
		int64_t want = max_pairs < room ? max_pairs : room;
		if(want <= 0) return 0;
		std::vector<int16_t> raw((size_t)want * 2);
		uint32_t n = soe_audio_tap_read(raw.data(), (uint32_t)want);
		if(n == 0) return 0;
		PackedVector2Array buf;
		buf.resize(n);
		Vector2 *w = buf.ptrw();
		int64_t k = 0;
		for(uint32_t i = 0; i < n; i++) {
			int64_t index = _tap_taken + i;
			if(index == _test_drop) {
				_dropped = index;
				continue;
			}
			w[k++] = _test_zero ? Vector2(0.0f, 0.0f) : Vector2(raw[2 * i] / 32768.0f, raw[2 * i + 1] / 32768.0f);
		}
		_tap_taken += n;
		if(k != (int64_t)n) buf.resize(k);
		if(k == 0) return 0;
		ERR_FAIL_COND_V_MSG(!playback->push_buffer(buf), -1, "push_buffer refused the frames");
		_tap_pushed += k;
		return k;
	}
	// the test switch of tap_push (negative controls only): drop index (-1 off), zero
	void tap_test(int64_t drop_index, bool zero) {
		_test_drop = drop_index;
		_test_zero = zero;
	}
	int64_t tap_taken() { return _tap_taken; }
	int64_t tap_pushed() { return _tap_pushed; }
	int64_t tap_dropped() { return _dropped; }

private:
	std::vector<uint8_t> _blob;
	uint32_t _smp_len = 0;
	uint16_t _stall_pc = 0;
	int64_t _tap_taken = 0;
	int64_t _tap_pushed = 0;
	int64_t _test_drop = -1;
	bool _test_zero = false;
	int64_t _dropped = -1;
};

void SoeAudio::_bind_methods() {
	ClassDB::bind_method(D_METHOD("power", "ipl64", "ram64k"), &SoeAudio::power);
	ClassDB::bind_method(D_METHOD("port_write", "port", "value"), &SoeAudio::port_write);
	ClassDB::bind_method(D_METHOD("port_read", "port"), &SoeAudio::port_read);
	ClassDB::bind_method(D_METHOD("advance", "cycles"), &SoeAudio::advance);
	ClassDB::bind_method(D_METHOD("run_instructions", "count"), &SoeAudio::run_instructions);
	ClassDB::bind_method(D_METHOD("run", "cycles"), &SoeAudio::run);
	ClassDB::bind_method(D_METHOD("spcram"), &SoeAudio::spcram);
	ClassDB::bind_method(D_METHOD("dspregs"), &SoeAudio::dspregs);
	ClassDB::bind_method(D_METHOD("spc_state"), &SoeAudio::spc_state);
	ClassDB::bind_method(D_METHOD("cycle_clock"), &SoeAudio::cycle_clock);
	ClassDB::bind_method(D_METHOD("instruction_count"), &SoeAudio::instruction_count);
	ClassDB::bind_method(D_METHOD("state_size"), &SoeAudio::state_size);
	ClassDB::bind_method(D_METHOD("state_save"), &SoeAudio::state_save);
	ClassDB::bind_method(D_METHOD("state_load", "data"), &SoeAudio::state_load);
	ClassDB::bind_method(D_METHOD("port_log_arm", "arm"), &SoeAudio::port_log_arm);
	ClassDB::bind_method(D_METHOD("port_log_count"), &SoeAudio::port_log_count);
	ClassDB::bind_method(D_METHOD("set_dsp_fast", "fast"), &SoeAudio::set_dsp_fast);
	ClassDB::bind_method(D_METHOD("point_blob"), &SoeAudio::point_blob);
	ClassDB::bind_method(D_METHOD("point_smp_len"), &SoeAudio::point_smp_len);
	ClassDB::bind_method(D_METHOD("run_bounded", "count", "sample_limit"), &SoeAudio::run_bounded);
	ClassDB::bind_method(D_METHOD("stall_pc"), &SoeAudio::stall_pc);
	ClassDB::bind_method(D_METHOD("guard_max_samples"), &SoeAudio::guard_max_samples);
	ClassDB::bind_method(D_METHOD("tap_arm", "on"), &SoeAudio::tap_arm);
	ClassDB::bind_method(D_METHOD("tap_dump", "path"), &SoeAudio::tap_dump);
	ClassDB::bind_method(D_METHOD("tap_total"), &SoeAudio::tap_total);
	ClassDB::bind_method(D_METHOD("tap_pending"), &SoeAudio::tap_pending);
	ClassDB::bind_method(D_METHOD("tap_take", "max_pairs"), &SoeAudio::tap_take);
	ClassDB::bind_method(D_METHOD("tap_push", "playback", "max_pairs"), &SoeAudio::tap_push);
	ClassDB::bind_method(D_METHOD("tap_test", "drop_index", "zero"), &SoeAudio::tap_test);
	ClassDB::bind_method(D_METHOD("tap_taken"), &SoeAudio::tap_taken);
	ClassDB::bind_method(D_METHOD("tap_pushed"), &SoeAudio::tap_pushed);
	ClassDB::bind_method(D_METHOD("tap_dropped"), &SoeAudio::tap_dropped);
}

static void initialize_soe_audio_module(godot::ModuleInitializationLevel p_level) {
	if(p_level != godot::MODULE_INITIALIZATION_LEVEL_SCENE) return;
	ClassDB::register_class<SoeAudio>();
}

extern "C" GDExtensionBool GDE_EXPORT soe_audio_library_init(
		GDExtensionInterfaceGetProcAddress p_get_proc, const GDExtensionClassLibraryPtr p_library,
		GDExtensionInitialization *r_initialization) {
	// NOTE: godot::GDExtensionBinding::InitObject collides with
	// `using namespace godot` (godot.hpp declares it inside the global
	// namespace scope) — these names MUST stay qualified.
	godot::GDExtensionBinding::InitObject init_obj(p_get_proc, p_library, r_initialization);
	init_obj.register_initializer(&initialize_soe_audio_module);
	init_obj.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
