# poweron/demo — the attract demo's picture composer (port-042) and its Godot provider (port-047)

Not on the measured power-on path yet. A copy-and-extend of the title composer's idea (20-intro.gd and
intro.gdshader are not edited): one shader, `demo.gdshader`, is a mode-1 PPU over a VRAM-shaped store
(32768 words), a 256-colour store and a 128-entry sprite table, so every demo frame class — the six zone
scenes, the five BG3 cards, the fades and the black runs — is one draw.

- `demo.gdshader` — BG1/BG2 16x16 4bpp, BG3 8x8 2bpp (priority bit set), OBJ (OBSEL sizes, 9-bit x, 32 per
  line, lowest index wins), the mode-1 priority values, colour math (CGWSEL/CGADSUB, sub screen or fixed
  colour, half, subtract, clamp), brightness and force blank. The law was settled against the oracle's frames
  (receipts port-042 scripts/ppu_model.py).
- `compose_job.gd` — the headless job: `--script res://poweron/demo/compose_job.gd -- <stream> <out>`; reads
  a DPS1 store stream (per picture: the scene registers, store writes, the sprite table when it changes) and
  writes one RGB8 picture per record.
- `provider.gd` (port-047) — the provider law in GDScript: `boundary(b, wram, events)` once per frame-boundary
  record (the full 128 KiB WRAM at the NMI's instant of boundary b and the producer events labelled b, capture
  format 2); the record of b feeds picture b + 1. A transcription of `native/checks/demo_picture_check.py`
  build_stream with its PortBus (the forced-blank loaders' port stores) and zone cache; `glyph_buffer.gd` is
  demo_sprites' GlyphBuffer (the card glyphs from the C4 font rows). It reads the record, the gen root's
  `42-demo/demo_provider/` (written by `native/importer/demo_provider.py`: the sprite record atlases, the zones'
  tile loader words, the cache slot table, the OAM clear byte) and the ROM, refused by md5 unless it is the image
  the importer gated (`REFUSED rom-hash-gate`). It opens no VRAM, CGRAM, OAM or frame image. A record whose b is
  not the previous b + 1 (`record-order`) or an event that lacks a key its kind needs (`event-key`) stops it by
  name.
- `composer.gd` (port-047) — the same draw fed in-process: `apply()` is the provider's sink (the stores written
  since the previous picture, the registers, the sprite table when it changed); no DPS1 file on the play path.
- `record_job.gd` (port-047) — the check path: reads a capture-format-2 dir, calls `boundary()` per record,
  renders each picture through `composer.gd`; optionally writes the provider's stores as a DPS1 stream (the
  byte compare against build_stream), a census and one record negative (`cell`, `drop`, `order`, `key`).
  `demo_picture_check.py check --provider gd` runs the importer and the job and compares the a1 range.

The Python producer (`native/checks/demo_picture_check.py`, the recorded provider) stays as the control. The
pixels come from importers over the ROM: zone characters from `importer/import_zone.py` at each load
completion, sprite characters from `importer/demo_sprites.py` (the record a load queue entry's cache slot names)
and the cards' glyph characters from the native composition of the text calls over the font rows. Map words come
from their WRAM staging (the map pass's stream buffers, the edit ring, the BG3 map staging) and colours from the
published palette words.

## Mode 4: the name-entry screen (port-100)

The provider's register file also takes MOSAIC (`$2106`, carried by `engine/chain/rows.gd` PORTS like the other
layout registers) and hands BGMODE and MOSAIC to the composer with each picture (`regs.bgmode`, `regs.mosaic`).
`demo.gdshader` selects its branch by BGMODE bits 0..2: 4 draws the mode-4 branch, every other value the mode-1
path as before (which ignores the mosaic). The mode-4 branch: BG1 8bpp (bit-plane pairs at words 0, 8, 16, 24 of
a 32-word tile; the colour index is the 8-bit value), BG2 2bpp (palette * 4 + colour), 8x8 tiles, the priorities
OBJ3 > BG1 high > OBJ2 > BG2 high > OBJ1 > BG1 low > OBJ0 > BG2 low, the mode-1 path's colour math and
brightness, and the mosaic on the enabled BGs (size = bits 4..7 + 1, blocks anchored at the picture's top-left).
It draws only what the screen's recordings reach: a mode-4 picture that sets direct colour (CGWSEL bit 0), 16x16
tiles (BGMODE bits 4..5) or an offset-per-tile entry that would move a shown BG (bit 13 / 14 of a word in the BG3
map row the PPU reads) stops the provider by name (`mode 4: direct colour not drawn`, `mode 4: 16x16 tiles not
drawn`, `mode 4: offset-per-tile not drawn`).

The name field's text tiles: the screen's delete (the rub-out 8C:ACE6, `engine/chain/name_screen.gd` rub_out)
restores the frame pattern under the deleted letter in the bank-$7F tile buffer. The provider serves bank-$7F
VRAM uploads from its composition of the text calls (`glyph_buffer.gd`), so the engine hands the rub-out's stores
over as a `rub` row (`writes`: per byte the buffer offset low, high and the value; a closed text row kept in call
order); without it the composition kept the deleted letter's pixels under the next letter.

`native/checks/name_picture_check.py check --store DIR [--measure-json FILE]` compares every picture of a pressed
session from its Start press through its end (the store's last frame, or, after a confirm, the commit frame: the
port's first NMI after `name_commit 80:B172`, where the main loop's fade-out waits; the runner's name row tagged
`commit` in native-out.json) with the recording, listing every differing frame;
`native/poweron/test_mode4.py` checks the mode-4 branch against a numpy statement of the law on synthetic stores.

## Segment run-fill in the tile loader (port-168)

The zone tile loads the engine hands the provider (`tile_load` rows, 8C:CC4F) can carry a segment stream whose run
byte has bit 7 set (8C:CC92): the run is not a count of the fixed fill word but a run fill — n = run byte & $3F
copies of the 16-bit word at +2 (written by the unrolled $2118 writer 8C:D025), and the raw words that follow start
at +7, not +3: the read loop 8C:CD22..CD2C reads from $12 + $0A + 1 with $12 advanced by 3 at 8C:CCA1 and $0A = 3.
The Quicksand Field's load (zone 89) ships two such tiles (5757: n 16 of $00FF then 3 raw words; 5759: n 2 of
$000F then 3 raw); the original's VRAM at the load's end holds both tiles' first halves exactly at the +7 decode
(offsets 3 and 4 are found nowhere — the run-1 note `tile5757.txt` that read +3 was wrong). A run-fill stream whose
fill and raw words together pass 32 words takes the loader's split path (8C:CCDC), which no recording reaches: the
provider stops by name (`segment run-fill split path (8C:CCDC) not transcribed`); the static zone importer
(`importer/import_zone.py`) still refuses run-fill streams outright — the zones it imports never ship one.
