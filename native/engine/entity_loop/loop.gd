## loop.gd — readable native entity scheduling and path planning.
## Six track records share a time-sliced round robin. Each handler round is followed by the same frame-counter poll
## as the game; the pass host places its NMI at that poll. Turn records are compacted in one phase and routes are
## extended toward their goals in the other. Game state retains its WRAM layout behind named accessors.
extends "res://engine/entity/entity.gd"

const RngStep = preload("res://engine/objpass/rng_step.gd")
const Rng = preload("res://engine/rng.gd")
const RNG_WORDS := 4
const FRAME_COUNTER := 0x0100
const ROUND_CURSOR := 0x7E3BC3
const ROUND_PHASE := 0x7E3BC5
const PHASE_TABLE := 0x8F9818        # per phase, the handler that runs this phase's round (ROM data)
const TURN_PHASE_HANDLER := 0x9A77    # 8F:9A77, the turn phase
const PLANNER_HANDLER := 0xA47B       # 8F:A47B, the planner
const TRACK_STRIDE := 0x59
const TRACK_SPAN := 0x0216
const TRACK_AGE := 0x56
const PLANNER_AGED := TRACK_INACTIVE | TRACK_AT_GOAL
const NEXT_TURN_BIT_14 := 0x4000       # the next-turn word's bit the game's bit test copies into the overflow
const RNG_TOP_BIT := 0x8000           # the RNG word's top bit picks between two turn tables
const PHASE_MASK := 0x000E            # eight phases, stepped by two
const TILE_LAYER_FLAGS := 0x2040      # a tile whose class depends on the layer bit (8F:A8C5's rule)
const CLASS_LAYER := 0x40
const TILE_CLASS_BITS := 0x30
const RUN_ENDS := 0x80                # a turn record's count byte with the top bit set: no turn to merge
const PLANNER_AGE_LIMIT := 0x03E8
const PLANNER_END_MARGIN := 0x30
const PLANNER_LIST_MARGIN := 0x1B
const TURN_TABLE_FIRST := 0xA659
const TURN_TABLE_SECOND := 0xA66B
const TURN_TABLE_THIRD := 0xA67D
const TURN_TABLE_FOURTH := 0xA69F
const TURN_ROM_BASE := 0x8F0000
const RESET_REQUEST := 0x00D9
const RESET_BUDGET := 0x00D8
const RESET_SCRATCH_1 := 0x00CB
const RESET_SCRATCH_2 := 0x00CD
const RESET_SCRATCH_3 := 0x00CF
const RESET_SCRATCH_4 := 0x00D1
const FREE_A_HEAD := 0x7E972F
const FREE_A_LINK := 0x7E97B0
const FREE_A_TAIL := 0x7E97B1
const FREE_A_RECORD := 0x7E96AE
const FREE_A_NEXT := 0x7E9730
const FREE_B_HEAD := 0x7EABDD
const FREE_B_LINK := 0x7EAC3E
const FREE_B_TAIL := 0x7EAC3F
const FREE_B_RECORD := 0x7EAB7C
const FREE_B_NEXT := 0x7EABDE
const FREE_A_EMPTY := 0x81            # the head value of an empty list A ($81 records); $80 ends a chain
const FREE_A_END := 0x80
const FREE_B_EMPTY := 0x61            # the same for list B ($61 records)
const FREE_B_END := 0x60
const BUDGET_FULL := 0x96             # the per-frame budget dp $D8 starts from
const GOAL_SCRATCH := 0x69
const GOAL_CLASS := 0x6B
const PLAN_CURSOR := 0x2E
const PLAN_LIMIT := 0x30
const PLAN_MODE := 0x0A              # the legs still open
const LEG_DIAGONAL := 0x01
const LEG_ORTHOGONAL := 0x02
const RNG_LEG_BIT := 0x02             # the RNG word's bit that picks the leg when both are open
const PLAN_LAST_DIRECTION := 0x0E
const PLAN_OLD_COLUMN := 0x0C
const PLAN_OLD_ROW := 0x0D
const DELTA_COLUMN := 0x12
const DELTA_ROW := 0x13
const DELTA_MAGNITUDE := 0x14

