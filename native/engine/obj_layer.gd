## obj_layer.gd — the native sprite (OBJ) layer (mission port-008).
##
## Takes a native sprite list and draws it into a 256x224 OBJ plane: per pixel a palette index (0 = transparent,
## else palette_row*16 + colour 1..15) and a priority value. The renderer's priority fight then compares that
## priority value with the background layers' (see compose / fight). No SNES memory image is read: the tile
## pixels come from a native indexed OBJ atlas (resource), the palette rows are the caller's.
##
## Sprite entry (Dictionary): x (9-bit signed, -256..255), y (0..255), tile (9-bit: bit 8 = name page, bits 0..7 =
## character), pal (0..7), prio (0..3), hflip, vflip (bool or 0/1), large (bool or 0/1: the second size of the mode).
## The list order is the entry order (entry 0 first); first_sprite rotates the evaluation start (OAM priority
## rotation, entry (first_sprite + k) & 127 is evaluated k-th).
##
## Atlas: 512 tiles of 8x8 palette indices, 16 tiles per row (image 128x256, L8). Tiles 0..255 are name page 0,
## 256..511 page 1 (selected by the entry's name bit). Within a page a tile is addressed on a 16x16 grid: the
## entry's character gives (column, row) = (c & 15, c >> 4); a sprite tile at (dx, dy) in 8-pixel units reads
## column (col + dx) & 15 and row (row + dy) & 15 (the 4-bit wrap).
##
## Rules (bsnes sfc/ppu/object.cpp, oam.cpp, io.cpp; the title uses none of the interlace and window paths and they
## are not built):
##  - size tables by base size (8 modes): small / large width and height;
##  - an entry covers screen rows y .. y+h-1 (mod 256; row offset 0);
##  - an entry whose 9-bit position is > 256 and which ends before 512 (x_unsigned + w - 1 < 512) is skipped;
##  - per screen line at most 32 entries, taken in entry order; at most 34 eight-pixel slices, fetched in REVERSE
##    entry order (so the lower entry is drawn last and wins); slices off the left edge (position >= 256 and
##    < 512 - 7) are skipped without counting, except for x_unsigned == 256 which counts all its slices;
##  - vertical flip of a non-square entry mirrors within the width square first (second half stays below);
##  - priority value of a pixel = priority_table[entry priority]; mode 1 tables below.
class_name NativeObjLayer
extends RefCounted

const WIDTH := 256
const HEIGHT := 224
const MAX_ITEMS := 32
const MAX_SLICES := 34
const TILES := 512
const ATLAS_W := 128
const ATLAS_H := 256

## size tables by base size 0..7: [small w, small h, large w, large h]
const SIZE_TABLE := [
	[8, 8, 16, 16], [8, 8, 32, 32], [8, 8, 64, 64], [16, 16, 32, 32],
	[16, 16, 64, 64], [32, 32, 64, 64], [16, 32, 32, 64], [16, 32, 32, 32],
]
## mode 1, BG3 priority bit set (the title): OBJ 2/3/6/9 against BG1 5/8, BG2 4/7, BG3 1/10
const MODE1_BG3_FIRST := {"obj": [2, 3, 6, 9], "bg1": [5, 8], "bg2": [4, 7], "bg3": [1, 10]}
## mode 1, BG3 priority bit clear (io.cpp; not exercised by the title)
const MODE1_PLAIN := {"obj": [2, 4, 7, 10], "bg1": [6, 9], "bg2": [5, 8], "bg3": [1, 3]}

var base_size := 0
var first_sprite := 0
var priority_table := PackedInt32Array([2, 3, 6, 9])
var enabled := true

var _tiles := PackedByteArray()   # TILES * 64 palette indices, tile-major (row r, column c at tile*64 + r*8 + c)


