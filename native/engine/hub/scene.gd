## scene.gd — the scene change's entity park and place, and the zone's tile list (mission port-208).
##
## Before a zone load the scene change parks every object: both party members are reset to their records (their
## scripts restarted, their state bits and counters cleared, their tracks released), every other live object is freed,
## and the number tasks, the timed records and the effect records are reset. After the load the party members named
## in $0F40 / $0F42 are placed at the entry point and their scripts started. The zone load itself sends the zone's tile
## list to VRAM and sets up the animated tiles.
##
## These run over the scene family's host (scene/scene_change.gd: the WRAM image `ram` by offset, r16/w16, ROM by bus
## address) and call its readable lower routines: the script record 90:817B (obj_record_init), the track release
## 8F:98C7 (sub_free), the list move 8F:B24C (list_move), the cell word 90:981A (cell_word), the position commit
## 8F:C279 (entity_position), the object start 90:80CE (object_script_start) and the tile upload 8C:CC4F (tile_load,
## its VRAM words a presentation event).
##
## Nothing here is wired into the engine's dispatch: the scene change keeps its own path (scene_change.gd), and the
## set-aside heads keep their engine stops.
extends "res://engine/scene/scene_change.gd"

const POOL_END := 0x4E89               # the pool of $8E-byte records ends where the boy's record starts
const ACTIVE_NODE := 0x3D81            # list nodes: the list heads sit at node + $5E
const INACTIVE_NODE := 0x3D83
const FREE_NODE := 0x3D85
const LINK := 0x5E                     # an object's list link


# --------------------------------------------------------------------------------------------- record resets

## 90:D7EE - the number tasks reset: the last-task word $0F36 cleared, then the program word of the four $1B-byte
## tasks from $0ECC.
func reset_number_tasks() -> void:
	w16(0x0F36, 0)
	var task := 0x51
	while task >= 0:
		w16(0x0ECC + task, 0)
		task -= 0x1B


## 8F:DEBE - the timed records reset: the timer pair ($2433 = 1, $2431 = $0258 frames), words $6183 / $6185 cleared,
## both list heads $0EC0 / $0EC2 set to the first $10-byte record at $5DC3, and the word at +$0C of the sixty records
## cleared.
func reset_timed_records() -> void:
	w16(0x2433, 0x0001)
	w16(0x2431, 0x0258)
	w16(0x6183, 0)
	w16(0x6185, 0)
	w16(0x0EC0, 0x5DC3)
	w16(0x0EC2, 0x5DC3)
	for i in 60:
		w16(0x5DC3 + 0x10 * i + 0x0C, 0)


## 90:DC44 - the effect records reset: the list head $0EC4 set to the first $2C-byte record at $6387, and the word at
## +$10 of every record from there below $64E7 cleared.
func reset_effect_records() -> void:
	w16(0x0EC4, 0x6387)
	for record in range(0x6387, 0x64E7, 0x2C):
		w16(record + 0x10, 0)


# --------------------------------------------------------------------------------------------- free and sleep

## 8F:C4A9 - put the object in dp $4C to sleep: one fewer awake ($1072), one more asleep ($1074); its part-list record
## released (the record's first word and the object's +$86 link cleared), its path track released (+$6A), its
## counters (+$78, +$16, +$1E, +$20) cleared, its awake bits (+$10 bits 8-9) flipped, and the object moved from the
## awake list to the sleeping one.
func sleep_object_at_dp() -> void:
	w16(0x1072, (r16(0x1072) - 1) & 0xFFFF)
	w16(0x1074, (r16(0x1074) + 1) & 0xFFFF)
	var slot: int = r16(0x4C)
	var part_list: int = r16(slot + 0x86)
	if part_list != 0:
		w16(part_list, 0)
		w16(slot + 0x86, 0)
	var path: int = r16(slot + 0x6A)
	if path < 0x8000:
		w16(slot + 0x6A, sub_free(path))
	for field in [0x78, 0x16, 0x1E, 0x20]:
		w16(slot + field, 0)
	w16(slot + 0x10, r16(slot + 0x10) ^ 0x0300)
	list_move(ACTIVE_NODE, INACTIVE_NODE)


## 8F:B2CF - free the object in dp $4C: its track released (+$6C), put to sleep first when awake (+$10 bit 8), one
## fewer object asleep and in all ($1074, $1076), its state words cleared, and the object moved from the sleeping list
## (head $3DE1) to the end of the free list (head $3DE3).
func free_object_at_dp() -> void:
	var slot: int = r16(0x4C)
	var track: int = r16(slot + 0x6C)
	if track < 0x8000:
		w16(slot + 0x6C, sub_free(track))
	if r16(slot + 0x10) & 0x0100:
		sleep_object_at_dp()
	w16(0x1074, (r16(0x1074) - 1) & 0xFFFF)
	w16(0x1076, (r16(0x1076) - 1) & 0xFFFF)
	for field in [0x10, 0x12, 0x14, 0x16, 0x24, 0x80, 0x36, 0x38, 0x2A]:
		w16(slot + field, 0)
	var previous := INACTIVE_NODE
	var current: int = r16(INACTIVE_NODE + LINK)
	while current != slot:
		if current == 0:
			_stop("8F:B318 object %04X not on the sleeping list" % slot)
			return
		previous = current
		current = r16(previous + LINK)
	w16(previous + LINK, r16(slot + LINK))
	var tail := FREE_NODE
	var next: int = r16(FREE_NODE + LINK)
	while next != 0:
		tail = next
		next = r16(tail + LINK)
	w16(tail + LINK, slot)
	w16(slot + LINK, 0)


# --------------------------------------------------------------------------------------------- park and place

