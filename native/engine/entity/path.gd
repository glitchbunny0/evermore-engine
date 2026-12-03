## path.gd — readable path following over the game's track and map-cell state.
## A track owns an ordered list of three-byte waypoints (column, row, walk class). The follower advances an entity
## along that list, validates newly entered cells against the decoded map grid, rebuilds turn records, and restarts
## a track whose entity has left its planned route. The original WRAM layout is retained behind named accessors.
extends "res://engine/entity/movement.gd"

const GRID_POINTERS := 0x7F0000
const TRACK_BASE := 0x3BC0
const TRACK_FREE := 0x3BC7
const TRACK_END := 0x3F
const TRACK_CURSOR := 0x41
const TRACK_GOAL := 0x39
const TRACK_BEST := 0x3C
const TRACK_TURN_PREVIOUS := 0x43
const TRACK_TURN_MIDDLE := 0x46
const TRACK_TURN_NEXT := 0x49
const TRACK_TURN_INCOMING := 0x4C
const TRACK_TURN_SIDE_COUNT := 0x4D
const TRACK_TURN_OUTGOING := 0x4E
const TRACK_TURN_STRAIGHT_COUNT := 0x4F
const TRACK_TURN_NEXT_DIRECTION := 0x50
const TRACK_FLAGS := 0x52
const TRACK_SLOT := 0x54
const TRACK_LINK := 0x58
const TRACK_LINK_MASK := 0x5A
const TRACK_LAST_X := 0x5C
const TRACK_LAST_Y := 0x5E
const WAYPOINTS := 0x3BC9
const WAYPOINT_SIZE := 3
const TRACK_FIRST_WAYPOINT := WAYPOINTS - TRACK_BASE   # the waypoint list's offset in a track record
const TRACK_LIST_LIMIT := 0x2D
## The track's state word (+$52): heading, goal and turn bits.
const TRACK_HEADING := 0x000E         # the direction the planner last headed in
const TRACK_GOAL_REACHED := 0x0010    # the route ends at the goal: the planner rests
const TRACK_ARRIVED := 0x0020         # set with the goal bit; each planner round clears it
const TRACK_DOUBLE_SIDE := 0x0040     # the turn's side count is compared doubled (the turn's side, rebuild_turns)
const TRACK_DOUBLE_NEXT := 0x0080     # the next run's count is compared doubled (the other side)
const TRACK_INACTIVE := 0x0200
const TRACK_TURN_PREFERENCE := 0x0C00 # which turn table the planner tries when stuck (0 = chosen by the RNG)
const TRACK_TURN_SECOND := 0x0400
const TRACK_TURN_FIRST := 0x0800
const TRACK_NEAR_GOAL := 0x1000       # one cell from the goal counts as reached
const TRACK_AT_GOAL := TRACK_GOAL_REACHED | TRACK_ARRIVED
const NO_VALUE := 0xFFFF              # no track / no turn / no best cell (the top bit marks "none")
const NONE_BIT := 0x8000
const ENTITY_FOLLOWING := 0x0800      # the entity's flags word: it follows a track
const DIRECTION_REVERSE := 0x08       # flipping this bit of a direction code turns it around
const DP_SLOT := 0x4C
const DP_TRACK := 0x4E
const CELL_POSITION := 0x66           # the cell under test: column, row, walk class (dp $66/$67/$68)
const CELL_COLUMN := 0x66
const CELL_ROW := 0x67
const CELL_ROW_CLASS := 0x67          # the row and class as one word
const GRID_LAST := 0xFF               # the last column / row a cell coordinate can hold
## The eight step directions as the game codes them: even codes clockwise from up (8F:AA02 makes them).
const DIR_UP := 0x00
const DIR_UP_RIGHT := 0x02
const DIR_RIGHT := 0x04
const DIR_DOWN_RIGHT := 0x06
const DIR_DOWN := 0x08
const DIR_DOWN_LEFT := 0x0A
const DIR_LEFT := 0x0C
const DIR_UP_LEFT := 0x0E
const DIRECTION_DELTAS := {
	DIR_UP: Vector2i(0, -1), DIR_UP_RIGHT: Vector2i(1, -1), DIR_RIGHT: Vector2i(1, 0), DIR_DOWN_RIGHT: Vector2i(1, 1),
	DIR_DOWN: Vector2i(0, 1), DIR_DOWN_LEFT: Vector2i(-1, 1), DIR_LEFT: Vector2i(-1, 0), DIR_UP_LEFT: Vector2i(-1, -1),
}
const CELL_CLASS := 0x68
const WALK_CLASS := 0x44
const GRID_ADDRESS := 0x56
const GRID_ROW_ADDRESS := 0x04
const TILE_CURRENT := 0x50
const TILE_NEXT_CLASS := 0x52
const TILE_CLASS_TEMP := 0x54
const TILE_BACKUP := 0x06
const STEP_SCRATCH := 0x02
const STEP_DIRECTION := 0x08
const TURN_DELTA := 0x12              # scratch: the turn's direction change (rebuild_turns)
const ENTITY_FLAGS := 0x14
const ENTITY_CLASS := 0x17
const ENTITY_TILE_CLASS := 0x18
const ENTITY_X := 0x1A
const ENTITY_Y := 0x1C
const ENTITY_GRID_CELL := 0x62
const ENTITY_TRACK := 0x6C
const ENTITY_LINK_FLAGS := 0x09
const ZONE_WIDTH := 0x08EE
const GRID_ROW_STRIDE := 0x0F48
const RNG_STATE := 0x0133
const MULTIPLICAND := 0x004202
const TILE_EXIT_TABLE := 0x8FA3A9
const ORTHOGONAL_ENTRY_TABLE := 0x8FA3B9
const VERTICAL_ENTRY_TABLE := 0x8FA3C9
const DIAGONAL_HORIZONTAL_TABLE := 0x8FA3D9
const DIAGONAL_VERTICAL_TABLE := 0x8FA3E9
const DIAGONAL_CELL_TABLE := 0x8FA3F9


