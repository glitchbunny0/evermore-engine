## vm.gd — the game's event VM, native, with state and a pass clock (mission port-009).
##
## What it is: the scheduler and the opcode interpreter of the engine's event VM (the code at 8C:D3E2..D4A7 and the
## handler table), running the programs of the title's two threads (the director and the strike flicker) from a
## program resource. Every slot lives in a sparse WRAM image (`mem`, bank $7E offsets), so a thread that reads a cell
## another thread (or the engine) wrote sees the same cell. The runtime draws nothing: every effect that leaves the
## VM is a named event (`events`), see handlers.gd.
##
## Clock: `run_pass(frame)` is one frame-logic VM pass: the pass clock ($0B19/$0B1B) is incremented, then the
## scheduler walks the slot queue ($2F28) once. The host decides on which frames a pass happens (that is a
## measurement input at check time, like the joypad); the runtime has no frame clock of its own.
##
## Inputs: a cell the VM reads that the VM has never written is an input. The host declares inputs with
## `set_input(addr, value)` (a byte per cell). A read of an undeclared, unwritten cell is recorded in `unset_reads`
## (first read only) and reads 0; it never stops the run by itself. A handler that needs engine state it cannot
## derive stops the run through `stop(reason)`; the trace up to that point is kept.
##
## No SNES memory image, no ROM byte and no cell value is built in: the resource holds program bytes, the thread
## entry pointers, the handler-table entries and two bit-mask tables; this file holds the algorithm only.
class_name TitleVM
extends RefCounted

const Handlers = preload("res://engine/vm/handlers.gd")

const SCHEMA := "title-vm-program/1"

# direct page cells the VM keeps in registers
var dp7e := 0            # current slot cell
var dp80 := 0            # queue index of the slot in progress
var dp86 := 0            # queue end index
var ptr_lo := 0          # $82/$83: program pointer, low 16 bits
var ptr_bank := 0        # $84
var skip_save := false   # END with no parent zeroes $83: the exit path does not save the pointer
var vmx_continue_slot := true    # the handler's verdict: true = the thread stays in its slot's loop, false = it leaves the slot

var mem := {}            # WRAM offset (bank $7E) -> byte, written by the VM or declared as input
var inputs := {}         # WRAM offset -> byte (declared by the host)
var input_reads := {}    # WRAM offset -> count of reads served from `inputs`
var unset_reads := []    # [[frame, cell, op, addr]] first read of every undeclared, unwritten cell
var _unset_seen := {}
var prog := {}           # 24-bit address -> byte (program image)
var resource := {}
var mask_set := PackedInt32Array()
var mask_clear := PackedInt32Array()

var frame := 0
var pass_index := 0
var cur_op := 0
var events: Array = []   # [frame, cell, name, args]
var trace: Array = []    # [frame, cell, pc_after_opcode, op, pass_index]
var stopped := {}        # {} while running; {"reason", "op", "cell", "frame", "pc"} after a stop
var rng_draw: Callable = Callable()   # () -> int : the next RNG value (host-supplied replay at check time)
var rng_draws := 0
var prog_reads_outside := []
var object_results: Array = []   # engine call results replayed in call order: ["new", handle] | ["alt", 0]
var object_pos := 0
var shift_ops: Array = []        # diagnostic: every fetch op 28/29 as [op, pushed sign word, pushed value, count]
var defer_engine_calls := false # runner: blocking engine calls suspend the current pass, not its clock
var suspended := ""
# port-032: the demo opcodes' host calls and the per-call write log
const DIRECT_PAGE := 0           # the direct page cells' base: D = 0 throughout (records the VM fills hold it)
var vmx_dispatch_word := 0       # the dispatch's table offset of the current opcode (2 x opcode, 8C:D48B..D494)
var host_results: Array = []     # [{"a", "x", "y", "p", "cells"}] the engine callees' recorded results, in call order (replay)
var host_pos := 0
var rom_tables := {}             # 24-bit address -> byte: ROM tables the handlers read (resource "tables")
var base_image := PackedByteArray()   # bank $7E image a call starts from (replay); below mem and inputs
var log_writes := false
var scene_operands := -1         # port-035: the 24-bit pointer of the last opcode-22 operands (the scene change's [$82])
var wlog: Array = []             # [[wram offset, byte]] the handler's own stores, in order
var iolog: Array = []            # [[bus address, width, value]] the handler's I/O register stores
var _fetch_depth := 0
# port-040: the ten engine hosts of the demo opcodes run natively (engine/vmhost/host.gd) when `native_hosts` is set
var native_hosts = null          # a vmhost host (null: every host call is fed from host_results, port-032)
var mem7f := {}                  # bank $7F stores of the native hosts (WRAM offset $10000.. -> byte)
var host_log: Array = []         # one record per native host call (target, stores, I/O, the recorded call columns for diagnostics)
var host_draws: Array = []       # the RNG step's named draws of the native host calls, one list per call, in order
var host_native_pos := 0


