## title_objects.gd — the title's object sprites, native from the objects' creation (missions port-018, port-028).
##
## Every OAM entry of the title window f1636..f2070 comes from one of two emit paths of the engine, sharing one
## OAM shadow, one 16x16 tile cache, one 8x8 tile cache and one load budget per pass:
##   * the bolt's one-entry emit (80:9032): the landed bolt (engine/bolt/bolt.gd) walks its child pool in the object
##     runner; its spawn records come from the VM's object_spawn events (start point a2/a3, target a5/a6, life a7;
##     the palette slot and ring slot from the landed allocator law of engine/title_state/bolt_state.gd);
##   * the request/emit path of the type-32 objects (object_table_call/object_created): the object script's unit
##     chain sets the frame pointer, the request writer (8F:C65A) builds one record per object per pass, the
##     consumer (80:96BA) emits the records in key order through the multi-entry emit (80:903F) — the law of the
##     landed text engine (engine/text/text_sprites.gd), ported here for every object.
## Per pass, in the game's store order: the pass init (store cursor 0, high-table walk reset, budget refill), the
## bolt's entries, the consumer's entries, the E0 tail fill down to the previous pass's extent. The NMI of the next
## pass start ships the shadow (80:8309, 544 bytes to OAM) and the staged tile loads (80:8261) together; the PPU
## renders frame f with the last shadow shipped at a pass start below f, and the loads shipped there.
##
## Interface (decided by the lead):
##   load_resources(gen_dir) -> bool
##   on_event(frame, name, args)              the VM's events, in emit order (before that frame's on_frame)
##   on_frame(frame, vm_pass, obj_pass, draw)  once per frame; draw.call(site, carry) -> the tape's next draw
##   oam_entries(frame) -> Array              128 dictionaries {x, y, tile, pal, prio, hflip, vflip, large}
##   char_writes(frame) -> Array              [[atlas tile, PackedByteArray(64)], ...] shipped before frame renders
## Nothing is read from a memory image or the ROM at run time.
class_name TitleObjects
extends RefCounted

const NativeBolt = preload("res://engine/bolt/bolt.gd")
const BoltState = preload("res://engine/title_state/bolt_state.gd")
const ObjectRunner = preload("res://engine/objects/object_runner.gd")
const Audit = preload("res://poweron/audit.gd")

const SCHEMA := "title-objects/1"
const BOLT_SITE := 0x91CAB3
const SHADOW_SIZE := 0x220
const HI_AT := 0x200
# Sprite palette request remains the landed native allocation, outside the slot VM.
const GATE_W := 0x0A                    # landed title palette allocation, called by op 4B
const LINK := 0x5E                      # the pool record's list link (checked against the imported boot site)

var res := {}
var bolt_res := {}
var errors: Array = []
var bolt                                 # NativeBolt
var bstate                               # TitleBoltState (the allocator law)
var cam := [0, 0]

var runner = ObjectRunner.new()
# objects: handle -> position, alive bit and original-layout script slot.
var objects := {}
var order: Array = []                    # the walk order (newest first)
var _pending_type := -1
var _pending_xy := [0, 0]
var _spawns: Array = []                  # this frame's object_spawn events
var _pal_slots := {}
var _ring := 0
var _ring_init := false
var _bolt_init := false
# the creation path's state (original layout): the pool records by handle, the engine cells it writes
var pool := {}                           # handle -> Slot (every record of the scene's pool, free or in use)
var cells := {}                          # word cells of bank $7E the creation path reads and writes
var creations: Array = []                # one row per creation: {f, h, image, cells}
var cmap := {}                           # the map the position set reads (14-title-cells: state0 + table)
var attr_mask := 0                       # the emit's mask cell dp $07 at the multi-entry emit

# the shadow and the caches
var shadow := PackedByteArray()
var d3 := 0
var prev_end := 0
var hi_byte := 0x1FF
var hi_bits := 0x40
var budget := 0
var c16_loaded: Array = []
var c16_next: Array = []
var c16_prev: Array = []
var c16_head := 0x61
var c16_cursor := 0
var c8_loaded: Array = []
var c8_next: Array = []
var c8_prev: Array = []
var c8_head := 0x81
var c8_cursor := 0
var loads: Array = []                    # this pass's staged loads [kind, tile, slot, vram word]

# the ships: frame label -> {oam: PackedByteArray, loads: Array}
var ships := {}
var ship_frames: Array = []
var pass_open := false
var diag := {"passes": 0, "per_pass": [], "creations": creations}