## The system entry by address (entity_loop/system.gd): 8F:97C8. The other routines a recording names are entered
## only by the unit replay: their seams are the test-side adapter ObjLoopUnitHost in test_entity_loop.gd (port-077).
const LOOP_ENTRY := 0x8F97C8

var polls: Array = []
var poll_i := 0
var draw_states: Array = []
var draw_i := 0
var cur_track := -1
var cur_slot := -1
var draws_checked := 0


## The frame-counter poll is a named input; the host's NMI lands here after every handler round.
func frame_poll(site: int) -> int:
	if has_meta("pass_host"):
		get_meta("pass_host").interrupt_point("poll", poll_i)
	if poll_i >= polls.size():
		errors.append("frame poll at %06X past the %d recorded" % [site, polls.size()])
		return -1
	poll_i += 1
	return int(polls[poll_i - 1])


## The RNG step 80:859B for callers in the inherited routines: native on the state cells, `rotate_in` the bit the
## caller hands in. The planner draws through `draw_random` with its carry as a value.
func random_draw(site: int, rotate_in: bool) -> Dictionary:
	events.append(["rng_step", "%06X" % site])
	var drawn := RngStep.step(self, rotate_in)
	draw_i += 1
	return drawn


## The planner's RNG draw, the step 80:859B over the four state words $0133..$0139 (engine/rng.gd's law) with the
## carry the game hands in; the handed-back word is unused here. A replay that offers the recording's draws (`draw`
## valid, `draw_states` the state each draw left) gets the draw as a named event: its state is served as the event's
## outcome (never as this call's store), and every draw after the first is checked against the law from the state
## the draw before it left. Without a recording (the chain, the demo) the step runs on the cells.
func draw_random(site: int, carry_in: bool) -> void:
	events.append(["rng_step", "%06X" % site])
	if draw.is_valid() and draw_i < draw_states.size():
		draw.call(site)
		var left := _state_words(draw_states[draw_i])
		if draw_i > 0 and not draw_states[draw_i - 1].is_empty():
			draws_checked += 1
			if Rng.step_words(_state_words(draw_states[draw_i - 1]), 1 if carry_in else 0) != left:
				errors.append("RNG draw at %06X: the law from the previous draw's state disagrees" % site)
		for k in RNG_WORDS:
			view[RNG_STATE + 2 * k] = left[k] & 0xFF
			view[RNG_STATE + 2 * k + 1] = left[k] >> 8
	else:
		var words := PackedInt32Array()
		for k in RNG_WORDS:
			words.append(rd16(RNG_STATE + 2 * k))
		var next := Rng.step_words(words, 1 if carry_in else 0)
		for k in RNG_WORDS:
			_path_put_word(RNG_STATE + 2 * k, next[k])
		RngStep.steps += 1
	draw_i += 1


static func _state_words(state: Array) -> PackedInt32Array:
	var words := PackedInt32Array()
	for k in RNG_WORDS:
		words.append(int(state[2 * k]) | (int(state[2 * k + 1]) << 8) if state.size() > 2 * k + 1 else -1)
	return words


