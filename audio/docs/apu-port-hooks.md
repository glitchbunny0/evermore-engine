# APU-port hook surface — the Godot-facing contract (M092)

Status: M092 wave M. Owner: soe-port/audio. License: GPLv3 (module law,
LICENSE-bsnes.txt). Append-only after this document lands; M090's landed
history is never rewritten.

This document is the CONTRACT for the boundary between a game-side 65816
core (today: the bsnes oracle; in the Godot port: the gdvm CPU lane) and
the embedded SPC700 APU module (`soe-port/audio`, M090). It replaces
folklore with measured law. Every number below is re-derivable from the
receipt commands in §6 (mission-092 receipts).

## 1. The boundary

One direction matters for the host:

    65816 core --(writes $2140-$2143)--> embedded APU  ==  soe_audio_port_write()

The reverse direction (SPC -> CPU, ports $F4-$F7 as seen by the CPU,
`soe_audio_port_read()`) exists but the driver's audio protocol does not
use it as a data path in the observed epochs; the CPU reads $2140-$2143
in compare loops (`sta $2140 / cmp $2140 / bne` ack-polls, M090 CP6).

The C API (host/soe_audio.h, M090):

    void soe_audio_port_write(uint8_t port, uint8_t value);  // ports 0-3
    uint8_t soe_audio_port_read(uint8_t port);

ORDERING LAW (M090): call only when the SMP is current — advance first;
the upstream CPU::writeAPU order is synchronizeSMP then write.

## 2. What the game actually writes (measured, M092)

From power to attract frame 1000 (B2-a port log, 85,592 CPU->APU writes):

- $2140 (port 0): 42,335 writes — the COMMAND/address lane.
- $2141 (port 1): 42,335 writes — the DATA lane.
- $2142/$2143 (ports 2/3): 461 writes each — the BOOT upload path
  (M069 §10b block transfer) and rare wide operands.
- $2140->$2141 arrive consecutively (addr,data pair) 41,888 of 42,335
  times (98.97%): the driver's command surface is two-port pairs.
- Write volume: ~148 writes/frame once music is running (the pair at
  $F4/$F5 carries the per-tick command stream; M072's NOTE/event decode
  is the wave-A follow-up and is NOT needed to forward the traffic).

Contract for a Godot host: forward ALL $2140-$2143 byte writes, in order,
with `soe_audio_port_write`. There is no command vocabulary to implement
on the host side — the embedded driver parses the bytes.

## 3. The ordering/currency law (what "correct" means)

The APU is a closed system given (a) RAM+IPL+reset vector (M090 extract
law), (b) the CPU->APU write stream, (c) elapsed SMP cycles. The two
coordinates are NOT interchangeable:

- INSTRUCTION coordinate: `soe_audio_run_instructions(k)` — execute
  exactly k SPC700 instruction starts. This is the replay quantum the
  oracle stamps (`<clock> <port> <val> <K>` rows; K = instruction starts
  since the previous row). Deterministic, splice-replayable.
- CLOCK coordinate: `soe_audio_advance(cycles)` — 65816 master cycles
  debit `smp.frequency` APU ticks (upstream CPU::step law). Required for
  real-time pacing (one frame = 425,568 PAL master cycles... per the
  M090 host header: 20,505,600 SMP ticks per frame PAL).

For interactive Godot use: advance by frame budget, delivering the
frame's port writes at their logged instruction instants (the K-stream
IS the schedule). For receipt/replay use: instruction coordinate only.

## 4. The phase law (M092's falsification — read before trusting
instruction-quantum replay past the boot epoch)

The M092 sweep proved: (a) the f377 boot boundary replays byte-exact
(128/128 DSP + 65,536/65,536 RAM, this run AND the M090 gate); (b)
beyond-boot boundaries (f1000 attract-music, f1099 mid-song) DO NOT:
9,444 / 9,526 spcram bytes and 5 / 7 dspregs differ at identical
instruction counts. Localized by per-instruction PC/register traces +
field-wise timer-state decode (mission-092 CP2):

