// soe-port audio module — host layer implementation (M090).
//
// The embedded APU (SMP+DSP cores, byte-faithful bsnes v115 copies) is driven
// by a flat host clock instead of bsnes' libco coroutine scheduler. The
// contract being reproduced, precisely:
//
//   upstream coroutine flow:
//     CPU::step()            -> smp.clock -= Clocks * smp.frequency;
//                               synchronizeSMP(): if(smp.clock < 0)
//                                 scheduler.resume(smp.thread)
//       [SMP thread resumes] SMP::wait() -> step(clocks):
//                               smp.clock += clocks * cpu.frequency;
//                               dsp.clock -= clocks;
//                               synchronizeDSP(): while(dsp.clock < 0) dsp.main()
//       [CPU thread resumes]  when smp.clock >= 0 (its next instruction done)
//
//   the invariant at every CPU instruction boundary: smp.clock >= 0
//   (the SMP has executed every instruction whose clocks fell due), and
//   inside SMP::step, dsp is fully caught up before returning.
//
//   embedded flow: the host only needs the SMP side of this (the 65816 never
//   runs here — CPU->APU traffic enters through soe_audio_port_write, exactly
//   at the point upstream CPU::writeAPU lands after synchronizeSMP()).
//   soe_audio_advance(nSmpCycles) advances the SMP by n SMP-clock cycles:
//   it runs smp.main() instructions while smp clock debt remains, with the
//   DSP catch-up inside SMP::step exactly as upstream.
//
// Determinism: no RNG, no wall clock, no uninitialized reads enter the SMP/
// DSP state. The only inputs are: the IPL ROM image (power), APU RAM image
// (host-loaded), port writes (host), and the cycle budget.

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <vector>
#include "host/soe_audio.hpp"
#include "apu/soe_audio_core.hpp"

namespace soe_audio {
  Hooks hooks;
  SampleSink* sink = nullptr;
}

namespace SuperFamicom {

CoreThread cpuThread;         //frequency = 21,477,272 (set at power)
CoreThread& cpuThreadRef = cpuThread;
CpuStandIn cpu;               //smp.cpp's `cpu.frequency` reads this
//(smp and dsp singletons are defined in apu/smp.cpp / apu/dsp.cpp, exactly
// where upstream defines them)

}

using namespace SuperFamicom;

// ---------------------------------------------------------------------------
// state (host-side)
// ---------------------------------------------------------------------------
namespace soe_audio {

static bool powered = false;

//boot receipt state: instruction counter for the PC-trace digest
static uint64_t smpInstructions = 0;

//port-traffic log (bounded ring; host reads via soe_audio_port_log_count)
struct PortEvent { uint64_t cycle; uint8_t port; uint8_t value; };
static PortEvent portLog[4096];
static uint32_t portLogCount = 0;
static bool portLogArmed = false;

}

// ---------------------------------------------------------------------------
// power / IPL
// ---------------------------------------------------------------------------
extern "C" auto soe_audio_power(const uint8_t* iplrom64, const uint8_t* apuram64k) -> void {
  using namespace SuperFamicom;
  using namespace soe_audio;

  cpuThread.frequency = (uint32_t)kCpuFrequency;   //21,477,272 (truncation matches upstream: Thread::create takes uint32)
  cpuThread.clock = 0;
  cpu.thread.frequency = cpuThread.frequency;  //stand-in mirrors the same numbers
  cpu.thread.clock = 0;

  //IPL ROM: 64 bytes from the host's ROM pipeline (never committed data)
  if(iplrom64) memcpy(smp.iplrom, iplrom64, 64);

  memset(dsp.apuram, 0, sizeof(dsp.apuram));  //zero first (upstream: member initializer)
  if(apuram64k) memcpy(dsp.apuram, apuram64k, 64 * 1024);

  smp.power(/* reset = */ false);
  dsp.power(/* reset = */ false);

  smpInstructions = 0;
  portLogCount = 0;
  soe_audio::powered = true;
}

