# native/engine — the sprite (OBJ) layer (port-008)

What is here: a native sprite layer that draws a sprite list into a 256x224 OBJ plane (palette index and priority
value per pixel) from a native indexed atlas, and the importer and checks that prove it on the title's real frames.
Nothing here moves a sprite: the bolt and the text objects are later missions. The sprite list comes from the oracle at
check time only.

## Files

    obj_layer.gd         class NativeObjLayer: set_atlas_image / set_atlas_tiles, render(list) -> plane, fight, compose
    test_obj_layer.gd    headless job runner and hand-derived self-tests (usage in the file header)
    obj_layer.md         this file

Outside the engine:

    ../importer/title_obj.py   ROM -> the title's OBJ atlases (four states) and starting OBJ palette rows
    ../checks/obj_check.py     oracle side: lab renderer, atlas check, Godot plane check, composite, negatives
    ../checks/test_obj.py      synthetic tests (importer law, lab model hand cases, Godot against the lab model)

No SNES memory image is read at run time. The atlas and the palette rows are imported resources in the gen root;
OAM bytes, VRAM words and CGRAM words exist only in the importer and in the check.

## The native shape

Sprite list: Array of Dictionary, entry order = list order (entry 0 first).

| key | meaning |
|---|---|
| x | 9-bit signed, -256..255 |
| y | 0..255 (a sprite covers screen rows y .. y+h-1, modulo 256) |
| tile | 9-bit atlas tile: bit 8 = name page, bits 0..7 = character on the 16x16 page grid |
| pal | OBJ palette row 0..7 |
| prio | 0..3 |
| hflip, vflip | flip flags |
| large | the mode's second size |

Layer state: `base_size` (the OBJ size mode 0..7: small/large sizes 8/16, 8/32, 8/64, 16/32, 16/64, 32/64, 16x32/32x64,
16x32/32x32), `priority_table` (four values for prio 0..3; `mode1_priorities(bg3_first)`), `first_sprite` (the rotation
of the evaluation start), `enabled`.

Atlas: 512 tiles of 8x8 pixels, one palette index (0..15) per pixel, image 128x256 (16 tiles per row). Tiles 0..255 are
page 0, 256..511 page 1. A sprite tile at offset (dx, dy) in 8-pixel units reads page column `(c + dx) & 15` and
row `((c >> 4) + dy) & 15` (the 4-bit wrap of the grid).

`render(list)` returns `index` (palette_row * 16 + colour 1..15, 0 = transparent), `priority` (the priority value of the
winning slice, 0 where nothing is drawn), and the line-limit flags `range_over`, `time_over`.

## The priority fight

The plane is meant to be compared with the background layers' winning priority value per pixel. `fight(bg, idx, pri)`:
the OBJ pixel wins when it is non-transparent and `pri > bg` (strictly; the background layers are resolved first, ties go
to them). `compose(bg_colour, bg_priority, plane)` applies it to whole planes and returns CGRAM indices (the OBJ palette
rows live at 128..255). `plane_image(plane)` gives the plane as an RG8 image (R index, G priority) for a shader that does
the same comparison. Mode 1 values with the BG3 priority bit (the title): OBJ 2/3/6/9 against BG1 5/8, BG2 4/7, BG3 1/10.
The other mode 1 table (bit clear) is taken from io.cpp and is not exercised by the title.

## Rules implemented (bsnes `sfc/ppu/object.cpp`, `oam.cpp`, `io.cpp`)

- size tables by base size; an entry whose 9-bit position is above 256 and which ends before 512 is skipped;
- per screen line at most 32 entries, taken in entry order from `first_sprite`; the 33rd sets `range_over`;
- per line at most 34 eight-pixel slices, fetched in reverse entry order (the lowest entry is fetched last and wins);
  a slice position at or above 256 and below 505 is skipped without counting, except for position 256 where every slice
  counts; slices past 34 are lost (`time_over`);
- vertical flip: square entries mirror over their height; non-square entries mirror within the width square, the part
  below the width square mirrors within itself;
- horizontal flip reverses the slice order and the pixels of each slice;
- the second name table is page 1 (name bit); the title's page gap is one page (name select 0), a constant recorded
  in `obj_states.json` and compared with every snapshot's OBJ registers by the check.

