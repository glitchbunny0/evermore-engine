## b597.gd — melee reach, hit rolls, damage and attacker linking.
## Entity records and scratch cells keep their landed WRAM layout; reads remain in the original decision order.
extends "res://engine/entity/palette_request.gd"

const WRAM := 0x7E0000
const DP_SPEED_OR_SPREAD := 0x7E0002
const DP_UNUSED_04 := 0x7E0004
const DP_PRODUCT := 0x7E000A
const DP_CHANCE := 0x7E0012
const DP_ATTACK_CLASS := 0x7E0044
const DP_RANDOM_WORD := 0x7E0010
const DP_REACH_WIDTH := 0x7E003E
const DP_REACH_HEIGHT := 0x7E0040
const DP_ATTACK_Z := 0x7E004A
const DP_TARGET_X := 0x7E0046
const DP_TARGET_Y := 0x7E0048
const DAMAGE_AMOUNT := 0x7E0EA2
const EFFECT_INDEX := 0x7E0E9C
const ACTIVE_LIST := 0x7E3DDF
const BOY_SLOT := 0x4E89
const DOG_SLOT := 0x4F37
const ATTACKER_LINK_1 := 0x7E4EAD
const ATTACKER_LINK_2 := 0x7E4F5B
const CURRENT_ZONE := 0x7E0ABA
const BOY_ZONE_POWER := 0x7E146A
const FOLLOWED_ENTITY := 0x7E0F44
const DIFFICULTY_FLAGS := 0x7E2262
const SLOT_TYPE := 0x0060
const SLOT_LEVEL := 0x002E
const SLOT_HEALTH := 0x0076
const SLOT_FLAGS_10 := 0x0010
const SLOT_FLAGS_12 := 0x0012
const SLOT_FLAGS_14 := 0x0014
const SLOT_FLAGS_16 := 0x0016
const SLOT_WALK_CLASS := 0x0018
const SLOT_Z := 0x001E
const SLOT_ATTACKER := 0x0024
const SLOT_FLAGS_2A := 0x002A
const SLOT_LAST_ATTACKER := 0x0036
const SLOT_HIT_TIMER := 0x0038
const SLOT_TARGET_X := 0x0042
const SLOT_TARGET_Z := 0x0044
const SLOT_SECOND_ATTACKER := 0x0080
const TYPE_SIZE := 0x8E000D
const TYPE_TRAIT := 0x8E0007
const TYPE_POWER := 0x8E0019
const TYPE_DEFENCE := 0x8E001B
const TYPE_DEFENCE_CLASS := 0x8E001F
const TYPE_ATTACK := 0x8E0021
const TYPE_EFFECT := 0x8E0030
const HIT_CHANCE_TABLE := 0x8FBA44
const HIT_RESULT_TABLE := 0x8F0000
const EFFECT_TABLE := 0x8FB65F
const RANDOM_PRODUCT_PORT := 0x804202
const RANDOM_PRODUCT_RESULT := 0x804216
const EFFECT_ENEMY_DAMAGE := 0xB67D          # ordinary enemy strike: no experience award
const EFFECT_DAMAGE_BOY := 0xB70B
const EFFECT_DAMAGE_DOG := 0xB72E
const EFFECT_SHELL_HIT := 0xB691             # port-110: an effect record's hit with its own power (8F:B691)
const EFFECT_STING := 0xB788                 # the insect's sting: direct health damage behind a party-flag gate
const EFFECT_STING_UNGATED := 0xB790         # the same arm entered past the gate (8F:B788 runs on into 8F:B790)
const EFFECT_POWER := 0x7E0E9E               # port-110: the hitting effect record's power
const EFFECT_RECORD := 0x7E0EA0              # port-110: the hitting effect record
const TRAIT_UNHITTABLE := 0x0010             # port-110: type trait bit: effect hits pass it by (8F:B98D)
const WEAPON_ID := 0x7E0ABA                  # port-110: the boy's weapon (its experience word at 7E:0ADD + id)
const WEAPON_EXP_TOTAL := 0x7E0ADD
const DOG_EXP_TOTAL := 0x7E0B07
const WEAPON_WITHOUT_EXP := 0x001A
const TYPE_EXP_POINTS := 0x8E0023            # port-110: an enemy type's experience (32-bit) and money
const TYPE_MONEY := 0x8E0027
const PARTY_FLAGS := 0x7E2261
const BOY_LEVEL := 0x7E0A50
const BOY_EXP_TOTAL := 0x7E0A49
const BOY_NEXT_LEVEL := 0x7E4F1D
const DOG_PRESENT := 0x7E4F61
const DOG_LEVEL := 0x7E0A9A
const DOG_TOTAL := 0x7E0A93
const DOG_NEXT_LEVEL := 0x7E4FCB
const MAX_LEVEL := 0x0063
const PURSES := 0x7E0AC6
const CURRENCY := 0x7E2348


