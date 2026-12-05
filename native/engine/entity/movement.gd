## movement.gd — entity movement, map collision, contact tests and position commit.
## The original map and entity layouts are named below; decisions are expressed over positions, tiles and slots.
extends "res://engine/entity/b597.gd"

const DP_MOVE_SPEED := 0x7E0002
const DP_MOVE_DIRECTION := 0x7E0004
const DP_COLUMN := 0x7E0012
const DP_CONTACT_SIZE := 0x7E0016
const DP_COMBINED_SIZE := 0x7E0018
const DP_STEP_X := 0x7E001A
const DP_STEP_Y := 0x7E001C
const DP_GRID_OFFSET := 0x7E0056
const DP_PROBE_X := 0x7E0046
const DP_PROBE_Y := 0x7E0048
const DP_WALK_CLASS := 0x7E0044
const DP_PATH_TRACK := 0x7E004E
const DP_TILE := 0x7E0050
const DP_SHAPE_Y := 0x7E0068
const DP_SHAPE_X := 0x7E0066
const MAP_HEIGHT := 0x7E08EF
const MAP_ROW_STRIDE := 0x7E0F48
const SHAPE_LEFT := 0x7E0F4A
const SHAPE_TOP := 0x7E0F4C
const SHAPE_RIGHT := 0x7E0F4E
const SHAPE_BOTTOM := 0x7E0F50
const TOUCH_ENABLE := 0x7E4F61
const GRID_WORDS := 0x7F0000
const GRID_TILES := 0x7F0004
const MULTIPLIER_PORT := 0x004202
const MULTIPLIER_RESULT := 0x004216
const MOVEMENT_TABLE := 0x8FAEC9
const SLIDE_TABLE := 0x8FAED9
const SHAPE_MIN_TABLE := 0x9097DA
const SHAPE_MAX_TABLE := 0x9097FA
const SHAPE_LOOKUP := 0x909E78
const SHAPE_DATA_BANK := 0x900000
const SLOT_CELL := 0x0062
const SLOT_TILE := 0x003C
const SLOT_GRID := 0x003A
const SLOT_TRACK_1 := 0x006A
const SLOT_TRACK_2 := 0x006C
const SLOT_TRACK_3 := 0x0098
const SLOT_TOUCH_FLAGS := 0x0016
const SLOT_MAX_SPEED := 0x0064
const BLOCKED_FLAG := 0x0002
const NO_MOVE_FLAG := 0x0001
const SLIDE_FLAG := 0x2000


func _probe(point_x: int, point_y: int) -> void:
	_put_word(DP_PROBE_X, point_x)
	_put_word(DP_PROBE_Y, point_y)


## Resolve one map pixel to its tile word, retaining the landed grid-offset scratch and multiplier stores.
func map_tile_at(pixel_x: int, pixel_y: int, grid_extra: int) -> int:
	var row := (pixel_y & 0x0FF0) >> 3
	var row_word := ((row & 0xFF) << 8) | ((row >> 8) & 0xFF) | rd16(MAP_WIDTH)
	_put_word(MULTIPLIER_PORT, row_word)
	var column := (pixel_x & 0x0FF0) >> 3
	## Masking the coordinate clears the bit the shifts would otherwise contribute, so the sum adds no extra.
	var index: int = _add16(column, rd16(MULTIPLIER_RESULT))[0]
	_put_word(DP_GRID_OFFSET, index)
	var grid_pointer := (rd8(DP_GRID_OFFSET + 2) << 16) | rd16(DP_GRID_OFFSET)
	var tile_pointer := rd16(grid_pointer)
	return rd16(GRID_TILES + tile_pointer)


## Store the walk class for an ordinary tile or merge the class of a layered tile.
func set_walk_class(tile: int) -> void:
	if tile & 0x2040:
		if tile & 0x0040:
			_put_word(DP_WALK_CLASS, rd16(DP_WALK_CLASS) & 0xFFBF)
		else:
			_put_word(DP_WALK_CLASS, (tile & 0x0030) | 0x0040)
	else:
		_put_word(DP_WALK_CLASS, tile & 0x0030)


