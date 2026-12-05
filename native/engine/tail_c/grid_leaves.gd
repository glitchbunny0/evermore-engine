## grid_leaves.gd — the nudges of a map cell and of the probe point (mission port-224, tail C).
##
## The map's grid is a table of word cells, a row after a row; the step 8F:0F48 holds is the row stride in bytes.
## Four leaves move a grid offset to the neighbouring cell (a row up or down, a cell left or right), four move
## the probe point (dp $46 = x, dp $48 = y) by the step the caller left in dp $12. Each leaf is a whole
## routine of the original, entered by a call from the map walks and the probes.
##
## Nothing here is wired into the engine's dispatch.
extends "res://engine/entity/memory_host.gd"

const ROW_STRIDE := 0x7E0F48          # the grid's row stride in bytes
const PROBE_X := 0x7E0046
const PROBE_Y := 0x7E0048
const PROBE_STEP := 0x7E0012          # the step the probe point moves by


## 8F:C30E - the grid offset A a row up: the row stride taken off. Returns the offset and the carry (set when the
## stride did not borrow).
func grid_offset_up(offset: int) -> Array:
	var stride := rd16(ROW_STRIDE)
	return [(offset - stride) & 0xFFFF, offset >= stride]


## 8F:C317 - the grid offset A one cell to the right: two bytes on.
func grid_offset_right(offset: int) -> int:
	return (offset + 2) & 0xFFFF


## 8F:C31C - the grid offset A a row down: the row stride added. Returns the offset and the carry out.
func grid_offset_down(offset: int) -> Array:
	var sum := offset + rd16(ROW_STRIDE)
	return [sum & 0xFFFF, sum > 0xFFFF]


## 8F:C325 - the grid offset A one cell to the left: two bytes back.
func grid_offset_left(offset: int) -> int:
	return (offset - 2) & 0xFFFF


## 8F:C34F - the probe point a step up: the step (dp $12) off its y (dp $48).
func probe_up() -> void:
	store(PROBE_Y, (rd16(PROBE_Y) - rd16(PROBE_STEP)) & 0xFFFF, 2)


## 8F:C35E - the probe point a step to the right: the step (dp $12) on its x (dp $46).
func probe_right() -> void:
	store(PROBE_X, (rd16(PROBE_X) + rd16(PROBE_STEP)) & 0xFFFF, 2)


## 8F:C36D - the probe point a step down: the step (dp $12) on its y (dp $48).
func probe_down() -> void:
	store(PROBE_Y, (rd16(PROBE_Y) + rd16(PROBE_STEP)) & 0xFFFF, 2)


## 8F:C37C - the probe point a step to the left: the step (dp $12) off its x (dp $46).
func probe_left() -> void:
	store(PROBE_X, (rd16(PROBE_X) - rd16(PROBE_STEP)) & 0xFFFF, 2)