static func _w16(value: int) -> int:
	return value & 0xFFFF


static func _below16(first: int, second: int) -> bool:
	## Signed branch test: the top bit of the wrapped 16-bit difference, with overflow ignored.
	return ((first - second) & 0x8000) != 0


static func _at_least16(first: int, second: int) -> bool:
	return (first & 0xFFFF) >= (second & 0xFFFF)


static func _add16(first: int, second: int, extra: int = 0) -> Array:
	## A wrapped addition and its overflow, for the original's chained sums.
	var total := first + second + extra
	return [total & 0xFFFF, 1 if total > 0xFFFF else 0]


static func _distance16(first: int, second: int) -> int:
	var difference := _w16(first - second)
	return _w16(-difference) if difference & 0x8000 else difference


static func _add_three16(first: int, second: int, third: int) -> int:
	## The third term also receives one when the first addition wrapped.
	var partial := _add16(first, second)
	return _add16(partial[0], third, partial[1])[0]


func _put_word(address: int, value: int) -> void:
	store(address, value & 0xFFFF, 2)


func _entity(slot: int, field: int) -> int:
	return rd16(WRAM + slot + field)


func _set_entity(slot: int, field: int, value: int) -> void:
	_put_word(WRAM + slot + field, value)


func _or_entity(slot: int, field: int, mask: int) -> void:
	_set_entity(slot, field, _entity(slot, field) | mask)


## One target's collision layer, state, reach box and walk class decide whether the attack can affect it.
func target_in_reach(attacker: int, target: int, side_mask: int, list_mask: int) -> bool:
	if ((_entity(target, SLOT_FLAGS_10) ^ side_mask) & list_mask) != 0:
		return false
	if _entity(target, SLOT_FLAGS_2A) == 0:
		return false
	if _entity(target, SLOT_FLAGS_16) & 0x0020:
		return false
	if _entity(target, SLOT_LAST_ATTACKER) == attacker:
		return false
	if _entity(target, SLOT_FLAGS_14) & 0x070D:
		return false
	var target_type := _entity(target, SLOT_TYPE)
	var vertical_centre := _add_three16(_entity(target, SLOT_Y), 0x0010, _entity(target, SLOT_TARGET_Z))
	var vertical_size := _distance16(vertical_centre, rd16(DP_TARGET_Y))
	var vertical_reach := _w16(_w16(vertical_size - rd16(TYPE_SIZE + target_type)) * 2)
	if not _below16(vertical_reach, rd16(DP_REACH_HEIGHT)):
		return false
	var horizontal_centre: int = _add16(_entity(target, SLOT_X), _entity(target, SLOT_TARGET_X))[0]
	var horizontal_size := _distance16(horizontal_centre, rd16(DP_TARGET_X))
	var horizontal_reach := _w16(_w16(horizontal_size - rd16(TYPE_SIZE + target_type)) * 2)
	if not _below16(horizontal_reach, rd16(DP_REACH_WIDTH)):
		return false
	if _at_least16(_add16(_entity(target, SLOT_Z), rd16(DP_ATTACK_Z))[0], 0x0460):
		return false
	var attack_class := rd16(DP_ATTACK_CLASS)
	if attack_class & 0x0040:
		return true
	var target_class := _entity(target, SLOT_WALK_CLASS)
	if target_class & 0x0040:
		return true
	return target_class == attack_class


