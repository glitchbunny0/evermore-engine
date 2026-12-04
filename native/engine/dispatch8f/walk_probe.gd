## walk_probe.gd — the eight arms of the walk probe's direction table and the planner's entry (mission port-198).
##
## The walk probe tries one step from the cell under test (column dp $66, row dp $67, walk class dp $68) in one of
## eight directions. The step body 8F:9EC5 (shared by 8F:9E74 and 8F:9EB6) looks the direction up in the eight-word
## table at 8F:A389 and continues in the arm that table names. Each arm asks the map whether the step is open:
## the cell it leaves, the neighbours it crosses and the cell it enters each answer through a table of allowed
## directions indexed by the cell's shape class (the walk class of 90:9DED). An open step is committed by the shared
## tail 8F:A362; a blocked one leaves the cell untouched (8F:A385).
##
## The arms work in the same memory as the path follower (entity/path.gd): the grid offset of the cell under test is
## dp $56 (a word cell offset, two bytes per cell), the grid at $7F:0000 gives each cell's record pointer, the record
## word sits four bytes into the $7F bank table, and the scratch cells keep the original layout.
##
## Every arm returns {taken, code, consulted}: `taken` is true when the step was committed, `code` is the step code the
## tail stored (-1 when blocked), and `consulted` is the shape class of the last cell the arm looked at, which is the
## class index the original leaves in its index register when the arm hands over.
##
## Nothing here is wired into the engine's dispatch: the playthrough never reaches these entries. They run over the
## entity host (entity_loop/loop.gd extends entity/entity.gd, which extends the shared memory host).
extends "res://engine/entity_loop/loop.gd"

## Per arm: which exit bits of the leaving cell's class it asks for, which way the row moves, the bit and step code of
## the straight step, and the two sideways slides (the side the slide passes, the bit that selects it, the exit bit
## the side cell must grant, the step code).
const VERTICAL_UP := {
	"exits": 0x0083, "row": -1, "straight_bit": 0x0001, "straight_code": 0,
	"slides": [
		{"side": -1, "bit": 0x0080, "side_exit": 0x0002, "code": 1},
		{"side": 1, "bit": 0x0002, "side_exit": 0x0080, "code": 7},
	],
}
const VERTICAL_DOWN := {
	"exits": 0x0038, "row": 1, "straight_bit": 0x0010, "straight_code": 4,
	"slides": [
		{"side": -1, "bit": 0x0020, "side_exit": 0x0008, "code": 3},
		{"side": 1, "bit": 0x0008, "side_exit": 0x0020, "code": 5},
	],
}
## Sideways arms: the exit bits asked for, the column step, then (entry bit, step code) in the order tried.
const SIDEWAYS_RIGHT := {"exits": 0x000E, "side": 1, "entries": [[0x0004, 2], [0x0002, 8], [0x0008, 9]]}
const SIDEWAYS_LEFT := {"exits": 0x00E0, "side": -1, "entries": [[0x0040, 6], [0x0080, 0x0B], [0x0020, 0x0A]]}
## Diagonal arms: the bit every table must grant, the column step, the row step and the step code.
const DIAGONAL_UP_RIGHT := {"bit": 0x0002, "side": 1, "row": -1, "code": 1}
const DIAGONAL_DOWN_RIGHT := {"bit": 0x0008, "side": 1, "row": 1, "code": 3}
const DIAGONAL_DOWN_LEFT := {"bit": 0x0020, "side": -1, "row": 1, "code": 5}
const DIAGONAL_UP_LEFT := {"bit": 0x0080, "side": -1, "row": -1, "code": 7}


# ------------------------------------------------------------------------------------------------ the eight arms

## 8F:9EFA - the probe arm for direction up (entry 0 of the table at 8F:A389): straight up, or up through the cell
## to the left or to the right.
func probe_up() -> Dictionary:
	return _probe_vertical(VERTICAL_UP)


## 8F:A17A - the probe arm for direction up-right (entry 1): the diagonal step through the cell to the right and
## the cell above.
func probe_up_right() -> Dictionary:
	return _probe_diagonal(DIAGONAL_UP_RIGHT)


