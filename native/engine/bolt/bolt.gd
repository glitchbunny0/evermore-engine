## bolt.gd — the title lightning bolt, native (mission port-010).
##
## What it is. The bolt is a ring of eight pooled child objects. Each logic pass the title's event thread spawns three
## of them (a start point, a target point, a life of one pass, a palette slot) and the object pass then walks the pool
## in slot order. A child with a non-negative life draws one bolt: the segment walk. The walk steps from the start
## toward the target. Each step takes the direction of the remaining offset (a tangent-table angle, 0..255), jitters
## it with one RNG draw, quantises it to one of 32 segment records, emits the record's sprite at the current point and
## moves by the record's step. It stops when the larger remaining distance is below the stop distance.
##
## What it needs (all of it is an input, nothing is read from a memory image):
##   * the resource title_bolt.json (importer title_bolt.py): the 32 records, their sprite frames, the direction
##     function's tangent table and the constants the routine carries (stop distance, draw mask, jitter offset, record
##     quantiser, attribute mask, clip window);
##   * a draw source with `draw(carry) -> value`: the port's own RNG in play (RngDraws below), the logged draws at
##     check time. The walk passes carry 1 on every call;
##   * the spawns of the pass (the event thread's output, mission 09's director) and the camera.
##
## What it gives: the pass's sprite entries in the order the game emits them, one dictionary per entry:
##   x, y (signed screen position, x -15..255, y -15..223), tile (tile identity word), palette (0..7), priority
##   (0..3), hflip, vflip (0/1), size (1 = large; the emit path this bolt takes always sets it). The OAM tile slot
##   and name-table bit are tile-cache outputs and are not part of an entry.
##
## Not modelled (named): the tile cache's first-use load path (a tile's first emit may be dropped when the pass's
## load budget is spent; the check proves the first bolt pass drops nothing), the OAM high-table bit packing, and any
## emit form other than the one-entry alt form (the importer refuses frames of another form).
class_name NativeBolt
extends RefCounted

const NativeRng = preload("res://engine/rng.gd")

const SCHEMA := "title-bolt/1"
const POOL_SLOTS := 8
const MASK := 0xFFFF
const OAM_CAPACITY := 0x200       # bytes of the low OAM table: the emit stops when the write index reaches it

var records: Array = []           # [{frame: String, dx: int, dy: int}]
var frames: Dictionary = {}       # "BB:PPPP" -> {count, start, entries: [{flags, x, y, tile}]}
var dir_table := PackedByteArray()
var div0_byte := 0
var stop_distance := 0
var draw_mask := 0
var jitter_offset := 0
var direction_mask := 0
var attr_mask := 0
var clip_x_min := 0
var clip_x_max := 0
var clip_y_min := 0
var clip_y_max := 0

var pool: Array = []              # POOL_SLOTS entries: {} (free) or {x, y, tx, ty, life, pal}
var cursor := 0                   # the slot the next spawn takes
var cam_x := 0
var cam_y := 0
var errors: Array = []            # names of any out-of-model event (empty on a clean run)
var last_slots: Array = []        # the slots the last pass's spawns took


func _init() -> void:
	reset_pool(0)


func reset_pool(first_slot: int) -> void:
	pool = []
	for i in POOL_SLOTS:
		pool.append({})
	cursor = first_slot % POOL_SLOTS


## "" when loaded, else the reason.
func load_resource(path: String) -> String:
	var txt := FileAccess.get_file_as_string(path)
	if txt == "":
		return "resource missing: " + path
	var res = JSON.parse_string(txt)
	if typeof(res) != TYPE_DICTIONARY:
		return "resource is not a JSON object"
	return load_dictionary(res)


