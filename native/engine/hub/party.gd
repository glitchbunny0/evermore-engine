## party.gd — the party records and their derived statistics, the object colours and the number task (mission
## port-208).
##
## These are the pure helpers the object pass and the scene hubs share: the record requests of the two party members
## (the boy at $4E89, the dog at $4F37), the statistics they derive from the level tables, the colour records they load
## into the palette shadow, and the damage-number task. Game state
## keeps the original WRAM layout ($7E:xxxx, read and written through objpass.gd's get16/put16); tables stay ROM data
## read by address.
##
## The lower routines they call are the engine's readable ones of the object pass chain this file extends: the colour
## upload 90:CFDB / 80:85FA (entity/palette_request.gd upload_palette_record, upload_cgram), the status-bar counter
## 8F:911A (objpass/anim.gd anim_draw_counter) and the decimal digits 80:870C (objpass.gd decimal_digits).
##
## Nothing here is wired into the engine's dispatch: the playthrough never reaches these entries (the set-aside ones
## keep their engine stops).
extends "res://engine/objpass/objpass.gd"

const LEADER := 0x4E89                 # the boy's object record
const SECOND := 0x4F37                 # the dog's object record
const LEADER_WEAPON := 0x0ABA          # the boy's record number (his weapon); 0 = none
const SECOND_REQUEST := 0x2443         # the dog's record request (0 = none)
const CHEAT_PALETTE := 0x23CD          # a nonzero word replaces the leader's colour record (+ $A7D0)
const SECOND_CHEAT_PALETTE := 0x23CF   # the same for the second member
const CHEAT_PALETTE_BASE := 0xA7D0
const FIXED_PALETTE := 0xAD10          # the leader's colour record without a weapon record
const RECORD_BANK := 0xC40000          # the weapon records
const REQUEST_BANK := 0xC50000         # the request tables: +$0A bit cell, +$26 bit mask, +$42 class byte
const STAT_CAP := 0x0063               # 99
const HEALTH_CAP := 0x03E7             # 999

## A statistic of the level tables: [plain table, boosted table, the cell holding the boost flag, its bit, the cell
## added, the result cell, capped at 99].
const LEADER_STATS := [
	[0x8C96EE, 0x8C96F8, 0x2263, 0x0001, 0x4F29, 0x0A3F, false],
	[0x8C9610, 0x8C961A, 0x2262, 0x0080, 0x4F2B, 0x0A41, false],
	[0x8C97CC, 0x8C97DA, 0x2263, 0x0004, 0x4F31, 0x0A43, false],
	[0x8C9298, 0x8C92A2, 0x2262, 0x0001, 0x4F2F, 0x0A47, true],
	[0x8C91BA, 0x8C91C4, 0x2263, 0x0002, 0x4F2D, 0x0A45, true],
]
const SECOND_STATS := [
	[0x8C9A66, 0x8C9A70, 0x2263, 0x0001, 0x4FD7, 0x0A89, false],
	[0x8C9988, 0x8C9992, 0x2262, 0x0080, 0x4FD9, 0x0A8B, false],
	[0x8C9B44, 0x8C9B4E, 0x2263, 0x0004, 0x4FDF, 0x0A8D, false],
	[0x8C9454, 0x8C945E, 0x2262, 0x0001, 0x4FDD, 0x0A91, true],
	[0x8C9376, 0x8C9380, 0x2263, 0x0002, 0x4FDB, 0x0A8F, true],
]

## The leader's record words: [offset in the weapon record, cell].
const LEADER_RECORD_WORDS := [[0x06, 0x0A39], [0x08, 0x0A58], [0x0A, 0x0A5A], [0x0C, 0x0A5C], [0x0E, 0x0A5E],
	[0x10, 0x0A60], [0x12, 0x0A62], [0x14, 0x0A64], [0x16, 0x0A6E], [0x18, 0x0A66], [0x1A, 0x1462], [0x1C, 0x1464]]