## 8F:A0AC - the probe arm for direction right (entry 2): one cell to the right, or the two diagonal entries the
## right neighbour's class offers.
func probe_right() -> Dictionary:
	return _probe_sideways(SIDEWAYS_RIGHT)


## 8F:A1F4 - the probe arm for direction down-right (entry 3).
func probe_down_right() -> Dictionary:
	return _probe_diagonal(DIAGONAL_DOWN_RIGHT)


## 8F:9FD3 - the probe arm for direction down (entry 4): straight down, or down through the cell to the left or to
## the right.
func probe_down() -> Dictionary:
	return _probe_vertical(VERTICAL_DOWN)


## 8F:A2E8 - the probe arm for direction down-left (entry 5).
func probe_down_left() -> Dictionary:
	return _probe_diagonal(DIAGONAL_DOWN_LEFT)


## 8F:A113 - the probe arm for direction left (entry 6): one cell to the left, or the two diagonal entries the left
## neighbour's class offers.
func probe_left() -> Dictionary:
	return _probe_sideways(SIDEWAYS_LEFT)


## 8F:A26E - the probe arm for direction up-left (entry 7).
func probe_up_left() -> Dictionary:
	return _probe_diagonal(DIAGONAL_UP_LEFT)


# ------------------------------------------------------------------------------------------------ arm shapes

## The shape class of a record word: the walk class of 90:9DED reads the word from the tile cell.
func _class_of_record(record: int) -> int:
	_path_put_word(TILE_CURRENT, record)
	return tile_shape_index()


func _blocked(consulted: int) -> Dictionary:
	return {"taken": false, "code": -1, "consulted": consulted}


## An open step: the shared tail 8F:A362. The step code, the class and record of the entered cell become the cell
## under test, and its walk class is taken (8F:A8C5) into the cell's class byte.
func _commit_step(code: int, consulted: int) -> Dictionary:
	_path_put_word(STEP_DIRECTION, code)
	_path_put_word(TILE_NEXT_CLASS, rd16(TILE_CLASS_TEMP))
	_path_put_word(TILE_CURRENT, rd16(TILE_BACKUP))
	set_walk_class(rd16(TILE_CURRENT))
	wr8(CELL_CLASS, rd8(WALK_CLASS))
	return {"taken": true, "code": code, "consulted": consulted}


## Up or down: the cell above or below must grant the straight step, else a slide past the left or right
## neighbour (its own exit bit, then the same entry bit in the cell beside the target) enters the target row.
func _probe_vertical(arm: Dictionary) -> Dictionary:
	var consulted := rd16(TILE_NEXT_CLASS)
	var exits := rom16(TILE_EXIT_TABLE + consulted) & int(arm.exits)
	if exits == 0:
		return _blocked(consulted)
	_path_put_word(STEP_SCRATCH, exits)
	var grid := rd16(GRID_ADDRESS)
	var row_cell := _path_word(grid + int(arm.row) * rd16(GRID_ROW_STRIDE))
	_path_put_word(GRID_ROW_ADDRESS, row_cell)
	var target := _tile_at_grid_address(row_cell)
	_path_put_word(TILE_BACKUP, target)
	consulted = _class_of_record(target)
	_path_put_word(TILE_CLASS_TEMP, consulted)
	var entry := rom16(VERTICAL_ENTRY_TABLE + consulted) & exits
	if entry == 0:
		return _blocked(consulted)
	if entry & int(arm.straight_bit):
		_bump_word(CELL_ROW_CLASS, int(arm.row))
		_path_put_word(GRID_ADDRESS, row_cell)
		return _commit_step(int(arm.straight_code), consulted)
	for slide in arm.slides:
		if not (entry & int(slide.bit)):
			continue
		# a selected slide is decided alone: when it fails the other one is not tried
		var side_cell: int = 2 * int(slide.side)
		consulted = _class_of_record(_tile_at_grid_address(grid + side_cell))
		var side_exit := rom16(TILE_EXIT_TABLE + consulted) & int(slide.side_exit)
		if side_exit == 0:
			return _blocked(consulted)
		_path_put_word(STEP_SCRATCH, side_exit)
		consulted = _class_of_record(_tile_at_grid_address(row_cell + side_cell))
		if (rom16(VERTICAL_ENTRY_TABLE + consulted) & side_exit) == 0:
			return _blocked(consulted)
		_bump_word(CELL_ROW_CLASS, int(arm.row))
		_path_put_word(GRID_ADDRESS, row_cell)
		return _commit_step(int(slide.code), consulted)
	return _blocked(consulted)