func load_dictionary(res: Dictionary) -> String:
	if str(res.get("schema", "")) != SCHEMA:
		return "schema is not " + SCHEMA
	for key in ["consts", "records", "frames", "direction"]:
		if not res.has(key):
			return "resource key missing: " + key
	var c: Dictionary = res.consts
	for key in ["stop_distance", "draw_mask", "jitter_offset", "direction_mask", "emit_attr_mask", "clip_x_min",
			"clip_x_max", "clip_y_min", "clip_y_max"]:
		if not c.has(key):
			return "const missing: " + key
	stop_distance = int(c.stop_distance)
	draw_mask = int(c.draw_mask)
	jitter_offset = int(c.jitter_offset)
	direction_mask = int(c.direction_mask)
	attr_mask = int(c.emit_attr_mask)
	clip_x_min = int(c.clip_x_min)
	clip_x_max = int(c.clip_x_max)
	clip_y_min = int(c.clip_y_min)
	clip_y_max = int(c.clip_y_max)
	var d: Dictionary = res.direction
	dir_table = str(d.table_hex).hex_decode()
	if dir_table.size() != int(d.table_bytes):
		return "direction table size mismatch"
	div0_byte = int(d.div0_byte)
	records = []
	for r in res.records:
		records.append({"frame": str(r.frame), "dx": int(r.dx), "dy": int(r.dy)})
	if records.size() != (direction_mask >> 3) + 1:
		return "record count does not match the quantiser"
	frames = {}
	for key in res.frames:
		var f: Dictionary = res.frames[key]
		var ents := []
		for e in f.entries:
			ents.append({"flags": int(e.flags), "x": int(e.x), "y": int(e.y), "tile": int(e.tile)})
		frames[str(key)] = {"count": int(f.count), "start": int(f.start), "entries": ents}
	for r in records:
		if not frames.has(r.frame):
			return "record frame missing: " + str(r.frame)
	return ""


#
# the direction function

static func _s16(v: int) -> int:
	v &= MASK
	return v - 0x10000 if v & 0x8000 else v


static func _s8(v: int) -> int:
	v &= 0xFF
	return v - 0x100 if v & 0x80 else v


static func _neg(v: int) -> int:
	return (-v) & MASK


## The divide unit: dividend = the low byte of `a` times 64, divisor = the low byte of `b`; divisor 0 gives 0xFFFF.
static func quotient(a: int, b: int) -> int:
	var dividend := ((((a & 0xFF) << 8) | ((a >> 8) & 0xFF)) >> 2) & 0x3FC0
	var divisor := b & 0xFF
	if divisor == 0:
		return 0xFFFF
	return dividend / divisor


func tangent(x: int) -> int:
	if x == 0xFFFF:
		return div0_byte
	if x < 0 or x >= dir_table.size():
		errors.append("tangent index %d outside the table" % x)
		return 0
	return dir_table[x]


## The direction of the offset (dx, dy), both 16-bit two's complement. Returns [angle, d12, d14]: the angle word the
## function leaves in A (16-bit; the walk keeps its low byte) and the two absolute offsets it leaves in $12/$14.
## Eight octants; a compare (`CMP`) tests bit 15 of the 16-bit difference.
func direction(dx: int, dy: int) -> Array:
	dx &= MASK
	dy &= MASK
	var d12: int
	var d14: int
	if not dx & 0x8000:
		d12 = dx
		if not dy & 0x8000:
			d14 = dy
			if (dy - d12) & 0x8000:
				return [tangent(quotient(dy, d12)), d12, d14]
			return [((~tangent(quotient(d12, d14))) & MASK) + 0x41 & MASK, d12, d14]
		d14 = _neg(dy)
		if (d14 - d12) & 0x8000:
			return [_neg(tangent(quotient(d14, d12))), d12, d14]
		return [(tangent(quotient(d12, d14)) + 0xFFC0) & MASK, d12, d14]
	d12 = _neg(dx)
	if not dy & 0x8000:
		d14 = dy
		if (d14 - d12) & 0x8000:
			return [((~tangent(quotient(d14, d12))) & MASK) + 0x81 & MASK, d12, d14]
		return [(tangent(quotient(d12, d14)) + 0x40) & MASK, d12, d14]
	d14 = _neg(dy)
	if (d14 - d12) & 0x8000:
		return [(tangent(quotient(d14, d12)) + 0xFF80) & MASK, d12, d14]
	return [((~tangent(quotient(d12, d14))) & MASK) + 0xFFC1 & MASK, d12, d14]


#
# the walk

## One walk step from (x, y) toward (tx, ty) with the draw source. Returns {"go": false} when the remaining
## distance is below the stop distance (no draw), else {"go": true, "k": record, "draw": value, "angle": ..,
## "d12": .., "d14": .., "dx": step dx, "dy": step dy}.
func walk_step(x: int, y: int, tx: int, ty: int, source) -> Dictionary:
	var off_x := (tx - x) & MASK
	var off_y := (ty - y) & MASK
	var r := direction(off_x, off_y)
	var angle: int = r[0]
	var d12: int = r[1]
	var d14: int = r[2]
	var far := d12 if d12 >= d14 else d14
	if far < stop_distance:
		return {"go": false, "angle": angle, "d12": d12, "d14": d14}
	var value: int = source.draw(1)
	var a := value & draw_mask
	var c := a & 1
	a >>= 1
	var t := a - jitter_offset - (1 - c)
	var carry_out := 1 if t >= 0 else 0
	a = (t + angle + carry_out) & MASK
	a &= direction_mask
	var k := a >> 3
	if k >= records.size():
		errors.append("record index %d outside the table" % k)
		return {"go": false, "angle": angle, "d12": d12, "d14": d14}
	var rec: Dictionary = records[k]
	return {"go": true, "k": k, "draw": value, "angle": angle, "d12": d12, "d14": d14, "dx": rec.dx, "dy": rec.dy}


