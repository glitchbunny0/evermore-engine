## tail_m/object_script_ops.gd — the object-script opcode entries of bank 90 and the palette-record walk
## (missions port-236 tail M and port-243 EFFECT-B751).
##
## The object scripts' interpreter (90:80D2, objpass/objpass.gd run_scripts) hands every opcode byte to the
## word table at 90:8000; the interpreter's dispatch state at each table entry is A and X = the opcode times
## two (the interpreter shifted it to index the table), the object in Y, and the script cursor in dp $5D (word)
## with its bank in dp $5F. This file gives each table entry of the set its own readable function, named by
## what the opcode does; the body is the object pass host's landed model of that entry (objpass/objpass.gd
## run_handler, which holds the per-entry arms), called with the entry's opcode. Where the landed set holds a
## shared readable routine the entry calls it directly (90:CEB5 fixed_palette_line_4, 90:CF5D
## hub/party.gd load_palette_record); 90:CE38 and the 91:C4DD walk below are written here. port-243
## (EFFECT-B751) adds the family's remaining heads: the area step 90:87BF below, the melee-reach attack
## 8F:B597 as this file's run_attack (its walk reaches the restart-animation effect arm 8F:B751 through
## the object-bank model of that arm), and the bolt effect entry's arm 90:DFCC.
##
## Nothing here is wired into the playthrough; the recorded-call check drives these entries over the object
## pass host chain this file extends.
extends "res://engine/hub/party.gd"

const TM_PALETTE_RECORDS := 0x910002        # the palette-script record words the object's cursor walks
const TM_PALETTE_CACHE := 0x127A            # the palette cache's record word per line (objpass PALETTE_RECORD_WORDS)
const TM_LINK_WORD := 0x002E                # object word: the record this object shares its palette line with
const TM_CURSOR_WORD := 0x0014              # object word: the palette-script cursor (a record every four bytes)
const TM_LINE_CELL := 0x000C                # object word: the palette line the object draws with
const TM_BOY_LINE := 0x000C                 # the boy's own colour line
const TM_DOG_LINE := 0x000E                 # the dog's own colour line


## 90:835F - script opcode 0x20, wait: the byte after the opcode is the tick count the object's script sleeps
## for; the cursor steps over it and is saved back into the object. The body is the object pass host's
## run_handler arm of this entry (named here by its address).
func wait_script_frames(object: int) -> void:
	run_handler(0x90835F, 0x20, object, false)


## 90:8371 - script opcodes 1..0x1E, wait: the opcode byte itself is the tick count (the interpreter hands it
## over as the shifted index word in X, so the entry halves it back); the cursor the interpreter already
## stepped past the opcode is saved back into the object. The body is the object pass host's run_handler arm
## of this entry.
func wait_opcode_frames(object: int, index_word: int) -> void:
	run_handler(0x908371, index_word >> 1, object, false)


## 90:841D - script opcodes 0x22..0x2B, animation frame selector: the opcode plus $A9 is the frame byte the
## object's animation draws, and the word after the opcode becomes the object's frame-word at +$06; the
## cursor steps over the word. The body is the object pass host's run_handler arm of this entry.
func select_anim_frame(object: int, index_word: int) -> void:
	run_handler(0x90841D, index_word >> 1, object, false)


## 90:8434 - script opcode 0x2C, size bytes: the byte after the opcode lands in the object's +$09 cell and
## the word after it in +$0A; the cursor steps over both. The body is the object pass host's run_handler arm
## of this entry.
func store_size_operands(object: int) -> void:
	run_handler(0x908434, 0x2C, object, false)


## 90:844C - script opcode 0x5A: the byte after the opcode lands in the object's +$82 cell; the cursor steps
## over it. The body is the object pass host's run_handler arm of this entry.
func store_aux_byte(object: int) -> void:
	run_handler(0x90844C, 0x5A, object, false)


## 90:8458 - script opcode 0x52, motion reset: the object's motion and frame fields clear (the +$82 word, the
## walk words, the target words and the velocity words, with the auxiliary bit $0400 of +$14 dropped first
## when +$16 holds it). The body is the object pass host's handler_reset, named here by its address.
func reset_motion_fields(object: int) -> void:
	run_handler(0x908458, 0x52, object, false)


## 90:848A - script opcode 0x4D: the word after the opcode becomes the object's state word at +$16; the
## cursor steps over it. The body is the object pass host's run_handler arm of this entry.
func store_state_word(object: int) -> void:
	run_handler(0x90848A, 0x4D, object, false)


## 90:849A - script opcode 0x4E, unlink: the object's link word at +$2E clears and the auxiliary bit $0400
## of +$14 drops. The body is the object pass host's run_handler arm of this entry.
func clear_link_word(object: int) -> void:
	run_handler(0x90849A, 0x4E, object, false)


