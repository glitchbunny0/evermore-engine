## edits.gd — scheduled rectangular map edits and the idle map-edit script scanner.
extends "res://engine/mappass/camera.gd"

const EDIT_SLOT_COUNT := 0x7E0FB0
const EDIT_PENDING := 0x7E0FB2
const EDIT_WAIT := 0x7E1120
const EDIT_STEP := 0x7E10D0
const EDIT_END := 0x7E1080
const EDIT_STREAM_PTR := 0xB0
const EDIT_STREAM_BANK := 0xB2
const EDIT_STREAM_HIGH := 0x8C
const EDIT_LEFT_HIGH := 0x7E0FBB
const SCRATCH_BG2 := 0x14
const EDIT_RECORD_LIST := 0x7E0FA4
const EDIT_LIST_PTR := 0x8B
const EDIT_DATA_PTR := 0xAA
const EDIT_LEFT := 0x7E0FBA
const EDIT_TOP := 0x7E0FBC
const EDIT_ORIGIN_LEFT := 0x7E0FBE
const EDIT_RIGHT := 0x7E0FC0
const EDIT_BOTTOM := 0x7E0FC2
const EDIT_GRID_PTR := 0xAD
const EDIT_GRID_BANK := 0xAE
const EDIT_GRID_ROW := 0x7E0FB8
const EDIT_VRAM_ROW := 0x7E0FB6
const EDIT_SHIFT := 0x7E0FC4
const EDIT_RING_INDEX := 0x7E1172
const EDIT_RING_ROOM := 0x7E1170
const EDIT_VRAM_RING := 0x7E11F6
const EDIT_CELL_RING := 0x7E1176
const EDIT_SCRIPT_INDEX := 0x7E0FD2
const EDIT_SCRIPT_SLOTS := 0x7E0FD4
const SCRIPT_REMAINING := 0x42


static func _below8(value: int, limit: int) -> bool:
	return ((value - limit) & 0x80) != 0


func edit_schedule() -> void:
	var slot := wrap16(rd16(EDIT_SLOT_COUNT) - 1)
	if slot & 0x8000:
		return
	if rd16(EDIT_PENDING) == 0:
		return
	if rd16(EDIT_STREAM_PTR) == 0:
		put8(EDIT_PENDING, 0)
		while true:
			var wait := rd8(EDIT_WAIT + slot)
			var due := false
			if not _below8(wait, 0):
				if wait == 0:
					due = true
				else:
					bump8(EDIT_PENDING, 1)
					wait = (wait - 1) & 0xFF
					put8(EDIT_WAIT + slot, wait)
					due = wait == 0
			if not due:
				slot = wrap16(slot - 1)
				if not (slot & 0x8000):
					continue
				return
			bump8(EDIT_PENDING, 1)
			var step := rd8(EDIT_STEP + slot)
			var final_step := rd8(EDIT_END + slot)
			if _below8(step, final_step):
				var record := setup_edit(slot, step)
				step = (rd8(EDIT_STEP + slot) + 1) & 0xFF
				put8(EDIT_STEP + slot, step)
				if step != rd8(EDIT_END + slot):
					put8(EDIT_WAIT + slot, rd8(pointer24(EDIT_DATA_PTR) + record + 5))
				else:
					put8(EDIT_WAIT + slot, 0xFF)
			else:
				step = (step - 1) & 0xFF
				put8(EDIT_STEP + slot, step)
				var record := setup_edit(slot, step)
				if rd8(EDIT_STEP + slot) == rd8(EDIT_END + slot):
					put8(EDIT_WAIT + slot, 0xFF)
				else:
					put8(EDIT_WAIT + slot, rd8(pointer24(EDIT_DATA_PTR) + record))
					countdown_remaining(slot)
					return
			slot = wrap16(slot - 1)
			if slot & 0x8000:
				return
			countdown_remaining(slot)
			return
	countdown_remaining(slot)


## Once an edit is active, the remaining slots only age their wait counters.
func countdown_remaining(start_slot: int) -> void:
	var slot := start_slot
	while true:
		var wait := rd8(EDIT_WAIT + slot)
		if not _below8(wait, 0) and wait != 0:
			put8(EDIT_WAIT + slot, (wait - 1) & 0xFF)
		slot = wrap16(slot - 1)
		if slot & 0x8000:
			return


