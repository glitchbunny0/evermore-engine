## record_step.gd — the record step 91:9750 and its routine 91:AB20 (mission port-244).
##
## The record tables of the pass 91:98EE (pass/small.gd pass_record_steps) run one step routine per record: 91:9750
## names it by the record's list entry (+$14). The routine here is 91:AB20, the list draw that projects every object
## of the record's list (the word array at +$2E, up to a zero word) onto the screen: from the record's own
## coordinates (+$16, +$18, +$1A) and the object's (+$1A, +$1C, +$1E) the hardware multiplier and divider (every
## divisor $51) give the position at which the record's own sprite (90:81BD, drawn by 80:9032) is drawn once per
## object. The routine's calls are the object script step (90:80D2, objpass.gd run_scripts) and that sprite draw
## (sprites/system.gd, the same call as flight.gd draw_object).
##
## The step 91:9750 itself stays in pass/small.gd (pass_record_step: the routine table 91:8000 dispatch); the entry
## below hands the record to it, so the recorded-call check can drive 91:9750 on its own.
extends "res://engine/tail_d/script_commands.gd"

const Small = preload("res://engine/pass/small.gd")
const SpriteSystem = preload("res://engine/sprites/system.gd")

const RS_CAMERA_X := 0x0059               # direct page: the camera's two words
const RS_CAMERA_Y := 0x005B
const RS_DIVISOR := 0x51
const RS_ATTRIBUTE := 0x30


func _rw(addr: int) -> int:
	return rd16(WRAM | (addr & 0xFFFF))


func _rput(addr: int, v: int) -> void:
	store(WRAM | (addr & 0xFFFF), v & 0xFFFF, 2)


## A byte pair swapped (XBA over a 16-bit value).
func _swap(v: int) -> int:
	v &= 0xFFFF
	return ((v & 0xFF) << 8) | (v >> 8)


## The multiplier: the word $4202 (multiplicand low, multiplier high), the product word $4216.
func _multiply(pair: int) -> int:
	store(0x004202, pair & 0xFFFF, 2)
	return rd16(0x004216)


## 91:9750 - the record step (the record in Y): its list entry (+$14) names the step routine of the table 91:8000.
## Returns the routine's carry (set: the record steps again).
func record_step(record: int) -> bool:
	return Small.pass_record_step(self, record)


## 91:AAF1 - the step that starts a projection (the record's +$28 word names the entity it follows): the entity's
## +$1A and +$1C words become the record's +$16 and +$18, +$1A clears, +$1C takes $28 and +$1E takes $51, the
## countdown +$22 takes two and the cursor (+$14) steps two on. The carry is set.
func script_start_projection(record: int) -> bool:
	var entity := _rw(record + 0x28)
	_rput(record + 0x16, _rw(entity + 0x1A))
	_rput(record + 0x18, _rw(entity + 0x1C))
	_rput(record + 0x1A, 0)
	_rput(record + 0x1C, 0x0028)
	_rput(record + 0x1E, RS_DIVISOR)
	_rput(record + 0x22, 2)
	_rput(record + 0x14, _rw(record + 0x14) + 2)
	return true


## 91:AB20 - the list draw of a record (in Y) by projection. A record whose +$1E word is negative only ends the
## step (countdown +$22 down, entry +$14 two on, carry set). Otherwise, with the pending flag set when +$1C is
## zero: a nonzero countdown +$22 (not two) counts down and the object script runs (90:80D2); then for each object of
## the list its screen position follows from two multiply-and-divide sums (the record's +$1A / +$1C words and the
## camera words $59 / $5B enter them), the attribute word $06 is $30, and the record's sprite is drawn. At the list's
## end the list cursor +$2C returns to +$2E, +$1E counts down, +$1A takes +$1C and +$1C counts down; the step ends
## with the carry set (with the pending flag, as the early end) or clear.
func record_projection(record: int) -> bool:
	if (_rw(record + 0x1E) & 0x8000) != 0:
		return _projection_end(record)
	var pending := _rw(record + 0x1C) == 0
	var countdown := _rw(record + 0x22)
	if countdown != 0:
		if countdown != 2:
			_rput(record + 0x22, countdown - 1)
		run_object_script(record)
		if not errors.is_empty():
			return false
	var cursor := _rw(record + 0x2C)
	var object := _rw(cursor)
	while true:
		_project_object(record, object)
		if not errors.is_empty():
			return false
		_rput(record + 0x2C, _rw(record + 0x2C) + 2)
		object = _rw(_rw(record + 0x2C))
		if object == 0:
			break
	_rput(record + 0x2C, record + 0x2E)
	_rput(record + 0x1E, _rw(record + 0x1E) - 1)
	_rput(record + 0x1A, _rw(record + 0x1A) + _rw(record + 0x1C))
	_rput(record + 0x1C, _rw(record + 0x1C) - 1)
	if pending:
		return _projection_end(record)
	return false


