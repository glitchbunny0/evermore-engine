## Object-slot interpreter. CPU law: runner and dispatch in bank $90.
## Original script bytes arrive in a private importer resource, never as code.
## The slot image retains the game's offsets; rendering consumes named fields.
extends RefCounted

class Slot extends RefCounted:
	var image := PackedByteArray()
	func _init() -> void:
		image.resize(0x8E)
	func rb(at: int) -> int:
		return image[at]
	func rw(at: int) -> int:
		return image[at] | (image[at + 1] << 8)
	func wb(at: int, value: int) -> void:
		image[at] = value & 0xFF
	func ww(at: int, value: int) -> void:
		wb(at, value)
		wb(at + 1, value >> 8)
	var cursor: int:
		get: return rw(0)
		set(value): ww(0, value)
	var bank: int:
		get: return rb(2)
		set(value): wb(2, value)
	var restart: int:
		get: return rw(3)
		set(value): ww(3, value)
	var duration: int:
		get: return rb(5)
		set(value): wb(5, value)
	var frame: int:
		get: return rw(6) | (rb(8) << 16)
	var palette: int:
		get: return rb(0x0C)
	func logic() -> Dictionary:
		return {"cursor": cursor, "bank": bank, "restart": restart, "duration": duration}

var bytes := {}
var gates := {}
var dispatch := {}
var idle_target := 0
var errors: Array = []
var counts := {}
var ptr := 0                       # dp $5D-$5F
var ignore_tick_end := false       # diagnostic mutation only
var palette_request: Callable
# Demo handlers (mission port-031). The direct page and the absolute cells a handler reads are explicit state;
# host calls go through `host` as named events (site, callee, args) and return the callee's outcome.
var dp := PackedByteArray()        # bank-0 direct page $00-$FF (D = 0); $5D-$5F live in `ptr`
var cells := {}                    # absolute WRAM cells a handler reads (bus address -> byte)
var tables := {}                   # ROM tables a handler indexes (name -> PackedByteArray)
var object_slot := 0               # the slot handle of the object the runner works on (its entry's; a callee may
                                   # hand back another)
var product := -1                  # $4216 after a handler's $4202/$4203 writes
var host: Callable
# Mission port-033: the entity host routines (8F:AD02 movement, 8F:B597, 8F:B885, the palette request 90:CD7F) run
# natively in `entity` (engine/entity/entity.gd) when it is set: `host` then names the event and hands back only the
# world the routine reads at the call (other slots, the grid, the zone cells, the track records: {"reads", "regs"},
# and the RNG draws its named draw sites take: "draws");
# the slot image and the direct page come from the runner, the routine's writes to them are applied here.
const ENTITY_ROUTINES := [0x8FAD02, 0x8FB597, 0x8FB885, 0x90CD7F]
var entity = null
var handle := -1                   # the slot's WRAM address (its image is the 0x8E bytes from here)
var entity_writes: Dictionary = {} # the last native routine's WRAM writes (offset -> byte)

func load_resource(resource: Dictionary) -> bool:
	if str(resource.get("schema", "")) != "object-scripts/1":
		errors.append("object-scripts resource missing or wrong schema")
		return false
	for key in resource.bytes:
		bytes[int(key)] = int(resource.bytes[key])
	for key in resource.gates:
		gates[int(key)] = int(resource.gates[key].target)
	for key in resource.dispatch:
		dispatch[int(key)] = int(resource.dispatch[key])
	idle_target = int(resource.idle_target)
	return true

func load_demo_resource(resource: Dictionary) -> bool:
	if str(resource.get("schema", "")) != "object-scripts-demo/1":
		errors.append("object-scripts-demo resource missing or wrong schema")
		return false
	for key in resource.bytes:
		bytes[int(key)] = int(resource.bytes[key])
	for key in resource.dispatch:
		dispatch[int(key)] = int(resource.dispatch[key])
	for key in resource.gates:
		gates[int(key)] = int(resource.gates[key].target)
	for key in resource.tables:
		tables[str(key)] = str(resource.tables[key]).hex_decode()
	idle_target = int(resource.idle_target)
	if dp.size() != 0x100:
		dp.resize(0x100)
	return true

func peek(at: int) -> int:
	if not bytes.has(at):
		errors.append("object byte at %06X outside imported image" % at)
		return -1
	return int(bytes[at])

func advance(n: int) -> void:
	ptr = (ptr & 0xFF0000) | ((ptr + n) & 0xFFFF)

