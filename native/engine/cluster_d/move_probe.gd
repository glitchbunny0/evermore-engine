## move_probe.gd — the movement family of the walk step (mission port-214, cluster D).
##
## The second closed component: the collision probe of the entity step 8F:ADF7 and its callees. The entity at
## dp $4C (Y at the probe's entry) steps by dp $1A/dp $1C toward the probe point dp $46/$48; the probe asks the
## map in the probe's order: the grid cell of the point (90:981A), the cell's walk class against the entity's
## (8F:A8F7), the tile's shape over the bank-$90 shape tables (90:9566), and the other entity slots against
## the point (8F:B41E). The probe hands the verdict back in the carry; the step then commits the position
## (8F:C279), blocks, or slides.
##
## Each function below is the readable entry of one head over the entity host this file extends
## (entity/dispatch8f/walk_probe.gd and the chain under it: the entity loop, the path follower, the movement
## system and its memory host). The lower routines are the same code the engine runs elsewhere — the grid cell
## 90:981A (map_tile_at), the rectangle test 90:954A (point_in_shape_rect), the tile class 90:9DED, the walk
## class 8F:A8C5 — nothing is copied here. The multiplies of the cell lookup and the shape walk go through the
## memory host's hardware seam ($4202/$4203 -> $4216), the seam the census's hardware-writer flags name.
##
## Nothing here is wired into the engine's dispatch: the recorded-call check drives these entries; the scene
## change keeps its own path over the same routines (scene/scene_change.gd).
extends "res://engine/dispatch8f/walk_probe.gd"


## 8F:A8F7 - is the tile word A walkable for the entity's class dp $44: a layered tile ($2040) merges its
## class in and is walkable; otherwise the tile's class bits $30 must agree with dp $44's (a differing layer
## bit $40 updates dp $44 to the tile's class and walks). Carry set = the point is walkable.
func tile_word_walkable(tile: int) -> bool:
	return tile_is_walkable(tile & 0xFFFF)


## 90:9566 - is the tile at the probe point dp $46/$48 free for the entity at dp $4C: the point must lie in
## the area's rectangle, then the leading edge is tested against the shape tables 90:97DA / 90:97FA of the
## cell's class and its right neighbour, walking a row up while the shape reaches. Carry set = free.
func tile_shape_area_free() -> bool:
	return tile_shape_is_free(rd16(DP_CURRENT_SLOT))


## 8F:B41E - are the other entity slots clear of the probe point dp $46/$48 for the entity at dp $4C: a caller
## below the player base tests the dog slot (when the touch word $4F61 is set) and the boy slot; every other
## caller walks the active list from $3DDF and tests each pooled slot. A slot whose type size (the word at
## 8E:000D by its type) is zero never blocks; a touch pops the frame and ends the probe with carry clear.
## Carry set = no slot touches the point.
func other_slots_clear() -> bool:
	return other_entities_are_clear(rd16(DP_CURRENT_SLOT))


## 8F:AEF9 - the collision probe at dp $46/$48 for the entity in Y: the entity's class dp $44 is taken from
## +$18, then the map is asked in the probe's order (the flags +$10 pick the arms): the cell's class only
## (bit $0800), the area rectangle then the class (bit $0400), the cell's walkability, the tile's shape and
## the other slots (the plain arm). Carry set = the point is free; Y comes back as the slot dp $4C.
func collision_probe(slot: int) -> Dictionary:
	var free := collision_is_free(slot, 0)
	return {"carry": free, "y": rd16(DP_CURRENT_SLOT)}


## 8F:ADF7 - the movement step of the entity in Y: the full step dp $1A/dp $1C to dp $46/$48, then the axis
## steps and the corner slide, each through the collision probe 8F:AEF9; the first free point commits the
## position (8F:C279), a blocked step sets +$12 bit 1 and the position of the slide, and a step with no
## displacement sets +$12 bit 0.
func movement_step(slot: int) -> void:
	try_movement_step(slot)
