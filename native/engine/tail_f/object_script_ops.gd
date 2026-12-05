## tail_f/object_script_ops.gd — object-script operand handlers and effect-record setters (mission port-227).
##
## The object scripts (the interpreter 90:80D2) hand a few operations to small handlers that take the object in the
## index register Y and read their operands from the script cursor in dp $5D (word, then bank): two sound sends
## (a word operand, and an id-table operand with an optional chance gate), two field stores, and — for the effect
## records the spawn arms fill — the spawn arms' tails. Each head is one readable function named by what it does;
## where the object pass host (objpass/objpass.gd) already holds the readable model of the operation, the entry runs
## that model (the doc comment names it).
##
## Nothing here is wired into the playthrough; the recorded-call check drives these entries over the object pass host.
extends "res://engine/objpass/objpass.gd"

const TF_FIELD_SCRATCH := 0x12            # dp: the object base, kept for the indirect store
const TF_EFFECT_VELOCITY_X := 0x20        # effect record: the velocity words
const TF_EFFECT_VELOCITY_Y := 0x22


## 90:88C1 - script op, sound word relative to the leader: an object marked against sound (+$14 bit five, only for a
## record inside the object pool) skips it all; otherwise a nonzero word operand sends the sound command with the
## complement of the leader's word at $4EB7 shifted down two places, and the cursor steps over the operand. The
## routine is the object pass host's handler_sound_word (leader-relative form), named here by its address.
func script_sound_leader_relative(object: int) -> void:
	handler_sound_word(object, true)


## 90:88F8 - script op, sound word: the same send with the word operand itself as the parameter (the object-pool
## sound bypass as above; a zero word sends nothing; the cursor steps over the operand either way).
func script_sound_word(object: int) -> void:
	handler_sound_word(object, false)


## 90:8926 - script op, sound by id: the byte operand picks an entry of the sound id table; unless the entry is
## negative the sound sends through 8C:8662 with the object as its parameter. The routine is the object pass host's
## handler_sound_id (unconditional form).
func script_sound_by_id(object: int) -> void:
	handler_sound_id(object, false)


## 90:8953 - script op, sound by id on a chance: the same lookup, but a random draw gates it — the sound plays only
## when the draw's top two bits are not both clear. The routine is the object pass host's handler_sound_id
## (conditional form).
func script_sound_by_id_chance(object: int) -> void:
	handler_sound_id(object, true)


## 90:8B05 - script op, store a word into an object field: the byte operand is the field's offset in the object, the
## word operand that follows is stored there, and the cursor steps over the three bytes. The object base stays in
## dp $12 on the way out.
func script_store_field_word(object: int) -> void:
	put16(TF_FIELD_SCRATCH, object)
	var field := script_byte()
	advance_script(1)
	var value := script_word()
	put16(w16(object + field), value)
	advance_script(2)


## 90:8B71 - script op, clear three bytes of an object: the byte operand is the offset; the byte there and the word
## after it become zero, and the cursor steps over the operand. The object base stays in dp $12 on the way out.
func script_clear_field_run(object: int) -> void:
	put16(TF_FIELD_SCRATCH, object)
	var field := script_byte()
	put8(w16(object + field), 0)
	put16(w16(object + field + 1), 0)
	advance_script(1)


## 90:DD49 - effect spawn arm that only names its frame arm: the record's +$26 word takes the bolt entry's arm
## index. The routine is the object pass host's run_spawn_arm (this arm), named here by its address.
func spawn_arm_frame_only(entry: int, definition: int = 0) -> void:
	run_spawn_arm(entry, 0xDD49, definition)


## 90:DD7B - effect spawn arm that takes its power from the party's strength word at $0A3F and then launches: the
## record's +$28 word becomes that power and the launch (90:DD84) runs on the definition in dp $06. The routine is
## the object pass host's run_spawn_arm (this arm), named here by its address.
func spawn_arm_party_power(entry: int, definition: int) -> void:
	run_spawn_arm(entry, 0xDD7B, definition)


## 90:DDD9 - set an effect record's velocity to straight down the screen: +$22 takes the accumulator, +$20 clears.
func effect_velocity_vertical(entry: int, speed: int) -> void:
	put16(entry + TF_EFFECT_VELOCITY_Y, speed & 0xFFFF)
	put16(entry + TF_EFFECT_VELOCITY_X, 0)


## 90:DDE1 - set an effect record's velocity to straight across the screen, against the accumulator's sign: +$20
## takes the negated accumulator, +$22 clears.
func effect_velocity_horizontal_reversed(entry: int, speed: int) -> void:
	put16(entry + TF_EFFECT_VELOCITY_X, w16(-speed))
	put16(entry + TF_EFFECT_VELOCITY_Y, 0)
