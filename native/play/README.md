# native/play — the port's run, watched and heard, at the PAL game's own rate (port-093; port-090)

Charter G2 milestone 4: the port's run leaves the process. The play scene shows the runner's frame on the window and
plays the live chip's samples through Godot's audio server; the movie tool records both with Godot's movie writer —
at 50 fps and 32000 Hz, the reference ROM's own rate — and checks the sound sample for sample, the WHOLE tap.

| file | role |
|---|---|
| `play.tscn` / `play.gd` | the play scene: hosts `poweron/poweron.tscn` (unchanged in what it draws, reads and writes), shows its SubViewport at 1:1 (TextureRect, nearest), feeds an AudioStreamGenerator (32000 Hz) from the sample tap, prefills 2 comparison points, paces the game by its sound and drains after the run |
| `movie.py` | the tool: the measure run with the play scene as runner, in movie mode, then the judges and diagnostics |
| `pace_check.py` | port-139: the paced run's transport judge — the Master-bus capture vs the tap dump (aligned on the first nonzero sample, equal over the whole tap, zero tail), its own mutation controls, and the `run` lane that captures in a private 32000 project view |
| `test_pace_check.py` | pace_check.py's laws on synthetic streams (equal, alignment, every mutation refused, short capture, nonzero tail, named refusals, the private view builder) |
| `pad_input.gd` | port-101: Godot input -> the SNES pad word the engine reads at each NMI (InputMap actions, keyboard and joypad bindings, the scripted check source) |
| `test_pad_input.gd` / `test_pad_input.py` | pad_input.gd on synthetic input (headless Godot) and the text-level facts (layout, bindings documented, play.gd wiring) |
| `test_movie.py` | movie.py's wav judge on synthetic streams (law, clean lossless, dropped sample, zeroed input, short tap, nonzero tail, law disagreement) and the exit law's unit tests (every a1/a2/a3 combination, script errors, the refusal) |

## The sound path