## Right or left: the neighbouring cell's class names which entries it grants; the first granted one (in the arm's
## order) decides the step code, and the column moves by one cell.
func _probe_sideways(arm: Dictionary) -> Dictionary:
	var consulted := rd16(TILE_NEXT_CLASS)
	var exits := rom16(TILE_EXIT_TABLE + consulted) & int(arm.exits)
	if exits == 0:
		return _blocked(consulted)
	_path_put_word(STEP_SCRATCH, exits)
	var grid := rd16(GRID_ADDRESS)
	var neighbour := _tile_at_grid_address(grid + 2 * int(arm.side))
	_path_put_word(TILE_BACKUP, neighbour)
	consulted = _class_of_record(neighbour)
	_path_put_word(TILE_CLASS_TEMP, consulted)
	var entry := rom16(ORTHOGONAL_ENTRY_TABLE + consulted) & exits
	for choice in arm.entries:
		if entry & int(choice[0]):
			_path_put_word(GRID_ADDRESS, grid + 2 * int(arm.side))
			_bump_word(CELL_POSITION, int(arm.side))
			return _commit_step(int(choice[1]), consulted)
	return _blocked(consulted)


## A diagonal: the leaving cell, the cell beside it, the cell above or below it and the cell entered must all grant
## the arm's bit through their own tables.
func _probe_diagonal(arm: Dictionary) -> Dictionary:
	var bit: int = int(arm.bit)
	var side_cell: int = 2 * int(arm.side)
	var consulted := rd16(TILE_NEXT_CLASS)
	if not (rom16(TILE_EXIT_TABLE + consulted) & bit):
		return _blocked(consulted)
	var grid := rd16(GRID_ADDRESS)
	consulted = _class_of_record(_tile_at_grid_address(grid + side_cell))
	if not (rom16(DIAGONAL_HORIZONTAL_TABLE + consulted) & bit):
		return _blocked(consulted)
	var row_cell := _path_word(grid + int(arm.row) * rd16(GRID_ROW_STRIDE))
	_path_put_word(GRID_ROW_ADDRESS, row_cell)
	consulted = _class_of_record(_tile_at_grid_address(row_cell))
	if not (rom16(DIAGONAL_VERTICAL_TABLE + consulted) & bit):
		return _blocked(consulted)
	var target := _tile_at_grid_address(row_cell + side_cell)
	_path_put_word(TILE_BACKUP, target)
	consulted = _class_of_record(target)
	_path_put_word(TILE_CLASS_TEMP, consulted)
	if not (rom16(DIAGONAL_CELL_TABLE + consulted) & bit):
		return _blocked(consulted)
	_bump_word(CELL_POSITION, int(arm.side))
	_bump_word(CELL_ROW_CLASS, int(arm.row))
	_path_put_word(GRID_ADDRESS, row_cell + side_cell)
	return _commit_step(int(arm.code), consulted)


# ------------------------------------------------------------------------------------------------ the planner

## 8F:A47B - the track planner: age the track, restart a full list, draw and extend the route toward the goal, then
## rebuild the turn records. The overflow outcome the game hands in (the caller's loop keeps it) goes in and the one
## the round leaves comes back; the routine itself is entity_loop/loop.gd's `run_planner`, named here by its address.
func planner_round(overflow_in: bool) -> bool:
	return run_planner(overflow_in)
