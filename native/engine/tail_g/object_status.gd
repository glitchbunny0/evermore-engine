## object_status.gd - the lasting status effects' per-frame step and the effect palette step (mission port-228,
## tail G).
##
## An object carries up to four status effects (its words +$46, +$4C, +$52, +$58, $FFFF for none), each with two data
## words after it (a long timer and a short one). 91:BAA6 runs the step of every effect the object holds: it points
## dp $60 / $62 at the effect's two data words and hands the effect word to 91:BB17, which counts the request cell
## 7E:0FB4 up and jumps through the effect table (91:AE11, eight bytes per effect id = word & $7FFF) to the effect's
## step. The two steps the fixed sessions reach are written below; every other effect's step stays a named stop.
## The ends of an effect (91:B896 with the carry clear, the end arm 91:B3A9) are the object pass's landed models
## (objpass.gd: remove_status_effect, end_arm_unbind). 91:C4C5 moves an object's palette-script cursor on by four
## and puts the record there into the fixed palette line 4.
##
## Nothing here is wired into the engine's dispatch: the recorded-call check drives these entries over the object
## pass host (objpass/objpass.gd).
extends "res://engine/objpass/objpass.gd"

const Routines = preload("res://engine/vmhost/routines.gd")

const STATUS_STEP_TABLE := 0x91AE11            # per effect id: the step's entry (+2 the end arm, +4 palette bits)
const STATUS_REQUESTS := 0x0FB4                # counted up by every effect step
const STATUS_STEP_ID_MASK := 0x7FFF
const STATUS_ID_TIMED_DAMAGE := 0x0090         # the effect whose step counts a long timer and damages in intervals
const STATUS_ID_UNBIND := 0x0060               # the effect whose step counts a timer and sets the object's bit 14 first
const STATUS_ARM_PULSE_DAMAGE := 0xB304
const STATUS_ARM_TIMED_DAMAGE := 0xB33A
const STATUS_ARM_UNBIND := 0xB39C
const STATUS_DATA_A := 0x60                    # direct page: the effect's first data word's address
const STATUS_DATA_B := 0x62                    # direct page: the second's
const STATUS_WORD_SCRATCH := 0x06              # direct page: the effect word being stepped
const STATUS_LONG_LIMIT := 0x0708              # the long timer's end (frames)
const STATUS_SHORT_LIMIT := 0x01E0             # the short timer's interval (frames)
const STATUS_TEXT_POINTER := 0x1FD1            # the log text's offset (bank $C5) when the timed effect ends
const STATUS_TEXT_BANK := 0x00C5
const STATUS_TEXT_CELL := 0x22                 # direct page: the text pointer (word, then the bank word)
const STATUS_TYPE_WORDS := 0x8E000F            # per object type: the word whose upper twelve bits scale the damage
const STATUS_DRAW_SITE := 0x91B37A
const STATUS_PULSE_DRAW_SITE := 0x91B311
const STATUS_PULSE_LIMIT := 0x00F0             # the pulse effect's first word counts to this many frames between hits
const STATUS_OWNER_CELL := 0x6C                # direct page: the record that owns the effect's damage (0: the default)
const STATUS_OWNER_DAMAGE_WORD := 0x2A         # the owner's own damage word
const STATUS_DEFAULT_DAMAGE := 0x0E9E          # the damage word an effect without an owner takes
const STATUS_PALETTE_CURSOR := 0x0014          # an object's palette-script cursor
const STATUS_PALETTE_RECORDS := 0x910002       # the records the cursor walks (a word each, four bytes apart)


## 91:BAA6 - the step of every status effect the object in Y holds: for each of the four effect words that is not
## $FFFF, dp $06 takes the word, dp $60 / $62 point at the effect's two data words and the effect's step runs.
func status_effects_step(slot: int) -> void:
	for effect in STATUS_EFFECT_WORDS:
		var word := slot16(slot, effect)
		if word == 0xFFFF:
			continue
		put16(STATUS_WORD_SCRATCH, word)
		put16(STATUS_DATA_A, w16(slot + effect + 2))
		put16(STATUS_DATA_B, w16(slot + effect + 4))
		status_effect_step(word, slot, false)
		if not errors.is_empty():
			return


## 91:BB17 - one status effect's step for the object in Y: the request cell 7E:0FB4 counts up, then the step of the
## effect id (the effect word without bit 15) runs through the effect table. The data words are the ones dp $60 /
## $62 point at; the carry the caller hands in is the bit the pulse effect's first draw rotates in when its timer is
## zero. An effect whose step is not written here is a named stop.
func status_effect_step(word: int, slot: int, carry: bool = false) -> void:
	put16(STATUS_REQUESTS, w16(get16(STATUS_REQUESTS) + 1))
	var id := word & STATUS_STEP_ID_MASK
	var arm := rom16(STATUS_STEP_TABLE + id)
	match arm:
		STATUS_ARM_PULSE_DAMAGE:
			_step_pulse_damage(slot, carry)
		STATUS_ARM_TIMED_DAMAGE:
			_step_timed_damage(slot)
		STATUS_ARM_UNBIND:
			_step_unbind(slot)
		_:
			stop("91:BB17 the step %04X of status effect %04X is not transcribed" % [arm, id])