## "" when the resource is well formed and loaded, else the reason.
func load_resource(res: Dictionary) -> String:
	if str(res.get("schema", "")) != SCHEMA:
		return "schema is not %s" % SCHEMA
	for key in ["root", "zone", "spans", "bit_masks", "slot_table", "handler_table"]:
		if not res.has(key):
			return "resource key missing: %s" % key
	resource = res
	prog.clear()
	for sp in res.spans:
		var hex := str(sp.hex)
		if hex.length() % 2 != 0 or int(sp["end"]) - int(sp["start"]) != hex.length() / 2:
			return "span %s: length does not match its range" % str(sp.label)
		var b := hex.hex_decode()
		for i in range(b.size()):
			prog[int(sp.start) + i] = b[i]
	mask_set = PackedInt32Array(res.bit_masks.set)
	mask_clear = PackedInt32Array(res.bit_masks.clear)
	if mask_set.size() != 8 or mask_clear.size() != 8:
		return "bit-mask tables must hold 8 entries"
	return ""


## Declares one engine-owned cell (a byte). Idempotent; the VM's own writes take precedence.
func set_input(addr: int, value: int) -> void:
	inputs[addr & 0xFFFF] = value & 0xFF


## Engine event "camera_publish" (90:9FB0..9FCD, once per frame-logic pass before the VM pass): the camera position is
## published into four cells the scripts wait on: x, x + 0x100, y, y + 0xE0. engine/screen/camera.gd
## owns the position. Check jobs may supply positions independently.
func camera_publish(cam_x: int, cam_y: int) -> void:
	wr16(0x2401, cam_x)
	wr16(0x2403, cam_x + 0x100)
	wr16(0x2405, cam_y)
	wr16(0x2407, cam_y + 0xE0)


## Boundary (frozen partner): pass/scene_adapter.gd `run_on_vm` (PASS-TOP fence) still writes the handler's verdict
## under the slot loop's earlier member name after op 22; that one name is routed to `vmx_continue_slot` until the
## final card renames the writer. Every other unknown property keeps Godot's normal error.
func _set(property: StringName, value: Variant) -> bool:
	if property == &"ret_carry":
		vmx_continue_slot = bool(value)
		return true
	return false


func stop(reason: String) -> void:
	if stopped.is_empty():
		stopped = {"reason": reason, "op": cur_op, "cell": dp7e, "frame": frame, "pc": (ptr_bank << 16) | ptr_lo}


# ---- WRAM image (bank $7E) --
func rd8(addr: int) -> int:
	addr &= 0xFFFF
	if mem.has(addr):
		return mem[addr]
	if inputs.has(addr):
		input_reads[addr] = int(input_reads.get(addr, 0)) + 1
		return inputs[addr]
	if addr < base_image.size():
		return base_image[addr]
	if not _unset_seen.has(addr):
		_unset_seen[addr] = true
		unset_reads.append([frame, dp7e, cur_op, addr])
	return 0


func rd16(addr: int) -> int:
	return rd8(addr) | (rd8(addr + 1) << 8)


func wr8(addr: int, v: int) -> void:
	mem[addr & 0xFFFF] = v & 0xFF
	if log_writes and _fetch_depth == 0:
		wlog.append([addr & 0xFFFF, v & 0xFF])


## An I/O register store of a handler (no WRAM cell): logged by bus address.
func io_write(a24: int, width: int, v: int) -> void:
	if log_writes:
		iolog.append([a24, width, v & (0xFF if width == 1 else 0xFFFF)])


## A ROM table byte (resource "tables"); a byte outside them stops the run by name.
func rom8(a24: int) -> int:
	if not rom_tables.has(a24):
		stop("ROM table byte outside the imported tables at %06X" % a24)
		return 0
	return rom_tables[a24]


func rom16(a24: int) -> int:
	return rom8(a24) | (rom8((a24 & 0xFF0000) | ((a24 + 1) & 0xFFFF)) << 8)