## The early end of 91:AB20: countdown +$22 down, the entry +$14 two on, carry set.
func _projection_end(record: int) -> bool:
	_rput(record + 0x22, _rw(record + 0x22) - 1)
	_rput(record + 0x14, _rw(record + 0x14) + 2)
	return true


## The body of the list loop of 91:AB20 for one object of the record's list: the position (direct page $02, $04) in
## the 16-bit sums of the original, the attribute word $06, and the record's sprite (90:81BD).
func _project_object(record: int, object: int) -> void:
	var depth := _rw(record + 0x1E)
	var camera_x := _rw(RS_CAMERA_X)
	var camera_y := _rw(RS_CAMERA_Y)
	var across := _multiply(((_swap(_rw(object + 0x1A) - camera_x) | RS_DIVISOR) - depth) & 0xFFFF)
	var along := _multiply(_swap(_rw(record + 0x16) - camera_x) | depth)
	divide((across + along) & 0xFFFF, RS_DIVISOR)
	store(WRAM | 0x0008, _rw(record + 0x1A) >> 2, 2)
	store(WRAM | 0x0002, rd16(0x004214), 2)
	var height := (((_rw(object + 0x1E) ^ 0x7FFF) >> 4) - 0x0800 + _rw(object + 0x1C) - camera_y) & 0xFFFF
	across = _multiply(((_swap(height) | RS_DIVISOR) - depth) & 0xFFFF)
	along = _multiply(_swap(_rw(record + 0x18) - camera_y) | depth)
	divide((across + along) & 0xFFFF, RS_DIVISOR)
	store(WRAM | 0x0006, RS_ATTRIBUTE, 2)
	store(WRAM | 0x0004, (rd16(0x004214) - _rw(0x0008)) & 0xFFFF, 2)
	_draw_record_sprite(record)


## The record's sprite as 90:81BD draws it: no sprite word (+$06), nothing; else the word into $26, the bank byte
## (+$08) into $28 and the attribute byte (+$0C) into $06, then the sprite emitter 80:9032 (the call of flight.gd
## draw_object).
func _draw_record_sprite(record: int) -> void:
	var sprite := _rw(record + 0x06)
	if sprite == 0:
		return
	store(WRAM | 0x0026, sprite, 2)
	store(WRAM | 0x0028, rd8(WRAM | ((record + 0x08) & 0xFFFF)), 1)
	store(WRAM | 0x0006, rd8(WRAM | 0x0006) | rd8(WRAM | ((record + 0x0C) & 0xFFFF)), 1)
	SpriteSystem.run(self, 0x809032)


## 91:9B27 - the 6-byte script command that sets a record's countdown pair: the cursor (+$14) steps six on, the
## command's +$02 word goes to +$54 and its +$04 word to +$56. The step ends with the carry set.
func script_set_pair(record: int) -> bool:
	var cursor := _rw(record + 0x14)
	_rput(record + 0x14, cursor + 6)
	_rput(record + 0x54, _command_word(cursor, 0x0002))
	_rput(record + 0x56, _command_word(cursor, 0x0004))
	return true


## 91:9B58 - the script command that ends the script and frees its effect slot: the release 91:98E2, then the
## cursor (+$14) clears. The carry is clear.
func script_release_and_end(record: int) -> bool:
	record_release_slot(record)
	_rput(record + 0x14, 0)
	return false


## 91:9B5C - the script command that ends the script: the cursor (+$14) clears. The carry is clear.
func script_end(record: int) -> bool:
	_rput(record + 0x14, 0)
	return false