## Scale the attacker's type power by its level; the boy has a zone-specific override.
func entity_power(attacker: int) -> int:
	var power := 0
	if attacker == BOY_SLOT and rd16(CURRENT_ZONE) == 0x001A:
		power = rd16(BOY_ZONE_POWER)
	else:
		power = rd16(TYPE_POWER + _entity(attacker, SLOT_TYPE))
	var level := _entity(attacker, SLOT_LEVEL)
	if _below16(level, 0x0200):
		return power >> 2
	if _below16(level, 0x0400):
		return power >> 1
	if _below16(level, 0x0800):
		return power
	return _w16(power << (1 if _below16(level, 0x0C00) else 2))


## Return a draw scaled to [0, range). The two 8-bit products are retained in the landed scratch cells.
func random_spread(limit: int, base_nonzero: int) -> int:
	var value := _draw_random(0x80AD67, base_nonzero)
	_put_word(DP_RANDOM_WORD, value)
	store(RANDOM_PRODUCT_PORT, limit & 0xFF, 1)
	store(RANDOM_PRODUCT_PORT + 1, value & 0xFF, 1)
	_put_word(DP_PRODUCT, rd16(RANDOM_PRODUCT_RESULT))
	if limit & 0xFF00:
		# 80:AD76: the full product, with the cross terms added at byte offset one.
		store(RANDOM_PRODUCT_PORT, (limit >> 8) & 0xFF, 1)
		store(RANDOM_PRODUCT_PORT + 1, (value >> 8) & 0xFF, 1)
		_put_word(DP_PRODUCT + 2, rd16(RANDOM_PRODUCT_RESULT))
		store(RANDOM_PRODUCT_PORT, limit & 0xFF, 1)
		store(RANDOM_PRODUCT_PORT + 1, (value >> 8) & 0xFF, 1)
		var cross := _add16(rd16(RANDOM_PRODUCT_RESULT), rd16(DP_PRODUCT + 1))
		_put_word(DP_PRODUCT + 1, cross[0])
		store(RANDOM_PRODUCT_PORT, (limit >> 8) & 0xFF, 1)
		store(RANDOM_PRODUCT_PORT + 1, value & 0xFF, 1)
		if cross[1]:
			_put_word(DP_PRODUCT + 3, rd16(DP_PRODUCT + 3) + 1)
		cross = _add16(rd16(RANDOM_PRODUCT_RESULT), rd16(DP_PRODUCT + 1))
		_put_word(DP_PRODUCT + 1, cross[0])
		if cross[1]:
			_put_word(DP_PRODUCT + 3, rd16(DP_PRODUCT + 3) + 1)
	else:
		store(RANDOM_PRODUCT_PORT, limit & 0xFF, 1)
		store(RANDOM_PRODUCT_PORT + 1, (value >> 8) & 0xFF, 1)
		var high_product := rd16(RANDOM_PRODUCT_RESULT)
		_put_word(DP_PRODUCT + 2, 0)
		var combined := _add16(high_product, rd16(DP_PRODUCT + 1))
		_put_word(DP_PRODUCT + 1, combined[0])
		if combined[1]:
			_put_word(DP_PRODUCT + 3, _w16(rd16(DP_PRODUCT + 3) + 1))
	var spread := rd16(DP_PRODUCT + 2)
	_put_word(DP_SPEED_OR_SPREAD, spread)
	_put_word(DP_UNUSED_04, 0)
	return spread


## Attack power minus defence, a random spread, then the original three-quarters rounding.
func damage_amount(attacker: int, target: int) -> int:
	return damage_from_power(entity_power(attacker), target)


## 8F:C002: the same from a given power (an effect record's own, 7E:0E9E).
func damage_from_power(power: int, target: int) -> int:
	_put_word(DP_CHANCE, power)
	var defence := rd16(TYPE_DEFENCE + _entity(target, SLOT_TYPE)) >> 2
	var base := _w16(_w16(defence - power - 1) ^ 0xFFFF)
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


