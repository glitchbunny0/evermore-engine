extends RefCounted
## The intro scene from the generated native resources (port-006), extended by the title
## composition (port-019).
##
## Loads what build.py's importers wrote for the 20-intro segment — the port-005 zone world
## (world.json, atlas.png, palette.json), the port-003 timeline resource (intro_timeline.json)
## and the zone animation resource (zone_anim.json + its atlas strip, port-029) — and builds what the
## intro shader consumes:
##
##   cells1/cells2  96x94 RG8 subcell textures (one texel per 8x8 subcell:
##                  R = native tile id low byte, G = tile>>8 | palette<<2 |
##                  priority<<5 | hflip<<6 | vflip<<7; the 16x16-cell
##                  quadrant expansion n, n+1, n+16, n+17 with the cell
##                  flips carried per subcell, mirrored inside each tile)
##   atlas          the zone atlas as an UPDATABLE ImageTexture (the
##                  animation swaps tiles in place; the title segment edits
##                  cells the same way)
##   pal            a 256x1 RGB8 palette texture of raw 5-bit channels
##                  (UPDATABLE: the title palette engine's merged CGRAM
##                  words replace rows 129..255 from the title window on)
##   anim           the parsed animation resource (zone-anim/2: the zone
##                  tile animation system's per-zone setup inputs and tables,
##                  engine/anim/zone_anim.gd) + the atlas strip image and the
##                  source->tiles entry map; zone = the world's zone number
##                  (the zone whose animation setup the segment runs)
##
## port-019 adds what the title composition needs, all derived from the same resources:
##   words1/words2  the BG map words behind the cells textures, one 16-bit word per world
##                  cell (tile | palette<<10 | priority<<13 | hflip<<14 | vflip<<15) — the
##                  encoding the cells engine's edits carry; the drawing segment keeps them
##                  current as it paints edits and logs them as its per-frame receipt
##   base_palette   the intro palette's own 256 words (rows 0..128 never change in the
##                  title window; the palette engine owns 129..255)
##   obj_fixture    the synthetic OBJ provider of env POWERON_OBJ_FIXTURE (diagnostics
##                  only; the title's real provider is a later wiring card): {base_size,
##                  atlas_writes, frames} -> an object with the title-objects interface
##                  (oam_entries(frame) / char_writes(frame)) over the fixture's data
##
## Every file opened is logged through the power-on audit registry first
## (anti-playback law, native/poweron/segments/README.md).

const SEGMENT_DIR := "20-intro"
const ZONE_DIR := "import_zone"
const TIMELINE_DIR := "intro_timeline"
const ANIM_DIR := "zone_anim"
const FIXTURE_ENV := "POWERON_OBJ_FIXTURE"

## The bsnes mode-1 priority tables of the intro window: BG1 lo/hi 5/8,
## BG2 4/7 (higher value wins, ties to BG1; the zone resource has no
## static-register home, so the tables are named here — the same class of
## constant as BG3_SCROLL in the splash scene).
const PRIO_BG1 := [5, 8]
const PRIO_BG2 := [4, 7]


static func _load_json(audit: GDScript, path: String, purpose: String) -> Dictionary:
	audit.log_open(path, purpose)
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		push_error("intro scene: missing resource " + path)
		return {}
	var data: Variant = JSON.parse_string(txt)
	if data == null or not (data is Dictionary):
		push_error("intro scene: bad resource json " + path)
		return {}
	return data


static func _load_atlas(audit: GDScript, path: String) -> Image:
	audit.log_open(path, "native indexed tile atlas png")
	var fh := FileAccess.open(path, FileAccess.READ)
	if fh == null:
		push_error("intro scene: cannot open atlas " + path)
		return null
	var buf := fh.get_buffer(fh.get_length())
	fh.close()
	var img := Image.new()
	if img.load_png_from_buffer(buf) != OK:
		push_error("intro scene: atlas png decode failed " + path)
		return null
	img.convert(Image.FORMAT_L8)
	return img