func _init() -> void:
	shadow.resize(SHADOW_SIZE)
	for i in SHADOW_SIZE:
		shadow[i] = 0xE0             # the all-E0 shadow of the pre-title fill (README: initial state)
	c16_loaded.resize(0x60)
	c16_loaded.fill(-1)
	c16_next.resize(0x62)
	c16_prev.resize(0x62)
	for i in 0x60:
		c16_next[i] = i + 1
		c16_prev[i] = i - 1 if i > 0 else 0x60
	c8_loaded.resize(0x80)
	c8_loaded.fill(-1)
	c8_next.resize(0x82)
	c8_prev.resize(0x82)
	for i in 0x80:
		c8_next[i] = i + 1
		c8_prev[i] = i - 1 if i > 0 else 0x80


static func _ints(a) -> Array:
	var out := []
	if a != null:
		for v in a:
			out.append(int(v))
	return out


## Every gen-root read of this engine goes through the open audit (poweron/audit.gd, Audit.log_open)
## with a purpose string — the port-025 choice: this file logs its own reads (its _read_json and the
## two load_resource call sites; bolt.gd/bolt_state.gd open those files themselves, and the call-site
## log is the established pattern 30-title.gd uses for the cells and palette engines). This retires
## port-023's compatibility exception in 30-title.gd: engine/objects is inside the port-025 fence.


func _read_json(path: String, purpose: String):
	Audit.log_open(path, purpose)
	if not FileAccess.file_exists(path):
		errors.append("resource %s missing" % path)
		return null
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(d) != TYPE_DICTIONARY:
		errors.append("resource %s unreadable" % path)
		return null
	return d


func load_resources(gen_dir: String) -> bool:
	var r = _read_json(gen_dir.path_join("18-objects/title_objects/title_objects.json"),
		"title objects resource (native import, json)")
	if r == null or str(r.get("schema", "")) != SCHEMA:
		errors.append("title_objects.json is not %s" % SCHEMA)
		return false
	res = {"consts": {}, "frames": {}, "chars16": {}, "chars8": {}}
	for k in r.consts:
		res.consts[k] = int(r.consts[k])
	res["slot_vram_word"] = _ints(r.tables.slot_vram_word)
	res["slot_nbit"] = _ints(r.tables.slot_nbit)
	res["slot_tile_no"] = _ints(r.tables.slot_tile_no)
	res["obj_base"] = int(r.obj_base_word)
	for key in r.frames:
		var fr = r.frames[key]
		var ents := []
		for e in fr.entries:
			ents.append({"flags": int(e.flags), "dx": int(e.dx), "dy": int(e.dy), "tile": int(e.tile)})
		res.frames[key] = {"count": int(fr.count), "precheck": _ints(fr.precheck), "entries": ents}
	if not runner.load_resource(r.get("object_scripts", {})):
		errors.append_array(runner.errors)
		return false
	runner.palette_request = func(_key): return GATE_W
	for t in r.chars16:
		var cs := []
		for c in r.chars16[t]:
			cs.append(PackedByteArray(_ints(c)))
		res.chars16[int(t)] = cs
	for t in r.chars8:
		res.chars8[int(t)] = PackedByteArray(_ints(r.chars8[t][0]))
	bolt = NativeBolt.new()
	var bolt_path := gen_dir.path_join("10-bolt/title_bolt/title_bolt.json")
	Audit.log_open(bolt_path, "title bolt resource (native import, json)")
	var why: String = bolt.load_resource(bolt_path)
	if why != "":
		errors.append("bolt resource: " + why)
		return false
	bstate = BoltState.new()
	var state_path := gen_dir.path_join("15-title-state/title_state.json")
	Audit.log_open(state_path, "title bolt-state resource (native import, json)")
	why = bstate.load_resource(state_path)
	if why != "":
		errors.append("title_state resource: " + why)
		return false
	if not r.has("creation"):
		errors.append("title_objects.json carries no creation section")
		return false
	res["creation"] = r.creation
	# the emit's mask cell: the one-entry emit stores it (80:9034), the multi-entry emit clears its low bit (80:9041)
	attr_mask = int(res.consts.emit_attr_mask_bolt) & ~int(res.consts.emit_alt_flag) & 0xFF
	var cr = _read_json(gen_dir.path_join("30-title/title_cells/title_cells.json"),
		"objects creation: the map the position set reads (native import, json)")
	if cr == null:
		return false
	cmap = {"state0": _ints(cr.state0_words), "table": PackedByteArray(),
			"table_base": int(cr.constants.table_base.value) if typeof(cr.constants.table_base) == TYPE_DICTIONARY
					else int(cr.constants.table_base),
			"stride": _cval(cr.constants.stride), "w": _cval(cr.constants.grid_w), "h": _cval(cr.constants.grid_h)}
	cmap.table = str(cr.table_bytes).hex_decode()
	_boot_pool()
	var tl = _read_json(gen_dir.path_join("20-intro/intro_timeline/intro_timeline.json"),
		"objects camera endpoint: intro timeline constants (native import, json)")
	if tl == null:
		return false
	cam = [int(tl.constants.x_end.value), int(tl.constants.y_end.value)]
	bolt.cam_x = cam[0]
	bolt.cam_y = cam[1]
	return true