static func _path_word(v: int) -> int:
	return v & 0xFFFF


static func _path_signed_byte(v: int) -> int:
	return (v & 0x7F) - (v & 0x80)


func _path_put_word(cell: int, v: int) -> void:
	wr8(cell, v)
	wr8(cell + 1, v >> 8)


func _track_cell(track: int, offset: int) -> int:
	return WRAM + TRACK_BASE + track + offset


func _track_byte(track: int, offset: int) -> int:
	return rd8(_track_cell(track, offset))


func _track_word(track: int, offset: int) -> int:
	return rd16(_track_cell(track, offset))


func _put_track_byte(track: int, offset: int, v: int) -> void:
	wr8(_track_cell(track, offset), v)


func _put_track_word(track: int, offset: int, v: int) -> void:
	_path_put_word(_track_cell(track, offset), v)


func _entity_cell(slot: int, offset: int) -> int:
	return WRAM + slot + offset


func _waypoint_cell(position: int) -> int:
	return WRAM + WAYPOINTS + position


func _waypoint_word(position: int) -> int:
	return rd16(_waypoint_cell(position))


func _tile_at_grid_address(grid_address: int) -> int:
	var pointer := rd16(GRID_POINTERS + grid_address)
	return rd16(GRID_TILES + pointer)


func _initial_tile(grid_cell: int) -> int:
	# The indirect-long grid pointer names a word holding the tile's bank-$7F offset.
	var pointer := rd8(grid_cell) | (rd8(grid_cell + 1) << 8) | (rd8(grid_cell + 2) << 16)
	return rd16(GRID_TILES + rd16(pointer))


func _bump_word(cell: int, amount: int) -> void:
	_path_put_word(cell, _path_word(rd16(cell) + amount))


## The step from one cell to another as a direction word: the direction code in the low byte, the step count (the
## vertical distance, or the horizontal one on a row) in the high byte; zero = the same cell. Callers use the count to
## recognise a repeated cell and as the run length of a straight move.
static func direction_value(dx: int, dy: int) -> int:
	dx &= 0xFF
	dy &= 0xFF
	var length := 0
	var code := DIR_UP
	if dy & 0x80:
		length = (-_path_signed_byte(dy)) & 0xFF
		if dx & 0x80:
			code = DIR_UP_LEFT
		elif dx != 0:
			code = DIR_UP_RIGHT
	elif dy == 0:
		if dx & 0x80:
			length = (-_path_signed_byte(dx)) & 0xFF
			code = DIR_LEFT
		elif dx != 0:
			length = dx
			code = DIR_RIGHT
	else:
		length = dy
		if dx & 0x80:
			code = DIR_DOWN_LEFT
		elif dx == 0:
			code = DIR_DOWN
		else:
			code = DIR_DOWN_RIGHT
	return (length << 8) | code