## 91:9EA2 - the 2-byte script command that frees every record of the list: the word array at +$2E walks two bytes
## per entry until a zero word, and each linked record loses bit 12 of its +$10 word; the cursor steps two on.
## The carry is set.
func script_unflag_list(record: int) -> bool:
	var walk := record
	while _rw(walk + 0x2E) != 0:
		var linked := _rw(walk + 0x2E)
		_rput(linked + 0x10, _rw(linked + 0x10) & 0xEFFF)
		walk = (walk + 2) & 0xFFFF
	_rput(record + 0x14, _rw(record + 0x14) + 2)
	return true


## 91:9F9B - the 8-byte script command that seats three words: the command's +$02 word goes to $2409, its +$04
## word to $240B and its +$06 word to direct page $C9; the word in direct page $C3 counts up and the cursor
## (+$14) steps eight on. The carry is set.
func script_seat_words(record: int) -> bool:
	var cursor := _rw(record + 0x14)
	_rput(0x2409, _command_word(cursor, 0x0002))
	_rput(0x240B, _command_word(cursor, 0x0004))
	_rput(0x00C9, _command_word(cursor, 0x0006))
	_rput(0x00C3, _rw(0x00C3) + 1)
	_rput(record + 0x14, cursor + 8)
	return true


## 91:C539 - the 2-byte script command that clears a word of a table: the word at +$13E4 of the record's +$0C
## pointer clears and the cursor (+$14) steps two on. The carry is set.
func script_clear_table_word(record: int) -> bool:
	_rput(record + 0x14, _rw(record + 0x14) + 2)
	_rput(_rw(record + 0x0C) + 0x13E4, 0)
	return true


## 91:C54A - the 2-byte script command that gives every record of the list its own colour line back: the cursor
## (+$14) steps two on, and each linked record of the word array at +$2E takes its own palette line (90:CDFF).
## The carry is clear.
func script_restore_list_palettes(record: int) -> bool:
	_rput(record + 0x14, _rw(record + 0x14) + 2)
	var walk := record
	while _rw(walk + 0x2E) != 0:
		restore_own_palette_line(_rw(walk + 0x2E))
		if not errors.is_empty():
			return false
		walk = (walk + 2) & 0xFFFF
	return false


const RS_BOY_ENTITY := 0x4EA1             # the walks' ends: the boy's and the dog's records one past the pair
const RS_DOG_ENTITY := 0x4F4F
const RS_PARTY_WORDS := [0x0F40, 0x0F42]


## 91:AC64 - the 2-byte script command that collects the party's collision masks: the capture flag word $0B4B
## clears, then for each of the two party records ($0F40 and $0F42 name their first) the walk step 91:AC9D runs
## over the record chain up to the end mark of the pair, OR-ing the masks into direct page $16; the total lands in
## the party record's +$9A word (the word stays in $16 after the second). The cursor (+$14) steps two on. The carry is set.
func script_collect_masks(record: int) -> bool:
	_rput(0x0016, 0)
	_rput(0x0B4B, 0)
	for k in range(2):
		var walk := _rw(RS_PARTY_WORDS[k])
		while true:
			walk = walk_or_collision_mask(walk)
			if walk == (RS_BOY_ENTITY if k == 0 else RS_DOG_ENTITY):
				break
		_rput(_rw(RS_PARTY_WORDS[k]) + 0x9A, _rw(0x0016))
		if k == 0:
			_rput(0x0016, 0)
	_rput(record + 0x14, _rw(record + 0x14) + 2)
	return true


## 91:ACBF - the 4-byte script command that seats an id on every record of the list: the command's +$02 word is
## the id (direct page $1E), the cursor (+$14) steps four on, and each linked record of the word array at +$2E
## gets the id seated in an open slot (91:B514, leaves_b/id_slots.gd). The carry is set.
func script_seat_id_on_list(record: int) -> bool:
	_rput(0x001A, 0)
	_rput(0x006C, record)
	var cursor := _rw(record + 0x14)
	_rput(record + 0x14, cursor + 4)
	var id := _command_word(cursor, 0x0002)
	_rput(0x001E, id)
	_rput(0x0020, record)
	var combat = _combat()
	var walk := record
	while _rw(walk + 0x2E) != 0:
		combat.seat_id_in_open_slot(id, _rw(walk + 0x2E))
		walk = (walk + 2) & 0xFFFF
	adopt(combat)
	return true