// ---------------------------------------------------------------------------
// CPU->APU port boundary (the 2aee34d hook line)
// ---------------------------------------------------------------------------
//upstream CPU::writeAPU: synchronizeSMP(); smp.portWrite(addr & 3, data);
//the embedded host lets the caller (the eventual 65816 host or the replay
//driver) keep the ordering: bring the SMP current, then land the write.
extern "C" auto soe_audio_port_write(uint8_t port, uint8_t value) -> void {
  using namespace soe_audio;
  if(port > 3 || !soe_audio::powered) return;
  if(portLogArmed && portLogCount < sizeof(portLog)/sizeof(portLog[0])) {
    portLog[portLogCount++] = { (uint64_t)smp.clock, port, value };
  }
  if(hooks.portWrite) hooks.portWrite(port, value);  //true return ignored: the write always lands (boundary hook, not a break)
  smp.portWrite(port, value);
}

extern "C" auto soe_audio_port_read(uint8_t port) -> uint8_t {
  if(port > 3 || !soe_audio::powered) return 0;
  using namespace soe_audio;
  if(hooks.portRead) hooks.portRead(port);
  return smp.portRead(port);
}

// ---------------------------------------------------------------------------
// clock advance
// ---------------------------------------------------------------------------
//Advance the SMP by `cycles` SMP-clock cycles (the quantum the upstream CPU
//debits per 65816 cycle: Clocks * smp.frequency where smp.frequency =
//kApuFrequency/12). Runs whole SPC700 instructions; the residue (debt below
//one instruction's cost) stays in smp.clock exactly as upstream between
//CPU resumes. DSP catch-up happens inside SMP::step (upstream-identical).
extern "C" auto soe_audio_advance(int64_t cycles) -> void {
  using namespace SuperFamicom;
  using namespace soe_audio;
  if(!soe_audio::powered) return;

  //the CPU's debit, upstream CPU::step<>'s exact line:
  //  smp.clock -= Clocks * (uint64)smp.frequency
  //per Clocks MASTER cycles; here Clocks = `cycles` (65816 master cycles)
  smp.clock -= cycles * (int64_t)smp.frequency;
  if(smp.clock > (int64_t)0) return;  //already current (idempotent forward step)
  //catch up: run instructions until the SMP is current
  //(mirrors scheduler.resume(smp.thread) resuming the SMP coroutine until
  //smp.clock >= 0 at instruction granularity)
  while(smp.clock < 0) {
    if(hooks.spcInstruction && hooks.spcInstruction(smp.r.pc.w)) {
      //halt requested at the instruction boundary: leave the debt in
      //smp.clock; the host sees soe_audio_run report spc_break and can
      //resume advancing later (the coroutine merely suspends, upstream law)
      return;
    }
    smpInstructions++;
    smp.main();
  }
}

// ---------------------------------------------------------------------------
// bounded run (boot receipt driver)
// ---------------------------------------------------------------------------
extern "C" auto soe_audio_run(int64_t cycles) -> int {
  using namespace SuperFamicom;
  using namespace soe_audio;
  if(!powered) return -1;

  //debit the budget up front in the SMP-clock units smp.clock counts:
  //a 65816 master cycle debits smp.frequency APU-side ticks (upstream
  //CPU::step<>'s `smp.clock -= Clocks * smp.frequency`), and the caller's
  //budget is 65816 master cycles (frame scale).
  smp.clock -= cycles * (int64_t)smp.frequency;
  while(smp.clock < 0) {
    if(hooks.spcInstruction && hooks.spcInstruction(smp.r.pc.w)) return 1;  //spc_break
    smpInstructions++;
    smp.main();
    if(smp.r.wait || smp.r.stop) return 2;  //halted (wait/stop loop entered)
  }
  return 0;
}
//instruction-quantum run (M090 U3 r3): the oracle capture counts the exact
//number of SPC700 instructions started between CPU->APU port writes (the
//thread-exact quantum; smp.clock is a debt ledger and cannot schedule).
//Runs whole instructions from the CURRENT boundary; hook checked before each
//instruction, exactly like soe_audio_run/soe_audio_advance. DSP catch-up is
//inside SMP::step (upstream-identical, per instruction).
extern "C" auto soe_audio_run_instructions(uint64_t instructions) -> int {
  using namespace SuperFamicom;
  using namespace soe_audio;
  if(!powered) return -1;
  for(uint64_t i = 0; i < instructions; i++) {
    if(hooks.spcInstruction && hooks.spcInstruction(smp.r.pc.w)) return 1;  //spc_break
    smpInstructions++;
    smp.main();
    if(smp.r.wait || smp.r.stop) return 2;  //WAI/STP entered (law: none expected in-window)
  }
  return 0;
}
//NOTE (M090): soe_audio_run is soe_audio_advance without the caller-side
//budget split — one debit, then instruction-granular catch-up. The residual
//(clock between -cost and 0 after the last fitting instruction) stays in
//smp.clock as upstream between CPU resumes.