## A JSL into engine code: a named event with the values the handler hands the callee (`inputs`, by role; the
## columns of the original's call they travel in are handlers.gd vmx_CALL_INPUTS) and the direct-page cells it reads
## (`cells`); returns the results the handlers use, by role (vmx_CALL_RESULTS): a native host's live ones, else the
## recorded ones from `host_results` in call order.
func host(target: int, inputs: Dictionary = {}, cells: Array = []) -> Dictionary:
	var nm: String = str(Handlers.HOST_NAMES.get(target, "host_%06X" % target))
	emit(nm, vmx_call_columns(target, inputs, cells))
	if native_hosts != null and native_hosts.HOSTS.has(target):
		var d: Array = host_draws[host_native_pos] if host_native_pos < host_draws.size() else []
		host_native_pos += 1
		var rec: Dictionary = native_hosts.run_for_vm(self, target, cur_op, d, inputs)
		host_log.append(rec)
		return vmx_results(target, rec, rec.live)
	if target == 0x8084C9:
		return {}
	if host_pos >= host_results.size():
		stop("host call %06X: no engine result left to replay" % target)
		return {}
	var r: Dictionary = host_results[host_pos]
	host_pos += 1
	for c in r.get("cells", []):        # declared result cells of the callee (not the handler's own writes)
		mem[int(c[0]) & 0xFFFF] = int(c[1]) & 0xFF
	return vmx_results(target, r, ["a", "x", "y"])


## The call as the checks compare it with the recording: [target, column, value, ...], each input in its
## column(s), then each direct-page cell ("$hh", its word at the call).
func vmx_call_columns(target: int, inputs: Dictionary, cells: Array) -> Array:
	var args: Array = [target]
	var columns: Dictionary = Handlers.vmx_CALL_INPUTS.get(target, {})
	for role in inputs:
		if not columns.has(role):
			stop("host call %06X: input %s is not one of its inputs" % [target, str(role)])
			continue
		for col in columns[role]:
			args.append(str(col))
			args.append(int(inputs[role]) & 0xFFFF)
	for c in cells:
		args.append("$%02X" % int(c))
		args.append(rd16((DIRECT_PAGE + int(c)) & 0xFFFF))
	return args


## The results of a call by role, from its values by column (`present`: the columns the result carries).
func vmx_results(target: int, values: Dictionary, present: Array) -> Dictionary:
	var out := {}
	var roles: Dictionary = Handlers.vmx_CALL_RESULTS.get(target, {})
	for role in roles:
		var col: String = str(roles[role])
		if present.has(col) and values.has(col):
			out[role] = int(values[col]) & 0xFFFF
	return out


## 8C:D2FD: the allocator over dp $26 (word) and $28 (byte): first slot with state 0; the bank byte is
## ROL($28) + $93 with the carries of ASL($26) and of the ROL, the pointer word ($26 << 1) >> 1 | $8000.
func slot_alloc_dp() -> int:
	var st = resource.slot_table
	var x := int(st.base)
	while rd16(x + 3) != 0:
		x += int(st.stride)
		if x >= int(st["end"]):
			stop("no free slot")
			return 0
	var w := rd16(0x26)
	var c1 := (w >> 15) & 1
	var b8 := rd8(0x28)
	var rol := ((b8 << 1) | c1) & 0xFF
	var c2 := (b8 >> 7) & 1
	wr8(x + 2, (rol + 0x93 + c2) & 0xFF)
	wr16(x, ((w << 1) & 0xFFFF) >> 1 | 0x8000)
	wr16(x + 3, 2)
	wr16(x + 5, 0)
	wr16(x + 9, 0)
	wr16(x + 0xB, 0)
	wr16(x + 0xD, 0)
	for i in range(10):
		wr16(x + 0x0F + 2 * i, rd16(0x0E82 + 2 * i))
	for i in range(10):
		wr16(0x0E82 + 2 * i, 0)
	for o in range(0x23, 0x4F, 2):
		wr16(x + o, 0)
	return x


func wr16(addr: int, v: int) -> void:
	wr8(addr, v)
	wr8(addr + 1, v >> 8)


# ---- program stream --
func rb() -> int:
	var a := (ptr_bank << 16) | ptr_lo
	ptr_lo = (ptr_lo + 1) & 0xFFFF
	if not prog.has(a):
		prog_reads_outside.append(a)
		stop("program byte outside the imported spans at %06X" % a)
		return 0
	return prog[a]