static func _cval(v) -> int:
	return int(v.value) if typeof(v) == TYPE_DICTIONARY else int(v)


# ------------------------------------------------------------------ the creation path (op BA, 8C:E0DA)
## Word access over the original layout: a pool record's image, or a named engine cell.
func _rec_of(addr: int) -> int:
	var c: Dictionary = res.creation.sites
	var base := int(c.boot_free_head)
	var stride := int(c.boot_stride)
	if addr < base:
		return -1
	var h := base + ((addr - base) / stride) * stride
	return h if pool.has(h) else -1


func _rw(addr: int) -> int:
	var h := _rec_of(addr)
	if h >= 0:
		return pool[h].rw(addr - h)
	return int(cells.get(addr, 0))


func _ww(addr: int, value: int) -> void:
	var h := _rec_of(addr)
	if h >= 0:
		pool[h].ww(addr - h, value & 0xFFFF)
	else:
		cells[addr] = value & 0xFFFF


## The title scene's object boot (8F:B1DA): the counters, the two list heads, the pool's free list in record
## order (each record's link to the next, flags cleared). The position-override cells hold their empty value.
func _boot_pool() -> void:
	var c: Dictionary = res.creation.sites
	if int(c.boot_link) != LINK:
		errors.append("pool link offset %X is not the transcribed link field" % int(c.boot_link))
	cells = {}
	pool = {}
	_ww(int(c.boot_count_cell_a), int(c.boot_counters))
	_ww(int(c.boot_count_cell_b), int(c.boot_counters))
	_ww(int(c.boot_count_zero), 0)
	_ww(int(c.boot_used_cell), int(c.boot_used_head))
	_ww(int(c.boot_new_clear), 0)
	_ww(int(c.boot_free_cell), int(c.boot_free_head))
	var stride := int(c.boot_stride)
	for i in int(c.boot_count):
		var h := int(c.boot_free_head) + i * stride
		pool[h] = ObjectRunner.Slot.new()
	for i in int(c.boot_count):
		var h := int(c.boot_free_head) + i * stride
		_ww(h + LINK, h + stride)
		_ww(h + 0x10, 0)
	_ww(int(c.pos_cell_x), int(c.pos_none))
	_ww(int(c.pos_cell_y), int(c.pos_none))


## The map word the position set reads (bank $7F: the cell state words, then the cell table).
func _map_word(addr: int) -> int:
	var st: Array = cmap.state0
	if addr + 1 < 2 * st.size():
		if (addr & 1) != 0:
			errors.append("map read at odd state offset %X" % addr)
			return 0
		return int(st[addr / 2])
	var o: int = addr - int(cmap.table_base)
	var t: PackedByteArray = cmap.table
	if o < 0 or o + 1 >= t.size():
		errors.append("map read at %X outside the imported map" % addr)
		return 0
	return t[o] | (t[o + 1] << 8)


