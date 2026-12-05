## script_commands.gd — the object-script command set of the bank-$91 tail (mission port-225, tail D).
##
## The scripts of the object records live in ROM bank $91 behind the record's cursor word +$14; each command
## holds its words at the cursor (the +$02, +$04, ... words below), and the handlers here run one command each:
## the cursor steps past the words the command consumes, the record's fields change, and the callees are the
## readable models the engine already holds — the script-record starter 90:817B (ring.gd script_record), the
## sound sender 8C:8662 (objpass sound.gd play_effect), the direction 80:AEAB (objpass.gd direction_of), the
## random step 80:859B (objpass rng_step.gd, run natively on its state cells), and the effect-slot pair
## 8E:DF85 / 8E:DF9F of this folder (tail_d/effect_slots.gd). The player entities $4E89 (the boy) and $4F37
## (the dog) are the special ids the relink and capture commands test.
##
## Nothing here is wired into the engine's dispatch: the recorded-call check drives these entries. They run
## over the object-pass host on their own.
extends "res://engine/hub_screens/object_scripts.gd"

const Ring = preload("res://engine/ring/ring.gd")
const EffectSlots = preload("res://engine/tail_d/effect_slots.gd")

# WRAM ($7E0000) is the entity chain's constant this host inherits.
const SCRIPT_BANK := 0x910000
const SOUND_TABLE := 0x8C8700
const MASK_TABLE := 0x91AE15
const SCENE_STAGE := 0x0106
const CAPTURE_FLAG := 0x0B4B
const BOY_ENTITY := 0x4E89
const DOG_ENTITY := 0x4F37


## The word at `at` of the script command whose cursor word is `cursor` (ROM bank $91, the scripts' bank).
func _command_word(cursor: int, at: int) -> int:
	return rd16((SCRIPT_BANK + at + cursor) & 0xFFFFFF)


## 91:97BD - start the record's sub-script: the script id `script_id` (anything but $FFFF) starts a new script
## record (90:817B) on the record, the record's pending words +$06, +$08, +$0A and +$0C clear, the running bit
## (+$26 bit 1) clears, and the sub-record pointer +$2C takes the record offset + $2E. Returns the sub-record
## pointer in A.
func record_start_script(record: int, script_id: int) -> int:
	if script_id != 0xFFFF:
		Ring.new(self).script_record(record, script_id)
	store(WRAM | (record + 0x26), rd16(WRAM | (record + 0x26)) & 0xFFFD, 2)
	store(WRAM | (record + 0x06), 0, 2)
	store(WRAM | (record + 0x08), 0, 2)
	store(WRAM | (record + 0x0A), 0, 2)
	store(WRAM | (record + 0x0C), 0, 2)
	store(WRAM | (record + 0x2C), (record + 0x2E) & 0xFFFF, 2)
	return (record + 0x2E) & 0xFFFF


## 91:98E2 - release the effect slot the record holds: the slot named by the record's +$4C word loses its
## in-use bit (+$18 word cleared) and the record's control word +$26 zeroes.
func record_release_slot(record: int) -> void:
	var slot := rd16(WRAM | (record + 0x4C))
	store(WRAM | ((0x0018 + slot) & 0xFFFF), 0, 2)
	store(WRAM | (record + 0x26), 0, 2)


## 91:9932 - the direction bucket (0..7) of the angle byte at the record's +$44: the angle's magnitude counts
## in steps of sixteen plus one, and the step picks the bucket — the first step is bucket 0, the next pairs
## count up for positive angles (1, 1, 2, 2, 3, 3) and down for negative ones (7, 7, 6, 6, 5, 5), and a step
## past seven is the wide bucket 4. Returns the bucket in A.
func angle_bucket(record: int) -> int:
	var angle := rd8(WRAM | (record + 0x44))
	var negative := angle >= 0x80
	var magnitude := angle if not negative else (0x100 - angle) & 0xFF
	var step := (magnitude >> 4) + 1
	if step >= 8:
		return 4
	if step == 1:
		return 0
	return (8 - (step >> 1)) if negative else (step >> 1)