## 91:9C86 - the 2-byte script command that hurts every record of the list: the record's +$2A word is the base
## amount; an object of the pool (below the boy's $4E89) takes it scaled on the PPU multiplier (the base times
## four against $40 less its type's defence byte, the product's middle word), a party record the base less its
## defence word; the amount runs from one to $3E7 and is applied to the record (8F:C068); the amounts sum into
## +$2A. The cursor (+$14) steps two on. The carry is clear.
func script_hurt_list(record: int) -> bool:
	_rput(record + 0x14, _rw(record + 0x14) + 2)
	_rput(0x006C, record)
	var base := _rw(record + 0x2A)
	_rput(0x0002, base)
	_rput(0x0004, 0)
	var combat = _combat()
	var walk := record
	while _rw(walk + 0x2E) != 0:
		var target := _rw(walk + 0x2E)
		var defence_at := _rw(target + 0x60) + 0x8E001D
		var amount: int
		if target < 0x4E89:
			ppu_multiply((_rw(0x0002) << 2) & 0xFFFF, (0x40 - rd8(defence_at)) & 0xFF)
			amount = rd16(0x002135)
		else:
			amount = (_rw(0x0002) - rd16(defence_at)) & 0xFFFF
		if ((amount - 1) & 0x8000) != 0:
			amount = 1
		if ((amount - 0x03E7) & 0x8000) == 0:
			amount = 0x03E7
		combat.apply_amount_to_target(amount, target)
		if not combat.errors.is_empty():
			adopt(combat)
			return false
		_rput(0x0004, _rw(0x0004) + amount)
		walk = (walk + 2) & 0xFFFF
	adopt(combat)
	_rput(record + 0x2A, _rw(0x0004))
	return false


## The shared combat kit (leaves_b/id_slots.gd over combat_math.gd) on this host's memory.
func _combat():
	var kit = load("res://engine/leaves_b/id_slots.gd").new()
	kit.adopt(self)
	return kit


# The object-script opcode handlers that the draw steps of 91:9B62 and 91:9BAA reach.

## The interpreter's handlers (objpass.gd run_handler) plus four the landed table leaves out: they stop by name in
## the object pass host, so the record steps of this folder run on this class instead.
func run_handler(target: int, opcode: int, slot: int, tick_end: bool) -> void:
	match target:
		0x908989:
			script_effect_sprite(slot)
		0x9089CD:
			script_effect_sprite_by_angle(slot)
		0x908B5F:
			script_clear_field(slot)
		0x908C7A:
			script_mark_running(slot)
		_:
			super.run_handler(target, opcode, slot, tick_end)


## 90:8989 - the script opcode that places an effect's sprite: the effect's position steps (91:9823), the three bytes
## at the script cursor become the object's sprite word (+$06) and bank byte (+$08) and the emit's cells $26..$28,
## the cursor steps three on, and the sprite is drawn (80:9032) at the object's position (+$48, +$4A) less the
## camera, the low bit dropped, with its attribute (+$0C) or $30.
func script_effect_sprite(object: int) -> void:
	effect_step(object)
	_sprite_from_cursor(object, 0)
	advance_script(3)
	_effect_sprite_draw(object, 0xFFFE)


## 90:89CD - the same with a frame chosen by the effect's angle: the angle bucket (91:9932) times three picks the
## three bytes at the script cursor; the cursor steps $18 on, and the sprite is drawn at the position less the
## camera, every bit kept.
func script_effect_sprite_by_angle(object: int) -> void:
	effect_step(object)
	var bucket := angle_bucket(object)
	put16(0x0012, bucket * 2)
	_sprite_from_cursor(object, bucket * 3)
	advance_script(0x18)
	_effect_sprite_draw(object, 0xFFFF)


## 90:8B5F - the script opcode that clears a word of the object: the byte at the script cursor is an offset from
## the object, the word there clears, and the cursor steps one on (dp $12 holds the object).
func script_clear_field(object: int) -> void:
	put16(0x0012, object)
	var offset := script_byte()
	put16(w16(object + offset), 0)
	advance_script(1)


## 90:8C7A - the script opcode that marks the object running: bit 1 of the byte at +$26 is set.
func script_mark_running(object: int) -> void:
	put8(object + 0x0026, get8(object + 0x0026) | 0x02)


