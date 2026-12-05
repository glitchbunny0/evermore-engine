## window_arms.gd — the ring's window command arms (mission port-223).
##
## Two arms the ring's windows run on their B answers: the ally window's target arm (8E:871F)
## and the weapon window's command arm (8E:91AC). Both end in the level's leave or the
## dispatcher's answer bit; the lower routines they call are the engine's readable ones (the
## pressed latch's clear, the confirmation sound, the first free ally slot, the target choice,
## the entry bookkeeping, the level's leave). Nothing here is wired into the engine's dispatch:
## the recorded-call check drives these entries on the mode host.
extends "res://engine/menus_b/windows.gd"

const tailb_TARGET_TABLE := 0xC5055D        # the target choice's mode words, per command word


## 8E:871F - the ally window's target arm: the answer's bits out of the pressed latch, the
## target choice's mode word set from the command table (the command word in the index
## register), the first free ally slot (91:9759) with the target choice's list put over it, and
## the target choice itself (8C:8C6A, the ring's own model) over the character's last target; no
## free slot and no target chosen answer four with the carry set, a chosen target's follow-up is
## not reached by the recorded calls, and the slot's offset stays in the index register. The
## answer mask arrives in the accumulator, the command word in the index register.
func ally_target_arm(mask: int, command: int) -> Dictionary:
	clear_pressed(mask)                      # 80:8597: the answer's bits out of the pressed latch
	put(ring_TARGET_MODE, rom16(tailb_TARGET_TABLE + command))
	var slot := free_ally_slot()             # 91:9759: the first free ally slot
	if slot == 0:
		return {"value": 0x0004, "slot": slot, "keep": true}
	put(ring_TARGET_LIST, w16(slot + 0x002E))
	var chosen := choose_target(word(ring_LAST_TARGET))     # 8C:8C6A
	if stopped():
		return {"value": 0, "slot": slot, "keep": false}
	if not chosen:
		return {"value": 0x0004, "slot": slot, "keep": true}
	ring_stop("8E:874D (the chosen target's follow-up) is not brought back")
	return {"value": 0, "slot": slot, "keep": false}


## 8E:91AC - the weapon window's command arm: the registers stacked, the window's confirmation
## sound (8C:8662, a $12 effect), the entry under the cursor's word read through the list at the
## direct page's $95 (the cursor doubled plus four), the entry's record (the record table in
## bank 8E's $8000 page) and its command word (8E:$0006) put to the weapon-taken cell $2441,
## then the ring's level left at once (8E:AD67: the depth cleared, the level's saved stack word
## the answer). A record whose command is 0x1A switches the ally page instead — not reached by
## the recorded calls.
func weapon_command_arm() -> int:
	sound(0x0012)                            # 8C:8662: the confirmation's sound
	var entry := word(w16(word(ring_LIST) + ring_LIST_ENTRIES + 2 * window_cursor()))
	var record := rom16(ring_ENTRY_RECORDS + entry)
	var command := rom16(ring_RECORD_COMMAND + record)
	if command == 0x001A:
		ring_stop("8E:91D5 (the ally page switch) is not brought back")
		return 0
	put(ring_TAKEN_WEAPON, command)
	put(ring_DEPTH, 0)                       # 8E:AD67: the level left at once
	return word(ring_SAVED_STACK)