## A tile is walkable when its class agrees with the entity's, including the layered-class update.
func tile_is_walkable(tile: int) -> bool:
	if tile & 0x2040:
		set_walk_class(tile)
		return true
	var walk_class := rd16(DP_WALK_CLASS)
	if (tile ^ walk_class) & 0x0040:
		_put_word(DP_WALK_CLASS, tile & 0x0030)
		return true
	return (tile ^ walk_class) & 0x0030 == 0


## Door and class rules reduce a tile to its shape index (zero open, fifteen solid).
func _class_shape(tile_or_class: int) -> int:
	var walk_class := rd16(DP_WALK_CLASS)
	if tile_or_class & 0x0040:
		if (tile_or_class ^ walk_class) & 0x0030:
			return 0
		return rd16(DP_TILE) & 0x000F
	var difference := _w16(tile_or_class - walk_class) & 0x0030
	if difference:
		if difference & 0x0020:
			if not difference & 0x0010:
				return 0x000F
			if not walk_class & 0x0040:
				return 0x000F
		else:
			var tile := rd16(DP_TILE)
			if tile & 0x2000:
				return rom16(SHAPE_LOOKUP + 2 * (tile & 0x000F))
			return 0x000F
	var tile := rd16(DP_TILE)
	if tile & 0x2000:
		return rom16(SHAPE_LOOKUP + 2 * (tile & 0x000F))
	return tile & 0x000F


func tile_shape_index() -> int:
	var tile := rd16(DP_TILE)
	if tile & 0x0100:
		var solid := false
		var door_class := tile ^ 0x0300
		if not door_class & 0x0F00:
			solid = rd16(DP_CURRENT_SLOT) < BOY_SLOT
		else:
			door_class ^= 0x0600
			if not door_class & 0x0F00:
				solid = rd16(DP_CURRENT_SLOT) == DOG_SLOT
			else:
				door_class ^= 0x0200
				if door_class & 0x0F00:
					return _class_shape(door_class)
				solid = rd16(DP_CURRENT_SLOT) >= BOY_SLOT
		if solid:
			return 0x000F
		tile = rd16(DP_TILE)
	return _class_shape(tile)


## port-116: 90:954A, the probe point inside the area's rectangle (the same bounds tile_shape_is_free tests first).
func point_in_shape_rect() -> bool:
	var point_y := rd16(DP_PROBE_Y)
	if _below16(point_y, rd16(SHAPE_TOP)) or not _below16(point_y, rd16(SHAPE_BOTTOM)):
		return false
	var point_x := rd16(DP_PROBE_X)
	if _below16(point_x, rd16(SHAPE_LEFT)) or not _below16(point_x, rd16(SHAPE_RIGHT)):
		return false
	return true


