# Screen systems

`camera.gd` transcribes the camera updater, fractional speed accumulator, signed seek,
chase/dead-zone branch, level bounds and script-visible publish. Its state is held in
the VM's WRAM dictionary, with the game's addresses; the target and speed words are
written by the director, not a scene timeline.

`brightness.gd` transcribes the target-latch INIDISP stepper, force blank, and the
blocking main-loop transition 8E:E563 with its 80:85D8 force-blank tail, stepped once
per frame (`black_call`, then `black_frame` until it returns). Fade direction is the
relation between the target latch and the current shadow, not the identity of the scene.

The runner (`poweron/segments/30-title.gd`) drives the main loop around a scene exit:
after each frame-logic pass the object-upload runner 8F:8979 updates its `$0B29`
request bits and reports its 80:858C waits (one per party handle whose upload is not
suppressed); the loop's flag check 8E:E518 follows those waits. When `$22EA` bits 3, 4
and 5 are set, 8E:E533 calls the transition, the main loop takes 80:8BB5 -> 80:8C70
(`$22EB` bit 2) into a second transition, then 80:8CC1 clears the variable page, boots
the post scene and 90:8E95 resets the camera. Every frame of that chain comes from the
routines' own waits; the tape supplies only the pass that sets the flags.

The drawing segment consumes `FrameState.screen_draw`, the preceding boundary's
camera and INIDISP shadow. The logic segment writes `POWERON_LOGIC_STATE`; the
independent `native/checks/logic_state_check.py` compares the declared byte cells
at `run_to f`, `status`, `mem_read` boundaries and keeps counting after a mismatch.
The log's header is the authoritative owned-cell set. It includes camera positions,
published bounds, target words, speed and fraction, brightness and fade latches.

The historical intro timeline remains a check-side second model. The `law`
subcommand prints its rows next to the engine boundary rows; it supplies no runtime
input. The renderer does not open that timeline resource. TitleObjects retains its
endpoint-only compatibility read, explicitly named in the open audit.

## Incomplete hand-off work

The title's scene-change opcode 22 (8C:DF5A) is a named suspended engine call. The
incoming scene's loader (90:8E95 for the next scene, the entity spawn 8F:B3E5) and that
scene's zone thread are not imported or executed: the next scene's first pause (opcode
26 -> 90:94B0 placement, the fade-in latch) and its pass tail are therefore missing from
the runner, and the comparator reports them at the end of the requested interval.
No recorded phase endpoints, extra tape fields, captured cells, or copied timeline
rows have been substituted for that missing engine work.

## Synthetic controls

Run from the project root:

```sh
~/.local/bin/godot --headless --path native --script res://engine/screen/test_screen.gd
~/.local/bin/pytest -q -p no:cacheprovider native/checks/test_logic_state.py
```

The vectors use synthetic cells and exercise seek direction, landing, fractional
carry, publication, fade direction, cap/latch behavior and forced blank. Comparator
vectors check corruption, ownership, missing boundaries and continued counting.
