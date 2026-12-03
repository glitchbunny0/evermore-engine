extends RefCounted
## The static splash scene from the generated native resources (port-002).
##
## Loads what build.py's importers wrote for the 10-splash segment (the M496
## static scene: two indexed tile atlases, the tile-map layers, the palette,
## the static PPU register fields) and builds the GPU side the splash shader
## consumes: two 512x512 RG8 layer textures (R = the CGRAM word index,
## 0 = transparent; G = the map entry priority bit) and one 256x1 RGB8
## palette texture (raw 5-bit channels). Every file opened is logged through
## the power-on audit registry first (anti-playback law).
##
## The layer images follow the importer's entry_cells expansion (the SNES
## 16x16-tile fetch law): one map entry = a 2x2 group of 8x8 atlas tiles at
## block_tile = char_i + (cx != flip_h) + 16 * (cy != flip_v), the entry
## flips mirrored inside each 8x8 tile.

const SEGMENT_DIR := "10-splash"
const SCENE_DIR := "import_splash"

## BG3 scroll: not a scene constant any more (port-026) — the splash routine
## writes the BG3 shadows $0116/$0118 (80:B64B, 80:B64E) and 10-splash.gd
## sets scroll3h/scroll3v per frame from the uploaded shadows.

## the bsnes mode-1 priority tables (screen.cpp getPixel evaluation order,
## higher value wins; the bgPriority bit of $2105 picks the column)
const PRIO_TABLES := {
	1: {"bg1": [5, 8], "bg2": [4, 7], "bg3": [1, 10]},
	0: {"bg1": [6, 9], "bg2": [5, 8], "bg3": [1, 3]},
}


static func _load_json(audit: GDScript, path: String, purpose: String) -> Dictionary:
	audit.log_open(path, purpose)
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		push_error("scene: missing resource " + path)
		return {}
	var data: Variant = JSON.parse_string(txt)
	if data == null or not (data is Dictionary):
		push_error("scene: bad resource json " + path)
		return {}
	return data


static func _load_atlas(audit: GDScript, path: String) -> Image:
	audit.log_open(path, "native indexed tile atlas png")
	var fh := FileAccess.open(path, FileAccess.READ)
	if fh == null:
		push_error("scene: cannot open atlas " + path)
		return null
	var buf := fh.get_buffer(fh.get_length())
	fh.close()
	var img := Image.new()
	if img.load_png_from_buffer(buf) != OK:
		push_error("scene: atlas png decode failed " + path)
		return null
	img.convert(Image.FORMAT_L8)
	return img


## one 512x512 RG8 layer texture from a maps layer and its atlas
static func _build_layer(layer: Dictionary, atlas: Image, pal_shift: int) -> ImageTexture:
	var aw := atlas.get_width()
	var adata := atlas.get_data()
	var bytes := PackedByteArray()
	bytes.resize(512 * 512 * 2)
	var cols := aw / 8
	for cell in layer["cells"]:
		var bt: int = int(cell["block_tile"])
		var tx := (bt % cols) * 8
		@warning_ignore("integer_division")
		var ty := (bt / cols) * 8
		var x0: int = int(cell["x"]) * 8
		var y0: int = int(cell["y"]) * 8
		var group: int = int(cell["palette"])
		var prio: int = int(cell["prio"])
		for r in 8:
			var sr := 7 - r if cell["flip_v"] else r
			var arow := (ty + sr) * aw + tx
			var drow := (y0 + r) * 512 + x0
			for c in 8:
				var sc := 7 - c if cell["flip_h"] else c
				var color: int = adata[arow + sc]
				var word_idx := 0
				if color != 0:
					word_idx = (group << pal_shift) | color
				bytes[(drow + c) * 2] = word_idx
				bytes[(drow + c) * 2 + 1] = prio
	var img := Image.create_from_data(512, 512, false, Image.FORMAT_RG8, bytes)
	return ImageTexture.create_from_image(img)


