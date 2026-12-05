## vm_tail.gd — the event VM's thread, wait and variable opcodes entered one at a time (mission port-222, tail A).
##
## The event VM runs one program per thread slot. The opcodes below are the ones that move a thread through the
## queue (end, yield, wait, jump, the synchronous and asynchronous calls with and without a parameter list) and the
## ones that store plain operands into the two variable pages or send the sound select. They are the readable entries
## of the handlers the slot loop reaches through the handler table; each takes the direct-page cells the loop holds
## ($7E the slot, $80 / $86 the queue indices, $82..$84 the program pointer, already past the opcode byte) from the
## host's memory through vm_ops/ops_vm.gd (the pass host chain it runs on) and puts them back after the handler.
##
## Every function returns the handler's verdict, the original's carry: set when the slot's loop goes on with the
## next opcode, clear when the thread leaves its slot.
##
## The call family shares its tail: a call's target (word, bank byte) goes through dp $26 / $28 into the thread
## allocator (8C:D2FD, the landed VM's slot allocator), the new thread is linked to its caller and takes the caller's
## place in the queue. The parameter list of the `with arguments` forms is read first (8C:D6FE): a count byte, then
## that many fetched expressions parked at $0E82.. for the allocator to move into the new slot's local words.
##
## Nothing here is wired into the playthrough: the slot loop keeps calling the handlers through the adapter.
extends "res://engine/vm_ops/ops_vm.gd"

const Handlers_ = preload("res://engine/vm/handlers.gd")

const ARGUMENT_PARK := 0x0E82     # where a call's fetched parameters wait for the allocator
const DP_TARGET_WORD := 0x26
const DP_TARGET_BANK := 0x28
const DP_OPERAND := 0x02
const DP_OPCODE_ADDRESS := 0x2E
const DIRECTORY_BASE := 0x938000     # the program directory the indexed calls read (bank $93)
const PROGRAM_BANK_ORIGIN := 0x93    # the first program bank: bank bytes are kept relative to it
const QUEUE_BASE := 0x2F28            # the thread queue: slot words, a zero word ends it
const EXCLUDED_TARGET := 0x3BC1      # the effect opcode's excluded target word
const COMPANION_OBJECT := 0x4F37     # the object whose health decides the exclusion
const OBJECT_HEALTH := 0x002A
const PARKED_SOUND_WORD := 0x243B    # the word the next sound select sends first
const SOUND_SENDER := 0x8C84F1
const SONG_LOADER := 0x8C8662
const SONG_TABLE := 0x8C8700         # one word per song select index
const SOUND_SELECT_COMMAND := 0x30


## 8C:D6FE - read a call's parameter list: the count byte, then that many expressions fetched in program order and
## parked as words from $0E82. A count of zero runs the loop a full 65,536 times, as the original's counted loop does.
func load_call_arguments() -> void:
	var left: int = rb() & 0xFF
	var at := 0
	while true:
		var value: int = fetch()
		wr16(ARGUMENT_PARK + at, value)
		at = (at + 2) & 0xFFFF
		left = (left - 1) & 0xFFFF
		if left == 0:
			break
	_put_back()


## 8C:D5F6 - yield (opcodes 38 and 3A): the thread leaves its slot with nothing changed.
func yield_thread() -> bool:
	return _handle(0x3A)


## 8C:D5F8 - wait by a word count (opcode A8): the fetched count (zero waits nothing) sets the wake time at the clock
## plus count - 1, the slot's state to 4, and the thread leaves its slot.
func wait_word_count() -> bool:
	return _handle(0xA8)


