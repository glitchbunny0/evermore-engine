## Sprite-frame emission into the OAM shadow. A frame is a count followed by five-byte entries
## (flags, dx, dy, tile). Large frames use a bounding-box precheck: fully visible frames take the unchecked
## loop, invisible frames return, and intersecting frames clip each entry. Tile pieces come from the small or
## large cache; misses consume the pass's load budget.
extends "res://engine/sprites/loaders.gd"

const SCREEN_X := 0x0002
const SCREEN_Y := 0x0004
const ATTRIBUTE_BASE := 0x0006
const ATTRIBUTE_MASK := 0x0007
const FRAME_POINTER := 0x0026
const BOUNDS_X := 0x0012
const BOUNDS_Y := 0x0014
const ENTRY_X := 0x0016
const ENTRY_Y := 0x0018
const ENTRY_TILE := 0x00DD
const ENTRY_FLAGS := 0x00DF
const ENTRIES_LEFT := 0x00E0
const ENTRY_OFFSET := 0x00E1
const SHADOW_CURSOR := 0x00D3
const SHADOW_FULL := 0x00D4
const HIGH_CURSOR := 0x00D5
const HIGH_MASK := 0x00D7
const TILE_SLOT := 0x00DB
const LOAD_BUDGET := 0x00D8
const OAM_SHADOW := 0x7EAC42
const LARGE_NAME_BITS := 0x809478
const LARGE_TILE_BYTES := 0x8094D8


## 80:903F - the multi-entry emit: the request consumer's frame (pointer in FRAME_POINTER, position in
## SCREEN_X/SCREEN_Y, attribute word in ATTRIBUTE_BASE) into the OAM shadow. The entry keeps the caller's
## attribute mask and clears only its low bit, so every entry flag bit but bit 0 reaches the attribute byte.
func emit_frame() -> void:
	wr8(ATTRIBUTE_MASK, rd8(ATTRIBUTE_MASK) & 0xFE)
	_emit_entries()


## 80:9032 - the single-frame emit: the same emission with the attribute mask set to $CE, so an entry's flags
## contribute only their flip and palette bits (the HUD, the task sprites and the single-sprite callers use it).
func emit_single_frame() -> void:
	wr8(ATTRIBUTE_MASK, 0xCE)
	_emit_entries()


# The emission both entries share: the frame's entry count, the whole-frame precheck for frames of three or more
# entries, then the fast or the clipped entry loop.
func _emit_entries() -> void:
	var frame := rd8(FRAME_POINTER) | (rd8(FRAME_POINTER + 1) << 8) | (rd8(FRAME_POINTER + 2) << 16)
	var count := rd8(frame)
	if count == 0:
		return
	wr8(ENTRIES_LEFT, count)
	if count >= 3:
		var route := _precheck(frame)
		if route == "invisible":
			return
		if route == "fast":
			_emit_fast(frame, count)
			return
	_emit_clipped(frame, count)


func _precheck(frame: int) -> String:
	var right := (signed_byte(rd16(frame + 2) & 0xFF) + rd16(SCREEN_X)) & 0xFFFF
	put16(BOUNDS_X, right)
	if right < 0x0100:
		var edge := (right + (rd16(frame + 4) & 0xFF)) & 0xFFFF
		if edge < 0x0100:
			return _precheck_vertical(frame)
	elif not below(right, 0x0100):
		return "invisible"
	else:
		var edge := (right + (rd16(frame + 4) & 0xFF)) & 0xFFFF
		if edge & 0x8000:
			return "invisible"
	# The horizontal interval intersects the screen; classify the vertical interval.
	var bottom := (signed_byte(rd16(frame + 3) & 0xFF) + rd16(SCREEN_Y)) & 0xFFFF
	put16(BOUNDS_Y, bottom)
	if bottom < 0x00E0:
		return "clip"
	if not below(bottom, 0x00E0):
		return "invisible"
	var edge_y := (bottom + (rd16(frame + 5) & 0xFF)) & 0xFFFF
	return "invisible" if edge_y & 0x8000 else "clip"


func _precheck_vertical(frame: int) -> String:
	var bottom := (signed_byte(rd16(frame + 3) & 0xFF) + rd16(SCREEN_Y)) & 0xFFFF
	put16(BOUNDS_Y, bottom)
	if bottom < 0x00E0:
		var edge := (bottom + (rd16(frame + 5) & 0xFF)) & 0xFFFF
		return "clip" if edge >= 0x00E0 else "fast"
	if not below(bottom, 0x00E0):
		return "invisible"
	var edge_y := (bottom + (rd16(frame + 5) & 0xFF)) & 0xFFFF
	return "invisible" if edge_y & 0x8000 else "clip"