## The leader's words without a weapon record.
const LEADER_FIXED_WORDS := [[0x0A58, 0x453E], [0x0A5A, 0x454E], [0x0A5C, 0x455E], [0x0A66, 0x456E],
	[0x0A6C, 0x478E], [0x1462, 0x44EE], [0x1464, 0x44EE], [0x4EB7, 0x0400], [0x4F65, 0x0400]]
## The second member's record words, in the original's store order (some overlap by a byte): [offset, cell].
const SECOND_RECORD_WORDS := [[0x00, 0x1440], [0x01, 0x1441], [0x03, 0x4FA5], [0x04, 0x4FA6], [0x08, 0x0A83],
	[0x0A, 0x0AA2], [0x0C, 0x0AA4], [0x0E, 0x0AA6], [0x10, 0x0AB8], [0x12, 0x0AB0], [0x14, 0x0AA8], [0x16, 0x0AAA],
	[0x18, 0x0AAC], [0x1A, 0x0AAE], [0x1C, 0x1445], [0x1E, 0x1447], [0x20, 0x1449], [0x22, 0x144B], [0x24, 0x144D],
	[0x26, 0x144F]]


# --------------------------------------------------------------------------------------------- colour records

## 90:CF5D - load a colour record (bank $90, fifteen colours after its first word) into palette shadow line `line`
## ($7E:6289 + 16 * line), then upload it (90:CFDB). Returns the upload's exit condition bit.
func load_palette_record(record: int, line: int) -> bool:
	var shadow := 0x6289 + 16 * line
	for colour in 15:
		put16(shadow + 2 * colour, rd16((0x90 << 16) | ((record + 2 + 2 * colour) & 0xFFFF)))
	return upload_palette_record(record, line)


## 90:CC1F - the object colours reset: the eight shadow colours at $62A5 + $20 * n and the colour-request words
## cleared, both party members' colour records loaded again (lines $0C and $0E), and the colour word $0F52 uploaded
## from $7E:6303 to CGRAM colour $BE.
func reset_object_colours() -> void:
	for n in 8:
		put16(0x62A5 + 0x20 * n, 0)
	for cell in [0x1434, 0x127A, 0x127C, 0x127E, 0x1280, 0x1284, 0x1282]:
		put16(cell, 0)
	var leader_palette := get16(0x0A2F)
	put16(0x1286, leader_palette)
	load_palette_record(leader_palette, 0x000C)
	var second_palette := get16(0x0A79)
	put16(0x1288, second_palette)
	load_palette_record(second_palette, 0x000E)
	put16(0x6303, get16(0x0F52))
	put16(0x0026, 0x6303)
	put16(0x0028, 0x007E)
	put16(0x002E, 0x00BE)
	upload_cgram(0x7E6303, 0x00BE, 2, 0x90)


# --------------------------------------------------------------------------------------------- derived statistics

func _level_stat(stat: Array, level: int) -> int:
	var table: int = stat[1] if get16(stat[2]) & stat[3] else stat[0]
	var value := w16(rd16(table + level) + get16(stat[4]))
	if stat[6] and not below(value, STAT_CAP):
		value = STAT_CAP
	return value


func _health(plain: int, boosted: int, level: int) -> int:
	var health := rd16((boosted if get16(0x2261) & 0x0040 else plain) + level)
	return health if below(health, HEALTH_CAP) else HEALTH_CAP


## A sixteenth more of an equipment bonus with flag $2261 bit 5.
func _with_bonus_boost(bonus: int) -> int:
	if get16(0x2261) & 0x0020:
		return w16((bonus >> 4) + bonus)
	return bonus


