## probe_tails.gd — the walk probe's entries and the movement arms of the not-readable tail E (mission port-226).
##
## The entity host chain (cluster_d/move_probe.gd and the walk probe, the entity loop and the path follower under
## it) already holds the step body, the arms of the probe's direction table and the movement step. What was left
## unnamed are the entries that jump into the middle of those routines: the border pre-checks of the one-step
## probe (8F:9E74), the shared commit tail of the probe arms (8F:A362), the neighbour table of the cell step
## (8F:A409), the planner's closing tail (8F:A6C1), the two direction pickers (8F:A94A, 8F:A962) and the eight arms of
## the walking step's direction table (8F:AD02). Each function below is the readable entry of one head and calls the
## routines the chain already holds.
##
## Nothing here is wired into the engine's dispatch: the recorded-call check drives these entries.
extends "res://engine/cluster_d/move_probe.gd"


# the one-step probe

## 8F:9E7E - the one-step probe's entry for up-left: refused when the cell's column (dp $66) or row (dp $67) is
## zero, else the step body takes one step in that direction.
func probe_step_up_left() -> bool:
	if rd8(CELL_COLUMN) == 0 or rd8(CELL_ROW) == 0:
		return false
	return walk_steps(DIR_UP_LEFT, 1)


## 8F:9E89 - the entry for down-right: refused when the column or the row is the last one, else one step.
func probe_step_down_right() -> bool:
	if rd8(CELL_COLUMN) == GRID_LAST or rd8(CELL_ROW) == GRID_LAST:
		return false
	return walk_steps(DIR_DOWN_RIGHT, 1)


## 8F:9E96 - the entry for up-right: refused when the row is zero or the column is the last one, else one step.
func probe_step_up_right() -> bool:
	if rd8(CELL_ROW) == 0 or rd8(CELL_COLUMN) == GRID_LAST:
		return false
	return walk_steps(DIR_UP_RIGHT, 1)


## 8F:9EA2 - the entry for down-left: refused when the row is the last one or the column is zero, else one step.
func probe_step_down_left() -> bool:
	if rd8(CELL_ROW) == GRID_LAST or rd8(CELL_COLUMN) == 0:
		return false
	return walk_steps(DIR_DOWN_LEFT, 1)


## 8F:A362 - the commit tail the probe arms share, entered with A = the step code: the step is taken (the code, the
## entered cell's class and record become the cell under test, and its walk class is read).
func commit_probe_step(code: int) -> void:
	_commit_step(code, 0)


# the cell step

## 8F:A412 - the cell step's entry for up-right (the table of 8F:A409, code 2): one cell right and one up.
func neighbour_up_right() -> void:
	move_to_neighbour(DIR_UP_RIGHT)


## 8F:A420 - the cell step's entry for down-right (code 6): one cell right and one down.
func neighbour_down_right() -> void:
	move_to_neighbour(DIR_DOWN_RIGHT)


## 8F:A42B - the cell step's entry for down-left (code $0A): one cell down and one left.
func neighbour_down_left() -> void:
	move_to_neighbour(DIR_DOWN_LEFT)


# the planner and directions

## 8F:A6C1 - the planner's closing tail: the track at dp $4E takes the plan cursor (dp $2E) as its route end, the turn
## records are rebuilt from the old end and the goal test runs. The overflow outcome the goal test leaves is
## handed back in the V flag.
func planner_close() -> bool:
	return finalize_route(rd16(DP_TRACK))


## 8F:A94A - the diagonal direction toward the byte differences dp $12 (x) / dp $13 (y), handed back in A.
func direction_toward_diagonal() -> int:
	return diagonal_direction(rd8(DELTA_COLUMN), rd8(DELTA_ROW))


## 8F:A962 - the orthogonal direction toward the byte differences dp $12 / dp $13 (the larger distance wins, a tie
## goes vertical), handed back in A; the horizontal distance is left in dp $14.
func direction_toward_orthogonal() -> int:
	return orthogonal_direction(rd8(DELTA_COLUMN), rd8(DELTA_ROW))


# the walking step arms

## The shared tail of the eight arms (8F:AD45): an entity that is not pinned (+$12 bit 2 clear) and stands on a
## sloping tile (+$3C bit $2000) has the step vector adjusted by the slope class (the table at 8F:AED9: the corner
## slides, the one- and two-pixel nudges); then the movement step (8F:ADF7) runs.
func _arm_slope_then_step(slot: int) -> void:
	if (_entity(slot, SLOT_FLAGS_12) & 0x0004) == 0 and (_entity(slot, SLOT_TILE) & SLIDE_FLAG) != 0:
		var slope := rom16(SLIDE_TABLE + 2 * (_entity(slot, SLOT_TILE) & 0x000F))
		match slope:
			0xAD82:
				if corner_slide(slot, true):
					return
			0xAD63:
				if corner_slide(slot, false):
					return
			0xADF7:
				pass
			0xADC7:
				_nudge(0, -2)
			0xADCD:
				_nudge(1, -1)
			0xADD3:
				_nudge(2, 0)
			0xADD9:
				_nudge(1, 1)
			0xADDF:
				_nudge(0, 2)
			0xADE5:
				_nudge(-1, 1)
			0xADEB:
				_nudge(-2, 0)
			0xADF1:
				_nudge(-1, -1)
			_:
				stop("8F:AD45 slope target %04X not transcribed" % slope)
				return
	try_movement_step(slot)


## Move the step vector by (dx, dy) pixels.
func _nudge(dx: int, dy: int) -> void:
	_put_word(DP_STEP_X, _w16(rd16(DP_STEP_X) + dx))
	_put_word(DP_STEP_Y, _w16(rd16(DP_STEP_Y) + dy))


## Set the step vector and run the shared tail.
func _arm_step(slot: int, step_x: int, step_y: int) -> void:
	_put_word(DP_STEP_X, _w16(step_x))
	_put_word(DP_STEP_Y, _w16(step_y))
	_arm_slope_then_step(slot)


## 8F:AD15 - the up-left arm of the walking step (A = the speed): the vector is minus the speed on both axes.
func walk_arm_up_left(speed: int, slot: int) -> void:
	_arm_step(slot, -speed, -speed)


## 8F:AD19 - the down-right arm: the speed on both axes.
func walk_arm_down_right(speed: int, slot: int) -> void:
	_arm_step(slot, speed, speed)


## 8F:AD1F - the up-right arm: the speed on x, minus the speed on y.
func walk_arm_up_right(speed: int, slot: int) -> void:
	_arm_step(slot, speed, -speed)


## 8F:AD29 - the down-left arm: minus the speed on x, the speed on y.
func walk_arm_down_left(speed: int, slot: int) -> void:
	_arm_step(slot, -speed, speed)


## 8F:AD33 - the up arm: minus the speed on y, nothing on x.
func walk_arm_up(speed: int, slot: int) -> void:
	_arm_step(slot, 0, -speed)


## 8F:AD37 - the down arm: the speed on y, nothing on x.
func walk_arm_down(speed: int, slot: int) -> void:
	_arm_step(slot, 0, speed)


## 8F:AD3D - the left arm: minus the speed on x, nothing on y.
func walk_arm_left(speed: int, slot: int) -> void:
	_arm_step(slot, -speed, 0)