## 8F:97C8: run handler rounds over the six tracks until the frame counter moves (the NMI ticks it). Returns, by
## name, the outcome of the last comparison the game makes before it returns (`last_test`: the frame counter at or
## above its value at entry, or the free-list test of the reset) and the signed-overflow outcome of the game's last
## subtraction (`overflow`; each round starts it clear, `overflow_in` stands when no round runs). Nothing in the
## engine reads either after the call; the unit replay compares them with the exit carry and overflow.
func update_entities(overflow_in: bool = false) -> Dictionary:
	var overflow := overflow_in
	var initial_frame := rd16(FRAME_COUNTER)
	var observed_frame := initial_frame
	while true:
		observed_frame = frame_poll(0x8F97D2)
		if observed_frame < 0:
			return {"last_test": false, "overflow": overflow}
		if observed_frame != initial_frame:
			break
		overflow = false                   # the round's cursor step (an addition that never overflows)
		var next_track := _path_word(rd16(ROUND_CURSOR) + TRACK_STRIDE)
		if next_track >= TRACK_SPAN:
			_path_put_word(ROUND_PHASE, _path_word(rd16(ROUND_PHASE) + 2) & PHASE_MASK)
			next_track = 0
		_path_put_word(ROUND_CURSOR, next_track)
		if _track_word(next_track, TRACK_FLAGS) & TRACK_INACTIVE:
			continue
		var slot := _track_word(next_track, TRACK_SLOT)
		if slot == 0:
			continue
		_path_put_word(DP_TRACK, next_track)
		_path_put_word(DP_SLOT, slot)
		cur_track = next_track
		cur_slot = slot
		var phase := rd16(ROUND_PHASE)
		# The phase table names each phase's handler (data in ROM): the turn phase or the planner.
		var handler := rom16(PHASE_TABLE + phase)
		if tracing:
			trace.append(0x8F980F)
		if handler == TURN_PHASE_HANDLER:
			run_turn_phase()
		elif handler == PLANNER_HANDLER:
			overflow = run_planner(overflow)
		else:
			stop("entity phase handler not transcribed")
			return {"last_test": false, "overflow": overflow}
		if not errors.is_empty():
			return {"last_test": false, "overflow": overflow}
	return {"last_test": reset_free_lists(observed_frame >= initial_frame), "overflow": overflow}


## 80:8F84, the loop's tail: when a reset is requested (dp $D9), splice each free list's chain back and empty it,
## and refill the budget. Returns the last comparison made: list B's head at or above its empty mark when the reset
## ran, else the comparison handed in.
func reset_free_lists(last_comparison: bool) -> bool:
	if rd16(RESET_REQUEST) == 0:
		return last_comparison
	_path_put_word(RESET_REQUEST, 0)
	_path_put_word(RESET_SCRATCH_1, 0)
	_path_put_word(RESET_SCRATCH_2, 0)
	_path_put_word(RESET_SCRATCH_3, 0)
	_path_put_word(RESET_SCRATCH_4, 0)
	var head := rd8(FREE_A_HEAD)
	if head != FREE_A_EMPTY:
		var link := rd8(FREE_A_LINK)
		wr8(FREE_A_RECORD + link, head)
		wr8(FREE_A_NEXT + head, link)
		var tail := rd8(FREE_A_TAIL)
		wr8(FREE_A_RECORD + tail, FREE_A_END)
		wr8(FREE_A_LINK, tail)
	head = rd8(FREE_B_HEAD)
	last_comparison = head >= FREE_B_EMPTY
	if head != FREE_B_EMPTY:
		var link := rd8(FREE_B_LINK)
		wr8(FREE_B_RECORD + link, head)
		wr8(FREE_B_NEXT + head, link)
		var tail := rd8(FREE_B_TAIL)
		wr8(FREE_B_RECORD + tail, FREE_B_END)
		wr8(FREE_B_LINK, tail)
	wr8(FREE_A_HEAD, FREE_A_EMPTY)
	wr8(FREE_A_TAIL, FREE_A_EMPTY)
	wr8(FREE_B_HEAD, FREE_B_EMPTY)
	wr8(FREE_B_TAIL, FREE_B_EMPTY)
	wr8(RESET_BUDGET, BUDGET_FULL)
	return last_comparison


