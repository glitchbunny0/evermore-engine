# power-on frame measure

> port-092: the measured run has one picture segment (`segments/40-demo.gd`, the native engine run from power-on, active
> from frame 1 to the horizon); `10-splash`, `20-intro`, `30-title` and `50-replay` are deleted. See
> `segments/README.md` (section port-092) for the provider's register file, the boot paths' labels and the in-call
> NMI placement that made every frame exact. Sections below that describe the retired segments are history.

The live measure of the port goal: how many frames from power-on the
native port renders equal to the oracle, in ONE Godot process, scored
frame by frame.

Three pieces:

- `poweron.tscn` + `poweron.gd` — the runner: one process draws frame
  1..N of the port (scene segments under `segments/`, in filename order;
  none ships yet, so every frame is black), reading back each frame from
  a 256x224 SubViewport as raw RGBA8 appended to `POWERON_OUT`.
- `reference.py` — builds the private oracle reference store (per-frame
  RGB555 image md5s + the distinct images), one interactive `--accurate`
  bsnes-oracle session from power-on.
- `measure.py` — runs the runner for the horizon, scores the raw stream
  against the store, prints the goal JSON line; it feeds the runner the
  recorded input tape BY DEFAULT (the tape section below; `--no-tape`
  opts out); `measure.py score` scores an arbitrary raw stream
  (test/control path — the runner has no playback mode).

## build the reference (once per oracle/ROM pair, private)

```sh
python3 native/poweron/reference.py --re-pin <soe-re pin export> \
    [--rom ~/roms/soe/soe-G.sfc] [--frames 2600]
```

The ROM goes through the shared banked gate (`tools/rom_gate.py` of the
pin, revision G). The store lands in
`~/.local/share/evermore/port-ref/<oracle md5[:8]>-<rom md5[:8]>/`
(override the root with env `PORT_REF_ROOT` or the path with `--store`;
a store path inside a git work tree is refused by name). Store layout:
`rows.jsonl` (f, md5 of the 256x224 RGB555 source image, nonzero pixel
count, law_ok), `img/<md5>.z` (each distinct image, zlib), `meta.json`
(oracle md5, ROM md5, N, wall), `session.log`.

Every frame is checked against the doubling law
`forward(decimate(x)) == x` on all 245760 words — forward is the bsnes
output step set (pixel double into rows 2*(v+8) + the horizontal blur),
the same steps as `native/checks/native_check.py bsnes_output_steps`.
Any law failure refuses the whole build (exit 1, no `rows.jsonl`).

## run the measure

```sh
python3 native/poweron/measure.py --json            # horizon 2070; the input tape is ON by default
python3 native/poweron/measure.py --json --frames 2070 --re-pin <pin>
python3 native/poweron/measure.py --json --no-tape  # the opt-out: the untaped run
python3 native/poweron/measure.py --json --no-build # skip the build step
python3 native/poweron/measure.py score --raw FILE [--frames H] \
    [--open-log LOG]        # arbitrary stream, test/control path
```

The measure BUILDS FIRST (default on; `--no-build` skips): `build.py`
generates the native resources from the ROM into the gen root (below) and
the runner is started with `NATIVE_GEN_DIR` = that gen root. With
`--no-build` the resolved gen root is still handed to the runner (set env
`NATIVE_GEN_DIR` to point it at a private copy — the mutation/negative
control path). The goal wrapper calls `measure.py --json` with no other
flag: the default path builds and scores in one call.

One JSON line on stdout:

```json
{"goal": "port", "value": 508,
 "unit": "frames from power-on equal to the oracle (of 2070)",
 "detail": {...}, "sources": {...}}
```

`detail.build` lists the importers run: segment, name, out dir, rc, wall,
the md5 of every output file in the importer's gen-root directory, and the
names the run EMPTIED out of that directory first (a re-run into a kept
gen root lists the same md5s).

## build the native resources (the gen root)

```sh
python3 native/poweron/build.py [--rom R] [--re-pin P] [--gen-root G]
```

