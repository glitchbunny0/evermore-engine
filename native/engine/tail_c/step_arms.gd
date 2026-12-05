## step_arms.gd — the rightward step arm of the object bank's movement table and the contact test of one slot
## (mission port-224, tail C).
##
## The movement table (8F:AEC9) hands each walking direction to one arm; the arm for "right" sits at 8F:AD41 and
## is the only one of the eight the engine did not hold as an entry: it takes the entity's speed in A and the
## entity in Y, makes the step (dp $1A = speed, dp $1C = 0), lets a sliding tile bend it, and runs the movement
## step 8F:ADF7. The contact test of one slot (8F:B45C) is the body the slot walk 8F:B41E runs per other slot; it
## ends a call on a touch by popping its caller's frame (the call ends there; 8F:B4DD then runs the touch effect).
##
## Both entries run over the walk-probe host (cluster_d/move_probe.gd and the chain under it): the movement step,
## the corner slides and the collision probe are the readable routines of that chain. The contact the probe finds
## is a touch effect (8F:B4DD): `touch_between` is the chain's hook for it, and this class hands it to the
## readable effect routine in touch_effect.gd over the same memory.
##
## Nothing here is wired into the engine's dispatch: the scene's walk and the object pass keep their own entries.
extends "res://engine/cluster_d/move_probe.gd"

const TouchEffect = preload("res://engine/tail_c/touch_effect.gd")

## The slide each class of a sliding tile (the low nibble of the entity's tile word) asks for: the step bends by
## (dx, dy) and the movement step follows. The two corner-slide classes have their own routines and a class that
## only runs the movement step bends nothing.
const SLIDE_BEND := {
	0xADC7: [0, -2], 0xADCD: [1, -1], 0xADD3: [2, 0], 0xADD9: [1, 1],
	0xADDF: [0, 2], 0xADE5: [-1, 1], 0xADEB: [-2, 0], 0xADF1: [-1, -1],
}


## 8F:AD41 - the step arm for "right": the entity in Y steps `speed` pixels along x (dp $1A) and none along y
## (dp $1C). A step that is not already barred (+$12 bit 2 clear) on a sliding tile (+$3C bit 13) takes the slide
## the tile class names from the table 8F:AED9: the two corner classes try their slide first, the others bend the
## step by a pixel or two; then the movement step runs.
func step_right(speed: int, slot: int) -> void:
	_put_word(DP_STEP_X, speed)
	_put_word(DP_STEP_Y, 0)
	var tile := _entity(slot, SLOT_TILE)
	if not _entity(slot, SLOT_FLAGS_12) & 0x0004 and tile & SLIDE_FLAG:
		var slide := rom16(SLIDE_TABLE + 2 * (tile & 0x000F))
		if slide == 0xAD82 or slide == 0xAD63:
			if corner_slide(slot, slide == 0xAD82):
				return
		elif SLIDE_BEND.has(slide):
			var bend: Array = SLIDE_BEND[slide]
			_put_word(DP_STEP_X, rd16(DP_STEP_X) + bend[0])
			_put_word(DP_STEP_Y, rd16(DP_STEP_Y) + bend[1])
	movement_step(slot)


## 8F:B45C - does the slot Y touch the probe point dp $46/$48 for the entity at dp $4C: a slot whose type has no
## size never does; the combined reach is the slot's size plus the entity's (dp $16, kept at dp $18); the slot
## must be inside that reach in y (twice the distance), in x and in height (0x230, the entity's height is the
## word the slot walk keeps on its stack: the entity's +$1E) and of the same walk class (or a layered one); a
## contact that the entity already had (the two inside the reach before the move) is no new touch.
## Returns the carry the routine leaves and whether it ended as a touch (the caller's frame popped, the call
## over): the carry is the entry carry when the slot has no size, set when a distance reaches, clear otherwise.
func slot_touches_point(other: int, carry_in: bool) -> Dictionary:
	var moving := rd16(DP_CURRENT_SLOT)
	var other_size := rd16(TYPE_SIZE + _entity(other, SLOT_TYPE))
	if other_size == 0:
		return {"touched": false, "carry": carry_in}
	var reach: int = _add16(other_size, rd16(DP_CONTACT_SIZE))[0]
	_put_word(DP_COMBINED_SIZE, reach)
	if _at_least16(_w16(_distance16(_entity(other, SLOT_Y), rd16(DP_PROBE_Y)) * 2), reach):
		return {"touched": false, "carry": true}
	if _at_least16(_distance16(_entity(other, SLOT_X), rd16(DP_PROBE_X)), reach):
		return {"touched": false, "carry": true}
	if _at_least16(_distance16(_entity(other, SLOT_Z), _entity(moving, SLOT_Z)), 0x0230):
		return {"touched": false, "carry": true}
	var other_class := _entity(other, SLOT_WALK_CLASS)
	if not other_class & 0x0040:
		var difference := other_class ^ rd16(DP_WALK_CLASS)
		if difference != 0 and not difference & 0x0040:
			return {"touched": false, "carry": false}
	if _at_least16(_w16(_distance16(_entity(other, SLOT_Y), _entity(moving, SLOT_Y)) * 2), reach):
		return {"touched": true, "carry": true}
	if _at_least16(_distance16(_entity(other, SLOT_X), _entity(moving, SLOT_X)), reach):
		return {"touched": true, "carry": true}
	return {"touched": false, "carry": false}


## The contact of the entity `moving` with the slot `other` is a touch effect: the readable effect routine
## (8F:B4DD, touch_effect.gd) runs over this memory.
func touch_between(moving: int, other: int) -> void:
	var effect = TouchEffect.new()
	effect.adopt(self)
	effect.touch_effect(moving, other)
	adopt(effect)
