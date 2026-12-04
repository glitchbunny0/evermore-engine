## leaves_a/dog_step.gd — the dog's diagonal walk step (mission port-202).
##
## 8F:AD82 is the diagonal-locked entry of the walk-step family 8F:AD02 (scene_change.gd `walk_step`): when the
## object's x and y words agree in their two-pixel parity (their xor's bit two clear), the shared walk tail
## 8F:ADF7 runs; otherwise the step is locked to the diagonal — the y word moves two pixels toward the sign of
## the step's x word (dp $1A), the cell diagonally beside the object and the cell straight ahead are probed
## (8F:AEF9 `walk_check`), and the first open one places the object (8F:C279 `entity_position`); both blocked,
## the object's walk-blocked flag (+$12 bit zero) is set.
##
## Nothing here is wired into the playthrough: the entry runs over the scene host (scene/scene_change.gd, its
## own WRAM image) like the scene change's other steps; the recorded-call check drives it.
extends "res://engine/scene/scene_change.gd"

const STEP_X := 0x1A                     # the step vector: x word at dp $1A, y word at dp $1C
const STEP_Y := 0x1C
const DIAGONAL_STEP := 2                 # the diagonal lock moves y two pixels
const PARITY_BIT := 0x0004               # the two-pixel parity of the object's x and y words


## 8F:AD82 - the dog's diagonal step: the parity of the object's x and y words (their xor's bit two) decides —
## an even parity falls through to the shared walk tail, an odd one locks the step to the diagonal: y moves two
## pixels toward the sign of the step's x word (minus two when the x word is negative), the candidate cell
## beside the object is probed, then the cell straight ahead in the step's direction, and the first open one
## places the object; both blocked set the walk-blocked flag.
func dog_diagonal_step() -> void:
	var yy: int = r16(0x4C)
	var parity := (r16(yy + 0x1A) ^ r16(yy + 0x1C)) & PARITY_BIT
	if parity == 0:
		_walk_tail()
		return
	var step_x := r16(STEP_X)
	if (step_x & 0x8000) != 0:
		w16(STEP_Y, (-DIAGONAL_STEP) & 0xFFFF)
	elif step_x == 0:
		_walk_tail()
		return
	else:
		w16(STEP_Y, DIAGONAL_STEP)
	w16(0x46, r16(yy + 0x1A))
	w16(0x48, (r16(yy + 0x1C) + r16(STEP_Y)) & 0xFFFF)
	if walk_check():
		entity_position()
		return
	w16(0x46, (r16(yy + 0x1A) + step_x) & 0xFFFF)
	w16(0x48, r16(yy + 0x1C))
	if walk_check():
		entity_position()
		return
	_walk_blocked()
