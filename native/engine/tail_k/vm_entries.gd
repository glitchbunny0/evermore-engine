## vm_entries.gd — the event VM's opcode handler entries for the 8C:E2E0..8C:E841 tail (mission port-234, tail K).
##
## The landed VM (vm/vm.gd with vm/handlers.gd, seated on the pass host through vm_ops/ops_vm.gd, which extends
## pass/vm_adapter.gd) already holds the readable logic of these opcodes: the operand fetch evaluator 8C:EE44, the
## object/zone/text engine calls through the adapter's host seam, and the readable callees the original jumps to
## (8C:E334 the facing, 8F:AEF9 the collision probe, 8F:C002 / 8F:C0B6, a struck-object duo, 90:989C / 90:9893 the
## camera shake, 8C:C906 / 8C:C920 the text record). This file gives each head a thin entry transcribed from the
## ROM's own routine — the registers and direct-page cells the original uses, in its order — and calls those landed
## models instead of copying them (the arms of the opcode-78 and A9 dispatch tables live in object_arms.gd, the
## formula screen heads 8C:E376 / 8D:B738 keep their set-aside stops in chain/formula_screen.gd). Nothing here is
## wired into the playthrough: the recorded-call check drives these entries.
extends "res://engine/vm_ops/ops_vm.gd"

const HUB_HELPERS = preload("res://engine/hub/helpers.gd")
const CAMERA_MODES = preload("res://engine/tail_f/camera_modes.gd")


## 8C:E2E0 - the fetched object's walk-state word (+$22) takes the direct page register, zero in these calls
## (opcode 74): the object comes from the fetch evaluator (8C:F08F, dp $4C and Y), TDC transfers D to A.
func set_object_walk_state_zero() -> bool:
	cur_op = 0x74
	vmx_dispatch_word = 0x00E8
	var slot: int = Handlers._fetch_obj(self) & 0xFFFF
	wr16(slot + 0x22, 0)
	_put_back()
	return true


## 8C:E2EA - the fetched object's walk-state word (+$22) takes constant four (opcode 77).
func set_object_walk_state_four() -> bool:
	cur_op = 0x77
	vmx_dispatch_word = 0x00EE
	var slot: int = Handlers._fetch_obj(self) & 0xFFFF
	wr16(slot + 0x22, 4)
	_put_back()
	return true


## 8C:E2F6 - the fetched object's walk-state word (+$22) takes the constant eight (opcode 75).
func set_object_walk_state_eight() -> bool:
	cur_op = 0x75
	vmx_dispatch_word = 0x00EA
	var slot: int = Handlers._fetch_obj(self) & 0xFFFF
	wr16(slot + 0x22, 8)
	_put_back()
	return true


## 8C:E302 - the fetched object's walk-state word (+$22) takes the constant twelve (opcode 76).
func set_object_walk_state_twelve() -> bool:
	cur_op = 0x76
	vmx_dispatch_word = 0x00EC
	var slot: int = Handlers._fetch_obj(self) & 0xFFFF
	wr16(slot + 0x22, 0x0C)
	_put_back()
	return true


## 8C:E30E - two objects, handed over by each fetch ( (8C:F08F twice, object one pushed and popped into X)
## face one another: object one turns toward the second (8C:E334, handlers.gd _face_toward) and nothing is stored
## into the second (opcode 70).
func face_first_toward_second() -> bool:
	cur_op = 0x70
	vmx_dispatch_word = 0x00E0
	var first: int = Handlers._fetch_obj(self) & 0xFFFF
	var second: int = Handlers._fetch_obj(self) & 0xFFFF
	Handlers._face_toward(self, first, second)
	_put_back()
	return true


## 8C:E31E - the two fetched objects face one another (8C:E334, handlers.gd _face_pair): object one turns toward
## the second and the second takes the opposite direction (+$22 := direction EOR 8) (opcode 71).
func face_pair_opposite() -> bool:
	cur_op = 0x71
	vmx_dispatch_word = 0x00E2
	var first: int = Handlers._fetch_obj(self) & 0xFFFF
	var second: int = Handlers._fetch_obj(self) & 0xFFFF
	Handlers._face_pair(self, first, second)
	_put_back()
	return true


## 8C:E3D0 - the zone animation retarget (opcode 62): the id byte and the two following words are read straight
## from the program stream (the pointer at dp $82..$84) into dp $06 / $0A / $0C, then the zone animation system
## retargets (90:A2A7, the adapter's host seam).
func zone_animation_retarget() -> bool:
	cur_op = 0x62
	vmx_dispatch_word = 0x00C4
	wr16(0x06, rb() & 0xFF)
	wr16(0x0A, rw())
	var retarget_word: int = rw()
	wr16(0x0C, retarget_word)
	host(0x90A2A7, {"retarget_word": retarget_word}, [0x06, 0x0A, 0x0C])
	_put_back()
	return true