func dpw(at: int) -> int:
	return dp[at] | (dp[at + 1] << 8)

func dpww(at: int, value: int) -> void:
	dp[at] = value & 0xFF
	dp[at + 1] = (value >> 8) & 0xFF

func cell(at: int) -> int:
	if not cells.has(at):
		errors.append("handler cell %06X not supplied" % at)
		return 0
	return int(cells[at])

func sext8(v: int) -> int:
	return (v | 0xFF00) if (v & 0x80) != 0 else (v & 0xFF)

func call_host(slot: Slot, site: int, callee: int, args: Dictionary) -> Dictionary:
	# A host call: the named event and the callee's outcome (its writes and the registers it hands back).
	if not host.is_valid():
		errors.append("host call %06X at %06X has no host" % [callee, site])
		return {}
	var res: Dictionary = host.call(site, callee, args)
	if entity != null and ENTITY_ROUTINES.has(callee):
		return run_entity(slot, callee, args, res)
	var fx: Dictionary = res.get("slot", {})
	for at in fx:
		slot.wb(int(at), int(fx[at]))
	var dfx: Dictionary = res.get("dp", {})
	for at in dfx:
		dp[int(at)] = int(dfx[at]) & 0xFF
	return res

## A native entity routine at a host call: world reads from `world`, the slot image and the direct page (with the
## cursor) from the runner; its writes to the slot and the direct page land in the runner state.
func run_entity(slot: Slot, callee: int, args: Dictionary, world: Dictionary) -> Dictionary:
	if not world.has("reads"):
		errors.append("entity %06X: no world state at the call" % callee)
		return {}
	var h := handle if handle >= 0 else object_slot
	var e = entity
	e.mem = {}
	for p in world.reads:
		e.mem[int(p[0])] = int(p[1])
	for i in 0x100:
		e.mem[i] = dp[i]
	e.mem[0x5D] = ptr & 0xFF
	e.mem[0x5E] = (ptr >> 8) & 0xFF
	e.mem[0x5F] = (ptr >> 16) & 0xFF
	for i in slot.image.size():
		e.mem[h + i] = slot.image[i]
	e.reset()
	var draws: Array = world.get("draws", [])     # the RNG step 80:859B: the tape's draws (a named draw site)
	var di := [0]
	e.draw = func(_site):
		if di[0] >= draws.size():
			return -1
		di[0] += 1
		return int(draws[di[0] - 1])
	var record := int(args.get("a", int(world.regs.a))) & 0xFFFF   # 90:CD7F's request word (its call's A)
	var outputs: Dictionary = e.entity_routine(callee, record)
	for err in e.errors:
		errors.append("entity %06X: %s" % [callee, err])
	if not e.unrecorded.is_empty():
		errors.append("entity %06X: read outside the world state %s" % [callee, str(e.unrecorded.keys().slice(0, 4))])
	for o in e.own:
		var off := int(o)
		if off >= 0x5D and off <= 0x5F:
			errors.append("entity %06X wrote the cursor dp $%02X" % [callee, off])
		elif off < 0x100:
			dp[off] = int(e.own[o])
		elif off >= h and off < h + slot.image.size():
			slot.image[off - h] = int(e.own[o])
	entity_writes = e.own
	return {"slot": int(outputs.get("slot", h)), "carry": 1 if bool(outputs.get("blocked", false)) else 0, "native": true,
			"image_after": slot.image}

func bypass(slot: Slot) -> bool:
	# 2E 2F 3F 40: a pool object with +$14 bit $20 returns at once, operand unread.
	return object_slot >= 0x3DE5 and object_slot < 0x4FE5 and (slot.rb(0x14) & 0x20) != 0