## 8C:E0DA (op BA) -> 8F:B045: allocate (8F:B26F), init (8F:B055), position set (8F:C279), activate
## (8F:C3A4/C443, list move 8F:B24C, pointer writer 90:817B), palette init (90:CD19); 8C:E129 stores the handle.
## Arms the title never takes are named stops. Returns the new record's handle (-1 on a stop).
func create(frame: int, typ: int, x: int, y: int) -> int:
	var cr: Dictionary = res.creation
	var c: Dictionary = cr.sites
	var dv: Dictionary = cr.def.fields
	if typ != int(cr.type):
		errors.append("creation of type %d: only the title type %d is imported" % [typ, int(cr.type)])
		return -1
	# 8F:B26F: pop the free list, push onto the new-objects list, flags
	var h := _rw(int(c.boot_free_cell))
	if h == 0 or not pool.has(h):
		errors.append("creation at f%d: the pool's free list is empty" % frame)
		return -1
	var slot = pool[h]
	_ww(int(c.boot_free_cell), slot.rw(LINK))
	slot.ww(LINK, _rw(int(c.alloc_new_cell)))
	_ww(int(c.alloc_new_cell), h)
	slot.ww(0x10, int(c.alloc_flags))
	# 8F:B055: counters, the map lookup's layer bits (90:981A, 8F:A8EC), the definition record's fields
	_ww(int(c.count_a), _rw(int(c.count_a)) + 1)
	_ww(int(c.count_b), _rw(int(c.count_b)) + 1)
	var col := (x >> 4) & 0xFF
	var rowhi := (y << 4) & int(c.map_row_shift)
	if col >= int(cmap.w) or (rowhi >> 8) >= int(cmap.h):
		errors.append("creation at f%d: position %d,%d outside the map (an arm outside the title)" % [frame, x, y])
		return -1
	var idx2 := 2 * (col + (rowhi >> 8) * int(cmap.stride))
	var word := _map_word(_map_word(idx2) + (int(c.map_attr) & 0xFFFF))
	if (word & int(c.layer_alt_bit)) != 0:
		errors.append("creation at f%d: the map's alternate-layer arm 8F:A8D5 is outside the title" % frame)
		return -1
	var dp44 := word & int(c.layer_mask)
	slot.ww(int(c.def_ptr_field), int(cr.def.record_word))
	slot.ww(0x10, slot.rw(0x10) | int(dv.def_flags))          # dp $08 is 0 on op BA's first form
	slot.ww(0x22, int(c.init_f22))
	for o in cr.runs.ffff_fields:
		slot.ww(int(o), int(c.init_ffff))
	for o in cr.runs.zero_fields:
		slot.ww(int(o), 0)
	_ww(int(c.zero_cell_a), 0)
	_ww(int(c.zero_cell_b), 0)
	slot.ww(0x2E, int(c.init_f2e))
	slot.ww(0x24, _rw(int(c.init_f24_cell)))
	_ww(int(c.init_f24_cell), 0)
	slot.ww(0x2A, int(dv.def_f2a))
	slot.ww(0x2C, int(dv.def_f2c))
	slot.ww(0x40, int(dv.def_f40))
	if _rw(int(c.pos_cell_x)) != int(c.pos_none):
		errors.append("creation at f%d: the position-override arm 8F:B131 is outside the title" % frame)
		return -1
	slot.ww(0x26, x)
	slot.ww(0x28, y)
	# 8F:C279: the position set and the map word of the record's cell
	slot.ww(0x18, dp44)
	slot.ww(0x1A, x)
	slot.ww(0x1C, y)
	slot.ww(0x62, rowhi | col)
	slot.ww(0x3A, idx2)
	slot.ww(0x3C, _map_word(_map_word(idx2) + (int(c.map_attr) & 0xFFFF)))
	if (slot.rw(0x6A) & 0x8000) == 0 or (slot.rw(0x6C) & 0x8000) == 0:
		errors.append("creation at f%d: a linked-record arm of 8F:C2DF is outside the title" % frame)
		return -1
	# 8F:C3A4 -> C402 -> C443: the activation of a new record with a definition and a visible type
	var flags: int = slot.rw(0x10)
	if (flags & 0x0100) != 0 or slot.rw(0x2A) == 0 or (flags & 0x0008) != 0 or (flags & 0x0070) == 0:
		errors.append("creation at f%d: flags %04X take an activation arm outside the title" % [frame, flags])
		return -1
	_ww(int(c.activate_count_a), _rw(int(c.activate_count_a)) + 1)
	_ww(int(c.activate_count_b), _rw(int(c.activate_count_b)) - 1)
	if (int(dv.def_f07) & 1) != 0:
		errors.append("creation at f%d: the definition's extra-record arm 8F:C458 is outside the title" % frame)
		return -1
	slot.ww(0x10, flags ^ int(c.activate_eor))
	_list_move(h, int(c.activate_from), int(c.activate_to))
	for o in cr.runs.activate_zero:
		slot.ww(int(o), 0)
	# 90:817B: the pointer writer installs the definition's script record
	var tgt := int(cr.root.target)
	slot.ww(3, tgt & 0xFFFF)
	slot.ww(0, tgt & 0xFFFF)
	slot.ww(0x0E, 0)
	slot.wb(2, tgt >> 16)
	slot.wb(5, int(c.pointer_duration))
	# 90:CD19 -> CD67: a definition without palette words takes the fixed palette fields
	if int(dv.def_f0b) != 0 or int(dv.def_f09) != 0:
		errors.append("creation at f%d: the palette-load arm 90:CD2A is outside the title" % frame)
		return -1
	slot.ww(0x0C, int(c.pal_f0c))
	slot.ww(0x74, int(c.pal_f74))
	# 8C:E129: the handle cell
	_ww(int(c.ba_handle_cell), h)
	var written := {}
	for a in _written_cells():
		written["%04X" % a] = _rw(a)
	creations.append({"f": frame, "h": h, "def": int(cr.def.record_word), "image": slot.image.hex_encode(),
			"cells": written})
	return h


