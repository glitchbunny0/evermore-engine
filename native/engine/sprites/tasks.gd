## The sprite task-list builder and screen-fade tail. Each slot holds a program pointer and a delay. A zero
## delay advances through [handler, delay] pairs until a handler asks to wait; every invocation then decrements
## the current delay. Sprite tasks animate their pieces and draw them through the single-frame emitter.
extends "res://engine/sprites/requests.gd"

const TASK_SLOTS := [0x51, 0x36, 0x1B, 0x00]
const TASK_DELAY := 0x0ECA
const TASK_PROGRAM := 0x0ECC
const TASK_ANCHOR := 0x0ECE
const TASK_COUNT := 0x0ED0
const TASK_SPACING := 0x0ED1
const TASK_PIECE_X := 0x0ED2
const TASK_PIECE_FALL := 0x0ED7
const TASK_FRAME := 0x0EDC
const TASK_COLOUR := 0x0EE3
const TASK_ODD_ENABLE := 0x7E0B19
const FRAME_COUNTER := 0x7E0100
const TASK_FRAME_TABLE := 0x90D640

const FADE_CURRENT := 0x7E0F52
const FADE_START := 0x7E0F54
const FADE_TARGET := 0x7E0F56
const FADE_POSITION := 0x7E0F58
const FADE_RATE := 0x7E0F5A
const BLEND_TIME := 0x0012
const BLEND_START := 0x0016
const BLEND_TARGET := 0x0018
const BLEND_BLUE_START := 0x001A
const BLEND_BLUE_TARGET := 0x001B
const BLEND_RED := 0x001C
const BLEND_GREEN := 0x001D
const MULTIPLIER_INPUT := 0x8E4202
const MULTIPLIER_FACTOR := 0x8E4203
const MULTIPLIER_PRODUCT := 0x8E4216


func build_task_list() -> void:
	for slot in TASK_SLOTS:
		var program := rd16(0x7E0000 + TASK_PROGRAM + slot)
		if program != 0:
			var advance := rd16(0x7E0000 + TASK_DELAY + slot) == 0
			while true:
				if advance:
					program = (rd16(0x7E0000 + TASK_PROGRAM + slot) + 4) & 0xFFFF
					put16(0x7E0000 + TASK_PROGRAM + slot, program)
					put16(0x7E0000 + TASK_DELAY + slot, rom16(0x900002 + program))
				advance = _run_task_handler(rom16(0x900000 + program), slot)
				if not errors.is_empty():
					return
				put16(0x7E0000 + TASK_DELAY + slot, (rd16(0x7E0000 + TASK_DELAY + slot) - 1) & 0xFFFF)
				if not advance:
					break
	_advance_fade()


func _run_task_handler(handler: int, slot: int) -> bool:
	match handler:
		0xD6B0:
			return false
		0xD6B2:
			fade_to_slot_colour(slot)
			return true
		0xD6E7:
			fade_to_black()
			return true
		0xD6F5:
			fade_to_white()
			return true
		0xD706:
			put16(FADE_RATE, 0xFFF0)
			return true
		0xD70E:
			step_sprite_task(slot, true)
			return false
		0xD71C:
			step_sprite_task(slot, false)
			return false
		0xD74F:
			draw_task(slot)
			return false
		0xD755:
			return step_held_task(slot)
		0xD766:
			stop_task(slot)
			return false
		_:
			stop_arm(0x90D820, 0x900000 | handler)
			return false


func stop_task(slot: int) -> void:
	put16(0x7E0000 + TASK_PROGRAM + slot, 0)


## 90:D872..D876: the fade colour's CGRAM row (one colour, two bytes) through the entity system's uploader 80:85FA,
## on the task driver's data bank (the pass's $8E: 8E:E3F1 PHK / PLB; every recorded call ran on it).
const FADE_COLOUR_BYTES := 2
const TASK_DATA_BANK := 0x8E
func _enqueue_fade_colour() -> void:
	upload_cgram_from_dp(FADE_COLOUR_BYTES, TASK_DATA_BANK)


func fade_to_slot_colour(slot: int) -> void:
	var colour := rd16(0x7E0000 + TASK_COLOUR + slot)
	if colour != rd16(FADE_START):
		put16(FADE_START, colour)
		for other in TASK_SLOTS:
			if rd16(0x7E0000 + TASK_COLOUR + other) != rd16(FADE_START):
				put16(0x7E0000 + TASK_PROGRAM + other, 0)
	put16(FADE_TARGET, rd16(FADE_START))
	put16(FADE_POSITION, 1)
	put16(FADE_RATE, 0xFFFF)


func fade_to_black() -> void:
	put16(FADE_TARGET, 0)
	put16(FADE_POSITION, 0)
	put16(FADE_RATE, 8)


func fade_to_white() -> void:
	put16(FADE_TARGET, 0x7FFF)
	put16(FADE_POSITION, 0)
	put16(FADE_RATE, 0x10)


func step_sprite_task(slot: int, odd_step: bool) -> void:
	if odd_step and not (rd8(TASK_ODD_ENABLE) & 1):
		wr8(0x7E0000 + TASK_SPACING + slot, (rd8(0x7E0000 + TASK_SPACING + slot) + 1) & 0xFF)
	var count := rd8(0x7E0000 + TASK_COUNT + slot)
	var piece_count := 256 if count == 0 else count
	for piece in piece_count:
		var cell := 0x7E0000 + slot + piece
		var fall := (rd8(cell + TASK_PIECE_FALL) - 1) & 0xFF
		wr8(cell + TASK_PIECE_FALL, fall)
		var x := (fall + rd8(cell + TASK_PIECE_X)) & 0xFF
		wr8(cell + TASK_PIECE_X, x)
		if x == 0:
			var next_fall := (0xF9 - fall) & 0xFF
			if next_fall == 0 or next_fall & 0x80:
				next_fall = 1
			wr8(cell + TASK_PIECE_FALL, next_fall)
	draw_task(slot)


