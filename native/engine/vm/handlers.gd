## handlers.gd — the opcode handlers of the event VM (mission port-009), table-driven by opcode.
##
## `run(vm, op)` executes one opcode on the VM (vm.gd) and returns false when the opcode has no handler here (the
## VM then stops by name). A handler sets `vm.vmx_continue_slot` = false when the engine's handler leaves the slot
## (the thread leaves the scheduler's slot: yield, wait, call, end), otherwise the loop continues.
##
## Engine calls are NOT ported: each one is a named event (`vm.emit(name, args)`), with the arguments the handler
## computed (fetched values, operand bytes). The names are stable; the comment on each names the call site (bank:addr).
## Memory effects on VM-visible cells (variable pages, slot-local words, the slot queue, the slot states) are real.
extends RefCounted

const Rows = preload("res://engine/chain/rows.gd")   # port-051: the provider's rows (off unless the job sets them)


## port-106: the run's end (runner.gd ends the run on an engine stop that carries this text; no quote characters: the
## VM's stop record is a stringified Dictionary, which escapes them). The fetch evaluator (pass/vm_fetch.gd) stops
## with it where its operator table first sends a prologue run to 8C:F142 (the table-A bit test).
const STOP_F142 := "8C:F142 first entered (the fetch evaluator's table-A bit test): the prologue stretch the port plays ends here"
## port-107: the prologue now plays on to the first playable room and ends where the original first enters 8F:CD51
## (the leader's control, entered from the boy's type handler 8F:CFF3 through 8F:CD1D): objpass/anim.gd stops with
## it, runner.gd ends the run on it by name. STOP_F142 above is kept as the name of the old end (no longer raised).
## port-108: the room's play ends where the original first enters one of the fight's first routines (80:B02E,
## 8F:B691, 90:81B3: all three in the same frame on the lead's contact schedule): the first the port reaches stops
## the run by this name (chain/runner.gd ends it).
const STOP_FIGHT := "the fight's start first entered"
static func stop_fight_start(routine: int) -> String:
	return "%s at %02X:%04X: the room the port plays ends here" % [STOP_FIGHT, routine >> 16, routine & 0xFFFF]

## port-110: the fight now plays; the first room ends where the original first enters 80:BC00, the next scene's
## system (VM opcode 99 = 8C:EA70: five fetched operands to 7E:0E72/0E76/0E77/0E78/0E79..7A, then JSL 80:BC00 at
## 8C:EAB1). pass/vm_adapter.gd stops with this name at the opcode, chain/runner.gd ends the run on it. No quote
## characters (the VM stop record is a stringified Dictionary). STOP_FIGHT above is the old end, no longer raised.
const STOP_NEXT_SCENE := "80:BC00 first entered (the next scene system, VM opcode 99 at 8C:EA70)"
static func stop_next_scene() -> String:
	return STOP_NEXT_SCENE + ": the first room the port plays ends here"

const STOP_CD51 := "8F:CD51 first entered (the leader control 8F:CD1D, from the type handler 8F:CFF3 of the boy): the prologue the port plays ends here"