## 8F:B24C: unlink the record from the list `from` (walk from its head) and push it onto the list `to`.
func _list_move(h: int, from: int, to: int) -> void:
	var pred := from
	var y := _rw(pred + LINK)
	while y != h:
		if y == 0:
			errors.append("list move: record %04X not on list %04X" % [h, from])
			return
		pred = y
		y = _rw(pred + LINK)
	_ww(pred + LINK, _rw(h + LINK))
	_ww(h + LINK, _rw(to + LINK))
	_ww(to + LINK, h)


## The engine cells the creation path writes (from the imported sites; the record image is compared whole).
func _written_cells() -> Array:
	var c: Dictionary = res.creation.sites
	var out := []
	for k in ["boot_used_cell", "alloc_new_cell", "boot_free_cell", "count_a", "count_b", "activate_count_a",
			"zero_cell_a", "zero_cell_b", "init_f24_cell", "pos_cell_x", "pos_cell_y", "ba_handle_cell"]:
		var a := int(c[k])
		if not out.has(a):
			out.append(a)
	out.sort()
	return out


# ------------------------------------------------------------------ the VM's events
func on_event(frame: int, name: String, args: Array) -> void:
	match name:
		"object_table_call":
			_pending_type = int(args[0])
			_pending_xy = [int(args[1]), int(args[2])]
		"object_created":
			if _pending_type == int(res.creation.type):
				var h := int(args[0])
				var made := create(frame, _pending_type, _pending_xy[0], _pending_xy[1])
				if made != h:
					errors.append("creation at f%d: the pool gives %04X, the VM was handed %04X" % [frame, made, h])
				elif made >= 0:
					objects[h] = {"x": _pending_xy[0], "y": _pending_xy[1], "slot": pool[h],
							"frame": "", "w": 0, "alive": true, "created": frame}
					order.push_front(h)
			_pending_type = -1
		"object_position_call", "object_position_set":
			var h2 := int(args[0])
			if objects.has(h2):
				objects[h2].x = int(args[1]) & 0xFFFF
				objects[h2].y = int(args[2]) & 0xFFFF
		"object_gate_pass":
			var h3 := int(args[0])
			if objects.has(h3):
				_gate(objects[h3], int(args[1]) & 0xFF, int(args[2]))
		"object_release":
			var h4 := int(args[0])
			if objects.has(h4):
				objects[h4].alive = false
		"object_spawn":
			_spawns.append(args.duplicate())
		_:
			pass


func _gate(o: Dictionary, sel: int, gate: int) -> void:
	runner.gate(o.slot, sel, gate)


# ------------------------------------------------------------------ the frame
func on_frame(frame: int, vm_pass: bool, obj_pass: bool, draw: Callable) -> void:
	if vm_pass:
		# the NMI of this pass start ships the shadow of the completed pass and its staged loads
		ships[frame] = {"oam": shadow.duplicate(), "loads": loads.duplicate()}
		ship_frames.append(frame)
		loads = []
		d3 = 0
		hi_byte = int(res.consts.get("hi_cursor_init", 0x1FF)) & 0xFFFF
		hi_bits = int(res.consts.get("hi_bits_init", 0x40)) & 0xFF
		budget = int(res.consts.budget_refill)         # the pass init's refill (80:8FE5, imported)
	if obj_pass:
		# the object runner of the pass (the same frame as the VM pass, or the next one when the VM pass spills)
		_pass(frame, draw)
		_spawns = []


func _pass(frame: int, draw: Callable) -> void:
	var row := {"f": frame, "bolt": 0, "objects": {}, "slot_exits": []}
	if true:
		row.bolt = _bolt_pass(frame, draw)
		var recs := []
		for h in order:
			var o: Dictionary = objects[h]
			if _step(o):
				row.slot_exits.append({"h": h, "state": o.slot.logic()})
			if not o.alive:
				continue
			var rec := _request(o)
			if not rec.is_empty():
				rec["h"] = h
				recs.append(rec)
		recs.sort_custom(func(a, b): return int(a.prio) < int(b.prio))
		for request in recs:
			var before := d3
			_emit_frame(request)
			row.objects[str(request.h)] = {"n": (d3 - before) / 4, "frame": request.frame}
		row["logic"] = logic_state()
	_tail_hide()
	row["budget_left"] = budget
	row["loads"] = loads.duplicate()
	row["extent"] = d3 / 4
	if not runner.errors.is_empty():
		errors.append_array(runner.errors)
		runner.errors.clear()
	row["handler_counts"] = runner.counts.duplicate()
	diag.per_pass.append(row)
	diag.passes += 1