## Mark attacker and target, then compare the table-driven hit threshold with a random draw.
func attack_hits(attacker: int, target: int) -> bool:
	_or_entity(attacker, SLOT_FLAGS_16, 0x0010)
	_set_entity(attacker, SLOT_FLAGS_14, _entity(attacker, SLOT_FLAGS_14) & 0xFDFF)
	_set_entity(target, SLOT_LAST_ATTACKER, attacker)
	_set_entity(target, SLOT_HIT_TIMER, 0x0014)
	var target_type := _entity(target, SLOT_TYPE)
	var defence_class := (_w16(rd16(TYPE_DEFENCE_CLASS + target_type) + 1) >> 1) & 0xFFFE
	_put_word(DP_CHANCE, rd16(HIT_CHANCE_TABLE + defence_class))
	var target_kind := _entity(attacker, SLOT_TYPE)
	var attack := 0
	if (target ^ 0x01BE) == rd16(FOLLOWED_ENTITY) and rd16(TYPE_TRAIT + target_kind) & 0x0002:
		attack = _w16(0xFFE2 + rd16(TYPE_ATTACK + target_kind) + 1)
	else:
		attack = _w16(rd16(TYPE_ATTACK + target_kind) + 1)
	if target_kind != 0x0A26 and target_kind != 0x0A70 and rd16(DIFFICULTY_FLAGS) & 0x0020:
		attack = _w16(attack - 10)
		if attack & 0x8000:
			attack = 0
	if attack & 0x8000:
		attack = 0
	if not _below16(attack, 0x0064):
		attack = 0x0064
	var chance_offset := _add16((attack & 0xFFFC) >> 1, rd16(DP_CHANCE))
	var threshold := rd16(HIT_RESULT_TABLE + chance_offset[0])
	if threshold != 0:
		_put_word(DP_CHANCE, threshold)
		if (_draw_random(0x8FBA2C, chance_offset[1]) & 0x7FFF) < threshold:
			return true
	_or_entity(target, SLOT_FLAGS_12, 0x0040)
	return false


## Apply damage unless the target is immune; update health and the hit flags exactly once.
func apply_damage(target: int, amount: int) -> void:
	_put_word(DAMAGE_AMOUNT, amount)
	if _entity(target, SLOT_FLAGS_10) & 0x4000:
		_put_word(DAMAGE_AMOUNT, 0)
		return
	var flags := _entity(target, SLOT_FLAGS_14)
	if flags & 0x010D:
		_put_word(DAMAGE_AMOUNT, 0)
		return
	if flags & 0x0002:
		_or_entity(target, SLOT_FLAGS_12, 0x0080)
		_put_word(DAMAGE_AMOUNT, 0)
		return
	else:
		var updated := _entity(target, SLOT_FLAGS_12) | 0x0438
		_set_entity(target, SLOT_FLAGS_12, updated)
		if updated & 0x2000:
			_put_word(DAMAGE_AMOUNT, rd16(DAMAGE_AMOUNT) >> 1)
	var actual := rd16(DAMAGE_AMOUNT)
	if _at_least16(actual, 0x03E8):
		actual = 0x03E7
	_put_word(DAMAGE_AMOUNT, actual)
	_set_entity(target, SLOT_HEALTH, _add16(actual, _entity(target, SLOT_HEALTH))[0])


## Link the attacker into the target and, for pool targets, into matching listed entities.
func link_attacker(attacker: int, target: int) -> void:
	_set_entity(target, SLOT_ATTACKER, attacker)
	_set_entity(target, SLOT_SECOND_ATTACKER, attacker)
	if _at_least16(target, BOY_SLOT):
		_put_word(ATTACKER_LINK_1, attacker)
		_put_word(ATTACKER_LINK_2, attacker)
		return
	_put_word(ATTACKER_LINK_1, target)
	_put_word(ATTACKER_LINK_2, target)
	var target_type := _entity(target, SLOT_TYPE)
	var slot := rd16(ACTIVE_LIST)
	while slot != 0:
		if _entity(slot, SLOT_TYPE) == target_type and _entity(slot, SLOT_TYPE) != _entity(attacker, SLOT_TYPE):
			_set_entity(slot, SLOT_ATTACKER, attacker)
		slot = _entity(slot, SLOT_NEXT)


## 8F:B67D: the enemy's ordinary strike. A hit rolls damage and links the attacker;
## a miss, an immune target or a lethal hit all continue the target walk, without experience.
func apply_enemy_damage(attacker: int, target: int) -> bool:
	if attack_hits(attacker, target):
		var amount := damage_amount(attacker, target)
		apply_damage(target, amount)
		link_attacker(attacker, target)
	return true