static func run(vm, op: int) -> bool:
	var y: int = vm.dp7e
	match op:
		0x00:       # end of program (8C:D6CA)
			vm.wr16(y + 3, 0)
			var linked: int = vm.rd16(y + 0xD)
			if linked != 0:
				vm.wr16(linked + 0x3E, vm.rd16(linked + 0x3E) - 1)
			vm.dp80 -= 2
			var parent: int = vm.rd16(y + 0xB)
			if parent == 0:
				var x: int = vm.dp80
				while true:
					x += 2
					var nxt: int = vm.rd16(0x2F2A + x)
					vm.wr16(0x2F28 + x, nxt)
					if nxt == 0:
						break
				vm.dp86 -= 2
				vm.skip_save = true
			else:
				vm.wr16(0x2F28 + vm.dp80 + 2, parent)
			vm.vmx_continue_slot = false
		0x04:       # jump, 16-bit little-endian offset from the end of the operand (8C:D81D)
			_jump16(vm)
		0x05:       # jump back by 256 - byte (8C:D811)
			var b: int = vm.rb()
			_jump_apply(vm, ((0xFF00 | b) - 2) & 0xFFFF, false)
		0x07:       # asynchronous call: new thread appended to the queue (8C:D7E9)
			var word: int = vm.rw()
			var byte: int = vm.rb()
			var s: int = vm.slot_alloc(word, byte)
			if s == 0:
				return true
			var lk: int = vm.rd16(y + 0xD)
			vm.wr16(s + 0xD, lk)
			if lk != 0:
				vm.wr16(lk + 0x3E, vm.rd16(lk + 0x3E) + 1)
			vm.queue_append(s)
			vm.emit("thread_spawn", [word, byte, s, "async"])
		0x08:       # jump if the fetch is not zero (8C:D84E)
			if vm.fetch() != 0:
				_jump16(vm)
			else:
				vm.ptr_lo = (vm.ptr_lo + 2) & 0xFFFF
		0x09:       # jump if the fetch is zero (8C:D85D)
			if vm.fetch() == 0:
				_jump16(vm)
			else:
				vm.ptr_lo = (vm.ptr_lo + 2) & 0xFFFF
		0x0B:       # money below the stream's 24-bit amount: jump (8C:D8B9)
			var money_index: int = vm.fetch()
			var amount_low: int = vm.rw()
			vm.wr16(0x02, amount_low)
			var amount_high: int = vm.rb()
			vm.wr16(0x04, amount_high)
			var low_difference: int = vm.rd16(0x0AC6 + money_index) - amount_low
			var high_difference: int = (vm.rd16(0x0AC8 + money_index) & 0xFF) - amount_high - (1 if low_difference < 0 else 0)
			if (high_difference & 0x8000) != 0:
				_jump16(vm)
			else:
				vm.ptr_lo = (vm.ptr_lo + 2) & 0xFFFF
		0x88:       # clear the shop list and its price classes (8C:E6AB)
			vm.wr16(0x0B97, 0xFFFF)
			vm.wr16(0x0E6E, 0)
		0x89:       # append a ROM-mapped item and its fetched price (8C:E6B6)
			var shop_index: int = 0
			while vm.rd8(0x0B97 + shop_index) < 0x80:
				shop_index += 1
				if shop_index >= 0x10000:
					vm.stop("8C:E6BB shop list has no terminator")
					return true
			var shop_item: int = vm.fetch()
			var price_class: int = 2 if ((shop_item - 8) & 0x8000) != 0 else (4 if ((shop_item - 0x30) & 0x8000) != 0 else 8)
			vm.wr16(0x0E6E, vm.rd16(0x0E6E) | price_class)
			vm.wr8(0x0B97 + shop_index, vm.rom8(0x8CE712 + shop_item))
			vm.wr8(0x0B98 + shop_index, 0xFF)
			var shop_price: int = vm.fetch()
			vm.wr16(0x0BC7 + 2 * shop_index, shop_price)
		0x0C:       # set or clear a bit of the $2258 page (8C:DC27)
			var w: int = vm.rw()
			var addr: int = 0x2258 + (w >> 3)
			var v: int = vm.fetch()
			var cur: int = vm.rd8(addr)
			if v != 0:
				cur |= int(vm.mask_set[w & 7])
			else:
				cur &= int(vm.mask_clear[w & 7])
			vm.wr8(addr, cur)
		0x18:       # variable page $2258 := fetch (8C:DBBA)
			var a18: int = 0x2258 + vm.rw()
			vm.wr16(a18, vm.fetch())
		0x19:       # variable page $2834 := fetch (8C:DBB5)
			var a19: int = 0x2834 + vm.rw()
			vm.wr16(a19, vm.fetch())
		0x1D:       # the table's 1D entry (8C:DBB5, the same body as 19, port-169): variable page $2834 := fetch
			var a1d: int = 0x2834 + vm.rw()
			vm.wr16(a1d, vm.fetch())
		0x1A:       # slot-local word := fetch (8C:DB9C)
			var a1a: int = (y + 0xF + vm.rb()) & 0xFFFF
			vm.wr16(a1a, vm.fetch())
		0x1B:       # two variable words := byte * 8 (8C:DB54)
			var x1: int = 0x2258 + vm.rw()
			var x2: int = 0x2258 + vm.rw()
			var b1: int = vm.rb()
			var b2: int = vm.rb()
			vm.wr16(x1, b1 << 3)
			vm.wr16(x2, b2 << 3)
		0xAE:       # two slot-local words := byte * 8 (8C:DB08)
			var l1: int = (y + 0xF + vm.rb()) & 0xFFFF
			var l2: int = (y + 0xF + vm.rb()) & 0xFFFF
			var c1: int = vm.rb()
			var c2: int = vm.rb()
			vm.wr16(l1, c1 << 3)
			vm.wr16(l2, c2 << 3)
		0x3A:       # yield (8C:D5F6)
			vm.vmx_continue_slot = false
		0xA7:       # wait n passes, n a byte (8C:D600)
			_wait(vm, vm.rb())
		0xA8:       # wait n passes, n a word (8C:D5F8)
			_wait(vm, vm.rw())
		0x29:       # synchronous call: the new thread takes the caller's queue place (8C:D7B2)
			var cw: int = vm.rw()
			var cb: int = vm.rb()
			_call(vm, cw, cb)
		0xB3:       # synchronous call to a program relative to this one, with arguments (8C:D71A)
			var op_lo: int = (vm.ptr_lo - 1) & 0xFFFF
			var n: int = vm.rb()
			for i in range(n):
				vm.wr16(0x0E82 + 2 * i, vm.fetch())
			var off: int = vm.rw()
			var d: int = (vm.ptr_bank - 0x93) & 0xFFFF
			var byte28: int = d >> 1
			var odd: int = d & 1
			var base: int = (op_lo | 0x8000) if odd == 1 else (op_lo & 0x7FFF)
			var sum: int = base + off
			var wrapped: int = 1 if sum > 0xFFFF else 0          # the target crossed a bank end
			var hi: int = (byte28 + 0xFFFF + wrapped) & 0xFFFF
			# port-044: the direct-page cells 8C:D71A leaves (the operand word dp $02, the opcode's address dp $2E,
			# the target dp $26 / $28) for the pass host's adapter
			vm.emit("call_args_B3", [off, op_lo, sum & 0xFFFF, hi])
			_call(vm, sum & 0xFFFF, hi & 0xFF)
		0x5C:       # cell-list limit (8C:E1CC -> 90:A372): list, limit
			var lst: int = vm.fetch()
			var lim: int = vm.fetch()
			vm.emit("cell_list_limit", [lst, lim])
		0x43:       # positional object call (8C:E40E)
			var obj: int = vm.fetch()
			var p46: int = vm.fetch()
			var p48: int = vm.fetch()
			if (vm.rd16(obj + 0x10) & 8) == 0:
				var g: int = vm.rd16(0x23DB)
				if (g & 0x8000) != 0:
					vm.emit("object_position_call", [obj, p46, p48])               # 8F:C266
				else:
					vm.wr16(0x23DB, 0xFFFF)
					vm.emit("object_position_set", [obj, p46, p48, g])           # 8F:C279
		0x78:       # object condition gate (8C:E4B1): the plain path only
			var o78: int = vm.fetch()
			var operand: int = vm.rw()
			var sel: int = vm.fetch()
			var ok := false
			if o78 < 0x4E89 and vm.rd16(o78 + 0x2A) == 0:
				if (vm.rd16(o78 + 0x10) & 8) != 0:
					ok = true
				elif vm.rd16(0x23D9) == 0:
					ok = true
			if ok:
				vm.wr16(0x23D9, 0)
				vm.emit("object_gate_pass", [o78, sel, operand])
			else:
				vm.stop("opcode 78: the interrupt path (computed jump) needs engine state")
		0x86:       # sound command (8C:E67C -> 8C:84F1, command 0x28)
			var snd: int = vm.fetch() & 0xFF
			vm.emit("sound_command", [0x28, snd])
		0x87:       # 8C:E696 (port-157): sound command 0x2A with the whole fetched word (8C:84F1, A = $2A, Y = the
			# word, DB = $80); a VM on the pass host sends it there (its sender, objpass/sound.gd), else the event
			var word: int = vm.fetch()
			vm.emit("sound_command", [0x2A, word])
			if vm.has_method("_sound"):
				vm._sound(0x8CE6A4, 0x8C84F1, 0x2A, word)
		0x33:       # sound sequence (8C:DABF)
			vm.emit("sound_sequence", [vm.rb()])
		0x30:       # sound select (8C:DA90): command 0x30 with the parked word, then the operand byte
			var parked: int = vm.rd16(0x243B)
			vm.wr16(0x243B, 0)
			vm.emit("sound_command", [0x30, parked])
			vm.emit("sound_select", [vm.rb()])
		0x83:       # screen-designation shadow registers applied (8C:E648)
			var sh: Array = [vm.rd8(0x0F82), vm.rd8(0x0F83), vm.rd8(0x0F84), vm.rd8(0x0F85)]
			if Rows.on:
				Rows.event("screen_rst", 0x8CE648, 0x7E0F82, PackedByteArray(sh))
			vm.emit("screen_registers", sh)
			var f29: int = vm.rd8(0x0B29) & 0xFE
			if (vm.rd8(0x22EA) & 0x80) != 0:
				f29 = 1
			vm.wr8(0x0B29, f29)
		0x26:       # pause (8C:E007)
			if vm.defer_engine_calls:
				vm.emit("screen_pause", [])
				vm.suspended = "screen_pause"
				vm.vmx_continue_slot = false
				return true
			vm.wr16(0x0B8B, 0xF)
			var sg: int = vm.rd16(0x0105)
			if (sg & 0x8000) != 0:
				vm.emit("pause_call_9094B0", [])
				vm.wr16(0x0106, 0)
			elif (sg & 0x0F00) == 0:
				vm.emit("pause_call_8085D8", [])
				vm.emit("pause_call_9094B0", [])
				vm.wr16(0x0106, 0)
			vm.wr16(0x0B83, 0x800F)
		0x27:       # fade to dark (8C:DFF9); the frame loop steps the shared INIDISP shadow
			vm.wr16(0x0B8B, 0xF)
			vm.wr16(0x0B83, 0x8000)
			vm.emit("screen_fade_out", [])
		0x59:       # 8C:E075: sprite DMA selector; screen-invisible until the next upload
			vm.wr8(0x9B, 0xF0)
			vm.emit("object_upload_E075", [0xF0])
		0x58:       # 8C:E088 (port-104): the same with the selector $10 (the adapter makes the JSL 8C:89B7)
			vm.wr8(0x9B, 0x10)
			vm.emit("object_upload_E088", [0x10])
		0xA9:       # 8C:EAEB: selected object's property dispatch
			var oa: int = vm.fetch()
			var prop: int = vm.fetch()
			vm.emit("object_property_EAEB", [oa, prop])
		0x22:       # 8C:DF5A: scene transition, terminates the current scheduler queue. The incoming side (the zone
			# switch 90:8E95, the zone thread 8C:D27E/D2FD/D26B, the entity setup 8F:B33F/B3E5) is
			# native/engine/scene/scene_change.gd (SceneChange.op22, port-035): the host runs it over
			# vm.wram_image() from the operand pointer kept here and writes the result back with vm.wram_apply().
			vm.scene_operands = (vm.ptr_bank << 16) | vm.ptr_lo
			var sx: int = vm.rb() << 3
			var sy: int = vm.rb() << 3
			var scene: int = vm.rw()
			vm.wr16(0x0ADB, scene)
			vm.emit("scene_change", [scene, sx, sy])
			vm.suspended = "scene_change"
			vm.skip_save = true
			vm.vmx_continue_slot = false
		0x2A:       # object call (8C:DF50 -> 8F:CD0D)
			vm.emit("object_call_CD0D", [vm.fetch()])
		0xC0:       # both title objects called (8C:DF0E, mask 3)
			vm.emit("object_call_CD0D", [0x4E89])
			vm.emit("object_call_CD0D", [0x4F37])
		0x97:       # palette fade step (8C:E8B2): seven fetched values
			vm.wr16(0x0F3E, vm.rd16(0x0F3E) + 1)
			var f: Array = []
			for i in range(7):
				f.append(vm.fetch())
			vm.emit("palette_fade", f)
			vm.wr16(0x0F3E, vm.rd16(0x0F3E) - 1)
		0x9B:       # release an object (8C:E134 -> 8F:B28F)
			var ro: int = vm.fetch()
			vm.wr16(ro + 0x3E, vm.rd16(ro + 0x3E) - 1)
			vm.emit("object_release", [ro])
		0xB5:       # object spawn (8C:EC1C -> 90:DCE3): eight fetched values
			var g2: Array = []
			for i in range(8):
				g2.append(vm.fetch())
			vm.emit("object_spawn", g2)
		0xBA:       # lookup-table object (8C:E0DA -> 8F:A8E4): three operand bytes
			var i0: int = vm.rb()
			var i1: int = vm.rb()
			var i2: int = vm.rb()
			vm.emit("object_table_call", [i0, i1 << 3, i2 << 3])
			# the engine call returns through the host's replay (the object table is not ported): a created
			# object's handle lands in $0341, the alternate path creates none
			if vm.object_pos >= vm.object_results.size():
				vm.stop("opcode BA: no engine result left to replay")
			else:
				var res: Array = vm.object_results[vm.object_pos]
				vm.object_pos += 1
				if str(res[0]) == "new":
					vm.wr16(0x0341, int(res[1]))
					vm.emit("object_created", [int(res[1])])
		_:
			return _demo(vm, op)
	return true


