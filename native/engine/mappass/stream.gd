## stream.gd — scroll-to-map-cell conversion, visible row/column streaming, upload queues, and screen shake.
extends "res://engine/mappass/map_host.gd"

const FORCE_BLANK := 0x7E0106
const VRAM_BUSY := 0x7E0F3C
const CGRAM_BUSY := 0x7E0F3E
const VRAM_QUEUE_INDEX := 0x7E013D
const VRAM_QUEUE := 0x7E013F
const CGRAM_QUEUE_INDEX := 0x7E1290
const CGRAM_QUEUE := 0x7E1294
const SOURCE_PTR := 0x26
const SOURCE_BANK := 0x28
const DEST_WORD := 0x2E
const TRANSFER_SIZE := 0x12
const STREAM_BUFFER := 0x2E
const BUFFER_END := 0x30
const CELL_X := 0x46
const CELL_Y := 0x48
const DELTA_X := 0x0A
const DELTA_Y := 0x0C
const CELL_TABLE_PTR := 0x26
const LAYER_SELECT := 0x04
const CELL_COUNT := 0x12
const STREAM_ROW := 0x02
const BG1_SCROLL_X := 0x7E010E
const BG1_SCROLL_Y := 0x7E0110
const BG2_SCROLL_X := 0x7E0112
const BG2_SCROLL_Y := 0x7E0114
const BG1_FIRST_ROW := 0x7E0F8E
const BG1_LAST_ROW := 0x7E0F90
const BG1_FIRST_COL := 0x7E0F92
const BG1_LAST_COL := 0x7E0F94
const BG2_FIRST_ROW := 0x7E0F96
const BG2_LAST_ROW := 0x7E0F98
const BG2_FIRST_COL := 0x7E0F9A
const BG2_LAST_COL := 0x7E0F9C
const MAP_COLUMNS := 0x7E0FAE
const MAP_ROW_STRIDE := 0x7E0F48
const MAP_GRID := 0x7F0000
const ROW_BUFFER_BG1 := 0x097A
const COL_BUFFER_BG1 := 0x08FA
const ROW_BUFFER_BG2 := 0x09BA
const COL_BUFFER_BG2 := 0x093A
const SHAKE_ENABLE := 0xC3
const SHAKE_X := 0xC5
const SHAKE_Y := 0xC7
const SHAKE_RANGE_X := 0x7E2409
const SHAKE_RANGE_Y := 0x7E240B
const EDIT_SCRIPT_CURSOR := 0x0FD2         # 90:A6F4's slot cursor (zero right after it wrapped)
const RngStep = preload("res://engine/objpass/rng_step.gd")
const RANDOM_STATE := 0x7E0134
const CAMERA_X := 0x59
const CAMERA_Y := 0x5B


static func wrap16(value: int) -> int:
	return value & 0xFFFF


## The original's signed branch tests the top bit of a 16-bit subtraction and ignores overflow.
static func below16(value: int, limit: int) -> bool:
	return ((value - limit) & 0x8000) != 0


func bump8(cell: int, amount: int) -> int:
	var value := (rd8(cell) + amount) & 0xFF
	put8(cell, value)
	return value


func bump16(cell: int, amount: int) -> int:
	var value := wrap16(rd16(cell) + amount)
	put16(cell, value)
	return value


func vram_event(slot: int) -> void:
	var entry := VRAM_QUEUE + slot
	events.append(["vram_queue", slot, peek8(entry),
		(peek8(entry + 3) << 16) | peek16(entry + 1), peek16(entry + 4), peek16(entry + 6)])


## Queue a VRAM transfer, or perform its bus writes immediately during force blank. The return is the addition's
## carry-out, needed only by the animation source advance that follows a queued transfer.
func vram_upload(size: int, source_bank_crossed: bool = false) -> bool:
	if rd8(FORCE_BLANK) & 0x80:
		bump8(VRAM_BUSY, 1)
		write_port(0x8E2115, 0x80, 1)
		write_port(0x8E4315, size, 2, "stx")
		write_port(0x8E2116, rd16(DEST_WORD), 2, "stx")
		write_port(0x8E4312, rd16(SOURCE_PTR), 2, "stx")
		write_port(0x8E4314, rd8(SOURCE_BANK), 1)
		write_port(0x8E4310, 0x1801, 2, "stx")
		write_port(0x8E420B, 0x02, 1)
		bump8(VRAM_BUSY, -1)
		events.append(["vram_now", (peek8(SOURCE_BANK) << 16) | peek16(SOURCE_PTR), peek16(DEST_WORD), size])
		return source_bank_crossed
	put16(TRANSFER_SIZE, size)
	var slot := rd16(VRAM_QUEUE_INDEX)
	put8(VRAM_QUEUE + slot, 0x80)
	put8(VRAM_QUEUE + slot + 3, rd8(SOURCE_BANK))
	put16(VRAM_QUEUE + slot + 1, rd16(SOURCE_PTR))
	put16(VRAM_QUEUE + slot + 4, rd16(DEST_WORD))
	put16(VRAM_QUEUE + slot + 6, rd16(TRANSFER_SIZE))
	vram_event(slot)
	if has_meta("pass_host"):
		get_meta("pass_host").interrupt_point("step", 3)
	put16(VRAM_QUEUE_INDEX, (slot + 8) & 0x01FF)
	return false