## The turn phase (8F:9A77): skip spent turn records, then advance the middle record to the next turn (merging it
## when the straight run reaches the turn) or the outer record.
func run_turn_phase() -> void:
	var track := rd16(DP_TRACK)
	var count := 0
	while true:
		var next_direction := _track_word(track, TRACK_TURN_NEXT_DIRECTION)
		count = next_direction >> 8
		if count == 0:
			_put_track_word(track, TRACK_CURSOR, _path_word(_track_word(track, TRACK_CURSOR) + WAYPOINT_SIZE))
			rebuild_turns(track)
			track = rd16(DP_TRACK)
			continue
		if count & RUN_ENDS:
			return
		break
	var straight := _track_byte(track, TRACK_TURN_STRAIGHT_COUNT)
	if straight >= count:
		var aligned := true
		if straight > count:
			aligned = advance_middle_turn(track, count)
		if aligned:
			merge_middle_turn(track)
			return
	advance_outer_turn(track)


## Walk the middle turn record to the next direction boundary. The return value says whether it landed exactly.
func advance_middle_turn(track: int, boundary: int) -> bool:
	_path_put_word(CELL_POSITION, _track_word(track, TRACK_TURN_MIDDLE))
	wr8(CELL_CLASS, _track_byte(track, TRACK_TURN_MIDDLE + 2))
	var remaining := _track_byte(track, TRACK_TURN_STRAIGHT_COUNT)
	while true:
		move_to_neighbour(_track_byte(track, TRACK_TURN_OUTGOING))
		track = rd16(DP_TRACK)
		remaining = _word_byte(_track_byte(track, TRACK_TURN_STRAIGHT_COUNT) - 1)
		_put_track_byte(track, TRACK_TURN_STRAIGHT_COUNT, remaining)
		if remaining == boundary or remaining < boundary:
			break
	_put_track_word(track, TRACK_TURN_MIDDLE, rd16(CELL_POSITION))
	_put_track_byte(track, TRACK_TURN_MIDDLE + 2, rd8(CELL_CLASS))
	return remaining == boundary


## Merge the middle turn into one straight segment when it is walkable: a new waypoint at the cursor.
func merge_middle_turn(track: int) -> void:
	_path_put_word(CELL_POSITION, _track_word(track, TRACK_TURN_MIDDLE))
	_path_put_word(CELL_CLASS, _track_word(track, TRACK_TURN_MIDDLE + 2))
	_path_put_word(GOAL_SCRATCH + 1, _track_word(track, TRACK_TURN_NEXT + 1))
	if not segment_walkable():
		advance_outer_turn(track)
		return
	track = rd16(DP_TRACK)
	if _path_word(track + TRACK_LIST_LIMIT) < _track_word(track, TRACK_END):
		restart_track(track)
		return
	var cursor := _track_word(track, TRACK_CURSOR)
	open_waypoint(track, cursor)
	track = rd16(DP_TRACK)
	cursor = _track_word(track, TRACK_CURSOR)
	var opened := _waypoint_cell(cursor - WAYPOINT_SIZE)
	_path_put_word(opened, _track_word(track, TRACK_TURN_MIDDLE))
	_path_put_word(opened + 2, _track_word(track, TRACK_TURN_MIDDLE + 2))
	_path_put_word(opened + 4, _track_word(track, TRACK_TURN_NEXT + 1))
	rebuild_turns(track)