## Test the entity's leading edge against the current tile and its right neighbour, walking upward row by row.
func tile_shape_is_free(slot: int) -> bool:
	var point_y := rd16(DP_PROBE_Y)
	if _below16(point_y, rd16(SHAPE_TOP)) or not _below16(point_y, rd16(SHAPE_BOTTOM)):
		return false
	## The footprint probe is inset by three pixels, unlike the initial map-cell lookup.
	var row := (_w16(point_y - 3) >> 3) & 0x00FE
	var row_word := ((row & 0xFF) << 8) | ((row >> 8) & 0xFF) | rd16(MAP_WIDTH)
	_put_word(MULTIPLIER_PORT, row_word)
	var point_x := rd16(DP_PROBE_X)
	if _below16(point_x, rd16(SHAPE_LEFT)) or not _below16(point_x, rd16(SHAPE_RIGHT)):
		return false
	var column := _w16((point_x >> 3) - 1) & 0x00FE
	_put_word(DP_GRID_OFFSET, _add16(column, rd16(MULTIPLIER_RESULT))[0])
	_put_word(DP_SHAPE_Y, _w16((_w16(point_y - 3) & 0x000F) + 6))
	_put_word(DP_SHAPE_X, _w16((_w16(point_x - 8) & 0x000F) + 0x0010))
	while true:
		var grid_pointer := (rd8(DP_GRID_OFFSET + 2) << 16) | rd16(DP_GRID_OFFSET)
		_put_word(DP_TILE, rd16(GRID_TILES + rd16(grid_pointer)))
		var shape := tile_shape_index()
		var inspect_current := true
		if shape != 0:
			var near_edge := _add16(rd16(DP_SHAPE_Y), rom16(SHAPE_MIN_TABLE + 2 * shape))
			## The shape edge is also a bank-$90 lookup offset; its low byte is the leading extent.
			var leading := rd16(SHAPE_DATA_BANK + near_edge[0]) & 0x00FF
			if not _below16(leading, rd16(DP_SHAPE_X)):
				inspect_current = false
			else:
				var far_edge := _add16(rd16(DP_SHAPE_Y), rom16(SHAPE_MAX_TABLE + 2 * shape))
				leading = rd16(SHAPE_DATA_BANK + far_edge[0]) & 0x00FF
				if not _below16(leading, rd16(DP_SHAPE_X)):
					return false
		if inspect_current:
			## Indexed indirection advances the full 24-bit grid pointer by one word.
			var right_pointer := (grid_pointer + 2) & 0xFFFFFF
			_put_word(DP_TILE, rd16(GRID_TILES + rd16(right_pointer)))
			shape = tile_shape_index()
			if shape != 0:
				var near_right := _add16(rd16(DP_SHAPE_Y), rom16(SHAPE_MIN_TABLE + 2 * shape))
				var leading_right: int = _add16(rd16(SHAPE_DATA_BANK + near_right[0]) & 0x00FF, 0x0010, near_right[1])[0]
				if _below16(leading_right, rd16(DP_SHAPE_X)):
					var far_right := _add16(rd16(DP_SHAPE_Y), rom16(SHAPE_MAX_TABLE + 2 * shape))
					leading_right = _add16(rd16(SHAPE_DATA_BANK + far_right[0]) & 0x00FF, 0x0010, far_right[1])[0]
					if not _below16(leading_right, rd16(DP_SHAPE_X)):
						return false
		var next_y := _w16(rd16(DP_SHAPE_Y) - 0x0010)
		if next_y & 0x8000:
			return true
		_put_word(DP_SHAPE_Y, next_y)
		_put_word(DP_GRID_OFFSET, _add16(rd16(DP_GRID_OFFSET), rd16(MAP_ROW_STRIDE))[0])
	return false


## A contact runs the touch effect 8F:B4DD (tail_c/touch_effect.gd, its halves 8F:B4E5 and 8F:B543) over this
## memory; a contact of two entities without the contact bits changes nothing there. The routine's file extends
## this chain, so it is loaded at run time.
func touch_between(moving: int, other: int) -> void:
	if not (_entity(moving, SLOT_TOUCH_FLAGS) & 0xC000) and not (_entity(other, SLOT_TOUCH_FLAGS) & 0xC000):
		return
	var effect = load("res://engine/tail_c/touch_effect.gd").new()
	effect.adopt(self)
	effect.touch_effect(moving, other)
	adopt(effect)


## Return false on contact. The already-overlapping case is free and does not emit a second contact.
func entity_is_clear(moving: int, other: int, moving_size: int, moving_z: int, point_x: int, point_y: int) -> bool:
	var other_size := rd16(TYPE_SIZE + _entity(other, SLOT_TYPE))
	if other_size == 0:
		return true
	var combined: int = _add16(other_size, moving_size)[0]
	_put_word(DP_COMBINED_SIZE, combined)
	var vertical := _w16(_distance16(_entity(other, SLOT_Y), point_y) * 2)
	if _at_least16(vertical, combined):
		return true
	var horizontal := _distance16(_entity(other, SLOT_X), point_x)
	if _at_least16(horizontal, combined):
		return true
	if _at_least16(_distance16(_entity(other, SLOT_Z), moving_z), 0x0230):
		return true
	var other_class := _entity(other, SLOT_WALK_CLASS)
	if not other_class & 0x0040:
		var class_difference := other_class ^ rd16(DP_WALK_CLASS)
		if class_difference != 0 and not class_difference & 0x0040:
			return true
	var current_vertical := _w16(_distance16(_entity(other, SLOT_Y), _entity(moving, SLOT_Y)) * 2)
	if not _at_least16(current_vertical, combined):
		var current_horizontal := _distance16(_entity(other, SLOT_X), _entity(moving, SLOT_X))
		if not _at_least16(current_horizontal, combined):
			return true
	touch_between(moving, other)
	return false


