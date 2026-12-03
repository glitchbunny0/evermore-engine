# desk — one command from the user's ROM to the game in a window (port-140)

    python3 native/play/desk.py [--rom PATH] [--gen-root DIR]

gates the ROM (the repo's shared banked gate), builds the generated root with
`poweron/build.py` when it is missing, then runs `play/desk.tscn` in a window: the game
from power-on, on its own clock, heard, with **no picture stream on disk and no frame
budget** — and closing the window at any moment ends the run by name and exits 0 (before
port-140 the same close crashed the person's run: SCRIPT ERRORs from the engine's worker
thread, rc 134, core dump — S392 r3).

## The three pieces

1. `poweron/poweron.gd` — the picture-sink switch and the stop request (both port-140):
   `POWERON_DISCARD=1` opens no picture file and reads nothing back (frame_drawn still
   fires per frame; `POWERON_OUT` keeps its path and its directory, which the native
   source uses as its run directory), and `request_stop()` — the host stop request — ends
   the frame loop at the current frame through the runner's normal end path (segment
   shutdown, which joins the picture pipe's worker thread; open log; `run_finished`).
   With neither used, every measure, movie and check run is byte-identical to before.
2. `play/desk.tscn` + `play/desk.gd` — the desk scene. It hosts `play/play.tscn` as a
   person's run (untouched: the desk never edits the play scene, only its environment):
   when `POWERON_OUT` is unset (a person's run) the desk sets `POWERON_DISCARD=1` and,
   unless `NATIVE_PLAY_FRAMES` names a budget, the sentinel budget 100000000 frames (S392
   r3: starts and runs normally) — a person's session ends when the person ends it, not
   at the old 21000-frame default (~7 minutes). It turns the tree's auto-quit OFF, so a
   window close emits the root's `close_requested` signal instead of quitting; the desk
   turns that into the runner stop request, prints one named
   `desk: window-close stop at game frame N` line, and the process ends exit 0 after the
   play scene's summary (its audio drain first when sound is still playing — the same
   path every play run takes). A backstop quits exit 0 if the process were still alive
   120 s after the close. A run with `POWERON_OUT` set (a tool-shaped environment) is
   left exactly as its harness wrote it.
3. `play/desk.py` — the launcher above. ROM: `--rom`, else env `POWERON_ROM`, else
   `~/roms/soe/soe-G.sfc` (build.py's own default). Gen root: `--gen-root`, else env
   `PORT_GEN_ROOT`, else `~/.local/share/evermore/port-gen/<rom md5[:8]>` (build.py's own
   rule); built when missing or empty, kept when it holds files. It sets `NATIVE_GEN_DIR`
   and `POWERON_ROM` for the scene and `exec`s godot (`~/.local/bin/godot`, else the first
   `godot` on PATH; `--rendering-driver opengl3` like every run of this port), so the
   command's exit code is the game's.

## Environment

The desk reads `DESK_TEST_CLOSE_AT` and writes (a person's run only) `POWERON_DISCARD`
and `NATIVE_PLAY_FRAMES`; everything else is the play scene's own environment
(`NATIVE_PLAY_PRESS`, `NATIVE_PLAY_SUMMARY`, `NATIVE_PLAY_LOG`, ... work unchanged).

- `DESK_TEST_CLOSE_AT=<game frame>` — the test seam: when that game frame is drawn the
  desk emits the root's `close_requested` signal (what a window close emits), so a check
  can close the window at a deterministic frame under xvfb.

## Named refusals (exit 2, nothing started)

`no rom` (neither `--rom`, `POWERON_ROM` nor the default names an existing file) ·
`no rom: ... does not exist` · `rom gate refused ...` (the banked gate) ·
`generated root build failed ...` / `still empty` · `no godot` · `no display`
(`DISPLAY` and `WAYLAND_DISPLAY` both unset).

## The run directory (two desk runs at once)

The runner writes its files into `POWERON_OUT`'s directory — for a person's run that is
`user://` (`~/.local/share/godot/app_userdata/soe-native-title/`), shared by every
person's run of this project: `native-out.json` (the engine run's own summary),
`native-timing.json` and `native-free-rows.jsonl` when the run produces them, and the
scratch picture stream `play-frames.raw` (absent under the desk: the discard switch
means it is never created — before port-140 every person's run wrote ~224 KB per game
frame there, ~4.8 GB over the old default budget). Two desk runs at once therefore share
that directory: the second run's `native-out.json` overwrites the first's mid-run. Run
one at a time (the launcher runs the game in the foreground, which is the natural way).

## Checks

`play/test_desk.py` covers the launcher's refusals, its ROM/gen-root resolution and the
scene's environment law on synthetic inputs; the end-to-end runs (close by name, route
equality, fresh-root build equality) are the mission's receipt battery.