## A direction word turned around (the step count kept).
static func _reversed(word: int) -> int:
	return word ^ DIRECTION_REVERSE


static func direction_between(dx: int, dy: int) -> int:
	return direction_value(dx, dy) & 0xFF


func follow_path() -> void:
	var track := rd16(DP_TRACK)
	var slot := rd16(DP_SLOT)
	var state := _track_word(track, TRACK_FLAGS)
	if state & TRACK_INACTIVE:
		if _track_word(track, TRACK_LAST_X) == rd16(_entity_cell(slot, ENTITY_X)):
			if _track_word(track, TRACK_LAST_Y) == rd16(_entity_cell(slot, ENTITY_Y)):
				finish_track(track, slot)
		return
	var current := rd16(_entity_cell(slot, ENTITY_GRID_CELL))
	_path_put_word(CELL_POSITION, current)
	var current_class := rd8(_entity_cell(slot, ENTITY_TILE_CLASS))
	wr8(CELL_CLASS, current_class)
	if current_class == _track_byte(track, TRACK_GOAL + 2):
		if current == _track_word(track, TRACK_GOAL):
			finish_track(track, slot)
			return
	if _path_word(track + WAYPOINT_SIZE) >= _track_word(track, TRACK_END):
		restart_track(track)
		return
	var first := _waypoint_word(track)
	if current == first:
		return
	var second := _waypoint_word(track + WAYPOINT_SIZE)
	if current == second:
		pop_waypoint(track, track)
		var cursor := _track_word(track, TRACK_CURSOR)
		if cursor != track:
			_put_track_word(track, TRACK_CURSOR, _path_word(cursor - WAYPOINT_SIZE))
		return
	var first_column := rd8(_waypoint_cell(track))
	var second_column := rd8(_waypoint_cell(track + WAYPOINT_SIZE))
	var proposed_column := first_column
	if first_column != second_column:
		proposed_column = _word_byte(first_column + (1 if first_column < second_column else -1))
	var first_row := rd8(_waypoint_cell(track) + 1)
	var second_row := rd8(_waypoint_cell(track + WAYPOINT_SIZE + 1))
	var proposed_row := first_row
	if first_row != second_row:
		proposed_row = _word_byte(first_row + (1 if first_row < second_row else -1))
	# The cell one step from the first waypoint toward the second: an entity standing there has moved on.
	var proposed := proposed_column | (proposed_row << 8)
	if proposed == current:
		_path_put_word(_waypoint_cell(track), proposed)
		_path_put_word(_waypoint_cell(track) + 1, rd16(CELL_ROW_CLASS))
		return
	var dy := _word_byte(first_row - ((current >> 8) & 0xFF))
	var dx := _word_byte(first_column - (current & 0xFF))
	if not try_step(direction_between(dx, dy)):
		restart_track(track)
		return
	track = rd16(DP_TRACK)
	if rd16(CELL_POSITION) != _waypoint_word(track):
		restart_track(track)
		return
	if rd16(CELL_ROW_CLASS) != rd16(_waypoint_cell(track) + 1):
		restart_track(track)
		return
	if _path_word(track + TRACK_LIST_LIMIT) < _track_word(track, TRACK_END):
		restart_track(track)
		return
	open_waypoint(track, track)
	track = rd16(DP_TRACK)
	slot = rd16(DP_SLOT)
	_put_track_word(track, TRACK_FIRST_WAYPOINT + 1, rd16(_entity_cell(slot, ENTITY_CLASS)))
	_put_track_word(track, TRACK_FIRST_WAYPOINT, rd16(_entity_cell(slot, ENTITY_GRID_CELL)))
	_put_track_word(track, TRACK_CURSOR, track)
	_put_track_word(track, TRACK_TURN_NEXT_DIRECTION, 0)
	rebuild_turns(track)