func _step(o: Dictionary) -> bool:
	if not o.alive:
		return false
	var executed: bool = runner.step(o.slot)
	o.frame = "%04X" % (int(o.slot.frame) & 0xFFFF) if int(o.slot.frame) != 0 else ""
	o.w = int(o.slot.palette)
	return executed


func logic_state() -> Dictionary:
	var out := {}
	for h in order:
		out[str(h)] = objects[h].slot.logic()
	return out


func _bolt_pass(frame: int, draw: Callable) -> int:
	var sp := []
	var ring: Dictionary = bstate.res.ring
	if not _ring_init:
		_ring = int(ring.init)
		_ring_init = true
	for a in _spawns:
		if int(a[0]) != int(bstate.res.type_index):
			continue
		var pal: int = bstate.allocate_palette(_pal_slots, int(bstate.res.palette.key))
		var slot := (_ring - int(ring.wrap_to)) / int(ring.stride)
		_ring += int(ring.stride)
		if _ring >= int(ring.wrap_at):
			_ring = int(ring.wrap_to)
		sp.append({"x": int(a[2]), "y": int(a[3]), "tx": int(a[5]), "ty": int(a[6]), "life": int(a[7]),
				"pal": pal, "slot": slot})
	if not sp.is_empty() and not _bolt_init:
		bolt.reset_pool(int(sp[0].slot))     # the ring cursor of the first spawn fixes the pool cursor
		_bolt_init = true
	var src := _Draws.new(draw)
	var out: Dictionary = bolt.run_pass(sp, src)
	var n := 0
	for e in out.entries:
		var slot16 := _slot_of_16(int(e.tile))
		if slot16 < 0:
			slot16 = _alloc_16(int(e.tile))
			if slot16 < 0:
				continue
		else:
			_hit_16(slot16)
		var attr := (int(e.vflip) << 7) | (int(e.hflip) << 6) | (int(e.priority) << 4) | (int(e.palette) << 1)
		attr = attr | int(res.slot_nbit[slot16])
		_store(int(e.x) & 0xFFFF, int(e.y) & 0xFFFF, int(res.slot_tile_no[slot16]), attr, true, true)
		n += 1
	return n


class _Draws extends RefCounted:
	var fn: Callable
	func _init(f: Callable) -> void:
		fn = f
	func draw(carry: int) -> int:
		return int(fn.call(0x91CAB3, carry))


# ------------------------------------------------------------------ the request (8F:C65A / C708)
## The allocator's attribute base (8F:C708..C756) from the record's flags, map word (+$3C) and layer bits (+$18).
func _attr_base(slot) -> int:
	if (slot.rw(0x10) & 0x0400) != 0:
		errors.append("allocator: the paused-flag arm 8F:C710 is outside the title")
		return -1
	var t: int = slot.rw(0x3C)
	if ((t ^ 0x0800) & 0x0F00) == 0:
		return -1                                    # no request (8F:C721)
	var bits := t & 0x0030
	var own: int = slot.rw(0x18) & 0x0030
	if own < bits:
		return int(res.consts.attr_base_cc30)
	if own > bits:
		return int(res.consts.attr_base_cc20a)
	if (t & 0x1000) != 0:
		return int(res.consts.attr_base_cc30)
	if ((t ^ 0x0400) & 0x0F00) == 0:
		return int(res.consts.attr_base_fc20)
	errors.append("allocator: the arm 8F:C74C is outside the title")
	return -1


func _request(o: Dictionary) -> Dictionary:
	if str(o.frame) == "":
		return {}
	var base := _attr_base(o.slot)
	if base < 0:
		return {}
	var attr: int = base | (int(o.w) if int(o.w) != 0 else 0x0200)
	var x: int = (int(o.x) - cam[0]) & 0xFFFF
	var y: int = (int(o.y) - cam[1]) & 0xFFFF
	var sort: int = (((int(o.slot.rw(0x18)) & 0x0030) ^ 0x0030) << 1) & 0xFFFF
	sort = (sort + int(res.consts.get("prio_add_head", 0x40))) & 0xFFFF
	sort = (sort + y) & 0xFFFF
	if (sort & 0xFE00) != 0:
		return {}
	var prio: int = (sort + int(res.consts.get("prio_add_self", 0x80))) & 0xFFFF
	return {"x": x, "y": y, "attr": attr & 0xFFFF, "prio": prio, "frame": str(o.frame)}


# ------------------------------------------------------------------ the multi-entry emit (80:903F)
func _sext(b: int) -> int:
	return b - 256 if (b & 0x80) != 0 else b