## Walk the outer turn record toward the turn (side counts compared doubled per the turn bits), merge the two cells
## when they meet, else take one step off the next run.
func advance_outer_turn(track: int) -> void:
	_path_put_word(CELL_POSITION, _track_word(track, TRACK_TURN_PREVIOUS))
	wr8(CELL_CLASS, _track_byte(track, TRACK_TURN_PREVIOUS + 2))
	var side_count := 0
	var next_count := 0
	while true:
		side_count = _track_byte(track, TRACK_TURN_SIDE_COUNT)
		var state := _track_byte(track, TRACK_FLAGS)
		if state & TRACK_DOUBLE_SIDE:
			side_count = _word_byte(side_count * 2)
		wr8(DELTA_COLUMN, side_count)
		next_count = _track_byte(track, TRACK_TURN_NEXT_DIRECTION + 1)
		if state & TRACK_DOUBLE_NEXT:
			next_count = _word_byte(next_count * 2)
		if next_count >= side_count:
			break
		move_to_neighbour(_track_byte(track, TRACK_TURN_INCOMING))
		track = rd16(DP_TRACK)
		_put_track_byte(track, TRACK_TURN_SIDE_COUNT, _word_byte(_track_byte(track, TRACK_TURN_SIDE_COUNT) - 1))
	_put_track_word(track, TRACK_TURN_PREVIOUS, rd16(CELL_POSITION))
	_put_track_byte(track, TRACK_TURN_PREVIOUS + 2, rd8(CELL_CLASS))
	if next_count == side_count and merge_outer_turn(track):
		return
	var remaining := _word_byte(_track_byte(track, TRACK_TURN_NEXT_DIRECTION + 1) - 1)
	_put_track_byte(track, TRACK_TURN_NEXT_DIRECTION + 1, remaining)
	if remaining == 0:
		return
	var cursor := _track_word(track, TRACK_CURSOR)
	wr8(CELL_CLASS, rd8(_waypoint_cell(cursor - WAYPOINT_SIZE) + 2))
	_path_put_word(CELL_POSITION, _waypoint_word(cursor - WAYPOINT_SIZE))
	var packed := _reversed(_track_word(track, TRACK_TURN_NEXT_DIRECTION))
	walk_steps(packed & 0xFF, packed >> 8)
	track = rd16(DP_TRACK)
	_put_track_word(track, TRACK_TURN_NEXT, rd16(CELL_POSITION))
	_put_track_word(track, TRACK_TURN_NEXT + 1, rd16(CELL_ROW_CLASS))


## Replace the two waypoints before the cursor by the outer turn's ends when the segment between them is walkable.
func merge_outer_turn(track: int) -> bool:
	_path_put_word(GOAL_SCRATCH, _track_word(track, TRACK_TURN_NEXT))
	wr8(GOAL_CLASS, _track_byte(track, TRACK_TURN_NEXT + 2))
	if not segment_walkable():
		return false
	track = rd16(DP_TRACK)
	var cursor := _path_word(_track_word(track, TRACK_CURSOR) - 2 * WAYPOINT_SIZE)
	_put_track_word(track, TRACK_CURSOR, cursor)
	_path_put_word(_waypoint_cell(cursor), _track_word(track, TRACK_TURN_PREVIOUS))
	_path_put_word(_waypoint_cell(cursor + WAYPOINT_SIZE), _track_word(track, TRACK_TURN_NEXT))
	wr8(_waypoint_cell(cursor) + 2, _track_byte(track, TRACK_TURN_PREVIOUS + 2))
	wr8(_waypoint_cell(cursor + WAYPOINT_SIZE) + 2, _track_byte(track, TRACK_TURN_NEXT + 2))
	rebuild_turns(track)
	return true


## A straight segment is walkable when every intermediate step succeeds and the final walk class matches.
func segment_walkable() -> bool:
	var dy := _word_byte(rd8(GOAL_SCRATCH + 1) - rd8(CELL_POSITION + 1))
	var dx := _word_byte(rd8(GOAL_SCRATCH) - rd8(CELL_POSITION))
	var packed := direction_value(dx, dy)
	if not walk_steps(packed & 0xFF, packed >> 8):
		return false
	return rd8(WALK_CLASS) == rd8(GOAL_CLASS)


## Move the cell one step in a direction (8F:A409) and take the walk class of the cell it lands on.
func move_to_neighbour(direction: int) -> void:
	if not DIRECTION_DELTAS.has(direction):
		stop("entity neighbour direction not transcribed")
		return
	var delta: Vector2i = DIRECTION_DELTAS[direction]
	var row := rd8(CELL_ROW)
	if delta.x != 0:
		wr8(CELL_COLUMN, _word_byte(rd8(CELL_COLUMN) + delta.x))
	if delta.y != 0:
		row = _word_byte(row + delta.y)
		wr8(CELL_ROW, row)
	store(MULTIPLICAND, row, 1)
	store(MULTIPLICAND + 1, rd8(ZONE_WIDTH), 1)
	var grid_address := _path_word((rd8(CELL_POSITION) + rd16(MULTIPLIER_RESULT)) * 2)
	var tile := _tile_at_grid_address(grid_address)
	if tile & TILE_LAYER_FLAGS == 0:
		wr8(CELL_CLASS, tile & TILE_CLASS_BITS)
	elif tile & CLASS_LAYER == 0:
		wr8(CELL_CLASS, (tile & TILE_CLASS_BITS) | CLASS_LAYER)
	else:
		wr8(CELL_CLASS, rd8(CELL_CLASS) & ~CLASS_LAYER & 0xFF)


