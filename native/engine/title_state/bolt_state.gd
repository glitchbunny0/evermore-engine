## bolt_state.gd — the bolt children's spawn records, produced from the event VM's own events (mission port-015).
##
## What it is. The title's director spawns three bolt children per logic pass (op B5 -> 90:DCE3). The VM's
## `object_spawn` event carries eight fetched values: [type, parent, a2, a3, a4, tx, ty, life]. Three of them are
## not what the engine saw:
##   * the start point (the engine's $46/$48) is the slot-local words 22/24 the director set once per pass
##     (op 1A at 93:E5D5/E5E6): x = ((loc14 + loc0) >> 1) + (draw & 15), y = ((loc16 + loc2 - 10) >> 1) + (draw & 15).
##     The VM's own copy of these two words is wrong: its fetch operators 28/29 take the shift operands the other
##     way round (the ROM handler at 8C:EF17 shifts the PUSHED value by the accumulator). So the producer
##     re-evaluates the two ROM streams (imported as operator lists) with the engine's operator semantics;
##   * the palette slot is the allocator's result (90:CDA3): slot 8 while it is free or already holds the key;
##   * the ring slot is the child ring's cursor (90:DC58): init, +stride, wrap.
## Inputs: the VM event list, the draw log of the VM run (every fetch-operator RNG draw: frame, slot cell, program
## pointer, value) and the resource title_state.json (importer title_state_import.py). Nothing else; no cell of any
## memory image, no oracle value. The locals the streams read (loc14, loc0, loc16, loc2) are bound from the events:
## a target stream that is one `loc` operator binds that local to the event's value, any other stream is evaluated
## and must equal the event (a consistency count, printed).
class_name TitleBoltState
extends RefCounted

const SCHEMA := "title-state/1"
const MASK := 0xFFFF

var res := {}
var errors: Array = []
var diag := {}


func load_dictionary(d: Dictionary) -> String:
	if str(d.get("schema", "")) != SCHEMA:
		return "schema is not " + SCHEMA
	if not d.has("bolt"):
		return "resource key missing: bolt"
	for key in ["type_index", "start_x", "start_y", "sites", "palette", "ring"]:
		if not d.bolt.has(key):
			return "bolt key missing: " + key
	res = d.bolt
	return ""


func load_resource(path: String) -> String:
	var txt := FileAccess.get_file_as_string(path)
	if txt == "":
		return "resource missing: " + path
	var d = JSON.parse_string(txt)
	if typeof(d) != TYPE_DICTIONARY:
		return "resource is not a JSON object"
	return load_dictionary(d)


## The fetch evaluator's stream semantics for the operators the title streams use. `draw` is a Callable that returns
## the next RNG value (word 0 of the step). Returns the 16-bit result.
func evaluate(ops: Array, locals: Dictionary, draw: Callable) -> int:
	var acc := 0
	var sign := 0
	var stack: Array = []
	for o in ops:
		var name := str(o[0])
		if name == "loc":
			acc = int(locals.get(int(o[1]), 0)) & MASK
			sign = 0
		elif name == "const":
			acc = int(o[1]) & MASK
			sign = 0xFFFF if (int(o[1]) & 0x8000) != 0 else 0
		elif name == "push":
			stack.append([acc, sign])
		elif name == "rng":
			acc = int(draw.call()) & MASK
			sign = 0
		else:
			var a: Array = stack.pop_back() if stack.size() > 0 else [0, 0]
			if name == "add":
				acc = (int(a[0]) + acc) & MASK
			elif name == "sub":
				acc = (int(a[0]) - acc) & MASK
			elif name == "and":
				acc = int(a[0]) & acc
			elif name == "shr":
				# 8C:EF17: the pushed value is shifted right by the accumulator; arithmetic when its sign word is set and bit 15 is
				var v := int(a[0])
				var n := mini(acc, 16)
				if int(a[1]) != 0 and (v & 0x8000) != 0:
					for _i in n:
						v = (v >> 1) | 0x8000
				else:
					v = v >> n
				acc = v & MASK
				sign = int(a[1])
			else:
				errors.append("operator " + name + " is not modelled")
	return acc & MASK


## The palette allocator 90:CDA3: a slot that already holds the key, else the first free slot in the free order.
## `slots` maps slot offset -> key (0 = free) and is updated. Returns the slot offset, or -1 (eviction path, not modelled).
func allocate_palette(slots: Dictionary, key: int) -> int:
	var order: Array = res.palette.order
	for s in order:
		if int(slots.get(int(s), 0)) == key:
			return int(s)
	for s in res.palette.free_order:
		if int(slots.get(int(s), 0)) == 0:
			slots[int(s)] = key
			return int(s)
	return -1