func demo_handler(slot: Slot, op: int, target: int) -> int:
	# 1 handled, 0 failed, -1 not a demo handler. Entry: A = op * 2 (B = 0), X = op * 2, Y = the slot, M8 X16.
	match target:
		0x908381:                           # 1F: random wait (8-bit operand * RNG low byte, high byte + base)
			var b1 := peek(ptr)
			if b1 < 0: return 0
			var r: Dictionary = call_host(slot, 0x908389, 0x80859B, {})
			if not r.has("a"):
				errors.append("1F RNG step returned no A")
				return 0
			var m := int(r.a) & 0xFF
			product = b1 * m
			advance(1)
			var b2 := peek(ptr)
			if b2 < 0: return 0
			slot.wb(5, b2 + (product >> 8))
			advance(1)
			slot.ww(0, ptr & 0xFFFF)
		0x908434:                           # 2C: byte to +$09, word to +$0A
			var b := peek(ptr)
			advance(1)
			var lo := peek(ptr)
			var hi := peek((ptr & 0xFF0000) | ((ptr + 1) & 0xFFFF))
			if b < 0 or lo < 0 or hi < 0: return 0
			slot.wb(9, b)
			slot.ww(0x0A, lo | (hi << 8))
			advance(2)
		0x908926, 0x908953:                 # 2E / 2F: sound from the id table (2F only on an RNG draw)
			if bypass(slot):
				return 1
			var b := peek(ptr)
			if b < 0: return 0
			advance(1)
			var x := (b << 1) & 0xFFFF
			if target == 0x908953:
				var r: Dictionary = call_host(slot, 0x908971, 0x80859B, {})
				if not r.has("a"):
					errors.append("2F RNG step returned no A")
					return 0
				if (int(r.a) & 0xC000) == 0:
					return 1
			var t: PackedByteArray = tables.get("sound_8C8700", PackedByteArray())
			if t.size() < x + 2:
				errors.append("sound table missing")
				return 0
			var v := t[x] | (t[x + 1] << 8)
			if (v & 0x8000) == 0:
				call_host(slot, 0x90894A if target == 0x908926 else 0x908980, 0x8C8662, {"a": v})
		0x9088C1, 0x9088F8:                 # 3F / 40: word operand; nonzero sends a sound command
			if bypass(slot):
				return 1
			var lo := peek(ptr)
			var hi := peek((ptr & 0xFF0000) | ((ptr + 1) & 0xFFFF))
			if lo < 0 or hi < 0: return 0
			var w := lo | (hi << 8)
			if w != 0:
				if target == 0x9088C1:
					var c := cell(0x7E4EB7) | (cell(0x7E4EB8) << 8)
					call_host(slot, 0x9088E9, 0x8C84F1, {"a": 0x30, "y": (~(c >> 2)) & 0xFFFF})
				else:
					call_host(slot, 0x908917, 0x8C84F1, {"a": 0x30, "y": w})
			advance(2)
		0x908671:                           # 42: step in a direction (8FAD02), signed byte operand
			var b := peek(ptr)
			if b < 0: return 0
			var base := cell(0x7E0F38)
			var neg := (b & 0x80) != 0
			var a8 := (((~b) & 0xFF) + base + 1) & 0xFF if neg else (b + base) & 0xFF
			dpww(0x02, a8 >> 2)
			dpww(0x04, (slot.rw(0x22) ^ 0x0008) if neg else slot.rw(0x22))
			var r: Dictionary = call_host(slot, 0x9086A4 if neg else 0x908684, 0x8FAD02, {"dp02": dpw(0x02), "dp04": dpw(0x04)})
			advance(1)
			if neg:
				object_slot = int(r.get("slot", r.get("y", object_slot)))
			else:
				object_slot = dpw(0x4C)
		0x9086D9:                           # 44: +$1E >= $0E98 extends the wait (+$05 word)
			if slot.rw(0x1E) >= (cell(0x7E0E98) | (cell(0x7E0E99) << 8)):
				slot.ww(5, slot.rw(5) + 1)
		0x9086EA:                           # 45: +$20 := operand while +$1E < $0640 (signed), else 0
			var lo := peek(ptr)
			var hi := peek((ptr & 0xFF0000) | ((ptr + 1) & 0xFFFF))
			if lo < 0 or hi < 0: return 0
			var w := lo | (hi << 8)
			if ((slot.rw(0x1E) - 0x0640) & 0x8000) == 0:
				w = 0
			slot.ww(0x20, w)
			advance(2)
		0x9087BF:                           # 47: offsets (signed bytes) from +$1A/+$1C and two bytes, then 8FB597
			var b1 := peek(ptr)
			var b2 := peek((ptr & 0xFF0000) | ((ptr + 1) & 0xFFFF))
			var b3 := peek((ptr & 0xFF0000) | ((ptr + 2) & 0xFFFF))
			var b4 := peek((ptr & 0xFF0000) | ((ptr + 3) & 0xFFFF))
			if b1 < 0 or b2 < 0 or b3 < 0 or b4 < 0: return 0
			dpww(0x48, (sext8(b2) + slot.rw(0x1C)) & 0xFFFF)
			dpww(0x46, (sext8(b1) + slot.rw(0x1A)) & 0xFFFF)
			dpww(0x44, slot.rw(0x18))
			dpww(0x4A, slot.rw(0x1E))
			dpww(0x3E, b3)
			dpww(0x40, b4)
			advance(4)
			call_host(slot, 0x90880C, 0x8FB597, {"dp3E": dpw(0x3E), "dp40": dpw(0x40), "dp44": dpw(0x44),
					"dp46": dpw(0x46), "dp48": dpw(0x48), "dp4A": dpw(0x4A)})
			object_slot = dpw(0x4C)
		0x908815:                           # 48: reselect when 8FB885 hands back carry clear
			var r: Dictionary = call_host(slot, 0x908817, 0x8FB885, {})
			if not r.has("carry"):
				errors.append("48 helper 8FB885 returned no carry")
				return 0
			if int(r.carry) == 0:
				object_slot = dpw(0x4C)
				call_host(slot, 0x90881F, 0x90828E, {})
				ptr = slot.rw(0) | (slot.rb(2) << 16)
			object_slot = dpw(0x4C)
		0x90848A:                           # 4D: +$16 := word operand
			var lo := peek(ptr)
			var hi := peek((ptr & 0xFF0000) | ((ptr + 1) & 0xFFFF))
			if lo < 0 or hi < 0: return 0
			slot.ww(0x16, lo | (hi << 8))
			advance(2)
		0x90849A:                           # 4E: +$2E := 0, +$14 bit $0200 cleared
			slot.ww(0x2E, 0)
			slot.ww(0x14, slot.rw(0x14) & 0xFDFF)
		0x9084AC:                           # 4F: +$2A nonzero and +$76 zero clear +$12 bits
			if slot.rw(0x2A) == 0:
				errors.append("object op 4F release arm 9084C4 outside the demo handlers")
				return 0
			if slot.rw(0x76) == 0:
				slot.ww(0x12, slot.rw(0x12) & 0xFB87)
		0x9085AD:                           # 50: +$42, +$44 := two word operands
			var w := []
			for i in 4:
				var b := peek((ptr & 0xFF0000) | ((ptr + i) & 0xFFFF))
				if b < 0: return 0
				w.append(b)
			slot.ww(0x42, w[0] | (w[1] << 8))
			slot.ww(0x44, w[2] | (w[3] << 8))
			advance(4)
		_:
			return -1
	return 1