func _emit_clipped(frame: int, count: int) -> void:
	var offset := rd8(frame + 1)
	wr8(ENTRY_OFFSET, offset)
	for entry in count:
		if entry > 0:
			wr8(ENTRIES_LEFT, count - entry)
			offset = (offset + 5) & 0xFF
			wr8(ENTRY_OFFSET, offset)
		if rd8(SHADOW_FULL) & 0xFE:
			return
		var flags := rd8(frame + offset)
		wr8(ENTRY_FLAGS, flags)
		var large := (flags & 1) != 0
		var margin := 0xFFF1 if large else 0xFFF9
		var x := (signed_byte(rd8(frame + offset + 1)) + rd16(SCREEN_X)) & 0xFFFF
		if below(x, margin) or not below(x, 0x0100):
			continue
		put16(ENTRY_X, x)
		var y := (signed_byte(rd16(frame + offset + 2) & 0xFF) + rd16(SCREEN_Y)) & 0xFFFF
		if below(y, margin) or not below(y, 0x00E0):
			continue
		put16(ENTRY_Y, y)
		put16(ENTRY_TILE, rd16(frame + offset + 3))
		var slot := _cache_large() if large else _cache_small()
		if slot >= 0:
			if large:
				_store_large_clipped(slot)
			else:
				_store_small_clipped(slot)
	wr8(ENTRIES_LEFT, 0)


func _emit_fast(frame: int, count: int) -> void:
	var offset := rd8(frame + 1)
	wr8(ENTRY_OFFSET, offset)
	for entry in count:
		if entry > 0:
			wr8(ENTRIES_LEFT, count - entry)
			offset = (offset + 5) & 0xFF
			wr8(ENTRY_OFFSET, offset)
		if rd8(SHADOW_FULL) & 0xFE:
			return
		var flags := rd8(frame + offset)
		wr8(ENTRY_FLAGS, flags)
		wr8(ENTRY_X, (rd8(frame + offset + 1) + rd8(SCREEN_X)) & 0xFF)
		# The fast path keeps x and y adjacent so their later word store covers both bytes.
		wr8(ENTRY_X + 1, (rd8(frame + offset + 2) + rd8(SCREEN_Y)) & 0xFF)
		put16(ENTRY_TILE, rd16(frame + offset + 3))
		var large := (flags & 1) != 0
		var slot := _cache_large() if large else _cache_small()
		if slot >= 0:
			if large:
				_store_large_fast(slot)
			else:
				_store_small_fast(slot)
	wr8(ENTRIES_LEFT, 0)


func _cache_small() -> int:
	return _cache_piece(SLOT8_ID, SLOT8_TILE, NEXT8, LINK8, HEAD8, FREE8, 0x80, 3, false)


func _cache_large() -> int:
	return _cache_piece(SLOT16_ID, SLOT16_TILE, NEXT16, LINK16, HEAD16, FREE16, 0x60, 7, true)


func _cache_piece(slot_ids: int, slot_tiles: int, next: int, link: int, head: int, free: int,
		empty: int, cost: int, large: bool) -> int:
	var tile := rd16(ENTRY_TILE)
	var slot := rd16(slot_ids + tile) & 0xFF
	if tile == rd16(slot_tiles + 2 * slot):
		wr8(TILE_SLOT, slot)
		_move_to_front(slot, next, link, head, 0x81 if not large else 0x61)
		return slot
	var budget := rd8(LOAD_BUDGET)
	if budget < cost:
		return -1
	slot = rd8(free)
	if slot == empty:
		return -1
	wr8(LOAD_BUDGET, budget - cost)
	wr8(TILE_SLOT, slot)
	if large:
		load_16(slot)
	else:
		load_8(slot)
	return slot if errors.is_empty() else -1


func _move_to_front(slot: int, next: int, link: int, head: int, used_mark: int) -> void:
	var old_next := rd8(next + slot)
	var old_link := rd8(link + slot)
	wr8(link + old_next, old_link)
	wr8(next + old_link, old_next)
	var old_head := rd8(head)
	wr8(link + old_head, slot)
	wr8(head, slot)
	wr8(next + slot, old_head)
	wr8(link + slot, used_mark)


func _entry_attribute() -> int:
	return ((rd8(ENTRY_FLAGS) & rd8(ATTRIBUTE_MASK)) + rd8(ATTRIBUTE_BASE)) & 0xFF