Not built (off in the title, lab S47): interlace, colour math, windows, the time/range-over status registers.

## The importer

    python3 native/importer/title_obj.py --rom ~/roms/soe/soe-G.sfc --out <gen root>/08-obj/title_obj

Output: `obj_atlas_{partial,bolt,text,press}.png`, `obj_palette.json`, `obj_states.json`, `manifest.json`. The ROM goes
through the shared gate; seven engine code stretches are checked by md5 and eight operand sites by their bytes; any
failure refuses before output (exit 2).

Where the title's OBJ tiles come from (found by the oracle census of this mission): not the BG tile loader (`$8C:CC4F`
runs 232 times in f405..419 and never again) and not a ROM-sourced VRAM DMA. They come from the sprite-tile cache:

- a request is a tile id and a cache slot; the 16x16 form looks the id up in the table at `$EE:0000` (3 bytes per id),
  the 8x8 form in the table at `$D9:0000`;
- an entry is a 16-bit stream offset and a bank byte `b`; with bit 7 set the stream is MASKED and its bank is `b + $5A`
  (16x16) or `b + $52` (8x8); with bit 7 clear it is RAW 128 or 32 bytes and its bank is `b + $DA` (16x16) or `b + $D2` (8x8);
- a masked stream is 8 groups (16x16) or 2 groups (8x8) of one mask byte followed by literal words: mask bit k set
  means word k of the group is zero, clear means the next two stream bytes are word k;
- the NMI handler DMAs the staged 128 bytes as two 64-byte blocks, to the slot's VRAM word and to that word + $100
  (tiles n, n+1, n+16, n+17); the 16x16 slot's word is the table at `$80:9538`, the 8x8 slot's word is `$6000 + 16*slot`.

The run-time facts the importer cannot read from a code site are anchors with their spike: the 51 requests of f0..2075
(frame, size, slot, tile id) and the placement of the four ROM palette pieces. Four states (atlas files) are the
cumulative requests up to the frame boundaries 1637 (partial), 1660 (bolt), 1802 (text) and 2042 (press).

Starting OBJ palette rows: bytes 32..511 of CGRAM are filled with the byte at `$80:8000`, then the ROM pieces at CGRAM
offsets 386, 418, 450 and 482 (30 bytes each) give rows 12..15 words 1..15. Rows 8..11 stay at the fill. The palette
fades are not part of this mission; the check takes colours from each snapshot's CGRAM.

## Checks

    python3 native/checks/obj_check.py all --snap <snapshot dir> --gen <gen dir> --work <private work dir>
    pytest native/checks/test_obj.py --basetemp=/tmp/port008
    godot --headless --path native --script res://engine/test_obj_layer.gd

Snapshots: `bsnes-oracle ROM --accurate --quiet --frames F+2 --snapshot-at F --frame --vram --cgram --ppu --ppu2`,
one process per frame (private dir). The check reads them; it never writes them into the repository.

What the deciding run proves (numbers in the receipts of port-008): the lab renderer equals the oracle image on all 12
snapshot frames; every OBJ tile the visible entries fetch equals the oracle VRAM words when the native atlas is re-encoded
(and so does the whole OBJ area); the Godot plane equals the lab plane on all 12 frames and composes over the lab
background planes to the oracle image; row offset +1, layer off and a flipped ROM byte each move the result.

Priority and the two line limits do NOT discriminate on these frames (lead S47 a47b: 0 px). They are covered by
synthetic tests: hand cases (an overlap where priority decides, a line with 40 slices, 33 entries) in both the Godot
self-tests and `test_obj.py`, and random OAM/VRAM scenes in all eight size modes compared between the Godot layer and the
independent lab model (the random scenes are asserted to reach both limits).

## Known gaps

- the sprite list for the title is not produced natively (the bolt and the text objects are later missions);
- interlace, colour math and windows are not built; the status over flags are returned, not mirrored into a register;
- the atlas states are the title's four; the requests are anchors (what the title asked for), not derived from the
  object code that asks;
- page 1 is assumed to follow page 0 by one page of words (name select 0), which the title has.
