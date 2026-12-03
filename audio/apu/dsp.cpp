//M090: embedded copy of bsnes v115 sfc/dsp/dsp.cpp @ 8e80d2f8a.
//Deltas from upstream:
//  - `#include <sfc/sfc.hpp>` -> `#include "soe_audio_core.hpp"`
//  - DSP::main(): stream->sample() -> soe_audio::sink->sample(); the sink
//    takes the RAW int16 pair the SPC_DSP produced (samplebuffer[n+0],
//    samplebuffer[n+1] — soe_audio::SampleSink is stereo s16 interleaved).
//    port-088: the first form here kept upstream's float conversion
//    (v / 32768.0f) before the call, so every sample truncated to 0 at the
//    call site (float -> int16); the conversion is dropped and the pair is
//    passed as-is, exactly what bsnes hands its own audio stream;
//    configuration.hacks.dsp.fast -> soe_audio::Config::dsp_fast;
//    system.runAhead gate dropped (no run-ahead in the embedded core)
//  - DSP::power(): Emulator::audio.createStream -> sink rate note
//    (host owns the 32040 Hz rate); configuration.hacks -> Config
//  - DSP::write(): configuration.hacks.dsp.echoShadow -> Config
//Everything below the deltas is otherwise byte-faithful to upstream v115.

#include "soe_audio_core.hpp"

namespace SuperFamicom {

DSP dsp;

auto DSP::main() -> void {
  if(!soe_audio::Config::dsp_fast) {
    spc_dsp.run(1);
    clock += 2;
  } else {
    spc_dsp.run(32);
    clock += 2 * 32;
  }

  int count = spc_dsp.sample_count();
  if(count > 0) {
    for(uint n = 0; n < count; n += 2) {
      if(soe_audio::sink) soe_audio::sink->sample(samplebuffer[n + 0], samplebuffer[n + 1]);
    }
    spc_dsp.set_output(samplebuffer, 8192);
  }
}

auto DSP::read(uint8 address) -> uint8 {
  return spc_dsp.read(address);
}

auto DSP::write(uint8 address, uint8 data) -> void {
  if(soe_audio::Config::dsp_echoShadow) {
    if(address == 0x6c && (data & 0x20)) {
      memset(echoram, 0x00, 65536);
    }
  }

  spc_dsp.write(address, data);
}

auto DSP::load() -> bool {
  return true;
}

auto DSP::power(bool reset) -> void {
  clock = 0;
  //upstream: stream = Emulator::audio.createStream(2, system.apuFrequency() / 768.0);
  //the host owns the stream; rate = kApuFrequency / 768.0 = 32040.0 * 768 / 768

  if(!reset) {
    if(!soe_audio::Config::dsp_echoShadow) {
      spc_dsp.init(apuram, apuram);
    } else {
      memset(echoram, 0x00, 65536);
      spc_dsp.init(apuram, echoram);
    }
    spc_dsp.reset();
    spc_dsp.set_output(samplebuffer, 8192);
  } else {
    spc_dsp.soft_reset();
    spc_dsp.set_output(samplebuffer, 8192);
  }

  if(soe_audio::Config::hotfixes) {
    //Magical Drop (Japan) hotfix — Config::hotfixes is false in this module;
    //branch kept byte-faithful minus the cartridge headerTitle() reach-in
    //(the embedded core has no cartridge). See README "deltas".
  }
}

auto DSP::mute() -> bool {
  return spc_dsp.mute();
}

}