// ---------------------------------------------------------------------------
// introspection (receipt + parity accessors; the M067 accessor law)
// ---------------------------------------------------------------------------
extern "C" auto soe_audio_spcram(uint8_t* out64k) -> void {
  using namespace SuperFamicom;
  memcpy(out64k, dsp.apuram, 64 * 1024);
}

extern "C" auto soe_audio_dspregs(uint8_t* out128) -> void {
  using namespace SuperFamicom;
  for(uint i = 0; i < 128; i++) out128[i] = dsp.dspReg((uint8)i);
}

extern "C" auto soe_audio_spc_state(uint16_t* pc, uint8_t* a, uint8_t* x, uint8_t* y,
                         uint8_t* s, uint8_t* p) -> void {
  using namespace SuperFamicom;
  *pc = smp.r.pc.w; *a = smp.r.ya.byte.l; *x = smp.r.x; *y = smp.r.ya.byte.h;
  *s = smp.r.s; *p = (uint8_t)smp.r.p;
}

extern "C" auto soe_audio_cycle_clock(void) -> int64_t {
  return smp.clock;
}

extern "C" auto soe_audio_instruction_count(void) -> uint64_t {
  return soe_audio::smpInstructions;
}

extern "C" auto soe_audio_port_log_arm(int arm) -> void {
  soe_audio::portLogArmed = arm != 0;
  if(!arm) soe_audio::portLogCount = 0;
}

extern "C" auto soe_audio_port_log_count(void) -> uint32_t {
  return soe_audio::portLogCount;
}

extern "C" auto soe_audio_port_log_get(uint32_t index, uint64_t* cycle, uint8_t* port, uint8_t* value) -> void {
  using namespace soe_audio;
  if(index >= portLogCount) return;
  *cycle = portLog[index].cycle;
  *port = portLog[index].port;
  *value = portLog[index].value;
}

// ---------------------------------------------------------------------------
// serialization (full state save/load; same field order as upstream
// smp.serialize + dsp.serialize, minus coroutine stacks which do not exist
// in the flat model)
// ---------------------------------------------------------------------------
extern "C" auto soe_audio_state_size(void) -> uint32_t {
  using namespace SuperFamicom;
  nall::serializer s((uint)0);
  s.setMode(nall::serializer::Size);
  smp.serialize(s);
  dsp.serialize(s);
  cpuThread.serialize(s);
  dsp.clock = dsp.clock;  //(no-op; clock is serialized inside dsp.serialize)
  return s.size();
}

extern "C" auto soe_audio_state_save(uint8_t* out, uint32_t cap) -> int {
  using namespace SuperFamicom;
  nall::serializer s(cap);
  s.setMode(nall::serializer::Save);
  smp.serialize(s);
  dsp.serialize(s);
  cpuThread.serialize(s);
  memcpy(out, s.data(), s.size());
  return (int)s.size();
}

extern "C" auto soe_audio_state_load(const uint8_t* data, uint32_t size) -> int {
  using namespace SuperFamicom;
  nall::serializer s(data, size);
  s.setMode(nall::serializer::Load);
  smp.serialize(s);
  dsp.serialize(s);
  cpuThread.serialize(s);
  return (int)s.size();
}

// ---------------------------------------------------------------------------
// chipref (port-081): DSP batching mode + comparison-point blob
// ---------------------------------------------------------------------------
extern "C" auto soe_audio_set_dsp_fast(int fast) -> int {
  int prev = soe_audio::Config::dsp_fast ? 1 : 0;
  soe_audio::Config::dsp_fast = fast != 0;
  return prev;
}