static func _word_byte(v: int) -> int:
	return v & 0xFF


func finish_track(track: int, slot: int) -> void:
	if track == rd16(_entity_cell(slot, ENTITY_TRACK)):
		var linked := rd16(_entity_cell(slot, ENTITY_TRACK))
		if not (linked & NONE_BIT):
			var mask := _track_word(track, TRACK_LINK_MASK)
			if mask != 0:
				var linked_record := _track_word(track, TRACK_LINK)
				set_link_bits(linked_record, mask)
			linked = rd16(_entity_cell(slot, ENTITY_TRACK))
			release_track(linked)
			_path_put_word(_entity_cell(slot, ENTITY_TRACK), NO_VALUE)
		_path_put_word(_entity_cell(slot, ENTITY_FLAGS), rd16(_entity_cell(slot, ENTITY_FLAGS)) & ~ENTITY_FOLLOWING & 0xFFFF)
		return
	_put_track_word(track, TRACK_END, _path_word(track + WAYPOINT_SIZE))
	_put_track_word(track, TRACK_TURN_NEXT_DIRECTION, NO_VALUE)
	_path_put_word(_waypoint_cell(track), rd16(CELL_POSITION))
	_path_put_word(_waypoint_cell(track) + 1, rd16(CELL_ROW_CLASS))


## 8C:D3D9: set bits in the flags word at +9 of a linked record (a track's link target).
func set_link_bits(record: int, bits: int) -> void:
	var cell := WRAM + record + ENTITY_LINK_FLAGS
	_path_put_word(cell, rd16(cell) | bits)


func release_track(track: int) -> void:
	_put_track_word(track, TRACK_SLOT, 0)
	_put_track_word(track, TRACK_FIRST_WAYPOINT, rd16(WRAM + TRACK_FREE))
	_path_put_word(WRAM + TRACK_FREE, track)


## 8F:98E8: restart the track at the entity's cell and test the goal; returns update_goal's overflow outcome.
func restart_track(track: int) -> bool:
	var slot := rd16(DP_SLOT)
	_put_track_word(track, TRACK_CURSOR, track)
	_put_track_word(track, TRACK_END, _path_word(track + WAYPOINT_SIZE))
	_put_track_word(track, TRACK_TURN_NEXT_DIRECTION, 0)
	_put_track_word(track, TRACK_FIRST_WAYPOINT + 1, rd16(_entity_cell(slot, ENTITY_CLASS)))
	_put_track_word(track, TRACK_FIRST_WAYPOINT, rd16(_entity_cell(slot, ENTITY_GRID_CELL)))
	_put_track_word(track, TRACK_BEST, NO_VALUE)
	_put_track_word(track, TRACK_FLAGS, _track_word(track, TRACK_FLAGS) & TRACK_NEAR_GOAL)
	return update_goal(track, false)


## "a - b overflows" as a signed byte difference (the 65816's SBC overflow on 8-bit values, the carry set before):
## the operands differ in sign and the result's sign differs from a's.
static func _difference_overflows(a: int, b: int) -> bool:
	var r := (a - b) & 0xFF
	return ((a ^ b) & (a ^ r) & 0x80) != 0


## 8F:A6D4, the goal test. Returns the signed-overflow outcome the game leaves behind (the pass loop keeps it, see
## loop.gd `update_entities`): the near-goal test's last byte difference, else the outcome handed in.
func update_goal(track: int, leaked_overflow: bool) -> bool:
	var end := _track_word(track, TRACK_END)
	var state := _track_word(track, TRACK_FLAGS)
	var reached := false
	if not (state & TRACK_NEAR_GOAL):
		if _waypoint_word(end - WAYPOINT_SIZE) == _track_word(track, TRACK_GOAL):
			if rd16(_waypoint_cell(end - WAYPOINT_SIZE) + 1) == _track_word(track, TRACK_GOAL + 1):
				reached = true
	else:
		var column := rd8(_waypoint_cell(end - WAYPOINT_SIZE))
		var goal_column := _track_byte(track, TRACK_GOAL)
		leaked_overflow = _difference_overflows(column, goal_column)
		if _word_byte(column - goal_column + 1) < 3:
			var row := rd8(_waypoint_cell(end - WAYPOINT_SIZE) + 1)
			var goal_row := _track_byte(track, TRACK_GOAL + 1)
			leaked_overflow = _difference_overflows(row, goal_row)
			reached = _word_byte(row - goal_row + 1) < 3
	var state_now := _track_word(track, TRACK_FLAGS)
	_put_track_word(track, TRACK_FLAGS, (state_now | TRACK_AT_GOAL) if reached else (state_now & ~TRACK_GOAL_REACHED & 0xFFFF))
	return leaked_overflow