## one (2*nx)x(2*ny) RG8 subcell byte array from a world layer, plus the layer's base map words
## (one 16-bit word per world cell — the same encoding the cells engine's edits carry)
static func _build_cells_bytes(layer: Dictionary, nx: int, ny: int) -> Dictionary:
	var w := 2 * nx
	var h := 2 * ny
	var bytes := PackedByteArray()
	bytes.resize(w * h * 2)
	var words := PackedInt32Array()
	words.resize(nx * ny)
	var cells: Array = layer["cells"]
	for ty in ny:
		var row: Array = cells[ty]
		for tx in nx:
			var c: Dictionary = row[tx]
			var n: int = int(c["tile"])
			var hf: int = int(c["hflip"])
			var vf: int = int(c["vflip"])
			var pr: int = int(c["priority"])
			var pal: int = int(c["palette"])
			words[ty * nx + tx] = (n & 0x3FF) | (pal & 7) << 10 | (pr & 1) << 13 \
				| (hf & 1) << 14 | (vf & 1) << 15
			var g_hi: int = hf << 6 | vf << 7 | pr << 5 | pal << 2
			for qy in 2:
				for qx in 2:
					# 16x16 cell = atlas tiles n, n+1, n+16, n+17 before
					# flips; a flip swaps the quadrant AND mirrors inside
					# each 8x8 tile (carried as the subcell's flip bits)
					var sx := 1 - qx if hf != 0 else qx
					var sy := 1 - qy if vf != 0 else qy
					var t := (n + sx + 16 * sy) & 0x3FF
					var i := ((2 * ty + qy) * w + 2 * tx + qx) * 2
					bytes[i] = t & 0xFF
					bytes[i + 1] = g_hi | (t >> 8)
	return {"bytes": bytes, "words": words, "w": w, "h": h}


## the synthetic OBJ fixture provider (diagnostics; never set by the measure):
## a JSON document {base_size, atlas_writes: [[tile, 128 hex chars], ...], frames: {"F": [entries]}}
## becomes an object with the title-objects interface — oam_entries(frame) returns the fixture's
## entry list of the LATEST frame label <= frame (empty before the first), char_writes(frame)
## returns every write due before `frame` renders (the fixture's atlas starts zeroed and the
## writes accumulate; the first labelled frame gets them all).
static func _fixture_provider(audit: GDScript, path: String) -> Dictionary:
	audit.log_open(path, "synthetic OBJ fixture (diagnostics, private json)")
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(doc) != TYPE_DICTIONARY or not doc.has("frames") or not doc.has("atlas_writes"):
		push_error("intro scene: bad OBJ fixture " + path)
		return {}
	var frames: Dictionary = {}
	for k in doc["frames"]:
		frames[int(k)] = doc["frames"][k]
	var labels: Array = frames.keys()
	labels.sort()
	var tiles := {}
	for wrow in doc["atlas_writes"]:
		var hexstr := String(wrow[1])
		var px := PackedByteArray()
		px.resize(64)
		for i in 64:
			px[i] = hexstr.substr(i * 2, 2).hex_to_int()
		tiles[int(wrow[0])] = px
	return {"base_size": int(doc.get("base_size", 0)), "labels": labels, "frames": frames,
		"tiles": tiles, "n_writes": doc["atlas_writes"].size()}