- The first divergence is ONE store (`MOV $0105,A` at driver $148F,
  window instr 69 of 95) after 68 instruction+register-identical steps.
- At the same boundary the SMP timer stage0 phases differ by exactly
  +16 ticks on every timer (oracle 82 vs embed 146 on t0/t1; 2 vs 12 on
  t2): the sub-instruction wait-state charge of some access differs
  between the oracle's coroutine scheduler and the flat host clock.
- Timer phase feeds the driver's tick cells ($0064 class) and the DSP
  register write fed by them ($3D); from there the divergence BOUNDS
  (~9.5 kB spcram, ≤7 dspregs — it does not cascade to chaos).

CONSEQUENCE FOR THE HOST CONTRACT: instruction-quantum replay of a
CPU->APU stream is exact through the boot epoch and APPROXIMATE past it.
A host that (i) runs the embedded APU as the live audio device (drives
it by clock, feeds port writes as the CPU issues them) never observes
this problem — the APU is self-consistent; the divergence only exists
between TWO APU instances replaying ONE stream. Hosts that diff two
instances for verification must treat post-boot timer phase as part of
the state and diff with the CP2-localized tolerance, or gate on the
boot boundary (the M090 law).

## 5. The hook surface (what the Godot binding implements)

Minimal live binding (decision 2aee34d shape):

1. `soe_audio_power(ipl, ram)` once at boot with the extract-law inputs.
2. Per 65816 store to $2140-$2143: `soe_audio_port_write`.
3. Per 65816 cycle batch (frame slice): `soe_audio_advance`.
4. Audio out: the DSP sample pull is OUT OF SCOPE for M092 (the module
   renders on demand; M090 did not gate on sound). The binding may pull
   DSP output at its own cadence — the APU state machine is independent
   of the audio sink.
5. NEVER call `soe_audio_port_read` for protocol purposes in these
   epochs; the CPU-side compare loops are the 65816 core's business.

Debug/receipt extras (already in the C API): port log arm/get
(`soe_audio_port_log_*`), state save/load (byte layout = the M090
serializer layout, 82,655 B), instruction counter, SPC context.

## 6. Receipts

- mission-092/u1-oracle/: B2-a/B2-b, B3-a/B3-b port logs + boundary
  dumps + states + sections (determinism pairs byte-identical); scout
  row map.
- mission-092/u2-replay/: the E-series diffs (B2/B3 falsification JSONs
  + the H46→H52 bisection chain incl. the H50-IDENTICAL and H51
  first-divergence artifacts), M20k/F20082 splice-integrity receipts.
- mission-092/instrument/: the oracle-clone trace patches' rebuild log;
  the patched binary re-derives M090's banked C3.ports md5
  ec81446c6aea845e0f0fdc5925746734 byte-identically (tracing off).
- mission-092/verify/: the one-command harness log (see §7 of the
  mission doc; M090 gates re-run inside).

## 7. The Godot host (M095, wave N — dated 2026-10-14)

Status: LANDED + VERIFIED (mission-095). The Godot side of this
contract exists and is gated: `audio/godot-host/` (see its README for
origin + GPL posture; the embedded bsnes core files are untouched —
the extension consumes the module per the law below). One-command
proof: `audio/tools_verify.sh` gates [6/7]+[7/7] (appended, M095
appendix; PASS exit 0 with zero SKIPs on this host; named SKIP when
the Godot binary/godot-cpp checkout is absent — negative-control
re-run receipted in mission-095).

### 7.1 What the host implements (the call sequence)

