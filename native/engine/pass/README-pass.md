# README-pass — the frame-logic pass 8E:E3EF and its small systems (port-074)

## What each part does
- `skeleton.gd` `run_pass`: the pass's decisions in order — the music-request ring (8C:F522); the $22EA bit 3 /
  $0104 bit 12 latch (sets $22EA bit 5); the pass clock $0B19/$0B1B; the scene state $143E (0: the VM block, $FFFF:
  skip it, else 8E:E124 first); the VM loop 8C:D3E2, 91:C62E, the object pass 8F:AF5F, 91:BA84, 8F:950B; the
  brightness step 8E:E5AE, the music fade 8C:89B7, the HUD 8F:8979, the markers 8C:CA8E, the map pass 90:983E; the
  object runner on slot $0DED while $0CB5 is set; the sprite systems, 91:98EE, 90:DBC1, 8C:C7F9, 90:98F2, 80:8FED and
  the entity loop 8F:97C8. `pass_enter` / `pass_leave` hold the caller's state as named values (bank, x, y, the dp
  $7E word). `call_system` makes a plain call into a readable small system (and the brightness step) and enters
  every system of another fence (and the VM loop and the HUD) with the JSL's return frame.
- `small.gd`: `pass_music_request` (8C:F522), `pass_shake_countdown` (90:98F2), `pass_oam_reset` (80:8FED),
  `pass_sound_fade` + `pass_fade_out_requests` (8C:89B7), `pass_mode_dispatch` (91:C62E), `pass_colour_requests` +
  `pass_odd_frame_colours` (91:BA84, 90:CA01), `pass_markers` (8C:CA8E), `pass_queue_step` (8C:C7F9),
  `pass_record_steps` (91:98EE), `pass_sprite_records` (90:DBC1), `pass_health_blink` + `pass_plain_colours` +
  `pass_blend_step` + `pass_blend` + `pass_multiply` (8F:950B, 8F:9597, 8F:954C/95B4, 90:D36F, the multiplier).
  Arms no recording reached stop by name (`... not transcribed`), as before. `run(h, target)` returns each system's
  outcome: the values it decided on, by name (the music request, the ring top, whether it was pushed, the list walk's
  end; the countdown left; whether the fade moved, its step and level sum; the second party record; the marker word;
  the queue's read end; how the blink ended and the word it last decided on). The skeleton keeps the last one as
  `pass_outcome`; the engine uses none of them, the harness adapters map them onto the recorded exit registers.
- `landed.gd`: `run_8EE5AE` is a plain call of screen/brightness.gd `step` that returns the values the step decides
  on (the cap $0B8B, the latch $0B83, the INIDISP shadow $0106, read before its stores): the derived exit values as
  returns. `f_8CD3E2` (the VM loop) is unchanged (left).

## Boundary manifest (strict lines that stay; kind, partner outside this fence)
- skeleton.gd:84 K2 — the slot argument Y = $0DED of the object runner 9080D2 (fed by the harnesses; chain/runner.gd).
- skeleton.gd:102 K3 — the caller's DB, X, Y read at pass entry (chain/runner.gd run_pass; checks/chain_check.py).
- skeleton.gd:103 K1 — the pass frame's depth, seven bytes (systems of other fences run at the original's S:
  objpass/system.gd run, mappass/system.gd run, sprites/system.gd run, entity_loop/system.gd run).
- skeleton.gd:104 K2 — the systems' data bank $8E (same partners as line 103).
- skeleton.gd:112 K1 — the frame popped (chain/runner.gd run_pass).
- skeleton.gd:113..118 K3 — A (the dp $7E word), Y, X, DB and the last pull's Z/N at the pass exit
  (chain/runner.gd run_pass; checks/chain_check.py pass-entry compare).
- skeleton.gd:119 K1 — the pass's RTL to its caller's JSL (chain/runner.gd run_pass; pass/test_pass.gd).
- skeleton.gd:158..159 K1 — the JSL return frame for systems that return by RTL (hud.gd f_8F8979,
  objpass/system.gd run, mappass/system.gd run, sprites/system.gd run, entity_loop/system.gd run, the fed calls).
- small.gd:160, 165 K2 — the senders' entry width (objpass/sound.gd `_84F1` counts the call at its caller's width).
- small.gd:162, 164 K2 — the sender's exit word read right after the call (objpass/sound.gd `_84F1`, via
  objpass/objpass.gd `emit_sound`).