## Resolve a slot's five-byte edit record into rectangle, grid, VRAM, and bitstream state.
func setup_edit(slot: int, step: int) -> int:
	write_port(0x8E4202, (step & 0xFF) | 0x0500, 2)
	put16(EDIT_STREAM_PTR + 1, rd16(EDIT_STREAM_HIGH))
	var list_offset := wrap16(2 * slot + rd16(EDIT_RECORD_LIST))
	var record := wrap16(rd16((pointer24(EDIT_LIST_PTR) + list_offset) & 0xFFFFFF) + rd16(0x8E4216) + 1)
	var cursor := wrap16(record + 1)
	var left := rd16((pointer24(EDIT_DATA_PTR) + cursor) & 0xFFFFFF) & 0xFF
	cursor = wrap16(cursor + 1)
	put16(EDIT_ORIGIN_LEFT, left)
	put16(EDIT_LEFT, left)
	var top := rd16((pointer24(EDIT_DATA_PTR) + cursor) & 0xFFFFFF) & 0xFF
	cursor = wrap16(cursor + 1)
	put16(EDIT_TOP, top)
	var factor := ((top & 0xFF) << 8) | rd16(0x7E08EE)
	write_port(0x8E4202, factor, 2)
	var dimensions := rd16((pointer24(EDIT_DATA_PTR) + cursor) & 0xFFFFFF)
	cursor = dimensions
	var width := rd16((pointer24(EDIT_DATA_PTR) + cursor) & 0xFFFFFF) & 0xFF
	cursor = wrap16(cursor + 1)
	put16(EDIT_RIGHT, wrap16(left + width))
	var height := rd16((pointer24(EDIT_DATA_PTR) + cursor) & 0xFFFFFF) & 0xFF
	put16(EDIT_BOTTOM, wrap16(top + height))
	put16(EDIT_STREAM_PTR, wrap16(cursor + rd16(EDIT_DATA_PTR) + 1))
	put16(EDIT_GRID_BANK, 0x7F00)
	var grid := wrap16(left + rd16(0x8E4216))
	put16(EDIT_GRID_PTR, wrap16(grid << 1))
	put16(EDIT_GRID_ROW, wrap16(grid << 1))
	put16(EDIT_VRAM_ROW, (rd16(EDIT_LEFT_HIGH) & 0x1F00) >> 3)
	put16(EDIT_SHIFT, 1)
	return record


func edit_apply() -> void:
	if rd16(EDIT_STREAM_PTR) == 0:
		return
	bump16(VRAM_BUSY, 1)
	# An interrupt inside this protected operation must see its lock, before any release can ship the edits.
	if has_meta("pass_host"):
		get_meta("pass_host").interrupt_point("map_edit", 1)
	var ring := rd16(EDIT_RING_INDEX)
	while true:
		if rd16(EDIT_RING_ROOM) & 0x8000:
			put16(EDIT_RING_INDEX, ring)
			bump16(VRAM_BUSY, -1)
			return
		var old_shift := rd16(EDIT_SHIFT)
		var new_shift := old_shift >> 1
		put16(EDIT_SHIFT, new_shift)
		var apply := (old_shift & 1) != 0
		if apply and new_shift == 0:
			var stream_word := rd16(pointer24(EDIT_STREAM_PTR))
			put16(EDIT_STREAM_PTR, wrap16(rd16(EDIT_STREAM_PTR) + 1))
			new_shift = ((stream_word & 0xFF) | 0x0100) >> 1
			put16(EDIT_SHIFT, new_shift)
			apply = (stream_word & 1) != 0
		if apply:
			ring = apply_cell(ring)
		var next_left := wrap16(rd16(EDIT_LEFT) + 1)
		if next_left != rd16(EDIT_RIGHT):
			put16(EDIT_LEFT, next_left)
			put16(EDIT_GRID_PTR, wrap16(rd16(EDIT_GRID_PTR) + 2))
			continue
		var next_top := wrap16(rd16(EDIT_TOP) + 1)
		if next_top != rd16(EDIT_BOTTOM):
			put16(EDIT_TOP, next_top)
			put16(EDIT_LEFT, rd16(EDIT_ORIGIN_LEFT))
			var grid_row := wrap16(rd16(EDIT_GRID_ROW) + rd16(MAP_ROW_STRIDE))
			put16(EDIT_GRID_ROW, grid_row)
			put16(EDIT_GRID_PTR, grid_row)
			put16(EDIT_VRAM_ROW, wrap16(rd16(EDIT_VRAM_ROW) + 0x20) & 0x03FF)
			continue
		put16(EDIT_STREAM_PTR, 0)
		put16(EDIT_RING_INDEX, ring)
		bump16(VRAM_BUSY, -1)
		return


