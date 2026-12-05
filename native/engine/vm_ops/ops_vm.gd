## ops_vm.gd — the event VM's opcode handlers entered one at a time, on an engine host's memory (mission port-213).
##
## The landed VM (vm/vm.gd with the handlers of vm/handlers.gd) runs on the pass host through pass/vm_adapter.gd:
## every cell read and store goes to the host's WRAM, and the fetch evaluator is the pass host's readable one
## (pass/vm_fetch.gd `land_fetch`), which keeps its accumulator and sign words in dp $02 / $04 and its other
## scratch where the original keeps them. This file seats that VM on a host at a handler's entry instead of at the
## slot loop: the direct-page cells the loop holds in members are read from the host ($7E the slot, $80 / $86 the
## queue indices, $82..$84 the program pointer, already past the opcode byte) and put back after the handler ran.
## One entry function per handler entry below, each named by what its handler does; none of them is wired into
## the playthrough (the slot loop keeps calling the handlers through the adapter).
extends "res://engine/pass/vm_adapter.gd"

const Records = preload("res://engine/vm_ops/records.gd")
const Routines = preload("res://engine/vmhost/routines.gd")

const DP_SLOT := 0x7E
const DP_QUEUE_INDEX := 0x80
const DP_PROGRAM := 0x82
const DP_PROGRAM_BANK := 0x84
const DP_QUEUE_END := 0x86

## Where the evaluator's operand stack starts: scratch on the stack page, below the handler's own stack frame
## (the original pushes it below the JSL's return bytes; nothing above the entry stack pointer is touched).
const OPERAND_STACK_TOP := 0x1F80


func _init(host = null) -> void:
	if host == null:
		return
	bind(host)
	h.set_meta("free", true)        # no recorded engine calls: every engine call runs on its native host
	dp7e = rd16(DP_SLOT)
	dp80 = rd16(DP_QUEUE_INDEX)
	dp86 = rd16(DP_QUEUE_END)
	ptr_lo = rd16(DP_PROGRAM)
	ptr_bank = rd8(DP_PROGRAM_BANK)


## One expression from the program through the pass host's fetch evaluator 8C:EE44; the program pointer is the
## evaluator's own cursor (dp $82..$84) while it runs.
func fetch() -> int:
	h.store(0x7E0000 | DP_PROGRAM, ptr_lo, 2)
	h.store(0x7E0000 | DP_PROGRAM_BANK, ptr_bank, 1)
	var data_bank := 0x80 if DB80_OPS.has(cur_op) else 0x7E
	var got: Dictionary = h.land_fetch(OPERAND_STACK_TOP, data_bank, vmx_dispatch_word >> 8)
	ptr_lo = rd16(DP_PROGRAM)
	ptr_bank = rd8(DP_PROGRAM_BANK)
	if not h.errors.is_empty():
		stop("fetch evaluator: %s" % str(h.errors[h.errors.size() - 1]))
	return int(got.word)


## The handler of opcode `op` as the slot loop runs it (vm/handlers.gd, then the adapter's engine arm), the moved
## direct-page cells back in the host afterwards. Returns the handler's verdict: whether the thread stays in its
## slot's loop (the original's carry).
func _handle(op: int) -> bool:
	cur_op = op
	vmx_dispatch_word = (op << 1) & 0xFFFF
	vmx_continue_slot = true
	var ev_n := events.size()
	if not Handlers.run(self, op):
		stop("opcode %02X has no handler" % op)
	if stopped.is_empty():
		_engine_arm(op, ev_n)
	_put_back()
	return vmx_continue_slot


## The members the handler moved go back to their direct-page cells; a VM stop becomes the host's error.
func _put_back() -> void:
	if rd16(DP_PROGRAM) != ptr_lo:
		wr16(DP_PROGRAM, ptr_lo)
	if rd8(DP_PROGRAM_BANK) != ptr_bank:
		wr8(DP_PROGRAM_BANK, ptr_bank)
	if rd16(DP_SLOT) != (dp7e & 0xFFFF):
		wr16(DP_SLOT, dp7e & 0xFFFF)
	if rd16(DP_QUEUE_INDEX) != (dp80 & 0xFFFF):
		wr16(DP_QUEUE_INDEX, dp80 & 0xFFFF)
	if rd16(DP_QUEUE_END) != (dp86 & 0xFFFF):
		wr16(DP_QUEUE_END, dp86 & 0xFFFF)
	if not stopped.is_empty():
		h.errors.append("event VM: %s" % str(stopped.get("reason", "")))