## The three script bytes at `at` past the cursor become the object's sprite word and bank byte and the emit cells.
func _sprite_from_cursor(object: int, at: int) -> void:
	var cursor := script_cursor() + at
	for k in range(3):
		var b := rd8(cursor + k)
		put8(object + 0x0006 + k, b)
		put8(0x0026 + k, b)


## The object's emit position (its +$48 / +$4A less the camera, `mask` on both), the attribute word and the draw.
func _effect_sprite_draw(object: int, mask: int) -> void:
	put16(0x0002, w16(get16(object + 0x0048) - get16(CAMERA_X)) & mask)
	put16(0x0004, w16(get16(object + 0x004A) - get16(CAMERA_Y)) & mask)
	put16(0x0006, get16(object + 0x000C) | 0x0030)
	SpriteSystem.run(self, 0x809032)


## 91:9823 - the effect's position step (the object in Y): the effect record in +$4C takes the object's +$42 word as
## its +$06 and clears its +$0C, steps (8E:DFB2), and hands its +$0E word back as +$42 (+$44 that plus the object's
## +$46); the direction from the object to the first listed record (80:AEAB), kept in +$46, with the speed +$40
## along the +$44 direction (80:B01C) moves the object's position (+$48, +$4A).
func effect_step(object: int) -> void:
	var entity := get16(object + 0x4C)
	put16(entity + 0x06, get16(object + 0x42))
	put16(entity + 0x0C, 0)
	effect_interpolate(entity)
	put16(object + 0x42, get16(entity + 0x0E))
	put16(object + 0x44, w16(get16(object + 0x42) + get16(object + 0x46)))
	var listed := get16(get16(object + 0x2C))
	var dx := w16(get16(listed + 0x1A) - get16(object + 0x48))
	var dy := w16(((get16(listed + 0x1E) ^ 0x7FFF) >> 4) - 0x0800 + get16(listed + 0x1C) - get16(object + 0x4A))
	put16(0x0002, dx)
	put16(0x0004, dy)
	put16(object + 0x46, direction_of(dx, dy))
	put16(0x0006, get16(object + 0x40))
	polar_step(get16(object + 0x44))
	put16(object + 0x48, w16(get16(0x0002) + get16(object + 0x48)))
	put16(object + 0x4A, w16(get16(0x0004) + get16(object + 0x4A)))


## 8E:DFB2 - the eased step of an effect record (in X): its +$0E takes +$0A, the difference +$10 of its +$0C and
## +$06 words runs through the three multiplies of its ease weights (+$00, +$02, +$04) into +$16 (and +$14), and
## the high part of the sum, sign-extended, moves +$0A.
func effect_interpolate(entity: int) -> void:
	put16(entity + 0x0E, get16(entity + 0x0A))
	put16(entity + 0x16, 0)
	var delta := w16(get16(entity + 0x0C) - get16(entity + 0x06))
	put16(entity + 0x10, delta)
	if get16(entity + 0x00) != 0:
		if (delta & 0x8000) == 0:
			put16(entity + 0x16, _multiply(_swap(delta) | get16(entity + 0x00)))
		else:
			put16(entity + 0x16, w16(-_multiply(_swap(w16(-delta)) | get16(entity + 0x00))))
	if get16(entity + 0x02) != 0:
		put16(entity + 0x16, w16(get16(entity + 0x14) + get16(entity + 0x16)))
		if (delta & 0x8000) == 0:
			put16(entity + 0x14, w16(get16(entity + 0x14) + _multiply(_swap(delta) | get16(entity + 0x02))))
		else:
			put16(entity + 0x14, w16(get16(entity + 0x14) - _multiply(_swap(w16(-delta)) | get16(entity + 0x02))))
	if get16(entity + 0x04) != 0:
		var spread := w16(delta - get16(entity + 0x12))
		if (spread & 0x8000) == 0:
			put16(entity + 0x16, w16(get16(entity + 0x16) + _multiply(_swap(spread) | get16(entity + 0x04))))
		else:
			put16(entity + 0x16, w16(get16(entity + 0x16) - _multiply(_swap(w16(-spread)) | get16(entity + 0x04))))
	var sum := get16(entity + 0x16)
	var high := ((sum >> 8) & 0x00FF) if (sum & 0x8000) == 0 else (((sum >> 8) & 0x00FF) | 0xFF00)
	put16(entity + 0x0A, w16(high + get16(entity + 0x0A)))