func cgram_upload(size: int) -> void:
	if rd8(FORCE_BLANK) & 0x80:
		bump8(CGRAM_BUSY, 1)
		write_port(0x8E2121, rd8(DEST_WORD), 1)
		write_port(0x8E4315, size, 2, "stx")
		write_port(0x8E4312, rd16(SOURCE_PTR), 2, "stx")
		write_port(0x8E4314, rd8(SOURCE_BANK), 1)
		write_port(0x8E4310, 0x2200, 2, "stx")
		write_port(0x8E420B, 0x02, 1)
		bump8(CGRAM_BUSY, -1)
		events.append(["cgram_now", (peek8(SOURCE_BANK) << 16) | peek16(SOURCE_PTR), peek8(DEST_WORD), size])
		return
	put16(TRANSFER_SIZE, size)
	var slot := rd16(CGRAM_QUEUE_INDEX)
	put8(CGRAM_QUEUE + slot + 2, rd8(SOURCE_BANK))
	put16(CGRAM_QUEUE + slot + 3, rd16(DEST_WORD))
	put16(CGRAM_QUEUE + slot, rd16(SOURCE_PTR))
	put16(CGRAM_QUEUE + slot + 5, rd16(TRANSFER_SIZE))
	events.append(["cgram_queue", slot, (peek8(CGRAM_QUEUE + slot + 2) << 16) | peek16(CGRAM_QUEUE + slot),
		peek16(CGRAM_QUEUE + slot + 3), peek16(CGRAM_QUEUE + slot + 5)])
	var next := wrap16(slot + 7)
	if not below16(next, 0x00E0):
		next = 0
	put16(CGRAM_QUEUE_INDEX, next)


func shake_step() -> void:
	if rd16(SHAKE_ENABLE) == 0:
		return
	var random_x := shake_draw()
	var range_x := rd8(SHAKE_RANGE_X)
	write_port(0x8E4202, random_x & 0xFF, 1)
	write_port(0x8E4203, (2 * range_x + 1) & 0xFF, 1)
	var scaled_x := (rd16(0x8E4216) & 0xFF00) >> 8
	put16(SHAKE_X, wrap16(scaled_x - rd16(SHAKE_RANGE_X)))
	var range_y := rd8(SHAKE_RANGE_Y)
	write_port(0x8E4202, rd8(RANDOM_STATE), 1)
	write_port(0x8E4203, (2 * range_y + 1) & 0xFF, 1)
	var scaled_y := (rd16(0x8E4216) & 0xFF00) >> 8
	put16(SHAKE_Y, wrap16(scaled_y - rd16(SHAKE_RANGE_Y)))


## The shake's RNG step 80:859B (90:98AE). A recorded replay serves its recorded draw (draw_value); a native run steps
## the RNG state itself (port-107: the camera shake of VM opcode 8D), with the carry the edit scripts 90:A6F4 left: their
## slot cursor's CPX #$30 sets it exactly when the cursor wrapped to zero.
func shake_draw() -> int:
	if draw.is_valid():
		return draw_value(0x9098AE)
	events.append(["rng_step", "9098AE"])
	return int(RngStep.step(self, rd16(EDIT_SCRIPT_CURSOR) == 0).value) & 0xFFFF


func scroll_copy() -> void:
	var shown_x := rd16(CAMERA_X)
	put16(BG1_SCROLL_X, shown_x)
	put16(BG2_SCROLL_X, shown_x)
	var shown_y := wrap16(rd16(CAMERA_Y) - 1)
	put16(BG1_SCROLL_Y, shown_y)
	put16(BG2_SCROLL_Y, shown_y)


func stream_background() -> void:
	var col := rd16(BG1_SCROLL_X) >> 4
	put16(CELL_X, col)
	put16(DELTA_X, wrap16(col - rd16(BG1_FIRST_COL)))
	put16(BG1_FIRST_COL, col)
	put16(BG1_LAST_COL, wrap16(col + rd16(MAP_COLUMNS)))
	var row := wrap16(rd16(BG1_SCROLL_Y) + 1) >> 4
	put16(CELL_Y, row)
	put16(DELTA_Y, wrap16(row - rd16(BG1_FIRST_ROW)))
	put16(BG1_FIRST_ROW, row)
	put16(BG1_LAST_ROW, wrap16(row + 15))
	put16(LAYER_SELECT, 0)
	put16(SOURCE_PTR + 1, 0x7F00)
	put16(SOURCE_PTR, 0)
	put16(STREAM_BUFFER, ROW_BUFFER_BG1)
	stream_row()
	put16(STREAM_BUFFER, COL_BUFFER_BG1)
	stream_column()
	col = rd16(BG2_SCROLL_X) >> 4
	put16(CELL_X, col)
	put16(DELTA_X, wrap16(col - rd16(BG2_FIRST_COL)))
	put16(BG2_FIRST_COL, col)
	put16(BG2_LAST_COL, wrap16(col + rd16(MAP_COLUMNS)))
	row = wrap16(rd16(BG2_SCROLL_Y) + 1) >> 4
	put16(CELL_Y, row)
	put16(DELTA_Y, wrap16(row - rd16(BG2_FIRST_ROW)))
	put16(BG2_FIRST_ROW, row)
	put16(BG2_LAST_ROW, wrap16(row + 15))
	put16(LAYER_SELECT, 0x0400)
	put16(SOURCE_PTR, 2)
	put16(STREAM_BUFFER, ROW_BUFFER_BG2)
	stream_row()
	put16(STREAM_BUFFER, COL_BUFFER_BG2)
	stream_column()


