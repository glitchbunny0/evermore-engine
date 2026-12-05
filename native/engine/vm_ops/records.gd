## records.gd — small object-record routines of the event VM's operand handlers (mission port-213).
##
## The object pass chain this file extends (hub/party.gd over objpass/objpass.gd) holds the object records in WRAM
## (an object's record is its slot; the fields are offsets from it) and the readable number tasks (90:D87B) the
## status number below calls. None of these functions is wired into the playthrough.
extends "res://engine/hub/party.gd"

const STATE_WORD := 0x0012          # the record's state word
const STATE_PAIR := 0x0014          # the word beside it the second copy goes to
const RUN_TOTAL := 0x0076           # the record's running total
const STATE_TOTAL_CHANGED := 0x0008 # the state bit the total's update sets
const STATE_TABLE := 0x9180A6       # ROM word table the state pair is loaded from (indexed by X)
const NUMBER_COLOUR := 0x7E80       # the colour word the status number shows in
const EFFECT_TASK_FIRST := 0x3364          # the effect-task records: $40 bytes each, below $3564
const EFFECT_TASK_END := 0x3564
const EFFECT_TASK_SIZE := 0x0040
const EFFECT_RECORD_FIRST := 0x3564        # the effect records: $76 bytes each, below $3914
const EFFECT_RECORD_END := 0x3914
const EFFECT_RECORD_SIZE := 0x0076


## 8F:C02F - show the value in A over the object in Y in the status colour (the number task 90:D87B, X = $7E80); A
## and Y come back unchanged. Static over any host of the object pass chain (objpass.gd's number task `damage_task`;
## the event VM's opcode 94 on the pass host calls it too).
static func show_status_number(on, slot: int, value: int) -> void:
	on.damage_task(slot & 0xFFFF, value & 0xFFFF, NUMBER_COLOUR)


## The shared body of 8F:C0C7 and its siblings 8F:C0B6 / 8F:C103: add A to the record's running total (+$76) and
## set `marks` in its state word (+$12). Returns the new state word (A). Static over any host of the object pass
## chain (the pass host's VM handlers call it too).
static func add_to_total_marking(on, slot: int, amount: int, marks: int) -> int:
	on.put_slot16(slot, RUN_TOTAL, (on.slot16(slot, RUN_TOTAL) + amount) & 0xFFFF)
	var state: int = on.slot16(slot, STATE_WORD) | marks
	on.put_slot16(slot, STATE_WORD, state)
	return state


## 8F:C0C7 - add A to the record's running total (+$76) and set its total-changed state bit (+$12 bit 3). Returns
## the new state word (A).
static func add_to_total(on, slot: int, amount: int) -> int:
	return add_to_total_marking(on, slot, amount, STATE_TOTAL_CHANGED)


# 8F:C0B6: the same with the state bits 3..5 ($0038).
static func add_to_total_marking_hit(on, slot: int, amount: int) -> int:
	return add_to_total_marking(on, slot, amount, 0x0038)


# 8F:C103: the same with the state bits 3..4 ($0018).
static func add_to_total_marking_struck(on, slot: int, amount: int) -> int:
	return add_to_total_marking(on, slot, amount, 0x0018)


## 91:973E - load the record's state pair (+$12 and +$14) with the ROM table word at index X. Static over any host of
## the object pass chain.
static func load_state_pair(on, index: int, slot: int) -> void:
	var w: int = on.rom16(STATE_TABLE + (index & 0xFFFF))
	on.put_slot16(slot, STATE_WORD, w)
	on.put_slot16(slot, STATE_PAIR, w)


## 91:9759 - the first free effect task (its +$14 word zero) from $3364 in steps of $40 below $3564; zero when every
## task is taken. Returns the task (Y). Static over any host of the object pass chain.
static func free_effect_task(on) -> int:
	return _first_free(on, EFFECT_TASK_FIRST, EFFECT_TASK_SIZE, EFFECT_TASK_END)


# 91:9777: the same over the effect records from $3564 in steps of $76 below $3914.
static func free_effect_record(on) -> int:
	return _first_free(on, EFFECT_RECORD_FIRST, EFFECT_RECORD_SIZE, EFFECT_RECORD_END)


## The search 91:9759 and 91:9777 share: the first record whose +$14 word is zero, stepping by `size` while below `end`
## (the original's signed CMP / BMI); zero when none is.
static func _first_free(on, first: int, size: int, end: int) -> int:
	var record := first
	while true:
		if on.slot16(record, STATE_PAIR) == 0:
			return record
		record += size
		if ((record - end) & 0x8000) == 0:
			return 0
	return 0


# 91:ACF7: an effect record's strength. The record (Y) takes the source object (dp $4C) at +$28; its list (the words
# from +$2E up to the first zero) is counted in dp $42; the base value in dp $02 grows by a quarter and doubles, is
# divided by the count plus one (the math unit), and three quarters of the quotient (dp $12) plus a random share of a
# quarter of it (80:AD61 over dp $02) go to +$2A.
static func effect_strength(on, record: int) -> void:
	on.put_slot16(record, 0x0028, on.get16(0x004C))
	var count := 0
	while on.slot16(record + 2 * count, 0x002E) != 0:
		count += 1
	on.put16(0x0042, count & 0xFFFF)
	var base: int = on.get16(0x0002)
	var dividend: int = ((((base >> 2) + base) & 0xFFFF) << 1) & 0xFFFF
	var divisor: int = (count + 1) & 0xFF
	var quotient: int = 0xFFFF if divisor == 0 else dividend / divisor     # the math unit's divide by zero
	on.put16(0x0012, quotient)
	on.put16(0x0002, quotient >> 2)
	on.put16(0x0012, (quotient - (quotient >> 2)) & 0xFFFF)
	var share: int = random_share(on)
	on.put_slot16(record, 0x002A, (share + on.get16(0x0012)) & 0xFFFF)


# 80:AD61: a random share of dp $02: the drawn word (80:859B, carry in set) at dp $10, the 32-bit product of it and
# dp $02 built from byte products in dp $0A..$0D the way the math unit pairs them; its high word goes to dp $02, dp $04
# is cleared. Returns the high word (A).
static func random_share(on) -> int:
	var drawn: int = int(on.random_draw(0x80AD67, true)["value"]) & 0xFFFF
	on.put16(0x0010, drawn)
	var scale: int = on.get16(0x0002)
	var s_lo := scale & 0xFF
	var s_hi := scale >> 8
	var r_lo := drawn & 0xFF
	var r_hi := drawn >> 8
	on.put16(0x000A, s_lo * r_lo)
	if s_hi != 0:
		on.put16(0x000C, s_hi * r_hi)
	else:
		on.put16(0x000C, 0)
	_add_into_middle(on, s_lo * r_hi)
	if s_hi != 0:
		_add_into_middle(on, s_hi * r_lo)
	var high: int = on.get16(0x000C)
	on.put16(0x0002, high)
	on.put16(0x0004, 0)
	return high


# One byte product added into the word at dp $0B; its carry bumps the word at dp $0D.
static func _add_into_middle(on, product: int) -> void:
	var sum: int = on.get16(0x000B) + product
	on.put16(0x000B, sum & 0xFFFF)
	if sum > 0xFFFF:
		on.put16(0x000D, (on.get16(0x000D) + 1) & 0xFFFF)