## Test the special player slots or every active slot, in the original order.
func other_entities_are_clear(moving: int) -> bool:
	var moving_size := rd16(TYPE_SIZE + _entity(moving, SLOT_TYPE))
	if moving_size == 0:
		return true
	_put_word(DP_CONTACT_SIZE, moving_size)
	var moving_z := _entity(moving, SLOT_Z)
	var point_x := rd16(DP_PROBE_X)
	var point_y := rd16(DP_PROBE_Y)
	if moving < BOY_SLOT:
		if rd16(TOUCH_ENABLE) != 0 and not entity_is_clear(moving, DOG_SLOT, moving_size, moving_z, point_x, point_y):
			return false
		return entity_is_clear(moving, BOY_SLOT, moving_size, moving_z, point_x, point_y)
	var other := rd16(ACTIVE_LIST)
	while other != 0:
		## Player slots terminate the pooled-entity contact walk without being tested again.
		if other < BOY_SLOT and not entity_is_clear(moving, other, moving_size, moving_z, point_x, point_y):
			return false
		other = _entity(other, SLOT_NEXT)
	return true


## Full collision probe at dp $46/$48 for one entity.
func collision_is_free(slot: int, grid_extra: int) -> bool:
	_put_word(DP_WALK_CLASS, _entity(slot, SLOT_WALK_CLASS))
	var flags := _entity(slot, SLOT_FLAGS_10)
	if flags & 0x0800:
		set_walk_class(map_tile_at(rd16(DP_PROBE_X), rd16(DP_PROBE_Y), grid_extra))
		return true
	if flags & 0x0480:
		# port-116: 8F:AF0B. Class $0400: inside the area's rectangle (90:954A) the class comes from the cell as in the
		# $0800 arm (8F:AF18); class $0080 alone: the cell's walkability and the shape test, no contact walk (8F:AF28)
		if flags & 0x0400:
			if not point_in_shape_rect():
				return false
			set_walk_class(map_tile_at(rd16(DP_PROBE_X), rd16(DP_PROBE_Y), grid_extra))
			return true
		var cell_tile := map_tile_at(rd16(DP_PROBE_X), rd16(DP_PROBE_Y), grid_extra)
		return tile_is_walkable(cell_tile) and tile_shape_is_free(slot)
	var tile := map_tile_at(rd16(DP_PROBE_X), rd16(DP_PROBE_Y), grid_extra)
	return tile_is_walkable(tile) and tile_shape_is_free(slot) and other_entities_are_clear(slot)


## Follow each enabled path track through RE-LOOP's legacy entry point after committing a position.
func set_entity_position(slot: int) -> void:
	_set_entity(slot, SLOT_WALK_CLASS, rd16(DP_WALK_CLASS))
	var point_x := rd16(DP_PROBE_X)
	_set_entity(slot, SLOT_X, point_x)
	var column := (point_x >> 4) & 0x00FF
	_put_word(DP_COLUMN, column)
	var point_y := rd16(DP_PROBE_Y)
	_set_entity(slot, SLOT_Y, point_y)
	var row := (point_y << 4) & 0xFF00
	var cell := row | column
	_set_entity(slot, SLOT_CELL, cell)
	# 8F:C2A6 / 8F:C2A4 (port-106): a point outside the grid (column, else row) keeps its cell word and leaves the
	# grid offset and the tile as they were
	if not _at_least16(column, rd16(MAP_WIDTH)) and not _at_least16(row, rd16(MAP_HEIGHT)):
		_put_word(MULTIPLIER_PORT, (cell & 0xFF00) | rd16(MAP_WIDTH))
		var grid_offset := _w16(_add16(column, rd16(MULTIPLIER_RESULT))[0] * 2)
		_set_entity(slot, SLOT_GRID, grid_offset)
		var tile_pointer := rd16(GRID_WORDS + grid_offset)
		_set_entity(slot, SLOT_TILE, rd16(GRID_TILES + tile_pointer))
	for field in [SLOT_TRACK_1, SLOT_TRACK_2]:
		var track := _entity(slot, field)
		if not track & 0x8000:
			_put_word(DP_PATH_TRACK, track)
			call("follow_path")
			slot = rd16(DP_CURRENT_SLOT)
	if _at_least16(slot, BOY_SLOT):
		var track := _entity(slot, SLOT_TRACK_3)
		if not track & 0x8000:
			_put_word(DP_PATH_TRACK, track)
			call("follow_path")