func rw() -> int:
	var lo := rb()
	return lo | (rb() << 8)


func emit(name: String, args: Array) -> void:
	events.append([frame, dp7e, name, args])


# ---- the fetch evaluator (8C:EE44): a stream of 7-bit operators, the top bit of a byte halts after it --
func fetch() -> int:
	_fetch_depth += 1
	var v := _fetch_eval()
	_fetch_depth -= 1
	return v


func _fetch_eval() -> int:
	var value := 0
	var sign := 0
	var stack: Array = []
	var halt := 0
	while stopped.is_empty():
		if halt != 0:
			return value & 0xFFFF
		var b := rb()
		halt = ((halt << 1) | (b >> 7)) & 0xFF
		var op := b & 0x7F
		if op == 0:
			return value & 0xFFFF
		if op == 1 or op == 2:
			var v := rb()
			value = (v | 0xFF00) if op == 1 else v
			sign = 0xFFFF if op == 1 else 0
		elif op == 3 or op == 4:
			value = rw()
			sign = 0xFFFF if op == 3 else 0
		elif op >= 5 and op <= 19:
			var r := _fetch_var(op)
			value = r[0]
			sign = r[1]
		elif op >= 48 and op < 64:
			value = op - 48
			sign = 0
		elif op >= 64 and op < 80:
			value = ((op - 64) | 0xFFF0) & 0xFFFF
			sign = 0xFFFF
		elif op >= 96 and op < 112:
			value = (op - 96) + 0x10
			sign = 0
		else:
			match op:
				20:
					value = 0 if value != 0 else 1
				21:
					value = (~value) & 0xFFFF
				22:
					value = ((~value) - 1) & 0xFFFF
					sign = 0xFFFF
				26, 27, 36, 37, 38:
					var a := _pop(stack)
					if op == 26:
						value = (a + value) & 0xFFFF
					elif op == 27:
						value = (a - value) & 0xFFFF
					elif op == 36:
						value = a & value
					elif op == 37:
						value = a | value
					else:
						value = a ^ value
				28, 29:
					# ROM 8C:EF06 (op 28) / 8C:EF17 (op 29): the operator pops the pushed operand (the
					# sign word first, then the value) and shifts the VALUE by the ACCUMULATOR as the
					# count; $04, the result's sign word, is the pushed sign word on every path. A
					# count of 0 leaves $02 as it is -- and $02 holds the count, so the result is 0.
					# 28: ASL A count times (16-bit A: count >= 16 -> 0). 29: LSR A count times, except
					# a nonzero pushed sign word with value bit 15 set takes the SEC/ROR arm (ones
					# shift in at bit 15; count >= 16 -> $FFFF).
					var popped := _pop_operand(stack)
					var psign: int = popped[0]
					var pv: int = popped[1]
					var cnt := value & 0xFFFF
					sign = psign
					shift_ops.append([op, psign, pv, cnt])
					if cnt != 0:
						if op == 28:
							value = (pv << cnt) & 0xFFFF if cnt < 16 else 0
						elif psign != 0 and (pv & 0x8000) != 0:
							value = 0xFFFF if cnt >= 16 else (pv >> cnt) | ((0xFFFF << (16 - cnt)) & 0xFFFF)
						else:
							value = pv >> cnt if cnt < 16 else 0
				30, 31, 32, 33:
					var pb := _pop(stack)
					var sa := _s16(value)
					var sb := _s16(pb)
					var r2 := 0
					if op == 30:
						r2 = 1 if sb < sa else 0
					elif op == 31:
						r2 = 1 if sa < sb else 0
					elif op == 32:
						r2 = 1 if sa >= sb else 0
					else:
						r2 = 1 if sb >= sa else 0
					value = r2
					sign = 0
				34, 35, 39, 40:
					var a2 := _pop(stack)
					if op == 34:
						value = 1 if a2 == value else 0
					elif op == 35:
						value = 0 if a2 == value else 1
					elif op == 39:
						value = 0 if (a2 == 0 and value == 0) else 1
					else:
						value = 0 if (a2 == 0 or value == 0) else 1
					sign = 0
				41:
					stack.append(value)
					stack.append(sign)
				42:
					# RNG (8C:F057 calls 80:859B): the draw is supplied by the host (replayed at check time)
					if not rng_draw.is_valid():
						stop("fetch op 42 (RNG) with no draw source")
						return 0
					value = int(rng_draw.call()) & 0xFFFF
					rng_draws += 1
					sign = 0
				45:
					# the object most recently created by the object-table opcode ($0341); marks it live
					value = rd16(0x0341)
					sign = 0
					if rd16(value + 0x3E) == 0:
						wr16(value + 0x3E, 1)
				46:
					value = rd16(0x0D + dp7e)
					sign = 0
				92:
					# object field test: ([obj + 0x2A] - [obj + 0x76] - 1) not negative
					var dv := (rd16(value + 0x2A) - rd16(value + 0x76) - 1) & 0xFFFF
					value = 1 if (dv & 0x8000) == 0 else 0
					sign = 0
				80:
					value = rd16(0x0F40)
					sign = 0
				81:
					value = rd16(0x0F42)
					sign = 0
				82:
					value = rd16(0x0F44)
					sign = 0
				83:
					var v3 := rd16(0x0F44)
					value = v3 ^ (0xFFFF if v3 != 0 else 0)
					sign = 0
				84:
					value = rd16(0x09 + dp7e)
					sign = 0
				85:
					value = rd16(value & 0xFFFF)
					sign = 0xFFFF
				86:
					value = rd16(value & 0xFFFF) & 0xFF
					sign = 0xFFFF
				87:
					value = 1 if rd16(0x0F44) == rd16(0x0F42) else 0
					sign = 0
				88:
					value = rd16(0x0B19)
					sign = 0
				89:
					value = rd16(0x0B1B)
					sign = 0
				_:
					stop("fetch operator %d is not implemented" % op)
					return 0
	return 0


