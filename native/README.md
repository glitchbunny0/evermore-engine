# soe-native — the native Godot title scene (M372)

The port engine is native: at run time it holds the title's graphics as
Godot resources — indexed tile images (one palette index per pixel),
palettes as colour lists, tile-map layers whose cells carry tile, palette
and flip, and sprite nodes — and Godot's renderer draws them. SNES memory
layouts (VRAM, CGRAM, OAM words) exist in exactly two places, the importer
and this directory's check tooling, and in neither case at engine run time.

## Layout

    project.godot               Godot 4.7 project, gl_compatibility (llvmpipe
                                under xvfb-run + --rendering-driver opengl3)
    scenes/title_native.tscn    the native title scene
    scripts/title_scene.gd      builds the scene graph from the native
                                resources and renders 256x224 offscreen;
                                contains no SNES layout, no pixel doubling,
                                no horizontal blur
    scripts/palette_lut.gdshader  indexed colour -> 16x16 palette LUT
    importer/import_title.py    the import step (see below)
    checks/native_check.py      state check, frame check, HD pack, audit,
                                deciding negatives
    generated/                  GENERATED, gitignored (private output dir;
                                never committed — generators commit,
                                generated data does not)

## What is native, what is imported, what is capture-sourced

- Native resources (made by the importer into `generated/`): `atlas_bg4.png`
  (4096 indexed 8x8 tiles), `atlas_bg3.png` (1024 indexed 2bpp tiles),
  `spritesheet.png` (per-sprite indexed cells), `palette.json` (256-entry
  colour list: raw entry word + display colour), `title_maps.json` (BG
  layers; each cell = atlas tile + palette row + flips + priority bit),
  `title_sprites.json` (128 sprite nodes: position, sheet region, flips,
  palette row, priority slot, size), `title_regs.json` (the PPU register
  fields the scene applies).
- Imported from the ROM-built builder outputs: the titlerom builders
  (`derive_placement.py`, `build_title_rom.py`, `compare_snapshot.py`) run
  UNMODIFIED from a soe-port pin export against the owner ROM behind the
  shared ROM gate, and the native atlases/maps/palette decode their output
  images. At the deciding run: VRAM 53984 of 65536 bytes ROM-sourced,
  CGRAM 421 of 512.
- Capture-sourced (named, counted, never hidden): the VRAM residual (11552
  bytes) and CGRAM residual (91 bytes) that no builder produces, merged
  byte-for-byte from the banked builder capture; OAM (544 bytes) and the
  PPU register state, from the oracle f2400 snapshot tuple. The manifest
  names every class with byte counts and the source md5s.

## The import step

    python3 importer/import_title.py \
      --port-pin <soe-port pin export> --re-pin <soe-re pin export> \
      --rom ~/roms/soe/soe-G.sfc \
      --capdir <banked builder capture dir> \
      --m286-rows <M286 per-byte rows> \
      --tuple <oracle f2400 tuple dir> \
      --capture-tuple <banked builder capture tuple dir> \
      --out generated/ --work <private work dir>

The import refuses (by name) if any precondition census fails: the censuses
guard each equivalence the native scene graph relies on (no OBJ pixel ever
loses to BG at this scene; the 32-item/34-tile caps never bind; sprites
reaching past line 223 are bottom-cropped; the builder capture and the
oracle capture agree on every PPU/OAM byte; every byte that can reach the
frame is equal between the built image and the oracle capture).

## The two exact checks (SNES layouts live only here)

    python3 checks/native_check.py state  --gen generated/ --tuple <tuple dir> \
            --report <report>
    python3 checks/native_check.py frame  --gen generated/ \
            --oracle <tuple>/frame-kat.rfmr --raw <raw> --png <png> \
            --rfmr <rfmr> --report <report>

- State check: re-encodes the native scene to SNES VRAM, CGRAM and OAM and
  compares them with the oracle f2400 snapshot. Known answer: every
  ROM-built byte equal (VRAM 53984/53984, CGRAM 421/421); OAM 544/544 from
  the sprite nodes; the residual counted.
- Frame check: renders under `xvfb-run` with `--rendering-driver opengl3`
  (llvmpipe), then applies the bsnes output steps HERE — pixel doubling of
  the 256x224 render into the 512x480 frame and the horizontal blur — and
  compares word-for-word with the oracle f2400 frame (245760/245760).
  The engine itself has no doubling and no blur.

## HD override packs (the modding point)

Override packs key a replacement image by a tile's pixel data plus the
16 colours of the tile's palette group (the Mesen-style scheme).
`checks/native_check.py pack` generates
the synthetic 4x pack (fixed seed, four fixed colours, no game-derived
art), applies it to a private variant, and reports the cell census; the
engine reads the variant's `overrides.json` and draws the replacement at
the pair's own priority slot, so exact layering is preserved. While a pack
is active, both faithful checks print `SKIP: override pack active`; with
the pack off they are exact again. A pack keyed to a pair the title does
not use changes 0 cells.

## Run-time audit

`checks/native_check.py audit` renders the scene and classifies the
engine's run-time file-open log: no SNES-layout VRAM, CGRAM or OAM image
may be opened. (The engine is pure GDScript and logs every file it opens;
this host has no strace.)