func pop_waypoint(track: int, position: int) -> void:
	var new_end := _path_word(_track_word(track, TRACK_END) - WAYPOINT_SIZE)
	_put_track_word(track, TRACK_END, new_end)
	var length := _path_word(new_end - position)
	if length & NONE_BIT:
		return
	if length > TRACK_LIST_LIMIT:
		stop("path waypoint pop beyond the track")
		return
	var destination := _waypoint_cell(position)
	var source := destination + WAYPOINT_SIZE
	for i in range(length):
		wr8(destination + i, rd8(source + i))


func open_waypoint(track: int, position: int) -> void:
	var old_end := _track_word(track, TRACK_END)
	_put_track_word(track, TRACK_END, _path_word(old_end + WAYPOINT_SIZE))
	var length := _path_word(old_end - position)
	if length & NONE_BIT:
		return
	var source := _waypoint_cell(old_end) - 1
	var destination := source + WAYPOINT_SIZE
	for i in range(length):
		wr8(destination - i, rd8(source - i))


func rebuild_turns(track: int) -> void:
	while true:
		var cursor := _track_word(track, TRACK_CURSOR)
		if _path_word(track + WAYPOINT_SIZE) >= cursor:
			cursor = _path_word(track + 2 * WAYPOINT_SIZE)
			_put_track_word(track, TRACK_CURSOR, cursor)
		if cursor >= _track_word(track, TRACK_END):
			_put_track_word(track, TRACK_TURN_NEXT_DIRECTION, NO_VALUE)
			return
		var position := cursor
		var middle := _waypoint_word(position - 2 * WAYPOINT_SIZE)
		_put_track_word(track, TRACK_TURN_MIDDLE, middle)
		var previous := _waypoint_word(position - WAYPOINT_SIZE)
		var dx := _word_byte(middle - previous)
		var dy := _word_byte((middle >> 8) - (previous >> 8))
		var outgoing := direction_value(dx, dy)
		outgoing = _reversed(outgoing)
		_put_track_word(track, TRACK_TURN_OUTGOING, outgoing)
		_put_track_byte(track, TRACK_TURN_MIDDLE + 2, rd8(_waypoint_cell(position - 2 * WAYPOINT_SIZE) + 2))
		if (outgoing >> 8) == 0:
			position = _path_word(position - WAYPOINT_SIZE)
			_put_track_word(track, TRACK_CURSOR, position)
			pop_waypoint(track, position)
			continue
		if _path_word(track + 2 * WAYPOINT_SIZE) >= cursor:
			_put_track_word(track, TRACK_TURN_INCOMING, 0)
		else:
			var oldest := _waypoint_word(position - 3 * WAYPOINT_SIZE)
			_put_track_word(track, TRACK_TURN_PREVIOUS, oldest)
			var older := _waypoint_word(position - 2 * WAYPOINT_SIZE)
			var in_dx := _word_byte(oldest - older)
			var in_dy := _word_byte((oldest >> 8) - (older >> 8))
			var incoming := direction_value(in_dx, in_dy)
			incoming = _reversed(incoming)
			_put_track_word(track, TRACK_TURN_INCOMING, incoming)
			_put_track_byte(track, TRACK_TURN_PREVIOUS + 2, rd8(_waypoint_cell(position - 3 * WAYPOINT_SIZE) + 2))
			if (incoming >> 8) == 0:
				_put_track_word(track, TRACK_CURSOR, _path_word(position - WAYPOINT_SIZE))
				pop_waypoint(track, _path_word(position - 2 * WAYPOINT_SIZE))
				continue
		var following := _waypoint_word(position)
		_put_track_word(track, TRACK_TURN_NEXT, following)
		var next_dx := _word_byte(following - previous)
		var next_dy := _word_byte((following >> 8) - (previous >> 8))
		var next_direction := direction_value(next_dx, next_dy)
		next_direction = _reversed(next_direction)
		_put_track_word(track, TRACK_TURN_NEXT_DIRECTION, next_direction)
		_put_track_byte(track, TRACK_TURN_NEXT + 2, rd8(_waypoint_cell(position) + 2))
		if (next_direction >> 8) == 0:
			pop_waypoint(track, position)
			continue
		# The straight-run test includes the borrow left by the next cell's vertical subtraction.
		var vertical_borrow := 0 if (following >> 8) >= (previous >> 8) else 1
		var turn_metric := _word_byte((next_direction ^ 0x09) - (outgoing & 0xFF) - vertical_borrow)
		if turn_metric & 0x06 == 0:
			position = _path_word(position - WAYPOINT_SIZE)
			_put_track_word(track, TRACK_CURSOR, position)
			pop_waypoint(track, position)
			continue
		var turn_delta := turn_metric & 0x0E
		wr8(TURN_DELTA, turn_delta)
		var subtraction_carry := 1 if (next_direction ^ 0x09) >= ((outgoing & 0xFF) + vertical_borrow) else 0
		if (_word_byte(turn_delta + 2 + subtraction_carry) & 0x0A) == 0:
			_put_track_byte(track, TRACK_TURN_STRAIGHT_COUNT, 0)
		var side_test := (_word_byte((outgoing & 0xFF) - _track_byte(track, TRACK_TURN_INCOMING)) & 0x0E) ^ turn_delta
		var has_turn := false
		if side_test & 0x08:
			_put_track_byte(track, TRACK_TURN_SIDE_COUNT, 0)
			has_turn = _track_byte(track, TRACK_TURN_STRAIGHT_COUNT) != 0
		else:
			has_turn = (_track_byte(track, TRACK_TURN_SIDE_COUNT) | _track_byte(track, TRACK_TURN_STRAIGHT_COUNT)) != 0
		if not has_turn:
			_put_track_word(track, TRACK_CURSOR, _path_word(position + WAYPOINT_SIZE))
			continue
		var turn_side := (_track_byte(track, TRACK_TURN_INCOMING) ^ _track_byte(track, TRACK_TURN_NEXT_DIRECTION)) & _track_byte(track, TRACK_TURN_OUTGOING) & 0x02
		var state := _track_byte(track, TRACK_FLAGS)
		if turn_side:
			if turn_side & _track_byte(track, TRACK_TURN_INCOMING):
				state = (state | TRACK_DOUBLE_NEXT) & ~TRACK_DOUBLE_SIDE & 0xFF
			else:
				state = (state | TRACK_DOUBLE_SIDE) & ~TRACK_DOUBLE_NEXT & 0xFF
		else:
			state &= ~(TRACK_DOUBLE_SIDE | TRACK_DOUBLE_NEXT) & 0xFF
		_put_track_byte(track, TRACK_FLAGS, state)
		return


