# power-on scene segments

## port-092: one engine run draws every picture

The measured run has ONE picture segment, `40-demo.gd`, begun on frame 1 and active to the horizon: the native engine
run (runner.gd replay_free through `pipe/native_source.gd`) from power-on, its records feeding the provider from b2
(picture 3; frames 1 and 2 black) through the splash, the intro, the title, the attract demo, the soft reset and the
second cycle. The picture segments `10-splash`, `20-intro`, `30-title`, `50-replay` and their import manifests are
deleted (git keeps the history); the sections below that describe them are history. What made it exact:

- **The PPU register file** (`demo/provider.gd`): the layout and screen registers (OBSEL, BGMODE, BG1SC..BG3SC,
  BG12NBA/BG34NBA, TM/TS, CGWSEL/CGADSUB, COLDATA) are the values the run's store rows wrote (`engine/chain/rows.gd`
  PORTS); the zone loader's designation reaches the provider through the cells it mirrors ($0F82..$0F85), screen_set /
  screen_rst through their events; the last writer wins. A WRAM-source VRAM DMA whose row carries its source bytes is
  read (the splash's decompressed characters and map). The composer (`demo/demo.gdshader`) draws the layout the file
  names (tile size per BG, map and character bases): one composer for every frame; the splash composer's law (mode 1,
  BG3 priority, colour math with the sub screen) was already the demo composer's.
- **The boot paths' labels** (`engine/chain/runner.gd`, job `boot_wait_frames`): a boot-path frame-wait NMI closes its
  recorded frame (the tape's NMI-wait column); the frames no NMI closed (NMIs disabled before the first enable and while
  the sound driver loads) repeat the last image there instead of being padded in front of the boot, so the splash lands
  on its frames in both cycles. `checks/native_records.py` takes the same from its session (`--frames-from`: the raw
  boot capture's int_at frames, the run index's in-wait NMI rows).
- **The in-call NMIs before a call's work** (`engine/chain/runner.gd`): an NMI of the VM loop 8C:D3E2 whose run-index
  position holds no producer step fires at the call's start (the title's overrun passes: the fade step the VM's threads
  publish shows on the pass's next picture), and an NMI the timing places inside a call without frame waits (every pass
  call but the VM loop and 8F:8979) fires at that call's start (80:8FED's VRAM queue entries likewise).
- **The second cycle**: `pipe/native_source.gd` pushes the records on through the soft reset and the second cycle to the
  run's end; `checks/native_records.py` sets the runner's `second_cycle` as well.

Every `*.gd` file in this directory, in **filename order**, is one scene
segment of the power-on run (later missions add segments here without
touching the runner). The first segment shipped (port-002) is
`10-splash.gd` (+ its `10-splash.import.json` build manifest); with no
segment active every frame is black, and the honest measure value is the
oracle's black prefix.

## the segment contract

A segment is a script `extends Node` with exactly two entry points:

```gdscript
extends Node

const PoweronAudit = preload("res://poweron/audit.gd")

func begin(frame: int, viewport: SubViewport) -> void:
    # called ONCE, on the segment's first frame: build the scene graph
    # and add every node UNDER the viewport (that first frame already
    # renders what begin built; the runner never calls step on it)

func step(frame: int) -> bool:
    # called on every LATER frame to advance the segment's nodes for
    # this frame; return false once the segment has ended
```

Runner law (fixed, do not restate per segment):

- filename order decides the sequence; a segment runs from the frame its
  `begin` was called until the first frame whose `step` returns false.
- when `step` returns false the runner frees the segment AND every node
  it added under the viewport (only the runner's own black background
  rect survives), and the next segment begins on the NEXT frame.
- the frame counter starts at 1; no segment active means a black frame.
- the viewport is 256x224, UPDATE_ALWAYS, opaque black background, and
  canvas items showing textures must set
  `texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST`.

## files and the anti-playback audit

The runner itself reads only env `POWERON_OUT` / `POWERON_FRAMES` /
`POWERON_OPEN_LOG` / `NATIVE_GEN_DIR`. A segment that opens a file MUST
log it through the audit registry first — the same pattern as
`native/scripts/title_scene.gd` `_audit_open`:

