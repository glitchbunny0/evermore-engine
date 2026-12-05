## object_bank.gd — four small entries of the object bank over the object pass host (mission port-224, tail C):
## the boy's idle countdown draw, taking an object off the free list, and the two animation handlers of the
## object types that stand and that follow (the dog).
##
## Each function is the readable entry of one head. The routines under them are the engine's own: the random step
## (80:859B, a named event the host runs natively on its state cells), the animation steps of the object pass
## (objpass/anim.gd, whose handler table 8F:CB75 names the two handlers below). Nothing is copied.
##
## Nothing here is wired into the engine's dispatch.
extends "res://engine/objpass/objpass.gd"

const FREE_LIST_HEAD := 0x3DE3        # the head of the free objects
const ACTIVE_LIST_FIRST := 0x3DE1     # the head of the objects in play
const LIST_LINK := 0x005E             # an object's link to the next one of its list
const OBJECT_STATE_FLAGS := 0x0010
const OBJECT_JUST_TAKEN := 0x0200     # the flag word of an object taken off the free list


## 8F:B23E - draw the boy's idle countdown: a random word cut to 11 bits plus $4B0 (and the draw's carry) goes to
## the idle countdown cell 7E:1466. The draw takes the carry the caller has at the entry.
func draw_idle_countdown(carry_in: bool) -> void:
	var timer: Array = anim_random_draw(0x8FB23E, carry_in)
	anim_put_word(anim_IDLE_COUNTDOWN, (int(timer[0]) & 0x07FF) + 0x04B0 + (1 if timer[1] else 0))


## 8F:B26F - take the first object off the free list (head 7E:3DE3) and make it the first object in play (head
## 7E:3DE1): the free list moves on to the object's link, the object links to the old first one, its flag word
## becomes $0200. Returns X (the object taken, zero when none is free) and Y (the object, or the entry Y when
## none is free); dp $4C names the object taken.
func take_free_object(entry_y: int) -> Array:
	var taken := anim_word(FREE_LIST_HEAD)
	if taken == 0:
		return [0, entry_y]
	anim_put_word(0x004C, taken)
	anim_put_word(FREE_LIST_HEAD, anim_field(taken, LIST_LINK))
	anim_put_field(taken, LIST_LINK, anim_word(ACTIVE_LIST_FIRST))
	anim_put_word(ACTIVE_LIST_FIRST, taken)
	anim_put_field(taken, OBJECT_STATE_FLAGS, OBJECT_JUST_TAKEN)
	return [taken, taken]


## 8F:D03D - the animation handler of the object type that follows (the dog), for the object in Y: the dog as the
## leader leads, otherwise it keeps to the boy, goes its own way when down, paces, attacks the target it has or
## goes for its goal (the engine's anim_dog, 8F:CB75's entry for this type).
func animate_follower(slot: int) -> void:
	anim_dog(slot)


## 8F:D714 - the animation handler of the object type that stands (type 2): it takes the stand animation
## (90:828E).
func animate_stander() -> void:
	anim_set_stand_animation()