## One validated step (8F:9E74): refused at the grid's edge, else the step body for one step.
func try_step(direction: int) -> bool:
	return walk_steps(direction, 1) if step_stays_on_grid(direction) else false


## The grid-edge test of a step, per direction, reading the cell's coordinates in the game's order. The up-right test
## checks the top edge only (the game's test for that direction is the up test).
func step_stays_on_grid(direction: int) -> bool:
	match direction:
		DIR_UP, DIR_UP_RIGHT:
			return rd8(CELL_ROW) != 0
		DIR_RIGHT:
			return rd8(CELL_COLUMN) != GRID_LAST
		DIR_DOWN_RIGHT:
			return rd8(CELL_COLUMN) != GRID_LAST and rd8(CELL_ROW) != GRID_LAST
		DIR_DOWN:
			return rd8(CELL_ROW) != GRID_LAST
		DIR_DOWN_LEFT:
			return rd8(CELL_ROW) != GRID_LAST and rd8(CELL_COLUMN) != 0
		DIR_LEFT:
			return rd8(CELL_COLUMN) != 0
		DIR_UP_LEFT:
			return rd8(CELL_COLUMN) != 0 and rd8(CELL_ROW) != 0
	stop("path grid-edge direction not transcribed")
	return false


func walk_steps(direction: int, count: int) -> bool:
	if count == 0:
		return true
	var position := rd16(CELL_POSITION)
	var zone_width := rd16(ZONE_WIDTH)
	store(MULTIPLICAND, (position & 0xFF00) | zone_width, 2)
	position = rd16(CELL_POSITION)
	var grid_address := _path_word(((position & 0xFF) + rd16(MULTIPLIER_RESULT)) * 2)
	_path_put_word(GRID_ADDRESS, grid_address)
	_path_put_word(WALK_CLASS, rd16(CELL_CLASS) & 0xFF)
	var initial_tile := _initial_tile(GRID_ADDRESS)
	_path_put_word(TILE_CURRENT, initial_tile)
	_path_put_word(TILE_NEXT_CLASS, _tile_shape(initial_tile))
	for step_index in range(count):
		var stepped := -1
		match direction:
			DIR_UP:
				stepped = orthogonal_step(0x0083, VERTICAL_ENTRY_TABLE, -1, 0x0001, 0x0000, true, true)
			DIR_DOWN:
				stepped = orthogonal_step(0x0038, VERTICAL_ENTRY_TABLE, 1, 0x0010, 0x0004, true, false)
			DIR_RIGHT:
				stepped = orthogonal_step(0x000E, ORTHOGONAL_ENTRY_TABLE, 1, 0x0004, 0x0002, false, false)
			DIR_LEFT:
				stepped = orthogonal_step(0x00E0, ORTHOGONAL_ENTRY_TABLE, -1, 0x0040, 0x0006, false, true)
			DIR_DOWN_RIGHT:
				stepped = diagonal_step(0x0008, 1, 1, 0x0003)
			DIR_UP_LEFT:
				stepped = diagonal_step(0x0080, -1, -1, 0x0007)
			DIR_DOWN_LEFT:
				stepped = diagonal_step(0x0020, -1, 1, 0x0005)
			DIR_UP_RIGHT:
				stepped = diagonal_step(0x0002, 1, -1, 0x0001)
			_:
				stop("path step direction not transcribed")
		if stepped < 0:
			return false
		_path_put_word(STEP_DIRECTION, stepped)
		_path_put_word(TILE_NEXT_CLASS, rd16(TILE_CLASS_TEMP))
		_path_put_word(TILE_CURRENT, rd16(TILE_BACKUP))
		_classify_current_tile()
		wr8(CELL_CLASS, rd8(WALK_CLASS))
	return true