func step_held_task(slot: int) -> bool:
	if not (rd16(FRAME_COUNTER) & 1):
		var counter := (rd16(0x7E0000 + TASK_SPACING + slot) - 1) & 0xFFFF
		put16(0x7E0000 + TASK_SPACING + slot, counter)
		if counter & 0x8000:
			put16(0x7E0000 + TASK_PROGRAM + slot, 0)
			return false
	draw_task(slot)
	return false


func draw_task(slot: int) -> void:
	put16(FRAME_POINTER + 2, 0x00CD)
	var count := rd8(0x7E0000 + TASK_COUNT + slot)
	var piece_count := 256 if count == 0 else count
	io8(MULTIPLIER_INPUT, (count - 1) & 0xFF)
	io8(MULTIPLIER_FACTOR, rd8(0x7E0000 + TASK_SPACING + slot))
	var anchor := rd16(0x7E0000 + TASK_ANCHOR + slot)
	var span := rd16(MULTIPLIER_PRODUCT) >> 1
	put16(SCREEN_X, (rd16(0x7E001A + anchor) - span - rd16(CAMERA_X)) & 0xFFFF)
	var anchor_y := rd16(0x7E001C + anchor)
	put16(ATTRIBUTE_BASE, 0x0036)
	for piece in piece_count:
		var cell := 0x7E0000 + slot + piece
		var piece_x := rd16(cell + TASK_PIECE_X) & 0xFF
		put16(SCREEN_Y, (anchor_y - (piece_x >> 2) - rd16(CAMERA_Y) + 15) & 0xFFFF)
		var frame_id := rd16(cell + TASK_FRAME) & 0xFF
		put16(FRAME_POINTER, rom16(TASK_FRAME_TABLE + 2 * frame_id))
		emit_single_frame()
		if not errors.is_empty():
			return
		if piece + 1 < piece_count:
			put16(SCREEN_X, (rd16(SCREEN_X) + rd8(0x7E0000 + TASK_SPACING + slot)) & 0xFFFF)


func _advance_fade() -> void:
	var old_position := rd16(FADE_POSITION)
	var position := (old_position + rd16(FADE_RATE)) & 0xFFFF
	if below(position, 0):
		position = 0
	if not below(position, 0x0100):
		position = 0x0100
	if position == old_position:
		return
	put16(FADE_POSITION, position)
	put16(BLEND_TIME, position)
	put16(BLEND_START, rd16(FADE_START))
	put16(BLEND_TARGET, rd16(FADE_TARGET))
	var colour := colour_blend()
	if colour == rd16(FADE_CURRENT):
		return
	put16(FADE_CURRENT, colour)
	put16(FRAME_POINTER, 0x0F52)
	put16(FRAME_POINTER + 1, 0x000F)
	put16(0x002E, 0x00BE)
	_enqueue_fade_colour()


func colour_blend() -> int:
	var time := rd16(BLEND_TIME)
	if not (time & 0x00FF):
		return rd16(BLEND_START) if time == 0 else rd16(BLEND_TARGET)
	io16(MULTIPLIER_INPUT, time)
	put16(BLEND_BLUE_START, (rd16(BLEND_START) & 0x03E0) >> 2)
	wr8(BLEND_BLUE_TARGET, ((rd16(BLEND_TARGET) & 0x03E0) >> 2) & 0xFF)
	var red_start := rd8(BLEND_START) & 0x1F
	wr8(BLEND_RED, red_start)
	var red_target := rd8(BLEND_TARGET) & 0x1F
	var red := _blend_byte(red_start, red_target, 0)
	wr8(BLEND_RED, red)
	var green_start := rd8(BLEND_START + 1) & 0x7C
	wr8(BLEND_GREEN, green_start)
	var green_target := rd8(BLEND_TARGET + 1) & 0x7C
	var green := _blend_byte(green_start, green_target, 0x03) & 0x7C
	wr8(BLEND_GREEN, green)
	var blue_start := rd8(BLEND_BLUE_START)
	var blue_target := rd8(BLEND_BLUE_TARGET)
	var blue := _blend_byte(blue_start, blue_target, 0x07) & 0xF8
	return (blue << 2) | rd16(BLEND_RED)


func _blend_byte(start: int, target: int, negative_bias: int) -> int:
	var difference := (target - start) & 0xFF
	if target >= start:
		io8(MULTIPLIER_FACTOR, difference)
		return (start + rd8(MULTIPLIER_PRODUCT + 1)) & 0xFF
	io8(MULTIPLIER_FACTOR, (difference - 1) & 0xFF ^ 0xFF)
	return ((start | negative_bias) - rd8(MULTIPLIER_PRODUCT + 1)) & 0xFF


## The task program's idle step (its code was CLC/RTS: it advances nothing).
func show_task_wait() -> void:
	pass


## The task program's back step: the blend runs toward the target at maximum rate.
func show_task_fade_back() -> void:
	put16(FADE_RATE, 0xFFF0)
