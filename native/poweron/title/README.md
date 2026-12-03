# power-on title composition state (port-019; the objects provider of port-021; the
# upload law of port-022)

`frame_state.gd` is the per-frame bridge between the title logic segment and the intro scene:
the runner law forbids a logic segment adding nodes, so `30-title.gd` (which runs the landed
title VM from the input tape and the cells and palette engines behind it) publishes what the
picture needs HERE — a static holder, the same pattern as `poweron/tape.gd` — and the drawing
segment `20-intro.gd` applies it to its scene. Nothing here is written into a repository: the
engine resources live in the generated dir, the state log in the private run directory.

## Screen state bridge

The screen engine publishes `screen_boundary` (camera and INIDISP at the current
logic boundary) and `screen_draw` (the preceding boundary used by the renderer).
The timeline law is not read by this path. The private `POWERON_LOGIC_STATE` log
records engine cells independently of the composition log and is checked by
`native/checks/logic_state_check.py` without blank-frame exclusions. See
`native/engine/screen/README.md` for the explicitly incomplete blocking hand-off.

## The state

| field | meaning |
|---|---|
| `map_edits` | the cells engine's map-word edits, in generation order (`visible_frame` nondecreasing): `{x, y, layer, value, visible_frame}` — x/y the WORLD cell of the 48x47 grid, layer 0 = BG1 (VRAM map block $0000) / 1 = BG2 (block $0400), `value` the 16-bit map word `tile \| palette<<10 \| priority<<13 \| hflip<<14 \| vflip<<15`, `visible_frame` the first oracle dump that carries the word. Under the upload law every edit — every list alike, port-021's orb-list special case folded in — is painted AT its `visible_frame`: it renders on the picture of its own dump frame. Env `POWERON_TITLE_UPLOAD = "lag-cells"` (or `"lag"`) forces the old law (paint from `visible_frame+1` on) — the b1 negative, never set by the measure. |
| `cgram`, `cgram_frame` | the 256 CGRAM words the current frame renders (words 0..128 the intro palette's own rows, 129..255 the title palette engine's), published with the frame they were published FOR; empty until the title palette opens. The published-for frame IS the frame that renders them (the palette drive applies frame f's pass at frame f); the hook's `"lag-palette"`/`"lag"` values lag the drive one frame again. |
| `obj_provider` | the OBJ plane's provider slot (`null` = the plane is empty): any object with `oam_entries(frame) -> Array` and `char_writes(frame) -> Array` in the title-objects interface (`native/engine/objects/title_objects.gd`, port-018) — the 128 OAM entries of a frame in OAM slot order, each a Dictionary in `obj_layer.md`'s shape `{x, y, tile, pal, prio, hflip, vflip, large}`, and the OBJ characters that change before that frame renders (`[[atlas tile 0..511, 64 palette indices], ...]`, the atlas indexing of `obj_layer.md`; the plane's 512-tile atlas starts zeroed and the writes accumulate). Since port-021 the title's own provider is the objects engine itself, seated by `30-title.gd` when its resources load and env `POWERON_TITLE_OBJECTS` admits it (`1` default, `0` off); the synthetic fixture of env `POWERON_OBJ_FIXTURE` (a diagnostics hook, never set by the measure) overrides it when present. The OAM/OBJ timing is the provider's own and is NOT touched by the upload law or its hook. |
| `obj_base_size` | the OBJ layer's size mode (0..7; the title's is 0) — standing config the provider's owner sets once, not per-frame data. |
| `cells_first_work` | the title's first cells work frame (the first `cell_list_limit` event's frame plus the S73 defer), published when that event arrives; -1 before. The intro segment reads it as its zone-animation gate: from that frame the driver's calls ride the tape's object-runner pass frames (the gate law is re-proved per session by `title_compose_check.py`). |
| `state_rows` | what the scene rendered, one JSON row per frame (the composition receipt the check reads back: the title window's BG map words for both layers, the 256 CGRAM words, the anim gate, the OBJ plane facts); flushed to `POWERON_TITLE_STATE` by the logic segment's `finish`. |
| `base_palette` | words 0..128 of the intro palette (the scene's own rows; the palette engine's merge keeps them). |

## The upload law and the dump convention (port-022)

The oracle takes its dump and its picture at the frame event that ends frame f (bsnes
sfc/cpu/timing.cpp, vcounter == vdisp — the start of the vblank that follows): the frame
IMAGE is picture f, and the dump at that boundary carries everything the title's NMI
uploaded in the vblank BEFORE that picture (the uploads happen right after the PREVIOUS
dump was taken — lead spike S78's write trace). Therefore:

* a map word or CGRAM word first carried by dump f renders ON picture f — the logic
  segment publishes, at frame f, the state dump f carries (the palette engine is driven
  with frame f's own pass at frame f), and the scene applies it while drawing frame f;
* the check's dump diagnostics compare the scene's row f against dump f (map words,
  CGRAM) — PRINTED, never blocking; the blocking comparison is whole-frame equality of
  the runner's frames against the oracle's pictures, objects on;
* the OAM dump is the exception BY CONSTRUCTION: it is the WRAM shadow (`OAM_SHADOW` in
  the check), dumped BEFORE the NMI transfers it, so OAM dump f-1 -> picture f stays the
  sprite law and the OBJ provider keeps its own timing.

port-019's "the dump of frame N is what frame N+1 renders" held only for state written
during ACTIVE display; port-021's shimmer special case was this law seen on one emitter;
both are superseded. The one-frame High dump-slip rule of port-019/021 is retired with
them (the dump comparisons are plain diagnostics now).

## The pass exits (S72 rule + the check-side input)

The palette engine decides each pass's exit with the S72 rule: exit = entry+1 exactly when
the entry frame's tape row is (vm 1, obj 0), else exit = entry. The rule can mispredict a
rare pass (verify/cap-vh2's entry 1990, which shifts a fade step on f1992); until Timo
rules on replaying recorded pass ends (key `v3-port-fade-pass-ends`) the MEASURE keeps the
rule alone, and a CHECK-SIDE input exists: env `POWERON_PASS_EXITS` names a JSON file of
`[entry, exit]` rows from a capture's own SCHED/END events, and a listed entry takes its
recorded exit. `title_compose_check.py` builds the file per capture and prints the rule's
disagreements with the recorded exits.

## The map-word geometry (why layer splits at (row & 31) < 5)

The chain's write destination is `((row & 0x1F) << 5) | (col & 0x1F)` over the world grid
(48 cells wide); destinations below 0xA0 — grid rows 0..4 of the wrapped 32-row map — are
map block $0400 (BG2, the logo rows) and read the table's second column, everything else is
block $0000 (BG1). The camera sits at (512, 0) from f1546 on, so the screen shows world cols
32..47, rows 0..13 at map cols 0..15, rows 0..13 of each block; the receipt logs exactly that
window, one word per 16x16 world cell per layer.