func apply_damage_effect(attacker: int, target: int, defeat_routine: int) -> bool:
	if attack_hits(attacker, target):
		var amount := damage_amount(attacker, target)
		apply_damage(target, amount)
		link_attacker(attacker, target)
		if rd16(DAMAGE_AMOUNT) != 0 and not _below16(rd16(DAMAGE_AMOUNT), _entity(target, SLOT_FLAGS_2A)):
			gain_experience(defeat_routine)
	return true


## 8F:B691 (port-110): an effect record's hit (a shell): targets whose type has the unhittable trait are passed by
## (8F:B98D); a hit takes the record's own power, clears the record's +$10 word and ends the walk. A blow that
## reaches the target's health gives the boy's weapon or the dog experience when one of them sent the record.
func apply_shell_hit(attacker: int, target: int) -> bool:
	if rd16(TYPE_TRAIT + _entity(target, SLOT_TYPE)) & TRAIT_UNHITTABLE:
		return true
	if not attack_hits(attacker, target):
		return true
	var amount := damage_from_power(rd16(EFFECT_POWER), target)
	apply_damage(target, amount)
	link_attacker(attacker, target)
	_put_word(WRAM + rd16(EFFECT_RECORD) + 0x0010, 0)
	if rd16(DAMAGE_AMOUNT) != 0 and not _below16(rd16(DAMAGE_AMOUNT), _entity(target, SLOT_FLAGS_2A)):
		if attacker == BOY_SLOT:
			gain_experience(0x8F9714)
		elif attacker == DOG_SLOT:
			gain_experience(0x8F9787)
	return false


## 8F:C0D8: the sting's apply. The amount lands on the target's health word (+$76) directly: no 999 cap, no halving
## and no dodge branch — only the immune bit (+$10 $4000) and the +$14 mask $0109 zero the damage word — and the hit
## flags +$12 take $0418 (C068's ordinary apply gives $0438).
func apply_direct_damage(target: int, amount: int) -> void:
	_put_word(DAMAGE_AMOUNT, amount)
	if _entity(target, SLOT_FLAGS_10) & 0x4000:
		_put_word(DAMAGE_AMOUNT, 0)
		return
	if _entity(target, SLOT_FLAGS_14) & 0x0109:
		_put_word(DAMAGE_AMOUNT, 0)
		return
	_set_entity(target, SLOT_HEALTH, _add16(rd16(DAMAGE_AMOUNT), _entity(target, SLOT_HEALTH))[0])
	_or_entity(target, SLOT_FLAGS_12, 0x0418)


## 8F:B788 (the attacker type D722's entry 7 of the effect table 8F:B65F): the insect's sting. The entry reads the
## party flags 7E:2261 first: bit 7 set passes the whole attack by, and the arm runs on into 8F:B790 (the table's
## entry 8) without that word. A hit rolls the attacker's damage (8F:BFFC), applies it directly on the target's
## health (8F:C0D8) and links the attacker (8F:C114); a miss, a blocked sting and a hit all continue the target walk.
func apply_sting_effect(attacker: int, target: int, gated: bool) -> bool:
	if gated and rd16(PARTY_FLAGS) & 0x0080:
		return true
	if not attack_hits(attacker, target):
		return true
	var amount := damage_amount(attacker, target)
	apply_direct_damage(target, amount)
	link_attacker(attacker, target)
	return true


## 8F:9714 / 8F:9787 (port-110): a defeated target's experience: the boy's current weapon (none for weapon $1A)
## gains four points below level 2 and two from there, the dog two, up to level 3 ($0300); a level change shows a
## message (not written yet: it stops by name).
func gain_experience(routine: int) -> void:
	var cell := DOG_EXP_TOTAL
	if routine == 0x8F9714:
		var weapon := rd16(WEAPON_ID)
		if weapon == WEAPON_WITHOUT_EXP:
			return
		cell = WEAPON_EXP_TOTAL + weapon
	var before := rd16(cell)
	if not _below16(before, 0x0300):
		return
	_put_word(DP_CHANCE, before)
	var after := before + 2
	if routine == 0x8F9714 and before < 0x0200:
		after = before + 4
	_put_word(cell, after)
	if (after ^ before) & 0xFF00:
		stop("level-up message of %06X not transcribed" % routine)


