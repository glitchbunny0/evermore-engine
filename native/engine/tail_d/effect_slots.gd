## effect_slots.gd — the effect-slot allocation pair of the object-script effects (mission port-225, tail D).
##
## The 8E:DF85 / 8E:DF9F component: the spawn-effect script command 91:9A94 keeps its spawned effect records in a
## table of eight $1A-byte slots in work RAM at $3294 (the in-use word +$18 of each slot carries bit 0). The scan
## 8E:DF85 walks the slots for the first free one, the initializer 8E:DF9F fills a slot with the record's seed
## value, and the release 91:98E2 clears the in-use word again (that one lives with the script commands).
##
## Nothing here is wired into the engine's dispatch: the recorded-call check drives these entries. They run over
## the shared memory host on their own.
extends "res://engine/hub/helpers.gd"

const SLOT_TABLE := 0x7E0000
const SLOT_FIRST := 0x3294
const SLOT_PAST := 0x3364
const SLOT_STRIDE := 0x001A
const SLOT_SPIN_1 := 0x0008
const SLOT_SPIN_2 := 0x000A
const SLOT_COUNT_1 := 0x0012
const SLOT_COUNT_2 := 0x0014
const SLOT_IN_USE := 0x0018


## 8E:DF85 - scan the effect-slot table for a free slot: the eight $1A-byte entries from $3294 are walked in
## order, and the first whose in-use word +$18 has bit 0 clear is the answer — its slot offset comes back with
## carry clear. A table with every slot in use returns the offset past the last entry with carry set.
func effect_slot_free() -> Dictionary:
	var slot := SLOT_FIRST
	while slot < SLOT_PAST:
		if rd16(SLOT_TABLE | (SLOT_IN_USE + slot)) & 1 == 0:
			return {"slot": slot, "carry": false}
		slot += SLOT_STRIDE
	return {"slot": slot, "carry": true}


## 8E:DF9F - initialize the effect slot `slot` with the seed `value`: the seed word lands in the slot's spin
## words +$08 and +$0A, the count words +$12 and +$14 clear, and the in-use word +$18 takes 1.
func effect_slot_init(value: int, slot: int) -> void:
	store(SLOT_TABLE | ((SLOT_SPIN_1 + slot) & 0xFFFF), value & 0xFFFF, 2)
	store(SLOT_TABLE | ((SLOT_SPIN_2 + slot) & 0xFFFF), value & 0xFFFF, 2)
	store(SLOT_TABLE | ((SLOT_COUNT_1 + slot) & 0xFFFF), 0, 2)
	store(SLOT_TABLE | ((SLOT_COUNT_2 + slot) & 0xFFFF), 0, 2)
	store(SLOT_TABLE | ((SLOT_IN_USE + slot) & 0xFFFF), 1, 2)
