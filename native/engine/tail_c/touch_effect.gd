## touch_effect.gd — the touch effect of two entities that meet (mission port-224, tail C).
##
## When the slot walk finds a contact (step_arms.gd, 8F:B45C) the two entities that touch each get one chance to
## strike the other, and 8F:B4DD is that exchange. An entity strikes when its touch flags (+$16) carry the
## contact bits ($C000) and its alert word (+$2E) has built up to $400; the entity struck must be a live target:
## none of the barring flags of +$16 / +$10 / +$14, no health lost (+$76 zero), an attack to take (+$2A not
## zero), not the entity that last hit the striker (+$36) and the striker not asleep (+$10 bit 1). The strike is
## the effect arm the striker's type names in the effect table (8F:B65F), exactly as an attack's targets get it
## (the attacker in dp $4C, the target in Y), and it empties the striker's alert word. The exchange runs twice,
## the second time with the two entities swapped.
##
## The arms are the readable effect routines of the engine (entity/b597.gd and leaves_b/effect_arms.gd); this
## file only picks one. The table's entries no recording reaches (8F:B6D5, 8F:B7AC, 8F:B7DE, 8F:9B22) stay named
## stops.
##
## Nothing here is wired into the engine's dispatch.
extends "res://engine/leaves_b/effect_arms.gd"

const TOUCH_FLAGS := 0x0016           # +$16: bits $C000 = the entity can strike on contact
const TOUCH_ALERT := 0x002E           # +$2E: the alert word; $400 on is a strike
const TOUCH_ALERT_NEEDED := 0x0400
const TOUCH_TARGET_BARS_16 := 0x0021
const TOUCH_TARGET_BARS_10 := 0x5022
const TOUCH_TARGET_BARS_14 := 0x070D
const TOUCH_HEALTH := 0x0076
const TOUCH_ATTACK_FLAGS := 0x002A
const TOUCH_LAST_ATTACKER := 0x0036
const TOUCH_STRIKER_ASLEEP := 0x0002  # +$10 bit 1


## 8F:B4DD - the touch effect of entity X on entity Y and then of Y on X: each strikes once when it may.
func touch_effect(first: int, second: int) -> void:
	var first_after := _strike_on_touch(first, second)
	_strike_on_touch(second, first_after)


## One half of 8F:B4DD: `striker` strikes `target` when the conditions of the header hold. Returns the entity the
## direct-page word $4C names when the arm is done (the striker, unless the arm moved it): the second half
## strikes back at that one.
func _strike_on_touch(striker: int, target: int) -> int:
	if not _may_strike(striker, target):
		return striker
	var saved_current := rd16(DP_CURRENT_SLOT)
	_put_word(DP_CURRENT_SLOT, striker)
	var effect := rd16(TYPE_EFFECT + _entity(striker, SLOT_TYPE))
	_run_touch_arm(rom16(EFFECT_TABLE + effect), striker, target)
	var struck_by := rd16(DP_CURRENT_SLOT)
	_put_word(DP_CURRENT_SLOT, saved_current)
	_set_entity(struck_by, TOUCH_ALERT, 0)
	return struck_by


func _may_strike(striker: int, target: int) -> bool:
	if not _entity(striker, TOUCH_FLAGS) & 0xC000:
		return false
	if _below16(_entity(striker, TOUCH_ALERT), TOUCH_ALERT_NEEDED):
		return false
	if _entity(target, TOUCH_FLAGS) & TOUCH_TARGET_BARS_16:
		return false
	if _entity(target, SLOT_FLAGS_10) & TOUCH_TARGET_BARS_10:
		return false
	if _entity(target, SLOT_FLAGS_14) & TOUCH_TARGET_BARS_14:
		return false
	if _entity(target, TOUCH_HEALTH) != 0:
		return false
	if _entity(target, TOUCH_ATTACK_FLAGS) == 0:
		return false
	if striker == _entity(target, TOUCH_LAST_ATTACKER):
		return false
	return not _entity(striker, SLOT_FLAGS_10) & TOUCH_STRIKER_ASLEEP


## The arm the effect table names (8F:B65F entry `arm`), run for the attacker and the target; the carry each arm
## hands back is not used by the exchange.
func _run_touch_arm(arm: int, attacker: int, target: int) -> void:
	match arm:
		EFFECT_ENEMY_DAMAGE:
			apply_enemy_damage(attacker, target)
		EFFECT_SHELL_HIT:
			apply_shell_hit(attacker, target)
		0xB6ED:
			effect_hit_base_amount(attacker, target)
		EFFECT_DAMAGE_BOY:
			damage_arm_boy(attacker, target)
		EFFECT_DAMAGE_DOG:
			damage_arm_dog(attacker, target)
		0xB751:
			hit_arm_restart_attacker_animation(attacker, target)
		EFFECT_STING:
			apply_sting_effect(attacker, target, true)
		EFFECT_STING_UNGATED:
			apply_sting_effect(attacker, target, false)
		0xB7A4:
			hit_arm_seat_id_90(attacker, target)
		0xB807:
			hit_arm_seat_id_88(attacker, target)
		0xB841:
			hit_arm_seat_id_88_or_60(attacker, target)
		0xB878:
			power_hit_apply(target)
		_:
			stop("8F:B4DD touch arm %04X not transcribed" % arm)