## 90:85AD - script opcode 0x50: the two words after the opcode become the object's target words at +$42
## and +$44; the cursor steps over both. The body is the object pass host's run_handler arm of this entry.
func store_target_words(object: int) -> void:
	run_handler(0x9085AD, 0x50, object, false)


## 90:8671 - script opcode 0x42, step move: the object takes its step towards the tile the script names
## (the words after the opcode, the step style scaled by the frame rate). The body is the object pass host's
## handler_step, named here by its address.
func object_step_move(object: int) -> void:
	run_handler(0x908671, 0x42, object, false)


## 90:86AE - script opcode 0x41, walk move: when the object's map word holds bit $2000 the entity movement
## runs for it (8F:AD02, the readable move_entity over the entity pass). The body is the object pass host's
## run_handler arm of this entry.
func object_walk_move(object: int) -> void:
	run_handler(0x9086AE, 0x41, object, false)


## 90:86C8 - script opcode 0x43: while either of the object's walk words is nonzero its duration word at
## +$05 counts up. The body is the object pass host's run_handler arm of this entry.
func count_walk_duration(object: int) -> void:
	run_handler(0x9086C8, 0x43, object, false)


## 90:86D9 - script opcode 0x44: the object's low walk word past the ambient wait word counts the duration
## word at +$05 up. The body is the object pass host's run_handler arm of this entry.
func count_ambient_duration(object: int) -> void:
	run_handler(0x9086D9, 0x44, object, false)


## 90:86EA - script opcode 0x45: the word after the opcode becomes the object's high walk word at +$20,
## cleared first when the low walk word has reached $0640; the cursor steps over the word. The body is the
## object pass host's run_handler arm of this entry.
func set_high_walk_word(object: int) -> void:
	run_handler(0x9086EA, 0x45, object, false)


## 90:8782 - script opcode 0x2D, restart: the object's script cursor word takes the object's restart word
## and the interpreter's cursor (dp $5D) is set to it. The body is the object pass host's run_handler arm of
## this entry.
func restart_script_cursor(object: int) -> void:
	run_handler(0x908782, 0x2D, object, false)


## 90:878F - script opcode 0x00: the table cell is a bare return; the opcode does nothing.
func no_operation(object: int) -> void:
	run_handler(0x90878F, 0x00, object, false)


## 90:8790 - script opcode 0x21: the table cell is a bare return; the opcode does nothing.
func no_operation_second(object: int) -> void:
	run_handler(0x908790, 0x21, object, false)


## The restart-animation arm 8F:B751 of the effect table (8F:B65F), run over the object-bank model
## (leaves_b/effect_arms.gd hit_arm_restart_attacker_animation, composed onto this host: the model's reads
## and stores travel in this host's tables). The entity chain's own walk (entity/b597.gd
## run_effect_attack, outside this card's fence) stops on this arm; the melee attack this file
## transcribes routes it here. Hands back the arm's carry: clear when the animation was restarted, set
## otherwise.
func effect_arm_restart_animation(attacker: int, target: int) -> bool:
	var arm = load("res://engine/leaves_b/effect_arms.gd").new()
	arm.adopt(self)
	return arm.hit_arm_restart_attacker_animation(attacker, target)


## 8F:B597 - the melee-reach attack of the entity in dp $4C: the attacker's type word picks its effect
## index (the type table word at 8E:0030) into 7E:0E9C, and the walk the routine runs on into (8F:B5A3)
## tries every entity on the active list (7E:3DDF) whose reach box the attack covers: the effect arm the
## table at 8F:B65F names runs on the target — the entity model's six arms (8F:B67D, 8F:B691, 8F:B70B,
## 8F:B72E, 8F:B788 running on into 8F:B790) and, for the arm this card transcribes onto the walk, the
## restart-animation model above; an arm whose carry is clear (the effect took the target: the walk ends)
## returns with the remaining targets unwalked. This override of the entity chain's run_attack
## (entity/b597.gd's, whose walk stops on the arm this one covers) keeps every callee the landed model:
## the reach test 8F:B5C6 (target_in_reach), the six arms, the restart arm.
func run_attack(attacker: int) -> void:
	var attacker_type := _entity(attacker, SLOT_TYPE)
	_put_word(EFFECT_INDEX, rd16(TYPE_EFFECT + attacker_type))
	_put_word(DP_ATTACK_Z, _w16(0x0280 - rd16(DP_ATTACK_Z)))
	var side_mask := (_entity(attacker, SLOT_FLAGS_10) ^ 0x0004) & 0x0004
	var list_mask := 0x5006 | (0x0020 if attacker < BOY_SLOT else 0)
	var target := rd16(ACTIVE_LIST)
	while target != 0:
		if target_in_reach(attacker, target, side_mask, list_mask):
			var effect := rom16(EFFECT_TABLE + rd16(EFFECT_INDEX))
			var completed := false
			match effect:
				EFFECT_ENEMY_DAMAGE:
					completed = apply_enemy_damage(attacker, target)
				EFFECT_DAMAGE_BOY:
					completed = apply_damage_effect(attacker, target, 0x8F9714)
				EFFECT_DAMAGE_DOG:
					completed = apply_damage_effect(attacker, target, 0x8F9787)
				EFFECT_SHELL_HIT:
					completed = apply_shell_hit(attacker, target)
				EFFECT_STING:
					completed = apply_sting_effect(attacker, target, true)
				EFFECT_STING_UNGATED:
					completed = apply_sting_effect(attacker, target, false)
				0xB751:
					completed = effect_arm_restart_animation(attacker, target)
				_:
					stop("8F:B597 effect %04X not transcribed" % effect)
			if not completed:
				return
		target = _entity(target, SLOT_NEXT)