func new_slot() -> Slot:
	var slot := Slot.new()
	select(slot, idle_target)
	return slot

func select(slot: Slot, target: int) -> void:
	# Pointer writer: compare restart and bank, initialize only when changed.
	if slot.restart == (target & 0xFFFF) and slot.bank == (target >> 16):
		return
	slot.cursor = target
	slot.restart = target
	slot.bank = target >> 16
	slot.duration = 1
	slot.ww(0x0E, 0)

func gate(slot: Slot, selector: int, gate_id: int) -> void:
	if not gates.has(gate_id):
		errors.append("object gate %d outside imported records" % gate_id)
		return
	# Gate selector arms and the common pointer writer. No chain-name map.
	slot.ww(0x10, (slot.rw(0x10) | 0x40) & 0xDFFE)
	slot.ww(0x12, slot.rw(0x12) & 0xFCFF)
	match selector:
		0: pass
		4: slot.ww(0x12, slot.rw(0x12) | 0x0100)
		6: slot.ww(0x10, slot.rw(0x10) | 0x2000)
		8:
			slot.restart = 0
			slot.ww(1, 0)
		_:
			errors.append("object gate selector %d outside title" % selector)
			return
	select(slot, gates[gate_id])

func fetch() -> int:
	if not bytes.has(ptr):
		errors.append("object byte at %06X outside imported image" % ptr)
		return -1
	var b: int = bytes[ptr]
	ptr = (ptr & 0xFF0000) | ((ptr + 1) & 0xFFFF)
	return b

