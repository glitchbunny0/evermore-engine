## flight_motion.gd - the flight scene's route point and world motion entries of the 80 bank (mission port-235,
## mixed set A).
##
## The flight scene (flight/flight.gd) already holds readable models of the world motion; each census head here gets
## its own entry over them: the velocity vectors from the heading, their accumulation by the speed, the integration
## into the world position and the fractions kept. The route point for the reverse half is written here from the
## original's branch law (the model's shortcut treats a progress word below one turn as the far end; the original
## interpolates there with the low byte). The entries run as helpers over the pass host, like the rest of the flight
## scene. Nothing here is wired into the engine's dispatch.
extends "res://engine/flight/flight.gd"


## The shared body of the two route-point entries (80:C308): each axis of the world position (7E:14AE / 14B0) from
## the route's endpoints (7E:0E76 / 0E77 from, 0E78 / 0E79 to) at `phase`. Phase zero is the start cell; a phase
## whose difference from one turn ($100) is not negative is the end cell; any other phase blends the endpoints by its
## low byte (the hardware multiplier's two 8-bit products: low x to, (256 - low) x from, the 256 wrapping to zero).
## The cell is in sixteenths, centred by 8, inside the 2048-unit world.
func route_point_at(phase: int) -> void:
	for axis in 2:
		var from_cell: int = byte(FROM_X + axis)
		var to_cell: int = byte(TO_X + axis)
		var point: int
		if phase == 0:
			point = from_cell << 4
		elif ((phase - 0x100) & 0x8000) == 0:
			point = to_cell << 4
		else:
			var low: int = phase & 0xFF
			point = ((low * to_cell + ((0x100 - low) & 0xFF) * from_cell) & 0xFFFF) >> 4
		put(WORLD_X + axis * 2, (point + 8) & 0x7FF)


## 80:C35E - the route point for the reverse half: on the route kind 4 (7E:0E72) the progress word (7E:0E74) is taken
## one turn back for the point and left as it was; every other kind uses the progress word as it is.
func route_point_reverse_half() -> void:
	var phase: int = word(PROGRESS)
	if word(SCENE_KIND) == 4:
		phase = (phase - 0x100) & 0xFFFF
	route_point_at(phase)


## 80:DB09 - one frame of world motion: the velocity vectors from the heading, their sum over the speed's whole
## steps, then the integration into the world position with the fractions kept (80:DB15, DB3B, DB73).
func world_motion_frame() -> void:
	move_world()


## 80:DB3B - the speed's whole steps (its magnitude's high byte) add the velocity vectors (7E:14A6 / 14A8) to the
## fraction accumulators (7E:14AA / 14AC); a speed of zero clears both accumulators.
func accumulate_steps() -> void:
	accumulate_velocity()


## 80:DB73 - the accumulators move the world position, against the travel direction when the speed is negative (the
## accumulators negated around the move and restored), then only their fractions stay.
func integrate_motion() -> void:
	integrate_velocity()


## 80:DBA5 - each accumulator's whole part (its magnitude's high byte) moves its world axis forward or back inside the
## 2048-unit world; a backward move leaves its distance in dp $16.
func move_by_accumulators() -> void:
	apply_velocity(false)


## 80:DBFC - each accumulator keeps its fraction: the low byte, sign-extended from the word's sign.
func keep_fractions() -> void:
	retain_fractions()
