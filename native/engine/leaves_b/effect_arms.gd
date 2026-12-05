## leaves_b/effect_arms.gd — the object-bank effect arms of the melee hit (mission port-216).
##
## An attack's effect table (8F:B65F) hands each target in reach to one arm: the arm rolls the hit (combat_math.gd),
## takes the damage amount, applies it, links the attacker and then does what is its own — an experience award for
## the boy or the dog, an animation restart, seating an id. The attacker comes in the direct-page word $4C and the
## target in the index register Y; every arm hands back the carry (set = the target walk goes on).
##
## Nothing here is wired into the playthrough; the recorded-call check drives these entries over the object pass
## host (objpass/objpass.gd), which carries the whole entity chain.
extends "res://engine/leaves_b/id_slots.gd"

const BOY_DEFEAT_AWARD := 0x8F9714       # the experience routines a defeat calls: the boy's weapon ...
const DOG_DEFEAT_AWARD := 0x8F9787       # ... and the dog
const RESTART_STATE := 0x0078             # an object's animation-state word
const RESTART_STATE_VALUE := 0x0012
const RESTART_SET := 0x4FC2               # the animation set the arm starts
const PARTY_FLAGS_CELL := 0x2261
const TEXT_PTR := 0x22                    # the text pointer: word, then bank
const SEAT_ID_90 := 0x0090                 # the ids the seating arms seat, their messages and their draw sites
const SEAT_ID_88 := 0x0088
const SEAT_ID_60 := 0x0060
const MESSAGE_90 := 0x1F4D
const MESSAGE_88 := 0x1F58
const MESSAGE_60 := 0x1F63
const MESSAGE_BANK := 0x00C5
const DRAW_SITE_90 := 0x8FB7BE
const DRAW_SITE_88 := 0x8FB819
const DRAW_SITE_CHOICE := 0x8FB853
const STREAM_CURSOR_CELL := 0x5D         # the record stream cursor an arm hands on (word, then bank)
const SLOT_NO_RESTART_FLAG := 0x0016          # +$16 bit zero: the target takes no restart


## 8F:B6ED - a hit that deals the effect record's own power straight as the base amount: an unhittable target
## passes the arm by (the carry set); otherwise the amount is spread around the record's word at $0E9E, applied
## to the target, the attacker linked, the effect record (the word at $0EA0) cleared at +$10 and the defeat
## experience given. Hands back the carry clear.
func effect_hit_base_amount(attacker: int, target: int) -> bool:
	if not target_hittable_roll(attacker, target):
		return true
	var amount := damage_from_base(rd16(EFFECT_POWER))
	apply_amount_to_target(amount, target)
	link_attacker_to_target(attacker, target)
	_put_word(WRAM + rd16(EFFECT_RECORD) + SLOT_FLAGS_10, 0)
	award_defeat_experience(attacker, target)
	return false


## 8F:B70B - the damage arm whose defeat award is the boy's: a hit rolls the attacker's amount, applies it and
## links the attacker; a blow that took the target's whole remaining health ends with the award (8F:9714).
func damage_arm_boy(attacker: int, target: int) -> bool:
	return apply_damage_effect(attacker, target, BOY_DEFEAT_AWARD)


## 8F:B72E - the same arm with the dog's defeat award (8F:9787).
func damage_arm_dog(attacker: int, target: int) -> bool:
	return apply_damage_effect(attacker, target, DOG_DEFEAT_AWARD)


## 8F:B751 - a hit arm that restarts the attacker's animation: a hit rolls and applies the amount and links the
## attacker; unless the target is flagged against it (+$16 bit zero), the attacker's animation state becomes $12,
## the animation set at $4FC2 starts on the attacker and the attacker's first three record bytes become the stream cursor at $5D. Hands back the carry
## clear when the animation was restarted, set otherwise.
func hit_arm_restart_attacker_animation(attacker: int, target: int) -> bool:
	if not hit_roll(attacker, target):
		return true
	apply_amount_to_target(damage_amount_of_attacker(attacker, target), target)
	link_attacker_to_target(attacker, target)
	if _entity(target, SLOT_NO_RESTART_FLAG) & 0x0001:
		return true
	_set_entity(attacker, RESTART_STATE, RESTART_STATE_VALUE)
	anim_set_animation(attacker, RESTART_SET)
	_put_word(WRAM + STREAM_CURSOR_CELL, rd16(WRAM + attacker))
	_put_word(WRAM + STREAM_CURSOR_CELL + 1, rd16(WRAM + attacker + 1))
	return false


