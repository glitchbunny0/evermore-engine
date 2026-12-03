extends RefCounted
## frame_state.gd — the per-frame bridge between the title logic segment and the intro scene
## (port-019; the objects provider of port-021; the upload law of port-022).
##
## The runner law forbids a logic segment adding nodes, so 30-title (the logic segment that runs the
## landed title VM from the tape) publishes what the picture needs HERE — a static holder, the same
## pattern as poweron/tape.gd — and the drawing segment 20-intro applies it to its scene:
##
##   map_edits  the title cell-step chain's map-word edits, in generation order (visible_frame is
##              nondecreasing): {x, y, layer, value, visible_frame} — x/y the WORLD cell of the
##              48x47 grid, layer 0 = BG1 (VRAM block $0000) / 1 = BG2 (block $0400), value
##              the 16-bit map word (tile | palette<<10 | priority<<13 | hflip<<14 | vflip<<15),
##              visible_frame the first oracle dump (the boundary after that frame) that carries
##              the word.
##   cgram      the 256 CGRAM words the current frame renders (words 0..128 the intro palette's
##              own rows, 129..255 the title palette engine's), published with the frame it was
##              published FOR; empty until the title palette opens.
##   obj_provider  the OBJ plane's provider slot (null = the plane is empty): any object with
##              `oam_entries(frame) -> Array` and `char_writes(frame) -> Array` in the
##              title-objects interface (native/engine/objects/title_objects.gd, port-018):
##              the 128 OAM entries of a frame in OAM slot order and the OBJ characters that
##              change before that frame renders ([[atlas tile, 64 palette indices], ...], the
##              atlas indexing of obj_layer.md; the plane's 512-tile atlas starts zeroed and
##              the writes accumulate). 30-title fills the slot with the title's own object
##              engine when its resources load and env POWERON_TITLE_OBJECTS admits it (the
##              wiring of port-021); the synthetic fixture of env POWERON_OBJ_FIXTURE (a
##              diagnostics hook, never set by the measure) overrides it. obj_base_size is the
##              layer's size mode (0..7; the title's is 0) — standing config the provider's
##              owner sets once, not per-frame data.
##   cells_first_work  the title's first cells work frame (first_limit + the S73 defer), the
##              frame the title's frame logic first runs its cell scan (-1 until the first
##              cell_list_limit event arrives; a diagnostic since port-029 — the zone-animation
##              driver no longer has a gate: it runs in every frame-logic pass, see anim).
##   anim       the zone tile animation engine (engine/anim/zone_anim.gd) of the loaded zone, seated
##              by the drawing segment's zone load (20-intro begin: the zone's animation setup) and
##              driven by the logic segment once per frame-logic pass (the tape's object-runner pass
##              flag, the pass the camera and the object runner use — never a frame number). null
##              until a zone is loaded.
##   anim_xfers the transfers the driver enqueued, in pass order: {src, dest, size, visible_frame}.
##              They ride the shared NMI upload law below: the queue a pass fills drains in the NMI
##              after it, so a transfer of the pass at frame F is carried from F + upload_delay on,
##              the same delay the cells engine's map words of that pass take (cells.gd
##              visible_delay, published here by the logic segment as upload_delay).
##   upload_delay  the pass upload delay of the NMI law (-1 until the logic segment publishes it).
##   state_rows what the scene rendered, one JSON row per frame (the composition receipt the
##              check reads back; flushed to POWERON_TITLE_STATE by the logic segment's finish).
##
## THE UPLOAD LAW (port-022 — ONE law, no class rule decides timing): the oracle takes its dump
## and its picture at the frame event that ends frame f (bsnes sfc/cpu/timing.cpp, vcounter ==
## vdisp — the start of the vblank that follows): the image IS picture f. The title's NMI then
## uploads the map words and colours in the vblank BEFORE a picture, after the previous dump was
## taken (lead spike S78: every frame interval opens at the NMI entry, every map word stored by
## one NMI store pair right after the OAM transfer) — so a word first carried by dump f renders
## ON picture f: dump f and picture f agree. The scene therefore paints every map edit AT its
## visible_frame, and the CGRAM published for frame f renders on picture f. Port-021's shimmer
## special case (one cell-chain list on its own timing) folded into this law; port-019's
## dump f-1 -> picture f reading was the convention error (it holds only for state written
## during ACTIVE display). The OAM dump is the one exception BY CONSTRUCTION: it is the WRAM
## shadow (dumped before the NMI transfers it), so OAM dump f-1 -> picture f stays the sprite
## law — the OBJ provider keeps its own timing.
## Env POWERON_TITLE_UPLOAD = "lag-cells" | "lag-palette" | "lag" forces the old one-frame law
## (dump f -> picture f+1) on the named path — the negative hook of title_compose_check.py,
## never set by the measure.
##
## Nothing here is written into a repository: the resources live in the generated dir, the state
## log in the private run directory.


const MapEditKeys := ["x", "y", "layer", "value", "visible_frame"]

static var map_edits: Array = []
static var cgram := PackedInt32Array()
static var cgram_frame := -1
static var obj_provider = null
static var obj_base_size := 0
static var cells_first_work := -1
static var state_rows := PackedStringArray()
static var anim = null                             # ZoneAnim of the loaded zone (engine/anim/zone_anim.gd)
static var anim_xfers: Array = []
static var upload_delay := -1
static var base_palette := PackedInt32Array()      # words 0..128 of the intro palette (the scene's own rows)
static var screen_boundary := {"x": 0, "y": 0, "inidisp": 0x8F}
static var screen_draw := {"x": 0, "y": 0, "inidisp": 0x8F}


static func reset() -> void:
	map_edits = []
	cgram = PackedInt32Array()
	cgram_frame = -1
	obj_provider = null
	obj_base_size = 0
	cells_first_work = -1
	state_rows = PackedStringArray()
	anim = null
	anim_xfers = []
	upload_delay = -1
	base_palette = PackedInt32Array()
	screen_boundary = {"x": 0, "y": 0, "inidisp": 0x8F}
	screen_draw = screen_boundary.duplicate()


## the cell chain's edit of one index step (the logic segment builds the row; the scene consumes
## it). The edit renders on the picture of its OWN visible_frame (the upload law above).
static func publish_edit(x: int, y: int, layer: int, value: int, visible_frame: int) -> void:
	map_edits.append({"x": x, "y": y, "layer": layer, "value": value,
		"visible_frame": visible_frame})


## the transfers of one driver call of the pass at `frame` (the upload law: visible from frame +
## upload_delay on)
static func publish_anim(frame: int, xfers: Array) -> void:
	for x in xfers:
		anim_xfers.append({"src": int(x[0]), "dest": int(x[1]), "size": int(x[2]),
			"visible_frame": frame + upload_delay})


## the merged CGRAM of a frame (skipped when unchanged; the scene uploads on cgram_frame moves)
static func publish_cgram(frame: int, words: PackedInt32Array) -> void:
	if words.size() != 256:
		return
	if cgram_frame >= 0 and cgram == words:
		return
	cgram = words.duplicate()
	cgram_frame = frame


## one state row of the scene (the composition receipt; see 20-intro._log_state)
static func log_state(row: String) -> void:
	state_rows.append(row)