func _advance_shadow() -> int:
	var cursor := rd16(SHADOW_CURSOR)
	put16(SHADOW_CURSOR, (cursor + 4) & 0xFFFF)
	return cursor


func _store_small_clipped(slot: int) -> void:
	var cursor := _advance_shadow()
	wr8(OAM_SHADOW + cursor, rd8(ENTRY_X))
	wr8(OAM_SHADOW + cursor + 1, rd8(ENTRY_Y))
	wr8(OAM_SHADOW + cursor + 2, slot)
	wr8(OAM_SHADOW + cursor + 3, _entry_attribute())
	var old_mask := rd8(HIGH_MASK)
	if ((old_mask << 1) & 0x80) != 0:
		var high := (rd16(HIGH_CURSOR) + 1) & 0xFFFF
		put16(HIGH_CURSOR, high)
		wr8(HIGH_MASK, 1)
		wr8(OAM_SHADOW + high, rd8(ENTRY_X + 1) & 1)
	else:
		wr8(HIGH_MASK, (old_mask << 2) & 0xFF)
		if rd8(ENTRY_X + 1) & 0x80:
			var high := rd16(HIGH_CURSOR)
			wr8(OAM_SHADOW + high, rd8(OAM_SHADOW + high) | ((old_mask << 2) & 0xFF))


func _store_large_clipped(slot: int) -> void:
	var cursor := _advance_shadow()
	wr8(OAM_SHADOW + cursor + 1, rd8(ENTRY_Y))
	wr8(OAM_SHADOW + cursor, rd8(ENTRY_X))
	var attribute := _entry_attribute() | rom8(LARGE_NAME_BITS + slot)
	put16(OAM_SHADOW + cursor + 2, rom8(LARGE_TILE_BYTES + slot) | (attribute << 8))
	var old_mask := rd8(HIGH_MASK)
	if ((old_mask << 1) & 0x80) != 0:
		var high := (rd16(HIGH_CURSOR) + 1) & 0xFFFF
		put16(HIGH_CURSOR, high)
		wr8(HIGH_MASK, 1)
		wr8(OAM_SHADOW + high, (rd8(ENTRY_X + 1) & 1) | 2)
	else:
		wr8(HIGH_MASK, (old_mask << 2) & 0xFF)
		var high := rd16(HIGH_CURSOR)
		# The size bit is always shifted in; the x sign bit joins it only when that sign bit is set.
		var high_bits := (old_mask << 3) & 0xFF
		if rd8(ENTRY_X + 1) & 0x80:
			high_bits |= (old_mask << 2) & 0xFF
		wr8(OAM_SHADOW + high, rd8(OAM_SHADOW + high) | high_bits)


func _store_small_fast(slot: int) -> void:
	var cursor := _advance_shadow()
	wr8(OAM_SHADOW + cursor + 2, slot)
	wr8(OAM_SHADOW + cursor + 3, _entry_attribute())
	put16(OAM_SHADOW + cursor, rd16(ENTRY_X))
	var old_mask := rd8(HIGH_MASK)
	if ((old_mask << 1) & 0x80) != 0:
		var high := (rd16(HIGH_CURSOR) + 1) & 0xFFFF
		put16(HIGH_CURSOR, high)
		wr8(HIGH_MASK, 1)
		wr8(OAM_SHADOW + high, 0)
	else:
		wr8(HIGH_MASK, (old_mask << 2) & 0xFF)


func _store_large_fast(slot: int) -> void:
	var cursor := _advance_shadow()
	var attribute := _entry_attribute() | rom8(LARGE_NAME_BITS + slot)
	put16(OAM_SHADOW + cursor + 2, rom8(LARGE_TILE_BYTES + slot) | (attribute << 8))
	put16(OAM_SHADOW + cursor, rd16(ENTRY_X))
	var old_mask := rd8(HIGH_MASK)
	if ((old_mask << 1) & 0x80) != 0:
		var high := (rd16(HIGH_CURSOR) + 1) & 0xFFFF
		put16(HIGH_CURSOR, high)
		wr8(HIGH_MASK, 1)
		wr8(OAM_SHADOW + high, 2)
	else:
		wr8(HIGH_MASK, (old_mask << 2) & 0xFF)
		var high := rd16(HIGH_CURSOR)
		wr8(OAM_SHADOW + high, rd8(OAM_SHADOW + high) | ((old_mask << 3) & 0xFF))