## the native atlas from an image (L8, 128x256, one palette index per pixel)
func set_atlas_image(img: Image) -> bool:
	if img == null or img.get_width() != ATLAS_W or img.get_height() != ATLAS_H:
		return false
	var im := img.duplicate() as Image
	if im.get_format() != Image.FORMAT_L8:
		im.convert(Image.FORMAT_L8)
	var raw := im.get_data()
	var out := PackedByteArray()
	out.resize(TILES * 64)
	for t in TILES:
		var tx := t % 16
		var ty := t / 16
		for r in 8:
			var src := (ty * 8 + r) * ATLAS_W + tx * 8
			for c in 8:
				out[t * 64 + r * 8 + c] = raw[src + c]
	_tiles = out
	return true


## the native atlas from tile-major pixels (TILES * 64 bytes)
func set_atlas_tiles(tiles: PackedByteArray) -> bool:
	if tiles.size() != TILES * 64:
		return false
	_tiles = tiles.duplicate()
	return true


func set_priority_table(t: PackedInt32Array) -> void:
	priority_table = t.duplicate()


## mode 1 OBJ priority values (BG3 priority bit decides the table, see the constants)
static func mode1_priorities(bg3_first: bool) -> PackedInt32Array:
	var d: Dictionary = MODE1_BG3_FIRST if bg3_first else MODE1_PLAIN
	return PackedInt32Array(d["obj"])


static func sprite_width(base: int, large: bool) -> int:
	return SIZE_TABLE[base][2 if large else 0]


static func sprite_height(base: int, large: bool) -> int:
	return SIZE_TABLE[base][3 if large else 1]


static func _flag(v: Variant) -> bool:
	return bool(v)


## Entry covers screen row ty (object.cpp onScanline); xu = 9-bit unsigned position.
func _on_scanline(xu: int, y: int, w: int, h: int, ty: int) -> bool:
	if xu > 256 and xu + w - 1 < 512:
		return false
	if ty >= y and ty < y + h:
		return true
	if y + h >= 256 and ty < ((y + h) & 255):
		return true
	return false