## The planner (8F:A47B): age the track, restart a full list, then draw and extend the route toward the goal.
func run_planner(overflow_in: bool) -> bool:
	var overflow := overflow_in
	var track := rd16(DP_TRACK)
	while true:
		var state := _track_word(track, TRACK_FLAGS)
		if state & TRACK_GOAL_REACHED or track == _track_word(track, TRACK_END):
			return overflow
		_put_track_word(track, TRACK_FLAGS, _track_word(track, TRACK_FLAGS) & ~TRACK_ARRIVED & 0xFFFF)
		var age := _path_word(_track_word(track, TRACK_AGE) + 1)
		_put_track_word(track, TRACK_AGE, age)
		if age == PLANNER_AGE_LIMIT:
			var slot := _track_word(track, TRACK_SLOT)
			if track == rd16(WRAM + slot + ENTITY_TRACK):
				_put_track_word(track, TRACK_FLAGS, _track_word(track, TRACK_FLAGS) | PLANNER_AGED)
				return overflow
		if _path_word(track + PLANNER_END_MARGIN) == _track_word(track, TRACK_END):
			if _path_word(track + PLANNER_LIST_MARGIN) >= _track_word(track, TRACK_CURSOR):
				return false
			overflow = restart_track(track)
			track = rd16(DP_TRACK)
			continue
		break
	# The draw's carry in is the list-room comparison just made: the planned end lies before the list's last slot.
	draw_random(0x8FA4CF, _path_word(track + PLANNER_END_MARGIN) >= _track_word(track, TRACK_END))
	track = rd16(DP_TRACK)
	_path_put_word(GOAL_SCRATCH, _track_word(track, TRACK_GOAL))
	_path_put_word(GOAL_SCRATCH + 1, _track_word(track, TRACK_GOAL + 1))
	var end := _track_word(track, TRACK_END)
	_path_put_word(PLAN_CURSOR, end)
	_path_put_word(PLAN_LIMIT, _path_word(track + PLANNER_END_MARGIN))
	_path_put_word(CELL_POSITION, _waypoint_word(end - WAYPOINT_SIZE))
	_path_put_word(CELL_ROW_CLASS, rd16(_waypoint_cell(end - WAYPOINT_SIZE) + 1))
	_path_put_word(PLAN_MODE, 3)
	_path_put_word(PLAN_LAST_DIRECTION, 0)
	extend_route(track)
	return finish_planning(track)