```gdscript
const PoweronAudit = preload("res://poweron/audit.gd")
...
PoweronAudit.log_open(path, "native resource json")
var txt := FileAccess.get_file_as_string(path)
```

The runner writes the collected entries to the file named by
`POWERON_OPEN_LOG`; `measure.py` refuses the whole run (value 0, exit 4)
when any logged path lies inside the oracle reference store or another
forbidden directory. Generated native resources live in the directory
named by env `NATIVE_GEN_DIR` (read it with `OS.get_environment`).

## logic segments and the input tape (port-016)

A segment script that declares `const LOGIC_ONLY := true` does not join the drawing sequence: the runner
instantiates it, calls `begin(1, viewport)` on frame 1 and `step(frame)` on every later frame BEFORE the
frame's drawing segment is pumped, and calls `finish(horizon)` (if present) after the last frame. It must
not add nodes under the viewport. `30-title.gd` is one (the landed title VM on the input tape).

When env `POWERON_TAPE` names a tape (`native/poweron/tape.py`, format `poweron-tape/1`: the original's pass
schedule and raw random draws; nothing else), the runner opens it through the audit registry, refuses a tape
whose schema carries anything else (exit 1) and exposes it to segments through the static state of
`res://poweron/tape.gd` (`Tape.vm_pass(frame)`, `Tape.obj_pass(frame)`, `Tape.draw(site)`,
`Tape.joypad_at(frame)`). A draw request past the end returns `Tape.EXHAUSTED` and is counted; the runner
reports consumed, unused and exhausted entries in the open log and never repairs a tape.
`30-title.import.json` builds the title VM program resource (`importers/title_program.py`).

## the title composition (port-019; the objects wiring of port-021; the upload law of port-022)

`30-title.gd` (the logic segment of port-016) also drives the landed cells, palette and
objects engines behind the VM — fed only by the tape's schedule, the tape's per-site draws
and the VM's own events — and publishes the picture's inputs per frame through the static
holder `poweron/title/frame_state.gd` (see that directory's README for the state, the upload
law and the map-word geometry): the cells engine's map-word edits (work frames from the
tape's object-runner flags with the S73 boundary correction; every edit renders on the
picture of its OWN `visible_frame` — the upload law below), the palette engine's merged
CGRAM words (driven AT frame f with frame f's own pass, the pass exit from the S72 rule
unless the check-side `POWERON_PASS_EXITS` input lists the entry), and the OBJ provider
slot, which port-021 fills with the landed title-objects engine
(`engine/objects/title_objects.gd`, port-018's interface: `load_resources`, `on_event`,
`on_frame`, `oam_entries`, `char_writes`): every VM event is forwarded in emit order,
`on_frame` runs with the tape's own `vm_pass`/`obj_pass` and a draw callable that serves the
tape's per-site draws (the bolt site 91:CAB3 among them) exactly like the VM's flicker
draws. Env `POWERON_TITLE_OBJECTS` gates it: `1` (the default) seats the engine, `0` leaves
the slot empty (the no-sprite runner of the S75-style diagnostics). A refused resource is a
named note, never a repair. `20-intro.gd` applies everything in its scene: edits into
updatable BG subcell textures (each AT its `visible_frame`), CGRAM into the palette lookup,
and the OBJ plane (engine/obj_layer.gd `render`/`plane_image`, the title's mode-1 priority
table) fought over the background in `poweron/intro/intro.gdshader`. What the scene
rendered is receipted per frame to `POWERON_TITLE_STATE` (the composition log `20-intro`
writes through the holder, `30-title` flushes; state schema `poweron-title-state/3` — the
edit rows are `[x, y, layer, value, visible_frame]`, no class flag). Without
`POWERON_TAPE` nothing changes; env `POWERON_OBJ_FIXTURE` (diagnostics only) feeds a
synthetic provider through the slot and overrides the engine. `30-title.import.json`
builds the program, cells and palette resources, and the objects resource through the
`../18-objects/title_objects` importer name (whose `{out}` resolves from `<gen>/30-title`
up to the engine's canonical `<gen>/18-objects/title_objects` — build.py pins `{out}` to
`<gen>/<segment>/<name>`, and the engine reads the port-018 path).