func finish_blocked(slot: int) -> void:
	_or_entity(slot, SLOT_FLAGS_12, BLOCKED_FLAG)
	set_entity_position(slot)


func finish_no_move(slot: int) -> void:
	_or_entity(slot, SLOT_FLAGS_12, NO_MOVE_FLAG)


## The two corner-slide forms choose a two-pixel y step with or against the x step.
func corner_slide(slot: int, with_x: bool) -> bool:
	if (_entity(slot, SLOT_X) ^ _entity(slot, SLOT_Y)) & 0x0004 == 0:
		return false
	var step_x := rd16(DP_STEP_X)
	if step_x == 0:
		return false
	var positive := not step_x & 0x8000
	var step_y := 2 if positive == with_x else -2
	_put_word(DP_STEP_Y, step_y)
	var slide_y := _add16(_entity(slot, SLOT_Y), rd16(DP_STEP_Y))
	_probe(_entity(slot, SLOT_X), slide_y[0])
	if collision_is_free(slot, slide_y[1]):
		set_entity_position(slot)
		return true
	var slide_x := _add16(_entity(slot, SLOT_X), rd16(DP_STEP_X))
	_probe(slide_x[0], _entity(slot, SLOT_Y))
	if collision_is_free(slot, slide_x[1]):
		set_entity_position(slot)
		return true
	finish_no_move(slot)
	return true


## The fallback folds the step's bytes before choosing its direction. This retains even unusual out-of-range steps.
static func _sign_position(position: int, step: int) -> Array:
	var folded := step | ((step & 0xFF) << 8) | (step >> 8)
	var before_step := _w16(folded - 1)
	return _add16(position, before_step if before_step & 0x8000 else 0, 1)


## A blocked diagonal or orthogonal move falls back to one pixel in each step's sign.
func sign_step(slot: int) -> void:
	var next_x := _sign_position(_entity(slot, SLOT_X), rd16(DP_STEP_X))
	var next_y := _sign_position(_entity(slot, SLOT_Y), rd16(DP_STEP_Y))
	_probe(next_x[0], next_y[0])
	if collision_is_free(slot, next_y[1]):
		finish_blocked(slot)
	else:
		finish_no_move(slot)


## Try the full step, the axis fallbacks and finally the one-pixel sign step.
func try_movement_step(slot: int) -> void:
	var step_x := rd16(DP_STEP_X)
	var step_y := rd16(DP_STEP_Y)
	if (step_x | step_y) == 0 and rd16(DP_MOVE_SPEED) != 0:
		finish_no_move(slot)
		return
	var old_x := _entity(slot, SLOT_X)
	var old_y := _entity(slot, SLOT_Y)
	var full_x := _add16(old_x, step_x)
	var full_y := _add16(old_y, step_y)
	_probe(full_x[0], full_y[0])
	if collision_is_free(slot, full_y[1]):
		set_entity_position(slot)
		return
	if _entity(slot, SLOT_FLAGS_16) & 0x0001 or _entity(slot, SLOT_FLAGS_12) & 0x0004:
		finish_no_move(slot)
		return
	if step_x == 0:
		var side_x := _add16(_entity(slot, SLOT_X), step_y)
		_probe(side_x[0], full_y[0])
		if collision_is_free(slot, side_x[1]):
			finish_blocked(slot)
			return
		_probe(_w16(old_x - step_y), full_y[0])
		if collision_is_free(slot, 1 if old_x >= step_y else 0):
			finish_blocked(slot)
			return
		sign_step(slot)
		return
	if step_y == 0:
		_probe(full_x[0], _w16(old_y - step_x))
		if collision_is_free(slot, 1 if old_y >= step_x else 0):
			finish_blocked(slot)
			return
		var side_y := _add16(_entity(slot, SLOT_Y), step_x)
		_probe(full_x[0], side_y[0])
		if collision_is_free(slot, side_y[1]):
			finish_blocked(slot)
			return
		sign_step(slot)
		return
	_probe(full_x[0], old_y)
	if collision_is_free(slot, full_y[1]):
		finish_blocked(slot)
		return
	var axis_y := _add16(old_y, step_y)
	_probe(old_x, axis_y[0])
	if collision_is_free(slot, axis_y[1]):
		finish_blocked(slot)
		return
	sign_step(slot)