extern "C" auto soe_audio_spc_peek(uint16_t addr) -> uint8_t {
  using namespace SuperFamicom;
  //through the public SPC700 base: SMP::readDisassembler is private in the
  //verbatim smp.hpp, the virtual dispatch reaches it all the same
  return static_cast<Processor::SPC700&>(smp).readDisassembler(addr);
}

//mirrors the chipref oracle instrument's point record (sfc/smp/chipref.cpp
//in audio/chipref/oracle-chipref.patch): smp.serialize, then dsp.serialize
//with the 16,384-B samplebuffer (host output staging, not chip state) cut.
extern "C" auto soe_audio_point_blob(uint8_t* out, uint32_t cap, uint32_t* smpLen, uint32_t* dspLen) -> uint32_t {
  using namespace SuperFamicom;
  nall::serializer s((uint)(1 << 20));
  s.setMode(nall::serializer::Save);
  smp.serialize(s);
  uint32_t sl = s.size();
  dsp.serialize(s);
  uint32_t dall = s.size() - sl;
  const uint32_t sb = 8192 * 2;  //DSP::samplebuffer (int16[8192], private)
  uint32_t dl = dall - sb;
  if(sl + dl > cap) return 0;
  const uint8_t* d = s.data();
  memcpy(out, d, sl);
  memcpy(out + sl, d + sl, 65536);
  memcpy(out + sl + 65536, d + sl + 65536 + sb, dall - 65536 - sb);
  if(smpLen) *smpLen = sl;
  if(dspLen) *dspLen = dl;
  return sl + dl;
}

// ---------------------------------------------------------------------------
// bounded run (port-086): the stall guard (see soe_audio.h)
// ---------------------------------------------------------------------------
//The guard is a sample sink placed in front of the host's sink for the
//length of one bounded run. It forwards every sample, counts the samples
//of the current instruction, and past the limit clears r.stop / r.wait: the
//spin loops of SPC700::instructionStop / instructionWait test that flag on
//every turn, so the instruction returns. Nothing in apu/ or spc700/ changes.
namespace soe_audio {
struct StallGuard : SampleSink {
  SampleSink* next = nullptr;
  uint32_t limit = 0;
  uint32_t samples = 0;
  uint32_t maxSamples = 0;
  bool fired = false;
  auto sample(int16 left, int16 right) -> void override {
    if(next) next->sample(left, right);
    samples++;
    if(samples > maxSamples) maxSamples = samples;
    if(limit && samples > limit && !fired) {
      fired = true;
      SuperFamicom::smp.r.stop = false;
      SuperFamicom::smp.r.wait = false;
    }
  }
};
static StallGuard stallGuard;
}

extern "C" auto soe_audio_run_bounded(uint64_t instructions, uint32_t sampleLimit, uint16_t* stallPc) -> int {
  using namespace SuperFamicom;
  using namespace soe_audio;
  if(!powered) return -1;
  if(!sampleLimit) return soe_audio_run_instructions(instructions);
  stallGuard.next = sink;
  stallGuard.limit = sampleLimit;
  stallGuard.fired = false;
  sink = &stallGuard;
  int rc = 0;
  for(uint64_t i = 0; i < instructions; i++) {
    if(hooks.spcInstruction && hooks.spcInstruction(smp.r.pc.w)) { rc = 1; break; }
    uint16_t pc = smp.r.pc.w;
    stallGuard.samples = 0;
    smpInstructions++;
    smp.main();
    if(stallGuard.fired) { if(stallPc) *stallPc = pc; rc = 3; break; }
    if(smp.r.wait || smp.r.stop) { rc = 2; break; }
  }
  sink = stallGuard.next;
  stallGuard.next = nullptr;
  return rc;
}

extern "C" auto soe_audio_guard_max_samples(void) -> uint32_t {
  return soe_audio::stallGuard.maxSamples;
}