## the upload law (port-022, replacing the shimmer class of port-021 and the dump-timing law of port-019)

ONE law, no class rule decides timing: the oracle takes its dump and its picture at the
frame event that ends frame f (bsnes sfc/cpu/timing.cpp, vcounter == vdisp — the start of
the vblank that follows), so the image IS picture f; the title's NMI uploads the map words
and colours in the vblank BEFORE a picture, after the previous dump was taken, so a word
first carried by dump f renders ON picture f — dump f and picture f agree (lead spike
S78's oracle write trace: every frame interval opens at the NMI entry, every map word
stored by one NMI store pair right after the OAM transfer). In the runner:
`30-title.gd` publishes every cells-chain edit (every list alike) with its
`visible_frame` (the first dump that carries it) and `20-intro.gd` paints it AT that
frame; the palette engine is driven at frame f with frame f's own pass
(`_pal_tick`'s pending cutoff is `<= frame`), so the CGRAM published for frame f renders
on picture f. The OAM dump is the one exception BY CONSTRUCTION: it is the WRAM shadow
(dumped before the NMI transfers it), so OAM dump f-1 -> picture f stays the sprite law —
the OBJ provider's timing is untouched.

port-021's shimmer class (the orb list on its own timing) FOLDS into this law: its
measured "renders on its own dump frame" behaviour was the law every NMI-uploaded word
follows, and its "general law" companions were the convention error. port-019's "oracle
race" and one-frame dump-slip readings are RETRACTED with it: the whole-frame census over
the banked sessions finds no residual (the session check prints the dump comparisons as
plain diagnostics under the new convention, with no slip rule).

The negative hook: env `POWERON_TITLE_UPLOAD` = `lag-cells` (the cells path paints from
`visible_frame+1` on), `lag-palette` (the palette drive lags one frame again, at frame f
applying frame f-1's pass) or `lag` (both) forces the old one-frame law on the named path
— the b1/b2 negatives of `title_compose_check.py`, never set by the measure. It replaces
port-021's `POWERON_TITLE_SHIMMER`.

The check-side pass-exits input: env `POWERON_PASS_EXITS` names a JSON file of
`[entry, exit]` rows from a capture's own SCHED/END events; a listed entry takes its
recorded exit in place of the S72 rule (the rule mispredicts the rare pass whose END the
schedule alone cannot name — verify/cap-vh2's entry 1990, which shifts a fade step on
f1992). Timo's ruling on replaying recorded pass ends is open (key `v3-port-fade-pass-ends`),
so the MEASURE and the store tape never set it; `title_compose_check.py session` builds the
file per capture and prints the rule's disagreements.

## the zone-animation gate (port-019 repair)

The intro's zone-animation driver walk (`20-intro.gd` + `poweron/intro/anim.gd`) calls the
driver once per frame — exact through the intro (the plain measure's 1637 prefix). In the
title window the original's frame logic no longer runs every frame, so with a tape the
walk's call stream is GATED at the title's first cells work frame
(`frame_state.cells_first_work`, published by `30-title` from the tape's schedule and the
S73 rule): calls run per frame before it and ONLY on the tape's object-runner pass frames
from it on. The label law is unchanged (label = stream frame + trigger lag): a call's
write is first carried by the oracle's dump AND picture of frame label+1 — proved per fire
on the oracle's own frame images (69/69 fires of the visible title tiles), so the runner's
`apply every row labelled < f` needs no extra term. Rows before the gate keep their
per-frame labels, so every pre-title picture and the whole tape-less run are unchanged.
The law is re-proved per session by `native/checks/title_compose_check.py` (`anim_law`
line) against the oracle's own VRAM tile dumps; it was fitted content-exactly on three
sessions (one default, two High) in port-019's receipts.


## the screen engine (port-023)

`20-intro.gd` draws the camera and the INIDISP shadow of `FrameState.screen_draw`, which
`30-title.gd` fills from the VM's own WRAM cells at each logic boundary. The camera
(`engine/screen/camera.gd`, 90:9E98..A005) moves toward the target words the director's
opcode 1B writes, at the speed word it stores; the brightness (`engine/screen/brightness.gd`)
is the per-pass latch stepper plus the main loop's blocking transition. The runner opens no
intro timeline resource for drawing or for the camera publish: the law stays a check-side
model (`native/checks/logic_state_check.py law`), and TitleObjects' endpoint read is the one
named exception in the open audit. `POWERON_LOGIC_STATE` names the private per-frame log of
the owned cells; its header lists them.

## the attract demo's measured path (port-049)

- **The title's exit.** `30-title.gd` publishes the frame its native main loop loads the post scene (80:8C74 ->
  80:8CC1, after the scene exit's two blocking transitions) as `poweron/pipe/demo_state.gd` `title_exit`, and
  retires on that frame; `20-intro.gd` ends on it. The frame comes from the native title run, never a constant.
- **`40-demo.gd`** begins on the next frame. A record source runs in a worker thread behind
  `poweron/pipe/boundary_pipe.gd` (Thread + Mutex + Semaphore, a bounded queue of 4, a blocking pop, an
  end-of-stream marker with the last boundary label and the reason, producer errors by name, a clean join) and
  pushes records `[b, wram, events]` (picture f = b + 1) through `push(b, wram, events)`. The segment hands each to
  `poweron/demo/provider.gd` `boundary()` and the composer's draw (`poweron/demo/composer.gd`, its rect moved into
  the runner's viewport) shows picture f on frame f. Records before the begin frame feed the provider with their
  pictures discarded; a frame without a picture, a provider refusal or a producer error is a stop by name (black to
  the horizon). The segment ends at the source's end of stream. `40-demo.import.json` puts `demo_provider` on the
  build list (`<gen>/42-demo/demo_provider`); the gated ROM comes from env `POWERON_ROM` (measure.py sets it).
- **Sources.** port-052: the native source `poweron/pipe/native_source.gd` fills the slot with no env. It builds
  `engine/chain/runner.gd`'s replay_free job as `engine/chain/records_job.gd` does (the gated ROM, the chain timing,
  the boot timing, the scene tables, b0 = 2) with the tape's timing fields (env `POWERON_TAPE`, tape v3; the timing
  object is written into the run directory for the runner) and the gen root's scene tables (`40-demo.import.json`
  rows `../43-scene/scene_program` and `../43-scene/scene_tables`, the importers `chain_check.scene_tables` runs),
  gates the ROM against the md5 the scene-table importer's gate recorded, logs every file the runner opens, and runs
  replay_free in the pipe's worker thread, pushing each `on_boundary` record (a private image copy). Its end of
  stream is the last record before the native run's own soft reset (the boot path 80:8034 re-entered after the
  terminal pass; checked against the runner's `after_terminal.from_label`). The provider cannot read the runner's
  semantic events: the records carry none unless the TEST-ONLY env `POWERON_DEMO_EVENTS` names a capture-format-2
  `events.jsonl` (the rows labelled b ride with record b; rows before the first record ride with it). The
  TEST-ONLY `poweron/pipe/capture_source.gd` (env `POWERON_DEMO_CAPTURE` = a capture-format-2 dir) wins when set:
  it reads records as `record_job.gd` does; its end of stream is the last record before the soft reset's first
  boot-path event (an event pc in 80:8000..80:81FF). The official measure refuses any run whose environment holds
  `POWERON_DEMO_CAPTURE`, `POWERON_DEMO_EVENTS` or a check-side name below.
- (retired by port-092) **`50-replay.gd`** (the splash replay) began on the frame after the demo's end and re-ran the power-on
  segments' native logic (`10-splash`, `20-intro`, logic `30-title`) as a nested runner on local frames, with
  `tape.gd`'s frame offset = begin - 1 so every frame-indexed tape read lands on its GLOBAL row (lead spike S148).
- Check-side envs (refused by the measure): `POWERON_PIPE_NEG` (drop:B / dup:B / swap:B in the pipe),
  `POWERON_DEMO_BEGIN` (the standalone begin frame), `POWERON_REPLAY_LATE` (the replay K frames late),
  `POWERON_SEGMENT_ONLY` (the runner runs one segment alone). `native/checks/demo_segment_check.py` drives them
  (`run --native [--events FILE]`: the native source, with the events seam).