func _pop(stack: Array) -> int:
	return _pop_operand(stack)[1]


## PLA order of the operators: op 41 pushed the value first and the sign word last, so the sign word
## pops first and the value under it; a lone element is the value (the edge law _pop always had).
func _pop_operand(stack: Array) -> Array:
	if stack.size() >= 2:
		var psign := int(stack.pop_back())
		return [psign, int(stack.pop_back())]
	if stack.size() > 0:
		return [0, int(stack.pop_back())]
	return [0, 0]


func _s16(v: int) -> int:
	return v - 0x10000 if (v & 0x8000) != 0 else v


## Variable operators 5..19: [value, sign]
func _fetch_var(op: int) -> Array:
	if op >= 15:
		var idx := rb()
		var d := dp7e
		if op == 15:
			var x := (((idx & 0xF8) >> 3) + d + ((idx >> 5) & 1) + 0xF) & 0xFFFF
			var m := 1 << (idx & 7)
			return [1 if (rd8(x) & m) != 0 else 0, 0]
		var x2 := (idx + d) & 0xFFFF
		return [rd16((0x0F + x2) & 0xFFFF), 0xFFFF if op == 17 else 0]
	var w := rw()
	if op == 5:
		var a := (0x2258 + (w >> 3)) & 0xFFFF
		return [(rd8(a) >> (w & 7)) & 1, 0]
	var page := 0x2258 if op <= 9 else 0x2834
	var v := rd16((page + w) & 0xFFFF)
	if op == 12:
		v &= 0xFF
	return [v, 0xFFFF if (op == 7 or op == 11) else 0]


# ---- slots, queue, scheduler --
func slot_alloc(word: int, byte: int) -> int:
	## 8C:D2FD: the first slot with state 0, filled for a new thread. Returns the slot cell, 0 on none.
	var st = resource.slot_table
	var x := int(st.base)
	while rd16(x + 3) != 0:
		x += int(st.stride)
		if x >= int(st["end"]):
			stop("no free slot")
			return 0
	var bit15 := (word >> 15) & 1
	var bank := ((byte << 1) | bit15) + 0x93
	wr8(x + 2, bank)
	wr16(x, ((word << 1) & 0xFFFF) >> 1 | 0x8000)
	wr16(x + 3, 2)
	wr16(x + 5, 0)
	wr16(x + 9, 0)
	wr16(x + 0xB, 0)
	wr16(x + 0xD, 0)
	for i in range(10):                 # arguments parked at $0E82.. move into the slot's local words
		wr16(x + 0x0F + 2 * i, rd16(0x0E82 + 2 * i))
		wr16(0x0E82 + 2 * i, 0)
	for o in range(0x23, 0x4F, 2):
		wr16(x + o, 0)
	return x