func stream_row() -> void:
	var row := rd16(CELL_Y)
	if rd16(DELTA_Y) == 0:
		return
	if not below16(rd16(DELTA_Y), 0):
		row = wrap16(row + 14)
	put16(STREAM_ROW, row)
	var factor := ((row & 0xFF) << 8) | ((row >> 8) & 0xFF)
	write_port(0x8E4202, factor | rd16(0x7E08EE), 2)
	var grid_sum := wrap16(rd16(CELL_X) + rd16(0x8E4216))
	var grid_offset := wrap16(grid_sum << 1)
	put16(BUFFER_END, wrap16(rd16(STREAM_BUFFER) + 0x40 + (1 if grid_sum & 0x8000 else 0)))
	var buffer_pos := wrap16(rd16(STREAM_BUFFER) + 2 * (rd16(CELL_X) & 0x1F))
	put16(CELL_COUNT, rd16(MAP_COLUMNS))
	var words := []
	while true:
		var grid_word := rd16(MAP_GRID + grid_offset)
		var value := rd16((pointer24(CELL_TABLE_PTR) + grid_word) & 0xFFFFFF)
		put16(buffer_pos, value)
		words.append([buffer_pos, value])
		var remaining := wrap16(rd16(CELL_COUNT) - 1)
		put16(CELL_COUNT, remaining)
		if remaining == 0:
			break
		grid_offset = wrap16(grid_offset + 2)
		buffer_pos = wrap16(buffer_pos + 2)
		if buffer_pos == rd16(BUFFER_END):
			buffer_pos = rd16(STREAM_BUFFER)
	events.append(["map_stream", peek16(STREAM_BUFFER), words])
	queue_stream((row & 0x1F) << 5, 0x80)


func stream_column() -> void:
	var col := rd16(CELL_X)
	var delta := rd16(DELTA_X)
	if delta == 0:
		return
	if not below16(delta, 0):
		col = wrap16(col + rd16(MAP_COLUMNS) - 1)
	put16(STREAM_ROW, col)
	var row := rd16(CELL_Y)
	var factor := ((row & 0xFF) << 8) | ((row >> 8) & 0xFF)
	write_port(0x8E4202, factor | rd16(0x7E08EE), 2)
	var grid_sum := wrap16(rd16(STREAM_ROW) + rd16(0x8E4216))
	var grid_offset := wrap16(grid_sum << 1)
	put16(BUFFER_END, wrap16(rd16(STREAM_BUFFER) + 0x40 + (1 if grid_sum & 0x8000 else 0)))
	var buffer_pos := wrap16(rd16(STREAM_BUFFER) + 2 * (row & 0x1F))
	put16(CELL_COUNT, 15)
	var words := []
	while true:
		var grid_word := rd16(MAP_GRID + grid_offset)
		var value := rd16((pointer24(CELL_TABLE_PTR) + grid_word) & 0xFFFFFF)
		put16(buffer_pos, value)
		words.append([buffer_pos, value])
		var remaining := wrap16(rd16(CELL_COUNT) - 1)
		put16(CELL_COUNT, remaining)
		if remaining == 0:
			break
		grid_offset = wrap16(grid_offset + rd16(MAP_ROW_STRIDE))
		buffer_pos = wrap16(buffer_pos + 2)
		if buffer_pos == rd16(BUFFER_END):
			buffer_pos = rd16(STREAM_BUFFER)
	events.append(["map_stream", peek16(STREAM_BUFFER), words])
	queue_stream(col & 0x1F, 0x81)


func queue_stream(destination: int, control: int) -> void:
	var slot := rd16(VRAM_QUEUE_INDEX)
	put16(VRAM_QUEUE + slot + 4, destination | rd16(LAYER_SELECT))
	put16(VRAM_QUEUE + slot, control)
	put16(VRAM_QUEUE + slot + 2, 0x0009)
	put16(VRAM_QUEUE + slot + 1, rd16(STREAM_BUFFER))
	put16(VRAM_QUEUE + slot + 6, 0x0040)
	vram_event(slot)
	if has_meta("pass_host"):
		get_meta("pass_host").interrupt_point("step", 3)
	put16(VRAM_QUEUE_INDEX, (slot + 8) & 0x01FF)