For every segment `segments/NN-name.gd` with a manifest
`segments/NN-name.import.json` = `{"importers": [{"name": str, "argv":
[str, ...]}]}`, runs the importers in segment filename order into
`<gen root>/<NN-name>/<importer name>/`. Placeholders in argv: `{python}`
(the running interpreter), `{rom}` (env `POWERON_ROM`, default
`~/roms/soe/soe-G.sfc`), `{re_pin}` (`--re-pin`, env `SOERE_PATH`, default
`~/repos/soe-re` — the shared banked gate at its `tools/rom_gate.py`),
`{port}` (this checkout), `{out}` (the importer's output directory). Gen
root default `~/.local/share/evermore/port-gen/<rom md5[:8]>/` (env
`PORT_GEN_ROOT` overrides); a gen root (or any importer output dir) inside
a git work tree is refused by name, the same rule as the reference store.
The ROM is gated here once (for the md5 that names the gen root) and again
inside every importer.

Placement and leftover laws (port-025), checked before any importer runs:
an importer name may climb WITHIN the gen root (the engine's canonical
paths — `../18-objects/title_objects`, `../10-bolt/title_bolt`,
`../15-title-state` from `30-title`) but never out of it, no two importers
share one output directory, and each output directory is EMPTIED before
its importer runs — so every file a build row lists is an output of THIS
build, never a leftover an earlier mission left in a kept gen root.

The title's objects engine (`engine/objects/title_objects.gd`) reads four
gen-root resources; all four are build rows now: its own
`18-objects/title_objects` (this manifest), `../10-bolt/title_bolt`
(`native/importer/title_bolt.py`) and `../15-title-state`
(`native/engine/title_state/title_state_import.py`) — the two the kept
gen root held as un-written leftovers, the gap that made a fresh root
measure lower — plus `20-intro`'s `intro_timeline` (the camera endpoint).
Every gen-root read the engine makes is logged through the open audit by
the engine itself (`title_objects.gd`'s `Audit.log_open` with a purpose;
the call-site log for the two `load_resource` opens is the pattern
`30-title.gd` uses for the cells and palette engines).

The first segment (port-002) is `10-splash`: importer `import_splash`
(M496 static scene: two indexed atlases, the tile-map layers, palette,
static regs) and importer `splash_routine` (`importer/splash_law.py`, port-026:
the splash routine's immediates, store targets and tables at named,
opcode-checked ROM sites; no capture-sourced constant).

## the splash segment (port-002; the engine routine since port-026)

`segments/10-splash.gd` draws the splash window from the ENGINE ROUTINE
`native/engine/splash/splash_routine.gd`: the bank-80 splash routine
(80:B603..80:B760, its waits and its exit path) transcribed over the
original cells ($0106, $010E..$0119, $02..$0F, $12, $0E69..$0E6C), one pass
per frame, blocking at each NMI wait. Its one external fact, the end of
its CPU-bound load pass, is the tape's recorded NMI-wait flag
(`poweron-tape/2`: the load ends at the first frame after its start whose
wait flag is set); without such a tape (play) the port's own rule decides
(the load ends on the frame after it starts) and the logic log prints both.
Presentation is the title's NMI upload convention: picture f shows the
shadow registers of boundary f-1 and the direct CGRAM writes up to
boundary f. The M502 timeline law and its four capture-sourced anchors
(T_LOADS, LAG, PLAG, BLANK_END_OFFSET) left the build: `splash/law.gd` and
`splash/law_dump.gd` are deleted; `splash_law.py --timeline-reference`,
`scripts/splash_timeline.gd` and `checks/splash_timeline_check.py` remain a
check-only reference outside the build list. The check: env
`POWERON_SPLASH_LOGIC` makes the segment write the routine's owned cells
per frame (logic-state/2, with per-cell ownership windows) for
`checks/logic_state_check.py check` against `capture --set splash` (or
`tape.py record --logic-out`, the tape and the oracle cells from ONE
session). The static scene (`splash/scene.gd`)
builds the GPU side from the gen-root resources — two 512x512 layer
textures (word index + priority bit per pixel) and a 256-word palette
texture — and one full-screen shader pass (`splash/splash.gdshader`)
composes the frame: BG1+BG3 main, BG2 sub, mode 1 bgPriority 1, colour
math add-half with the bsnes transparent-sub no-halve rule, BG3 opaque
without math, all in 5-bit integer space (bit-replicated to RGBA8, so the
readback >> 3 is exact). The segment begins at frame 1, ends after the
law's last frame (460); frames 461..508 have no segment (black), matching
the oracle.

`splash/compose.py` is the check-side Python composer: the SAME model from
the SAME gen-dir resources, writing per-frame RGB555 md5 rows and/or a raw
RGBA8 stream that `measure.py score` scores against the store. Port-002
receipts: the composer equals the oracle reference on all frames 1..508
(premise control), equals the Godot raw stream frame for frame (second
method), predicts the mutation control's new prefix before the Godot run,
and carries the negatives (`--shift-law`, `--no-nohalve`).

With `--re-pin` the gated ROM (env `POWERON_ROM`, default
`~/roms/soe/soe-G.sfc`) is additionally checked to be the store's ROM.
Without `--store` the store is found by matching the oracle binary md5
under the reference root — exactly one match must exist.

`detail`: `horizon`, `build`, `equal_frames`, `black_baseline`,
`nonblack_equal_frames`, `first_divergent`, `first_divergent_pixels`,
`frames_in_stream`, `truncated`, `segments`, `open_audit`, `reference`,
`runner_wall_s`. Exit codes: 0 scored; 1 runner failed (or the build step
refused); 2 store missing
or refused by name; 3 stream shorter than the horizon (`truncated: true`
— the horizon never shrinks); 4 the anti-playback audit refused.

## the input tape and the title VM (port-016)

The runner takes no oracle frame; it can take the original's **input**, like joypad input: the pass
schedule and the random draws. This is the measure's DEFAULT (goals.yaml decision t_5d0f38b3, Timo's
title-scoring ruling: the measurement replays the original's draws and skipped frames like joypad
input, everything else native, frames exact). `tape.py` records them from one `--accurate` oracle
session (exec arms only) into the private reference store next to `rows.jsonl` (`tape-v2.json`,
`poweron-tape/2`, port-026; the `poweron-tape/1` `tape.json` beside it stays byte-identical);
`measure.py` with NO tape flag — and a bare `--tape` alike — audits it, copies it into the run
directory (the runner never opens a path inside the store) and hands it to the runner by env
`POWERON_TAPE`; `tape.gd` reads it through the audit registry. `--tape FILE` feeds FILE instead;
`--no-tape` is the opt-out: the untaped run, no input tape.

    tape.py record [--out FILE] [--entropy M] [--frames T]   live recorder (ROM gate first, no output on refusal)
    tape.py from-capture --capture DIR --out FILE             the same tape from a title_vm_check.py capture
    tape.py audit FILE                                        schema audit: exit 0 clean, 4 refused
    measure.py --json                                         the measure, input tape ON (the default)
    measure.py --json --tape [FILE]                           the same taped measure, tape from FILE (or the store's)
    measure.py --json --no-tape                               the opt-out: the untaped run

The tape (`poweron-tape/2`, one JSON object, closed schema; `poweron-tape/1` is still read) carries ONLY:
per frame the VM pass flag, the object-runner pass flag and (v2) the NMI-wait flag — an entry of the wait
routine 80:858C, the original's recorded pass ends (the schedule, skipped frames included); the raw RNG
return values in the
game's call order with the call site of each (the flicker site 8C:F057 and the bolt site 91:CAB3); the
controller input (none until the title). No camera, WRAM cell, object handle or result, spawn record,
seed, palette, tile, VRAM, sprite or pixel, and no lookup keyed by output: `measure.py` refuses a tape
whose schema carries anything else (or another ROM's tape, or fewer frames than the horizon) before the
build or the runner starts: value 0, `detail.refused`, exit 4 — on the default path too. The runner
(`tape.gd`) refuses the same tapes (exit 1) and reports consumed, unused and exhausted entries in the
open log (key `tape`; copied to `detail.tape.report`); it never repairs a tape. `detail.tape` is
present on a taped run (the default) and absent under `--no-tape`: the JSON names which input ran.

`segments/30-title.gd` is the first consumer: a logic segment that runs the landed TitleVM
(`native/engine/vm/`) from its boot pass (f422) on the tape's schedule and flicker draws and logs the VM
events to the private file named by env `POWERON_TITLE_LOG`; it draws nothing, the intro keeps drawing.
Its other inputs are native: the camera rows of every pass but the boot pass come from the intro timeline
law (`intro/law.gd` over the generated `20-intro/intro_timeline` resource), the three object handles from
the segment's allocator (a pool in the engine's object area), every engine constant cell reads 0.
`detail.tape.title_log` carries the log header (passes, ops, events, draws used, handles, stop reason,
unset-read cells). The check is `native/checks/title_runner_check.py` (tape and oracle streams from ONE
session; the four negatives).

## the demo path and tape v3 (port-049)

The runner carries the attract demo's path (segments/README.md): the title's exit from the native title run,
`40-demo` fed one frame-boundary record per frame through the worker-thread pipe (`pipe/`), and the splash replay
`50-replay`. Since port-052 the measure's `40-demo` takes its records from the native run (`pipe/native_source.gd`:
`engine/chain/runner.gd` replay_free in the pipe's worker thread, from tape v3's chain timing and boot timing, the
gated ROM and the gen root's scene tables; no recording is opened for records). Since port-054 the records also
carry the provider's rows, and the rows are the native run's own: `native_source.gd` sets the runner's job switch
`provider_rows` (port-051) and regroups every row onto the record of its own label `f` — a row labelled before the
first record goes with the first record — holding records in a FIFO of `hold` records (16, or `hold:K` through the
check-side env `POWERON_PIPE_NEG`) so a text row made inside a call, delivered at the call's end a few boundaries
after its label, still reaches its record. A row whose record was already pushed stops the run by name
(`row-late: row <kind> f<F> after record b<B> was pushed`), never a silent clamp. `detail.demo` carries the census
(the title's exit, source, records taken, pictures, pipe waits and depth, the end-of-stream boundary and reason,
the native source's census: hold, the row-lag histogram and max, rows late and rows attached, a stop by name;
stderr prints it with the runner wall). The measure refuses (value 0, exit 4, the name printed) any environment
holding a test-only name (`TEST_ONLY_ENVS`: `POWERON_DEMO_CAPTURE`, `POWERON_PIPE_NEG`, `POWERON_DEMO_BEGIN`,
`POWERON_REPLAY_LATE`, `POWERON_SEGMENT_ONLY`, and the retired seam name `POWERON_DEMO_EVENTS`), independent of any
provenance a source reports, and hands the runner the gated ROM path as env `POWERON_ROM`.

Tape v3 (`poweron-tape/3`, `tape.py record-v3`): tape v2 plus `timing` (chain_check's chain-timing document) and
`boot_timing` (chain_check's boot timing) of one `chain_check.py capture --boot` of the default session, written
into the store as `tape-v3.json`. The schema is closed; the timing objects are validated with chain_check's own
validators (imported), and any other field is refused by name. The measure feeds v3 when it is present (v2
otherwise); `tape.py extract` writes the timing fields back out unchanged for `chain_check.py free`. port-052:
the store's tape v3 carries chain-timing/3 (the run index of the in-call NMIs, port-050), re-recorded with
`tape.py record-v3 --force` over a fresh default `chain_check.py capture --boot`; the chain-timing/2 tape is kept
beside it as `tape-v3.chain2.json`. `tape.gd` keeps both timing fields for the native source.

Build rows: a row's `outputs` list every file under its output directory, subdirectories included, by relative
path (`zones/<z>.<part>.bin`); the gen-root guard knows them as this build's outputs.

## tape v4: the text NMI splits (port-150)

`poweron-tape/4` is tape v3 plus the optional column `text_nmi_splits` (tape.py `split_rows_rule`, tape.gd the same
rule): per NMI of the original that came after text work since the previous NMI (glyph entries, glyph-draw
tile-buffer stores or window-fill tile DMAs), one row `[f, class, stores, enqueues, fills, return pc, direct page]`,
rising in f. `f` is the frame the NMI ends (the oracle's NMI label - 1, the frame the wait column names); the class
says where it split the work (0 a frame wait, 1 a glyph-draw tile-buffer store, 2 / 3 a request enqueue 80:8650
before / after its queue end moved, 4 a window-fill tile DMA, 5 other work); the counts are the glyph draw's
tile-buffer stores, the completed queue enqueues and the fill's tile DMAs since the previous NMI. The return pc and
the direct page are the capture's evidence; the reader hands on only f, the class and the counts
(`Tape.text_nmi_split_rows()`). `capture_firsts.py` records the split file (`<firsts>.splits.jsonl`, exec arms in
the picture epoch, on by default, `--no-text-splits` off) and `combined_capture.py tape` folds it into the tape
(v4 when it has rows, v3 otherwise). `tape.gd` reads a v4 tape with the v3 reader (`schema` stays `poweron-tape/3`,
`file_schema` keeps the file's tag), so v3 tapes load and play as before. The native source hands the rows to the
runner as job `text_nmi_splits` on a recorded clock (never on the native clock). `clock_check.py`'s hybrid policy
input still reads v3 only.


## tape v4: the banner passes (port-152)

The optional column `banner_passes` (tape v4 only, no schema bump: older tapes still load, a tape without the column
hands on none; tape.py `banner_rows_rule`, tape.gd the same rule) carries the passes of play under the target banner
(8E:E48C, run by the target choice 8C:8C6A outside every frame pass), a stream apart from `timing.passes`: one row
`{f, nmi}` per banner pass in the timing passes' row shape, rising in f, with the banner's own call indexes 0..5
(8C:CA8E, 90:987B, 8F:C5B3, 80:96BA, 80:8FED, the entity loop 8F:97C8): `[5, "poll", k]` the entity loop's round
count exactly once, `[ci, "call", 0]` an NMI inside call ci, `[ci, "before", 0]` an NMI before call ci's JSL.
`pass_check.py capture` records each banner pass as its own row in the capture's banner.jsonl (its calls, the
entity loop's poll reads, every interrupt with the call it fell in and its pushed return pc; the 8E:E3EF rows are
unchanged); `combined_capture.py tape` derives the column (an NMI after the entity loop's return refuses by name).
The reader hands the rows on (`Tape.banner_pass_rows()`), `pipe/native_source.gd` gives them to the runner as job
`banner_passes` on the recorded clocks.

## the chain's clock (port-091)

`measure.py --clock tape|hybrid|native` picks the clock of the native run that feeds `40-demo`
(`engine/chain/clock.gd`; the runner asks it for every timing input). `tape` is the default and unchanged: the
tape's chain timing and boot timing place every NMI and every pass / mode frame. `hybrid` and `native` apply the
RULE: every frame wait the engine executes (a pass call's waits, the scene engine's waits, the zone loader's waits,
the boot's and the title exit's waits) takes the next NMI, made by the engine's own execution. The rest is the
POLICY: the NMIs that land inside work (the boot's positions, the passes' run entries off a wait and their 'call'
NMIs off a wait, the setup NMI and the zone NMIs beyond the loader's own waits), the entity loop's poll round, the
before-call NMI, the boot seed, the NMI-less frames (boot lead, per pass, before and after a mode entry) and the
pass count. The policy keeps the original's entry order inside a call: under `hybrid` the 'call' NMIs it lists
before the call's poll entry fire right before the poll NMI (the rest at the call's end). `hybrid` reads the policy
from a POLICY INPUT that `native/checks/clock_check.py prep --tape <tape>`
builds from the tape and that tape's TapeClock placement log (the TapeClock run's own record of which timing NMIs
landed at a frame wait the game executed); the hybrid never reads the tape's at-wait entries or its frames. The
measure looks for it at `~/.local/share/evermore/clock-policy/<tape md5>.json` (prep's default; `--policy` names
another) and refuses by name a tape that is not poweron-tape/3, a tape without boot timing, a missing policy input
or one built from another tape. `native` uses the native policy: no NMI inside work, no NMI-less frame, poll round
60, no before-call NMI, seed 0x1234 (clock_check: `--seed`), no timing input. `--clock-out FILE` writes the timing
the clock produced (chain-timing/3 passes and modes plus the boot timing), so `clock_check.py diff` can hold it
against a reference timing. The title and splash segments still read their schedule from the tape under every
clock (the pictures on the native clock are the next card).

## what the numbers mean

- **value (the headline)** — the longest prefix f1..k whose port frame
  is byte-equal to the oracle frame (exact RGB555 words, `channel >> 3`
  of the RGBA8 render). One wrong pixel at frame k+1 ends it. This is
  the number the goal moves.
- `equal_frames` — how many frames ANYWHERE in the horizon matched. It
  is gameable (a port that draws the title still everywhere after an
  early divergence keeps racking up equal frames) and is never the
  headline; it exists to show re-convergence.
- `black_baseline` — what an all-black stream would score (the oracle's
  own black prefix), computed from the reference rows: the floor any
  port starts from. (Before the first segment shipped, the honest value
  WAS this floor; with `10-splash` it is the splash window.)
- `nonblack_equal_frames` — equal frames excluding the black image, the
  part of `equal_frames` that carries information.
- `first_divergent` / `first_divergent_pixels` — where and how hard the
  prefix broke.

## guards

- Anti-playback: every file the runner or a segment opens is logged
  (path + purpose) to `POWERON_OPEN_LOG` via `poweron/audit.gd` — the
  pattern of `native/scripts/title_scene.gd` `_audit_open`. If any
  logged path lies inside the reference store (or a directory named in
  env `POWERON_FORBID_PATHS`, colon-separated — use it for oracle
  capture/tuple directories), the run scores 0 with `detail.refused`
  and exits 4. A port may not read its own reference.
- Gen-root leftover guard (port-025, build-on runs): an opened path
  under the gen root that exists on disk and is not an output file of
  this build's importer rows is a named refusal — "read of a gen-root
  file this build did not write" — value 0, exit 4, `detail.refused`
  names the path. A kept gen root can no longer make the measure read
  high off a file no build step writes. An open whose file is MISSING
  is never refused: nothing was read, the segment takes its named
  missing-resource note and the honest (lower) value stands. The
  `--no-build` control path has no build rows and says so in
  `detail.open_audit.gen_root_guard`.
- The runner reads env `POWERON_OUT` / `POWERON_FRAMES` /
  `POWERON_OPEN_LOG` / `NATIVE_GEN_DIR` / `POWERON_TAPE` (and, for the title
  segment only, `POWERON_TITLE_LOG`, a write) and nothing else.
- The tape audit (default on; `--no-tape` opts out): a forbidden field, a
  malformed shape, another ROM's tape or a tape shorter than the horizon
  scores 0 with `detail.refused.tape` and exits 4, before any build or run.
- The horizon never shrinks: fewer frames than the horizon is
  `truncated: true`, exit 3, whatever the prefix was.

## tests

```sh
~/.local/bin/pytest native/poweron/test_poweron.py   # scorer + composer laws
~/.local/bin/pytest native/poweron/test_build.py     # build step
~/.local/bin/pytest native/poweron/test_fresh_gen.py # fresh gen root: real importers, the objects' four resources, re-run md5 equality
~/.local/bin/pytest native/poweron/test_tape.py      # tape schema audit, assembly, measure tape step, tape.gd reader
~/.local/bin/pytest native/poweron/test_measure_tape_default.py  # the tape default: no flag = the store tape, refusals on the default path, --no-tape
```

Synthetic frames only (no ROM bytes, no oracle, no Godot): scorer
prefix/shift/truncation/corrupt-pixel/static cases, the black baseline
computed from rows, the decimate/forward round trip with a planted
blur-law failure, the store-inside-git refusal and the open-audit
refusals; the build-step tests run `python -c` fake importers only
(manifest law, placeholders, order, failure, placement refusals, the
empty-first leftover law); the composer tests pin the integer laws
(RGB555 swap, bit replication >> 3, the bsnes blend against a scalar
reference). `test_fresh_gen.py` is the one suite that touches the real
ROM (behind the shared gate): it builds into an EMPTY temp dir outside
every git tree and skips by name when the owner ROM is absent.