## Walk toward the goal in legs: a diagonal leg as long as the shorter distance, then an orthogonal leg for the rest.
## PLAN_MODE holds the legs still open; when both are, the RNG word's bit 1 picks. A leg that moves the cell appends
## its end cell and reopens the other leg; the route ends when the list is full or no open leg moves.
func extend_route(_track: int) -> void:
	while true:
		var cursor := rd16(PLAN_CURSOR)
		if cursor == rd16(PLAN_LIMIT):
			return
		wr8(PLAN_OLD_COLUMN, rd8(CELL_COLUMN))
		wr8(PLAN_OLD_ROW, rd8(CELL_ROW))
		var legs := rd8(PLAN_MODE)
		if legs == 0:
			return
		var diagonal := (legs & LEG_DIAGONAL) != 0
		if diagonal and (legs & LEG_ORTHOGONAL):
			diagonal = (rd8(RNG_STATE) & RNG_LEG_BIT) == 0
		var this_leg := LEG_DIAGONAL if diagonal else LEG_ORTHOGONAL
		var other_leg := LEG_ORTHOGONAL if diagonal else LEG_DIAGONAL
		wr8(PLAN_MODE, legs & ~this_leg & 0xFF)
		var dx := _word_byte(rd8(GOAL_SCRATCH) - rd8(CELL_COLUMN))
		var dy := _word_byte(rd8(GOAL_SCRATCH + 1) - rd8(CELL_ROW))
		wr8(DELTA_COLUMN, dx)
		wr8(DELTA_ROW, dy)
		var length := diagonal_leg_length(dx, dy) if diagonal else orthogonal_leg_length(dx, dy)
		if length == 0:
			continue
		var direction := diagonal_direction(dx, dy) if diagonal else orthogonal_direction(dx, dy)
		wr8(PLAN_LAST_DIRECTION, direction)
		walk_steps(direction, length)
		if rd16(PLAN_OLD_COLUMN) == rd16(CELL_POSITION):
			continue
		append_planned_cell(cursor)
		wr8(PLAN_MODE, rd8(PLAN_MODE) | other_leg)


## "a is below b" as the game decides it (8F:A924 CMP + BMI): the top bit of the byte difference a - b.
static func _sign_below(a: int, b: int) -> bool:
	return ((a - b) & 0x80) != 0


## Append the cell under test as the waypoint at the planning cursor.
func append_planned_cell(cursor: int) -> void:
	_path_put_word(_waypoint_cell(cursor), rd16(CELL_POSITION))
	wr8(_waypoint_cell(cursor) + 2, rd8(CELL_CLASS))
	_path_put_word(PLAN_CURSOR, _path_word(cursor + WAYPOINT_SIZE))


## The diagonal leg's length (8F:A914): the shorter of |dx| and |dy|, with the game's signed comparison of the two.
func diagonal_leg_length(dx: int, dy: int) -> int:
	var horizontal: int = abs(_path_signed_byte(dx))
	var vertical: int = abs(_path_signed_byte(dy))
	wr8(DELTA_MAGNITUDE, horizontal)
	return vertical if _sign_below(vertical, horizontal) else horizontal


## The orthogonal leg's length (8F:A92E): |dx + dy| when the signs differ, else |dx - dy| (bytes): what is left
## after the diagonal leg.
static func orthogonal_leg_length(dx: int, dy: int) -> int:
	if (dx ^ dy) & 0x80:
		var combined := _word_byte(dx + dy)
		return _word_byte(-combined) if combined & 0x80 else combined
	var difference := _word_byte(dx - dy)
	return _word_byte(-difference) if difference & 0x80 else difference


## The diagonal direction toward (dx, dy) (8F:A94A).
static func diagonal_direction(dx: int, dy: int) -> int:
	if dx & 0x80:
		return DIR_UP_LEFT if dy & 0x80 else DIR_DOWN_LEFT
	return DIR_UP_RIGHT if dy & 0x80 else DIR_DOWN_RIGHT


## The orthogonal direction toward (dx, dy) (8F:A962): the larger distance wins, a tie goes vertical.
func orthogonal_direction(dx: int, dy: int) -> int:
	var horizontal: int = abs(_path_signed_byte(dx))
	var vertical: int = abs(_path_signed_byte(dy))
	wr8(DELTA_MAGNITUDE, horizontal)
	if vertical < horizontal:
		return DIR_LEFT if dx & 0x80 else DIR_RIGHT
	return DIR_UP if dy & 0x80 else DIR_DOWN