## Left (strict lines not rewritten; diagnostics)
- small.gd `f_8C89B7`, `f_90D36F`: the register-file entries that pass/vm_adapter.gd (the VM fence) calls with the
  return frame pushed (text-box fade 8C:89B7 from opcodes $58/$59, the blend 90:D36F from the fade loop): kept
  byte-identical to the reference (frozen interface; the pass itself calls the readable functions).
- landed.gd `f_8CD3E2`, `_vm_run`, `_vm_wait_*`: the VM loop (not reached this run).

## Harness adapters (test side)
The harness compares are master's: every recorded entry and exit register of every call (A, X, Y, S, DB at 16 / 8
bits, exit P under $F3, entry P widths), the pass exit registers, cells, I/O, events. The readable code works no
register; test-side adapters (test_small.gd, loaded by the harnesses only) rebuild the original's registers from the
named values:
- `pass_exit_registers(h, target, entry, outcome)`: per system, the exit registers the original leaves on the
  recorded paths, from the system's outcome and the entry registers it passes through (e.g. 8C:F522: A the request
  or 0 after a walk, X the ring top or the walk's table index, Y the entry Y's low byte or the last list offset,
  C the last compare, N/Z of the caller's bank pulled back; 8C:89B7 moving: the sender's A/X/Y and the flags the
  sender restores, C/V of the step + level sum; 8F:950B per its end; 8E:E5AE from the step's decided values).
- `pass_skeleton_registers(h, target, previous)`: the skeleton's own register effects ahead of a call (LDA $7E before
  8C:F522; LDA $143E / CMP #$FFFF after it; LDA $0CB5 after the map pass).
- `pass_run_unit(h, target)`: a unit's plain call, the return address popped (the unit's entry S is after the JSL),
  then `pass_exit_registers`.
- test_pass.gd: `call_begin` applies `pass_skeleton_registers`, keeps the entry registers and compares the full entry
  (a plain call has no frame: its S is compared without the push); `call_end` applies `pass_exit_registers` for a
  plain call, then master's full exit compare. DECLARED is master's (8F:8979 only).
Calls through the landed palette seam (80:85FA, palette_request.gd: no register output) keep master's register
image there (the blend tail: A = X = $001E), so those recorded calls differ from the recording exactly as on master
(default session: 20 calls, exit A $001E / X $001E against the recorded $0031 / $002A; receipts r2/kinds-c4-def.txt).

## Coverage
Per small system the recorded calls the check ran are printed by pass_check (`a1_calls` / `routine` lines) into the
port-074 receipts. Nothing is set aside.

## Port-078 round
The fetch evaluator is entered by values here (pass/vm_fetch.gd `land_fetch`, README-fetch.md); the VM host's two dead
unit-entry seams h_8FC279 / f_8085D8 and PASS_ENTRIES are deleted. The pass's own files are byte-identical to
port-074's verified candidate (md5s in the port-078 handoff); pass/vm_adapter.gd still calls `f_8C89B7` /
`f_90D36F` with registers, as listed above. pass_check prints the recorded calls per small routine (`a1_calls`
lines) into the port-078 receipts (a1/).

## port-148: the pad-sequence lists and the SELECT hand-over
- 8C:F522 keeps a ring of the pad words $0EC8 (a new word pushed when it differs from the top entry) and walks the
  table 8C:F617 of word lists against the ring from its top. A list matched to its end (8C:F571) names its handler
  in the word after the end, less one (the original pushes it and returns into it): `pass_sequence_handler`. The
  list of the SELECT bit alone names 8C:F57D, `pass_select_pressed`: a pending SELECT script ($0EB4, top bit clear)
  stays a stop by name (8C:F58D, 8C:D241); none pending and neither party member busy (+$10 bit 5), the leader
  switch 8C:F5A8 `pass_switch_leader` runs: the blink's colours put back, the leader word $0F44 flipped between
  $4E89 and $4F37, the new leader's alert cut to $400 and its follow track (+$98) handed to the old leader
  (restarted at its cell, 8F:98E8 path.gd `restart_track`), the new leader's own track freed (8F:98C7).
- 8F:950B with the dog leading runs 8F:960B, the same blink on the dog's record, colour list $0A79 and CGRAM $F1
  (`BLINK_DOG`; `BLINK_BOY` the boy's).
- Checked on the original's recorded calls by checks/dog_switch_check.py (test_small.gd `replay_dog_switch`).