## the intro scene: textures + the parsed law resources, all derived from
## the generated resources (nothing is hardcoded scene data)
static func load_scene(audit: GDScript, gen_dir: String) -> Dictionary:
	var seg := gen_dir.path_join(SEGMENT_DIR)
	var zone_dir := seg.path_join(ZONE_DIR)

	var anim_dir := seg.path_join(ANIM_DIR)
	var world: Dictionary = _load_json(audit,
		zone_dir.path_join("world.json"), "native zone world resource json")
	var pal: Dictionary = _load_json(audit,
		zone_dir.path_join("palette.json"), "native palette resource json")

	var anim: Dictionary = _load_json(audit,
		anim_dir.path_join("zone_anim.json"),
		"native zone tile animation resource json")
	if world.is_empty() or pal.is_empty() or anim.is_empty():
		return {}
	if int(world.get("tile_px", 0)) != 16:
		push_error("intro scene: world tile_px is not 16")
		return {}
	var atlas := _load_atlas(audit, zone_dir.path_join("atlas.png"))
	var anim_img := _load_atlas(audit, anim_dir.path_join("atlas.png"))
	if atlas == null or anim_img == null:
		return {}

	var nx := int(world["width"])
	var ny := int(world["height"])
	var named: Dictionary = {}
	for l in world["layers"]:
		named[String(l["name"])] = l
	if not named.has("bg1") or not named.has("bg2"):
		push_error("intro scene: world lacks the bg1/bg2 layers")
		return {}
	var b1 := _build_cells_bytes(named["bg1"], nx, ny)
	var b2 := _build_cells_bytes(named["bg2"], nx, ny)
	var img1 := Image.create_from_data(b1["w"], b1["h"], false, Image.FORMAT_RG8, b1["bytes"])
	var img2 := Image.create_from_data(b2["w"], b2["h"], false, Image.FORMAT_RG8, b2["bytes"])
	var tex1 := ImageTexture.create_from_image(img1)
	var tex2 := ImageTexture.create_from_image(img2)
	var atlas_tex := ImageTexture.create_from_image(atlas)

	# palette: 256 words -> a 256x1 RGB8 texture of raw 5-bit channels
	# (word layout: r = bits 0..4, g = bits 5..9, b = bits 10..14)
	var colours: Array = pal["colours"]
	if colours.size() != 256:
		push_error("intro scene: palette is not 256 words")
		return {}
	var base_words := PackedInt32Array()
	base_words.resize(256)
	var pbytes := PackedByteArray()
	pbytes.resize(256 * 3)
	for i in 256:
		var w: int = int(colours[i]) & 0x7FFF
		base_words[i] = w
		pbytes[i * 3] = w & 31
		pbytes[i * 3 + 1] = (w >> 5) & 31
		pbytes[i * 3 + 2] = (w >> 10) & 31
	var ptex := ImageTexture.create_from_image(
		Image.create_from_data(256, 1, false, Image.FORMAT_RGB8, pbytes))

	if String(anim.get("schema", "")) != "zone-anim/2" or not anim.has("chr"):
		push_error("intro scene: the animation resource is not zone-anim/2")
		return {}
	# the animation atlas entries: transfer source -> [strip tile, strip tile]
	var entries := {}
	for r in anim["atlas"]["records"]:
		entries[String(r["src"]).hex_to_int()] = [int(r["tiles"][0]),
			int(r["tiles"][1])]

	var out := {
		"tex1": tex1, "tex2": tex2, "pal": ptex,
		"cells1_img": img1, "cells2_img": img2,
		"cells1_bytes": b1["bytes"], "cells2_bytes": b2["bytes"],
		"cells_w": int(b1["w"]), "cells_h": int(b1["h"]),
		"words1": b1["words"], "words2": b2["words"], "grid_w": nx, "grid_h": ny,
		"base_words": base_words, "pal_bytes": pbytes,
		"atlas_img": atlas, "atlas_tex": atlas_tex,
		"anim_img": anim_img, "anim_entries": entries,
		"anim": anim, "zone": int(world.get("zone", -1)),
		"world_w": nx * 16, "world_h": ny * 16,
		"atlas_cols": atlas.get_width() / 8,
		"pr1": PRIO_BG1, "pr2": PRIO_BG2,
	}
	var fixture_path := OS.get_environment(FIXTURE_ENV)
	if not fixture_path.is_empty():
		var fix := _fixture_provider(audit, fixture_path)
		if not fix.is_empty():
			out["obj_fixture"] = fix
	return out