## 8C:D600 / D5F8 / D60D: n = 0 continues; else the slot waits until the pass clock reaches clock + n - 1.
static func _wait(vm, n: int) -> void:
	if n == 0:
		return
	var y: int = vm.dp7e
	var t: int = (n - 1) + vm.rd16(0x0B19)
	vm.wr16(y + 5, t & 0xFFFF)
	vm.wr16(y + 7, vm.rd16(0x0B1B) + (1 if t > 0xFFFF else 0))
	vm.wr16(y + 3, 4)
	vm.vmx_continue_slot = false


## 8C:D7C3 tail: allocate, link to the caller, replace the caller in the queue, leave the slot.
static func _call(vm, word: int, byte: int) -> void:
	var y: int = vm.dp7e
	var s: int = vm.slot_alloc(word, byte)
	if s == 0:
		return
	vm.wr16(s + 0xB, y)
	var lk: int = vm.rd16(y + 0xD)
	vm.wr16(s + 0xD, lk)
	if lk != 0:
		vm.wr16(lk + 0x3E, vm.rd16(lk + 0x3E) + 1)
	vm.wr16(0x2F28 + vm.dp80, s)
	vm.dp80 -= 2
	vm.emit("thread_spawn", [word, byte, s, "call"])
	vm.vmx_continue_slot = false


## 8C:D81D: the 16-bit little-endian offset operand, then the pointer arithmetic with the bank carry.
static func _jump16(vm) -> void:
	var lo: int = vm.rb()
	var hi: int = vm.rb()
	var off: int = lo | (hi << 8)
	_jump_apply(vm, off, (off & 0x8000) == 0)


