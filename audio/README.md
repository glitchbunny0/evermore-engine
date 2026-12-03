# soe-port audio — embedded SPC700 APU core (bsnes v115 smp + dsp)

Mission M090 (wave L): the bsnes SPC700 CPU (smp) + DSP cores, embedded in
soe-port as a self-contained C++17 static library with a flat host-clock
layer. This is the "wave B" audio strategy (decision 2aee34d: B now, A
later, C never) — early, perfect, oracle-diffable audio: the oracle IS
bsnes, so a ported core is frame-diffable on DSP registers.

## Provenance (law: upstream origin recorded here; nothing else comes along)

- Source of record: the upstream bsnes tree (byuu/bsnes), tag `v115`,
  commit `8e80d2f8a43e34a82931e25143b279e5fbcfaedc` (git describe = v115).
- Copied one-way, bsnes -> this directory (the oracle tree stays pristine):
  - `spc700/`   <- `bsnes/processor/spc700/` (7 files, verbatim; the unused
    `disassemble` declaration removed — the only member needing nall::string;
    its definition lives in the oracle, not here)
  - `apu/`      <- `bsnes/sfc/smp/` (smp core) + `bsnes/sfc/dsp/` glue +
    `SPC_DSP.{h,cpp}` + `blargg_*` headers (verbatim except the two deltas
    below)
  - `LICENSE-bsnes.txt` <- upstream GPLv3 license text, md5
    `1ebbd3e34237af26da5dc08a4e440464`
- Build deltas (also in the "deltas" header block of each affected file):
  1. Thread/Scheduler/libco coroutine machinery REPLACED by `host/` — a
     flat host clock reproducing the upstream debit/credit law exactly
     (`host/soe_audio.cpp` header comment documents the contract).
  2. `SPC_DSP.cpp`: the single `configuration.hacks.dsp.cubic` read became
     a compile-time constant (false = the bsnes default; accuracy DSP only).
  3. `blargg_config.h`: `#define HAVE_STDINT_H 1` (host toolchain).
  4. `smp.hpp` split-TU law: `inline` dropped on out-of-line member
     definitions GCC 15 would otherwise discard (semantics unchanged).
- NO other bsnes code is used or included. The 65816 CPU, PPU, and the
  entropy source stay in the oracle; the APU here is a closed system once
  RAM + ports + IPL are set (no RNG anywhere in smp/dsp/SPC_DSP).

## Layout

- `spc700/` — SPC700 CPU core (processor core, byte-faithful).
- `apu/` — SMP (APU wrapper: memory, io, timers, DSP glue, serialization).
- `host/` — soe_audio host layer: flat clock, C API (`soe_audio.h`),
  nall primitives shim. The C API is GDExtension-shaped; the Godot binding
  is a later lane. Port writes (`soe_audio_port_write`) are the APU-port
  boundary ($2140-$2143 == ports 0-3) per 2aee34d.
- `tools/` — receipt drivers + the extract law:
  - `extract_driver_image.py` — regenerates the M067/M069 boot inputs
    (212-B stub + 6,112-B driver image + IPL ROM) from the user's own ROM.
    CODE is the committed artifact; data never is (the
    prepare_web_corpus.py law). The ROM itself never enters any repo.
  - `boot_run.cpp` — U2 boot receipt driver (bounded run, PC-trace digest).
  - `parity_run.cpp` — U3 parity driver (r1 start-state, r3 K-stream
    replay).
  - `extract_state_sections.py` — pulls the smp+dsp serializer sections
    from an oracle `--state-save-at-hit` capture.
  - `parity_diff.py` — itemized spcram/DSP-register diff -> JSON verdict.
  - `selftest.cpp` — synthetic IPL + JMP-self bootability check.
- `tools_verify.sh` — one-command verify (M085 pattern): build, extract,
  selftest, boot determinism pair, oracle parity epoch. Exit 0 = all gates.
