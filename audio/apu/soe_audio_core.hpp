#pragma once

// soe-port audio module — embedded-core glue header.
// The role <sfc/sfc.hpp> plays upstream: declares the shared singletons and
// includes the core parts in the upstream inclusion order. New host-layer
// file (M090); no bsnes kernel logic here.

#include "../host/nall_minimal.hpp"
#include "../host/soe_audio.hpp"

namespace SuperFamicom {

//frequency law (bsnes System::information, NTSC): the APU runs at
//32040 Hz * 768 = 24,606,720 Hz; the SMP thread quantum is that / 12;
//the DSP advances 2 clocks per spc_dsp.run(1) (dsp.cpp); the SMP thread's
//`clock += clocks * cpu.frequency` steps against the 65816's
//21,477,272 Hz (Colorburst NTSC * 6). Only the RATIOS matter to the
//embedded core: smp.frequency = apu/12, the step multiplies by cpu.frequency.
static constexpr double kApuFrequency = 32040.0 * 768.0;   //24,606,720 Hz
static constexpr double kCpuFrequency = 315.0 / 88.0 * 1'000'000.0 * 6.0; //21,477,272.7 Hz

struct CoreThread;  //apu/smp.hpp (clock members shared by the host loop)

}

#include "../spc700/spc700.hpp"
#include "smp.hpp"
#include "dsp.hpp"

namespace SuperFamicom {

//the two singletons (upstream: defined in smp.cpp / dsp.cpp)
//extern SMP smp;  (in smp.hpp)
//extern DSP dsp;  (in dsp.hpp)

//host clock model: CoreThread instance standing in for the 65816's Thread;
//SMP::step() does `clock += clocks * (uint64_t)cpu.frequency` — upstream
//reads `cpu.frequency` (the CPU Thread member). Here it reads cpuThread.frequency.
//Defined in soe_audio.cpp.
extern CoreThread& cpuThreadRef;

}

//SMP::step() references `cpu.frequency`; upstream SMP sees the CPU via the
//extern cpu singleton. We do NOT embed the 65816 — so smp.cpp's timing.cpp
//needs a `cpu` symbol. Provide a minimal stand-in struct whose `frequency`
//reads cpuThreadRef.frequency (same value the upstream CPU thread carried).
namespace SuperFamicom {
  struct CpuStandIn {
    CoreThread thread;
    const uint32_t& frequency = thread.frequency;
  };
  extern CpuStandIn cpu;
}