## Keep a route that reached the goal (or a track without a best cell); else try the turn table of the track's
## preference, one step per entry, and append the first cell a step reaches (a table end restarts the track).
func finish_planning(track: int) -> bool:
	track = rd16(DP_TRACK)
	var reached := rd16(CELL_POSITION) == rd16(GOAL_SCRATCH) and rd16(CELL_ROW_CLASS) == rd16(GOAL_SCRATCH + 1)
	if not reached:
		reached = (_track_word(track, TRACK_BEST) & NONE_BIT) != 0
	if reached:
		_put_track_word(track, TRACK_BEST, rd16(CELL_POSITION))
		_put_track_word(track, TRACK_BEST + 1, rd16(CELL_ROW_CLASS))
		_put_track_word(track, TRACK_FLAGS, (_track_word(track, TRACK_FLAGS) & ~(TRACK_TURN_PREFERENCE | TRACK_HEADING) & 0xFFFF) | rd16(PLAN_LAST_DIRECTION))
		return finalize_route(track)
	var end := _track_word(track, TRACK_END)
	_path_put_word(PLAN_CURSOR, end)
	_path_put_word(CELL_POSITION, _waypoint_word(end - WAYPOINT_SIZE))
	_path_put_word(CELL_ROW_CLASS, rd16(_waypoint_cell(end - WAYPOINT_SIZE) + 1))
	var state := _track_word(track, TRACK_FLAGS)
	var table := TURN_TABLE_SECOND
	if not (state & TRACK_TURN_SECOND):
		table = TURN_TABLE_FIRST
		if not (state & TRACK_TURN_FIRST):
			table = TURN_TABLE_FOURTH
			if rd16(RNG_STATE) & RNG_TOP_BIT:
				table = TURN_TABLE_THIRD
	var direction := _track_word(track, TRACK_FLAGS) & TRACK_HEADING
	_path_put_word(PLAN_LAST_DIRECTION, direction)
	while true:
		var turn := rd16(TURN_ROM_BASE + table)
		if turn & NONE_BIT:
			return restart_track(track)
		direction = _path_word(turn + direction) & TRACK_HEADING
		_path_put_word(PLAN_LAST_DIRECTION, direction)
		var walked := try_step(direction)
		table += 2
		if walked:
			break
	state = (_track_word(track, TRACK_FLAGS) & ~TRACK_HEADING & 0xFFFF) | direction
	if state & TRACK_TURN_PREFERENCE == 0:
		state |= rd16(TURN_ROM_BASE + table + 0x10)
	_put_track_word(track, TRACK_FLAGS, state)
	var cursor := rd16(PLAN_CURSOR)
	_path_put_word(_waypoint_cell(cursor), rd16(CELL_POSITION))
	_path_put_word(_waypoint_cell(cursor) + 1, rd16(CELL_ROW_CLASS))
	_path_put_word(PLAN_CURSOR, _path_word(cursor + WAYPOINT_SIZE))
	return finalize_route(track)


func finalize_route(track: int) -> bool:
	track = rd16(DP_TRACK)
	var old_end := _track_word(track, TRACK_END)
	_put_track_word(track, TRACK_END, rd16(PLAN_CURSOR))
	var overflow := rebuild_from_old_end(track, old_end)
	return update_goal(rd16(DP_TRACK), overflow)


## 8F:A725: rebuild the turn records from the cursor, or from the old end when it lies before the cursor; a track
## without a next turn rebuilds from the old end. Returns the overflow outcome the game's bit test of the next-turn
## word leaves (its bit 14) when nothing is rebuilt; a rebuild ends on additions that never overflow.
func rebuild_from_old_end(track: int, old_end: int) -> bool:
	var next_direction := _track_word(track, TRACK_TURN_NEXT_DIRECTION)
	if not (next_direction & NONE_BIT):
		var cursor := _track_word(track, TRACK_CURSOR)
		if old_end >= cursor:
			if old_end == cursor:
				rebuild_turns(track)
				return false
			return (next_direction & NEXT_TURN_BIT_14) != 0
	_put_track_word(track, TRACK_CURSOR, old_end)
	rebuild_turns(track)
	return false


## The system's entry by address (entity_loop/system.gd: the pass's call of 8F:97C8, a plain function call).
func run_loop_routine(addr: int) -> void:
	if addr != LOOP_ENTRY:
		errors.append("no entity-loop routine %06X" % addr)
		return
	update_entities()