func orthogonal_step(mask: int, table: int, sign: int, required_bit: int, code: int, vertical: bool, negative: bool) -> int:
	var exit_bits := rom16(TILE_EXIT_TABLE + rd16(TILE_NEXT_CLASS)) & mask
	if exit_bits == 0:
		return -1
	_path_put_word(STEP_SCRATCH, exit_bits)
	var row_address := rd16(GRID_ADDRESS)
	if vertical:
		row_address = _path_word(row_address + sign * rd16(GRID_ROW_STRIDE))
		_path_put_word(GRID_ROW_ADDRESS, row_address)
	var neighbour_address := row_address if vertical else rd16(GRID_ADDRESS)
	var tile := _tile_at_grid_address(neighbour_address + (2 * sign if not vertical else 0))
	_path_put_word(TILE_CURRENT, tile)
	_path_put_word(TILE_BACKUP, tile)
	_path_put_word(TILE_CLASS_TEMP, _tile_shape(tile))
	var entry_bits := rom16(table + rd16(TILE_CLASS_TEMP)) & rd16(STEP_SCRATCH)
	if entry_bits == 0:
		return -1
	if entry_bits & required_bit:
		_move_to_neighbour(sign, vertical, row_address)
		return code
	return orthogonal_slide(entry_bits, vertical, negative, row_address)


