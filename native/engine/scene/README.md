# native/engine/scene — the scene change (event-VM opcode 22's incoming side)

## Jungle track goal

`track_restart` follows `8F:98E8` through the entire `8F:A6D4` goal test.
An exact goal compares overlapping coordinate/class words. A near goal uses
byte-wrapped adjacency per axis. Arrival sets the completion flags; a miss clears
the arrived bit. The previous named stops at `8F:A6E8` and `8F:A6FF` are no longer
used for these implemented decisions. Other unknown arms retain their named stops.
`test_scene.gd` covers exact/near goals, wrapped adjacency, and class mismatch;
`engine/entity/test_jungle_strike.gd` provides the strict recorded-call seam.

Mission port-035. The scene change transcribed from the disassembly as logic over the original WRAM cells
(named accessors `r8/r16/w8/w16` over a 128 KiB image `$7E:0000..$7F:FFFF`). No original CPU code runs (H4).

## Files

- `scene_change.gd` (`SceneChange`): `op22()` is 8C:DF5A — the frame-wait reset 80:85D8, the VM queue reset
  8C:D2CE, the entity park 8F:B33F (player reset 8F:B385 / 90:817B, release 8F:B2CF / 8F:C4A9 / 8F:B24C /
  8F:98C7, 90:D7EE, 8F:DEBE, 90:DC44), the operands (x, y, scene word at `[$82]`), the zone loader 90:8E95, the
  entity placement 8F:B3E5 (8F:C279 position, 8F:A784 track retarget, 90:80CE object script start with the
  handlers the scene change meets, 8F:AD02 walk step with 8F:AEF9 / 90:9566 / 8F:B41E), and the zone thread
  8C:D27E (slot 8C:D2FD, queue 8C:D26B).
- `scene_zone.gd` (`ZoneLoader`): 90:8E95 and its parts (90:817B, 90:8E85, 90:CBCD, 90:D043, 90:D532, 90:9350,
  90:A0B7 / 90:A325, the HUD 8C:AED7 / 8F:8979, the tile loader 8C:CC4F state machine), the upload helpers
  80:85FA (CGRAM) and 80:8650 (VRAM) as their queue logic plus named events.
- `scene_import.py`: the generated resource (never in the repository): `scene_rom.bin` (the ROM banks the code
  reads, through the shared ROM gate) and per zone the decoded grid + record table (`$7F:0000..`) and the ALPHA /
  GAMMA format-3 outputs, all from port-027's `import_zone` decode (`block_walk`, `decode_world`, `loader_list`).
- `test_scene.gd`: the headless job runner `native/checks/scene_change_check.py check` drives.
- port-104: a zone the importer did not list (the prologue's zone 2) is decoded at run time from the ROM the
  host holds: `scene_zone.gd` `fmt3_decode` / `fmt7_decode` (the decompressor 8C:9C22's formats 3 and 7) and
  `table_rows` (90:91A7..924D's rows), called from `scene_change.gd` `decompress` / `table_build` when the zone's
  images are empty. `test_prologue.gd` decodes every imported zone this way and compares the four images with the
  importer's files (`godot --headless --path native --script res://engine/scene/test_prologue.gd -- GEN ROM`).

## Native presentation

VRAM, CGRAM, OAM and PPU stores are named events (`events`). Two WRAM staging buffers are kept native and
excluded from the comparison, counted per region (see `PRESENTATION` in the check): the CGRAM colour staging
`$7E:61A7..6386` and the BG3 map staging `$7F:C800..CFFF`. Frame waits (80:858C, 80:85D8) keep only their
logic stores; frame scheduling is the port's.

## Hand-off from the VM

`handlers.gd` opcode 22 keeps its suspension (`suspended == "scene_change"`) and records the operand pointer in
`vm.scene_operands`; `vm.wram_image()` / `vm.wram_apply()` move bank `$7E` to and from a `SceneChange` image.
Running the scene change inside the demo runner is the demo-integration card's work.

## Untranscribed paths

Every branch the recorded scene changes did not take and that is not transcribed stops the run by name
(`_stop`, `todo`): the check counts a stopped scene as a mismatch, never a guess.

## port-157: an empty gauge (8F:8B4C)
The HUD gauge row (8F:8A48, `hud_gauge`) with a charge of 0: the member's countdown cell (7E:0B4D the boy, 7E:0B4F
the dog) restarts at $0F, and the row shows the digit 0 as any other charge. The scene change into the village hut
after the lost raptor fight draws it. The arms above $0400 (8F:8BC4) and the redraw (8F:8A76)
stay set aside by name.

## port-168: the walk-class bit $40 (90:9E49)
`tile_class` (90:9DED): a record word with bit $0040 set takes its own arm at 90:9E49 — the word XOR the entity's
layer word (dp $44) over bits $0030; a mismatch returns walk class 0 (TDC at 90:9E56), a match returns the word's
low nibble directly (this arm never reads the $2000 class table at 90:9E78). Reached on the walk into zone 89 and
over its tiles. The other-layer arms (90:9DFC's stair ladder beyond the landed prefix, 90:9E58) were set aside by
name here; port-177 (below) carries them.

## port-177: the whole walk class (90:9DED)
`tile_class` now computes what entity/movement.gd's `tile_shape_index` and `_class_shape` compute, over the scene's
own memory, and neither stop remains. A record word with bit $0100 takes the door ladder (90:9DFC): the word EOR
$0300, then $0600, then $0200, tested over bits $0F00, picks a rung whose slot rule (dp $4C below the boy's slot,
equal to the dog's slot, at or above the boy's slot) returns $0F when the door is solid; an open door continues on
the record word, a word past the ladder on the ladder's word. The class arm (`_class_of`, 90:9E27) keeps the bit
$0040 arm above; otherwise the word less dp $44 over bits $0030, when nonzero, names the other layer (90:9E58):
bit $0020 without $0010, or a layer word without $0040, is solid ($0F); bit $0010 alone reads the $2000 class table
at 90:9E78 or is solid; no difference reads the table or returns the low nibble. Reached when the boy re-enters zone
23 from zone 103 through the side doors. `test_scene.gd`'s `tile_calls` job replays the original's recorded calls.