## Apply one bitstream word and enqueue changed cells that lie in either layer's visible window.
func apply_cell(start_ring: int) -> int:
	var ring := start_ring
	var old_offset := rd16(pointer24(EDIT_GRID_PTR))
	var old_bg1 := rd16(MAP_GRID + old_offset)
	put16(TRANSFER_SIZE, old_bg1)
	var old_bg2 := rd16(MAP_GRID + 2 + old_offset)
	put16(SCRATCH_BG2, old_bg2)
	var new_offset := wrap16(old_offset ^ rd16(pointer24(EDIT_STREAM_PTR)))
	put16(pointer24(EDIT_GRID_PTR), new_offset)
	put16(EDIT_STREAM_PTR, wrap16(rd16(EDIT_STREAM_PTR) + 2))
	var new_bg1 := rd16(MAP_GRID + new_offset)
	if new_bg1 != old_bg1:
		put16(EDIT_CELL_RING + ring, new_bg1)
		var row := rd16(EDIT_TOP)
		if inside_window(row, BG1_FIRST_ROW, BG1_LAST_ROW, BG1_FIRST_COL, BG1_LAST_COL):
			put16(EDIT_VRAM_RING + ring, (rd16(EDIT_LEFT) & 0x1F) | rd16(EDIT_VRAM_ROW))
			edit_event(ring)
			ring = (ring + 2) & 0xFFFF
			if ring == 0x80:
				ring = 0
			put16(EDIT_RING_ROOM, wrap16(rd16(EDIT_RING_ROOM) - 1))
	var new_bg2 := rd16(MAP_GRID + 2 + new_offset)
	if new_bg2 != old_bg2:
		put16(EDIT_CELL_RING + ring, new_bg2)
		var row := rd16(EDIT_TOP)
		if inside_window(row, BG2_FIRST_ROW, BG2_LAST_ROW, BG2_FIRST_COL, BG2_LAST_COL):
			put16(EDIT_VRAM_RING + ring, (rd16(EDIT_LEFT) & 0x1F) | rd16(EDIT_VRAM_ROW) | 0x0400)
			edit_event(ring)
			ring = (ring + 2) & 0xFFFF
			if ring == 0x80:
				ring = 0
			put16(EDIT_RING_ROOM, wrap16(rd16(EDIT_RING_ROOM) - 1))
	return ring


## Unsigned window comparisons; the column reads happen only after the row is inside.
func inside_window(row: int, row_low: int, row_high: int, col_low: int, col_high: int) -> bool:
	if row < rd16(row_low) or row >= rd16(row_high):
		return false
	var col := rd16(EDIT_LEFT)
	return col >= rd16(col_low) and col < rd16(col_high)


func edit_event(slot: int) -> void:
	events.append(["map_edit", slot, peek16(EDIT_VRAM_RING + slot), peek16(EDIT_CELL_RING + slot)])


func edit_scripts() -> void:
	var slot := rd16(EDIT_SCRIPT_INDEX)
	put16(SCRIPT_REMAINING, 4)
	while true:
		if rd16(EDIT_SCRIPT_SLOTS + slot) != 0:
			stop_arm(0x90A6FF, 0x90A701)
			return
		slot = wrap16(slot + 2)
		var remaining := wrap16(rd16(SCRIPT_REMAINING) - 1)
		put16(SCRIPT_REMAINING, remaining)
		if remaining == 0:
			break
	if slot == 0x30:
		slot = 0
	put16(EDIT_SCRIPT_INDEX, slot)