Binding mechanism = GDExtension (godot-cpp), exactly as this file and
the M090 header pre-declared ("GDExtension-shaped ... so the Godot
binding (later lane) and the receipt drivers share one boundary"). NO
new binding mechanism was invented; apu/ + spc700/ are consumed
read-only (see D3 for the one build-level consequence).

1. `SoeAudio.power(ipl64, ram64k)` — once per epoch under test, with
   the M090 extract-law inputs (boot-in/ regenerated from the
   ROM-md5-gated extract; the driver image is never a committed blob).
2. `SoeAudio.port_write(port, value)` — forward ALL $2140-$2143 bytes,
   in order (§2; no host-side command vocabulary).
3. `SoeAudio.run_instructions(k)` — the instruction coordinate (§3):
   the oracle K-stream IS the schedule. The receipt/replay path uses
   instruction quanta only; the boot epoch uses `SoeAudio.run(cycles)`
   (the CLOCK coordinate), mirroring boot_run.cpp.
4. `SoeAudio.spcram() / dspregs() / spc_state() / state_save()` —
   receipt accessors; dumps are byte-comparable with the C drivers'
   outputs (same M090 serializer layout).
5. The r3 splice method (§4's replay discipline), mirrored in
   `project/scripts/host_driver.gd`: state blob assembled
   smp@0/dsp@75/cpuThread@87 (see D1), rows after the last
   `hit <splice_frame>` marker replayed K-first (third-token parse
   law), port/value fields parsed as HEX, `eof` tails via strtoull
   head semantics, WAI/STP rc=2 aborts the receipt.
6. Epoch equality is checked by REUSED tooling: the Godot dumps are
   compared with `audio/tools/parity_diff.py` (oracle context) and
   byte-md5 against the C-driver references (embed context) — the
   compare tools are not re-written on the Godot side.

Verified epochs (all byte-identical to the C-driver states; determinism
pairs in mission-095 receipts): BOOT (== M090 u2 gate), f377 (== the
E-gate state that parity_diff verdicts IDENTICAL to the oracle:
128/128 DSP + 65,536/65,536 RAM), B2 attract song-join f1000 (== the
fresh E-B2 embed replay; embed-vs-oracle remains the §4 bounded
divergence — Godot reproduces the EMBED-proven state exactly).

### 7.2 Contract deviations — FINDINGS (documented, not absorbed)

- D1 (state-splice layout): the M090 state blob is
  [smp 75][dsp 82568][cpuThread 12] = 82,655 B while the extract tool
  emits an 82-B smp section; the splice overlays smp[75..81] with the
  dsp head and zeroes the cpuThread tail — exactly what parity_run.cpp
  does, now WRITTEN here because a second (GDScript) implementation
  needed it as law.
- D2 (integer width): GDScript ints are signed 64-bit; port/value
  cross the extension as ints and are cast to uint8_t at the C
  boundary. Lane order and byte semantics unchanged.
- D3 (static-lib linkage): libsoe_audio.a is built non-PIC (M090 serves
  static receipt binaries), so "the future GDExtension links this
  static lib" (the M090 Makefile comment) is NOT achievable as-is. The
  extension build compiles the module's UNMODIFIED sources (the exact
  Makefile list) with -fPIC instead; the M090 Makefile is landed
  history and was not modified. Follow-up (a NEW decision, deliberately
  not taken here): give the module a PIC flavor so the extension can
  link the library directly.
- D4 (boot coordinate agreement): `soe_audio_run(71,590,453)` (CLOCK
  coordinate) lands byte-identically to the C boot gate — the two
  coordinates agree at the boot epoch. §3's "not interchangeable"
  caveat stands for replay past boot; boot is the special case both
  drivers share.
- Host build notes (receipted, not source changes): this host needed
  `use_static_cpp=no` (Fedora ships no libstdc++.a) and godot-cpp 4.4
  branch (register_initializer API; the pre-4.3 init-array ctor is
  gone). The full build/run command set lives in the mission-095
  receipts README.

### 7.3 Mission-095 receipt pointers

- ~/.local/share/evermore/receipts/mission-095/ — identity, commands,
  gate results, determinism md5 pairs (7/7 files x2 from-zero runs),
  D1–D4.
- audio/tools_verify.sh M095 appendix — the appended gate ([6/7]+[7/7])
  with named-SKIP negative control; M090/M092 gates re-run PASS in the
  same command.

## 8. The Godot host at the song-join epochs (M098, wave O — dated
## 2026-10-15)

Status: LANDED + VERIFIED (mission-098). The M095 host driver gained an
appended gate (host_driver.gd gate 4, env `SOE_M098_BOUNDS`) that replays
the M098 deep song-join K-streams through the SAME SoeAudio GDExtension,
the SAME f325 splice (D1) and the SAME parse laws — no new binding
mechanism. tools_verify.sh gained the M098 appendix (gates [8/9]+[9/9];
named SKIP when the oracle binary / capture tree / Godot host is absent).
Epoch table (boundary → host receipt → equality verdict; full receipts in
mission-098):

| boundary (epoch, M089 §3.2 join) | oracle capture (pair md5 spcram) | host receipt (spcram/dspregs md5) | host==harness | harness-vs-oracle (phase law) |
|---|---|---|---|---|
| B4 attract-credits f2700 (song $24=36, joined f2614) | 239bbe8a97b8… | d7f015f19e28… / baca57269876… | BYTE-IDENTICAL x2 runs | DIVERGENT, bounded (20 spcram / 2 dspregs) |
| B5 name-entry f2900 (song $15=21, joined f2484) | 33262900096e… | 244caf81c319… / d25a0cdbdc90… | BYTE-IDENTICAL x2 runs | DIVERGENT, bounded (9,815 / 7) |
| B6 gameplay-early f4000 (song $1C=28, joined f3747) | f70bff6ef44b… | 1d90de203978… / 003fd72c1ac6… | BYTE-IDENTICAL x2 runs | DIVERGENT, bounded (9,684 / 7) |

Reading the table (the M092 phase law, still the governing text): the
host and the C harness are TWO APU instances replaying ONE oracle
K-stream — they agree BYTE-EXACTLY at every boundary (the
host==harness column; this is what the host proves, now across three
program joins beyond the first map). The harness-vs-oracle column is the
M092 CP2 falsification generalizing: instruction-quantum replay past the
boot epoch diverges on sub-instruction timer-phase accounting, the
divergence seeds at the driver's tick cells and BOUNDS at the voice/tick
register classes (~15% of RAM worst case, itemized JSONs retained). B4's
20-byte divergence is the phase law in its freshest form — the song-36
join's seq work had barely touched the phase-sensitive cells by f2700.
A full host==harness==oracle triangle holds at the BOOT epoch (f377,
re-proven this mission) and does NOT hold instruction-quantized past it
— unchanged law, now receipted at three more epochs.

- D5 (append law for the row guard): the M098 gate initially inherited
  gate 3's 200k-row guard and silently truncated the deep streams (B4
  251,630 / B5 268,310 / B6 384,050 rows after the f325 marker). The
  C-harness cross-check caught it (schedule sums mismatched); the fix
  mirrors the C r3 law (no row cap). Law: a host-side convenience guard
  must be re-derived per stream size, never inherited.

