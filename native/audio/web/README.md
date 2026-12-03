# native/audio/web — the sound chip in the browser build (port-117)

Charter G2 milestone 4, the browser leg of the audible demo: the SAME SoeAudio GDExtension (`audio/godot-host`, the
verbatim bsnes SMP + DSP behind `audio/host`'s C API) built with emscripten as a web side module, loaded by Godot's
official dlink web templates, judged equal to the original's chip at every frame — in a real headless Chromium. Not
a JavaScript chip, not an AudioWorklet port, not a pre-rendered recording.

| file | role |
|---|---|
| `webchip.py` | the tool: private web export → serve → headless Chromium → judge against the capture |
| `replay.gd` + `replay.tscn` | the replay scene baked into the export (the port-081 landing law, the tap) |
| `browser_webchip.cjs` | the Chromium driver (playwright-core): echoes the console, stops at the terminal line |
| `test_webchip.py` | tests on synthetic content only (no browser, no godot, no capture) |

## Build

    EMSDK=<an emsdk with emcc 4.0.20> bash audio/godot-host/build.sh --web          # both thread variants
    bash audio/godot-host/build.sh                                                 # desktop, unchanged

writes `libsoe_audio.web.template_release.wasm32.so` and its `.nothreads.so` to `native/audio/bin/` (gitignored).
emcc must be 4.0.20 — the emscripten of the 4.7.1 official web templates — or `build.sh` REFUSES by name (the
side-module ABI must match). The web build compiles against a private rsync copy of godot-cpp
(`$SOE_WEB_CPP`, default `~/.local/share/evermore/web/godot-cpp`), never the shared checkout.

## Run

    A=audio/chipref; D=<private dir>
    bash $A/chipref.sh build-oracle $D/oracle          # once; ~/.local/share/evermore/chipref/oracle works too
    bash $A/chipref.sh capture $D/oracle $D/cap --chipref-samples $D/cap/samples.bin
    python3 native/audio/web/webchip.py --capture $D/cap

checks everything (template, library, capture, IPL, browser; `REFUSED <reason>` + exit 2 otherwise), makes a
PRIVATE export under `--out` (default a fresh `$TMPDIR` directory — never inside a repo: the capture, the IPL and
the export are cartridge-derived, C1), serves it with cross-origin-isolation headers (the threaded variant needs
them), runs it in headless Chromium and prints, per variant,

    web-chip variant=<threads|nothreads> points=<n> equal_prefix=<n> first_diff_frame=<f|none> pcm_pairs=<p> pcm_equal=<yes|no>

exit 0 only when every comparison point and the PCM are equal. The scene's per-point list (`frame completed md5`
per point: the md5 of APU RAM 64 KiB + the 128 DSP registers, the bytes `chipref_compare.py` decides on) is echoed
on stdout and written beside the reference list as `<variant>-scene-points.txt` / `<variant>-ref-points.txt` —
byte-diff them against any independent recomputation from `points.bin`. `--variant threads|nothreads|both` picks
the template (`web_dlink_release.zip` / `web_dlink_nothreads_release.zip`), `--out`, `--timeout`, `--no-desktop`,
`--quiet-points` are what they say.

What the scene does (the `chipref_replay` law, through the extension, in the browser): true IPL, zero APU RAM,
the oracle's fast DSP mode; each recorded write lands at the boundary where `completed == max(N, 1) - 1`; whole
instruction stretches between landings (`run_bounded`, the stall guard); one line per comparison point; the tap —
armed before power — drained as the run goes into a live `AudioStreamGeneratorPlayback` (the sound is the live
chip's output) with the pair count at every point's index (`pushed + pending`: a dropped pair never leaves) and
the md5 of all pairs through the last point, taken from the tap's own raw dump.

## Negative controls

Each prints a `web-chip test-switch` line first and must FAIL its named check:

    --flip 5000        equal_prefix < points-1 from the 5001st write's frame (write 5000, counted from 0)
    --tap-drop-any     pcm_equal=no with every point still equal (the extension's tap_test drops one pair)
    --lib missing      the export without the web library: the loader's named reason, exit non-zero
    --lib linux        the linux library under the web name: the engine dies loading the non-wasm side module
                       ("need to see wasm magic number", a named FAILED line), exit non-zero

The scene's generator buffer holds the whole tap (140 s at 32000 Hz), so every pair really leaves through
`tap_push` and the dropped pair shows up as the off-by-one in the per-point counts.

## Diagnostics (printed, never blocking)

Browser wall per variant and the scene's instructions per second against the same scene headless on desktop
(`--no-desktop` skips); the `godot --import` core dump these minimal projects are known for (the export and the
run are unaffected); the web playback-type warning ("trying to play a sample from a stream that cannot be
sampled" — the web default playback type); the browser's console error count.

## What stays private

Everything the tool writes: the export (`proj-*/`, `out/`), the baked schedule/IPL/config, the browser console,
the per-point lists, the godot logs — all under `--out` (default `$TMPDIR`). The repo keeps only the tool, the
scene and the docs. The capture itself comes from `audio/chipref` and lives outside every repo.
