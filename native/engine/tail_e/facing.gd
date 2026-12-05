## facing.gd — the object-pass leaves of the not-readable tail E (mission port-226).
##
## Three small routines that run over the object-pass host (objpass/objpass.gd and the animation layer under it):
## the diagonal facing of a vector, the tail of the near-track acquire, and the object's strike on its target that
## faces diagonally. Each function below is the readable entry of one head; the lower routines (the track release,
## the engage, the field accessors) are the object pass's own code, not copied here.
##
## Nothing here is wired into the engine's dispatch: the recorded-call check drives these entries.
extends "res://engine/objpass/objpass.gd"


## 80:AE5B - the diagonal facing of the vector dp $02 (x) / dp $04 (y): both words negative = up-left ($0E),
## x negative and y not = down-left ($0A), y negative and x not = up-right ($02), neither = down-right ($06).
## Handed back in A.
func anim_diagonal_facing() -> int:
	var dx := anim_word(anim_DELTA_X)
	var dy := anim_word(anim_DELTA_Y)
	if anim_negative(dx):
		return 0x000E if anim_negative(dy) else 0x000A
	return 0x0002 if anim_negative(dy) else 0x0006


## 8F:9859 - the tail of 8F:9855 after the track acquire: X holds the track (its top bit set = the object has none,
## which the acquire's flag N reports). A track that was acquired gets the near-goal bit in its flags.
func anim_mark_near_track(track: int, none: bool) -> void:
	if none:
		return
	var flags := TRACK_BASE + TRACK_FLAGS + track
	anim_put_word(flags, anim_word(flags) | TRACK_NEAR_GOAL)


## 8F:DA06 - the object gives its track back, faces its target (+$24) diagonally by the vector dp $02/$04 and
## engages it (8F:DBC7); the sibling of the strike that faces on the four axes.
func anim_strike_diagonal(slot: int) -> void:
	anim_release_slot_track(slot)
	var target := anim_field(slot, anim_F_TARGET)
	anim_put_field(slot, anim_F_FACING, anim_diagonal_facing())
	anim_engage(slot, target)