## 8C:D4B5 - start an effect from the program (opcode 9E): the source object (dp $4C), the effect kind and its base
## value are fetched, then the list of target words up to a zero. Kinds 2 and $16 spread over the targets: one effect
## record (91:9777) takes the list, and each further target is moved into a record of its own; every other kind takes
## one effect task (91:9759) and the list ends with a zero word. Each record gets its strength (91:ACF7), its state
## pair from the kind's table entry and the kind's text pointer logged (8C:C8E4). No free record or task: the code
## runs on into the operand reader 8C:D5E2.
func start_effect() -> bool:
	cur_op = 0x9E
	vmx_dispatch_word = 0x013C
	vmx_continue_slot = true
	wr16(0x3BC1, 0)
	var source: int = Handlers._fetch_obj(self) & 0xFFFF
	var kind: int = fetch()
	var base: int = fetch()
	var spread: bool = kind == 0x0002 or kind == 0x0016
	var record: int = Records.free_effect_record(h) if spread else Records.free_effect_task(h)
	if record == 0:
		_read_past_operands()
		_put_back()
		return true
	var cursor := record
	while true:
		var target: int = fetch()
		if target == 0:
			break
		if target == rd16(0x3BC1):
			continue
		wr16(cursor + 0x2E, target)
		cursor += 2
	if not spread:
		wr16(cursor + 0x2E, 0)
	wr16(0x02, base)
	wr16(0x4C, source)
	Records.effect_strength(h, record)
	_effect_text(record, kind)
	if spread:
		_spread_targets(record, kind)
	_put_back()
	return true


## 8C:D5E2, where 8C:D4B5 runs on when no record is free: an object (dp $4C) and two expressions are fetched, then
## expressions up to a zero.
func _read_past_operands() -> void:
	Handlers._fetch_obj(self)
	fetch()
	fetch()
	while fetch() != 0:
		pass


## A new effect record's state pair from the kind's table entry (91:973E) and the kind's text pointer ($22..$24, bank
## $C5) logged (8C:C8E4).
func _effect_text(record: int, kind: int) -> void:
	wr16(0x22, h.rom16(0xC5062B + kind))
	wr16(0x24, 0x00C5)
	Records.load_state_pair(h, h.rom16(0xC505FD + kind), record)
	Routines.new(h).log_text_pointer()


## Kinds 2 and $16: every target after the first leaves the record's list for a record of its own (91:9777): the
## target, the source (dp $4C) at +$28 and the record's strength at +$2A, its list ended; until no record is free.
func _spread_targets(record: int, kind: int) -> void:
	wr16(0x10, record)
	var strength: int = rd16(record + 0x2A)
	wr16(0x0E, strength)
	var at := record
	while rd16(at + 0x30) != 0:
		var own: int = Records.free_effect_record(h)
		if own == 0:
			break
		wr16(own + 0x2E, rd16(at + 0x30))
		wr16(own + 0x30, 0)
		wr16(own + 0x28, rd16(0x4C))
		wr16(own + 0x2A, rd16(0x0E))
		wr16(at + 0x30, 0)
		_effect_text(own, kind)
		at += 2


## 8C:D84E - jump by the following 16-bit offset when the fetched expression is not zero (opcode 08).
func jump_if_true() -> bool:
	return _handle(0x08)


## 8C:D85D - jump by the following 16-bit offset when the fetched expression is zero (opcode 09).
func jump_if_false() -> bool:
	return _handle(0x09)


## 8C:DB9C - store the fetched expression into a word of the slot's local cells (opcodes 1A and 1E).
func set_slot_word() -> bool:
	return _handle(0x1A)


## 8C:DBB5 - store the fetched expression into a word of the variable page at $2834 (opcodes 19 and 1D).
func set_page_b_word() -> bool:
	return _handle(0x19)


## 8C:DBBA - store the fetched expression into a word of the variable page at $2258 (opcodes 18 and 1C).
func set_page_a_word() -> bool:
	return _handle(0x18)


## 8C:DBED - store the fetched expression into a byte of the variable page at $2258 (opcodes 10 and 14).
func set_page_a_byte() -> bool:
	return _handle(0x10)


