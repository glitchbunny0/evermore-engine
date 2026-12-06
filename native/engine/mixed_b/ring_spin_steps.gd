## ring_spin_steps.gd — two entries into the middle of the ring's spins (mission port-241, mixed set B).
##
## The ring (ring/ring.gd) holds the spins whole: the opening spin 8E:B0CF and the spin toward the next entry
## 8E:AFF4. The original also enters each of them in the middle, once per frame of the spin: the opening spin at its
## radius step (8E:B12C) and the left spin where the frame's new angle is stored (8E:B0C0). Each function below is the
## readable entry of one of those heads; it runs the spin from that point to its end with the ring's own frame steps
## (the field scripts, the map step, the centre sprite, the icons, the frame end), as the whole spins do.
##
## Neither entry is registered with the recorded-call check (mission port-241): the opening spin's map step reaches a
## camera mode no readable routine holds on some recorded calls, and the left spin's sound sends wait on a sound port
## read whose value the recordings do not carry. Nothing here is wired into the playthrough.
extends "res://engine/ring/ring.gd"

const SPIN_RADIUS_STEP := 0x000A      # the opening shrinks by this a frame
const SPIN_RADIUS_REST := 0x002A      # the radius the ring rests at
const SPIN_RADIUS_LAST_FRAME := 0x0028
const SPIN_ANGLE_STEP := 4            # the ring turns this much a frame
const SPIN_LEFT_AGAIN := 0x0200       # Left pressed again (the pressed buttons word)


## The opening spin's radius step (the head 8E:B12C), entered with the radius ($0619) just read: the radius shrinks by
## 10; while it stays at or above $2A the ring turns back 4 and a frame is drawn (map step, icons, frame end), and the
## step comes again. Then the ring takes the cursor's angle, one more frame at radius $28, and it rests at $2A.
func open_spin_from_radius_step() -> void:
	var list := word(ring_LIST)
	while true:
		var radius := w16(word(ring_RADIUS) - SPIN_RADIUS_STEP)
		if negative(radius - SPIN_RADIUS_REST):
			break
		put(ring_RADIUS, radius)
		put(ring_ANGLE, (word(ring_ANGLE) - SPIN_ANGLE_STEP) & 0x00FF)
		map_step()
		if stopped():
			return
		place_icons()
		if stopped():
			return
		frame_end()
		if stopped():
			return
	put(ring_ANGLE, position_angle(word(list + ring_LIST_CURSOR), word(list + ring_LIST_COUNT)))
	put(ring_RADIUS, SPIN_RADIUS_LAST_FRAME)
	map_step()
	if stopped():
		return
	place_icons()
	if stopped():
		return
	frame_end()
	put(ring_RADIUS, SPIN_RADIUS_REST)


## The left spin from its angle store (the head 8E:B0C0): the frame's new angle (dp $12) becomes the ring's angle; then
## frames (field scripts, centre sprite, icons, frame end) with the angle 4 on each, until it comes within 4 of the
## target: the spin sound, and a further step when Left is pressed again, else the ring rests on the target angle.
func spin_back_from_angle_store() -> void:
	put(ring_ANGLE, word(ring_SCRATCH))
	while true:
		field_scripts()
		if stopped():
			return
		centre_sprite()
		if stopped():
			return
		place_icons()
		if stopped():
			return
		frame_end()
		if stopped():
			return
		var next_angle := (word(ring_ANGLE) + SPIN_ANGLE_STEP) & 0x00FF
		put(ring_SCRATCH, next_angle)
		var left := (next_angle - word(ring_TARGET)) & 0x00FF
		if negative(left - SPIN_ANGLE_STEP):
			sound(3)
			if word(ring_PRESSED) & SPIN_LEFT_AGAIN:
				spin_back_cursor_step(true)
			else:
				put(ring_ANGLE, word(ring_TARGET))
				return
		put(ring_ANGLE, word(ring_SCRATCH))