### 8.1 Mission-098 receipt pointers

- ~/.local/share/evermore/receipts/mission-098/ — README (commands +
  gate results), verify-full.log (32 PASS / 0 SKIP / VERIFY PASS exit 0),
  m092-rerun.log (M092 regression VERIFY PASS), negcon.log (the executed
  SKIP negative control), determinism md5 pairs, E-B4/B5/B6-diff.json
  itemized divergences.
- audio/tools_verify.sh M098 appendix — gates [8/9]+[9/9].

## 9. The kernel-loop scaffold (M108, wave S — dated 2026-10-16)

Status: LANDED (worker run; dispatcher commits). The M095 host
machinery, the M102 frame-diff harness, the M105-hardened judge and the
M092/M098 epoch inputs are composed into ONE re-runnable kernel-loop
execution — the ported SPC kernel loop ($0BF3 dispatcher boundaries)
driven through the SoeAudio GDExtension, digested per boundary under
the v1.1 contract, and judged port-vs-oracle by the untouched M105
judge. New files only (zero landed-file edits): `tools_kernel_loop.sh`
(the one-command entry), `godot-host/project/scripts/kernel_loop.gd`
(the host driver; `kernel_fnv_probe.gd` = the FNV-semantics probe),
`tools/kernel_loop_xcheck.py` (host-vs-harness D-stream comparator),
`tools/m108_kernel_negatives.sh` (fail-closed negatives).