## 91:99D8 - the conditional two-word cursor step: while the entity at dp $4C holds bit 8 of its wait word
## +$16 set, the record's script cursor +$14 stays; otherwise it advances two words.
func script_step_cursor(record: int, holder: int) -> void:
	if rd16(WRAM | (holder + 0x16)) & 0x0100 != 0:
		return
	store(WRAM | (record + 0x14), (rd16(WRAM | (record + 0x14)) + 2) & 0xFFFF, 2)


## 91:99EC - the script command that plays a sound effect: the 4-byte command at the cursor names a table
## index in its +$02 word; the word at 8C:8700 + the index names the effect, and a word with bit 15 set plays
## nothing. Returns the sender's handshake word in A (or the negative word when nothing plays).
func script_sound_effect(record: int) -> int:
	var cursor := rd16(WRAM | (record + 0x14))
	store(WRAM | (record + 0x14), (cursor + 4) & 0xFFFF, 2)
	var index := _command_word(cursor, 0x0002)
	var effect := rd16((SOUND_TABLE + index) & 0xFFFFFF)
	if effect >= 0x8000:
		return effect
	return Sound.play_effect(self, effect)


## 91:9A94 - the script command that spawns an effect record: the 12-byte command at the cursor holds the
## effect's words. The record's +$54 word marks none, the sub-script 91:97BD starts with the command's +$0A
## word, the entity at dp $4C hands its position words +$1A / +$1C to the record's +$48 / +$4A, a random byte
## (sign-extended) lands at +$42, the direction of the sub-record's position (+$2E's +$1A / +$1C words minus
## the record's +$48 / +$4A, through 80:AEAB) lands at +$46, and their sum at +$44. An effect slot is
## allocated (8E:DF85) whose number lands at +$4C and whose seed is the +$42 word (8E:DF9F); the slot's first
## words take the command's +$06, +$04 and +$08 words, and the deltas and legs of the direction sit in
## dp $02 / $04 / $12 / $14 as the original leaves them.
func script_spawn_effect(record: int, entity: int) -> void:
	store(WRAM | (record + 0x54), 0xFFFF, 2)
	var cursor := rd16(WRAM | (record + 0x14))
	store(WRAM | (record + 0x14), (cursor + 12) & 0xFFFF, 2)
	var word_02 := _command_word(cursor, 0x0002)
	var word_04 := _command_word(cursor, 0x0004)
	var word_06 := _command_word(cursor, 0x0006)
	var word_08 := _command_word(cursor, 0x0008)
	var word_0A := _command_word(cursor, 0x000A)
	store(WRAM | (record + 0x40), word_02, 2)
	record_start_script(record, word_0A)
	store(WRAM | (record + 0x48), rd16(WRAM | (entity + 0x1A)), 2)
	store(WRAM | (record + 0x4A), rd16(WRAM | (entity + 0x1C)), 2)
	var drawn: Dictionary = RngStep.step(self, false)
	var low := int(drawn.value) & 0x00FF
	var spin := low if low < 0x80 else low | 0xFF00
	store(WRAM | (record + 0x42), spin, 2)
	var sub := rd16(WRAM | (record + 0x2E))
	var dx := (rd16(WRAM | (sub + 0x1A)) - rd16(WRAM | (record + 0x48))) & 0xFFFF
	var dy := (rd16(WRAM | (sub + 0x1C)) - rd16(WRAM | (record + 0x4A))) & 0xFFFF
	store(WRAM | 0x0002, dx, 2)
	store(WRAM | 0x0004, dy, 2)
	var direction := direction_of(dx, dy)
	store(WRAM | (record + 0x46), direction, 2)
	var slots := EffectSlots.new()
	slots.adopt(self)
	var found := slots.effect_slot_free()
	store(WRAM | (record + 0x4C), found.slot, 2)
	slots.effect_slot_init(spin, found.slot)
	store(WRAM | (record + 0x44), (spin + direction) & 0xFFFF, 2)
	store(WRAM | ((0x0004 + found.slot) & 0xFFFF), word_08, 2)
	store(WRAM | ((0x0000 + found.slot) & 0xFFFF), word_06, 2)
	store(WRAM | ((0x0002 + found.slot) & 0xFFFF), word_04, 2)


