# native/audio — the sound chip inside the port's run (port-086)

Charter G2 milestone 4: the sound chip runs the game's own sound program, fed by the engine's reimplemented
main-CPU side, and its state equals the original's at every frame. The chip is the embedded bsnes SMP + DSP
(`audio/`: the verbatim core in `apu/` + `spc700/`, the flat host clock and C API in `host/`, the Godot binding in
`godot-host/`), loaded into the port's own Godot process at run time.

| file | role |
|---|---|
| `soe_audio.gdextension` | the extension manifest (linux + the web side modules `bin/libsoe_audio.web.template_release.wasm32[.nothreads].so`) |
| `loader.gd` | loads the extension with `GDExtensionManager.load_extension` when the library exists; on the web takes the export's own load, naming why not either way |
| `feeder.gd` | measure mode: one chip, fed live by `engine/objpass/sound.gd` while the runner's free run plays |
| `audible.py` | the tool: the port's measure run with the feeder on, judged against a chip capture |
| `web/` | the browser check (port-117): the same chip as a web side module in headless Chromium |
| `bin/` | the built libraries (gitignored) |

## Build

    GODOT_CPP=<a godot-cpp 4.x checkout with its static library built> bash audio/godot-host/build.sh

builds the extension (SCons, template_debug, linux x86_64) and copies the library to `native/audio/bin/`. Without it
the port runs exactly as before and prints one line `sound off: extension not built (...)`.

    EMSDK=<an emsdk with emcc 4.0.20> bash audio/godot-host/build.sh --web

additionally builds the web side modules (both thread variants) for Godot's official 4.7 dlink web templates —
see `web/README.md` for the browser check that judges them.

## Measure

    python3 native/audio/audible.py --capture <chip capture dir> [--ipl FILE] [--out DIR]

The capture comes from `audio/chipref/chipref.sh build-oracle` + `capture` (the original's chip at one point per
frame, frames 0..6581; cartridge-derived, kept outside every repo). The tool checks the capture, the IPL and the
library (`REFUSED <reason>`, exit 2), writes a positions-only schedule (write positions and comparison points; no
recorded value reaches the run), runs `native/poweron/measure.py --json --frames 6581` with the feeder on through the
environment, checks that the judged point records are the ones the feeder wrote in the run (md5 in its summary),
judges them with `audio/chipref/chipref_compare.py` and prints

    audible frames=6581 equal_prefix=<n> first_diff_frame=<f|none> delivered=<d> recorded=<r> extra=<e> missing=<m> stopped=<frame|none>

exit 0 only when every frame is equal and the delivery matches the recording exactly (delivered == recorded,
extra == missing == 0, no stop).

The feeder: true IPL bytes, zero APU RAM, the DSP's fast batching mode (the oracle's); the engine's i-th byte lands
at the capture's i-th write position (a write recorded inside SMP instruction N lands where completed ==
max(N, 1) - 1, the port-081 landing law); one `CRPT` record per comparison point from the same chip. Every chip call
is bounded (`run_bounded`, the stall guard in `audio/host`): a core that spins is ended and reported as
`stopped=<the first frame it could not reach>`; it is never run again and the run goes on.

Test switch (off unless named; the tool prints an `audible test-switch` line first): `--test-change I` (the engine's
I-th byte delivered with its low bit flipped), `--test-suppress I` (never delivered), `--test-dsp-slow` (the DSP's
one-clock mode).

## The sample tap (port-090)

For the play scene (`native/play/`) the feeder arms the sample tap of `audio/host` when `NATIVE_AUDIO_TAP` is set
(before the chip powers): every sample the chip makes, in order, kept in a FIFO the play scene drains
(`SoeAudio.tap_push` / `tap_take`) and, with `NATIVE_AUDIO_TAP_DUMP`, in a raw dump (int16 left, int16 right,
little-endian); `NATIVE_AUDIO_TAP_INDEX` gets the tap's count at every comparison point (`s <frame> <samples>`). The
feeder's summary line ends `tap=<on|off> tap_samples=<n>`. `audible.py` sets none of them; `native/play/movie.py`
sets all three. `write_schedule` (the positions-only schedule) is shared by both tools.

`feeder.gd` is not changed by the browser card; `web/`'s scene replays a capture's own recorded writes instead of the live engine (that live-browser leg is the next card).

## The browser build (port-117)

The same extension runs as a web side module inside Godot's official 4.7 dlink web exports:

    EMSDK=<an emsdk with emcc 4.0.20> bash audio/godot-host/build.sh --web    # both thread variants -> bin/
    python3 native/audio/web/webchip.py --capture <a chip capture with --chipref-samples>

The manifest names the web libraries (`web.release.wasm32` for the threaded template, `web.release.wasm32.nothreads`
for the nothreads one, plus the debug keys); `loader.gd` on the web finds the class the export itself loaded
(variant/extensions_support=true) or names the library of the running feature set and why there is no chip.
`web/`'s tool exports the replay scene privately, serves it, runs it in headless Chromium and judges the chip
against the original at every comparison point and on the PCM — `web/README.md` has the whole run.

