## level_up.gd — the level-up of the boy (8F:8310) and of the dog (8F:84E5) (mission port-226).
##
## A party member whose experience reached the next level's threshold (8F:827A) goes up one level (below level 99):
## the level cell and the direct-page copy dp $02 take the new level (dp $04 cleared), the derived statistics are
## rebuilt (8F:8388 for the boy, 8F:855D for the dog; health is refilled to its maximum), the threshold of the next
## level is copied from its three-byte ROM table, the message "<name><text><new level>" is built in a fresh text
## buffer (the member's name at a fixed WRAM cell, a ROM text, the level as decimal digits) and logged (8C:C8E4),
## and the member's counter is redrawn (8F:911A).
##
## The two heads run the same body over their own cells. They run over the mode host (chain/mode_host.gd); the
## statistics, the text copy, the number text and the text log are the routines the other chains already hold, called
## through helpers that share this host's memory. Nothing here is wired into the engine's dispatch: the
## recorded-call check drives these entries.
extends "res://engine/chain/mode_host.gd"

const PartyHost = preload("res://engine/hub/party.gd")
const TextCopy = preload("res://engine/content/load_screen.gd")
const NumberText = preload("res://engine/ring/ring.gd")
const TextLog = preload("res://engine/vmhost/routines.gd")

const level_MAX := 0x0063               # a member at this level or above gains nothing
const level_STEP := 0x0002              # dp: the level (a 32-bit pair dp $02 / dp $04, the high word cleared) the statistics and the digits read
const level_TEXT_TARGET := 0x0022       # dp: the long pointer the text is written at (the log reads the same cells)
const level_TEXT_SAVED := 0x0012        # dp: where the text's start is kept while the target advances
const level_TEXT_SOURCE := 0x0026       # dp: the long pointer the copy reads from
const level_TEXT_ROM_LOW := 0x1F04      # the ROM text that follows the name (its low address) ...
const level_TEXT_ROM_BANK := 0x00C5     # ... and its bank word
const level_BUFFER_CURSOR := 0x0B57     # the text ring's next free buffer
const level_BUFFER_BANK := 0x7E00       # the buffers sit in bank $7E (dp $23 / dp $24)
const level_BUFFER_SIZE := 0x0040
const level_BUFFER_LIMIT := 0x3274      # a cursor that reaches it wraps to the ring's start
const level_BUFFER_START := 0x3074
const level_BOY := {"level": 0x0A50, "maximum_health": 0x0A35, "health": 0x4EB3, "threshold_table": 0x8C8F65,
		"threshold": 0x4F1D, "name_cell": 0x2210, "slot": 0x4E89}
const level_DOG := {"level": 0x0A9A, "maximum_health": 0x0A7F, "health": 0x4F61, "threshold_table": 0x8C9091,
		"threshold": 0x4FCB, "name_cell": 0x2234, "slot": 0x4F37}


## 8F:8310 - the boy's level-up (from 8F:827A): one level up below level 99, his statistics from 8F:8388.
func boy_level_up() -> void:
	_member_level_up(level_BOY, true)


## 8F:84E5 - the dog's level-up: the same steps over the dog's cells, his statistics from 8F:855D.
func dog_level_up() -> void:
	_member_level_up(level_DOG, false)


func _member_level_up(member: Dictionary, boy: bool) -> void:
	var level := get16(int(member.level))
	if ((level - level_MAX) & 0x8000) == 0:
		return
	level = (level + 1) & 0xFFFF
	put16(int(member.level), level)
	put16(level_STEP, level)
	put16(level_STEP + 2, 0)
	var party := PartyHost.new()
	party.adopt(self)
	if boy:
		party.leader_derived_stats()
	else:
		party.second_derived_stats()
	put16(int(member.health), get16(int(member.maximum_health)))
	var entry := (level * 2 + level) & 0xFFFF
	var table := int(member.threshold_table)
	put16(int(member.threshold) + 1, rd16(table + 1 + entry))
	put16(int(member.threshold), rd16(table + entry))
	_put_long_pointer(level_TEXT_SOURCE, 0x7E0000 | int(member.name_cell))
	_next_text_buffer()
	put16(level_TEXT_SAVED, get16(level_TEXT_TARGET))
	_copy_text_onward()
	put16(level_TEXT_SOURCE, level_TEXT_ROM_LOW)
	put16(level_TEXT_SOURCE + 2, level_TEXT_ROM_BANK)
	_copy_text_onward()
	NumberText.new(self).number_text()
	put16(level_TEXT_TARGET, get16(level_TEXT_SAVED))
	TextLog.new(self).log_text_pointer()
	anim_draw_counter(int(member.slot))


## The long pointer cells at dp `cell`: low word, then the bank byte (the byte after it is not touched).
func _put_long_pointer(cell: int, address: int) -> void:
	put16(cell, address & 0xFFFF)
	put8(cell + 2, (address >> 16) & 0xFF)


## 80:B3B0 - the next text buffer: the long pointer at dp $22 takes the ring's cursor (bank $7E); the cursor moves on
## by one buffer and wraps to the ring's start when it reaches the limit.
func _next_text_buffer() -> void:
	put16(level_TEXT_TARGET + 1, level_BUFFER_BANK)
	var at := get16(level_BUFFER_CURSOR)
	put16(level_TEXT_TARGET, at)
	var next := (at + level_BUFFER_SIZE) & 0xFFFF
	if ((next - level_BUFFER_LIMIT) & 0x8000) == 0:
		next = level_BUFFER_START
	put16(level_BUFFER_CURSOR, next)


## 80:B148 on the text pointers, then the target advances by the text's length.
func _copy_text_onward() -> void:
	var length := TextCopy.new(self).copy_text()
	put16(level_TEXT_TARGET, (length + get16(level_TEXT_TARGET)) & 0xFFFF)