## the static scene: textures + the shader's scene-wide uniform values,
## all derived from the generated resources (nothing is hardcoded scene data)
static func load_scene(audit: GDScript, gen_dir: String) -> Dictionary:
	var scene_dir := gen_dir.path_join(SEGMENT_DIR).path_join(SCENE_DIR)
	var maps := _load_json(audit, scene_dir.path_join("splash_maps.json"),
		"native tile-map layer resource json")
	var pal := _load_json(audit, scene_dir.path_join("palette.json"),
		"native palette resource json")
	var regs := _load_json(audit, scene_dir.path_join("splash_regs.json"),
		"native static PPU register resource json")
	if maps.is_empty() or pal.is_empty() or regs.is_empty():
		return {}

	var atlas12 := _load_atlas(audit, scene_dir.path_join("atlas_bg12.png"))
	var atlas3 := _load_atlas(audit, scene_dir.path_join("atlas_bg3.png"))
	if atlas12 == null or atlas3 == null:
		return {}
	var tex12 := _build_layer(maps["layers"]["bg12"], atlas12, 4)
	var tex3 := _build_layer(maps["layers"]["bg3"], atlas3, 2)

	# palette: 256 words -> a 256x1 RGB8 texture of raw 5-bit channels
	# (word layout: r = bits 0..4, g = bits 5..9, b = bits 10..14)
	var pbytes := PackedByteArray()
	pbytes.resize(256 * 3)
	var words := PackedInt32Array()
	words.resize(256)
	for e in pal["entries"]:
		var w: int = int(e["bgr555"])
		var i: int = int(e["index"])
		pbytes[i * 3] = w & 31
		pbytes[i * 3 + 1] = (w >> 5) & 31
		pbytes[i * 3 + 2] = (w >> 10) & 31
		words[i] = w
	var ptex := ImageTexture.create_from_image(
		Image.create_from_data(256, 1, false, Image.FORMAT_RGB8, pbytes))

	# static registers -> the shader's scene-wide uniforms
	var rmap := {}
	for r in regs["regs"]:
		rmap[r["reg"]] = int(r["value"])
	var r2105: int = rmap["$2105"]
	var mode := r2105 & 7
	if mode != 1:
		push_error("scene: BG mode %d, the splash segment is mode 1" % mode)
		return {}
	if ((r2105 >> 4) & 7) != 7:
		push_error("scene: unexpected tile sizes in $2105=%02X (16x16 expected)" % r2105)
		return {}
	for reg in ["$2107", "$2108", "$2109"]:
		if (rmap[reg] & 3) != 0:
			push_error("scene: unexpected screen size in %s (32x32 expected)" % reg)
			return {}
	var bgprio := (r2105 >> 3) & 1
	var tables: Dictionary = PRIO_TABLES[bgprio]
	var r2131: int = rmap["$2131"]
	if (r2131 & 0x80) != 0:
		push_error("scene: colour math direction is subtract ($2131=%02X)" % r2131)
		return {}
	var r2132: int = rmap["$2132"]
	if (r2132 & 0x1F) != 0:
		# COLDATA value bits set: which channel(s) bits 5..7 select, and what
		# the boot fixed colour is, is not modelled — refuse (honest unknown)
		push_error("scene: fixed colour value bits set ($2132=%02X), not modelled" % r2132)
		return {}

	return {
		"tex12": tex12, "tex3": tex3, "pal": ptex,
		"uniforms": {
			"pr1_0": tables["bg1"][0], "pr1_1": tables["bg1"][1],
			"pr2_0": tables["bg2"][0], "pr2_1": tables["bg2"][1],
			"pr3_0": tables["bg3"][0], "pr3_1": tables["bg3"][1],
			"main_bg1": bool(rmap["$212C"] & 1),
			"main_bg2": bool(rmap["$212C"] & 2),
			"main_bg3": bool(rmap["$212C"] & 4),
			"sub_bg1": bool(rmap["$212D"] & 1),
			"sub_bg2": bool(rmap["$212D"] & 2),
			"sub_bg3": bool(rmap["$212D"] & 4),
			"blend_mode": bool((rmap["$2130"] >> 1) & 1),
			"halve": bool(r2131 & 0x40),
			"math_bg1": bool(r2131 & 0x01),
			"math_bg2": bool(r2131 & 0x02),
			"math_bg3": bool(r2131 & 0x04),
			"math_back": bool(r2131 & 0x10),
			"fixed_col": 0,
		},
		"words": words,
		"scene_dir": scene_dir,
	}
