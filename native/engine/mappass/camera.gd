## camera.gd — target selection, dead-zone following, zone clamping, subpixel movement, and the shown scroll origin.
## Sums wrap at 16 bits. A below test means the top bit of the 16-bit difference, with overflow ignored.
extends "res://engine/mappass/stream.gd"

const TARGET_X := 0x7E00BF
const TARGET_Y := 0x7E00C1
const CAMERA_SHAKE_X := 0x7E00C5
const CAMERA_SHAKE_Y := 0x7E00C7
const SHOWN_X := 0x7E0059
const SHOWN_Y := 0x7E005B
const PREV_X := 0x7E0012
const PREV_Y := 0x7E0014
const SPEED_WHOLE := 0x7E0016
const FOLLOW_BOY := 0x7E0F44
const FOLLOW_DOG := 0x7E143C
const ENTITY_X := 0x1A
const ENTITY_Y := 0x1C
const SCENE_FLAGS := 0x7E0F86
const FLOOR_LINE := 0x7E0617
const PIN_X := 0x7E242B
const PIN_Y := 0x7E242D
const SPEED := 0x7E242F
const SPEED_FRACTION := 0x7E0F3A
const BOX_LEFT := 0x7E23E9
const BOX_TOP := 0x7E23EB
const BOX_RIGHT := 0x7E23ED
const BOX_BOTTOM := 0x7E23EF
const MAP_MAX_X := 0x7E08F6
const MAP_MAX_Y := 0x7E08F8
const VIEW_LEFT := 0x7E2401
const VIEW_RIGHT := 0x7E2403
const VIEW_TOP := 0x7E2405
const VIEW_BOTTOM := 0x7E2407
const DEAD_LEFT := 0x7E240F
const DEAD_WIDTH := 0x7E2411
const DEAD_TOP := 0x7E2413
const DEAD_HEIGHT := 0x7E2415
const VIEW_W := 0x0100
const VIEW_H := 0x00E0


static func _w(value: int) -> int:
	return value & 0xFFFF


static func _below(value: int, limit: int) -> bool:
	return ((value - limit) & 0x8000) != 0


func _put(cell: int, value: int) -> void:
	put16(cell, value)


func camera_step() -> void:
	var prev_x := rd16(TARGET_X)
	var prev_y := rd16(TARGET_Y)
	_put(PREV_X, prev_x)
	_put(PREV_Y, prev_y)
	var pin_x := rd16(PIN_X)
	if not _below(pin_x, 0):
		_put(TARGET_X, pin_x)
		_put(TARGET_Y, rd16(PIN_Y))
	else:
		for slot in [FOLLOW_BOY, FOLLOW_DOG]:
			var entity := rd16(slot)
			if entity != 0:
				follow(rd16(0x7E0000 + entity + ENTITY_X), rd16(0x7E0000 + entity + ENTITY_Y))
		if rd16(SCENE_FLAGS) & 0x4000:
			var limit := _w(rd16(FLOOR_LINE) - 0x60)
			if _below(limit, rd16(TARGET_Y)):
				_put(TARGET_Y, limit)
		_clamp_to_box(TARGET_X, BOX_LEFT, BOX_RIGHT, VIEW_W)
		_clamp_to_box(TARGET_Y, BOX_TOP, BOX_BOTTOM, VIEW_H)
	var speed := rd16(SPEED)
	var whole := speed >> 4
	var fraction := _w((speed & 0x000F) + rd16(SPEED_FRACTION))
	if fraction & 0xFFF0:
		whole = _w(whole + 1)
		fraction &= 0x000F
	_put(SPEED_WHOLE, whole)
	_put(SPEED_FRACTION, fraction)
	_approach(TARGET_X, prev_x, whole)
	_approach(TARGET_Y, prev_y, whole)
	_put(SHOWN_X, _shown(rd16(TARGET_X), rd16(CAMERA_SHAKE_X), rd16(MAP_MAX_X)))
	_put(SHOWN_Y, _shown(rd16(TARGET_Y), rd16(CAMERA_SHAKE_Y), rd16(MAP_MAX_Y)))
	var target_x := rd16(TARGET_X)
	var target_y := rd16(TARGET_Y)
	_put(VIEW_LEFT, target_x)
	_put(VIEW_RIGHT, _w(target_x + VIEW_W))
	_put(VIEW_TOP, target_y)
	_put(VIEW_BOTTOM, _w(target_y + VIEW_H))


## Keep the target inside [low, high - view_size]. The far edge is read only when the near side holds.
func _clamp_to_box(cell: int, low_cell: int, high_cell: int, view_size: int) -> void:
	var target := rd16(cell)
	var low := rd16(low_cell)
	if _below(target, low):
		_put(cell, low)
		return
	var high := rd16(high_cell)
	if not _below(_w(target + view_size), high):
		_put(cell, _w(high - view_size))


## Move from last frame's target toward the new target by at most the whole-pixel speed.
func _approach(cell: int, previous: int, step: int) -> void:
	var delta := _w(rd16(cell) - previous)
	if delta == 0:
		return
	if not _below(delta, 0):
		if not _below(_w(delta - 1), step):
			_put(cell, _w(previous + step))
	elif not _below(delta ^ 0xFFFF, step):
		_put(cell, _w(previous - step))


static func _shown(target: int, shake: int, maximum: int) -> int:
	var value := _w(target + shake)
	if _below(value, 0):
		value = 0
	if not _below(value, maximum):
		value = maximum
	return value


func follow(x: int, y: int) -> void:
	var target_x := _follow_axis(x, TARGET_X, DEAD_LEFT, DEAD_WIDTH, 0xFF00)
	if target_x >= 0:
		_put(TARGET_X, target_x)
	var target_y := _follow_axis(y, TARGET_Y, DEAD_TOP, DEAD_HEIGHT, 0xFF20)
	if target_y >= 0:
		_put(TARGET_Y, target_y)


## Pull one axis so the followed point stays in its dead zone. The far-edge formula includes the original's two
## wrap increments; `back` is minus the view size. Return -1 when no target change is needed. Width is a lazy read.
func _follow_axis(position: int, target_cell: int, near_cell: int, width_cell: int, back: int) -> int:
	var target := rd16(target_cell)
	var near := rd16(near_cell)
	var low_edge := _w(position - near)
	if _below(low_edge, target):
		return low_edge
	var first_wrap := 1 if position < near else 0
	var sum := position + rd16(width_cell) + first_wrap
	var second_wrap := sum >> 16
	var high_edge := _w(sum + back + second_wrap)
	if not _below(high_edge, target):
		return high_edge
	return -1