- Receipts: `~/.local/share/evermore/receipts/mission-090/` (u1/u2/u3/
  verify subdirs; the verify log ends `VERIFY: PASS`).

## License

GPLv3 (see LICENSE-bsnes.txt). soe-port ships GPL-compatible by plan
(decision 2aee34d); no relicensing of anything existing. This directory is
derived from bsnes v115 and carries the same license.


---

## M092 append (2026-10-14, wave M) — epoch sweep + hook contract

New since M090 (all additive; nothing above rewritten):

- `docs/apu-port-hooks.md` — the Godot-facing APU-port boundary contract
  (measured write volumes/ordering law, instruction-vs-clock coordinates,
  the M092 phase law, the binding checklist).
- `tools/verify_epochs.sh` — one-command epoch-sweep verify: build, ROM-
  gated extract, selftest, boot determinism pair, M090 f377 parity gate
  (re-derived), beyond-boot oracle captures ×2 (B2 f1000 hit#35441,
  B3 f1099 hit#42084; named SKIP when the instrument clone is absent —
  negative-control law), embedded replays ×2 + itemized diffs.
  VERIFY: PASS exit 0; the skip control log banked.
- `tools/state_probe.cpp`, `tools/replay_dbg.cpp` — receipt/debug drivers
  (splice + row-window replay with per-instruction PC trace; Makefile
  targets).
- `tools/parity_run.cpp` hit-row parse law: `hit <frame> <K>` — K is the
  THIRD token (M090 parsed the frame; its only in-window hit row absorbed
  the overshoot via the hook halt). True-K semantics + boundary counting
  preserve every M090 gate (tools_verify.sh re-run: VERIFY PASS, boot
  trace md5 c3797808… reproduces the banked value).
- `tools/extract_state_sections.py --anchor-prefix N` — post-boot apuram
  carries runtime-mutated driver bytes (12 B at $1087/$1687-class cells);
  anchor on the untouched image head (N=2304).
- M092 finding (see soe-re docs/mission-092 CP2): beyond-boot full-stream
  replay diverges by a bounded, localized amount — timer stage0 phase
  drifts +16 ticks across one 95-instruction poll window (first divergent
  store `MOV $0105,A` at $148F, instr 69/95); f377 remains byte-exact.
  Contract consequence documented in docs/apu-port-hooks.md §4.
- Receipts: ~/.local/share/evermore/receipts/mission-092/ (u1-oracle,
  u2-replay, instrument, verify; ROM md5 law quoted in every log).

---

## port-081 append (2026-10-30) — chipref: the embedded chip against the original's chip

New: `chipref/` (see `chipref/README.md`) — a passive capture patch for the
oracle, a replay tool, a compare tool and synthetic tests. The replay powers
the chip with the TRUE IPL bytes and zero APU RAM (no patched reset vector,
no preloaded blocks: the boot runs through the ports) and lands every
recorded CPU->APU write before the SMP instruction it latched inside.

Host changes (`host/`, all additive for existing callers):

- `Config::dsp_fast` is runtime-settable; `soe_audio_set_dsp_fast(int)`
  selects bsnes' `Hacks/DSP/Fast` batching (the oracle's mode). The module
  default is unchanged (run(1)); the replay sets fast mode.
- `soe_audio_point_blob()` — the comparison-point record (smp serializer
  bytes, APU RAM, DSP clock, SPC_DSP state).
- `soe_audio_spc_peek()` — side-effect-free SPC bus peek (the replay refuses
  STOP/SLEEP before they run).

Findings (receipts `~/.local/share/evermore/v3/receipts/port-081/`): the
M125 ENDX onset is the DSP batching mode (run(1) here vs run(32) in the
oracle); the old `hit <frame> <K>` landing (after instruction N) diverges
right after the boot uploads begin. The M090 boot law (`tools/boot_run.cpp`)
stays for its own gates; chipref does not use it except as a negative control
(`chipref_replay --old-boot-law`).