## 8C:D6CA - end of program (opcode 00): the slot is freed, its linked object loses a hold, the queue closes up over
## the slot and, when the thread had no caller, the queue's tail shifts down and the program pointer's high word is
## cleared (the original's word store at $83 takes the bank byte with it); a caller takes the place instead.
func end_thread() -> bool:
	cur_op = 0x00
	vmx_dispatch_word = 0x0000
	var slot: int = dp7e
	wr16(slot + 3, 0)
	var linked: int = rd16(slot + 0x0D)
	if linked != 0:
		wr16(linked + 0x3E, rd16(linked + 0x3E) - 1)
	dp80 = (dp80 - 2) & 0xFFFF
	var caller: int = rd16(slot + 0x0B)
	if caller == 0:
		var at: int = dp80
		while true:
			at = (at + 2) & 0xFFFF
			var next: int = rd16(QUEUE_BASE + 2 + at)
			wr16(QUEUE_BASE + at, next)
			if next == 0:
				break
		dp86 = (dp86 - 2) & 0xFFFF
		wr16(0x83, 0)
		ptr_lo = rd16(DP_PROGRAM) & 0x00FF
		ptr_bank = 0
	else:
		wr16(QUEUE_BASE + dp80 + 2, caller)
	_put_back()
	return false


## 8C:D811 - jump back by 256 minus the following byte (opcode 05).
func jump_back_by_byte() -> bool:
	return _handle(0x05)


## 8C:D7E9 - the asynchronous call (opcode 07): the word and the byte that follow name the new thread's program
## (the byte is stored as a word, so the byte after it lands in dp $29 too, the pointer moving one byte); the new
## thread takes the caller's linked object, holding it once more, and is appended to the queue. The slot goes on.
func start_thread_async() -> bool:
	cur_op = 0x07
	vmx_dispatch_word = 0x000E
	vmx_continue_slot = true
	wr16(DP_TARGET_WORD, rw())
	var low: int = rb()
	var high: int = rb()
	ptr_lo = (ptr_lo - 1) & 0xFFFF
	wr16(DP_TARGET_BANK, low | (high << 8))
	var thread: int = slot_alloc_dp()
	if thread != 0:
		var linked: int = rd16(dp7e + 0x0D)
		wr16(thread + 0x0D, linked)
		if linked != 0:
			wr16(linked + 0x3E, rd16(linked + 0x3E) + 1)
		queue_append(thread)
	_put_back()
	return true


## 8C:D7B2 - the synchronous call (opcode 29): the word and the byte that follow name the new thread's program;
## the new thread takes the caller's place in the queue and the caller leaves its slot.
func call_program() -> bool:
	cur_op = 0x29
	vmx_dispatch_word = 0x0052
	vmx_continue_slot = true
	wr16(DP_TARGET_WORD, rw())
	wr16(DP_TARGET_BANK, rb())
	Handlers_._call_tail(self)
	_put_back()
	return vmx_continue_slot


## 8C:D7AF - the synchronous call with a parameter list (opcode AF): the list (8C:D6FE), then the call of 8C:D7B2.
func call_program_with_arguments() -> bool:
	load_call_arguments()
	return call_program()


## The shared tail of the relative calls: the target is the call opcode's own address with the bank parity folded in
## plus the operand word; a carry out moves the bank byte on. The direct-page cells the original leaves behind (the
## operand word, the opcode's address, the target) are stored as it stores them.
func _call_relative(opcode_address: int, offset: int) -> bool:
	wr16(DP_OPERAND, offset)
	wr16(DP_OPCODE_ADDRESS, opcode_address)
	var bank_steps: int = (rd16(0x84) - PROGRAM_BANK_ORIGIN) & 0xFFFF
	var odd: int = bank_steps & 1
	var bank_pairs: int = bank_steps >> 1
	var base: int = (opcode_address | 0x8000) if odd == 1 else (opcode_address & 0x7FFF)
	var sum: int = base + offset
	var carry: int = 1 if sum > 0xFFFF else 0
	wr16(DP_TARGET_WORD, sum & 0xFFFF)
	wr16(DP_TARGET_BANK, (bank_pairs + 0xFFFF + carry) & 0xFFFF)
	Handlers_._call_tail(self)
	_put_back()
	return vmx_continue_slot