static func _jump_apply(vm, off: int, forward: bool) -> void:
	# the 16-bit form adds with carry set (SEC; ADC) to the pointer that still points at the last operand byte, which
	# equals adding the offset to the pointer after the operand; the byte form (op 05) adds with carry clear to the
	# pointer after its operand.
	var s: int = off + vm.ptr_lo
	var r: int = s & 0xFFFF
	if (r & 0x8000) == 0:
		r |= 0x8000
		vm.ptr_bank = (vm.ptr_bank + (1 if forward else -1)) & 0xFF
	vm.ptr_lo = r


# ---- the attract demo's opcodes (mission port-032), transcribed from the handlers the table at 8C:ECBE names --
# A JSL into engine code is `vm.host(target, inputs, cells)`: the values the handler hands the callee, each by its
# role (vmx_CALL_INPUTS names the column of the original's call each role travels in: the recordings carry those
# columns and the checks compare them), the direct-page cells the callee reads, listed by cell. The call hands back
# the results a handler uses, by role (vmx_CALL_RESULTS). The fetch evaluator 8C:EE44 is vm.fetch(); 8C:F08F is
# fetch + store dp $4C (`_fetch_obj`). dp scratch cells the handlers write ($02, $06.., $26/$28/$2E, $44..$4C) are
# real cells of the WRAM image.

const HOST_NAMES := {
	0x8FA8E4: "object_def_select", 0x8FB045: "object_create", 0x8FDE42: "object_create_alt",
	0x8FC266: "object_position_call", 0x8FC279: "object_position_set", 0x8CC906: "record_prepare",
	0x8CB051: "record_init", 0x8CD0B8: "text_select", 0x8CA198: "text_run", 0x8CB1AC: "run_wait_open",
	0x8CC920: "run_wait_close", 0x90A372: "cell_list_limit", 0x90A2A7: "zone_anim_retarget",
	0x8FAA33: "object_move_abs", 0x8FAA84: "object_move_rel", 0x8085D8: "pause_call_8085D8",
	0x9094B0: "pause_call_9094B0", 0x8FC03A: "object_call_C03A", 0x8CA144: "submode_call",
	0x8FCCE2: "object_call_CCE2", 0x8CD232: "slot_pair_call", 0x8084C9: "far_jump", 0x8FCD0D: "object_call_CD0D",
	0x8CD0F6: "text_select_rotating", 0x8CC8E4: "text_log",
	0x8CC9BA: "message_wait_shown", 0x8CC9D4: "message_wait_going",
}

## The inputs of each engine call by role, and the column(s) of the original's call the role travels in (the
## callee's calling convention, data for the checks and the native hosts; a role absent from a call is not passed).
const vmx_CALL_INPUTS := {
	0x8CD232: {"selected": ["A"], "pair_word": ["X"], "object": ["Y"]},
	0x8CC906: {"opcode_offset": ["A", "X"]},
	0x8CB051: {"open_mode": ["A"], "record": ["Y"]},
	0x8CD0B8: {"text": ["A"]},
	0x8CA198: {"record": ["Y"]},
	0x8CB1AC: {"record": ["Y"]},
	0x8CC920: {"record": ["Y"]},
	0x90A372: {"list": ["X"], "limit": ["A"]},
	0x90A2A7: {"retarget_word": ["A"]},
	0x9094B0: {"pause": ["A"]},
	0x8085D8: {"pause": ["A"]},
	0x8FC03A: {"amount": ["A"], "object": ["Y"]},
	0x8CA144: {"font": ["A", "X"]},
	0x8FA8E4: {"last_word": ["A"]},
	0x8FDE42: {"spawn_flags": ["A"]},
	0x8FB045: {"spawn_flags": ["A"]},
	0x8FC266: {"position_word": ["A"], "object": ["Y"]},
	0x8FC279: {"position_word": ["A"], "object": ["Y"]},
	0x8FAA84: {"wake": ["A"], "mode": ["Y"]},
	0x8FAA33: {"wake": ["A"], "mode": ["Y"]},
	0x8FCCE2: {"object": ["Y"]},
	0x8FCD0D: {"object": ["Y"]},
	0x8CD0F6: {"text": ["A"]},
	0x8CC8E4: {},
	0x8084C9: {},
}
## The results the handlers use, by role, and the column each comes back in.
const vmx_CALL_RESULTS := {
	0x8FB045: {"object": "x"},
	0x8CB051: {"record": "y"},
	0x8CB1AC: {"record": "y"},
	0x8085D8: {"settle_word": "a"},
}


