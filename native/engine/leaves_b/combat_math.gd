## leaves_b/combat_math.gd — the hit roll, the damage amount and its two appliers (mission port-216).
##
## The object-bank effect arms (effect_arms.gd) share one small kit: a hit roll against the target's defence class,
## the attacker's scaled power, a damage amount drawn around that power, the amount applied to the target's health
## and the attacker linked into the target. The landed melee model (entity/b597.gd) holds the logic with the
## attacker and the target as arguments; the entries here take them the way the routines are entered: the attacker
## in the direct-page word $4C, the target record in the index register Y.
##
## Nothing here is wired into the playthrough; the recorded-call check drives these entries over the object pass
## host (objpass/objpass.gd), which carries the whole entity chain and runs the random step natively on its state
## cells.
extends "res://engine/objpass/objpass.gd"

const ATTACKER_CELL := 0x4C              # direct-page word: the attacker's record
const EFFECT_ARM_POWER := 0x0E9E         # the effect record's own power word (an arm that skips the type's)


## 8F:B98D - can an effect hit this target at all: a target whose type carries the unhittable trait (bit four of
## the type's trait word) is passed by (the carry clear); any other target goes on into the hit roll (8F:B99B).
## Returns the carry the roll leaves: set = a hit.
func target_hittable_roll(attacker: int, target: int) -> bool:
	if rd16(TYPE_TRAIT + _entity(target, SLOT_TYPE)) & TRAIT_UNHITTABLE:
		return false
	return hit_roll(attacker, target)


## 8F:B99B - the hit roll: the attacker is marked (+$16 bit four set, +$14 bit nine cleared), linked into the
## target (+$36 the attacker, +$38 twenty frames), then the target's defence class and the attacker's attack decide
## a threshold the next draw must undercut. Returns the carry: set = a hit; a miss marks the target (+$12 bit six).
func hit_roll(attacker: int, target: int) -> bool:
	return attack_hits(attacker, target)


## 8F:BFC0 - an attacker's power: its type's power word (the boy in the zone whose weapon is fixed takes the word
## the zone stored instead), cut to a quarter below level two, a half below level four, scaled up above level eight
## and again above level twelve. Returns the power (the original leaves it in A).
func attacker_power(attacker: int) -> int:
	return entity_power(attacker)


## 8F:BFFC - the damage amount of the attacker in dp $4C against the target: its power, less the target's defence
## quarter, spread by a draw, then the three-quarters rounding. Returns the amount.
func damage_amount_of_attacker(attacker: int, target: int) -> int:
	return damage_from_power(attacker_power(attacker), target)


## 8F:C068 - apply the amount to the target's health: an immune target (+$10 bit fourteen) or one under a guard
## flag (+$14 mask $010D) takes nothing, a dodging one (+$14 bit one) marks itself instead, everything else takes
## the amount (halved when it is flagged so, capped at 999), adds it to +$76 and is flagged hit.
func apply_amount_to_target(amount: int, target: int) -> void:
	apply_damage(target, amount)


## 8F:C114 - link the attacker into the target (+$24 and +$80); a target below the boy's slot also becomes the
## record the attack chain remembers, and every listed record of the same type but another attacker's takes the
## attacker too. A target from the boy's slot up (the party) points the chain at the attacker instead. Returns the
## carry the last compare leaves (the party: set), the bit the next random step takes in.
func link_attacker_to_target(attacker: int, target: int) -> bool:
	link_attacker(attacker, target)
	return _link_walk_carry(attacker, target)


## 8F:B878 - the effect that deals its record's own power: the amount drawn from the word at $0E9E (the
## defence-and-spread arm of 8F:C002), applied to the target. Always hands back the carry set.
func power_hit_apply(target: int) -> bool:
	var amount := damage_from_power(rd16(EFFECT_ARM_POWER), target)
	apply_amount_to_target(amount, target)
	return true


## The damage amount from a base that is already the power less defence (the entry past the defence step of the
## amount routine): a base below one counts as one; the draw spreads it, and the sum is scaled by three quarters.
func damage_from_base(base: int) -> int:
	var base_nonzero := 1 if base >= 1 else 0
	if _below16(base, 1):
		base = 1
	_put_word(DP_CHANCE, base)
	_put_word(DP_SPEED_OR_SPREAD, _w16(base + 1))
	var spread := random_spread(_w16(base + 1), base_nonzero)
	var sum_power := _w16(base + spread)
	var doubled := _add16(sum_power, sum_power)
	var rounded: int = _add16(doubled[0], base, doubled[1])[0]
	return rounded >> 2


## The carry 8F:C114 leaves: a party target leaves it set; otherwise the walk's last compare does — the listed
## record's type against the target's type, or (the same type) against the attacker's.
func _link_walk_carry(attacker: int, target: int) -> bool:
	if _at_least16(target, BOY_SLOT):
		return true
	var target_type := _entity(target, SLOT_TYPE)
	var slot := rd16(ACTIVE_LIST)
	var carry := true
	while true:
		var listed_type := _entity(slot, SLOT_TYPE)
		carry = _at_least16(listed_type, target_type) if listed_type != target_type else _at_least16(listed_type, _entity(attacker, SLOT_TYPE))
		slot = _entity(slot, SLOT_NEXT)
		if slot == 0:
			break
	return carry


## A direct-page or low-RAM word by its cell number (bank $7E).
func cell16(cell: int) -> int:
	return rd16(WRAM + cell)


func set_cell16(cell: int, value: int) -> void:
	_put_word(WRAM + cell, value)