### 9.1 What one command runs

    bash audio/tools_kernel_loop.sh            # env: SOE_M108_SCRATCH,
                                               # SOE_M108_N (700),
                                               # SOE_M108_RUNS (2)

  [1/6] preflight + build (harness binaries; the GDExtension .so per
        the README law if absent) ->
  [2/6] harness stage: `tools_frame_diff.sh` in its own scratch (gates
        1-8 verbatim; VERIFY PASS required) ->
  [3/6] host stage: `godot --headless` runs kernel_loop.gd over the
        harness union K-stream — same splice law (rows after the LAST
        `hit 325` marker), same row semantics as frame_loop, every
        $0BF3 boundary digested (v1.1: FNV-1a-64 over [boundary LE64,
        (pc<<16|y<<8|a) LE64, (x<<56|s<<48|p<<40|0x4D32) LE64, APU RAM
        65,536 B, DSP regs 128 B, smp span 75 B]) ->
  [4/6] x-check: host D-stream vs frame_loop D-stream, byte-for-byte ->
  [5/6] judged run: framediff_report.py (UNTOUCHED) on the HOST digest
        stream -> framediff-report-host.json; rc 0 + status complete +
        first_divergence.diagnosis IN the saved JSON (read back) ->
  [6/6] determinism pair: steps 2-5 re-run into a fresh scratch; 9
        receipts byte-compared ->
  [N]   negatives: the judged path fed deliberately wrong/missing host
        input must FAIL CLOSED (rc 3 ×2, byte-identical JSON pairs).

### 9.2 The hook law (what the host driver must mirror)

`soe_audio_run_instructions` (host/soe_audio.cpp) checks the hook at
EVERY instruction start of a run; K=0 runs check nothing; a fire never
halts and does not stop the K. kernel_loop.gd is that loop verbatim
({PC check; run_instructions(1)} × K). Two cheaper placements were
tried and falsified at the smoke window (receipted): post-row checks
and row-start checks with bulk-run writes both lose boundaries — an
arrival can fire MID-K of a WRITE row (the D22 lesson: an 81,639-K
quiet-span write row the oracle never logged as a hit row). ANY
bulk-run shortcut is prohibited in this driver.

### 9.3 First judged run (the acceptance run) — 2026-10-16

`bash tools_kernel_loop.sh`, N=700 (the M102 window, f326..f1025),
RUNS=2. Both runs every gate PASS; VERIFY PASS exit 0.

- Host kernel-loop run: 37,119 boundaries digested, 72,928 port
  writes, 110,044 union rows, 3,579,530 instructions, 0 aborts,
  0 failures — through the M095 GDExtension host.
- x-check: host D-stream BYTE-IDENTICAL to frame_loop's, 37,119
  D-lines, md5 98d5c8b4af247095a53c59d04c3a9e88 BOTH sides, both runs.
- Judged run on the HOST stream: status=complete, 0/700 identical,
  700 divergent, first divergence frame 326 (B22) — the same honest
  negative the M102/M105 banked, now through the Godot host. Diagnosis
  (IN the saved report JSON): apuram IDENTICAL, dspregs IDENTICAL,
  spc-regs MATCH (pc=0BF3 YA=1002 X=00 S=F2 P=01 both sides), smp-span
  9/75 bytes differ (first-diff byte 20) — the v1.1 contract frames
  this as scheduler-identical-state divergence, UNCHANGED (v2 re-frame
  is a dispatcher decision, out of lane).
