#pragma once

// soe-port audio module — public C API (M090).
// GDExtension-shaped: flat C functions over the embedded SPC700 core so the
// Godot binding (later lane) and the receipt drivers (ctypes) share one
// boundary. All state lives in the module singleton (one APU instance).

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

//power on: iplrom64 = 64-byte Sanyo IPL image (host ROM pipeline);
//apuram64k = optional initial APU RAM (NULL = zeros). Deterministic.
void soe_audio_power(const uint8_t* iplrom64, const uint8_t* apuram64k);

//CPU->APU port boundary ($2140-$2143 == ports 0-3). Order-sensitive:
//call only when the SMP is current (advance first) — the upstream
//CPU::writeAPU ordering (synchronizeSMP then write).
void soe_audio_port_write(uint8_t port, uint8_t value);
uint8_t soe_audio_port_read(uint8_t port);

//advance the SMP by `cycles` SMP-clock cycles (one 65816 cycle debits
//smp.frequency = kApuFrequency/12 = 2,050,560 SMP clocks... in upstream
//units: CPU::step debits Clocks * smp.frequency per CPU clock pair)
void soe_audio_advance(int64_t cycles);

//instruction-quantum run (M090 U3 r3): execute exactly `instructions`
//SPC700 instruction boundaries (hook-checked) — the replay quantum the
//oracle capture stamps (K per port-write row). Returns like soe_audio_run.
int soe_audio_run_instructions(uint64_t instructions);

//bounded run: advance until `cycles` consumed or halt; returns
// 0 = budget consumed, 1 = spc breakpoint halt (hook), 2 = SPC wait/stop,
// -1 = not powered. Resumable (state intact).
int soe_audio_run(int64_t cycles);

//receipt/parity accessors (M067 accessor law)
void soe_audio_spcram(uint8_t* out64k);
void soe_audio_dspregs(uint8_t* out128);
void soe_audio_spc_state(uint16_t* pc, uint8_t* a, uint8_t* x, uint8_t* y,
                         uint8_t* s, uint8_t* p);
int64_t soe_audio_cycle_clock(void);
uint64_t soe_audio_instruction_count(void);

//port-traffic log (armed windows; cycle = smp.clock at the write)
void soe_audio_port_log_arm(int arm);
uint32_t soe_audio_port_log_count(void);
void soe_audio_port_log_get(uint32_t index, uint64_t* cycle, uint8_t* port, uint8_t* value);

//state save/load (deterministic byte layout; capacity from state_size)
uint32_t soe_audio_state_size(void);
int soe_audio_state_save(uint8_t* out, uint32_t cap);
int soe_audio_state_load(const uint8_t* data, uint32_t size);

//DSP batching mode (port-081 chipref): 1 = bsnes' default Hacks/DSP/Fast
//(spc_dsp.run(32) per DSP::main, the oracle's mode), 0 = run(1) (module
//default). Call before soe_audio_power; returns the previous mode.
int soe_audio_set_dsp_fast(int fast);

//comparison-point blob (port-081 chipref), the layout the chipref oracle
//instrument writes: smp.serialize bytes, then dsp.serialize bytes minus the
//samplebuffer (APU RAM 65,536 B, DSP clock 8 B, SPC_DSP state 640 B whose
//first 128 B are the DSP registers). Returns total bytes (0 = cap too small).
uint32_t soe_audio_point_blob(uint8_t* out, uint32_t cap, uint32_t* smpLen, uint32_t* dspLen);

//side-effect-free SPC700 bus peek (port-081 chipref): SMP::readDisassembler
//(APU RAM with the IPL window at $FFC0 while enabled; $00F0-$00FF read 0).
//The replay uses it to refuse STOP ($FF) and SLEEP ($EF) before they run:
//the verbatim core spins inside those instructions while synchronizing() is
//false, and the flat host never synchronizes.
uint8_t soe_audio_spc_peek(uint16_t addr);

//bounded instruction run (port-086): soe_audio_run_instructions with a stall
//guard. The verbatim core has exactly two loops that never end on the flat
//host: SPC700::instructionStop and SPC700::instructionWait spin while
//synchronizing() is false (always, here). Both keep the DSP running, so the
//guard counts the DSP's output samples inside ONE instruction; past
//`sampleLimit` it ends the spin (clears the core's stop/wait flags so the
//instruction returns) and the run returns 3 with the stalled instruction's
//address in *stallPc. The chip is then off the original's path: the caller
//must not run it again. Returns 0 budget consumed, 1 hook halt, 2 wait/stop
//flag left set, 3 stalled (guard fired), -1 not powered. sampleLimit 0 =
//no guard (exactly soe_audio_run_instructions). Existing calls unchanged.
int soe_audio_run_bounded(uint64_t instructions, uint32_t sampleLimit, uint16_t* stallPc);
//the most DSP samples one instruction produced in bounded runs (guard on)
//since the module was loaded (a diagnostic: how far below the limit
//ordinary instructions stay)
uint32_t soe_audio_guard_max_samples(void);

//sample tap (port-090): a sample sink that keeps every stereo sample the DSP
//hands its sink, in order. Installed with soe_audio_tap_arm(1) (the current
//sink, if any, keeps getting every sample through the tap); a bounded run's
//stall guard sits in front of it and forwards, so the tap sees exactly the
//samples the chip made. Every tapped pair goes to a FIFO the host drains
//(soe_audio_tap_read, any thread: the FIFO is locked) and, when a dump file
//is open, to that file as int16 left, int16 right, little-endian.
//arm(1) clears the counters and the FIFO; arm(0) removes the tap (the dump
//file is closed). Returns 0, or -1 when the tap is not installed and on==0.
int soe_audio_tap_arm(int on);
//open the raw dump file (path NULL or "" closes it, flushing). 0 ok, -1 failed.
int soe_audio_tap_dump(const char* path);
//pairs tapped since arm(1); pairs not yet read from the FIFO
uint64_t soe_audio_tap_total(void);
uint64_t soe_audio_tap_pending(void);
//read up to maxPairs pairs (interleaved left, right) from the FIFO, oldest
//first; returns the pairs read
uint32_t soe_audio_tap_read(int16_t* out, uint32_t maxPairs);

//host hook installation (NULL clears). spcInstruction returns true to halt.
void soe_audio_set_hooks(void* portWrite, void* portRead, void* spcInstruction);
void soe_audio_set_sink(void* sink);

#ifdef __cplusplus
}
#endif