## 8F:8388 - the leader's derived statistics from his level ($0A50): health from the level table (the boosted row with
## $2261 bit 6), capped at 999, lowering the current health $4EB3 to it; four statistics from their tables (each with
## its boost bit in $2262 / $2263) plus their add cells, two of them capped at 99; the weapon record's attack
## (record $1A takes its attack from the set budget's entry and keeps the old one plus $12 in $146A; a record whose
## class byte is zero adds a quarter more); the three equipment cells' bonus (dp $12) added to the defense.
func leader_derived_stats() -> void:
	var level := w16(get16(0x0A50) * 2)
	var health := _health(0x8C9532, 0x8C953C, level)
	put16(0x0A35, health)
	if below(health, get16(0x4EB3)):
		put16(0x4EB3, health)
	for stat in LEADER_STATS:
		put16(stat[5], _level_stat(stat, level))
	var record := get16(LEADER_WEAPON)
	if record == 0x001A:
		put16(0x146A, w16(get16(0x0A3F) + 0x0012))
		put16(0x0A3F, rd16(RECORD_BANK + rd16(0xC43ECE + get8(0x2349))))
	elif record != 0:
		put16(SCRATCH, record)
		var attack := rd16(RECORD_BANK + rd16(RECORD_POINTERS + record))
		put16(0x0A3F, w16(attack + get16(0x0A3F)))
		if rd16(REQUEST_BANK + 0x42 + record) == 0:
			put16(0x0A3F, w16((attack >> 2) + get16(0x0A3F)))
	var bonus := 0
	for cell in [0x0AC0, 0x0AC2, 0x0AC4]:
		var item := get16(cell)
		if item != 0:
			bonus = w16(bonus + rd16(RECORD_BANK + item))
	put16(SCRATCH, bonus)
	put16(0x0A41, w16(_with_bonus_boost(bonus) + get16(0x0A41)))


## 8F:855D - the second member's derived statistics from its level ($0A9A), the same way as the leader's from its own
## tables (health capped at 999 lowering $4F61); its one equipment cell $0ABE adds its bonus (kept in dp $12) to the
## defense; record $0C (in $2363) adds $50 attack and $FA defense.
func second_derived_stats() -> void:
	var level := w16(get16(0x0A9A) * 2)
	var health := _health(0x8C98AA, 0x8C98B4, level)
	put16(0x0A7F, health)
	if below(health, get16(0x4F61)):
		put16(0x4F61, health)
	for stat in SECOND_STATS:
		put16(stat[5], _level_stat(stat, level))
	var bonus := 0
	var item := get16(0x0ABE)
	if item != 0:
		bonus = rd16(RECORD_BANK + item)
		put16(SCRATCH, bonus)
		bonus = _with_bonus_boost(bonus)
	put16(0x0A8B, w16(bonus + get16(0x0A8B)))
	if get16(DOG_RECORD) == 0x000C:
		put16(0x0A89, w16(0x0050 + get16(0x0A89)))
		put16(0x0A8B, w16(0x00FA + get16(0x0A8B)))


# --------------------------------------------------------------------------------------------- record requests

func _refresh_party() -> void:
	leader_derived_stats()
	second_derived_stats()
	anim_draw_counter(LEADER)
	anim_draw_counter(SECOND)


func _palette_of(cheat_cell: int, plain: int) -> int:
	var cheat := get16(cheat_cell)
	return w16(cheat + CHEAT_PALETTE_BASE) if cheat != 0 else plain


## The leader's words from weapon record `record` (8F:81C9): the record's words, the fixed shape words, its colour
## record (line $0C), and the level-cap byte of the record's level ($0ADE + record, doubled) lowering $0B0B, its
## byte-swapped double into $0A52.
func _load_weapon_record(record: int) -> void:
	var pointer: int
	if record == 0x001A:
		pointer = rd16(0xC43ECE + get8(0x2349))
	else:
		pointer = rd16(RECORD_POINTERS + record)
	for pair in LEADER_RECORD_WORDS:
		put16(pair[1], rd16(RECORD_BANK + pointer + pair[0]))
	put16(0x0A6C, 0x478E)
	put16(0x4EFD, 0x0C0C)
	put16(0x4E95, 0x000C)
	var palette := _palette_of(CHEAT_PALETTE, rd16(RECORD_BANK + pointer + 4))
	put16(0x0A2F, palette)
	put16(0x1286, palette)
	load_palette_record(palette, 0x000C)
	var level := (get8(0x0ADE + get16(LEADER_WEAPON)) * 2) & 0xFFFF
	if below(level, get16(LEVEL_CAP)):
		put16(LEVEL_CAP, level)
	put16(0x0A52, w16((((level & 0xFF) << 8) | (level >> 8)) << 1))