## 91:9B42 - the 4-byte script command that starts a sub-script: the command's +$02 word names the script and
## the record's sub-script start 91:97BD runs with it. Returns the sub-record pointer in A.
func script_call_script(record: int) -> int:
	var cursor := rd16(WRAM | (record + 0x14))
	store(WRAM | (record + 0x14), (cursor + 4) & 0xFFFF, 2)
	return record_start_script(record, _command_word(cursor, 0x0002))


## 91:9B8B - the 4-byte script command that stops the script and starts a new script record: the record's
## running bit (+$26 bit 1) clears and the command's +$02 word starts the record's script record (90:817B).
func script_stop_and_restart(record: int) -> void:
	store(WRAM | (record + 0x26), rd16(WRAM | (record + 0x26)) & 0xFFFD, 2)
	var cursor := rd16(WRAM | (record + 0x14))
	store(WRAM | (record + 0x14), (cursor + 4) & 0xFFFF, 2)
	Ring.new(self).script_record(record, _command_word(cursor, 0x0002))


## 91:9C1A - the 6-byte script command that writes a field of the record: the command's +$02 word names the
## field's offset from the record, and its +$04 word is stored there. The original holds the record in dp $12
## and the word in dp $16 while it works.
func script_set_field(record: int) -> void:
	var cursor := rd16(WRAM | (record + 0x14))
	var word_04 := _command_word(cursor, 0x0004)
	var offset := _command_word(cursor, 0x0002)
	store(WRAM | 0x0012, record & 0xFFFF, 2)
	store(WRAM | 0x0016, word_04 & 0xFFFF, 2)
	store(WRAM | ((record + offset) & 0xFFFF), word_04 & 0xFFFF, 2)
	store(WRAM | (record + 0x14), (cursor + 6) & 0xFFFF, 2)


## 91:9C3E - the 2-byte script command that relinks the record's neighbour list: the word array at +$2E walks
## two bytes per entry until a zero word, and every linked record whose flag word +$14 has bit 4 set is
## counted, loses bit 12 of its +$10 word, and has the list entry replaced by the entity at dp $4C. Exactly
## two relinked entries also point the +$2E word itself at the entity and clear +$30. The boy entity $4E89
## skips the walk. The original holds the saved record in dp $6C and the count in dp $02.
func script_relink_neighbours(record: int, entity: int) -> void:
	if entity != BOY_ENTITY:
		store(WRAM | 0x006C, record & 0xFFFF, 2)
		var count := 0
		var walk := record & 0xFFFF
		while true:
			var linked := rd16(WRAM | (walk + 0x2E))
			if linked == 0:
				break
			if rd16(WRAM | (linked + 0x14)) & 0x0010 != 0:
				count += 1
				store(WRAM | (linked + 0x10), rd16(WRAM | (linked + 0x10)) & 0xEFFF, 2)
				store(WRAM | (walk + 0x2E), entity, 2)
			walk = (walk + 2) & 0xFFFF
		if count == 2:
			store(WRAM | (record + 0x2E), entity, 2)
			store(WRAM | (record + 0x30), 0, 2)
		store(WRAM | 0x0002, count, 2)
	store(WRAM | (record + 0x14), (rd16(WRAM | (record + 0x14)) + 2) & 0xFFFF, 2)


