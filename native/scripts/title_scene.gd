extends Node2D

## M372 native title scene — the engine side.
##
## Builds the title scene graph at run time from the NATIVE resources the
## importer made: indexed tile atlases (one palette index per pixel),
## a palette colour list, tile-map layers whose cells carry tile, palette
## and flip, sprite nodes, and the PPU register fields the scene applies.
## Godot's renderer draws everything (SubViewport, llvmpipe under
## xvfb-run + --rendering-driver opengl3).
##
## This script holds no SNES memory layout: no VRAM/CGRAM/OAM words, no
## pixel doubling, no horizontal blur — those live in the check tooling.
## The native resources directory is generated (gitignored); override it
## with the NATIVE_GEN_DIR environment variable.

const VIEW_W := 256
const VIEW_H := 224
const OUT_RAW_ENV := "NATIVE_FRAME_RAW"
const OUT_PNG_ENV := "NATIVE_FRAME_PNG"
const GEN_DIR_ENV := "NATIVE_GEN_DIR"
const OPEN_LOG_ENV := "NATIVE_OPEN_LOG"

## run-time file-open audit: every file this scene opens is listed here
var _opened: Array = []

func _audit_open(path: String, purpose: String) -> void:
	_opened.append({"path": path, "purpose": purpose})


func _fail(msg: String) -> void:
	push_error(msg)
	get_tree().quit(1)


func _load_json(path: String) -> Variant:
	_audit_open(path, "native resource json")
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		_fail("missing native resource: " + path)
		return null
	var parsed: Variant = JSON.parse_string(txt)
	if parsed == null:
		_fail("JSON parse failed: " + path)
	return parsed


func _lut_texture(entries: Array) -> ImageTexture:
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for e in entries:
		var idx: int = int(e["index"])
		var rgb: Array = e["rgb"]
		var col := Color(float(rgb[0]) / 255.0, float(rgb[1]) / 255.0, float(rgb[2]) / 255.0, 1.0)
		img.set_pixel(idx % 16, idx / 16, col)
	return ImageTexture.create_from_image(img)