func _draws_for(draws: Array, frame: int, cell: int, lo: int, hi: int) -> Array:
	var out: Array = []
	for d in draws:
		if int(d[0]) == frame and int(d[1]) == cell and int(d[2]) >= lo and int(d[2]) < hi:
			out.append(int(d[3]))
	return out


## events: the VM's [frame, cell, name, args] list; draws: [[frame, cell, program pointer, value], ...];
## palette_slots: initial allocator table (slot offset -> key), default all free.
## Returns {passes: [{frame, spawns: [{x, y, tx, ty, life, pal, slot}]}], first_slot, errors, diag}.
func produce(events: Array, draws: Array, palette_slots: Dictionary = {}) -> Dictionary:
	errors = []
	var spawns: Array = []
	for e in events:
		if str(e[2]) == "object_spawn":
			spawns.append(e)
	var sites: Array = res.sites
	var n_sites := sites.size()
	var passes: Array = []
	var slots := palette_slots.duplicate()
	var ring: Dictionary = res.ring
	var cursor := int(ring.init)
	var first_slot := -1
	var consistent := 0
	var checked := 0
	var bad_group := 0
	var i := 0
	while i + n_sites <= spawns.size():
		var grp: Array = spawns.slice(i, i + n_sites)
		var fr := int(grp[0][0])
		var cell := int(grp[0][1])
		var same := true
		for g in grp:
			if int(g[0]) != fr or int(g[1]) != cell or int(g[3][0]) != int(res.type_index):
				same = false
		if not same:
			bad_group += 1
			errors.append("spawn group at event %d does not share a pass/type" % i)
			i += 1
			continue
		i += n_sites
		# bind the locals the streams read from the events
		var locals := {}
		var tx_ty: Array = []
		for k in n_sites:
			var a: Array = grp[k][3]
			var site: Dictionary = sites[k]
			for pair in [[site.target_x, int(a[5])], [site.target_y, int(a[6])], [site.life, int(a[7])]]:
				var ops: Array = pair[0]
				if ops.size() == 1 and str(ops[0][0]) == "loc":
					locals[int(ops[0][1])] = pair[1]
				elif ops.size() == 1 and str(ops[0][0]) == "const":
					checked += 1
					if int(ops[0][1]) == pair[1]:
						consistent += 1
				else:
					# evaluated below, after every local is bound
					pass
		for k in n_sites:
			var a2: Array = grp[k][3]
			var site2: Dictionary = sites[k]
			for pair2 in [[site2.target_x, int(a2[5])], [site2.target_y, int(a2[6])]]:
				var ops2: Array = pair2[0]
				if ops2.size() > 1:
					checked += 1
					if evaluate(ops2, locals, Callable()) == pair2[1]:
						consistent += 1
				elif str(ops2[0][0]) == "loc":
					checked += 1
					if int(locals[int(ops2[0][1])]) == pair2[1]:
						consistent += 1
		# the start point: two streams, each with one draw from the director's slot at its program range
		var xs: Dictionary = res.start_x
		var ys: Dictionary = res.start_y
		var dx := _draws_for(draws, fr, cell, int(xs.lo), int(xs.hi))
		var dy := _draws_for(draws, fr, cell, int(ys.lo), int(ys.hi))
		if dx.size() != 1 or dy.size() != 1:
			errors.append("frame %d: %d x draws, %d y draws (1 each expected)" % [fr, dx.size(), dy.size()])
			continue
		var qx := [dx[0]]
		var qy := [dy[0]]
		var sx := evaluate(xs.ops, locals, func(): return qx.pop_front())
		var sy := evaluate(ys.ops, locals, func(): return qy.pop_front())
		var out_sp: Array = []
		for k in n_sites:
			var a3: Array = grp[k][3]
			var pal := allocate_palette(slots, int(res.palette.key))
			if pal < 0:
				errors.append("frame %d: palette allocator full (eviction path)" % fr)
				pal = 0
			if first_slot < 0:
				first_slot = (cursor - int(ring.wrap_to)) / int(ring.stride)
			var slot := (cursor - int(ring.wrap_to)) / int(ring.stride)
			cursor += int(ring.stride)
			if cursor >= int(ring.wrap_at):
				cursor = int(ring.wrap_to)
			out_sp.append({"x": sx, "y": sy, "tx": int(a3[5]), "ty": int(a3[6]), "life": int(a3[7]), "pal": pal, "slot": slot})
		passes.append({"frame": fr, "spawns": out_sp})
	diag = {"spawn_events": spawns.size(), "passes": passes.size(), "bad_groups": bad_group,
			"stream_checks": checked, "stream_checks_equal": consistent}
	return {"passes": passes, "first_slot": maxi(first_slot, 0), "errors": errors, "diag": diag}