## 8C:DC05 - set or clear a bit of the slot's own flag bytes (opcode 0E): the operand byte names the bit (low three
## bits) and the byte (the rest, from the slot's +$0F); the fetched expression decides (not zero sets the bit).
func set_slot_bit() -> bool:
	cur_op = 0x0E
	vmx_dispatch_word = 0x001C
	vmx_continue_slot = true
	var which: int = rb()
	var cell: int = (((which & 0xF8) >> 3) + dp7e + 0x0F) & 0xFFFF
	var bit: int = which & 7
	if fetch() != 0:
		wr8(cell, rd8(cell) | int(mask_set[bit]))
	else:
		wr8(cell, rd8(cell) & int(mask_clear[bit]))
	_put_back()
	return true


## 8C:DC17 - set or clear a bit of the $2834 variable page by the fetched value (opcode 0D).
func set_page_b_bit() -> bool:
	return _handle(0x0D)


## 8C:DC27 - set or clear a bit of the $2258 variable page by the fetched value (opcode 0C).
func set_page_a_bit() -> bool:
	return _handle(0x0C)


## 8C:DE11 - move an entity to its position plus fetched cell offsets, the arrival mode set (opcode 6F).
func move_entity_relative_mode() -> bool:
	return _handle(0x6F)


## 8C:DE18 - move an entity to its position plus fetched cell offsets (opcode 6D).
func move_entity_relative() -> bool:
	return _handle(0x6D)


## 8C:DE76 - the fetched object moves to fetched coordinates in the move tail's mode 1 (opcode 73).
func move_object_to() -> bool:
	return _handle(0x73)


## 8C:DE71 - the fetched object moves to fetched coordinates in the move tail's mode 0 (opcode 9D; 8C:DE76 is the
## same with mode 1).
func move_object_to_mode0() -> bool:
	cur_op = 0x9D
	vmx_dispatch_word = 0x013A
	vmx_continue_slot = true
	Handlers._fetch_obj(self)
	wr16(0x46, fetch())
	wr16(0x48, fetch())
	wr16(0x12, 0)
	Handlers._move_tail(self)
	_put_back()
	return vmx_continue_slot


## 8C:E134 - the fetched object (dp $4C) loses a life (+$3E) and is released (8F:B28F) (opcode 9B).
func release_fetched_object() -> bool:
	cur_op = 0x9B
	vmx_dispatch_word = 0x0136
	vmx_continue_slot = true
	var obj: int = Handlers._fetch_obj(self) & 0xFFFF
	wr16(obj + 0x3E, (rd16(obj + 0x3E) - 1) & 0xFFFF)
	h.release_object(obj)                      # 8F:B28F (objpass.gd)
	_put_back()
	return true


## 8C:E868 - the fetched object (dp $4C), when it has health (+$2A) and is not shielded (+$10 bit 12), takes the
## second fetched value into its running total, marked struck (8F:C103) (opcode BB).
func strike_object() -> bool:
	cur_op = 0xBB
	vmx_dispatch_word = 0x0176
	vmx_continue_slot = true
	_strike_fetched(false)
	_put_back()
	return true


## 8C:E831 - opcode 92: a pending strike latch ($23D5) runs the struck form (8C:E868's body, the latch cleared);
## else the fetched object (dp $4C), when it has health and is not shielded, takes the second fetched value into its
## running total marked hit (8F:C0B6) -- first scaled as an attack power against it (8F:C002) when the power latch
## ($23D7) is set, which it clears.
func hit_object() -> bool:
	cur_op = 0x92
	vmx_dispatch_word = 0x0124
	vmx_continue_slot = true
	var latch: int = rd16(0x23D5)
	wr16(0x23D5, 0)
	_strike_fetched(latch == 0)
	_put_back()
	return true


## The body 8C:E831 and 8C:E868 share from the object fetch on: `hit` picks 8C:E831's marking (with the power latch),
## else 8C:E868's.
func _strike_fetched(hit: bool) -> void:
	var obj: int = Handlers._fetch_obj(self) & 0xFFFF
	fetch()
	if rd16(obj + 0x2A) == 0 or (rd16(obj + 0x10) & 0x1000) != 0:
		return
	if not hit:
		Records.add_to_total_marking_struck(h, obj, rd16(0x02))
		return
	if rd16(0x23D7) != 0:
		wr16(0x23D7, 0)
		wr16(0x02, h.damage_from_power(rd16(0x02), obj) & 0xFFFF)
	Records.add_to_total_marking_hit(h, obj, rd16(0x02))


