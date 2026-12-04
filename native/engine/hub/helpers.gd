## helpers.gd — small pure helpers under the scene hubs (mission port-208).
##
## The scene hubs (the zone init dispatch, the scene-change opcode, the object pass) share a set of small routines
## that only touch work RAM: list and table resets, a fade ramp, the random generator step, a word push onto the
## scene's saved-word list, running sums over a word list. Each one is written here as a function of named values over the shared memory host.
##
## Addressing. Routines that set their own data bank to $7E write through $7E:xxxx; routines that keep the caller's
## data bank and stay below $2000 write through the bank-zero mirror of the same cells. Direct-page cells are read and
## written at the bank-zero cells of the direct page the hubs run with (the direct page register is zero there, so a
## `TDC` in the original is a zero word).
##
## Nothing here is wired into the engine's dispatch: the playthrough never reaches these entries (the set-aside ones
## keep their engine stops). They run over the shared memory host on their own.
extends "res://engine/entity/memory_host.gd"

const BANK_7E := 0x7E0000


func _put16(bus: int, v: int) -> void:
	store(bus, v & 0xFFFF, 2)


# --------------------------------------------------------------------------------------------- empty routines

## 80:B761 - an empty routine: a lone long return.
func nothing_long() -> void:
	pass


## 8F:AC34 - an empty routine: a lone near return.
func nothing_near() -> void:
	pass


# --------------------------------------------------------------------------------------------- the random step

## 80:859B - one step of the random generator over its four state words ($0133, $0135, $0137, $0139). Each word in
## turn is rotated left through the carry; a carry out bumps the next word in the chain, and the rotated word plus
## the carry plus a partner word becomes the new value of the word. The fourth step's partner is the word its own
## carry bumped. Takes the caller's carry; returns the last sum (the drawn value) and the carry it leaves.
func random_step(carry_in: bool) -> Dictionary:
	var carry := 1 if carry_in else 0
	var value := 0
	# [word rotated and replaced, word its carry bumps, word added]
	for step in [[0x0139, 0x0137, 0x0135], [0x0137, 0x0135, 0x0133],
			[0x0135, 0x0133, 0x0137], [0x0133, 0x0139, 0x0139]]:
		var word := rd16(step[0])
		var rotated := ((word << 1) | carry) & 0xFFFF
		carry = word >> 15
		if carry:
			_put16(step[1], rd16(step[1]) + 1)
		var sum := rotated + rd16(step[2]) + carry
		carry = sum >> 16
		value = sum & 0xFFFF
		_put16(step[0], value)
	return {"value": value, "carry": carry == 1}


# --------------------------------------------------------------------------------------------- table resets

## 8C:A17C - the sixteen-byte fade ramp at $7E:2000: byte i holds $0F + $10 * i (from $0F at $2000 up to $FF at
## $200F).
func fill_fade_ramp() -> void:
	for i in 16:
		wr8(BANK_7E + 0x2000 + i, 0x0F + 0x10 * i)


## 91:CAF4 - the nine bytes $0AD2..$0ADA set to $FF.
func clear_slot_bytes() -> void:
	for i in 9:
		wr8(0x0AD2 + i, 0xFF)


## 91:9795 - the word at +$14 cleared in the eight $40-byte records from $3364 and in the eight $76-byte records from
## $3564.
func clear_two_record_lists() -> void:
	for record in range(0x3364, 0x3564, 0x40):
		_put16(BANK_7E + record + 0x14, 0)
	for record in range(0x3564, 0x3914, 0x76):
		_put16(BANK_7E + record + 0x14, 0)


## 8F:B1DA - the object lists rebuilt: the counters ($1072 = $1076 = 2, $1074 = 0), the list heads ($3DDF = $4F37,
## $4F95 = $4E89, $3DE3 = $3DE5; $4EE7, $3DE1, $4E59, $4E0B zero), the twenty-nine $8E-byte object records from
## $3DE5 chained by their +$5E link with their +$10 flags cleared, and the four $59-byte entries of the table at
## $3BC9 chained the same way ($3BC7 the first, the last link $FFFF, the +$4B word of each cleared).
func reset_object_lists() -> void:
	_put16(BANK_7E + 0x1076, 2)
	_put16(BANK_7E + 0x1072, 2)
	_put16(BANK_7E + 0x1074, 0)
	_put16(BANK_7E + 0x3DDF, 0x4F37)
	_put16(BANK_7E + 0x4F95, 0x4E89)
	_put16(BANK_7E + 0x4EE7, 0)
	_put16(BANK_7E + 0x3DE1, 0)
	_put16(BANK_7E + 0x4E59, 0)
	_put16(BANK_7E + 0x4E0B, 0)
	_put16(BANK_7E + 0x3DE3, 0x3DE5)
	var record := 0x3DE5
	for i in 29:
		_put16(BANK_7E + record + 0x5E, record + 0x8E)
		_put16(BANK_7E + record + 0x10, 0)
		record += 0x8E
	_put16(BANK_7E + 0x3BC7, 0x0059)
	var entry := 0x0059
	for i in 4:
		_put16(BANK_7E + 0x3BC9 + entry, entry + 0x59)
		_put16(BANK_7E + 0x3C14 + entry, 0)
		entry += 0x59
	_put16(BANK_7E + 0x3BC9 + entry, 0xFFFF)
	_put16(BANK_7E + 0x3C14 + entry, 0)


## 8C:D2CE - the scene's saved state cleared: bit 0 of $22EE, both party records' $4000 word ($4EC7, $4F75), the
## word at +3 of the twenty $4F-byte records from $28FC, the saved-word list (dp $86 and its first word $2F28).
func clear_scene_saves() -> void:
	_put16(BANK_7E + 0x22EE, rd16(BANK_7E + 0x22EE) & 0xFFFE)
	_put16(BANK_7E + 0x4EC7, 0x4000)
	_put16(BANK_7E + 0x4F75, 0x4000)
	for record in range(0x28FC, 0x2F28, 0x4F):
		_put16(BANK_7E + record + 3, 0)
	_put16(0x0086, 0)
	_put16(BANK_7E + 0x2F28, 0)


# --------------------------------------------------------------------------------------------- small list work

## 8C:D26B - push `word` onto the scene's saved-word list at $7E:2F28 (dp $86 the byte length so far) and end the
## list with a zero word after it.
func push_saved_word(word: int) -> void:
	var length := rd16(0x0086)
	_put16(BANK_7E + 0x2F28 + length, word)
	_put16(BANK_7E + 0x2F28 + length + 2, 0)
	_put16(0x0086, length + 2)


## 90:8E85 - running sums over `count` words at the long pointer in dp $3A: each word becomes the sum of itself and
## every word before it. Returns the last sum (zero for no words).
func running_sums(count: int) -> int:
	var pointer := rd16(0x003A) | (rd8(0x003C) << 16)
	var total := 0
	var left := count
	var at := 0
	while true:
		left = (left - 1) & 0xFFFF
		if left & 0x8000:
			break
		var cell := (pointer + at) & 0xFFFFFF
		total = (total + rd16(cell)) & 0xFFFF
		_put16(cell, total)
		at += 2
	return total


## 90:9893 - the four direct-page words $C3, $C5, $C7, $C9 cleared.
func clear_dp_counters() -> void:
	for cell in [0xC3, 0xC5, 0xC7, 0xC9]:
		_put16(cell, 0)