func handler(slot: Slot, op: int) -> bool:
	# Entry cursor is already past the opcode. Handlers preserve its bank.
	var key := "%02X" % op
	counts[key] = int(counts.get(key, 0)) + 1
	var target := int(dispatch.get(op, -1))
	if target == 0x908371:              # shared duration handler
		slot.duration = op
		slot.cursor = ptr
		return true
	var demo := demo_handler(slot, op, target)
	if demo >= 0:
		return demo == 1
	match target:
		0x90878F, 0x908790:                 # distinct no-op dispatch entries
			pass
		0x90841D:
			var lo := fetch()
			var hi := fetch()
			if lo < 0 or hi < 0:
				return false
			slot.ww(6, lo | (hi << 8))
			slot.wb(8, op + 0xA9)          # frame bank, carry clear after LSR
		0x908782:
			slot.cursor = slot.restart
			ptr = (ptr & 0xFF0000) | slot.restart
		0x9086AE:
			if (slot.rw(0x3C) & 0x2000) != 0:
				if not host.is_valid():
					errors.append("object op 41 effect 8F:AD02 outside title")
					return false
				# The effect arm (port-031): dp $02 := 0, dp $04 := +$22, 8FAD02, Y := dp $4C.
				dpww(0x02, 0)
				dpww(0x04, slot.rw(0x22))
				call_host(slot, 0x9086BF, 0x8FAD02, {"dp02": 0, "dp04": dpw(0x04)})
				object_slot = dpw(0x4C)
		0x9083B1:
			if slot.rw(0x88) != 0:
				errors.append("object op 53 thread wake outside title")
				return false
			if (slot.rw(0x12) & 0x0100) != 0:
				slot.cursor = slot.restart
				ptr = (ptr & 0xFF0000) | slot.restart
			elif (slot.rw(0x12) & 0x0200) != 0:
				slot.ww(0x10, slot.rw(0x10) | 1)
			elif host.is_valid() and slot.rw(0x2A) != 0:
				# The stay arm (9083D3 +$2A nonzero -> 9083FA, port-031): flags &= ~$40, the cursor untouched.
				slot.ww(0x10, slot.rw(0x10) & 0xFFBF)
			elif host.is_valid():
				errors.append("object op 53 release arm 9083D8 outside the demo handlers")
				return false
			else:
				if (slot.rw(0x68) & 0x0200) != 0:
					errors.append("object op 53 release effect outside title")
					return false
				# The title's idle objects have no destruction effect or live thread.
				slot.ww(0x10, slot.rw(0x10) & 0xFFBF)
		0x908458:
			slot.ww(0x82, 0)
			if (slot.rw(0x16) & 0x0010) != 0:
				slot.ww(0x2E, 0)
				slot.ww(0x14, slot.rw(0x14) & 0xFDFF)
			slot.ww(0x16, 0)
			slot.ww(0x42, 0)
			slot.ww(0x44, 0xFFF0)
			slot.ww(6, 0)
			slot.ww(8, 0)
			slot.ww(0x0A, 0)
		0x90885F:
			# The request (90CD7F) runs with the cursor still on the operand; the cursor moves after it.
			var lo := peek(ptr)
			var hi := peek((ptr & 0xFF0000) | ((ptr + 1) & 0xFFFF))
			if lo < 0 or hi < 0:
				return false
			if not palette_request.is_valid():
				errors.append("object op 4B palette request callback missing")
				return false
			var pal := int(palette_request.call(lo | (hi << 8)))
			advance(2)
			slot.wb(0x0C, pal)
			slot.wb(0x74, pal)
			slot.wb(0x75, pal)
		_:
			errors.append("object opcode %02X outside title handlers" % op)
			return false
	return true

func run(slot: Slot) -> void:
	# Runner entry: cursor into dp, normal dispatch until the high-bit form.
	ptr = (slot.bank << 16) | slot.cursor
	for instruction in 1024:
		var raw := fetch()
		if raw < 0:
			return
		var op := raw & 0x7F
		if not dispatch.has(op):
			errors.append("object dispatch %02X absent" % op)
			return
		if not handler(slot, op):
			return
		if (raw & 0x80) != 0 and not ignore_tick_end:
			counts["tick_end"] = int(counts.get("tick_end", 0)) + 1
			slot.duration -= 1
			if slot.duration == 0:
				slot.duration = 1
				slot.cursor = ptr
			return
	errors.append("object instruction budget exhausted")

func step(slot: Slot) -> bool:
	# Relevant arms of the entity walk before the per-slot runner.
	var flags := slot.rw(0x10)
	if (flags & 0x1001) != 0:
		return false
	if (flags & 0x2000) != 0:
		slot.ww(0x10, (flags | 1) & 0xDFFF)
	slot.ww(0x0E, slot.rw(0x0E) + 1)
	run(slot)
	return true