static func _demo(vm, op: int) -> bool:
	match op:
		0x10, 0x14: # 8C:DBED (both opcodes' table entry): byte [$2258 + word] := fetch (SEP #$21: carry set, 8-bit store)
			var a14: int = (0x2258 + vm.rw()) & 0xFFFF
			vm.wr8(a14, _fetch(vm))
		0xAD:       # 8C:DB3B (port-106): two table-A words [$2834 + word] := byte * 8 (the table-B form is opcode 1B)
			var xa: int = (0x2834 + vm.rw()) & 0xFFFF
			var ya: int = (0x2834 + vm.rw()) & 0xFFFF
			var ba: int = vm.rb()
			var bb: int = vm.rb()
			vm.wr16(xa, (ba << 3) & 0xFFFF)
			vm.wr16(ya, (bb << 3) & 0xFFFF)
		0x2C:       # 8C:DF13: halt the mask's linked object, boy and dog; the byte survives the calls on the stack
			var halt_mask: int = vm.rb()
			var halt_objects: Array = []
			if (halt_mask & 8) != 0:
				var linked: int = vm.rd16(vm.dp7e + 0x0D)
				if linked != 0:
					halt_objects.append(linked)
			if (halt_mask & 1) != 0:
				halt_objects.append(0x4E89)
			if (halt_mask & 2) != 0:
				halt_objects.append(0x4F37)
			for obj in halt_objects:
				vm.wr16(0x4C, obj)
				vm.host(0x8FCD0D, {"object": obj}, [0x4C])
		0x2D:       # 8C:DEBD: byte-mask form of the scripted-move release (8C:DEC4)
			_object_mask_calls(vm, vm.rb())
		0x71:       # 8C:E31E: face the fetched objects toward one another (8C:E334)
			var first: int = _fetch_obj(vm)
			var second: int = _fetch_obj(vm)
			_face_pair(vm, first, second)
		0x2B:       # 8C:DEFA (port-106): the fetched object (8C:F08F, into dp $4C) takes 8F:CCE2, its scripted move ends
			var o2b: int = _fetch_obj(vm)
			vm.host(0x8FCCE2, {"object": o2b}, [0x4C])
		0x0D:       # 8C:DC17 (port-107): set or clear a bit of the $2834 page (the table-A form of opcode 0C)
			var w0d: int = vm.rw()
			var page_cell: int = (0x2834 + (w0d >> 3)) & 0xFFFF
			var set_it: bool = vm.fetch() != 0
			var bits: int = vm.rd8(page_cell)
			if set_it:
				bits |= int(vm.mask_set[w0d & 7])
			else:
				bits &= int(vm.mask_clear[w0d & 7])
			vm.wr8(page_cell, bits)
		0x73:       # 8C:DE76 (port-107): the fetched object moves to fetched coordinates (mode 1 in dp $12, the move tail)
			_fetch_obj(vm)
			vm.wr16(0x46, _fetch(vm))
			vm.wr16(0x48, _fetch(vm))
			vm.wr16(0x12, 1)
			_move_tail(vm)
		0x8D:       # 8C:E786 (port-107): the camera shake: a nonzero byte starts it (90:989C), zero stops it (90:9893)
			if vm.rb() != 0:
				vm.wr16(0xC3, (vm.rd16(0xC3) + 1) & 0xFFFF)   # the shake's on count (the map pass's 90:98AA reads it)
				vm.wr16(0x2409, 4)                            # its horizontal and vertical reach
				vm.wr16(0x240B, 4)
			else:
				for shake_cell in [0xC3, 0xC5, 0xC7, 0xC9]:   # on count, the two offsets, the shake timer
					vm.wr16(shake_cell, 0)
		0x80:       # 8C:E604 (port-106): JSL 8C:C920, the text record's run-wait close (Y = the running slot)
			vm.host(0x8CC920, {"record": vm.dp7e})
		0x81:       # 8C:E60A (port-116): JSL 8C:C906, the text record opens (as op 47's), then SEC: the slot goes on
			vm.host(0x8CC906, {"opcode_offset": vm.vmx_dispatch_word})
		0x17:       # 8C:DB86: word [$2258 + word] := word
			var a17: int = (0x2258 + vm.rw()) & 0xFFFF
			vm.wr16(a17, vm.rw())
		0x1C:       # 8C:DBBA: word [$2258 + word] := fetch
			var a1c: int = (0x2258 + vm.rw()) & 0xFFFF
			vm.wr16(a1c, _fetch(vm))
		0x2E:       # 8C:D62D: wait on an entity / camera / counter (slot state 6, 8, 10 or 12); leaves the slot
			_op2e(vm)
		0x3C:       # 8C:E0ED: object from the definition table: word type, word flags, cell x, cell y
			var t3c: int = vm.rw()
			vm.wr16(0x02, vm.rom16(0x8EB55A + t3c))
			vm.wr16(0x08, vm.rw())
			vm.wr16(0x46, vm.rb() << 3)
			var cell_y3c: int = vm.rb() << 3
			vm.wr16(0x48, cell_y3c)
			_object_tail(vm, cell_y3c)
		0xA2:       # 8C:E09B: object from the definition table at fetched coordinates
			var ta2: int = vm.rw()
			var d_a2: int = vm.rom16(0x8EB55A + ta2)
			var fl_a2: int = vm.rw()
			var fx: int = _fetch(vm)
			var fy: int = _fetch(vm)
			vm.wr16(0x48, fy)
			vm.wr16(0x46, fx)
			vm.wr16(0x08, fl_a2)
			vm.wr16(0x02, d_a2)
			_object_tail(vm, d_a2)
		0xC2:       # 8C:E0C4: object from the definition table, byte index, flags $8000
			var xc2: int = vm.rb() << 1
			vm.wr16(0x02, vm.rom16(0x8EB55A + xc2))
			vm.wr16(0x08, 0x8000)
			vm.wr16(0x46, vm.rb() << 3)
			var cell_yc2: int = vm.rb() << 3
			vm.wr16(0x48, cell_yc2)
			_object_tail(vm, cell_yc2)
		0x3D:       # 8C:E14C: entity +$66 := word, +$68 := $40
			var e3d: int = _fetch_obj(vm)
			vm.wr16(e3d + 0x66, vm.rw())
			vm.wr16(e3d + 0x68, 0x40)
		0x3F:       # 8C:E161: entity pair or argument-park pair
			var f3f: int = _fetch(vm)
			if f3f >= 0x2000:
				var pair: int = vm.rw()
				vm.wr16(f3f + 0x68, pair)
				vm.wr16(f3f + 0x66, vm.rw())
				var selected: int = pair & 0x0400
				if selected != 0:
					vm.host(0x8CD232, {"selected": selected, "pair_word": pair, "object": f3f})
			else:
				var park: int = ((f3f - 1) << 1) & 0xFFFF
				var p1: int = vm.rw()
				vm.wr16(0x0EA4 + park, p1)
				if p1 == 0:
					vm.ptr_lo = (vm.ptr_lo + 2) & 0xFFFF
					vm.wr16(0x0EAE + park, 0xFFFF)
				else:
					vm.wr16(0x0EAE + park, vm.rw())
		0x42:       # 8C:E3EF: positional object call, packed cell word
			_fetch_obj(vm)
			var w42: int = vm.rw()
			vm.wr16(0x46, (w42 & 0xFF) << 3)
			vm.wr16(0x48, ((w42 >> 8) & 0xFF) << 3)
			_position_tail(vm)
		0x44, 0x45, 0x46, 0x47:       # 8C:DC79 (DB = $80): entity record init; record = $034D + byte * $2C (multiplier
			# $4202/$4216). port-116: ops 44..47 share the handler (8C:ECBE); it tests only the dispatch word $8E (op 47)
			var dispatch: int = vm.vmx_dispatch_word
			vm.host(0x8CC906, {"opcode_offset": dispatch})
			var n47: int = vm.rb()
			vm.io_write(0x804202, 2, n47 | 0x2C00)
			var rec: int = (0x034D + n47 * 0x2C) & 0xFFFF
			vm.wr16(rec + 0x16, vm.rb())
			vm.wr16(rec + 0x14, vm.rb())
			vm.wr16(rec + 0x1C, vm.rb())
			var b4: int = vm.rb()
			vm.wr16(rec + 0x1E, b4)
			vm.wr16(rec + 0x20, (b4 << 3) & 0xFFFF)
			vm.wr16(rec + 0x28, vm.DIRECT_PAGE)
			var open_bit: int = 0
			if dispatch == 0x8E:
				vm.wr16(rec + 0x26, 0x1F64)
				vm.wr16(rec + 0x2A, 1)
				vm.wr16(rec + 0x0A, vm.DIRECT_PAGE)
				vm.wr16(rec + 0x0C, vm.DIRECT_PAGE)
				open_bit = 0x10
			else:
				vm.wr16(rec + 0x26, vm.rd16(0x0B15))
				vm.wr16(rec + 0x2A, vm.DIRECT_PAGE)
			vm.wr16(rec + 0x06, 1)
			vm.wr16(rec + 0x08, 0)
			vm.wr16(rec + 0x04, 4)
			vm.wr16(rec + 0x0C, 4)
			vm.wr16(rec + 0x0A, 4)
			var opened: Dictionary = vm.host(0x8CB051, {"open_mode": 4, "record": rec})
			var record: int = int(opened.get("record", rec))
			vm.wr16(record + 0x12, open_bit | vm.rd16(record + 0x12))
		0x51:       # 8C:DDF3 (DB = $80): text: record $034D, word
			vm.wr16(0x8E, 0x034D)
			vm.host(0x8CD0B8, {"text": vm.rw()}, [0x8E])
			vm.host(0x8CA198, {"record": vm.rd16(0x8E)})
		0x55:       # 8C:DD71 (DB = $80): run-wait pair on record $034D
			var shown: Dictionary = vm.host(0x8CB1AC, {"record": 0x034D})
			vm.host(0x8CC920, {"record": int(shown.get("record", 0x034D))})
		0x5D:       # 8C:E200: cell-list limit: list = fetch, limit = $7F when the $2258 bit (word) is set, else 0
			var lst: int = _fetch(vm)
			var w5d: int = vm.rw()
			var bit_set: bool = (int(vm.mask_set[w5d & 7]) & vm.rd16((0x2258 + (w5d >> 3)) & 0xFFFF)) != 0
			vm.host(0x90A372, {"limit": 0x7F if bit_set else 0, "list": lst})
		0x62:       # 8C:E3D0: zone animation retarget: byte, word, word into dp $06/$0A/$0C
			vm.wr16(0x06, vm.rb())
			vm.wr16(0x0A, vm.rw())
			var w62: int = vm.rw()
			vm.wr16(0x0C, w62)
			vm.host(0x90A2A7, {"retarget_word": w62}, [0x06, 0x0A, 0x0C])
		0x6D, 0x6F:   # 8C:DE18 / DE11: move relative to the entity's position cells, fetched offsets * 16
			vm.wr16(0x12, 0 if op == 0x6D else 1)
			var e6: int = _fetch_obj(vm)
			var dx: int = (_fetch(vm) << 4) & 0xFFFF
			var dy: int = (_fetch(vm) << 4) & 0xFFFF
			vm.wr16(0x48, dy)
			vm.wr16(0x46, dx)
			vm.wr16(0x46, (vm.rd16(e6 + 0x1A) + dx) & 0xFFFF)
			vm.wr16(0x48, (vm.rd16(e6 + 0x1C) + dy) & 0xFFFF)
			_move_tail(vm)
		0x6E:       # 8C:DE49: move to cells (bytes * 8)
			vm.wr16(0x12, 1)
			_fetch_obj(vm)
			vm.wr16(0x46, vm.rb() << 3)
			vm.wr16(0x48, vm.rb() << 3)
			_move_tail(vm)
		0x74, 0x75, 0x76, 0x77:   # 8C:E2E0 / E2F6 / E302 / E2EA: entity +$22 := D / 8 / $0C / 4
			var e7: int = _fetch_obj(vm)
			vm.wr16(e7 + 0x22, {0x74: vm.DIRECT_PAGE, 0x75: 8, 0x76: 0x0C, 0x77: 4}[op])
		0x7A:       # 8C:E48F: word [fetch] := fetch
			var a7a: int = _fetch(vm)
			vm.wr16(a7a, _fetch(vm))
		0x82:       # 8C:E610: the four screen-designation shadows to the PPU, the $0B29 flag
			if Rows.on:
				Rows.event("screen_set", 0x8CE610, 0x7E235B, PackedByteArray([vm.rd8(0x235B), vm.rd8(0x235C),
						vm.rd8(0x235D), vm.rd8(0x235E)]))
			vm.io_write(0x00212C, 1, vm.rd8(0x235B))
			vm.io_write(0x00212D, 1, vm.rd8(0x235C))
			vm.io_write(0x002131, 1, vm.rd8(0x235D))
			vm.io_write(0x002130, 1, vm.rd8(0x235E))
			vm.wr8(0x0B29, vm.rd8(0x0B29) & 0xFE)
			if (vm.rd8(0x22EA) & 0x80) != 0:
				vm.wr8(0x0B29, 1)
		0x91:       # 8C:E051: gated engine calls, then the pause latch := fetch & $F
			var pause: int = vm.rd16(0x0105)
			if (pause & 0x8000) != 0:
				vm.host(0x9094B0, {"pause": pause})
				vm.wr16(0x0106, 0)
			elif (pause & 0x0F00) == 0:
				var settled: Dictionary = vm.host(0x8085D8, {"pause": pause})
				vm.host(0x9094B0, {"pause": int(settled.get("settle_word", pause))})
				vm.wr16(0x0106, 0)
			var latch: int = _fetch(vm) & 0x0F
			vm.wr16(0x0B8B, latch)
			vm.wr16(0x0106, latch)
		0x95:       # 8C:E821: object call with a fetched value
			_fetch_obj(vm)
			var amount: int = _fetch(vm)
			vm.host(0x8FC03A, {"amount": amount, "object": vm.rd16(0x4C)})
		0x9A:       # 8C:EAD0 (DB = $80): sub-mode call; the font record offset = the word at 8C:EAE7 + fetch
			var x9a: int = _fetch(vm)
			vm.host(0x8CA144, {"font": vm.rom16(0x8CEAE7 + x9a)})
		0xA3:       # 8C:D789: synchronous call through the directory at 93:8000 (index byte)
			var b: int = vm.rb()
			vm.wr16(0x02, b)
			var s: int = (b << 1) + b
			s += vm.rom16(0x938008)
			var c1: int = 1 if s > 0xFFFF else 0
			s = (s & 0xFFFF) + vm.rom16(0x938000) + c1
			var xa3: int = s & 0xFFFF
			vm.wr16(0x26, vm.rom16(0x938000 + xa3))
			vm.wr16(0x28, vm.rom16(0x938002 + xa3) & 0xFF)
			_call_tail(vm)
		0xA5, 0xA6:   # 8C:D745 / D729: synchronous call relative to this program (byte | $FF00, or word)
			var here: int = (vm.ptr_lo - 1) & 0xFFFF
			var off: int = (vm.rb() | 0xFF00) if op == 0xA5 else vm.rw()
			vm.wr16(0x02, off)
			vm.wr16(0x2E, here)
			var bk: int = ((vm.ptr_bank | (vm.rd8(0x85) << 8)) - 0x93) & 0xFFFF
			var odd: int = bk & 1
			vm.wr16(0x28, bk >> 1)
			var base: int = (here | 0x8000) if odd == 1 else (here & 0x7FFF)
			var sm: int = base + off
			var cy: int = 1 if sm > 0xFFFF else 0
			vm.wr16(0x26, sm & 0xFFFF)
			vm.wr16(0x28, ((bk >> 1) + 0xFFFF + cy) & 0xFFFF)
			_call_tail(vm)
		0xAB:       # 8C:ECB2: JML 80:84C9 -- leaves the VM (the attract cycle's end)
			vm.host(0x8084C9, {})
			vm.suspended = "far_jump"
			vm.skip_save = true
			vm.vmx_continue_slot = false
		0xBF:       # 8C:DEB3: object calls by mask 2 (the second title object)
			_object_mask_calls(vm, 2)
		0xBD:       # 8C:DEAE (port-107): object calls by mask 1 (the boy: 8F:CCE2 ends his scripted move)
			_object_mask_calls(vm, 1)
		0xC1:       # 8C:DEB8: end the scripted move of the boy and dog, through the same mask dispatcher.
			_object_mask_calls(vm, 3)
		0x52:       # 8C:DD87 (DB = $80, port-108): a message: unless messages are held (7E:23D3) or the record is open
			# (7E:0B2B bit 15), a pending run finishes first (8C:C8B9); the word selects the text (8C:D0F6, packed text
			# into the rotating buffer) and its pointer joins the text log (8C:C8E4)
			if vm.rd16(0x23D3) == 0 and not (vm.rd16(0x0B2B) & 0x8000):
				_finish_text_run(vm)
			vm.host(0x8CD0F6, {"text": vm.rw()})
			vm.host(0x8CC8E4, {})
		0x5A:       # 8C:E290 -> 8C:C9A5 (port-108): the text record opens (8C:C906: a pending run first shown out through
			# the box close on $034D), a pending run finishes (8C:C8B9); then, while a message is shown (7E:0B79 bit 6),
			# a nested pass per frame
			if vm.rd16(0x0B2B) & 0x7FFF:
				vm.host(0x8CB1AC, {"record": 0x034D})
			vm.wr16(0x0B2B, vm.rd16(0x0B2B) | 0x8000)
			_finish_text_run(vm)
			if vm.rd16(0x0B79) & 0x0040:
				vm.host(0x8CC9BA, {})
		0x5B:       # 8C:E296 -> 8C:C9CC (port-108): unless a message is shown (7E:0B79 bit 6), a nested pass per frame
			# while one is going (bit 7), then the text record closes (8C:C920)
			if not (vm.rd16(0x0B79) & 0x0040):
				vm.host(0x8CC9D4, {})
				vm.host(0x8CC920, {"record": vm.dp7e})
		0x6C:       # 8C:DE50 (port-108): the fetched object moves to two byte coordinates times 8 (mode 0, the move tail)
			vm.wr16(0x12, 0)
			_fetch_obj(vm)
			vm.wr16(0x46, vm.rb() << 3)
			vm.wr16(0x48, vm.rb() << 3)
			_move_tail(vm)
		0xBC:       # 8C:DF04 (port-108): the boy halts (8F:CD0D: his track released, halt flag +$10 bit 5)
			vm.wr16(0x4C, 0x4E89)
			vm.host(0x8FCD0D, {"object": 0x4E89}, [0x4C])
		0xAA:       # 8C:EBF0 (port-157): the party's lasting status effects end: 91:B896 with the carry set (its 91:B93C
			# form, dp $12 the count of effects ended) on the boy, then on the dog; the slot goes on (SEC). With
			# 7E:23C7 set the flag clears first and the clear-carry form runs (91:B8A1): no recording reaches it.
			if vm.rd16(0x23C7) != 0:
				vm.stop("8C:EC07 op AA with 7E:23C7 set (91:B896's clear-carry form) not transcribed")
				return true
			for member in [0x4E89, 0x4F37]:
				vm.wr16(0x12, 0)
				for effect in [0x0046, 0x004C, 0x0052, 0x0058]:
					if vm.rd16(member + effect) != 0xFFFF:
						vm.stop("91:B93C a party member's status effect ending on op AA not transcribed")
						return true
		_:
			return false
	return true


