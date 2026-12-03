# native/importer — zone world importer (import_zone.py)

`import_zone.py --rom R --re-pin P --zone Z --out DIR` reads one zone of the owner
ROM behind the shared ROM gate (soe-re `tools/rom_gate.py`) and writes the native
zone resources: `world.json` (both map layers as 16x16 cells), `atlas.png` (8x8
tiles, one palette index per pixel), `palette.json` (256 BGR555 words) and
`manifest.json` (sites, anchors, loader calls, palette writes, md5s). Any zone the
loader's directory holds is accepted; a zone outside the directory bank, or a
directory entry that is no ROM block, is refused by name. The intro segment
(`native/poweron/segments/20-intro.import.json`) imports zone 97; its interface is
unchanged.

## What the importer transcribes

Every constant is read from an opcode-checked ROM stretch (`SITES`: address,
length, md5 of the exact bytes; the importer refuses unless every stretch is
byte-identical). Operands are read through `opnd()`, which also checks the opcode
byte in front of the operand.

- Directory and block walk: the loader 90:8E95 reads the zone word `$0ADB` at
  90:8F68 and walks the block (grid, record table, tile list, animation list).
- Grid decode: the banked soe-re Fmt7 machine, its identity-init counter read
  from 8C:9F0B..9F11 (`LDA $0FAC`, three `LSR`, `TAY`; the loop runs the counter
  plus one groups). Passing `$0FAC` itself (eight times too many groups) wraps
  the bank on large zones and corrupts the grid; zone 10 shows it.
- Tile set: the list loop 90:9350 calls the tile loader 8C:CC4F. The first call's
  VRAM address is the list call's operand (90:927E). Every call writes 64 words:
  32 words at the call's address, then 32 words at that address with bit 8 set
  (8C:CDC4..CDD2 for the scheme-A path, `INC $2F` at 8C:CD07 / 8C:CD6D for the
  DMA and segment paths). The next address follows the loop step at 90:9364
  (exit address minus `$00E0`, plus `$0100` when bit 8 of the result is set).
  These replace the former `chunk_offsets` and `loader_exit_dp2e` anchors.
- Decoders: scheme-A and raw-pad-fill are the banked soe-re decoders; the segment
  path (header bit 6) is transcribed here from 8C:CC83..CD7C: a second byte below
  `$80` gives that many words of the fixed-source word at 8C:D023 first, then the
  raw words, padded with the last raw word to 64 words. The second-byte-`$80` branch
  (a run fill of a stated word) is refused by name; no demo zone uses it.
- Atlas base: the BG12NBA value of the intro PPU setup (8E:E0B0, nibble times
  `$1000`), checked equal to the list call's first VRAM address. This replaces the
  former `chr_base_word` anchor.
- Palette, in CGRAM write order (all uploads go through 80:85FA):
  1. the intro's own HUD uploads at 8F:86FC (two C4 sources), written before the
     loader runs;
  2. the loader's fill 90:CBCD (called at 90:8F64): a fixed-source DMA to CGRAM of
     the byte at its source operand, from colour `$10`;
  3. the zone's records 90:D043 (called at 90:908D): the block's palette list at
     `$0F9E` (count byte, then record words), at most 7 records staged by DMA from
     bank `$9D` (record address = the word shifted left five times plus `$C323`
     plus the shift's carry) to WRAM `$7E:61A7`, then the whole list length
     uploaded to colour `$10`;
  4. the loader's object palettes 90:CC1F (called at 90:92A9): the 16-colour
     copier 90:CF5D with the record words in WRAM `$0A2F` and `$0A79`, uploaded by
     90:CFDB, then the WRAM word `$0F52` to colour `$BE`;
  5. the loader's HUD uploads 8C:AFB4 and 8C:AFDD (two C4 sources, the second
     chosen through the table at 8C:B03B by WRAM `$0B17`).
  These replace the former `cgram_pieces` and `cgram_fill` anchors; zone 97's
  former pieces are now a control the law reproduces byte for byte.

## What remains run-time input (`ANCHORS`) and why

- `pal_start_2437`: the zone record start `$7E:2437`. The loader stores its own
  direct page there (TDC at 90:9082); the block walk itself reads every dp cell
  through the same direct page. The check prints the WRAM value at the halt.
- `hud_style_0B17`: the index of the second HUD upload. It is game state (a
  setting), not ROM; the check prints the WRAM value at the halt.
- `obj_records_97`: the characters' palette record words (`$0A2F`, `$0A79`) and
  the word `$0F52`. The character setup writes them from character data
  (8F:8255, 8F:94F9), outside this loader. They are carried for zone 97 only,
  where the intro needs its object colours. For every other zone these colours
  are not written by the importer and are listed under
  `palette_undetermined` in the manifest, never invented.
- A zone whose record list is longer than the staging (more than 7 records) makes
  the loader upload WRAM past the staging (the object shadow): those colours are
  listed under `palette_undetermined` as well.

## The check

`native/checks/zone_check.py --zone Z --gen DIR --rom R --re-pin P --run-dir D`
runs one `--accurate` oracle session per zone and halts at the loader's return
(8C:DF89 after the opcode-22 call, 8E:E4CC after the intro call; both read from
the importer's call sites) on the first halt whose `$0ADB` is the zone. It
compares the grid and record table with WRAM `$7F`, the chr words the loader
filled with the re-encoded atlas, and the BG palette words (colours 0 to 127)
with CGRAM; exclusions (VRAM words the loader did not fill, undetermined colours)
are printed by address. `--diag` adds a mid-scene map window count; `--order`
records every loader halt of the session. `--importer` loads a private importer
copy for the negative controls.

## The demo picture provider's inputs (demo_provider.py, port-047)

`demo_provider.py [--rom R] [--re-pin P] [--out DIR] [--zones 0,97,...]` writes
what the Godot provider (`native/poweron/demo/provider.gd`) reads besides the
frame-boundary records and the ROM: `<gen root>/42-demo/demo_provider/` with the
16x16 and 8x8 sprite record atlases (`demo_sprites.DemoGraphics.expand` by id,
the ids whose record lies outside the image listed), one `zone_<z>.bin` per zone
(this importer's tile loader words as the provider replaces a zone's character
area at a load completion), the 16x16 cache slots' VRAM words, the 8x8 slot
base, the OAM clear byte (opcode-checked operands at 80:8EE3 / 80:8EE9) and the
gated ROM's md5, which the Godot side requires of the ROM file it opens.