## 8C:E604 - the running text record's run-wait close (opcode 80): 8C:C920 on the slot the VM holds (dp $7E),
## through the adapter's host seam.
func text_record_run_wait_close() -> bool:
	cur_op = 0x80
	vmx_dispatch_word = 0x0100
	host(0x8CC920, {"record": dp7e})
	_put_back()
	return true


## 8C:E60A - the running text record opens its run-wait (opcode 81): 8C:C906 taking the opcode's table offset,
## through the adapter's host seam.
func text_record_run_wait_open() -> bool:
	cur_op = 0x81
	vmx_dispatch_word = 0x0102
	host(0x8CC906, {"opcode_offset": vmx_dispatch_word})
	_put_back()
	return true


## 8C:E6AB - the shop list is emptied: the list's first slot takes its end-mark word $FFFF and the price-class
## word clears (opcode 88).
func clear_shop_list() -> bool:
	cur_op = 0x88
	vmx_dispatch_word = 0x0110
	wr16(0x0B97, 0xFFFF)
	wr16(0x0E6E, 0)
	_put_back()
	return true


## 8C:E786 - the camera shake command (opcode 8D): the byte straight from the program stream starts the shake
## (90:989C: the enable word steps up, both reach words become four) when it is nonzero, and stops it (90:9893: the
## four words dp $C3 / $C5 / $C7 / $C9 clear) when it is zero — both landed models run on this host by adoption.
func camera_shake_command() -> bool:
	cur_op = 0x8D
	vmx_dispatch_word = 0x011A
	var command: int = rb() & 0xFF
	if command != 0:
		var modes = CAMERA_MODES.new()
		modes.adopt(h)
		modes.camera_shake_start()             # 90:989C (tail_f/camera_modes.gd)
	else:
		var helpers = HUB_HELPERS.new()
		helpers.adopt(h)
		helpers.clear_dp_counters()            # 90:9893 (hub/helpers.gd)
	_put_back()
	return true


## 8C:E841 - the struck-object check the opcode-92 handler runs after its fetches: the object at dp $4C with
## health (+$2A) and without the shield bit (+$10 bit 12) takes the value at dp $02 into its running total marked
## hit (8F:C0B6) — first scaled as a strike power versus it (8F:C002) when the power latch $23D7 is set, which
## this clears. No health or shielded: nothing happens.
func struck_object_latch_check() -> bool:
	cur_op = 0x92
	vmx_dispatch_word = 0x0124
	var slot: int = rd16(0x4C) & 0xFFFF
	if rd16(slot + 0x2A) != 0 and (rd16(slot + 0x10) & 0x1000) == 0:
		if rd16(0x23D7) != 0:
			wr16(0x23D7, 0)
			wr16(0x02, h.damage_from_power(rd16(0x02), slot) & 0xFFFF)   # 8F:C002
		Records.add_to_total_marking_hit(h, slot, rd16(0x02))            # 8F:C0B6
	_put_back()
	return true


## 8C:E441 - the object push of opcode B9: the object (dp $4C) and two fetched offsets (dp $46 / $48, both zero
## together: the arrival latch $23E3 set and done); a fixed object (+$10 bit 3) only clears the latch; otherwise
## the offsets add to the object's position cells, the in-motion bit (+$10 bit 11) clears, and the collision probe
## (8F:AEF9, engine entity/movement.gd on this host) decides: free commits the position (8F:C279) and sets the
## latch, blocked only clears it.
func push_object_by_offset() -> bool:
	cur_op = 0xB9
	vmx_dispatch_word = 0x0172
	vmx_continue_slot = true
	var slot: int = Handlers._fetch_obj(self) & 0xFFFF
	var dx: int = fetch()
	wr16(0x46, dx)
	var dy: int = fetch()
	wr16(0x48, dy)
	if (dx | dy) == 0:
		wr16(0x23E3, 1)
		_put_back()
		return true
	if (rd16(slot + 0x10) & 0x0008) != 0:
		wr16(0x23E3, 0)
		_put_back()
		return true
	wr16(0x46, (rd16(slot + 0x1A) + dx) & 0xFFFF)
	wr16(0x48, (rd16(slot + 0x1C) + dy) & 0xFFFF)
	wr16(slot + 0x10, rd16(slot + 0x10) & 0xF7FF)
	var free: bool = h.collision_is_free(slot, 0)     # 8F:AEF9
	if not free:
		wr16(0x23E3, 0)
		_put_back()
		return true
	host(0x8FC279, {"object": slot}, [0x44, 0x46, 0x48])   # 8F:C279: the position commit
	wr16(0x23E3, 1)
	_put_back()
	return true