## 8C:C8B9 (port-108): a text run still pending (7E:0B2B low bits) is shown out through the box close on record
## $034D (8C:B1AC); the text log's read and write ends restart and the pending bits clear (bit 15 stays).
static func _finish_text_run(vm) -> void:
	if vm.rd16(0x0B2B) & 0x7FFF:
		vm.host(0x8CB1AC, {"record": 0x034D})
	vm.wr16(0x0B2F, 0)
	vm.wr16(0x0B31, 0)
	vm.wr16(0x0B2B, vm.rd16(0x0B2B) & 0x8000)


## the fetch evaluator as a call: its result
static func _fetch(vm) -> int:
	return vm.fetch()


## 8C:F08F: fetch, STA $4C (the selected object)
static func _fetch_obj(vm) -> int:
	var v: int = _fetch(vm)
	vm.wr16(0x4C, v)
	return v


## 8C:E11A: definition select (handed the word the opcode loaded last), then create (flags bit 15 clear) or the
## alternate path; the created handle to $0341
static func _object_tail(vm, last_word: int) -> void:
	vm.host(0x8FA8E4, {"last_word": last_word}, [0x02, 0x08, 0x46, 0x48])
	var spawn_flags: int = vm.rd16(0x08)
	if (spawn_flags & 0x8000) != 0:
		vm.host(0x8FDE42, {"spawn_flags": spawn_flags}, [0x02, 0x08, 0x46, 0x48])
	else:
		var created: Dictionary = vm.host(0x8FB045, {"spawn_flags": spawn_flags}, [0x02, 0x08, 0x46, 0x48])
		vm.wr16(0x0341, int(created.get("object", 0)))