## The leader's words without a weapon record (8F:92D3): the fixed words, the $0800 bit of both members' +$12 flags
## cleared, the shape words and the fixed colour record (line $0C).
func _load_fixed_record() -> void:
	for pair in LEADER_FIXED_WORDS:
		put16(pair[0], pair[1])
	put16(0x4E9B, get16(0x4E9B) & ~0x0800)
	put16(0x4F49, get16(0x4F49) & ~0x0800)
	put16(0x4EFD, 0x0C0C)
	put16(0x4E95, 0x000C)
	var palette := _palette_of(CHEAT_PALETTE, FIXED_PALETTE)
	put16(0x0A2F, palette)
	put16(0x1286, palette)
	load_palette_record(palette, 0x000C)


## 8F:91E6 - the party's record requests, once per pass: a set request ($243D) and a clear request ($243F) each set or
## clear a bit pair (cell and mask from the tables at 8C:BF91 / 8C:BFB9) and refresh both members' statistics and
## counters; the leader's weapon request $2441 (negative: every weapon bit cleared, the selection bytes zero, the fixed
## record asked for; positive: its bit set, the record and its class selected); then the leader's words follow the
## request flag $23BF: the weapon record $0ABA when it changed (the last one loaded is $1436), else the fixed record
## once.
func party_record_requests() -> void:
	var request := get16(0x243D)
	if not below(request, 0):
		var cell := rd16(SET_REQUEST_TABLE + request)
		put16(cell, get16(cell) | rd16(SET_MASK_TABLE + request))
		put16(0x243D, 0xFFFF)
		_refresh_party()
	request = get16(0x243F)
	if not below(request, 0):
		var cell := rd16(SET_REQUEST_TABLE + request)
		put16(cell, get16(cell) & ~rd16(SET_MASK_TABLE + request) & 0xFFFF)
		put16(0x243F, 0xFFFF)
		_refresh_party()
	request = get16(0x2441)
	if request != 0:
		if below(request, 0):
			for index in range(2, 0x1C, 2):
				var bits_cell := rd16(REQUEST_BANK + 0x0A + index)
				var mask := rd16(REQUEST_BANK + 0x26 + index)
				put16(bits_cell, (get16(bits_cell) | mask) ^ mask)
			put8(0x235F, 0)
			put8(0x2360, 0)
			put8(0x23BF, 1)
			put16(0x2441, 0)
			put16(LEADER_WEAPON, 0)
		else:
			put16(0x1436, 0xFFFF)
			put16(0x145F, 0x0165)
			put16(0x1460, 0xCB01)
			put8(0x2360, rd8(REQUEST_BANK + 0x42 + request))
			var cell := rd16(REQUEST_BANK + 0x0A + request)
			put16(cell, rd16(REQUEST_BANK + 0x26 + request) | get16(cell))
			put16(LEADER_WEAPON, request)
			put8(0x235F, request)
			put16(0x2441, 0)
		leader_derived_stats()
	if get16(0x23BF) == 0:
		var record := get16(LEADER_WEAPON)
		if record == get16(0x1436):
			return
		put16(0x1436, record)
		_load_weapon_record(record)
		return
	if get16(0x1436) == 0:
		return
	put16(0x1436, 0)
	_load_fixed_record()


## 8F:9441 - the second member's record request ($2443, 0 = none): the record number into $2363, its words from the
## record (table 8F:9433), the shape words, its colour record (line $0E) and its derived statistics.
func second_record_request() -> void:
	var request := get16(SECOND_REQUEST)
	if request == 0:
		return
	put16(DOG_RECORD, request)
	put16(SECOND_REQUEST, 0)
	var pointer := rd16(SECOND_RECORD_TABLE + request)
	for pair in SECOND_RECORD_WORDS:
		put16(pair[1], rd16(0x8F0000 + pointer + pair[0]))
	put16(0x4FAB, 0x0E0E)
	put16(0x4F43, 0x000E)
	var palette := _palette_of(SECOND_CHEAT_PALETTE, rd16(0x8F0000 + pointer + 6))
	put16(0x0A79, palette)
	put16(0x1288, palette)
	load_palette_record(palette, 0x000E)
	second_derived_stats()