## 90:87BF - script opcode 0x47, the area's own step: the two operand bytes plus the object's +$1C/+$1A
## words become the probe's Y/X, its walk class word (+$18) the attack class, its low walk word (+$1E)
## the attack Z, and the two bytes after the operands the reach half-sizes — then the melee-reach attack
## of the entity in dp $4C runs over the box (8F:B597, this file's run_attack above). The body is the
## object pass host's handler_area_step.
func area_step(object: int) -> void:
	run_handler(0x9087BF, 0x47, object, false)


## 90:DFCC - the bolt effect entry's arm of the effect-arm table at 90:D98A (the effect scan 90:DE90 walks
## it): the entry's life word +$24 counts down, and below zero the entry dies (the clear at 90:DE9E zeroes
## its +$10 flags word); otherwise its start (+$14/+$16) and end (+$20/+$22) words less the camera words
## ($59/$5B) land in the probe cells and the reach cells, its palette-line word (+$0C) with $30 becomes
## the frame word at dp $06, and the bolt walk (91:CA79) draws the bolt a segment at a time. The body is
## the object pass host's bolt_effect arm of that table.
func bolt_effect_arm(entry: int) -> void:
	bolt_effect(entry)


## 90:8832 - script opcode 0x49: the word after the opcode is a palette record; it loads into the fixed
## cache line 6 (90:CE9B) and the object's +$0C word takes 6; the cursor steps over the word. The body is
## the object pass host's run_handler arm of this entry.
func palette_line_six(object: int) -> void:
	run_handler(0x908832, 0x49, object, false)


## 90:8848 - script opcode 0x4A: the word after the opcode is a palette record; it loads into the fixed
## cache line 4 (90:CEB5, with the listed line-4 objects sent back to their own lines first) and the
## object's +$0C and +$74 bytes take 4 through 90:CE38; the cursor steps over the word. The body is the
## object pass host's run_handler arm of this entry.
func palette_line_four_apply(object: int) -> void:
	run_handler(0x908848, 0x4A, object, false)


## 90:885F - script opcode 0x4B: the word after the opcode is a palette record; it loads through the
## palette cache (the line the cache picks, into +$0C, +$74 and +$75); the cursor steps over the word. The
## body is the object pass host's run_handler arm of this entry.
func palette_line_cached(object: int) -> void:
	run_handler(0x90885F, 0x4B, object, false)


## 90:CE38 - the palette line in A onto an object: the byte lands in the object's +$0C word (the line its
## sprites draw with) and in its +$74 byte (the line the palette cache walks the object by).
func apply_palette_line(object: int, line: int) -> void:
	put8(object + TM_LINE_CELL, line & 0xFF)
	put8(object + 0x0074, line & 0xFF)


## 91:C4DD - the object's palette-script record walk: the cursor word (+$14) steps on by four and the
## record at the old cursor (a word of the 91:0002 table) becomes the object's palette line — an object
## whose link word (+$2E) points inside the object pool (below the boy's $4E89) takes the shared line 4
## through the fixed-line entry 90:CEB5; one that links the boy himself takes the boy's own line $0C, and
## any other link past the pool the dog's line $0E (that record loaded by 90:CF5D once its cache word is
## set). Then every nonzero link word from +$2E on (the object's linked records, two bytes apart) receives
## the line through 90:CE38. The carry is set on the way out.
func walk_palette_record(object: int) -> bool:
	var cursor: int = slot16(object, TM_CURSOR_WORD)
	put_slot16(object, TM_CURSOR_WORD, w16(cursor + 4))
	var record: int = rom16(TM_PALETTE_RECORDS + cursor)
	var link: int = get16(object + TM_LINK_WORD)
	var line: int
	if link < BOY_SLOT:
		line = fixed_palette_line_4(record)
	else:
		line = TM_BOY_LINE if link == BOY_SLOT else TM_DOG_LINE
		put16(TM_PALETTE_CACHE + line, record)
		load_palette_record(record, line)
	put_slot16(object, TM_LINE_CELL, line)
	var shared: int = object
	while true:
		var follower: int = get16(shared + TM_LINK_WORD)
		if follower == 0:
			break
		apply_palette_line(follower, line)
		shared += 2
	return true