## 8C:E41E: the positional call of opcodes 42 (and 43's engine sites)
static func _position_tail(vm) -> void:
	var obj: int = vm.rd16(0x4C)
	if (vm.rd16(obj + 0x10) & 8) != 0:
		return
	var position_word: int = vm.rd16(0x23DB)
	if (position_word & 0x8000) != 0:
		vm.host(0x8FC266, {"position_word": position_word, "object": obj}, [0x46, 0x48])
		return
	vm.wr16(0x44, position_word)
	vm.wr16(0x23DB, 0xFFFF)
	vm.host(0x8FC279, {"position_word": 0xFFFF, "object": obj}, [0x44, 0x46, 0x48])


## 8C:DE8F: the move tail: entities below $4E89 with +$2A clear do not move
static func _move_tail(vm) -> void:
	var obj: int = vm.rd16(0x4C)
	if obj < 0x4E89 and vm.rd16(obj + 0x2A) == 0:
		return
	var mode: int = vm.rd16(0x12)
	if mode != 0:
		vm.host(0x8FAA84, {"wake": 0, "mode": mode}, [0x46, 0x48, 0x4C])
	else:
		vm.host(0x8FAA33, {"wake": 0, "mode": mode}, [0x46, 0x48, 0x4C])


## Opcode 71's facing (8C:E31E): the first object turns toward the second (8C:E334, _face_toward) and the second
## takes the opposite direction.
static func _face_pair(vm, first: int, second: int) -> void:
	var direction := _face_toward(vm, first, second)
	vm.wr16(second + 0x22, direction ^ 8)


