## party_init.gd — the tail of the party creation 8F:803C (mission port-226).
##
## 8F:803C copies the default party records from the ROM, selects the character-mode stats and falls into 8F:805A:
## the rest of the equipment levels, the cleared counters, the two record requests (the leader's and the second
## member's), then the boy's and the dog's objects. The mode entry's readable model (chain/mode_blocks.gd
## `mode_create_party`) runs the whole routine as one; this entry is the part from 8F:805A on, over the same mode
## host, calling the same member builder and the same record requests.
##
## Nothing here is wired into the engine's dispatch: the recorded-call check drives this entry.
extends "res://engine/chain/mode_host.gd"


## 8F:805A - the party creation from the equipment levels on, entered with A = the level word the first equipment
## cell already took: the other twelve equipment cells take it, the counters are cleared and set, the two record
## requests run, the probe point and its class are cleared, the boy and then the dog are created as objects, and the
## dog takes the first free path track.
func party_init_tail(level_word: int) -> void:
	for i in range(1, mode_PARTY_EQUIPMENT_WORDS):
		put16(mode_PARTY_EQUIPMENT + 2 * i, level_word)
	for cell in mode_PARTY_CLEARED:
		put16(cell, 0)
	for cell in mode_PARTY_COUNTS:
		put16(cell, 2)
	leader_record()
	second_record()
	put16(mode_PROBE_X, 0)
	put16(mode_PROBE_Y, 0)
	put16(mode_PROBE_WALK_CLASS, 0)
	mode_create_party_member(mode_BOY)
	mode_create_party_member(mode_DOG)
	var track := mode_acquire_track()
	put16(mode_DOG_TRACK_LAST, 0xFFFF)
	put16(mode_DOG_TRACK, track)
	for cell in mode_DOG_AFTER_TRACK:
		put16(cell[0], cell[1])