## Convert the direction table entry into signed pixel steps, apply a tile nudge or slide, then probe the move.
func move_entity(slot: int) -> void:
	var speed := rd16(DP_MOVE_SPEED)
	var speed_limit := _entity(slot, SLOT_MAX_SPEED)
	if _at_least16(speed, speed_limit):
		speed = speed_limit
	_put_word(DP_MOVE_SPEED, speed)
	var direction := rd16(DP_MOVE_DIRECTION)
	mode = direction >> 1
	var movement := rom16(MOVEMENT_TABLE + direction)
	var step_x := 0
	var step_y := 0
	match movement:
		0xAD15:
			step_x = _w16(-speed); step_y = _w16(-speed)
		0xAD19:
			step_x = speed; step_y = speed
		0xAD1F:
			step_x = speed; step_y = _w16(-speed)
		0xAD29:
			step_x = _w16(-speed); step_y = speed
		0xAD33:
			step_y = _w16(-speed)
		0xAD37:
			step_y = speed
		0xAD3D:
			step_x = _w16(-speed)
		0xAD41:
			step_x = speed
		_:
			stop("8F:AD02 mode target %04X not transcribed" % movement)
			return
	_put_word(DP_STEP_X, step_x)
	_put_word(DP_STEP_Y, step_y)
	if not _entity(slot, SLOT_FLAGS_12) & 0x0004 and _entity(slot, SLOT_TILE) & SLIDE_FLAG:
		var slide := rom16(SLIDE_TABLE + 2 * (_entity(slot, SLOT_TILE) & 0x000F))
		match slide:
			0xAD82:
				if corner_slide(slot, true):
					return
			0xAD63:
				if corner_slide(slot, false):
					return
			0xADF7:
				pass
			0xADC7:
				_put_word(DP_STEP_Y, _w16(rd16(DP_STEP_Y) - 2))
			0xADCD:
				_put_word(DP_STEP_X, _w16(rd16(DP_STEP_X) + 1))
				_put_word(DP_STEP_Y, _w16(rd16(DP_STEP_Y) - 1))
			0xADD3:
				_put_word(DP_STEP_X, _w16(rd16(DP_STEP_X) + 2))
			0xADD9:
				_put_word(DP_STEP_X, _w16(rd16(DP_STEP_X) + 1))
				_put_word(DP_STEP_Y, _w16(rd16(DP_STEP_Y) + 1))
			0xADDF:
				_put_word(DP_STEP_Y, _w16(rd16(DP_STEP_Y) + 2))
			0xADE5:
				_put_word(DP_STEP_X, _w16(rd16(DP_STEP_X) - 1))
				_put_word(DP_STEP_Y, _w16(rd16(DP_STEP_Y) + 1))
			0xADEB:
				_put_word(DP_STEP_X, _w16(rd16(DP_STEP_X) - 2))
			0xADF1:
				_put_word(DP_STEP_X, _w16(rd16(DP_STEP_X) - 1))
				_put_word(DP_STEP_Y, _w16(rd16(DP_STEP_Y) - 1))
			_:
				stop("8F:AD02 slide target %04X not transcribed" % slide)
				return
	try_movement_step(slot)