## 8C:E334: wrapped coordinate differences of the objects `first` (X) and `second` (Y) into dp $12 (x), $14 (its
## magnitude) and $1A (y); the larger magnitude selects the axis (ties select vertical), and the first object's
## direction (+$22) points toward the second. Returns the direction (the original leaves it in A).
static func _face_toward(vm, first: int, second: int) -> int:
	var dx: int = (vm.rd16(first + 0x1A) - vm.rd16(second + 0x1A)) & 0xFFFF
	var dy: int = (vm.rd16(first + 0x1C) - vm.rd16(second + 0x1C)) & 0xFFFF
	var ax: int = ((-dx) & 0xFFFF) if (dx & 0x8000) != 0 else dx
	var ay: int = ((-dy) & 0xFFFF) if (dy & 0x8000) != 0 else dy
	vm.wr16(0x12, dx)
	vm.wr16(0x14, ax)
	vm.wr16(0x1A, dy)
	var direction: int
	if ((ay - ax) & 0x8000) != 0:
		direction = 4 if (dx & 0x8000) != 0 else 12
	else:
		direction = 8 if (dy & 0x8000) != 0 else 0
	vm.wr16(first + 0x22, direction)
	return direction


## 8C:DEC4: object calls by mask (8: the slot's linked object, 1: $4E89, 2: $4F37)
static func _object_mask_calls(vm, mask: int) -> void:
	vm.wr16(0x02, mask)
	var calls: int = mask
	if (mask & 8) != 0:
		var linked: int = vm.rd16(vm.dp7e + 0x0D)
		if linked != 0:
			vm.wr16(0x4C, linked)
			vm.host(0x8FCCE2, {"object": linked}, [0x4C])
			calls = vm.rd16(0x02)
	if (calls & 1) != 0:
		vm.wr16(0x4C, 0x4E89)
		vm.host(0x8FCCE2, {"object": 0x4E89}, [0x4C])
		calls = vm.rd16(0x02)
	if (calls & 2) != 0:
		vm.wr16(0x4C, 0x4F37)
		vm.host(0x8FCCE2, {"object": 0x4F37}, [0x4C])


## 8C:D62D
static func _op2e(vm) -> void:
	var slot: int = vm.dp7e
	var waited: int = _fetch(vm)
	vm.vmx_continue_slot = false
	if waited >= 0x2000:
		var track: int = vm.rd16(waited + 0x6C)
		if (track & 0x8000) == 0 and vm.rd16(track + 0x3C18) == slot:
			vm.wr16(track + 0x3C1A, 0x10)
			vm.wr16(slot + 5, 0x10)
			vm.wr16(slot + 3, 6)
			return
		var fl: int = vm.rd16(waited + 0x10)
		if (fl & 0x0100) == 0 or (fl & 0x0040) == 0 or (fl & 0x2001) != 0:
			return
		if vm.rd16(waited + 0x88) != 0:
			return
		vm.wr16(waited + 0x88, slot)
		vm.wr16(waited + 0x8A, 0x20)
		vm.wr16(slot + 5, 0x20)
		vm.wr16(slot + 3, 6)
		return
	if (waited & 0x0100) != 0:
		var n: int = waited & 0xFF
		if n >= vm.rd16(0x0FB0):
			return
		vm.wr16(slot + 5, n)
		vm.wr16(slot + 3, 0x0A)
		return
	if waited == 1:
		var counter: int = vm.rd16(0x2429)
		if (counter & 0x8000) != 0:
			return
		vm.wr16(slot + 5, counter)
		vm.wr16(slot + 3, 8)
	elif waited == 2:
		# 8C:D6A1 (port-106): the camera wait: the slot keeps the camera bytes dp $BF / $C1 in its +5 / +6 bytes and
		# takes state $0C (the scheduler's camera wait 8C:D44A, pass/landed.gd _vm_wait_camera, runs it on once the
		# bytes stop changing)
		vm.wr8(slot + 5, vm.rd8(0xBF))
		vm.wr8(slot + 6, vm.rd8(0xC1))
		vm.wr16(slot + 3, 0x0C)


## 8C:D7C3 with the allocator 8C:D2FD: a new slot from dp $26 (word) / $28 (byte), linked to this one, taking
## this slot's queue place; the caller leaves the scheduler (carry clear)
static func _call_tail(vm) -> void:
	var s: int = vm.slot_alloc_dp()
	if s == 0:
		return
	var y: int = vm.dp7e
	vm.wr16(s + 0x0B, y)
	var lk: int = vm.rd16(y + 0x0D)
	vm.wr16(s + 0x0D, lk)
	if lk != 0:
		vm.wr16(lk + 0x3E, vm.rd16(lk + 0x3E) + 1)
	vm.wr16(0x2F28 + vm.dp80, s)
	vm.dp80 -= 2
	vm.wr16(0x0080, vm.dp80)
	vm.emit("thread_spawn", [vm.rd16(0x26), vm.rd16(0x28), s, "call"])
	vm.vmx_continue_slot = false
