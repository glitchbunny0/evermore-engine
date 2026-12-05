## entity_entries.gd - thin entries of the bind_none cards over the entity host (mission port-221).
##
## Heads the readable object-bank models (entity/b597.gd) serve through one shared function with a per-head argument
## the original keeps in its entry address, not in a register: each entry below fixes that argument and calls the model.
extends "res://engine/entity/entity.gd"


## 8F:9714 - the boy's current weapon gains experience (b597.gd's gain_experience, its weapon arm).
func weapon_gains_experience() -> void:
	gain_experience(0x8F9714)


## 8F:9787 - the dog gains experience (the same function, its dog arm).
func dog_gains_experience() -> void:
	gain_experience(0x8F9787)


## 8F:B788 - the insect's sting with the party-flag gate (entry 7 of the effect table): the attacker in dp $4C, the
## target in Y. Returns the carry the walk continues with (always set: every outcome goes on to the next target).
func sting_effect_gated(attacker: int, target: int) -> bool:
	return apply_sting_effect(attacker, target, true)