- Determinism pair: 9/9 receipts byte-identical across the two
  independent runs (framemap, tmap, union, odigest, both D-streams,
  harness report, host report, host kloop JSON, host-judged report;
  the host-judged report md5 equals the harness's own:
  3a6d42afe6dee0e449036c7ed2562b86).
- Negatives: fixA-missing-port (host stream absent -> 700 missing-port
  rows, frames 326..1025, rc 3 ×2) and fixB-wrong-boundary (the D-line
  at B22 removed + a B21 bait carrying the ORACLE digest of B22 — the
  pre-hardening substitution bait -> 51 port-boundary-miss rows at
  f326..f376, 649 divergent, 0 identical, rc 3 ×2): the scaffold fails
  closed under the judge, never substitutes.
- No-regression: tools_verify.sh fresh OUT_DIR — TV_RC=0, 33 PASS,
  0 SKIP.

Known window constraint (named, not fixed — wrapper law): the certified
harness cannot produce a judged union at every N — sparse window edges
can starve the tail segment (N=8 and N=100 smoke refusals receipted;
evidence for the already-named M105 "sparse-window heuristic" finding).
Dense windows and the N=700 default are unaffected.

### 9.4 Receipts

- ~/.local/share/evermore/receipts/mission-108/ — scaffold-run.log (the
  gate log), run1/ + run2/ (harness/framemap+tmap+union+odigest+both
  reports, host/godot.log+P.framedigest+P.kloop.json, judge report,
  xcheck+judge logs), neg/ (fixture streams + judge logs + report
  pairs), claims.txt (the deriving script's output), derive_numbers.py
  (every numeric claim above is script-derived from these files),
  MD5SUMS, fnv-probe.log, smoke50-xcheck.log, smoke refusals,
  verify-final.log.
- Re-execution: the entry command above from a clean soe-port checkout
  (godot + godot-cpp per the M095 README provision, oracle instrument
  and ROM at the certified paths).

## 10. The dual v1.1/v2 judge + the first judged dual kernel-loop run
### (M112, wave U — dated 2026-10-16)

Status: LANDED (worker run; dispatcher commits). BLA-187 option (a): the
M105 judge gains a second, informative "musical-state" verdict (v2)
alongside the banked v1.1 "scheduler-identical" verdict — both computed
by the same judge in one run, both fail-closed; nothing banked is
re-framed.

Contract. The v2 recipe is the v1.1 digest with the smp span reduced to
the 55 retained bytes of pan75 — excluding exactly
{20..27, 54..57, 61..64, 68..71} = CoreThread::clock i64 (8 B) + the
three timer stage u32s (12 B), the scheduler-internal fields BLA-187
authorizes (layout pinned from apu/serialization.cpp field order + the
banked mission-102 B22 spans: all 9 receipted divergent bytes lie inside
the exclusion set). Retained in v2: SPC regs, CoreThread::frequency,
clockCounter/dspCounter, ALL io regs, timer line/enable/target, apuram,
dspregs. A timer line-bit authorization ruling (the B73+ line-bit skew —
see the run result) is named follow-up, not self-authorized.

Entry point (one command; gates [1/7]..[7/7] + negatives):
  SOE_M112_SCRATCH=<dir> bash audio/tools_kernel_loop_dual.sh
with SOE_M112_N (default 700 = the M102 window), RUNS=2. Stage map:
harness stage (tools_frame_diff.sh gates verbatim) -> oracle v2 digests
(tools/m112_oracle_v2digests.py -> osegs/odigest2.txt) -> port v2 replay
(frame_loop with SOE_FRAME_LOOP_V2; GATE: the fresh v1 stream
byte-identical to the harness's own AND to the banked M108 receipt
98d5c8b4af247095a53c59d04c3a9e88) -> host dual stage (kernel_loop.gd
with SOE_KL_V2=1 -> <prefix>.framedigest2 D2 lines) -> BOTH x-checks
(untouched kernel_loop_xcheck.py, v1 + v2) -> the dual judge on BOTH
scratches (framediff_report.py with SOE_FRAMEDIFF_V2=1; reports must be
byte-identical) -> determinism pair (13 receipts) -> negatives.

Files (M112, all new or additive-env-gated; default behaviors of the
landed files are byte-identical): tools_kernel_loop_dual.sh (NEW,
entry), tools/m112_oracle_v2digests.py (NEW), tools/m112_dual_negatives
.sh (NEW, 4 deciding fixtures x2 byte-identical each), tools/digest_pan
.cpp (optional 9th arg "v2"), tools/frame_loop.cpp (optional env
SOE_FRAME_LOOP_V2 -> D2 stream), godot-host/project/scripts/kernel_loop
.gd (optional env SOE_KL_V2=1), tools/framediff_report.py (optional env
SOE_FRAMEDIFF_V2=1: top-level "v2" block + per-row "v2_*" columns +
"v1_status", both columns fail-closed rc 3, v2 diagnosis with
reduced-span + full-span excluded/RETAINED offset classification).

First judged dual run (this mission's receipts; every number below is
printed by derive_numbers.py reading the receipts = claims.txt):
- v1.1 column: complete, 0/700 identical, 700 divergent, first divergence
  f326 (B22), diagnosis in the saved JSON — the banked honest negative,
  unchanged (the harness's own P.framedigest, the port2 replay and the
  host run all digest md5 98d5c8b4af247095a53c59d04c3a9e88, == banked).
- v2 column: complete, 59/700 identical, 641 divergent, first v2
  divergence f385 (B73). The musical-state agreement holds exactly for
  f326..f384; the first non-zero v2 match result is in.
- Falsification receipted (v2.first_divergence.v2_diagnosis +
  mission-112/onset-diag.log): at B73 the retained surfaces diverge two
  ways — (a) the timer line bits [58,65,72] (sampling skew of the
  scheduler-internal comparator flip; outside the authorized exclusion,
  named follow-up) and (b) apuram 2/65536 + dspregs 1/128 bytes — REAL
  driver-visible divergence onsetting at f385 (f384 B44 still fully
  identical; f409 shows boundary-instant SPC-reg skew from IRQ
  placement, f408/f410 regs match again). This supersedes the M102 CP3
  probe-set wording ("architectural surfaces agree at every boundary
  probed") with a dated, receipted onset; the M102 files are untouched.
- Negatives x4 (each judge-run x2, byte-identical): fixA absent port
  streams -> BOTH columns fail closed (rc 3; missing-port x700 +
  missing-v2-port x700); fixB the substitution bait at b0-1 -> detected
  in BOTH columns (51 boundary-miss rows at B22 each, never
  substitution); fixC one apuram byte flipped at f500 -> digest flips in
  BOTH columns, every other slot byte-identical in both columns, regs
  columns untouched, v1 first divergence stays f326; fixD ONLY the
  excluded smp bytes mutated at f500 -> v1.1 catches it (no masking)
  while the v2 digest is byte-identical to baseline (exclusion exact).
- No-regression: tools_verify.sh fresh OUT_DIR TV_RC=0 / 33 PASS /
  0 SKIP; the modified judge in DEFAULT mode is byte-identical (saved
  JSON + stdout) to the a3ae53d judge on the banked M108 inputs; the
  modified digest_pan in default mode == the a3ae53d binary on the
  banked B22 spans; M108's dual-free entry tools_kernel_loop.sh is
  byte-identical and untouched.
- Receipts: ~/.local/share/evermore/receipts/mission-112/ (claims.txt =
  derive_numbers.py output; MD5SUMS; full/ per-run logs, streams and
  reports; neg/ fixtures; b22_unit_check.log; onset-diag.log;
  tools-verify-m112.log; judge-regression/).