## 8F:B385 - reset party member `slot` to record `record`: its script restarted from the record (90:817B), its flag
## words masked (+$10 keeps $AFBE and gains $0020, +$12 keeps $2886, +$14 keeps $F6DF), its counters cleared, its
## target cell +$66 none ($FFFF), and its path and move tracks (+$6A, +$6C) released.
func reset_party_member(slot: int, record: int) -> void:
	obj_record_init(slot, record)
	w16(slot + 0x10, (r16(slot + 0x10) & 0xAFBE) | 0x0020)
	w16(slot + 0x12, r16(slot + 0x12) & 0x2886)
	w16(slot + 0x14, r16(slot + 0x14) & 0xF6DF)
	for field in [0x24, 0x80, 0x36, 0x38, 0x88, 0x8A, 0x68, 0x1E, 0x20, 0x76]:
		w16(slot + field, 0)
	w16(slot + 0x66, 0xFFFF)
	for field in [0x6A, 0x6C]:
		var track: int = r16(slot + field)
		if track < 0x8000:
			w16(slot + field, sub_free(track))


## 8F:B33F - park every object before a zone load: $0F46 cleared, both party members reset to their records ($0A58
## the boy's, $0AA2 the dog's), every pool object (from $3DE5 in $8E-byte steps, below the boy's record) that is awake
## or asleep (+$10 bits 8-9) freed through dp $4C, then the number tasks, the timed records and the effect records
## reset.
func park_objects() -> void:
	w16(0x0F46, 0)
	reset_party_member(0x4E89, r16(0x0A58))
	reset_party_member(0x4F37, r16(0x0AA2))
	var slot := 0x3DE5
	while true:
		w16(0x4C, slot)
		if r16(slot + 0x10) & 0x0300:
			free_object_at_dp()
			if stopped != "":
				return
		slot = (r16(0x4C) + 0x8E) & 0xFFFF
		if slot >= POOL_END:
			break
	reset_number_tasks()
	reset_timed_records()
	reset_effect_records()


## 8F:B409 - place party member `slot` (kept in dp $4C) at the entry point: its position, cell and grid offset
## committed (8F:C279), then its script started from its definition's start record (word +$32 of the definition, read
## through the bank-$8E bus) with one run of the script (90:80CE).
func place_party_member(slot: int) -> void:
	w16(0x4C, slot)
	entity_position()
	slot = r16(0x4C)
	var record: int = bus16(0x8E0032 + r16(slot + 0x60))
	object_script_start(slot, record)


## 8F:B3E5 - place the party after a zone load: the walk class (dp $44) of the cell under the entry point (dp $46 /
## $48; 90:981A, then 8F:A8EC: the class bits $0030, plus $0040 on a bridge cell, bit 13), then each party member
## named in $0F40 / $0F42 placed there.
func place_party() -> void:
	var cell: int = cell_word(r16(0x46), r16(0x48))
	var walk_class: int = cell & 0x0030
	if cell & 0x2000:
		walk_class |= 0x0040
	w16(0x44, walk_class)
	for named in [0x0F40, 0x0F42]:
		var slot: int = r16(named)
		if slot != 0:
			place_party_member(slot)
			if stopped != "":
				return


# --------------------------------------------------------------------------------------------- the zone's tiles

## 90:9350 - load `count` tiles to VRAM from the tile-number words at the long pointer dp $26: each tile goes to the
## VRAM word address dp $2E (8C:CC4F leaves it $0100 further on), and the next destination steps back $E0 words,
## skipping a further $0100 when that crosses into an odd $0100 block.
func load_tile_list(count: int) -> void:
	var at := 0
	var left := count
	while left != 0:
		tile_load(ind_long_y16(0x26, at))
		var destination: int = (r16(0x2E) - 0x00E0) & 0xFFFF
		if destination & 0x0100:
			destination = (destination + 0x0100) & 0xFFFF
		w16(0x2E, destination)
		at += 2
		left -= 1


## 90:A0B7 - the zone's animated tiles set up from the tile list at the long pointer dp $A7 ($106E tiles, a word pair
## each: an animation group byte and a frame-list pointer): the VRAM offset of the first animated tile into $1070
## (from dp $2E), the list of group starts at $507D (each group's first entry offset, ended by $FFFF), each tile's
## frame counters cleared ($5018, $4FE6) and its frame index $FF ($504A, one past the end too), the first frame's tile
## number of each into $7F:A000; then those tiles loaded to VRAM (90:9350).
func setup_animated_tiles() -> void:
	w16(0x26, 0)
	w16(0x28, 0xFFFF)
	var vram_tile: int = r16(0x2E) >> 5
	w16(0x1070, vram_tile & 0x0007)
	w16(0x1070, r16(0x1070) | ((vram_tile >> 1) & 0xFFF8))
	var tiles: int = r16(0x106E)
	w16(0x14, (tiles << 1) & 0xFFFF)
	var entry := 0
	while entry != r16(0x14):
		var pair: int = (entry << 1) & 0xFFFF
		var group: int = ind_long_y16(0xA7, pair) & 0x00FF
		if group != r16(0x28):
			w16(0x28, group)
			var groups: int = r16(0x26)
			w16(0x507D + groups, pair)
			w16(0x26, groups + 2)
		var tile := entry >> 1
		w8(0x5018 + tile, 0)
		w8(0x4FE6 + tile, 0)
		w8(0x504A + tile, 0xFF)
		var frames: int = ind_long_y16(0xA7, ((entry + 1) << 1) & 0xFFFF)
		w16(0x1A000 + entry, ind_long_y16(0xA7, (frames + 1) & 0xFFFF))
		entry += 2
	w16(0x507D + r16(0x26), 0xFFFF)
	w8(0x504A + tiles, 0xFF)
	w16(0x26, 0xA000)
	w16(0x28, 0x007F)
	load_tile_list(tiles)