// ---------------------------------------------------------------------------
// sample tap (port-090): see soe_audio.h
// ---------------------------------------------------------------------------
//The chip runs where the host runs it (the port: the runner's worker thread);
//the FIFO is drained elsewhere (the play scene: the main thread), so every
//FIFO access holds the lock. The dump is written only from the sample call.
namespace soe_audio {
struct SampleTap : SampleSink {
  std::mutex lock;
  std::vector<int16_t> fifo;  //interleaved pairs; [head, size) not yet read
  size_t head = 0;
  uint64_t total = 0;
  FILE* dump = nullptr;
  SampleSink* next = nullptr;  //the sink the tap replaced (keeps every sample)
  auto sample(int16 left, int16 right) -> void override {
    {
      std::lock_guard<std::mutex> g(lock);
      fifo.push_back((int16_t)left);
      fifo.push_back((int16_t)right);
      total++;
    }
    if(dump) {
      uint16_t l = (uint16_t)(int16_t)left, r = (uint16_t)(int16_t)right;
      uint8_t b[4] = {(uint8_t)(l & 0xff), (uint8_t)(l >> 8), (uint8_t)(r & 0xff), (uint8_t)(r >> 8)};
      fwrite(b, 1, 4, dump);
    }
    if(next) next->sample(left, right);
  }
};
static SampleTap sampleTap;
static bool tapInstalled = false;
}

extern "C" auto soe_audio_tap_dump(const char* path) -> int {
  using namespace soe_audio;
  if(sampleTap.dump) {
    fclose(sampleTap.dump);
    sampleTap.dump = nullptr;
  }
  if(!path || !*path) return 0;
  sampleTap.dump = fopen(path, "wb");
  return sampleTap.dump ? 0 : -1;
}

extern "C" auto soe_audio_tap_arm(int on) -> int {
  using namespace soe_audio;
  if(on) {
    if(!tapInstalled) {
      sampleTap.next = sink;
      sink = &sampleTap;
      tapInstalled = true;
    }
    std::lock_guard<std::mutex> g(sampleTap.lock);
    sampleTap.fifo.clear();
    sampleTap.head = 0;
    sampleTap.total = 0;
    return 0;
  }
  if(!tapInstalled) return -1;
  soe_audio_tap_dump(nullptr);
  if(sink == &sampleTap) sink = sampleTap.next;
  sampleTap.next = nullptr;
  tapInstalled = false;
  return 0;
}

extern "C" auto soe_audio_tap_total(void) -> uint64_t {
  std::lock_guard<std::mutex> g(soe_audio::sampleTap.lock);
  return soe_audio::sampleTap.total;
}

extern "C" auto soe_audio_tap_pending(void) -> uint64_t {
  std::lock_guard<std::mutex> g(soe_audio::sampleTap.lock);
  return (soe_audio::sampleTap.fifo.size() - soe_audio::sampleTap.head) / 2;
}

extern "C" auto soe_audio_tap_read(int16_t* out, uint32_t maxPairs) -> uint32_t {
  using namespace soe_audio;
  std::lock_guard<std::mutex> g(sampleTap.lock);
  size_t avail = (sampleTap.fifo.size() - sampleTap.head) / 2;
  size_t n = avail < maxPairs ? avail : maxPairs;
  if(n) memcpy(out, sampleTap.fifo.data() + sampleTap.head, n * 4);
  sampleTap.head += n * 2;
  if(sampleTap.head == sampleTap.fifo.size()) {
    sampleTap.fifo.clear();
    sampleTap.head = 0;
  } else if(sampleTap.head >= (1u << 21)) {
    sampleTap.fifo.erase(sampleTap.fifo.begin(), sampleTap.fifo.begin() + sampleTap.head);
    sampleTap.head = 0;
  }
  return (uint32_t)n;
}

// ---------------------------------------------------------------------------
// C API shims (soe_audio.h) — thin wrappers over the functions above
// ---------------------------------------------------------------------------
extern "C" {

void soe_audio_set_hooks(void* portWrite, void* portRead, void* spcInstruction) {
  soe_audio::hooks.portWrite = (bool (*)(uint8, uint8))portWrite;
  soe_audio::hooks.portRead = (bool (*)(uint8))portRead;
  soe_audio::hooks.spcInstruction = (bool (*)(uint16))spcInstruction;
}

void soe_audio_set_sink(void* sink_) {
  soe_audio::sink = (soe_audio::SampleSink*)sink_;
}

}
