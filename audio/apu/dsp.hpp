#pragma once

//M090: embedded copy of bsnes v115 sfc/dsp/dsp.hpp @ 8e80d2f8a.
//Deltas from upstream:
//  - includes: "SPC_DSP.h" kept; no <sfc/sfc.hpp>
//  - shared_pointer<Emulator::Stream> stream -> host sample sink (soe_audio's
//    SampleSink); DSP::main() pushes samples there instead of the audio ring
//  - configuration.hacks.* -> soe_audio::Config compile-time constants
//    (accuracy semantics: fast=false, cubic=false, echoShadow=false)
//  - echoram kept (unused with echoShadow=false, but keeps SPC_DSP::init's
//    second argument shape identical to upstream)
//The M067 oracle accessors (apuramByte/dspReg) come along UNCHANGED — they
//are part of the soe-re oracle law and this module's parity receipts use
//the exact same accessors.

#include "../host/nall_minimal.hpp"
#include "SPC_DSP.h"

namespace soe_audio { struct SampleSink; }

namespace SuperFamicom {

struct DSP {
  uint8 apuram[64 * 1024] = {};

  //soe-re oracle (M067): read-only APU RAM access for the --spcram dump.
  //The cgramColor() pattern: a small public const accessor next to the member;
  //the headless driver never reaches into private structs.
  //The full 64K apuram is the APU's whole world: SMP program + data + $FFC0 IPL
  //mirror + DSP registers + port files. (The echoram shadow is a DSP hack copy
  //and is NOT dumped.)
  auto apuramByte(uint16 address) const -> uint8 { return apuram[address]; }

  //soe-re oracle (M067): read-only DSP register file ($5D BRR source directory
  //page lives HERE — internal DSP state, not in apuram).
  auto dspReg(uint8 address) const -> uint8 { return spc_dsp.reg(address); }

  auto main() -> void;
  auto read(uint8 address) -> uint8;
  auto write(uint8 address, uint8 data) -> void;

  auto load() -> bool;
  auto power(bool reset) -> void;
  auto mute() -> bool;

  auto serialize(serializer&) -> void;

  int64 clock = 0;

private:
  bool fastDSP = false;
  SPC_DSP spc_dsp;
  int16 samplebuffer[8192];

//unserialized:
  uint8 echoram[64 * 1024] = {};
};

extern DSP dsp;

}