# --------------------------------------------------------------------------------------------- the number task

## The four $1B-byte number tasks from $0ECC: +$00 program (0 = free), +$02 object, +$04 digit count, +$15 value,
## +$17 colour; $0F36 the last task taken.
const TASK_LAST := 0x0051
const TASK_SIZE := 0x001B
const MISS_VALUE := 0xFFFF
const PROGRAM_LIMIT := 0xD68E          # programs at or above it are not number programs
const NUMBER_PROGRAM := 0xD67A
const MISS_PROGRAM := 0xD69E


## 90:D87B - show `value` over object `slot` in `colour` (dp $12 / $14 keep both): a live number task of the same
## object and colour adds a non-negative value to its sum (a task of another program or with a negative sum is freed
## on the way); else the next task (cycling down from the last one taken) starts: the miss text for $FFFF, else the
## number program and its digits.
func show_number(slot: int, value: int, colour: int) -> void:
	put16(SCRATCH, value)
	put16(SCRATCH2, colour)
	var task := TASK_LAST
	while true:
		if slot == get16(0x0ECE + task) and colour == get16(0x0EE3 + task):
			var program := get16(0x0ECC + task)
			if program != 0:
				if program < PROGRAM_LIMIT and not below(get16(0x0EE1 + task), 0):
					if below(value, 0):
						return
					put16(0x0EE1 + task, w16(value + get16(0x0EE1 + task)))
					_number_glyphs(task)
					return
				put16(0x0ECC + task, 0)
		task = w16(task - TASK_SIZE)
		if below(task, 0):
			break
	task = w16(get16(TASK_CURSOR) - TASK_SIZE)
	if below(task, 0):
		task = TASK_LAST
	put16(TASK_CURSOR, task)
	put16(0x0ECA + task, 0)
	put16(0x0ECE + task, slot)
	put16(0x0EE3 + task, colour)
	put16(0x0EE1 + task, value)
	if value == MISS_VALUE:
		put16(0x0ECC + task, MISS_PROGRAM)
		put8(0x0ED0 + task, 1)
		put8(0x0ED1 + task, 0)
		put8(0x0EDC + task, 0x1E)
		put8(0x0ED2 + task, 0)
		put8(0x0ED7 + task, 0x14)
		return
	put16(0x0ECC + task, NUMBER_PROGRAM)
	put8(0x0ED1 + task, 0)
	put8(0x0ED2 + task, 0)
	put8(0x0ED7 + task, 0x12)
	put16(0x0ED3 + task, 0)
	put16(0x0ED8 + task, 0x1614)
	put16(0x0ED5 + task, 0)
	put16(0x0EDA + task, 0x1511)
	_number_glyphs(task)


## The number task's glyphs (90:D925): the digit count and the digits of its sum (80:870C, dp $02..); a sum of 50 or
## more takes glyphs 10 further on, of 150 or more 20 further (and its fifth byte too).
func _number_glyphs(task: int) -> void:
	var digits := decimal_digits(get16(0x0EE1 + task))
	put8(0x0ED0 + task, digits[1])
	put8(0x0EDC + task, get8(0x0002))
	put16(0x0EDD + task, get16(0x0003))
	put16(0x0EDF + task, get16(0x0005))
	var sum := get16(0x0EE1 + task)
	if sum >= 0x0096:
		put16(0x0EDC + task, w16(0x1414 + get16(0x0EDC + task)))
		put16(0x0EDE + task, w16(0x1414 + get16(0x0EDE + task)))
		put8(0x0EE0 + task, (0x14 + get8(0x0EE0 + task)) & 0xFF)
	elif sum >= 0x0032:
		put16(0x0EDC + task, w16(0x0A0A + get16(0x0EDC + task)))
		put16(0x0EDE + task, w16(0x0A0A + get16(0x0EDE + task)))