## 8C:E887 - the fetched object (dp $4C), when it has health (+$2A), adds the second fetched value to its running
## total (8F:C0C7) (opcode 93).
func add_to_object_total() -> bool:
	cur_op = 0x93
	vmx_dispatch_word = 0x0126
	vmx_continue_slot = true
	var obj: int = Handlers._fetch_obj(self) & 0xFFFF
	var amount: int = fetch()
	if rd16(obj + 0x2A) != 0:
		Records.add_to_total(h, obj, amount)
	_put_back()
	return true


## 8C:E007 - the pause with the camera on the target point (opcode 26).
func pause_with_camera() -> bool:
	return _handle(0x26)


## 8C:E051 - the gated engine calls, then the pause latch takes the fetched value's low four bits (opcode 91).
func set_pause_latch() -> bool:
	return _handle(0x91)


## 8C:E09B - an object from the definition table at fetched coordinates (opcode A2).
func object_at_coordinates() -> bool:
	return _handle(0xA2)


## 8C:E161 - an entity pair, or the argument-park pair, from fetched values (opcode 3F).
func entity_pair() -> bool:
	return _handle(0x3F)


## 8C:E1CC - the cell list's limit from a fetched list and limit (opcode 5C).
func cell_list_limit() -> bool:
	return _handle(0x5C)


## 8C:E200 - the cell list's limit from a fetched list, $7F when a page bit is set, else zero (opcode 5D).
func cell_list_limit_by_bit() -> bool:
	return _handle(0x5D)


## 8C:E40E - an object called at fetched coordinates: the object into dp $4C, x into $46, y into $48, then the
## position tail (opcode 43).
func object_at_position() -> bool:
	cur_op = 0x43
	vmx_dispatch_word = 0x0086
	vmx_continue_slot = true
	wr16(0x4C, fetch())
	var px: int = fetch()
	wr16(0x46, px)
	wr16(0x48, fetch())
	Handlers._position_tail(self)
	_put_back()
	return vmx_continue_slot


## 8C:E48F - store the second fetched word at the address the first fetched word names (opcode 7A).
func store_word_at() -> bool:
	return _handle(0x7A)


## 8C:E67C - send the fetched sound command value (opcode 86).
func sound_command() -> bool:
	return _handle(0x86)


## 8C:E696 - send sound command $2A with the whole fetched word (opcode 87).
func sound_command_word() -> bool:
	return _handle(0x87)


## 8C:E6B6 - append a ROM-mapped item and its fetched price to the shop list (opcode 89).
func append_shop_item() -> bool:
	return _handle(0x89)


## 8C:E811 - the fetched object (dp $4C) shows the second fetched value as a status number (8F:C02F) (opcode 94).
func show_object_number() -> bool:
	cur_op = 0x94
	vmx_dispatch_word = 0x0128
	vmx_continue_slot = true
	Handlers._fetch_obj(self)
	var value: int = fetch()
	Records.show_status_number(h, rd16(0x4C), value)
	_put_back()
	return true


## 8C:E9A2 - the leader passes to the other party member (8C:F5A8) unless the fetched record already leads (opcode 98).
func switch_leader_to() -> bool:
	cur_op = 0x98
	vmx_dispatch_word = 0x0130
	vmx_continue_slot = true
	if fetch() != rd16(0x0F44):
		Small.pass_switch_leader(h)
	_put_back()
	return true


## 8C:E821 - an object call with a fetched value (opcode 95).
func object_call_value() -> bool:
	return _handle(0x95)


## 8C:E8B2 - one palette fade step from seven fetched values (opcode 97).
func palette_fade_step() -> bool:
	return _handle(0x97)


## 8C:EAD0 - the sub-mode call with the font record offset from the fetched value (opcode 9A).
func sub_mode_call() -> bool:
	return _handle(0x9A)


## 8C:EC1C - spawn an object from eight fetched values (opcode B5).
func spawn_object() -> bool:
	return _handle(0xB5)


## 8C:E4B1 - the shared body of the shop opcodes 78 and 79: the fetched list and its entries (opcode 78).
func shop_list() -> bool:
	cur_op = 0x78
	vmx_dispatch_word = 0x00F0
	vmx_continue_slot = true
	_op78()
	_put_back()
	return vmx_continue_slot


## 8C:E557 - the shop list (8C:E4B1), then the wait for the shop to close (opcode 79).
func shop_list_and_wait() -> bool:
	cur_op = 0x79
	vmx_dispatch_word = 0x00F2
	vmx_continue_slot = true
	_op78()
	if stopped.is_empty():
		_op79_wait()
	_put_back()
	return vmx_continue_slot