The chip is `native/audio/feeder.gd`'s, fed exactly as `native/audio/audible.py` feeds it (the engine's bytes land at
a chip capture's write positions). With `NATIVE_AUDIO_TAP` set the feeder arms the sample tap of `audio/host`
(`soe_audio_tap_*`) before the chip powers: a sample sink behind the stall guard that keeps every sample the chip
makes, in order, in a locked FIFO (the chip runs in the runner's worker thread) and, with `NATIVE_AUDIO_TAP_DUMP`,
in a raw dump (int16 left, int16 right, little-endian). `NATIVE_AUDIO_TAP_INDEX` writes the tap's count at every
comparison point (`s <frame> <samples>`, the format of a chipref capture's `samples.bin.idx`).

The play scene drains the FIFO once per game frame (the runner's `frame_drawn` signal) with
`SoeAudio.tap_push(playback, max)`: the next samples, as many as the generator has room for, pushed from C++ as one
buffer. Playback starts on the first game frame with at least `NATIVE_PLAY_PREFILL` pending samples — the movie tool
passes the capture's first two comparison points' count (1103 for the default capture; S230: without a prefill of
that size the stream underruns right after the first point) — not on a full generator; from then on the generator is
kept as full as the tap allows. Nothing is dropped or resampled: the generator plays the tap's stream in order.

## The drain (port-093)

The runner quits the tree itself at the end of its run (`poweron.gd`'s `get_tree().quit(0)`, right after its
`run_finished` signal). Godot 4.7 has no way to cancel that quit, so the play scene intercepts it from inside the
synchronous `run_finished` handler by taking the runner node out of the tree: the runner's `get_tree()` is then null
and its quit line aborts with exactly ONE deterministic SCRIPT ERROR (`Cannot call method 'quit' on a null value` at
`res://poweron/poweron.gd`'s quit line; `receipts/port-093/q93-quit-experiment.txt` proves the mechanism — the plain
await-based drain dies at the quit). The movie then keeps running — the runner's SubViewport, now outside the tree,
stops updating and the window repeats its last picture — while the scene keeps pushing the tap into the generator
until the tap is empty AND the generator has played out (room == capacity twice in a row; a 40000-step cap ends a
stuck drain with `drain=partial` instead of hanging). Then the scene frees the runner, writes its summary and quits
the process itself (exit 0). `movie.py` whitelists exactly that one expected abort (text and location locked) and
cross-checks it against the scene's `quit_intercepted` summary field; any other SCRIPT ERROR still fails the run.

## Movie mode

    python3 native/play/movie.py --capture <chip capture dir> [--ipl FILE] [--out DIR]

`xvfb-run -a godot --path <private project> res://play/play.tscn --rendering-driver opengl3 --write-movie
<out>/movie/f.png --fixed-fps 50` (the movie writer reads the rendered window: a display, not `--headless`). The
private project is `native/project.godot` plus `[audio] driver/mix_rate` and `[editor] movie_writer/mix_rate` =
32000, every other `native/` entry a symlink; the repo is never written. soe-G is PAL (50.007 frames per second) and
the chip makes 640.684 samples per game frame, so one game frame per 50 fps movie frame mixes exactly
32000 // 50 = 640 samples — no writer warning (port-090's 60 fps runs warned: 31947 % 60 != 0), the picture at the
game's own pace, and the tap's backlog stays a drain away from zero. PNG k shows game frame k+1; after the runner's
last frame the drain repeats the last picture until the wav holds the whole tap.

The run is `native/poweron/measure.py --json --frames 6581` with its runner replaced by the play scene (its build,
tape, open audit and frame scoring as they are), so the movie run also prints the frame value of its own frames.

Judges: exit 0 when a1 and a2 both pass and the run has no script error; exit 1 when a1 or a2 fails (or the run or a
judge fails; the failing clause prints its `FAILED ...` line). a3 (below) is judged and printed every run as the
result line's `a3_diag` — the in-step diagnostic (port-097) — and never moves the exit code. `REFUSED <reason>` exit 2
before any run when the capture, the capture's
samples.bin.idx (the prefill rule needs it), the IPL, the built extension with the tap, godot or xvfb-run is
missing:

- a1: audible.py's judge on the feeder's point records, printed as `audible frames=... stopped=...`, plus
  `same_process=True` (the feeder's and the play scene's process ids are equal);
- a2, LOSSLESS (port-093): the wav (round(v / 65536) per channel) against the tap's dump after the leading silence
  S = 512 * ceil(640 * D / 512) + 194, D the movie frame playback started on (the generator's start latency 194:
  the law the receipts' calibration measured at 32000/640, exact on nine start frames 0..2587). PASS only when
  - S equals first-nonzero(wav) - first-nonzero(tap) (both printed; a disagreement fails — a dropped sample in the
    tap's leading zeros shows here as the sound starting one sample early),
  - the wav's first S samples are zero,
  - every wav sample from S on equals the tap sample of the same index over the WHOLE tap: compared = the tap's
    total (every sample the chip made in the run), tap_missing 0, first_mismatch none,
  - after the compared span only zero samples (the drain's tail; tail_nonzero 0).
  A mismatch names the first tap index that differs and the run of equal tap samples it closes (a sample dropped
  anywhere in that run shows there).

Test switches (negative controls only): `--test-change I` (audible.py's: engine byte I delivered changed),
`--test-drop I` (tap sample I never pushed), `--test-zero` (the generator fed zeros).

Diagnostic modes (each prints `movie diag ...` first; never the deciding run): `--fps 60` re-runs port-090's NTSC
assumption (31947 Hz, 532 samples per movie frame, picture 1.2x fast — does a2 still hold once the drain plays the
backlog out?); `--no-prefill` starts playback at the first pending sample (S230: the stream underruns then, once the
chip runs from frame 1 — today the first samples arrive as one burst on game frame 2587, so both diagnostics are
expected to hold until ONE-RUN lands). Sync diagnostics (never blocking): samples made by the chip against samples
taken by the movie at game frames 500, 2587, 4000 and 6581, the drain length, the first game frame with chip
samples.

A real-time window mode (the port playing on a desk with sound) is NOT built: the scene already plays live sound in
any windowed run that sets `NATIVE_AUDIO_TAP`; what is missing for the desk is a window lifecycle of its own (no
movie writer, no fixed fps, quit on window close) — that is future work, unchanged by this card.

## A person's run (port-138, PLAY-ON)

With `POWERON_OUT` unset — no measure, movie or check harness drove the process — the play scene IS the game, and it
is heard by default:

    xvfb-run -a godot --path native res://play/play.tscn --rendering-driver opengl3     # or a real display

`_person_run` (before anything reads the environment) supplies the harness the runner requires and nothing more: a
scratch `POWERON_OUT` under `user://` (deleted when the scene ends; ~224 KB of raw pictures per game frame, ~4.6 GB
over a full 21000-frame session before that deletion — the desk launcher's drain is future work), `POWERON_FRAMES` =
`NATIVE_PLAY_FRAMES` (default 21000, the first-room measure horizon), the default gated ROM
`~/roms/soe/soe-G.sfc` and the built gen root (`PORT_GEN_ROOT` or `~/.local/share/evermore/port-gen`, plus the ROM's
md5-named child) when the environment names none — a missing build is the picture path's own named stop, never a
sound decision. Sound is ON by default: `NATIVE_AUDIO_MODE own` and the sample tap, with the IPL `NATIVE_AUDIO_IPL`
names or the one documented default rule `~/.local/share/evermore/chipref/audible-run1/ipl.rom` (the shared
reference IPL every capture and measure of this port runs with). When the extension does not load or no IPL is
found, the scene prints one named `play: sound off: <reason>` line (and the feeder its own off line) and the game
runs silent. Every tool-driven run — `POWERON_OUT` set, or a `NATIVE_AUDIO_MODE`/`NATIVE_AUDIO_TAP` set by
audible.py, movie.py or sound_latch_check.py — keeps its explicit environment exactly as before; the default never
overrides either.

The own-clock sound of that configuration is checked exactly by `native/checks/sound_latch_check.py --play`: the
play scene as the runner on the native clock, no tape, a pressed session's script held at the runner's boundary
labels, judged against an original chip capture of the same presses (`sound_latch_check.py capture-args` prints the
chipref.sh arguments). Its law: every latched command whose code byte is not 04 equals the original's in order
(transfer counter excepted); command 04, the effect family, is a diagnostic (several senders interleave by the own
clock's relative timing — rules.yaml D2). The desk launcher (next card) wraps this one configuration.

## Paced by its sound (port-139, PACED-SOUND)

Every windowed play run whose tap plays and that writes no movie is PACED: the game runs in real time with its
sound, in step with the picture — a person's run, or a tool's play-scene run on the game's own clock
(`sound_latch_check.py --play`, which is therefore also paced). Nothing new drives the runner — the mixer already
consumes the generator in real time, so the queue of QUEUED SOUND (the tap's pending samples plus the generator's
fill) drains at exactly the PAL rate, and the main thread HOLDS the runner's next game frame while that queue
exceeds `NATIVE_PLAY_HOLD` samples (default 4096; S392/S397's measured bound). The hold runs inside the runner's
`frame_drawn` handler, so holding there holds the next frame; every slice of it is short (1 ms) and pumps Godot's
input and window events (`DisplayServer.process_events`) and redraws the window (`RenderingServer.force_draw` — it
draws without emitting `frame_post_draw`, so the runner's own frame await never wakes from inside the hold): a
person's presses and the window close keep flowing, and the hold is never one long blocking sleep. A pusher thread
moves the tap into the generator every 2 ms under one lock shared with the main thread's pushes (the sound does not
starve while the main thread waits on the engine's pipe; it is joined in `_finish` before anything it touches goes
away), and a paced run's prefill rides out the first frames (4000 when `NATIVE_PLAY_PREFILL` names none). Movie
runs (the writer mixes at fixed fps), headless runs and runs whose tap does not play are unchanged.

The sound the game is paced BY is the chip's own: the own-mode feeder's waits match the driver's real answers
(`native/audio/README.md` — a counter wait is answered by the dispatcher's counter or by the IPL handoff itself),
so the chip makes samples on every game frame, and under the play clock an upload's chip lead re-bases the frame
clock (the picture waits through the upload as the original's does). The scene's summary carries the pacing
diagnostics: `paced`, `hold_bound`, `hold_n`, `hold_ms`, `hold_max_ms`, `queued_max` (the A/V latency — the largest
queued sound), and the capture fields below.

### The capture seam and the transport judge

`NATIVE_PLAY_CAPTURE=<file>` arms an `AudioEffectCapture` on the Master bus and writes what the mixer consumed
(int16 stereo, little-endian) — the seam `pace_check.py` judges against `NATIVE_AUDIO_TAP_DUMP` (the same format):
aligned on the first nonzero sample, equal over the WHOLE tap, zero tail (S398). The comparison is sample-exact
only when the audio server mixes at the generator's rate (32000), so capture runs belong in a private project view
that adds `[audio] driver/mix_rate=32000` — movie.py's idiom, never a repo write. One command does the whole lane:

    python3 native/play/pace_check.py run --out <dir> --frames 3000            # a person's run, no input
    python3 native/play/pace_check.py run --out <dir> --frames 21000 --press <chipref press tokens>

It builds the view (carrying `native/audio/bin`'s built extension, or `--extension FILE`), runs the play scene
under `xvfb-run` with the Dummy audio driver (it consumes in real time), capture and tap dump armed, then judges.
On a software-rendered host the law is host-timing dependent mid-sound (S398 r11: one underrun gap in a 3000-frame
run), so the verdict is a DIAGNOSTIC: `verdict=equal`, or the first mismatching tap frame, the differing frame
count and the longest zero run inside the compared span (an underrun's inserted silence). The judge's own mutation
controls (`pace_check.py mutate <capture> <out> delete|duplicate|swap|gap64`) each break the law — one frame
deleted, duplicated or swapped, or a 64-frame zero gap — and `pace_check.py compare` alone judges existing files
(`REFUSED` by name for a missing file or a byte count that is not whole stereo frames).


The capture, the tap, the PNGs and the wav are cartridge-derived: keep `--out` outside every repo (C1).

## In step (port-094)

Each handed game frame k asks the feeder to advance through frame k's comparison points
(`Feeder.advance_for_frame`, before anything plays that frame). This is the prescribed-method experiment, not an
accepted in-step implementation: immediate deliveries can advance the chip beyond the pipe's picture lead.
The movie judge prints that excess on the result line as the `a3_diag` diagnostic even when the sound stream is
lossless — judged and named every run, never blocking (port-097).
The feeder is powered before the
runner starts (`Feeder.start()` in the scene's `_ready`: the worker's own start would come too late for the first
hands), and the feeder's wrap-up happens at the scene's run_finished (`Feeder.host_wrap`). `movie.py` judges a3 on
the feeder's step log (`step.txt`, one row per handed frame) against the capture's `samples.bin.idx`: for every k,
`idx(k) <= made(k) <= idx(k + capacity + 1)` with the pipe's own capacity field; `--test-skip F` skips the advance
on one frame (fails a3 at F), and `--tape FILE` feeds the engine a tape from the capture's own oracle session
(`native/diag/heldout-sound/record.py` records tape and chip capture together; a fresh capture only matches the
engine when the tape comes from that same session).

## The pad (port-101)

The engine used to read the pad only from a recorded tape (`runner.gd` `nmi_input` -> the tape's pad rows). Play mode now
has a live pad: `pad_input.gd` installs one InputMap action per SNES button (`snes_B`, `snes_Y`, ... `snes_R`), each
with a default keyboard key (physical key) and a default joypad button (any device), and builds the joypad word the
original's NMI stores at 7E:0EC8 from the actions' state at the NMI: high byte B Y Select Start Up Down Left Right, low
byte A X L R (Start = 0x1000, B = 0x8000, R = 0x0010; `engine/chain/nmi.gd` names the same bits).

| Button | Key | Joypad (JOY_BUTTON_*) | Word bit |
|---|---|---|---|
| B | Z | A | 8000 |
| Y | A | X | 4000 |
| Select | Backspace | BACK | 2000 |
| Start | Enter | START | 1000 |
| Up | Up arrow | DPAD_UP | 0800 |
| Down | Down arrow | DPAD_DOWN | 0400 |
| Left | Left arrow | DPAD_LEFT | 0200 |
| Right | Right arrow | DPAD_RIGHT | 0100 |
| A | X | B | 0080 |
| X | S | Y | 0040 |
| L | Q | LEFT_SHOULDER | 0020 |
| R | W | RIGHT_SHOULDER | 0010 |

The left stick and triggers are not mapped (the d-pad buttons are the directions). Opposite directions pressed together set both bits (Left+Right = 0300): the word is what the pad reports, nothing is
filtered that the original does not filter. (The oracle's own recording does not carry such a pair: in the session
`--press 2530:Left --press 2530:Right` the oracle stored word 0 for those frames. The port's live word is the card's
rule — the hardware's — and that difference is not checked here; it is named so nobody reads the recordings as
evidence for or against 0300.)

**The source.** `runner.gd` has a static `pad_source` (a `Callable(host frame, next NMI's host frame) -> word`, invalid by default). While it
is invalid `nmi_input` is the tape path, byte for byte as before. While it is set, every NMI asks it for its word and
the tape's pad rows are not read; the tape's other columns (the clock, `nmi_frames`) are unchanged. `play.gd` sets it
to `PadInput.live` (`NATIVE_PLAY_PAD=live`, the default); `NATIVE_PLAY_PAD=tape` and every movie run (`--write-movie`,
`movie.py`) keep the tape path, a movie being a recording and not a game. The engine runs in the boundary pipe's worker
thread; Godot's `Input` state is mutex-guarded, so the engine thread reads the action states at its NMI while the main
thread's window delivers the keys.

**Latency (port-102).** The engine runs ahead of the display only by what the picture path buffers: the boundary
pipe's capacity (`40-demo.gd` QUEUE = 1) and the records the native source holds back for their rows. The source
(`poweron/pipe/native_source.gd`) no longer holds a fixed FIFO of 16 records: a record b leaves as soon as no row
labelled at or before b can still arrive, i.e. once the boundary after b has delivered its rows AND no text call still
queued in `engine/chain/rows.gd`'s `tq` began in or before frame b (a text call's rows leave when it returns, labelled
with the frame it began in). So a record waits one boundary, and longer only while a text call that began in its frame
is open (the demo's window fills, the name screen's letter glyphs). HOLD = 16 is kept as an upper bound only (a forced
release is counted; a row that then comes late is the named `row-late` stop), so an open call can never stall the
pipe. Measure and play run the same source, rule and capacity. The source's census (open log `demo.native`) prints
the release mode, the wait histogram, the most records held at once, the deepest wait and the text call behind it,
and the forced releases. Any stop of the picture path (row-late, no-picture, a provider refusal) ends live play mode
by its name (`play: STOP <name>`, exit status 3) instead of leaving the window waiting.

Diagnostic: `NATIVE_PLAY_PRESS=2300:Start:6,2380:B` sends real key events on the main thread when that game frame is
drawn; with `NATIVE_PLAY_PAD_REPORT=<file>` play.gd writes per press, on ONE clock (the display frame): the frame drawn
when the key was sent (`issued_at_drawn`), the label b of the first NMI that read the button (`runner.gd` static
`nmi_label`: boundary b precedes NMI b), the display frame of the picture that NMI made (`picture_drawn_at` = b + 1;
40-demo draws record b at frame b + 1 or stops by name) and `latency_frames` = their difference. A press no NMI read
(one inside the title -> name load, whose frames run no NMI) is listed with `read=no`, never dropped; the tape clock's
host frame of the reading NMI is kept beside it (`tape_clock_nmi_frame`, which drifts across the load).
`python3 native/play/test_play_latency.py judge <report> --from <first name-screen frame>` judges a report: every
press from that frame on read, its picture at most 6 display frames after the press, at least 10 presses, one held
40 frames, no stop.

## The game (port-123)

A play run with **no tape configured** (no `POWERON_TAPE`, no movie writer, no `POWERON_PAD`, `NATIVE_PLAY_PAD` not
`tape`) is THE GAME, not a check: `play.gd` then selects the port's own clock itself — `POWERON_CLOCK=native` when the
environment names none — and sets `NATIVE_PLAY_NO_HORIZON`, so the chain's clock never stops the run at a frame count
(a game has no horizon; `engine/chain/clock.gd` keeps `horizon` -1). The session ends the way a game ends: a stop of
the picture path by name (port-102: `play: STOP <name>`, exit 3), the engine's own stop by name (port-143, the next
section: the same line and exit), or the runner's frame budget running out, with which
the boundary consumer closes and the run stops with it (`engine/chain/runner.gd`: the pass loop honours
`boundary_closed`, so a no-horizon run never spins past its consumer). A tape given to the play scene still selects
the check path (the tape clock) exactly as before; a `--clock` the caller set is never overridden.

The native clock's two nested-pass decisions (`clock.gd` `native_nested_round` / `native_nested_poll_nmi`) are what
take the game past the prologue's first nested text-host pass (8E:E3EF at 8C:A5E2: the town prologue): the nested
entity loop's round count comes from the clock when the call's recorded list holds none, and the nested poll's NMI is
made by the clock when the call holds no run-index NMI. The tape and hybrid clocks never consult them. Under the
native clock the clock's `native_guard` refuses BY NAME every recorded timing input the runner's job carries (a
timing file, the boot timing, pad rows, the boot paths' recorded frames, a policy input, the loaded tape's flight
rows) before the first picture — `no recording` is an engine rule, not only the open audit.

Diagnostic: `ENGINE_ENTRY_PCS=8FCD51,8CD241,...` makes the runner log (its out doc's `entries`) the first entry it
sees of each listed PC — a call of the pass skeleton (top-level or nested) — with the pass's frame and the zone word
of the current mode entry (WRAM `$7E:0ADB`, the cell `clock_check.py run` prints as `zone_words`); `ENGINE_ENTRY_ALL`
names a file that takes one JSON line per call entry (a mapping diagnostic, read by no engine path). A listed PC the
port does not enter as a call of its own is logged `absent`; `native/checks/native_play_check.py` binds it to the
port routine that contains it (the check no longer binds an absent PC to a value: E3, E4 and E5 run inside the object
pass and are printed "not observable in this fence").

Diagnostic (port-124, off when the env is empty, nothing else changes — tape and hybrid runs are byte-identical):
`RUNNER_ZONE_ROUTE_OUT=<file>` makes the runner write one line `b kind zone x y` for the first boundary and for every
boundary whose image differs from the previous boundary's in the zone word `7E:0ADB`, the boy X word `7E:4EA3` or the
boy Y word `7E:4EA5` (the zone word, collapsed, is the route into the first room); `RUNNER_IMAGE_AT=<labels>` with
`RUNNER_IMAGE_DIR=<dir>` writes the boundary image (the port's 128 KiB WRAM image in the original's layout) at those
labels to `<dir>/at<b>.bin`. `native/checks/native_play_check.py` (`port`, `oracle`, `bp`, `shift`, `compare`) reads
them: the route is checked word for word against the original's per-frame zone word, and the boy's X, Y and tile word
are checked at six checkpoints of a Right then Up hold from a matched start (the walk starts d labels after the
original's, d making the frame counters `7E:0100` differ by a multiple of 16 — the step depends on the counter's low
bits). The port's frame counter counts every label, the original's skips its lag frames: the start is matched, not
the clock.

`NATIVE_PLAY_PRESS_MODE=label` (play.gd, DIAGNOSTIC presses only; empty keeps the real key events at the drawn display
frame, the live pad of the game): each press `F:B:H` is ORed into the pad word at the NMIs labelled `F` to `F+H-1`
instead of being issued as key events at the frame the main thread has drawn. It is not evidence for the live pad; it
exists to tell a race of the key events from a difference in the engine. The display trails the engine thread by a
run-dependent number of frames, so with key events the same script reaches the game at labels that can differ by a
label from run to run (k1 against a label-mode run of the same script: the walk starts one label later).

The pad around the walk must be matched too (port-124): the port's press script is the original's with every event at
or after W-150 moved by d (`native_play_check.py port-press`), the B presses included. A B pressed while the boy walks
up stops him (his flags word +$10 gains bit $20 the step after the pad word carries B, and he moves no further), so a B left at its absolute label reaches a walk that starts d labels
later d labels early and the port's boy stops short: script v60, d 4, B at label 18780 against a walk at 18764: the
port's boy stopped at Y 231, the original's at 227 (the wall); with the B moved with the walk both stop at 227 and
all six checkpoints are equal. `compare --press-oracle F --press-port G` prints the walk-relative pad alignment.

port-134's amended rule: the port's script is the original's with every event at or after W-150 moved by **d-1**
(`port-press --d d-1`), because a key event reaches the engine's pad word ONE label after it is sent (S337: with the
walk at W+d and every key event from W-150 on moved by d-1, boy X/Y are equal on all 144 frames W-10..Wu+50). The
validity gate is the pad word itself: 7E:0EC8 in the port's image at label f+d must equal the original's after frame
f for every f from W-20 to Wu+10 — read from both sides' checkpoint images before any outcome word is read; if it
differs the draw is invalid and the script is fixed, never the outcome. `compare --press-oracle F --press-port G`
prints the walk-relative script alignment: EQUAL at the one-label key-event lag for such a script (the one-label
offset printed as a diagnostic), EQUAL at lag 0 for a script moved by d.

## The engine's stop (port-143)

When the ENGINE ends a live-pad run by name — a set-aside routine or an arm that is not transcribed, whatever the
runner records in the run directory's `native-out.json` — the person's window says so. Until port-143 the runner's
wrap ended the native run by name inside that file while the window kept showing the last picture (port-141's shape:
the stop at NMI 27268, the window ended only by its close at frame 36300) — every person's run ends at some named
stop until the whole game is ported, and the person must see which.

The replay writes its result (`native-out.json`, `POWERON_OUT`'s directory) when it ends — mid-run, while the runner
keeps drawing frames — so the play scene polls that file once per drawn frame. The file's (mtime, size) stamp is
snapshotted when the scene arms the pad (`_pad_setup`): the run directory is shared across a person's sessions (the
desk names the overwrite hazard itself), so only THIS run's write is read; a poll that lands inside the write parses
no dictionary and the next frame re-reads. The stop is named by `measure.py`'s `engine_stop` rule (port-096): the
last segment's stop, else `runner error: <first error>`, else the last named stop, else none (the horizon, the
title's wait — no stop, no line). On the stop the scene prints exactly one `play: STOP <name>` line — `<name>` byte
for byte as the runner recorded it — and asks the runner's own `request_stop` (port-140): the run ends through its
normal end path (the replay's worker joins before anything quits, port-142 r2), and `run_finished`'s stop branch
re-reads the final file and takes `_finish("stop")` — the same end a picture-path stop takes (port-102), exit 3.
The runner's own `quit(0)` follows `run_finished`'s emit on the same stack and Godot honors the LAST quit, so the
runner leaves the tree first (port-093's intercept; its quit line aborts with the one expected script error) and
the scene's `quit(3)` stands. The play summary carries the stop in its `stop=` field — the raw stop text, `none`
when the run ended without an engine stop; a pending window close still owns the end (`end=window_close`, port-142:
the poll stays silent once the close asked the run to end). `native/play/test_engine_stop.py` is the check tool:
the byte-for-byte laws, the field's presence by name (master ac4245c's banked shape refuses), the exit law, and the
close/no-stop shapes.

## The scripted pad (check mode)

`POWERON_PAD=scripted` (with `POWERON_PAD_DEVICE=key|joy|mixed`, default key) makes `poweron.gd` hand the runner
`PadInput.Scripted` as the pad source: the runner keeps its own tape clock and asks the source, before each NMI, for
the NMI's host frame and the host frame of the NMI after it. The source makes Input's state the tape's joypad word of
that frame by REAL InputEvents (`Input.parse_input_event` + `Input.flush_buffered_events`, one event per button whose
state changes: keys for `key`, joypad button events for `joy`, alternate buttons of each for `mixed`) and reads the
word back from the InputMap actions.

**The events are sent on the main thread**, in lockstep with the engine's NMIs. The engine thread (the boundary pipe's
worker) calls `source(frame, next_frame)`: if the pressed set already is the recording's word of `frame` it reads the
word back at once, else it waits (the gate) until the main thread has applied the events of `frame`; having read, it
announces `next_frame`, the host frame of its next NMI. The main thread cannot be asked (it blocks in the pipe until the
engine's next record), so `poweron.gd` calls `Scripted.service()` between the frames it takes from the pipe: it
applies the events of the announced frame and wakes the gate. The events of frame g are thus applied after the
engine read the NMI before g and before it reads g. A gate that gets no service in 60 s gives up by name
(`gate_timeouts` in the census) and reads the stale state, which shows as a wrong word, never as a hang. The census
(open log, `pad_input`) counts the events by thread: `events_main_thread` must equal `events` and
`events_off_main_thread` is 0 (a caller that is itself the main thread, as the unit test's single-thread runs, applies
its events inline). The script has its own copy of the key, joypad and bit tables (`Scripted.SCRIPT_*`, equal to the
shipped ones on the shipped tree, pinned by `test_pad_input.*`): a swapped binding or bit in `PadInput` shows as a
wrong word.

`native/poweron/measure.py --pad-input scripted [--pad-device key|joy|mixed]` runs it (the default `--pad-input tape` is
the unchanged tape path); the result's `detail.pad_input` names it and `detail.engine.pad.words_md5` is a digest of the
run's per-NMI `[n, word read]` list, so a tape run and a scripted run of one session compare in one field. The envs are
check-only: the official measure refuses them by name like the other test seams.

Tests: `pytest native/play/test_pad_input.py native/poweron/test_measure_pad.py native/play/test_play_latency.py
native/poweron/pipe/test_row_release.py`.