## The defeat experience of the arm's tail: when the amount applied is not zero and not below the target's
## remaining-health word (+$2A), the boy (slot $4E89) or the dog (slot $4F37) as the attacker gets the award.
func award_defeat_experience(attacker: int, target: int) -> void:
	var amount := rd16(DAMAGE_AMOUNT)
	if amount == 0 or _below16(amount, _entity(target, SLOT_FLAGS_2A)):
		return
	if attacker == BOY_SLOT:
		gain_experience(BOY_DEFEAT_AWARD)
	elif attacker == DOG_SLOT:
		gain_experience(DOG_DEFEAT_AWARD)


## 8F:B7A4 - a hit arm that can seat an id: unless the party flags (7E:2261) bit seven bar it, a hit rolls and applies the
## amount and links the attacker; one hit in four then seats id $90 in the target's open id slot and logs
## that id's message. Hands back the carry set.
func hit_arm_seat_id_90(attacker: int, target: int) -> bool:
	if cell16(PARTY_FLAGS_CELL) & 0x0080:
		return true
	if not hit_roll(attacker, target):
		return true
	apply_amount_to_target(damage_amount_of_attacker(attacker, target), target)
	var carry := link_attacker_to_target(attacker, target)
	var drawn := int(random_draw(DRAW_SITE_90, carry).value)
	if drawn & 0x0003:
		return true
	seat_id_in_open_slot(SEAT_ID_90, target)
	_log_message(MESSAGE_90)
	return true


## 8F:B807 - the same arm for id $88: the party flags do not bar it; a hit that survives one
## draw in eight sets the effect word at $0E9E to five, clears dp $6C, seats the id and logs its message.
func hit_arm_seat_id_88(attacker: int, target: int) -> bool:
	if not hit_roll(attacker, target):
		return true
	apply_amount_to_target(damage_amount_of_attacker(attacker, target), target)
	var carry := link_attacker_to_target(attacker, target)
	var drawn := int(random_draw(DRAW_SITE_88, carry).value)
	if drawn & 0x0007:
		return true
	_seat_id_88(target)
	return true


## 8F:B841 - the arm that picks between two ids: after the hit, the draw's low two bits must be clear; its
## next bit then chooses id $88 (as 8F:B807 does) or id $60 with its own message.
func hit_arm_seat_id_88_or_60(attacker: int, target: int) -> bool:
	if not hit_roll(attacker, target):
		return true
	apply_amount_to_target(damage_amount_of_attacker(attacker, target), target)
	var carry := link_attacker_to_target(attacker, target)
	var drawn := int(random_draw(DRAW_SITE_CHOICE, carry).value)
	if drawn & 0x0003:
		return true
	if drawn & 0x0004:
		_seat_id_88(target)
		return true
	seat_id_in_open_slot(SEAT_ID_60, target)
	_log_message(MESSAGE_60)
	return true


## The seat of id $88: effect word $0E9E := 5, dp $6C := 0, the id $88 seated, its message logged.
func _seat_id_88(target: int) -> void:
	set_cell16(EFFECT_ARM_POWER, 5)
	set_cell16(0x6C, 0)
	seat_id_in_open_slot(SEAT_ID_88, target)
	_log_message(MESSAGE_88)


## Point the text pointer (dp $22 word, $24 bank) at a message and append it to the text log (8C:C8E4).
func _log_message(pointer_low: int) -> void:
	set_cell16(TEXT_PTR, pointer_low)
	set_cell16(TEXT_PTR + 2, MESSAGE_BANK)
	load("res://engine/vmhost/routines.gd").new(self).log_text_pointer()