func _emit_frame(rec: Dictionary) -> void:
	var fr = res.frames.get(rec.frame)
	if fr == null:
		errors.append("frame %s not in the resource" % rec.frame)
		return
	if int(fr.count) < 3:
		_loop_a(rec, fr)
		return
	var pre: Array = fr.precheck
	var x0: int = (int(rec.x) + _sext(pre[0])) & 0xFFFF
	var x_fits: bool
	if x0 < 0x0100:
		x_fits = ((x0 + pre[2]) & 0xFFFF) < 0x0100
	elif x0 < 0x8000:
		return
	else:
		if ((x0 + pre[2]) & 0xFFFF) >= 0x8000:
			return
		x_fits = false
	var y0: int = (int(rec.y) + _sext(pre[1])) & 0xFFFF
	if y0 < 0x8000 and y0 >= 0x00E0:
		return
	if y0 >= 0x8000:
		if ((y0 + pre[3]) & 0xFFFF) >= 0x8000:
			return
		_loop_a(rec, fr)
		return
	if x_fits and ((y0 + pre[3]) & 0xFFFF) < 0x00E0:
		_loop_b(rec, fr)
	else:
		_loop_a(rec, fr)


func _loop_a(rec: Dictionary, fr) -> void:
	for e in fr.entries:
		var x: int = (int(rec.x) + _sext(e.dx)) & 0xFFFF
		var y: int = (int(rec.y) + _sext(e.dy)) & 0xFFFF
		var lo: int = 0xFFF1 if (e.flags & 1) != 0 else 0xFFF9
		if x >= 0x8000 and x < lo:
			continue
		if x < 0x8000 and x >= 0x0100:
			continue
		if y >= 0x8000 and y < lo:
			continue
		if y < 0x8000 and y >= 0x00E0:
			continue
		_place(rec, e, x, y, true)


func _loop_b(rec: Dictionary, fr) -> void:
	for e in fr.entries:
		_place(rec, e, (int(rec.x) + e.dx) & 0xFF, (int(rec.y) + e.dy) & 0xFF, false)


func _place(rec: Dictionary, e: Dictionary, x: int, y: int, clipped: bool) -> void:
	var attr: int = (((int(e.flags) & attr_mask) & 0xFF) + (int(rec.attr) & 0xFF)) & 0xFF
	if (int(e.flags) & 1) != 0:
		var slot := _slot_of_16(int(e.tile))
		if slot < 0:
			slot = _alloc_16(int(e.tile))
			if slot < 0:
				return
		else:
			_hit_16(slot)
		_store(x, y, int(res.slot_tile_no[slot]), attr | int(res.slot_nbit[slot]), true, clipped)
	else:
		var s8 := _slot_of_8(int(e.tile))
		if s8 < 0:
			s8 = _alloc_8(int(e.tile))
			if s8 < 0:
				return
		else:
			_hit_8(s8)
		_store(x, y, s8, attr, false, clipped)


# ------------------------------------------------------------------ the caches
func _slot_of_16(tile: int) -> int:
	return c16_loaded.find(tile)


func _slot_of_8(tile: int) -> int:
	return c8_loaded.find(tile)


func _hit_16(slot: int) -> void:
	var nxt: int = c16_next[slot]
	var prv: int = c16_prev[slot]
	c16_prev[nxt] = prv
	c16_next[prv] = nxt
	c16_prev[c16_head] = slot
	c16_next[slot] = c16_head
	c16_head = slot
	c16_prev[slot] = 0x61


func _alloc_16(tile: int) -> int:
	var slot := c16_cursor
	if slot == 0x60 or budget < 7:
		return -1
	budget -= 7
	c16_cursor = c16_next[slot]
	c16_prev[c16_cursor] = 0x60
	c16_next[slot] = c16_head
	c16_prev[c16_head] = slot
	c16_head = slot
	c16_prev[slot] = 0x61
	c16_loaded[slot] = tile
	loads.append(["16x16", tile, slot, int(res.slot_vram_word[slot])])
	return slot


func _hit_8(slot: int) -> void:
	var nxt: int = c8_next[slot]
	var prv: int = c8_prev[slot]
	c8_prev[nxt] = prv
	c8_next[prv] = nxt
	c8_prev[c8_head] = slot
	c8_next[slot] = c8_head
	c8_head = slot
	c8_prev[slot] = 0x81


func _alloc_8(tile: int) -> int:
	var slot := c8_cursor
	if slot == 0x80 or budget < 3:
		return -1
	budget -= 3
	c8_cursor = c8_next[slot]
	c8_prev[c8_cursor] = 0x80
	c8_next[slot] = c8_head
	c8_prev[c8_head] = slot
	c8_head = slot
	c8_prev[slot] = 0x81
	c8_loaded[slot] = tile
	loads.append(["8x8", tile, slot, int(res.obj_base) + 16 * slot])
	return slot


