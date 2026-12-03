//M090: embedded copy of bsnes v115 sfc/smp/smp.cpp @ 8e80d2f8a.
//Deltas from upstream (all in service of removing the libco scheduler):
//  - `#include <sfc/sfc.hpp>` -> `#include "soe_audio_core.hpp"` (host layer
//    that declares smp/dsp + the CoreThread clock model)
//  - SMP::Enter() + create(Enter, ...) DELETED: the host (soe_audio.cpp)
//    drives smp.main() directly from the flat clock loop; the spcInstruction
//    hook fires from the host at the same boundary (before the upcoming
//    instruction executes, r.pc.w = opcode address)
//  - SMP::power(): create(Enter, system.apuFrequency()/12) ->
//    frequency = kApuFrequency/12 (same number the upstream thread got)
//  - iplrom load: platform->open("ipl.rom") -> host-provided image copy
//    (same 64 bytes the bsnes loader reads from ipl.rom)
//Everything below is otherwise byte-faithful to upstream v115.

#include "soe_audio_core.hpp"

namespace SuperFamicom {

SMP smp;

auto SMP::synchronizeCPU() -> void {
  //upstream: if(clock >= 0) scheduler.resume(cpu.thread);
  //Embedded model: the host clock loop IS the synchronization — smp.clock is
  //kept >= 0 by construction (the host only advances the clock pair through
  //SMP::step), so the upstream resume would never fire mid-instruction here.
}

auto SMP::synchronizeDSP() -> void {
  while(dsp.clock < 0) dsp.main();
}

auto SMP::main() -> void {
  if(r.wait) return instructionWait();
  if(r.stop) return instructionStop();
  instruction();
}

auto SMP::load() -> bool {
  //M090: the iplrom image is provided by the host (soe_audio_power). The 64
  //bytes are the Sanyo IPL the bsnes loader reads from ipl.rom; they reach
  //this module only through the host's ROM-pipeline extraction (never
  //committed as data — prepare_web_corpus.py law).
  return true;
}

auto SMP::power(bool reset) -> void {
  SPC700::power();

  frequency = kApuFrequency / 12.0;
  clock = 0;

  r.pc.byte.l = iplrom[62];
  r.pc.byte.h = iplrom[63];

  io = {};
  timer0 = {};
  timer1 = {};
  timer2 = {};
}

}
