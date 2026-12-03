#pragma once

// soe-port audio module — platform glue (host layer).
// Replaces the pieces of bsnes' <sfc/sfc.hpp> the embedded core needs:
//   - the Scheduler/Thread/cothread model        -> see soe_audio.cpp (flat clock)
//   - Emulator::audio stream                     -> sample ring the host drains
//   - configuration.hacks.dsp                    -> Config (below)
//     (cubic=false, echoShadow=false — the bsnes defaults. dsp.fast: bsnes'
//     default and the oracle's mode is fast=true; this module defaults to
//     false and lets a host choose at runtime. The M090 note that the
//     batching "does not touch state the register file can observe" is
//     refuted by port-081: with run(1) the DSP internal state differs from
//     the oracle's from frame 1 and ENDX ($7C) differs from frame 394 with
//     APU RAM equal — see audio/chipref/README.md)
//   - platform->open(ipl.rom)                    -> 64-byte IPL ROM image passed
//     in by the host (extracted from the user's ROM pipeline outside the repo)
//
// This file is new soe-port code; no bsnes kernel logic is copied here.

#include "../host/nall_minimal.hpp"

namespace soe_audio {

//compile-time configuration (mirrors configuration.hacks.dsp defaults with
//the accuracy choices the oracle/bsnes make for determinism-critical runs)
struct Config {
  //dsp_fast is RUNTIME-settable (port-081 chipref): bsnes' own default is
  //Hacks/DSP/Fast = true (spc_dsp.run(32) batches) and the oracle never
  //overrides it, so a replay that must equal the oracle sets it with
  //soe_audio_set_dsp_fast(1) BEFORE soe_audio_power. The batching IS
  //observable (ENDX/ENVX/OUTX and KON/KOFF sample positions move); the
  //default stays false so existing hosts keep their behaviour.
  static inline bool dsp_fast             = false;  //false: spc_dsp.run(1) batches
  static inline const bool dsp_cubic      = false;  //gaussian interpolation (bsnes default)
  static inline const bool dsp_echoShadow = false;  //no echo hack (determinism)
  static inline const bool hotfixes       = false;  //no per-game hacks
};

//host-owned audio sample sink (stereo s16 interleaved, 32040 Hz)
struct SampleSink {
  virtual ~SampleSink() {}
  virtual auto sample(int16 left, int16 right) -> void = 0;
};

//hook slots (the APU-port boundary; mirror of the soe-re OracleHooks pattern):
// portWrite fires on CPU->APU ($2140-$2143) traffic AFTER the value lands,
// portRead fires on CPU<-APU reads BEFORE the value returns. All optional.
struct Hooks {
  bool (*portWrite)(uint8 port, uint8 value) = nullptr;
  bool (*portRead)(uint8 port) = nullptr;
  //SPC700 instruction boundary (r.pc points at the upcoming opcode);
  //true = halt the run (soe_audio_run returns with reason spc_break)
  bool (*spcInstruction)(uint16 pc) = nullptr;
};

extern Hooks hooks;
extern SampleSink* sink;

}