## 8F:827A (port-110): a defeated enemy's experience for the party. Unless the party flags 7E:2261 bit 1 bar it, the
## boy below level 99 ($63, 7E:0A50) adds the enemy type's 32-bit experience (+$23 low, +$25 high) to his total
## 7E:0A49; the dog (present when 7E:4F61 is nonzero, flag bit 0 clear) adds the same to 7E:0A93 below level 99
## (7E:0A9A). A total that reaches the next level's threshold (7E:4F1D / 7E:4FCB) levels up: the readable level-ups
## 8F:8310 / 8F:84E5 (tail_e/level_up.gd, over this memory); after the boy's the dog's share follows. The original
## compares the high words signed and the dog's low words signed too.
func gain_party_experience(slot: int) -> void:
	var enemy_type := _entity(slot, SLOT_TYPE)
	if not (rd16(PARTY_FLAGS) & 0x0002) and _below16(rd16(BOY_LEVEL), MAX_LEVEL):
		if _add_experience(enemy_type, BOY_EXP_TOTAL, BOY_NEXT_LEVEL, false):
			_level_up(true)
			if not errors.is_empty():
				return
	if rd16(DOG_PRESENT) == 0 or rd16(PARTY_FLAGS) & 0x0001:
		return
	if _below16(rd16(DOG_LEVEL), MAX_LEVEL):
		if _add_experience(enemy_type, DOG_TOTAL, DOG_NEXT_LEVEL, true):
			_level_up(false)


## The level-up of the boy (8F:8310) or the dog (8F:84E5): tail_e/level_up.gd's readable routines run over this
## memory (their chain is the mode host's, loaded at run time).
func _level_up(boy: bool) -> void:
	var level_up = load("res://engine/tail_e/level_up.gd").new()
	level_up.adopt(self)
	if boy:
		level_up.boy_level_up()
	else:
		level_up.dog_level_up()
	adopt(level_up)


## The 32-bit add and the threshold test of 8F:827A; true when the total reached the threshold.
func _add_experience(enemy_type: int, total: int, threshold: int, signed_low: bool) -> bool:
	var low := _add16(rd16(total), rd16(TYPE_EXP_POINTS + enemy_type))
	_put_word(total, low[0])
	var high := _add16(rd16(total + 2), rd16(TYPE_EXP_POINTS + 2 + enemy_type), low[1])
	_put_word(total + 2, high[0])
	if _below16(high[0], rd16(threshold + 2)):
		return false
	if high[0] != rd16(threshold + 2):
		return true
	if signed_low:
		return not _below16(low[0], rd16(threshold))
	return _at_least16(low[0], rd16(threshold))


## 8F:8669 (port-110): a defeated enemy's money: the type's amount (+$27, also dp $02 with dp $04 cleared) onto the
## purse of the current currency (7E:2348 low byte indexes 7E:0AC6, the carry into the word at +2). An amount from
## 500 on shows a message (not written yet: a named stop).
func gain_money(slot: int) -> void:
	var amount := rd16(TYPE_MONEY + _entity(slot, SLOT_TYPE))
	_put_word(WRAM + 0x0002, amount)
	_put_word(WRAM + 0x0004, 0)
	var purse := PURSES + (rd16(CURRENCY) & 0x00FF)
	var sum := _add16(rd16(purse), amount)
	_put_word(purse, sum[0])
	if sum[1]:
		_put_word(purse + 2, rd16(purse + 2) + 1)
	if not _below16(amount, 0x01F4):
		stop("8F:8692 the money message not transcribed")


## Walk the active list and run the type's effect on each target inside the attack box.
func run_attack(attacker: int) -> void:
	var attacker_type := _entity(attacker, SLOT_TYPE)
	_put_word(EFFECT_INDEX, rd16(TYPE_EFFECT + attacker_type))
	run_effect_attack(attacker)


## 8F:B5A3 (port-108): the attack of the effect already in 7E:0E9C (an effect record's own, 90:DED8, or the
## attacker type's, 8F:B597) on every target inside the box; an effect that ends the walk returns false.
func run_effect_attack(attacker: int) -> void:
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
				_:
					stop("8F:B597 effect %04X not transcribed" % effect)
			if not completed:
				return
		target = _entity(target, SLOT_NEXT)