func _move_to_neighbour(sign: int, vertical: bool, row_address: int) -> void:
	if vertical:
		_bump_word(CELL_POSITION + 1, sign)
		_path_put_word(GRID_ADDRESS, row_address)
	else:
		_path_put_word(GRID_ADDRESS, _path_word(rd16(GRID_ADDRESS) + 2 * sign))
		_bump_word(CELL_POSITION, sign)


func orthogonal_slide(entry_bits: int, vertical: bool, negative: bool, row_address: int) -> int:
	if vertical:
		var sides := [[0x80, 0x0002, -1, 0x0001], [0x0002, 0x0080, 1, 0x0007]] if negative else [[0x20, 0x0008, -1, 0x0003], [0x0008, 0x0020, 1, 0x0005]]
		for side in sides:
			if not (entry_bits & side[0]):
				continue
			var side_tile := _tile_at_grid_address(rd16(GRID_ADDRESS) + 2 * int(side[2]))
			_path_put_word(TILE_CURRENT, side_tile)
			var side_class := _tile_shape(side_tile)
			var side_exit := rom16(TILE_EXIT_TABLE + side_class) & int(side[1])
			if side_exit == 0:
				continue
			_path_put_word(STEP_SCRATCH, side_exit)
			var diagonal_tile := _tile_at_grid_address(rd16(GRID_ROW_ADDRESS) + 2 * int(side[2]))
			_path_put_word(TILE_CURRENT, diagonal_tile)
			var diagonal_class := _tile_shape(diagonal_tile)
			if not (rom16(VERTICAL_ENTRY_TABLE + diagonal_class) & rd16(STEP_SCRATCH)):
				continue
			_bump_word(CELL_POSITION + 1, -1 if negative else 1)
			_path_put_word(GRID_ADDRESS, row_address)
			return int(side[3])
		return -1
	var codes := [[0x0002, 0x0008], [0x0008, 0x0009]] if not negative else [[0x0080, 0x000B], [0x0020, 0x000A]]
	for side in codes:
		if entry_bits & side[0]:
			var sign := -1 if negative else 1
			_path_put_word(GRID_ADDRESS, _path_word(rd16(GRID_ADDRESS) + 2 * sign))
			_bump_word(CELL_POSITION, sign)
			return int(side[1])
	return -1


func diagonal_step(required_bit: int, horizontal: int, vertical: int, code: int) -> int:
	if not (rom16(TILE_EXIT_TABLE + rd16(TILE_NEXT_CLASS)) & required_bit):
		return -1
	var tile := _tile_at_grid_address(rd16(GRID_ADDRESS) + 2 * horizontal)
	_path_put_word(TILE_CURRENT, tile)
	if not (rom16(DIAGONAL_HORIZONTAL_TABLE + _tile_shape(tile)) & required_bit):
		return -1
	var row_address := _path_word(rd16(GRID_ADDRESS) + vertical * rd16(GRID_ROW_STRIDE))
	_path_put_word(GRID_ROW_ADDRESS, row_address)
	tile = _tile_at_grid_address(row_address)
	_path_put_word(TILE_CURRENT, tile)
	if not (rom16(DIAGONAL_VERTICAL_TABLE + _tile_shape(tile)) & required_bit):
		return -1
	tile = _tile_at_grid_address(row_address + 2 * horizontal)
	_path_put_word(TILE_CURRENT, tile)
	_path_put_word(TILE_BACKUP, tile)
	_path_put_word(TILE_CLASS_TEMP, _tile_shape(tile))
	if not (rom16(DIAGONAL_CELL_TABLE + rd16(TILE_CLASS_TEMP)) & required_bit):
		return -1
	_bump_word(CELL_POSITION, horizontal)
	_bump_word(CELL_POSITION + 1, vertical)
	_path_put_word(GRID_ADDRESS, _path_word(row_address + 2 * horizontal))
	return code


## The shape index of the tile in dp $50 (stored by every caller just before): movement.gd's 90:9DED.
func _tile_shape(_tile: int) -> int:
	return tile_shape_index()


## The walk class of the current tile into dp $44: movement.gd's 8F:A8C5.
func _classify_current_tile() -> void:
	set_walk_class(rd16(TILE_CURRENT))