func queue_append(slot: int) -> void:
	## 8C:D26B
	wr16(0x2F28 + dp86, slot)
	dp86 += 2
	wr16(0x2F28 + dp86, 0)


## Power-on of the VM: slot table cleared, the root thread (directory entry) and the zone thread (scene entry).
func boot(reset_clock: bool = true) -> void:
	var st = resource.slot_table
	var x := int(st.base)
	while x < int(st["end"]):
		wr16(x + 3, 0)
		x += int(st.stride)
	dp86 = 0
	wr16(0x2F28, 0)
	wr16(0x1438, 0)
	for i in range(10):                 # the argument park ($0E82..$0E95) is the VM's own: zero at power-on
		wr16(0x0E82 + 2 * i, 0)
	var root_slot := slot_alloc(int(resource.root.word), int(resource.root.byte))
	wr16(0x2F28, root_slot)
	wr16(0x2F2A, 0)
	dp86 = 2
	var zone_slot := slot_alloc(int(resource.zone.word), int(resource.zone.byte))
	queue_append(zone_slot)
	if reset_clock:
		wr16(0x0B19, 0)
		wr16(0x0B1B, 0)
	pass_index = 0



## One frame-logic VM pass (8E:E417 increments the pass clock, 8C:D3E2 runs the scheduler).
func run_pass(frame_no: int) -> void:
	frame = frame_no
	pass_index += 1
	var lo := rd16(0x0B19) + 1
	wr16(0x0B19, lo)
	if lo > 0xFFFF:
		wr16(0x0B1B, rd16(0x0B1B) + 1)
	if not stopped.is_empty():
		return
	if rd16(0x1438) != 0:
		return                              # guard: the scheduler does not re-enter
	wr16(0x1438, 1)
	_schedule(0)


func _schedule(start: int) -> void:
	var x := start
	while stopped.is_empty():
		var y := rd16(0x2F28 + x)
		if y == 0:
			break
		dp80 = x
		dp7e = y
		var state := rd16(y + 3)
		if state == 2:
			_run_slot(y)
		elif state == 4:
			var d := (rd16(0x0B19) - rd16(y + 5)) & 0x1FFFF
			var hi := (rd16(0x0B1B) - rd16(y + 7) - (1 if d > 0xFFFF else 0)) & 0xFFFF
			if (hi & 0x8000) == 0:
				wr16(y + 3, 2)
				_run_slot(y)
		else:
			stop("slot state %d is not implemented" % state)
		if not suspended.is_empty():
			return
		x = dp80 + 2
	wr16(0x1438, 0)


## Continue after a blocking engine call. No scheduler entry and no pass-clock increment.
func resume_pass(frame_no: int) -> void:
	frame = frame_no
	suspended = ""
	_run_slot(dp7e)
	if suspended.is_empty() and stopped.is_empty():
		_schedule(dp80 + 2)


func _run_slot(y: int) -> void:
	ptr_lo = rd16(y)
	ptr_bank = rd8(y + 2)
	skip_save = false
	while stopped.is_empty():
		var op := rb()
		cur_op = op
		trace.append([frame, y, (ptr_bank << 16) | ptr_lo, op, pass_index])
		vmx_continue_slot = true
		if not Handlers.run(self, op):
			stop("opcode %02X is not implemented" % op)
			return
		if not vmx_continue_slot:
			break
	if not stopped.is_empty():
		return
	if not skip_save:
		wr16(y, ptr_lo)
		wr8(y + 2, ptr_bank)


# ---- port-035: the scene change's hand-off (native/engine/scene) --------------------------------------------------------
## Bank $7E as one 64 KiB image (the written cells over the declared inputs over the base image; unset cells 0).
func wram_image() -> PackedByteArray:
	var img := PackedByteArray()
	img.resize(0x10000)
	var n: int = mini(base_image.size(), 0x10000)
	for a in range(n):
		img[a] = base_image[a]
	for a in inputs:
		img[int(a)] = int(inputs[a]) & 0xFF
	for a in mem:
		img[int(a)] = int(mem[a]) & 0xFF
	return img


## Write back every bank-$7E byte the scene change left different from wram_image() (through wr8, so logged writes
## stay logged).
func wram_apply(img: PackedByteArray) -> int:
	var cur := wram_image()
	var n := 0
	for a in range(mini(img.size(), 0x10000)):
		if img[a] != cur[a]:
			wr8(a, img[a])
			n += 1
	return n
