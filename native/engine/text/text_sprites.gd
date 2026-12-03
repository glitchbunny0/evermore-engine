## text_sprites.gd — the title's text sprites, native (mission port-011).
##
## What it is. The two text lines of the title (the block of lines from f1802 and the press-start line from f2040)
## are not drawn by the landed sprite layer (it draws a given list) nor by the bolt's one-entry emit. They are the
## per-frame sprite REQUEST of the title object $3E73, written by the object walk's request handler (8F:C65A) into a
## record (position, attribute word, priority key, a 24-bit sprite frame pointer), and expanded by the engine's
## multi-entry builder (the request consumer 80:96BA calling the emit's second entry 80:903F) into the OAM shadow:
## one sprite frame = many entries, each a 5-byte record (flags, dx, dy, tile id), placed through the sprite-tile
## cache (16x16 and 8x8 slots), with a whole-frame on-screen precheck and per-entry clipping in the signed-coordinates
## loop. The frame pointer advances along the object's script chain (the [28 w] units from the text gate's pointer record) when the director's
## gate events open the chain; the object's world position comes from the director's position calls.
##
## Inputs (nothing is read from a memory image or the ROM at run time):
##   * the resource title_text.json (importer title_text.py): the cache tables, the emit constants, the frame chain;
##   * the seed (the check job): the object's fields at the window start (created at f1635, before this window),
##     the camera, the tile-cache states and the load budget — asserted equal in every draw;
##   * the director's events (port-009's native VM): object_position_call, object_gate_pass, thread_spawn.
##
## What it gives: sprite_entries() — the entries this path contributes to the OAM shadow, in the order the game
## stores them (slot order), each {x, y, tile, pal, prio, hflip, vflip, large} in the shape of obj_layer.md —
## and tile_loads() — the OBJ tile loads this pass requested (the kind, the tile id, the cache slot, the VRAM word).
##
## Not modelled (named): the NMI's ship timing (the staged loads ship at the next frame's DMA unless the palette
## layer holds it — mission 13); the one mid-pass frame of the opening emit (the oracle's emit is interrupted by the
## frame end and finishes one frame later — the check names it from the store witnesses); the pass duration itself.
class_name NativeTextSprites
extends RefCounted

const SCHEMA := "title-text/1"
const SHADOW_SIZE := 0x220          # the low table (0x200) + the high table (0x20)
const HI_AT := 0x200
const HIDDEN_Y := 0xE0

# the resource
var slot_vram_word: Array = []      # 16x16 slot -> VRAM word
var slot_nbit: Array = []           # 16x16 slot -> OAM name bit
var slot_tile_no: Array = []        # 16x16 slot -> OAM tile byte
var chain: Array = []               # the script chain's frame addresses (strings), in order
var frames: Dictionary = {}         # "PPPP" -> {count, start, precheck[4], entries: [{flags, dx, dy, tile}]}
var consts: Dictionary = {}
var attr_mask := 0                  # the emit's mask cell dp $07: the one-entry emit's store (80:9034) with the
#                                     multi-entry emit's TRB bit (80:9041) cleared; set from the imported sites

# the seed
var obj := {"frame": "0000", "x": 0, "y": 0, "T": 0, "w": 0, "f18": 0, "depth": 0, "f10": 0, "f12": 0}
var cam := [0, 0]
var cell_241f := 0
var cell_23c1 := 0
var cell_23c5 := 0
var budget_refill := 0              # the shared per-pass budget refill ($D8): the pass init's site 80:8FE5 (imported)

# the object's chain phase
var running := false
var park_pending := false
var gate_set := false               # a state-0 gate ran its unit inside this pass already
var chain_idx := 0

# the request list of the pass (records in key order)
var records: Array = []

# the shadow model
var shadow := PackedByteArray()
var d3 := 0                          # the store cursor
var prev_end := 0                    # $143A: the previous frame's final cursor
var hi_byte := 0x1FF                 # $D5
var hi_bits := 0x40                  # $D7

