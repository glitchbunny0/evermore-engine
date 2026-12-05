## tail_f/fade_task_steps.gd — the screen-fade task handlers of the sprite task list (mission port-227).
##
## The sprite task list (90:D5xx, engine/sprites/tasks.gd) runs one handler per slot step; five of its handlers
## are the screen fade's: the stop step that hands the carry back clear, the fade to the slot's colour, to black,
## to white, and the rate flip that turns a fade around. Each head is one readable function named by what it does,
## calling the task list's own models of the fade cells; each hands back the carry the task driver reads (set =
## the driver goes on to the next step, clear = the task waits).
##
## Nothing here is wired into the playthrough; the recorded-call check drives these entries over the task host.
extends "res://engine/sprites/tasks.gd"


## 90:D6B0 - the task step that waits: nothing changes and the carry is handed back clear.
func fade_step_wait() -> bool:
	return false


## 90:D6B2 - the fade to the slot's colour (the slot's offset in Y). The task list's fade_to_slot_colour runs; the
## carry comes back set.
func fade_step_to_slot_colour(slot: int) -> bool:
	fade_to_slot_colour(slot)
	return true


## 90:D6E7 - the fade to black. The task list's fade_to_black runs; the carry comes back set.
func fade_step_to_black() -> bool:
	fade_to_black()
	return true


## 90:D6F5 - the fade to white. The task list's fade_to_white runs; the carry comes back set.
func fade_step_to_white() -> bool:
	fade_to_white()
	return true


## 90:D706 - turn the fade around: the fade rate word becomes minus sixteen, so the blend runs back toward its start;
## the carry comes back set.
func fade_step_reverse() -> bool:
	put16(FADE_RATE, 0xFFF0)
	return true