# ------------------------------------------------------------------ the stores (80:9449/944E) and the tail fill
func _store(x: int, y: int, tile: int, attr: int, large: bool, clipped: bool) -> void:
	if d3 + 4 > HI_AT:
		return
	shadow[d3] = x & 0xFF
	shadow[d3 + 1] = y & 0xFF
	shadow[d3 + 2] = tile & 0xFF
	shadow[d3 + 3] = attr & 0xFF
	d3 += 4
	var xneg := clipped and (x & 0x100) != 0
	var a := (hi_bits << 1) & 0xFF
	if (a & 0x80) != 0:
		hi_byte += 1
		hi_bits = 0x01
		var bits := 0x02 if large else 0
		if xneg:
			bits |= 0x01
		if hi_byte < SHADOW_SIZE:
			shadow[hi_byte] = bits
	else:
		hi_bits = (a << 1) & 0xFF
		if not large:
			if xneg and hi_byte < SHADOW_SIZE:
				shadow[hi_byte] = shadow[hi_byte] | hi_bits
		else:
			var b := (hi_bits << 1) & 0xFF
			if xneg:
				b |= hi_bits
			if hi_byte < SHADOW_SIZE:
				shadow[hi_byte] = shadow[hi_byte] | b


func _tail_hide() -> void:
	var fill := int(res.consts.get("hide_fill", 0xE0))
	var off := prev_end - 4
	while off >= d3:
		shadow[off] = fill
		shadow[off + 1] = fill
		shadow[off + 2] = fill
		shadow[off + 3] = fill
		off -= 4
	prev_end = d3


# ------------------------------------------------------------------ the outputs
## The state after the frame's work (diagnostics: the text engine's window-start seed fields): the object fields,
## the budget left, both cache lists. Slot maps use -1 for an empty slot (the game's $FFFF).
func snapshot_state() -> Dictionary:
	var objs := {}
	for h in objects:
		var o: Dictionary = objects[h]
		objs[str(h)] = {"x": o.x, "y": o.y, "w": o.w, "frame": o.frame, "slot": o.slot.logic(), "alive": o.alive}
	return {"budget": budget, "objects": objs,
			"cache16": {"loaded": c16_loaded.duplicate(), "next": c16_next.slice(0, 0x60),
					"prev": c16_prev.slice(0, 0x60), "cursor": c16_cursor, "head": c16_head},
			"cache8": {"loaded": c8_loaded.duplicate(), "next": c8_next.slice(0, 0x80),
					"prev": c8_prev.slice(0, 0x80), "cursor": c8_cursor, "head": c8_head}}


func _ship_for(frame: int) -> int:
	"""the label of the last ship below `frame` (-1 when none)"""
	var best := -1
	for s in ship_frames:
		if s <= frame - 1:
			best = s
	return best


func oam_bytes(frame: int) -> PackedByteArray:
	var s := _ship_for(frame)
	if s < 0:
		var z := PackedByteArray()
		z.resize(SHADOW_SIZE)
		z.fill(0xE0)
		return z
	return ships[s].oam


func oam_entries(frame: int) -> Array:
	var b := oam_bytes(frame)
	var out := []
	for i in 128:
		var hi := (b[HI_AT + (i >> 2)] >> (2 * (i & 3))) & 3
		var x9 := b[4 * i] | ((hi & 1) << 8)
		var at := b[4 * i + 3]
		out.append({"x": x9 - 512 if x9 >= 256 else x9, "y": b[4 * i + 1], "tile": b[4 * i + 2] | ((at & 1) << 8),
				"pal": (at >> 1) & 7, "prio": (at >> 4) & 3, "hflip": (at >> 6) & 1, "vflip": (at >> 7) & 1,
				"large": hi >> 1})
	return out


func char_writes(frame: int) -> Array:
	var out := []
	if not ships.has(frame - 1):
		return out
	for ld in ships[frame - 1].loads:
		if str(ld[0]) == "16x16":
			var base := (int(ld[3]) - int(res.obj_base)) / 16
			var cs: Array = res.chars16.get(int(ld[1]), [])
			var offs := [0, 1, 16, 17]
			for i in cs.size():
				out.append([(base + offs[i]) & 511, cs[i]])
		else:
			var b8 := (int(ld[3]) - int(res.obj_base)) / 16
			if res.chars8.has(int(ld[1])):
				out.append([b8 & 511, res.chars8[int(ld[1])]])
	return out