## 8C:D71A - the synchronous call to a program relative to this one, with a parameter list (opcode B3): the list,
## then a word offset.
func call_relative_word_with_arguments() -> bool:
	cur_op = 0xB3
	vmx_dispatch_word = 0x0166
	vmx_continue_slot = true
	var opcode_address: int = (ptr_lo - 1) & 0xFFFF
	load_call_arguments()
	return _call_relative(opcode_address, rw())


## 8C:D735 - the same with a byte offset (opcode B2): the byte, sign-extended downward (its high byte is $FF), is
## the offset.
func call_relative_byte_with_arguments() -> bool:
	cur_op = 0xB2
	vmx_dispatch_word = 0x0164
	vmx_continue_slot = true
	var opcode_address: int = (ptr_lo - 1) & 0xFFFF
	load_call_arguments()
	return _call_relative(opcode_address, rb() | 0xFF00)


## 8C:DA90 - sound select (opcodes 30..32): the parked word at $243B goes out as sound command $30 (and the park
## clears), then the operand byte indexes the song table at 8C:8700: a song with its top bit clear is loaded.
func send_sound_select() -> bool:
	cur_op = 0x30
	vmx_dispatch_word = 0x0060
	vmx_continue_slot = true
	var parked: int = rd16(PARKED_SOUND_WORD)
	_sound(0x8CDA9C, SOUND_SENDER, SOUND_SELECT_COMMAND, parked)
	wr16(PARKED_SOUND_WORD, 0)
	var song: int = h.rom16(SONG_TABLE + rb())
	if (song & 0x8000) == 0:
		_sound(0x8CDAB8, SONG_LOADER, song, 0)
	_put_back()
	return true


## 8C:DB3B - two words of the second variable page := two bytes times eight (opcode AD): the addresses are the
## page base plus the two words that follow, then the two bytes.
func store_scaled_bytes_page_b() -> bool:
	return _handle(0xAD)


## 8C:DB54 - two words of the first variable page := two bytes times eight (opcode 1B).
func store_scaled_bytes_page_a() -> bool:
	return _handle(0x1B)


## 8C:DB86 - one word of the first variable page := the word that follows (opcode 17): the address is the page base
## plus the first operand word.
func store_literal_word_page_a() -> bool:
	return _handle(0x17)


## The synchronous call through the program directory with a parameter list (opcode B1, entry 8C:D77B): the list,
## then the directory index as a word; the entry's word and bank byte are the target. Written from the original but
## not bound: no recorded call of the fixed sessions enters it, so nothing here is checked.
func call_directory_word_with_arguments() -> bool:
	cur_op = 0xB1
	vmx_dispatch_word = 0x0162
	vmx_continue_slot = true
	load_call_arguments()
	var index: int = (rw() + h.rom16(DIRECTORY_BASE)) & 0xFFFF
	wr16(DP_TARGET_WORD, h.rom16(DIRECTORY_BASE + index))
	wr16(DP_TARGET_BANK, h.rom16(DIRECTORY_BASE + index + 2) & 0xFF)
	Handlers_._call_tail(self)
	_put_back()
	return vmx_continue_slot


## 8C:D4A8 - start an effect from the program, the companion object's own effects excluded when it has no health
## (opcode AC): the companion object $4F37 becomes the excluded target when its health word is zero, else nothing is
## excluded; the rest is the effect start of opcode 9E (8C:D4B5) with that exclusion.
func start_effect_unless_companion() -> bool:
	cur_op = 0xAC
	vmx_dispatch_word = 0x0158
	vmx_continue_slot = true
	if rd16(COMPANION_OBJECT + OBJECT_HEALTH) == 0:
		wr16(EXCLUDED_TARGET, COMPANION_OBJECT)
	else:
		wr16(EXCLUDED_TARGET, 0)
	var source: int = Handlers_._fetch_obj(self) & 0xFFFF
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
		if target == rd16(EXCLUDED_TARGET):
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