## 91:B33A - the timed damage effect: the long timer counts to $0708 frames and the effect ends then (91:B896, the
## log text pointer set and logged); until then the short timer counts to $01E0 and damages the object once it is
## reached. A long timer of zero starts the damage interval at once (the short timer set to its limit first).
func _step_timed_damage(slot: int) -> void:
	var long_timer := get16(get16(STATUS_DATA_A))
	if long_timer == 0:
		put16(get16(STATUS_DATA_B), STATUS_SHORT_LIMIT)
		var next := _timed_damage_tick(slot, long_timer)
		if not errors.is_empty():
			return
		_timed_damage_tick(slot, next)
		return
	if long_timer >= STATUS_LONG_LIMIT:
		remove_status_effect(slot, STATUS_ID_TIMED_DAMAGE)
		put16(STATUS_TEXT_CELL, STATUS_TEXT_POINTER)
		put16(STATUS_TEXT_CELL + 2, STATUS_TEXT_BANK)
		Routines.new(self).log_text_pointer()
		return
	_timed_damage_tick(slot, long_timer)


## 91:B35A - count the long timer on from `long_timer`; the short timer counts too, and at its interval the object's
## +$16 bit 0 clears and the damage is drawn: the type word's upper twelve bits, spread by a draw of -2..+1 (the
## carry the draw leaves is added in), applied directly (8F:C0D8) unless the object's +$10 bit 5 is set; the short
## timer restarts at zero. Returns the accumulator the routine leaves (the short timer plus one, or zero).
func _timed_damage_tick(slot: int, long_timer: int) -> int:
	put16(get16(STATUS_DATA_A), w16(long_timer + 1))
	var short_timer := get16(get16(STATUS_DATA_B))
	if short_timer < STATUS_SHORT_LIMIT:
		put16(get16(STATUS_DATA_B), w16(short_timer + 1))
		return w16(short_timer + 1)
	put_slot16(slot, 0x0016, slot16(slot, 0x0016) & 0xFFFE)
	var type_word := rd16(STATUS_TYPE_WORDS + slot16(slot, 0x0060))
	var base := type_word >> 4
	put16(0x0012, base)
	var drawn := random_draw(STATUS_DRAW_SITE, ((type_word >> 3) & 1) == 1)
	var amount := w16((int(drawn.value) & 3) - 2 + base + (1 if drawn.add_one else 0))
	_status_damage(slot, amount)
	put16(get16(STATUS_DATA_B), 0)
	return 0


## 91:B304 - the pulse damage effect: its second word is the damage base (taken from the owner's damage word, or the
## default one, when it is zero; the owner dp $6C then becomes the record the damage lands on); its first word counts
## frames and below $00F0 it only counts on. Otherwise (the word zero or past the limit) a draw of 0..15 is added to
## the base and applied directly (91:B503, 8F:C0D8), and the first word restarts at one. A first word past the limit
## rotates a set bit into the draw (the compare's carry); a zero one rotates the carry the caller handed in.
func _step_pulse_damage(slot: int, carry: bool) -> void:
	var target := slot
	if get16(get16(STATUS_DATA_B)) == 0:
		target = get16(STATUS_OWNER_CELL)
		if target != 0:
			put16(get16(STATUS_DATA_B), slot16(target, STATUS_OWNER_DAMAGE_WORD))
		else:
			put16(get16(STATUS_DATA_B), get16(STATUS_DEFAULT_DAMAGE))
	var counter := get16(get16(STATUS_DATA_A))
	if counter != 0 and counter < STATUS_PULSE_LIMIT:
		put16(get16(STATUS_DATA_A), w16(counter + 1))
		return
	var drawn := random_draw(STATUS_PULSE_DRAW_SITE, carry if counter == 0 else true)
	var amount := w16((int(drawn.value) & 0x000F) + get16(get16(STATUS_DATA_B)))
	_status_damage(target, amount)
	put16(get16(STATUS_DATA_A), 1)


## 91:B503 - the amount goes to dp $12; unless the record's +$10 bit 5 is set it is applied directly (8F:C0D8).
func _status_damage(target: int, amount: int) -> void:
	put16(0x0012, amount)
	if (slot16(target, 0x0010) & 0x0020) == 0:
		apply_direct_damage(target, amount)


## 91:B39C - the unbind effect: its timer counts to $0708 frames; at the end the object's bit 14 of +$14 drops and
## the effect comes off (91:B3A9); a timer of zero sets that bit first.
func _step_unbind(slot: int) -> void:
	var timer := get16(get16(STATUS_DATA_A))
	if timer == 0:
		put_slot16(slot, STATUS_PALETTE_CURSOR, slot16(slot, STATUS_PALETTE_CURSOR) | 0x4000)
	elif timer >= STATUS_LONG_LIMIT:
		end_arm_unbind(slot)
		return
	put16(get16(STATUS_DATA_A), w16(timer + 1))


## 91:C4C5 - the palette step of the object in Y: its cursor (+$14) moves on by four, the record the cursor named
## goes into the fixed palette line 4 (90:CEB5) and the line the routine hands back becomes the object's palette
## (+$0C). The carry comes back set.
func advance_effect_palette(slot: int) -> bool:
	var cursor := slot16(slot, STATUS_PALETTE_CURSOR)
	put_slot16(slot, STATUS_PALETTE_CURSOR, w16(cursor + 4))
	var line := fixed_palette_line_4(rom16(STATUS_PALETTE_RECORDS + cursor))
	put_slot16(slot, 0x000C, line)
	return true