func _material(lut: Texture2D, row: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load("res://scripts/palette_lut.gdshader")
	m.set_shader_parameter("pal_lut", lut)
	m.set_shader_parameter("row_base", row)
	return m


var _alt_registry := {}


func _flip_alt(src: TileSetAtlasSource, coords: Vector2i, fh: bool, fv: bool) -> int:
	if not fh and not fv:
		return 0
	var key := "%d_%d_%d_%d" % [src.get_instance_id(), coords.x, coords.y, int(fh) * 2 + int(fv)]
	if _alt_registry.has(key):
		return int(_alt_registry[key])
	var alt: int = src.create_alternative_tile(coords)
	var td := src.get_tile_data(coords, alt)
	td.flip_h = fh
	td.flip_v = fv
	_alt_registry[key] = alt
	return alt


func _build_tileset_layer(atlas_tex: Texture2D, cells: Array, lut: Texture2D,
		palette_row: int) -> TileMapLayer:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(8, 8)
	var src := TileSetAtlasSource.new()
	src.texture = atlas_tex
	src.texture_region_size = Vector2i(8, 8)
	ts.add_source(src, 0)
	var tml := TileMapLayer.new()
	tml.tile_set = ts
	tml.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	for c in cells:
		var coords := Vector2i(int(c["tile"][0]), int(c["tile"][1]))
		if not src.has_tile(coords):
			src.create_tile(coords)
		var alt := _flip_alt(src, coords, bool(c["flip_h"]), bool(c["flip_v"]))
		tml.set_cell(Vector2i(int(c["x"]), int(c["y"])), 0, coords, alt)
	# one palette row per layer keeps cells native: the row travels with the
	# layer this scene splits by (palette group x priority bit)
	tml.material = _material(lut, palette_row)
	tml.set_meta("prio_bit", int(cells[0]["prio"]) if cells.size() > 0 else 0)
	return tml


func _load_atlas(path: String) -> Texture2D:
	# generated resources live in a gitignored directory (possibly outside
	# res://), so they load as plain images, not imported resources
	_audit_open(path, "indexed tile image")
	var img := Image.load_from_file(path)
	if img == null:
		return null
	if img.get_format() != Image.FORMAT_L8:
		push_error("atlas not 8-bit indexed: %s fmt=%d" % [path, img.get_format()])
		return null
	return ImageTexture.create_from_image(img)


func _load_texture(path: String) -> Texture2D:
	_audit_open(path, "raw-colour texture")
	var img := Image.load_from_file(path)
	if img == null:
		return null
	return ImageTexture.create_from_image(img)


func _ready() -> void:
	var gen := OS.get_environment(GEN_DIR_ENV)
	if gen.is_empty():
		gen = "res://generated"
	var pal: Variant = _load_json(gen + "/palette.json")
	if pal == null:
		return
	var maps: Variant = _load_json(gen + "/title_maps.json")
	if maps == null:
		return
	var spr: Variant = _load_json(gen + "/title_sprites.json")
	if spr == null:
		return
	var regs: Variant = _load_json(gen + "/title_regs.json")
	if regs == null:
		return
	var lut := _lut_texture(pal["entries"])

	var atlas4: Texture2D = _load_atlas(gen + "/atlas_bg4.png")
	var atlas3: Texture2D = _load_atlas(gen + "/atlas_bg3.png")
	var sheet: Texture2D = _load_atlas(gen + "/" + str(spr["atlas"]))
	if atlas4 == null or atlas3 == null or sheet == null:
		_fail("atlas texture missing")
		return

	# SubViewport: the console-resolution native render (256x224, or an
	# integer multiple via NATIVE_SCALE for HD-pack verification renders —
	# nearest filtering keeps every texel 1:1 at any multiple).
	var scl := 1
	if OS.get_environment("NATIVE_SCALE") != "":
		scl = int(OS.get_environment("NATIVE_SCALE"))
	var vp := SubViewport.new()
	vp.size = Vector2i(VIEW_W * scl, VIEW_H * scl)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	add_child(vp)

	var world := Node2D.new()
	world.position = Vector2(0, -1)
	world.scale = Vector2(scl, scl)
	vp.add_child(world)

	# backdrop = palette entry 0 (the scene applies brightness at import)
	var backdrop := ColorRect.new()
	var rgb0: Array = pal["entries"][0]["rgb"]
	backdrop.color = Color(float(rgb0[0]) / 255.0, float(rgb0[1]) / 255.0, float(rgb0[2]) / 255.0)
	backdrop.size = Vector2(VIEW_W, VIEW_H)
	backdrop.z_index = -100
	vp.add_child(backdrop)

	# BG layers, split by (palette group, priority bit) so each layer carries
	# one palette row; z_index = the mode-1 priority table value, whose
	# entries are a permutation, so canvas stacking is total and exact.
	var only := OS.get_environment("NATIVE_ONLY_LAYER")
	var layers: Dictionary = maps["layers"]
	for key in ["bg1", "bg2", "bg3"]:
		if only != "" and key != only:
			continue
		var layer: Dictionary = layers[key]
		var atlas: Texture2D = atlas3 if layer["atlas"].contains("bg3") else atlas4
		var by_row: Dictionary = {}
		for c in layer["cells"]:
			var rowkey := "%d_%d" % [int(c["palette"]), int(c["prio"])]
			if not by_row.has(rowkey):
				by_row[rowkey] = []
			by_row[rowkey].append(c)
		for rowkey in by_row:
			var cells: Array = by_row[rowkey]
			var group: int = int(cells[0]["palette"])
			var prio_bit: int = int(cells[0]["prio"])
			var tml := _build_tileset_layer(atlas, cells, lut, group)
			tml.position = Vector2(layer["offset_px"][0], layer["offset_px"][1])
			tml.z_index = int(layer["prio_table"][prio_bit])
			if layer["above"] == 0 and layer["below"] == 0:
				tml.visible = false
			world.add_child(tml)
			if OS.get_environment("NATIVE_DEBUG") != "":
				var probe_cell := Vector2i(5, 6)
				var td := tml.get_cell_tile_data(probe_cell)
				var dbg := "%s row=%s cells=%d used=%d z=%d cell(5,6)=%s" % [
					key, rowkey, cells.size(), tml.get_used_cells().size(),
					tml.z_index, str(tml.get_cell_atlas_coords(probe_cell))]
				if td != null:
					dbg += " flip=%s/%s" % [str(td.flip_h), str(td.flip_v)]
				print("LAYER ", dbg)

	# OBJ: sprite nodes from the native sprite list. Same z_index rule with
	# the OBJ priority table; same-tree-order ties resolved so the earliest
	# OAM slot draws on top (the certified winner rule at overlap).
	var obj_prio: Array = regs["obj"]["prio"]
	var obj_above: bool = int(regs["obj"]["above"]) != 0
	var list: Array = spr["sprites"]
	var first: int = int(regs["obj"]["firstSprite"]) & 0x7F
	if only == "":
		for k in range(127, -1, -1):
			var si := (first + k) & 0x7F
			var s: Dictionary = list[si]
			var node := Sprite2D.new()
			node.texture = sheet
			node.region_enabled = true
			var r: Array = s["region_px"]
			node.region_rect = Rect2(float(r[0]), float(r[1]), float(r[2]), float(r[3]))
			# top-left anchored; the probe draws OBJ content row r on scene
			# line y0 + r + 1 (the drawn list is evaluated one line earlier),
			# so the node sits one line below the OAM y inside this world
			node.centered = false
			node.position = Vector2(float(int(s["x"])), float(int(s["y"]) + 1))
			node.flip_h = bool(s["hflip"])
			node.flip_v = bool(s["vflip"])
			node.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			node.material = _material(lut, int(s["palette_row"]))
			node.z_index = int(obj_prio[int(s["priority"])])
			node.visible = obj_above
			world.add_child(node)

	# Override pack (port-vision commitment 1, "overlay resource packs"):
	# an optional overrides.json produced by the pack applier lists raw-colour
	# replacement images drawn over specific cells — the modding point. The
	# faithful checks skip while a pack is active.
	var ov_path := gen + "/overrides.json"
	if FileAccess.file_exists(ov_path):
		var ovs: Variant = _load_json(ov_path)
		if ovs == null:
			return
		var pack_tex: Texture2D = _load_texture(gen + "/" + str(ovs["texture"]))
		if pack_tex == null:
			_fail("override texture missing")
			return
		for o in ovs["overrides"]:
			var on := Sprite2D.new()
			on.texture = pack_tex
			on.region_enabled = true
			var orr: Array = o["region"]
			on.region_rect = Rect2(float(orr[0]), float(orr[1]), float(orr[2]), float(orr[3]))
			on.centered = false
			on.position = Vector2(float(o["pos"][0]), float(o["pos"][1]))
			var sc := float(o.get("scale", 1.0))
			on.scale = Vector2(sc, sc)
			on.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			on.z_index = int(o["z"])
			world.add_child(on)
		if OS.get_environment("NATIVE_DEBUG") != "":
			print("OVERRIDES ", ovs["overrides"].size(), " tex ", pack_tex.get_width(), "x", pack_tex.get_height())

	# let the GPU draw, then capture the frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	if img == null:
		_fail("viewport image null")
		return
	var raw_out := OS.get_environment(OUT_RAW_ENV)
	var png_out := OS.get_environment(OUT_PNG_ENV)
	if raw_out.is_empty():
		_fail("NATIVE_FRAME_RAW not set")
		return
	img.convert(Image.FORMAT_RGBA8)
	var err := img.save_png(png_out if not png_out.is_empty() else raw_out + ".png")
	if err != OK:
		_fail("save_png failed: %d" % err)
		return
	var f := FileAccess.open(raw_out, FileAccess.WRITE)
	if f == null:
		_fail("cannot write raw frame: " + raw_out)
		return
	f.store_buffer(img.get_data())
	f.close()
	var log_path := OS.get_environment(OPEN_LOG_ENV)
	if log_path != "":
		var lf := FileAccess.open(log_path, FileAccess.WRITE)
		if lf != null:
			lf.store_string(JSON.stringify({"opened": _opened}, "  "))
			lf.close()
	print("NATIVE RENDER OK ", img.get_width(), "x", img.get_height())
	get_tree().quit(0)