## 91:9DFA - the 10-byte script command that waits for a word: the command's +$02 word is a record pointer
## whose watch word (at +$2F98 of it) must lie between the command's +$04 and +$06 words for the command to
## finish (the cursor advances past all ten bytes); otherwise the cursor jumps to the command's +$08 word.
func script_wait_for_word(record: int) -> void:
	var cursor := rd16(WRAM | (record + 0x14))
	var watch_ptr := _command_word(cursor, 0x0002)
	var low := _command_word(cursor, 0x0004)
	var high := _command_word(cursor, 0x0006)
	var jump := _command_word(cursor, 0x0008)
	var watch := rd16(WRAM | ((0x2F98 + watch_ptr) & 0xFFFF))
	if watch >= low and watch <= high:
		store(WRAM | (record + 0x14), (cursor + 10) & 0xFFFF, 2)
	else:
		store(WRAM | (record + 0x14), jump, 2)


## 91:9E48 - the 2-byte script command that flags every linked record: the word array at +$2E walks two bytes
## per entry until a zero word, and each linked record's +$10 word takes bit $1000.
func script_flag_neighbours(record: int) -> void:
	var walk := record & 0xFFFF
	while true:
		var linked := rd16(WRAM | (walk + 0x2E))
		if linked == 0:
			break
		store(WRAM | (linked + 0x10), rd16(WRAM | (linked + 0x10)) | 0x1000, 2)
		walk = (walk + 2) & 0xFFFF
	store(WRAM | (record + 0x14), (rd16(WRAM | (record + 0x14)) + 2) & 0xFFFF, 2)


## 91:9F7D - the 2-byte script command that ticks a wait: while the scene stage word $0106 is past its early
## entries (above five) the record's wait counter +$16 counts down, and a counter reaching negative ends the
## wait (the counter clears and the cursor advances two words). An early stage ends the wait at once,
## clearing the wait word at the caller's `clear_at` + $16 instead.
func script_tick_wait(record: int, clear_at: int) -> void:
	if rd16(WRAM | SCENE_STAGE) > 5:
		var counted := (rd16(WRAM | (record + 0x16)) - 1) & 0xFFFF
		store(WRAM | (record + 0x16), counted, 2)
		if counted < 0x8000:
			return
		store(WRAM | (record + 0x16), 0, 2)
	else:
		store(WRAM | ((clear_at + 0x16) & 0xFFFF), 0, 2)
	store(WRAM | (record + 0x14), (rd16(WRAM | (record + 0x14)) + 2) & 0xFFFF, 2)


## 91:AC38 - the 2-byte script command that releases the capture: the capture flag word $0B4B takes one, and
## when the record's link word +$2E is one of the two player entities (the boy $4E89, the dog $4F37 — the
## first match moves the test on to the next word of the array) the capture word at the link value + $9A
## clears.
func script_release_capture(record: int) -> void:
	store(WRAM | CAPTURE_FLAG, 1, 2)
	var link := rd16(WRAM | (record + 0x2E))
	var second := link
	if link == BOY_ENTITY:
		store(WRAM | ((link + 0x9A) & 0xFFFF), 0, 2)
		second = rd16(WRAM | (record + 0x30))
	if second == DOG_ENTITY:
		store(WRAM | ((second + 0x9A) & 0xFFFF), 0, 2)
	store(WRAM | (record + 0x14), (rd16(WRAM | (record + 0x14)) + 2) & 0xFFFF, 2)


## 91:AC9D - the walk step of the collision-mask walk: the record at `record` holds a status word +$46, and a
## value other than $FFFF (its bit 15 stripped) indexes the bit table at 91:AE15 whose word is OR'ed into
## dp $16; the walk's next record is six bytes on. Returns the next record in A.
func walk_or_collision_mask(record: int) -> int:
	var status := rd16(WRAM | (record + 0x46))
	if status != 0xFFFF:
		var mask := rd16((MASK_TABLE + (status & 0x7FFF)) & 0xFFFFFF)
		store(WRAM | 0x0016, rd16(WRAM | 0x0016) | mask, 2)
	return (record + 6) & 0xFFFF


## 91:B287 - the empty placeholder the walks step through between records (a bare RTS).
func placeholder_step() -> void:
	pass
