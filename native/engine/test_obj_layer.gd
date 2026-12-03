## test_obj_layer.gd — headless job runner and self-tests for native/engine/obj_layer.gd (mission port-008).
##
## usage: godot --headless --path native --script res://engine/test_obj_layer.gd -- JOB.json OUT.json
##
## JOB.json keys (all optional):
##   atlas        path of a native atlas png (128x256, one palette index per pixel)
##   tiles_hex    atlas as tile-major hex (512 tiles * 64 pixels, one hex digit per pixel; synthetic atlases)
##   base_size    OBJ size mode 0..7 (default 0)
##   priorities   four priority values (default 2,3,6,9)
##   out_dir      directory the plane files are written to (<name>.idx, <name>.pri, WIDTH*HEIGHT bytes each)
##   frames       [{name, sprites: [{x, y, tile, pal, prio, hflip, vflip, large}, ...], first, enabled}, ...]
## OUT.json keys: selftests [[name, pass], ...], frames [{name, range_over, time_over, max_items, max_slices,
##   dropped_slices, idx_md5, pri_md5}, ...].
extends SceneTree

const Layer = preload("res://engine/obj_layer.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var tests := _selftests()
	var out := {"selftests": tests, "frames": []}
	if args.size() >= 2:
		var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
		if typeof(job) != TYPE_DICTIONARY:
			printerr("job unreadable: " + args[0])
			quit(2)
			return
		_run_job(job, out)
		var fh := FileAccess.open(args[1], FileAccess.WRITE)
		fh.store_string(JSON.stringify(out))
		fh.close()
	var bad := 0
	for t in tests:
		if not t[1]:
			bad += 1
			printerr("SELFTEST FAIL " + str(t[0]))
	print("selftests %d failed %d" % [tests.size(), bad])
	quit(1 if bad > 0 else 0)


func _md5(b: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(b)
	return ctx.finish().hex_encode()


func _run_job(job: Dictionary, out: Dictionary) -> void:
	var layer := Layer.new()
	if job.has("atlas"):
		var fh := FileAccess.open(str(job.atlas), FileAccess.READ)
		if fh == null:
			out["error"] = "atlas unreadable"
			return
		var buf := fh.get_buffer(fh.get_length())
		fh.close()
		var img := Image.new()
		if img.load_png_from_buffer(buf) != OK or not layer.set_atlas_image(img):
			out["error"] = "atlas refused"
			return
	elif job.has("tiles_hex"):
		var hx: String = job.tiles_hex
		var px := PackedByteArray()
		px.resize(hx.length())
		for i in hx.length():
			px[i] = hx.unicode_at(i) - 48 if hx.unicode_at(i) <= 57 else hx.unicode_at(i) - 87
		if not layer.set_atlas_tiles(px):
			out["error"] = "tiles refused"
			return
	layer.base_size = int(job.get("base_size", 0))
	if job.has("priorities"):
		var pt := PackedInt32Array()
		for v in job.priorities:
			pt.append(int(v))
		layer.set_priority_table(pt)
	var out_dir: String = str(job.get("out_dir", ""))
	for fr in job.get("frames", []):
		layer.first_sprite = int(fr.get("first", 0))
		layer.enabled = bool(fr.get("enabled", true))
		var plane := layer.render(fr["sprites"])
		var name: String = fr["name"]
		if out_dir != "":
			var f1 := FileAccess.open(out_dir.path_join(name + ".idx"), FileAccess.WRITE)
			f1.store_buffer(plane["index"])
			f1.close()
			var f2 := FileAccess.open(out_dir.path_join(name + ".pri"), FileAccess.WRITE)
			f2.store_buffer(plane["priority"])
			f2.close()
		out["frames"].append({"name": name, "range_over": plane["range_over"], "time_over": plane["time_over"],
			"max_items": plane["max_items"], "max_slices": plane["max_slices"],
			"dropped_slices": plane["dropped_slices"], "idx_md5": _md5(plane["index"]),
			"pri_md5": _md5(plane["priority"])})


# ---- self-tests: hand-derived expectations on small synthetic atlases (no game data)

## an atlas where tile t has every pixel = (t % 15) + 1, except pixel (r, c) of the tile = ((r * 8 + c) % 15) + 1
## when "gradient" is set (breaks flip symmetry)
func _atlas(gradient: bool) -> PackedByteArray:
	var px := PackedByteArray()
	px.resize(Layer.TILES * 64)
	for t in Layer.TILES:
		for r in 8:
			for c in 8:
				px[t * 64 + r * 8 + c] = ((r * 8 + c) % 15) + 1 if gradient else (t % 15) + 1
	return px


func _sp(x: int, y: int, tile: int, pal: int = 0, prio: int = 0, hf: bool = false, vf: bool = false,
		large: bool = false) -> Dictionary:
	return {"x": x, "y": y, "tile": tile, "pal": pal, "prio": prio, "hflip": hf, "vflip": vf, "large": large}


func _selftests() -> Array:
	var res := []
	var L := Layer.new()
	L.set_atlas_tiles(_atlas(false))
	# size tables
	res.append(["size_table_mode0", Layer.sprite_width(0, false) == 8 and Layer.sprite_width(0, true) == 16
		and Layer.sprite_height(0, true) == 16])
	res.append(["size_table_mode6", Layer.sprite_width(6, false) == 16 and Layer.sprite_height(6, false) == 32
		and Layer.sprite_width(6, true) == 32 and Layer.sprite_height(6, true) == 64])
	# one small sprite: covers rows y..y+7, columns x..x+7
	var p := L.render([_sp(10, 20, 3)])
	var idx: PackedByteArray = p["index"]
	var ok := idx[20 * 256 + 10] == 4 and idx[27 * 256 + 17] == 4 and idx[19 * 256 + 10] == 0 \
		and idx[28 * 256 + 10] == 0 and idx[20 * 256 + 9] == 0 and idx[20 * 256 + 18] == 0
	res.append(["small_sprite_box", ok])
	# palette row and priority value
	p = L.render([_sp(0, 0, 3, 5, 2)])
	res.append(["palette_row_priority", p["index"][0] == 5 * 16 + 4 and p["priority"][0] == 6])
	# 16x16 (large) sprite addresses tile grid: tile 0x10 + dy, wraps in the 4-bit column
	p = L.render([_sp(0, 0, 0x0F, 0, 0, false, false, true)])
	idx = p["index"]
	# dx = 1 -> column (15 + 1) & 15 = 0 of the same row: tile 0x00; row 1 (dy = 1): tile 0x1F; (0x1F + 1 & 15) -> 0x10
	res.append(["grid_column_wrap", idx[0] == (0x0F % 15) + 1 and idx[8] == (0x00 % 15) + 1
		and idx[8 * 256] == (0x1F % 15) + 1 and idx[8 * 256 + 8] == (0x10 % 15) + 1])
	# name page 1 (tile bit 8)
	p = L.render([_sp(0, 0, 0x100 + 7)])
	res.append(["name_page", p["index"][0] == ((256 + 7) % 15) + 1])
	# flips on a gradient atlas: pixel (r, c) of tile = (r*8 + c) % 15 + 1
	L.set_atlas_tiles(_atlas(true))
	p = L.render([_sp(0, 0, 0)])
	var plain: PackedByteArray = p["index"]
	p = L.render([_sp(0, 0, 0, 0, 0, true, false)])
	var hfl: PackedByteArray = p["index"]
	p = L.render([_sp(0, 0, 0, 0, 0, false, true)])
	var vfl: PackedByteArray = p["index"]
	var ok_h := true
	var ok_v := true
	for r in 8:
		for c in 8:
			if hfl[r * 256 + c] != plain[r * 256 + 7 - c]:
				ok_h = false
			if vfl[r * 256 + c] != plain[(7 - r) * 256 + c]:
				ok_v = false
	res.append(["hflip_mirrors_row", ok_h])
	res.append(["vflip_mirrors_column", ok_v])
	# non-square vflip (mode 6: large 32x64): the top width-square mirrors within itself
	var L6 := Layer.new()
	L6.base_size = 6
	L6.set_atlas_tiles(_atlas(true))
	var ps := L6.render([_sp(0, 0, 0, 0, 0, false, false, true)])
	var pv := L6.render([_sp(0, 0, 0, 0, 0, false, true, true)])
	# row 0 of the flipped entry shows source row 31 (y < w: w - 1 - y), source tile row (31 >> 3) = 3, line 7
	res.append(["vflip_nonsquare_top", pv["index"][0] == ps["index"][31 * 256]])
	# row 40 (>= w = 32): y' = w + (w - 1) - (y - w) = 32 + 31 - 8 = 55
	res.append(["vflip_nonsquare_bottom", pv["index"][40 * 256] == ps["index"][55 * 256]])
	# priority: overlap decided by entry order (lower index wins), plane priority from the winner
	L.set_atlas_tiles(_atlas(false))
	p = L.render([_sp(0, 0, 1, 1, 0), _sp(0, 0, 2, 2, 3)])
	res.append(["lower_entry_wins", p["index"][0] == 1 * 16 + 2 and p["priority"][0] == 2])
	# transparent pixel of the lower entry lets the higher entry show: tile with pixel 0
	var tiles := _atlas(false)
	tiles[5 * 64] = 0
	L.set_atlas_tiles(tiles)
	p = L.render([_sp(0, 0, 5, 1, 0), _sp(0, 0, 2, 2, 3)])
	res.append(["transparent_shows_through", p["index"][0] == 2 * 16 + 3 and p["priority"][0] == 9
		and p["index"][1] == 1 * 16 + 6])
	L.set_atlas_tiles(_atlas(false))
	# the fight: strictly higher wins
	res.append(["fight_strict", Layer.fight(5, 3, 6) and not Layer.fight(6, 3, 6) and not Layer.fight(0, 0, 9)])
	# 33 entries on one line: the 33rd (index 32) is not drawn, range over set
	var many := []
	for i in 33:
		many.append(_sp(i * 7, 100, i, 0, 0))
	p = L.render(many)
	res.append(["range_over_33", p["range_over"] and p["max_items"] == 32 and p["index"][100 * 256 + 32 * 7 + 7] == 0
		and p["index"][100 * 256 + 31 * 7] != 0])
	# 40 slices on one line (mode 2: large 64x64 = 8 slices): 5 entries; the fetch runs entry 4, 3, 2, 1, 0 and
	# stops at 34 slices, so entry 0 (the lowest, drawn last) keeps only 2 slices; 6 slices are lost on each of the
	# 64 lines the entries cover (dropped_slices sums over lines)
	var L2 := Layer.new()
	L2.base_size = 2
	L2.set_atlas_tiles(_atlas(false))
	var five := []
	for i in 5:
		five.append(_sp(0, 100, 16 * i, 0, 0, false, false, true))
	p = L2.render(five)
	res.append(["time_over_40_slices", p["time_over"] and p["max_slices"] == 34 and p["dropped_slices"] == 64 * 6])
	# at x 0..15 the entry 0 slices are drawn (2 slices), the entry 0 tile 0 value is (0 % 15) + 1 = 1; at slice 2
	# (x 16..23) entry 0 is cut, the pixel comes from entry 1 (tile 16 -> column 2 -> tile 18 -> 18 % 15 + 1 = 4)
	res.append(["time_over_cuts_lowest", p["index"][100 * 256] == 1 and p["index"][100 * 256 + 16] == (18 % 15) + 1])
	# negative x: a sprite at x = -3 shows columns 3..7 at screen 0..4; x = 255 shows one column
	L.set_atlas_tiles(_atlas(true))
	var pa := L.render([_sp(0, 0, 0)])
	p = L.render([_sp(-3, 0, 0)])
	res.append(["negative_x_clip", p["index"][0] == pa["index"][3] and p["index"][4] == pa["index"][7]
		and p["index"][5] == 0])
	p = L.render([_sp(255, 0, 0)])
	res.append(["right_edge_clip", p["index"][255] == pa["index"][0]])
	# y wrap: an entry at y = 250 (8 high) covers rows 250..255; rows 0..1 of the screen show its source rows 6, 7
	# (bsnes wrap rule: y + h >= 256 and ty < (y + h) & 255)
	p = L.render([_sp(0, 250, 0)])
	res.append(["y_wrap", p["index"][0] == pa["index"][6 * 256] and p["index"][256] == pa["index"][7 * 256]
		and p["index"][2 * 256] == 0])
	# the skip rule: an entry at x unsigned 300 (signed -212) of width 8 ends before 512: not on the line at all
	p = L.render([_sp(-212, 0, 0)])
	res.append(["offscreen_left_skipped", p["max_items"] == 0])
	# disabled layer draws nothing
	L.enabled = false
	p = L.render([_sp(0, 0, 0)])
	res.append(["disabled_draws_nothing", p["index"][0] == 0])
	return res