## The sprite entries of one frame at base position (bx, by) with the child's attribute byte. Appends to `out`.
## Returns false when the frame leaves the model (error recorded).
func emit_frame(key: String, bx: int, by: int, attr_low: int, out: Array) -> bool:
	var f: Dictionary = frames[key]
	for e in f.entries:
		if out.size() * 4 >= OAM_CAPACITY:
			return true
		var x16: int = (_s8(e.x) + bx) & MASK
		if (x16 - clip_x_min) & 0x8000:
			continue
		if not (x16 - clip_x_max) & 0x8000:
			continue
		var y16: int = (_s8(e.y) + by) & MASK
		if (y16 - clip_y_min) & 0x8000:
			continue
		if not (y16 - clip_y_max) & 0x8000:
			continue
		var attr: int = ((int(e.flags) & attr_mask) + attr_low) & 0xFF
		out.append({
			"x": _s16(x16), "y": _s16(y16), "tile": int(e.tile),
			"palette": (attr >> 1) & 7, "priority": (attr >> 4) & 3,
			"hflip": (attr >> 6) & 1, "vflip": (attr >> 7) & 1, "size": 1,
		})
	return true


## One bolt: the routine entered with (x, y) -> (tx, ty) (screen coordinates), attribute word `attr`. Appends the
## entries to `out` and the step records to `steps`; returns the number of draws taken.
func draw_bolt(x: int, y: int, tx: int, ty: int, attr: int, source, out: Array, steps: Array) -> int:
	var cx := x & MASK
	var cy := y & MASK
	var n := 0
	while true:
		var st := walk_step(cx, cy, tx, ty, source)
		if not st.go:
			break
		n += 1
		st["x"] = cx
		st["y"] = cy
		steps.append(st)
		var rec: Dictionary = records[st.k]
		emit_frame(rec.frame, cx, cy, attr & 0xFF, out)
		cx = (cx + int(rec.dx)) & MASK
		cy = (cy + int(rec.dy)) & MASK
	return n


#
# the pool

## One child spawn (world coordinates): takes the cursor's slot and advances the cursor, overwriting that slot.
func spawn(x: int, y: int, tx: int, ty: int, life: int, pal: int) -> void:
	last_slots.append(cursor)
	pool[cursor] = {"x": x & MASK, "y": y & MASK, "tx": tx & MASK, "ty": ty & MASK, "life": life & MASK,
			"pal": pal & MASK}
	cursor = (cursor + 1) % POOL_SLOTS


## One logic pass: the spawns (in order) then the pool in slot order. Returns {entries, draws, steps, bolts}.
func run_pass(spawns: Array, source) -> Dictionary:
	last_slots = []
	for s in spawns:
		spawn(int(s.x), int(s.y), int(s.tx), int(s.ty), int(s.life), int(s.pal))
	var entries: Array = []
	var steps: Array = []
	var draws := 0
	var bolts := 0
	for slot in POOL_SLOTS:
		var o: Dictionary = pool[slot]
		if o.is_empty():
			continue
		o.life = (int(o.life) - 1) & MASK
		if int(o.life) & 0x8000:
			pool[slot] = {}
			continue
		bolts += 1
		draws += draw_bolt((int(o.x) - cam_x) & MASK, (int(o.y) - cam_y) & MASK, (int(o.tx) - cam_x) & MASK,
				(int(o.ty) - cam_y) & MASK, int(o.pal) | 0x30, source, entries, steps)
	return {"entries": entries, "draws": draws, "steps": steps, "bolts": bolts, "slots": last_slots}


## Draw source for play: the port's own RNG (rng.gd). `draw(carry)` returns the new value.
class RngDraws extends RefCounted:
	var rng = NativeRng.new()
	var taken := 0

	func draw(carry: int) -> int:
		taken += 1
		return rng.step(carry)
