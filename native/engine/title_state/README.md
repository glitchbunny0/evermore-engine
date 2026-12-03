# engine/title_state — the title's entry state, produced natively (port-015)

What is here: the producers that replace two oracle-fed inputs of the title — the bolt children's spawn records
(start point, target, life, palette slot, ring slot) and the window-start seed of the text engine — computed from the
event VM's own events, the pass clock, the recorded RNG draws and importer resources. The VM runs with **zero boot
cells**: no declared input, no per-pass cell; its one engine input is the camera, published once per pass (from the
second pass) by the landed intro timeline law (`native/poweron/intro/law.gd`, equal to the oracle's `$BF/$C1` at the
pass entry on every pass of every draw: `camera_law_equal_oracle` in the check).

## Files

    title_state_import.py   importer: ROM sites -> <gen root>/15-title-state/title_state.json (pinned by md5, refuses by name)
    bolt_state.gd           class TitleBoltState: the stream evaluator, the palette allocator, the child ring, produce()
    seed_state.gd           class TitleSeedState: cam + the three boot cells of the text seed
    test_title_state.gd     headless job runner (VM with zero boot cells + producer) and self-tests
    README.md               this file

Outside the engine: `native/checks/title_state_check.py` (capture, check, negatives), `native/checks/test_title_state.py`
(second method: an independent Python model of the law, importer refusals, GDScript self-tests).

## The bolt children (settled)

The director's spawn op (B5, 93:E5FA..) fetches eight values: type, parent, `$46` (x), `$48` (y), `$4A`, `$02` (tx), `$04`
(ty), `$08` (life). `$46/$48` are the **slot-local words 22/24 the director sets once per pass** (op 1A at 93:E5D5 and the
next op), so the three children of a pass share one start point (104/104 passes). The two ROM streams are

    x = ((loc14 + loc0) >> 1) + (draw & 15)
    y = ((loc16 + loc2 - 10) >> 1) + (draw & 15)

where loc14/loc16 are the first child's target and loc0/loc2 the second child's (the VM's own `object_spawn` values), and
each `draw` is one fetch-operator RNG draw (operator 42, 8C:F057) of the director's slot. The importer reads the two
streams from the ROM as operator lists and refuses any operator outside the set the title uses; the producer binds the
locals from the events (a target stream that is one `loc` binds it, every other stream is evaluated and must equal the
event: `stream_checks` in the output) and takes the draws from the VM run's draw log by (frame, slot cell, program
pointer inside the stream). The palette slot is the allocator 90:CDA3 (slot 8 while it is free or already holds the type
record's key), the ring slot is the cursor of 90:DC58 (init from 90:DC44, stride and wrap read from the code).

**Finding that changes the VM mission's record:** the landed VM's `object_spawn` arguments a2/a3 are NOT the engine's
`$46/$48`. The VM's fetch operators 28/29 (shift left/right) shift the accumulator by the popped value; the ROM handlers
(8C:EF06, 8C:EF17) shift the **popped** value by the accumulator. a2/a3 in the VM events are `(1 >> S) + (draw & 15)` and
the like; the lead's "start minus (a2, a3)" cycle was the half-sum term. `vm.gd` is outside this mission's fence and is not
changed; the producer re-evaluates the two streams with the ROM's operand order, and the check prints
`vm_event_a2a3_equal_engine_start` per draw.

The draws are a measurement input by Timo's ruling (recorded draws consumed in call order); at run time the same
`draw: Callable` is the port's own RNG.

## The text seed (partial; the rest stopped by name)

`seed_state.gd` (class `TitleSeedState`) produces four of the eight seed fields:

* `cam`: the intro law's end point (512, 0), from `leg2_end` (`test_title_state.gd` `_camera`).
* `cell_23c5`, `cell_23c1`, `cell_241f`: **boot constants of the init routine 90:8E95**, stored once (frame 387 on the oracle)
  and never again up to the seed frame. The importer (`title_state_import.py`, key `text_cells`) runs two pinned straight-line
  ROM segments on a small concrete 65816 evaluator (it refuses on any opcode, read or store outside the law):
  - `90:8EEE LDA #$2000 / 90:8EF1 STA.l $7E23C5` -> 8192; `90:8EF5 TDC / 90:8EF6 STA.l $7E23C1` -> D register (0 at the TDC,
    measured on the oracle at the bp, default and High; `DP_BOOT`);
  - `90:8F64 JSL / LDA $0ADB / ASL / ASL / TAX / LDA.l $A0FDE5,X ..` reads the scene record (24-bit pointer, 4-byte entries) and
    walks it with `LDA [$8B],Y / INY`; the ninth read (record byte [8]) is stored by `90:9045 STA.l $7E241F`. The scene index in
    `$0ADB` is stored by the boot at `80:B3DA LDA.l $938006 / STA $0ADB` (a ROM word, 97). Record byte [8] of scene 97 is 0.
  The seed reads `cell_241f` as a word; its high byte (`7E:2420`) is not stored by the init (probe: no write to 2420 or 241F
  after the init up to f1760) and was 0 on the default and High draws, so the seed word is `byte | 0 << 8` (`high_byte_7e2420`).
  The pinned ranges are `boot_cells_seg1`, `boot_cells_seg2`, `boot_scene_store`; the data they read (the scene word, the pointer
  table, the record) is covered by the whole-ROM gate.

**Not produced**, each needing a producer that is not in a landed engine (the check prints the evidence per run):

* `obj`: x, y (704, 168) are in the VM's `object_table_call` event; fields +3C, +0C, +18 are set by the object's script (the creation
  code ends with `JSR $C3A4`, bytes printed as `seed.obj_creation_end`) - an object-script interpreter.
* `budget_refill`: dp `$D8`, the tile-load budget left at the frame boundary; changes per frame and per draw.
* `cache16` / `cache8`: empty at f1620, filled by f1680; the loads of the title's EMIT2 sprite path (and for cache16 the bolt's
  tiles in first-use order); differ across draws.

Per the mission's method these four are stopped, not built. Consequence: a complete produced seed is not available, so the
text engine is fed a seed whose `cam` and cells are produced and whose other four fields are the capture's (the check prints that
run next to the landed run: `text.gd fed ...`).

## Run

    python3 native/engine/title_state/title_state_import.py                       # gen root: 15-title-state/title_state.json
    python3 native/checks/title_state_check.py capture --out DIR [--entropy High] # one session: VM arms, text arms, bolt arms
    python3 native/checks/title_state_check.py check --gen GEN --default-a A --default-b B --high-a H --high-extra H2 --receipts DIR
    python3 native/checks/test_title_state.py
    godot --headless --path native --script res://engine/title_state/test_title_state.gd -- JOB.json OUT.json

Every Godot run goes under `systemd-run --user --scope -p MemoryMax=6G -p MemorySwapMax=0` plus `timeout`.
