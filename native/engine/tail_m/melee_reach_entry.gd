## tail_m/melee_reach_entry.gd — the melee reach attack's outer entry (mission port-236, tail M).
##
## 8F:B597 is the set-aside head of the set: the entity chain holds its readable model
## (entity/b597.gd, whose effect arms the named stops for effects no transcription covers keep as they
## are), and this file gives the head the doc comment the census reads by calling that model. The attack
## runs for the entity in dp $4C.
##
## Nothing here is wired into the playthrough; the recorded-call check drives this entry over the entity
## host chain this file extends.
extends "res://engine/entity/entity.gd"


## The melee-reach attack entry of the set-aside head 8F:B597 — deliberately NOT registered (the census must not
## credit it): rare calls of the fixed sessions reach effect arms of the attack whose routines lie outside this
## card's set, and the entity model keeps them as named stops ("8F:B597 effect %04X not transcribed", the receipt
## is the card's trial over rec/rZ). The attack otherwise is the entity chain's model: the entity's type (its word
## at +$60) picks the effect index (the type table word at 8E:0030) into 7E:0E9C, the attack box's Z word folds
## with $0280, and the effect's attack runs over every entity on the active list whose reach box the attack covers
## (entity/b597.gd run_attack, which walks the list, rolls the hits and damage and links the attacker into the
## targets it hits).
func run_type_attack(attacker: int) -> void:
	run_attack(attacker)