# the tile caches (16x16: slots 0..0x5F, sentinels 0x60/0x61; 8x8: slots 0..0x7F, sentinels 0x80/0x81)
var c16_loaded: Array = []           # slot -> tile id (0 = none)
var c16_next: Array = []             # $AB7C
var c16_prev: Array = []             # $ABDE
var c16_head := 0                    # $ABDD
var c16_cursor := 0                  # $ABDC
var c8_loaded: Array = []            # slot -> tile id ($95AE, words)
var c8_next: Array = []              # $96AE
var c8_prev: Array = []              # $9730
var c8_head := 0                     # $972F
var c8_cursor := 0                   # $972E
var budget := 0                      # $D8

# the outputs of the pass
var loads: Array = []                # [[kind, tile, slot, vram word], ...]
var errors: Array = []


func _init() -> void:
	shadow.resize(SHADOW_SIZE)


func load_resource(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		errors.append("resource %s unreadable" % path)
		return
	var res = JSON.parse_string(f.get_as_text())
	if res == null or typeof(res) != TYPE_DICTIONARY or String(res.get("schema", "")) != SCHEMA:
		errors.append("resource %s is not %s" % [path, SCHEMA])
		return
	consts = {}
	var raw_consts = res.get("consts", {})
	for k in raw_consts:
		consts[k] = int(raw_consts[k])   # JSON numbers parse as float; the emit math is integer
	attr_mask = int(consts.get("emit_attr_mask_bolt", 0)) & ~int(consts.get("emit_alt_flag", 0)) & 0xFF
	budget_refill = int(consts.get("budget_refill", 0))
	slot_vram_word = _ints(res["tables"]["slot_vram_word"])
	slot_nbit = _ints(res["tables"]["slot_nbit"])
	slot_tile_no = _ints(res["tables"]["slot_tile_no"])
	chain = []
	for u in res["script"]["units"]:
		chain.append(String(u["frame_addr"]))
	frames = {}
	for key in res["frames"]:
		var fr = res["frames"][key]
		var ents = []
		for e in fr["entries"]:
			ents.append({"flags": int(e["flags"]), "dx": int(e["dx"]), "dy": int(e["dy"]), "tile": int(e["tile"])})
		frames[key] = {"count": int(fr["count"]), "start": int(fr["start"]),
					   "precheck": _ints(fr["precheck"]), "entries": ents}


func load_seed(seed: Dictionary) -> void:
	var o = seed.get("obj", {})
	for k in o:
		if k == "frame":
			obj[k] = String(o[k])
		else:
			obj[k] = int(o[k])
	cam = _ints(seed.get("cam", [0, 0]))
	cell_241f = int(seed.get("cell_241f", 0))
	cell_23c1 = int(seed.get("cell_23c1", 0))
	cell_23c5 = int(seed.get("cell_23c5", 0))
	budget_refill = int(seed.get("budget_refill", budget_refill))
	budget = budget_refill
	var c16 = seed.get("cache16", {})
	c16_loaded = _words_to_ids(c16.get("loaded", []))
	c16_next = _ints(c16.get("next", []))
	c16_prev = _ints(c16.get("prev", []))
	c16_head = int(c16.get("head", 0))
	c16_cursor = int(c16.get("cursor", 0))
	var c8 = seed.get("cache8", {})
	c8_loaded = _words_to_ids(c8.get("loaded", []))
	c8_next = _ints(c8.get("next", []))
	c8_prev = _ints(c8.get("prev", []))
	c8_head = int(c8.get("head", 0))
	c8_cursor = int(c8.get("cursor", 0))
	# the shadow at the window start: every slot hidden (the fade cleared the landed layer at f1755);
	# the tail hide below keeps every slot this path never writes hidden
	var fill0 := int(consts.get("hide_fill", 0xE0))
	for i in range(0x80):
		shadow[4 * i + 1] = fill0
	prev_end = 0


static func _ints(arr) -> Array:
	var out := []
	if arr != null:
		for v in arr:
			out.append(int(v))
	return out


static func _words_to_ids(words) -> Array:
	"""the oracle dumps the loaded maps as words (0 = none); tile ids above 0x8000 are kept as-is."""
	var out := []
	if words != null:
		for v in words:
			out.append(int(v) & 0xFFFF)
	return out


func on_event(name: String, args) -> void:
	match name:
		"object_position_call", "object_position_set":
			if len(args) >= 3 and int(args[0]) == 0x3E73:
				obj.x = int(args[1]) & 0xFFFF
				obj.y = int(args[2]) & 0xFFFF
		"object_gate_pass":
			if len(args) >= 2 and int(args[0]) == 0x3E73:
				var sel := int(args[1]) & 0xFF
				if sel == 0:
					chain_idx = 0
					running = true
					gate_set = true
					obj.w = int(consts.get("gate_w", 0x0A))   # the gate ops set obj+$0C (witnessed 0x0A)
					if chain.size() > 0:
						obj.frame = chain[0]
						chain_idx = 1
				elif sel == 8:
					running = true
				elif sel == 6:
					park_pending = true
		"thread_spawn":
			pass                                  # the f1799 spawn opens no sprite path of this object
		_:
			errors.append("event %s outside the model" % name)


func run_pass() -> void:
	# the per-pass init (the main loop's 80:9011): the store cursor and the high-table walk restart; the load
	# budget refills (a shared cell; the text path's own misses never exhaust it in the window)
	d3 = 0
	hi_byte = int(consts.get("hi_cursor_init", 0x1FF)) & 0xFFFF
	hi_bits = int(consts.get("hi_bits_init", 0x40)) & 0xFF
	budget = budget_refill
	loads = []
	records = []
	# the object script's unit (one [28 w] per pass while the script runs; a state-0 gate's unit ran in its gate)
	if running and not gate_set and chain_idx < chain.size():
		obj.frame = chain[chain_idx]
		chain_idx += 1
	gate_set = false
	if chain_idx >= chain.size():
		running = false
	var rec := _request()
	if not rec.is_empty():
		records.append(rec)
	for r in records:
		_emit_frame(r)
	if park_pending:
		running = false
		park_pending = false
	_pass_end()


# ---------- the request (the allocator 8F:C708 and the writer 8F:C65A) ----------

func _gate_flags() -> bool:
	"""the allocator's first gate: flags bit 0x400 with the global $23C1."""
	if (obj.f10 & 0x0400) != 0 and cell_23c1 != 0:
		return false                                   # the paused path still computes, with the forced base
	return true


func _attr_base(t: int) -> int:
	"""the allocator's attribute base from the object's type word."""
	if (t ^ 0x0800) & 0x0F00 == 0:
		return -1                                      # no request ($08 path: the priority cell is zeroed)
	var bits := t & 0x0030
	var own : int = obj.f18 & 0x0030
	if own < bits:
		return int(consts["attr_base_cc30"])
	if own == bits and (t & 0x1000) != 0:
		return int(consts["attr_base_cc30"])
	if own == bits:
		if (t ^ 0x0400) & 0x0F00 == 0:
			return int(consts["attr_base_fc20"])
		return int(consts["attr_base_cc20a"])
	return int(consts["attr_base_cc20a"])


func _request() -> Dictionary:
	"""one object's sprite request, or {} when the game writes none (the empty-pointer, hidden and
	out-of-range paths of 8F:C65A/C708)."""
	if obj.frame == "0000":
		return {}
	if (obj.f12 & 0x8000) != 0:
		return {}
	var t : int = obj.T & 0xFFFF
	var base := _attr_base(t)
	if base < 0:
		return {}
	var attr : int = base | (obj.w if obj.w != 0 else 0x0200)
	var x : int = (obj.x - cam[0]) & 0xFFFF
	var y : int = (obj.y - cam[1]) & 0xFFFF
	if (obj.f18 & 0x0030) == 0 and cell_241f == 2:
		x = (obj.x - 0x010E) & 0xFFFF
		y = (obj.y - 0x0110 + 1) & 0xFFFF
	var sort : int = (((obj.f18 & 0x0030) ^ 0x0030) << 1) & 0xFFFF
	sort = (sort + consts.get("prio_add_head", 0x40)) & 0xFFFF
	sort = (sort + y) & 0xFFFF
	if (sort & 0xFE00) != 0:
		return {}                                      # out of range: no record, no request
	var prio : int = (sort + consts.get("prio_add_self", 0x80)) & 0xFFFF
	var ry : int = y
	if obj.depth != 0 and (obj.depth & 0x8000) == 0:
		if obj.depth >= cell_23c5:
			attr = (attr & 0xCFFF) | 0x0030
		var depth : int = (((obj.depth >> 4) - 1) ^ 0xFFFF) & 0xFFFF
		ry = (y + depth) & 0xFFFF
	var frame_ptr: String = String(obj.frame)
	var prio_out : int = prio
	if int(obj.get("alt", 0)) != 0:
		frame_ptr = "%04X" % int(obj.alt)                    # the writer's first form: the alternate pointer
		prio_out = (prio - consts.get("req_prio_sub", 0x0A)) & 0xFFFF
	return {"x": x, "y": ry, "attr": attr & 0xFFFF, "prio": prio_out, "frame": frame_ptr}


# ---------- the emit (80:903F: the precheck, the two entry loops, the cache, the stores) ----------

func _sext(b: int) -> int:
	return b - 256 if (b & 0x80) != 0 else b


func _emit_frame(rec: Dictionary) -> void:
	"""the whole-frame precheck (80:9057..90EE): the frame's bytes 2..5 are the signed x/y origin and
	the unsigned x/y extent of the whole frame; a frame whose box lies off right/below or above/left of
	the screen emits nothing; a frame fully inside takes the unsigned loop B; anything else loop A."""
	var fr = frames.get(rec.frame)
	if fr == null:
		errors.append("frame %s not in the resource" % rec.frame)
		return
	var count: int = fr.count
	if count < 3:
		_loop_a(rec, fr)
		return
	var pre: Array = fr.precheck
	var x0 : int = (rec.x + _sext(pre[0])) & 0xFFFF
	var x_fits: bool
	if x0 < 0x0100:
		x_fits = ((x0 + pre[2]) & 0xFFFF) < 0x0100
	elif x0 < 0x8000:
		return                                          # off the right edge
	else:
		if ((x0 + pre[2]) & 0xFFFF) >= 0x8000:
			return                                      # the whole box left of the screen
		x_fits = false
	var y0 : int = (rec.y + _sext(pre[1])) & 0xFFFF
	if y0 < 0x8000 and y0 >= 0x00E0:
		return                                          # off the bottom edge
	if y0 >= 0x8000:
		if ((y0 + pre[3]) & 0xFFFF) >= 0x8000:
			return                                      # the whole box above the screen
		_loop_a(rec, fr)
		return
	if x_fits and ((y0 + pre[3]) & 0xFFFF) < 0x00E0:
		_loop_b(rec, fr)
	else:
		_loop_a(rec, fr)


func _bounds_a(x: int, y: int) -> bool:
	"""loop A's on-screen bounds: x in [-7, 255] (the 8x8 margins) — the caller widens for 16x16 entries."""
	if x >= 0x8000 and x < 0xFFF9:
		return false
	if x < 0x8000 and x >= 0x0100:
		return false
	if y >= 0x8000 and y < 0xFFF9:
		return false
	if y < 0x8000 and y >= 0x00E0:
		return false
	return true


func _loop_a(rec: Dictionary, fr) -> void:
	var ents: Array = fr.entries
	for e in ents:
		var x : int = (rec.x + _sext(e.dx)) & 0xFFFF
		var y : int = (rec.y + _sext(e.dy)) & 0xFFFF
		var lo : int = 0xFFF1 if (e.flags & 1) != 0 else 0xFFF9
		var hi_x := 0x0100
		var hi_y := 0x00E0
		if x >= 0x8000 and x < lo:
			continue
		if x < 0x8000 and x >= hi_x:
			continue
		if y >= 0x8000 and y < lo:
			continue
		if y < 0x8000 and y >= hi_y:
			continue
		if (e.flags & 1) != 0:
			_place_16(rec, e, x, y, true)
		else:
			_place_8(rec, e, x, y, true)


func _loop_b(rec: Dictionary, fr) -> void:
	var ents: Array = fr.entries
	for e in ents:
		var x : int = (rec.x + e.dx) & 0xFF
		var y : int = (rec.y + e.dy) & 0xFF
		if (e.flags & 1) != 0:
			_place_16(rec, e, x, y, false)
		else:
			_place_8(rec, e, x, y, false)


# ---------- the tile caches (the hit reshuffle and the load-allocation paths) ----------

func _hit_16(slot: int) -> bool:
	if slot < 0 or slot >= 0x60:
		return false
	var nxt : int = c16_next[slot]
	var prv : int = c16_prev[slot]
	c16_prev[nxt] = prv
	c16_next[prv] = nxt
	var head := c16_head
	c16_prev[head] = slot
	c16_next[slot] = head
	c16_head = slot
	c16_prev[slot] = 0x61
	return true


func _alloc_16(tile: int) -> int:
	"""pop the cursor slot, insert it at the head, stage the load; -1 when nothing can load."""
	var slot := c16_cursor
	if slot == 0x60:
		return -1
	if budget < 7:
		return -1
	budget -= 7
	c16_cursor = c16_next[slot]
	c16_prev[c16_cursor] = 0x60
	c16_next[slot] = c16_head
	c16_prev[c16_head] = slot
	c16_head = slot
	c16_prev[slot] = 0x61
	c16_loaded[slot] = tile
	loads.append(["16x16", tile, slot, slot_vram_word[slot]])
	return slot


func _hit_8(slot: int) -> bool:
	if slot < 0 or slot >= 0x80:
		return false
	var nxt : int = c8_next[slot]
	var prv : int = c8_prev[slot]
	c8_prev[nxt] = prv
	c8_next[prv] = nxt
	var head := c8_head
	c8_prev[head] = slot
	c8_next[slot] = head
	c8_head = slot
	c8_prev[slot] = 0x81
	return true


func _alloc_8(tile: int) -> int:
	var slot := c8_cursor
	if slot == 0x80:
		return -1
	if budget < 3:
		return -1
	budget -= 3
	c8_cursor = c8_next[slot]
	c8_prev[c8_cursor] = 0x80
	c8_next[slot] = c8_head
	c8_prev[c8_head] = slot
	c8_head = slot
	c8_prev[slot] = 0x81
	c8_loaded[slot] = tile
	loads.append(["8x8", tile, slot, 0x6000 + 16 * slot])
	return slot


func _slot_of_16(tile: int) -> int:
	for s in range(0x60):
		if c16_loaded[s] == tile:
			return s
	return -1


func _slot_of_8(tile: int) -> int:
	for s in range(0x80):
		if c8_loaded[s] == tile:
			return s
	return -1


# ---------- the stores into the shadow ----------

func _place_16(rec: Dictionary, e: Dictionary, x: int, y: int, clipped: bool) -> void:
	var slot : int = _slot_of_16(e.tile)
	if slot < 0:
		slot = _alloc_16(e.tile)
		if slot < 0:
			return
	else:
		_hit_16(slot)
	var attr : int = (((e.flags & attr_mask) & 0xFF) + (rec.attr & 0xFF)) & 0xFF
	attr = attr | slot_nbit[slot]
	var tile : int = slot_tile_no[slot]
	_store(x, y, tile, attr, true, clipped)


func _place_8(rec: Dictionary, e: Dictionary, x: int, y: int, clipped: bool) -> void:
	var slot : int = _slot_of_8(e.tile)
	if slot < 0:
		slot = _alloc_8(e.tile)
		if slot < 0:
			return
	else:
		_hit_8(slot)
	var attr : int = (((e.flags & attr_mask) & 0xFF) + (rec.attr & 0xFF)) & 0xFF
	_store(x, y, slot, attr, false, clipped)


func _store(x: int, y: int, tile: int, attr: int, large: bool, clipped: bool) -> void:
	if d3 + 4 > HI_AT:
		return                                          # the low table is full
	var at := d3
	shadow[at] = x & 0xFF
	shadow[at + 1] = y & 0xFF
	shadow[at + 2] = tile & 0xFF
	shadow[at + 3] = attr & 0xFF
	d3 = at + 4
	# the high table (the $D5/$D7 walk of the four store tails): two bits per entry — bit 0 of the pair is
	# x bit 8 (only the signed loop keeps it), bit 1 is the 16x16 size bit; four entries per byte.
	var xneg := clipped and (x & 0x100) != 0
	var a := (hi_bits << 1) & 0xFF
	if (a & 0x80) != 0:
		hi_byte += 1
		hi_bits = 0x01
		var bits := 0
		if large:
			bits = 0x02
		if xneg:
			bits |= 0x01
		if hi_byte < SHADOW_SIZE:
			shadow[hi_byte] = bits
	else:
		hi_bits = (a << 1) & 0xFF                      # the pair bit of this entry
		if not large:
			if xneg and hi_byte < SHADOW_SIZE:
				shadow[hi_byte] = shadow[hi_byte] | hi_bits
		else:
			var b := (hi_bits << 1) & 0xFF             # the size bit of this entry
			if xneg:
				b |= hi_bits
			if hi_byte < SHADOW_SIZE:
				shadow[hi_byte] = shadow[hi_byte] | b


func _pass_end() -> void:
	"""the tail hide (80:8FF3, also called from the VM's fade/gate context at f2039/f2041): every entry
	between the pass's final cursor and the previous pass's extent is filled with the hiding byte —
	the oracle shadow after the f2039 clear holds (E0,E0,E0,E0) in each dropped slot (16-bit stores)."""
	var fill := int(consts.get("hide_fill", 0xE0))
	var off := prev_end - 4
	while off >= d3:
		shadow[off] = fill
		shadow[off + 1] = fill
		shadow[off + 2] = fill
		shadow[off + 3] = fill
		off -= 4
	prev_end = d3


func _frame_end() -> void:
	_pass_end()


# ---------- the outputs ----------

func sprite_entries() -> Array:
	"""the entries this path contributes, in the game's store order (slot order), obj_layer.md's shape."""
	var out := []
	for i in range(0x80):
		var at := 4 * i
		var y := shadow[at + 1]
		if y >= HIDDEN_Y:
			continue
		var hi := (shadow[HI_AT + (i >> 2)] >> (2 * (i & 3))) & 3 if HI_AT + (i >> 2) < SHADOW_SIZE else 0
		var xl := shadow[at]
		var x := xl - 256 if (hi & 1) != 0 else xl
		var attr := shadow[at + 3]
		out.append({"x": x, "y": y, "tile": shadow[at + 2] | ((attr & 1) << 8), "pal": (attr >> 1) & 7,
					"prio": (attr >> 4) & 3, "hflip": (attr >> 6) & 1, "vflip": (attr >> 7) & 1,
					"large": hi >> 1})
	return out


func tile_loads() -> Array:
	return loads


func shadow_hex() -> String:
	return shadow.hex_encode()