## Draws the list. Returns {"index": PackedByteArray, "priority": PackedByteArray (WIDTH*HEIGHT each),
## "range_over": bool, "time_over": bool, "max_items": int, "max_slices": int, "dropped_slices": int (slices lost to the 34 limit, summed over lines)}.
func render(sprites: Array) -> Dictionary:
	var idx := PackedByteArray()
	var pri := PackedByteArray()
	idx.resize(WIDTH * HEIGHT)
	pri.resize(WIDTH * HEIGHT)
	var range_over := false
	var time_over := false
	var max_items := 0
	var max_slices := 0
	var dropped := 0
	if not enabled or _tiles.size() != TILES * 64:
		return {"index": idx, "priority": pri, "range_over": false, "time_over": false, "max_items": 0,
			"max_slices": 0, "dropped_slices": 0}
	var n := sprites.size()
	# per entry constants
	var ex := PackedInt32Array()
	var ey := PackedInt32Array()
	var ew := PackedInt32Array()
	var eh := PackedInt32Array()
	ex.resize(n)
	ey.resize(n)
	ew.resize(n)
	eh.resize(n)
	for i in n:
		var s: Dictionary = sprites[i]
		var large := _flag(s["large"])
		ex[i] = int(s["x"]) & 511
		ey[i] = int(s["y"]) & 255
		ew[i] = sprite_width(base_size, large)
		eh[i] = sprite_height(base_size, large)
	for ty in HEIGHT:
		# --- evaluation: first 32 entries on this line, in entry order from first_sprite
		var items: Array = []
		var count := 0
		for k in n:
			var i := (first_sprite + k) % n
			if not _on_scanline(ex[i], ey[i], ew[i], eh[i], ty):
				continue
			count += 1
			if count <= MAX_ITEMS:
				items.append(i)
			if count > MAX_ITEMS:
				break
		if count > MAX_ITEMS:
			range_over = true
		max_items = maxi(max_items, mini(count, MAX_ITEMS))
		# --- fetch in reverse entry order: slices (x, priority, palette row, hflip, 8 pixel indices)
		var slice_x := PackedInt32Array()
		var slice_pri := PackedInt32Array()
		var slice_pal := PackedInt32Array()
		var slice_hf := PackedInt32Array()
		var slice_tile := PackedInt32Array()
		var slice_row := PackedInt32Array()
		var slices := 0
		var slice_count := 0   # bsnes tileCount (keeps counting past 34)
		for q in range(items.size() - 1, -1, -1):
			var i: int = items[q]
			var s: Dictionary = sprites[i]
			var w := ew[i]
			var h := eh[i]
			var tw := w >> 3
			var xx := ex[i]
			var y := (ty - ey[i]) & 255
			if _flag(s["vflip"]):
				if w == h:
					y = h - 1 - y
				elif y < w:
					y = w - 1 - y
				else:
					y = w + (w - 1) - (y - w)
			y &= 255
			var tile9 := int(s["tile"]) & 511
			var page := tile9 >> 8
			var chrx := tile9 & 15
			var chry := (((tile9 >> 4) & 15) + (y >> 3)) & 15
			var hf := _flag(s["hflip"])
			for tx in tw:
				var sx := (xx + (tx << 3)) & 511
				if xx != 256 and sx >= 256 and sx + 7 < 512:
					continue
				slice_count += 1
				if slice_count > MAX_SLICES:
					# the slice that does not fit and every later slice of this entry are lost
					for rest in range(tx, tw):
						var rx := (xx + (rest << 3)) & 511
						if xx != 256 and rx >= 256 and rx + 7 < 512:
							continue
						dropped += 1
					break
				var mx := (tw - 1 - tx) if hf else tx
				slice_x.append(sx)
				slice_pri.append(priority_table[int(s["prio"]) & 3])
				slice_pal.append(int(s["pal"]) & 7)
				slice_hf.append(1 if hf else 0)
				slice_tile.append(page * 256 + chry * 16 + ((chrx + mx) & 15))
				slice_row.append(y & 7)
				slices += 1
		if slice_count > MAX_SLICES:
			time_over = true
		max_slices = maxi(max_slices, slices)
		# --- draw: later slices override earlier ones
		var rowbase := ty * WIDTH
		for m in slices:
			var sx := slice_x[m]
			var tbase := slice_tile[m] * 64 + slice_row[m] * 8
			var hf2 := slice_hf[m] != 0
			for px in 8:
				var xs := sx + px
				xs = ((xs + 256) & 511) - 256   # 9-bit signed screen position
				if xs < 0 or xs >= WIDTH:
					continue
				var col := _tiles[tbase + (7 - px if hf2 else px)]
				if col != 0:
					idx[rowbase + xs] = slice_pal[m] * 16 + col
					pri[rowbase + xs] = slice_pri[m]
	return {"index": idx, "priority": pri, "range_over": range_over, "time_over": time_over, "max_items": max_items,
		"max_slices": max_slices, "dropped_slices": dropped}


## The priority fight for one pixel: the OBJ pixel wins when it is non-transparent and its priority value is
## strictly higher than the best background value (the background layers are written first; ties go to them).
static func fight(bg_priority: int, obj_index: int, obj_priority: int) -> bool:
	return obj_index != 0 and obj_priority > bg_priority


## Draws the plane over background planes. bg_colour: CGRAM index per pixel (0 = backdrop), bg_priority: the
## winning background priority value per pixel (0 = none). Returns CGRAM indices (OBJ palette rows live at 128..255).
static func compose(bg_colour: PackedInt32Array, bg_priority: PackedByteArray, plane: Dictionary) -> PackedInt32Array:
	var out := bg_colour.duplicate()
	var oi: PackedByteArray = plane["index"]
	var op: PackedByteArray = plane["priority"]
	for p in oi.size():
		if fight(bg_priority[p], oi[p], op[p]):
			out[p] = 128 + oi[p]
	return out


## the plane as an RG8 image (R = palette index, G = priority value) for a shader that does the fight
static func plane_image(plane: Dictionary) -> Image:
	var oi: PackedByteArray = plane["index"]
	var op: PackedByteArray = plane["priority"]
	var raw := PackedByteArray()
	raw.resize(oi.size() * 2)
	for p in oi.size():
		raw[2 * p] = oi[p]
		raw[2 * p + 1] = op[p]
	return Image.create_from_data(WIDTH, HEIGHT, false, Image.FORMAT_RG8, raw)
