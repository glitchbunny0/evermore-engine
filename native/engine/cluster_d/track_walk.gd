## track_walk.gd — the track-walk family of the object bank's turn phase (mission port-214, cluster D).
##
## Two closed components of the object bank became readable here; this file holds the first, the routines the
## turn phase of the entity loop runs over a track record (8F:9A77 and its callees). The track at dp $4E owns an
## ordered list of three-byte waypoints (column, row, walk class) in the path area; the phase walks the turn
## records at +$43..+$50, merges straight runs back into the cell list and rebuilds the records when the run
## breaks. The cell under test sits at dp $66/$67 with its class at dp $68, the goal at dp $69/$6A with its
## class at dp $6B, and the grid offset the step body computes at dp $56.
##
## Each function below is the readable entry of one head: it takes the routine's inputs the original's caller
## hands it (a register, or the direct-page cells) and runs the routine over the entity host this file extends
## (entity/dispatch8f/walk_probe.gd and the chain under it: the entity loop, the path follower, the movement
## system, the shared memory host). The lower routines of the chain are the same code the engine runs elsewhere
## (the step body 8F:9E74 with the walk-probe arms, the tile class 90:9DED, the walk class 8F:A8C5); nothing is
## copied into this file. The multiplies of the step body and the cell step go through the memory host's
## hardware seam ($4202/$4203 -> $4216), which is why the census flags two of these heads as hardware writers.
##
## Nothing here is wired into the engine's dispatch: the mode-block entries 8F:9918 / 8F:9DFA / 8F:9E28 keep
## their set-aside stops, and the recorded-call check drives these entries over the fixed sessions' calls.
extends "res://engine/dispatch8f/walk_probe.gd"

const STEP_COUNT_SHIFT := 8    # A's high byte carries the run length, the low byte the direction


## 8F:9DFA - pop the track's last waypoint: the end word at $3BFF+track steps back one waypoint, and when the
## popped waypoint lies above the position Y the cells above it move down to close the gap.
func pop_track_waypoint(position: int) -> void:
	pop_waypoint(rd16(DP_PATH_TRACK), position)


## 8F:9E28 - open a waypoint above the position Y on the track at dp $4E: the end word steps forward one
## waypoint and the cells from the position up move up to make room.
func open_track_waypoint(position: int) -> void:
	open_waypoint(rd16(DP_PATH_TRACK), position)


## 8F:9918 - rebuild the track's turn records from its cursor: drop the straight runs, merge what a turn
## joins, until every record left names a turn.
func rebuild_track_turns() -> void:
	rebuild_turns(rd16(DP_PATH_TRACK))


## 8F:9E54 - is the straight segment from the cell dp $66/$67 to the goal dp $69/$6A walkable: the direction
## word of the two (8F:AA02) drives that many validated steps, and the class the walk leaves must equal the
## goal's class dp $6B. Carry set = every step valid and the classes agree.
func segment_is_walkable() -> bool:
	return segment_walkable()


## 8F:9EB6 - run A's count (the high byte) validated steps from the cell dp $66/$67 in A's direction (the low
## byte): the step body 8F:9E74 once per step through the direction table 8F:A389, the count held on the stack
## and taken down one step at a time. Carry set = every step was taken (a count of zero is vacuously valid);
## a blocked step unwinds the loop with carry clear and leaves the cell where it stopped.
func run_validated_steps(word: int) -> bool:
	return walk_steps(word & 0x00FF, (word >> STEP_COUNT_SHIFT) & 0x00FF)


## 8F:A409 - move the cell dp $66/$67 one cell in A's direction (an even code, up clockwise to up-left): the
## direction table 8F:A46A names the column and row steps, then the grid offset dp $56 is recomputed over the
## hardware multiplier and the class of the cell landed on is taken into dp $68.
func step_cell_direction(direction: int) -> void:
	move_to_neighbour(direction & 0x00FF)


## 8F:9A77 - the turn phase of the entity loop's round: skip the spent turn records of the track at dp $4E,
## then advance the middle record to the next turn (merging the straight run into the cell list when the
## segment stays walkable) or the outer record, until the records need rebuilding.
func turn_phase_round() -> void:
	run_turn_phase()