## In step with the picture (port-094)

`Feeder.advance_for_frame(k)` (the play scene's thread, once per drawn game frame) advances the chip through the
comparison points of frames <= k, each point still taken at its exact recorded position. This attempts to supply
the due frame's samples from power on; it does not limit advancement caused by deliveries. The advance never passes a write the engine has not delivered yet
(the landing law): it stops before the first such boundary and waits for that write's own delivery, which keeps
advancing the chip as before (`deliver` -> `_points_through`/`_run_to`). The play scene's thread and the runner's
worker thread share the chip: ONE lock (`feeder.gd`'s `mu`) covers every chip call. Each hand writes one step-log row
`m <frame> <made> <unhanded>` to `NATIVE_AUDIO_STEP_LOG` (`made` = the tap's sample count at that moment, `unhanded`
= the boundary of the first recorded write the engine has not delivered, -1 when none is left) — the log
`native/play/movie.py`'s a3 judge reads against the capture's `samples.bin.idx`. The test switch gains `skip=<f>`
(skip the frame advance on game frame f). In movie mode the wrap-up (the final point catch-up, the tap dump close,
the summary line) belongs to the play scene (`Feeder.host_wrap`, at its run_finished): the scene outlives the
worker's shutdown while the pipe still holds the last records.

## Own mode: engine-declared protocol waits

The scheduled mode above remains the audible-demo measure. Explicitly selecting
`NATIVE_AUDIO_MODE=own` instead powers the same chip without opening a capture or
schedule. A nonempty `NATIVE_AUDIO_SCHEDULE` is refused in own mode. Unset mode
retains the old schedule-or-off selection; this change does not activate sound
by default in play. Supply `NATIVE_AUDIO_IPL` from the private IPL pipeline and
build the extension as above. No IPL or sound-program content is embedded here.

The engine keeps its own `echo_law`, handshake counter and state transitions.
The feeder returns no chip data to game logic. `sound.gd` declares the IPL ready
poll, transfer handshake bytes and their data partners, command sends, and echo
waits. A handshake echo is chased before the next byte except its explicitly
marked data partner. A send first chases the dispatcher, then the previous
send's counter echo, before delivering its bytes without intervening chip work.
An echo call chases the engine's current counter. A wait that expires is counted
but does not suppress a delivery. A stalled chip is never run again.

Clock targets use the calibration constant `CPF` in the feeder, with the base
sampled after `PRIME_INSTRUCTIONS` write-free instructions. The runner's
`Sound.stream_frame` setter requests frame advancement; gaps advance the clock
for the skipped labels too, capped at `POWERON_FRAMES` on the measure path:
the source can finish logic beyond the displayed horizon, but that tail must
not add chip time to the measured run. Repeated or regressing labels cannot
rewind it.
An upload may put the chip ahead; later frames add nothing until targets catch
up. In play the main-thread scene already starts the feeder and supplies
`advance_for_frame`; worker frame labels are then ignored, and wrap-up belongs
to `host_wrap`. Frame advancement cannot split a send or an upload data pair.

### The driver's real answers (port-139, PACED-SOUND)

A counter wait — `echo` (the engine's `echo_wait`) or `send_echo` (a send's
chase of the previous send's counter) — asks the command dispatcher's driver.
The engine's own upload paths (`send` of the upload command, then the
transfer's index/data pairs; `sound.gd`) hand the driver to the IPL, and while
the chip shows the IPL's ready signature on ports 0/1 — the same fact the
`ipl_ready` wait tests — the driver cannot owe or answer a counter echo: the
wait is answered by the handoff itself (the IPL protocol answers with upload
bytes, never with a counter; S393: at master six waits per no-input run ran
out their whole budget at the three song transfers, ports reading AA/BB). The
feeder records which side answered: after an IPL answer no `send_echo` wait is
taken until a counter wait ends on the counter again (the dispatcher is back;
the upload-complete send's echo arrives there). The upload's own index bytes
keep their port-0 chase (the IPL echoes each index), and nothing about the
delivered byte stream changes — only which chip run answers a wait.

Under the play clock only (`play_clock`), a chip lead of more than one frame
re-bases the frame clock: an upload legitimately puts the chip ahead (the
IPL's own receive/copy work), and the chip's time counts as real time — the
paced picture waits through the upload as the original's picture does (S396:
three absorbs per no-input run). The re-base is reported as `absorbs` and
`absorbed_frames` in the own-mode summary. Measure, tape and check paths keep
their clock (they run without a play host), and the capture mode is untouched.

`NATIVE_AUDIO_LANDING` names the private landing log (otherwise
`user://sound-landing.txt`): `sound-landing` header, byte
rows `w <completed> <port> <hex value>`, then an end row with completed count,
chip digest, and delivered-write total. The digest is MD5 over `point_blob()`
(the chipref body, excluding the sample buffer). `NATIVE_AUDIO_SUMMARY` receives
JSON with that digest and count, wait budgets, taken/expired waits by kind,
late frames, wait instructions and microseconds, wall milliseconds, and tap
sample count. The optional tap and dump use the same chip as the log.

Own-mode `NATIVE_AUDIO_TEST` accepts comma-separated `scale`, `seed`,
`drop_send`, `flip_send`, `waits_off`, and `no_dispatch` assignments. Drop/flip
indexes are zero-based command-send ordinals, not byte indexes. Flip changes
the low parameter bit. Boolean controls require the enabled integer form;
unknown, repeated, malformed, or out-of-range assignments are refused. These
switches require the measure output environment and are refused in the play
scene even if that environment was inherited; port-142's `starve=<kind>` is
the one exception (below). They never alter engine state.
The scheduled mode retains its separate existing test vocabulary.

## Sound waits report themselves (port-142, SOUND-WAITS)

Every own-mode wait that runs out of its budget prints ONE line at the moment
it runs out:

    sound-wait-ran-out kind=<k> own_frame=<f> send=<i> port=<p> want=<hex> seen=<hex>,<hex>,<hex>,<hex> used=<n>

naming the wait kind, the own frame, the send index, the wanted port and value,
the four port values seen when the wait gave up, and the instructions the wait
used (S400's r1: a sound runaway had run hundreds of wait budgets unseen while
looking like a hang). The per-kind counts live in `wait_stats`; `waits_text()`
renders them as `waits_<kind>_taken=<n> waits_<kind>_ran_out=<n>` fields, and
the play scene's summary (`NATIVE_PLAY_SUMMARY`) carries them (or
`sound_waits=off` when the own mode never ran). The feeder's own summary
carries the same `waits` object on every end of the scene: the frame budget's
clean end, a picture-path stop, and — since port-142 — a window close (the
play scene handles the close and wraps the feeder first), so a person's run
ended by its window leaves the counts behind instead of nothing.

`starve=<kind>` (a kind of `ipl_ready`, `handshake`, `dispatcher`, `send_echo`,
`echo`) gives ONE named wait kind a budget of 1, so a run-out can be produced
on demand in a person's run; the sound-on line names it (`test=starve=<kind>`).
It is the only own-mode test switch the play scene accepts — every other one
keeps its measure-only refusal — and an unknown kind is refused by name
(`sound off: test switch unknown wait kind: starve=<part>`). A timed-out wait
still delivers; the starve seam changes only the watching, never the bytes.

Run `native/checks/sound_latch_check.py --help` for the no-input own-mode
integration judge. It runs the existing frame measure, retains the complete
runner output and open audit, then invokes the external latch judge on the
landing log and on the original capture. The capture is never a port input.
a1 compares the two command lists under one horizon rule shared by both
sides — last delivery + completion: after the last delivered write the chip
runs on with no writes until the dispatcher pc `$0C08` is reached once,
bounded by a budget of instructions past the last write
(`--completion-budget`, printed by the judge with the list lengths at the
last write and at completion); a side whose completion never comes inside
the budget fails a1 by that name, never as a crash. a2 independently checks
the final instruction count and chip digest of the landing replay at its
logged final point, which may lie before or after the completion event.
Full chip-output prefix equality is diagnostic only, as are the per-side
horizon prints (last write, completion offset, final minus last write).
Negative switches are supplied explicitly by the caller;
the verifier must choose its own timing draws and send indexes.

Pressed sessions (port-132) run the same judge with `--store DIR --tape FILE`:
the store and input tape of a pressed recording (the four
`spikes/347-p2-store/cap.sh` steps), the tape's own draws and joypad rows
feeding the runner instead of the store's default tape. `result.json` then
carries the tape's md5 and joypad row count under `tape`; with no `--tape`
the measure call and `result.json` are exactly the no-input form. The check
refuses by name (`REFUSED capture horizon: ...`) when the capture's comparison
points do not cover `--frames` (points N covers frames 0..N-1), before any
build or run. `sound_latch_check.py capture-args --store DIR` prints the
chipref.sh capture argument list for the store's recorded press script
(`meta.json` `pad_script`) and its horizon — `store_frames`, `chipref_last`
(the `CHIPREF_LAST` to export) and `capture_args` (one `--press`/`--release
FRAME:BUTTON` word pair per row) — so the original's chip is captured with
the same presses as the store:
`CHIPREF_LAST=<chipref_last> bash audio/chipref/chipref.sh capture <oracle> <out> <capture_args...>`.

`--project` can name a private project view carrying the same native sources
and a separately built extension when the checkout's write fence excludes
build products. All logs, captures, builds and generated resources belong
outside every repo. This card makes no browser claim; the pressed-session
form is the `--store`/`--tape` run above.
