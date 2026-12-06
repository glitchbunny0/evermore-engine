## mixed_c/sprite_task_entries.gd — the sprite task list and its task steps, entered by address (mission port-242,
## mixed set C).
##
## The frame-logic pass's task-list builder (90:D800) walks the four task slots, runs each slot's program step
## through its handler table and then moves the screen fade; the readable bodies live in sprites/tasks.gd (the
## task programs, the piece animation and the fade arithmetic). This file gives each of the set's task routines its
## own doc-headed entry, named by what it does, the way the original's callers enter them: the task slot in Y for
## the per-slot steps, nothing for the builder and the fade blend. Nothing here is wired into the playthrough; the
## recorded-call check drives these entries over the sprite pipeline this file extends.
extends "res://engine/sprites/tasks.gd"


## 90:D2C9 - blend the fade colour: the start and target colours (dp $16 / $18) mixed per channel at the fade
## position (dp $12) on the hardware multiplier; the blended colour word is the result (A). The body is the
## pipeline's colour_blend.
func blend_fade_colour() -> int:
	return colour_blend() & 0xFFFF


## 90:D76C - draw one sprite task: the slot's pieces (count at +$ED0, spacing at +$ED1) placed from the task's
## anchor with their fall offsets, each frame looked up in the task frame table and requested for the frame.
## The body is the pipeline's draw_task.
func draw_sprite_task(slot: int) -> void:
	draw_task(slot & 0xFFFF)


## 90:D70E - the odd-frame step of a falling-piece task: on frames the odd-step switch ($0B19 bit 0) leaves off,
## the slot's piece spacing grows by one first; then every piece falls (its fall speed counts down and moves
## the piece), the slot is drawn (90:D76C) and the program goes on (carry clear). The body is the pipeline's
## step_sprite_task with the odd step.
func step_falling_task_odd(slot: int) -> void:
	step_sprite_task(slot & 0xFFFF, true)


## 90:D71C - the plain step of a falling-piece task: every piece falls (its fall speed counts down and moves the
## piece), then the slot is drawn (90:D76C). The body is the pipeline's step_sprite_task without the odd step.
func step_falling_task(slot: int) -> void:
	step_sprite_task(slot & 0xFFFF, false)


## 90:D755 - the held step of a sprite task: on even frames the slot's hold count runs down, and when it passes
## zero the task's program word clears (the task ends); otherwise the slot is drawn (90:D76C). The body is the
## pipeline's step_held_task.
func step_held_sprite_task(slot: int) -> void:
	step_held_task(slot & 0xFFFF)


## 90:D800 - the sprite task list of one frame: each of the four task slots with a program runs its program's
## steps (a step whose delay ran out loads the next program word and its handler), then the fade position moves
## by its rate within 0..$100 and a changed blend colour is queued for the colour upload. The body is the
## pipeline's build_task_list.
func build_sprite_task_list() -> void:
	build_task_list()
