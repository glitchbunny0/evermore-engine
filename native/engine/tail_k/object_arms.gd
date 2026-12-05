## object_arms.gd — the dispatch-table arms of the event VM's object-interrupt opcodes (mission port-234, tail K).
##
## Two heads here are dispatch-table arms of a shared body, reached from their opcode's dispatcher with
## its object in Y: the arms of opcode 78's object-gate interrupt (the JMP ($E501,X) at 8C:E4FE — 8C:E50D / E516 /
## E51E / E531 and the pass arm 8C:E53A, which the other arms branch into) and the arms of opcode A9's property
## dispatch (8C:EB3B / EB53, falling into the shared clearing tail at 8C:EB41). Each entry transcribes its arm from
## the ROM; the arms that branch into a shared tail call the tail once (no inline copies). A recorded call of an
## opcode-78 arm ends at the operand pop (8C:E53A's PLX, the caller's pushed word): the pop and the SEC behind it
## lie outside the compared window, so those rows declare no return and their entries stop where the call stops.
extends "res://engine/vm_ops/ops_vm.gd"


## 8C:E50D - the object-interrupt arm that clears the object's two movement words: the direct page register, zero
## in these calls (TDC), stores into +$03 and +$01 (opcode 78's arm at the JMP ($E501,X); the call ends at the
## operand pop).
func clear_object_movement_words(slot: int) -> bool:
	wr16(slot + 0x03, 0)
	wr16(slot + 0x01, 0)
	return true


## 8C:E516 - the object-interrupt arm that sets the object's state word bit $0200: the dispatcher's loaded word
## (the object's +$12 with its busy bits masked off) ORs $0200 in and stores it again (opcode 78's arm; the call ends
## at the operand pop).
func set_object_state_0200(word: int, slot: int) -> bool:
	wr16(slot + 0x12, (word | 0x0200) & 0xFFFF)
	return true


## 8C:E51E - the object-interrupt arm that sets the object's state word bit $0100: the dispatcher's loaded word
## (the object's +$12 with its busy bits masked off) ORs $0100 in and stores it again (opcode 78's arm; the call ends
## at the operand pop).
func set_object_state_0100(word: int, slot: int) -> bool:
	wr16(slot + 0x12, (word | 0x0100) & 0xFFFF)
	return true


## 8C:E531 - the object-interrupt arm that sets the object's flag word bit $2000: +$10 is read, ORs $2000 in and
## stores back (opcode 78's arm; the call ends at the operand pop).
func set_object_flag_2000(slot: int) -> bool:
	wr16(slot + 0x10, (rd16(slot + 0x10) | 0x2000) & 0xFFFF)
	return true


## 8C:E53A - the pass arm of opcode 78's object-interrupt dispatch: the single step of its recorded call pops
## the operand word its dispatcher pushed into X (the stack, outside the compared WRAM/I/O window) and the call
## ends there; the break tail behind that pop stays with opcode 78's own call. Nothing inside the compared window
## changes.
func pop_pushed_operand() -> bool:
	return true


## The shared clearing tail of the opcode-A9 property arms (8C:EB44..EB51): the object's pending-damage word
## (+$76) takes zero and its state word (+$12) keeps only the idle bits ($FB87).
func _object_back_to_idle(slot: int) -> void:
	wr16(slot + 0x76, 0)
	wr16(slot + 0x12, rd16(slot + 0x12) & 0xFB87)


## 8C:EB3B - the object-interrupt arm that sets the object's flag word bit $4000 (+$10 OR $4000), then the shared
## clearing tail: the pending damage clears and the state word keeps only the idle bits (opcode A9's arm, the carry
## set at the return).
func set_object_flag_4000_idle(slot: int) -> bool:
	wr16(slot + 0x10, (rd16(slot + 0x10) | 0x4000) & 0xFFFF)
	_object_back_to_idle(slot)
	return true


## 8C:EB41 - the clearing tail of the opcode-A9 property arms entered on its own: the caller's computed flag word
## stores into +$10, then the pending damage clears and the state word keeps only the idle bits; the carry is set
## at the return.
func store_object_flag_back_to_idle(word: int, slot: int) -> bool:
	wr16(slot + 0x10, word & 0xFFFF)
	_object_back_to_idle(slot)
	return true


## 8C:EB53 - the object-interrupt arm that sets the object's flag word bit $0002 (+$10 OR $0002), then the shared
## clearing tail: the pending damage clears and the state word keeps only the idle bits (opcode A9's arm, the
## carry set at the return).
func set_object_flag_0002_idle(slot: int) -> bool:
	wr16(slot + 0x10, (rd16(slot + 0x10) | 0x0002) & 0xFFFF)
	_object_back_to_idle(slot)
	return true
