## windows_back.gd - the back sprite of the controller edit (mission port-228, tail G).
##
## 8D:9F06 stages the sprite's record, its place and its flags and ends in the sprite emit 80:9032; the controller
## edit's loop (ring/windows.gd controls_loop) runs the same emit with the same cells. Entry over the mode host.
## Nothing here is wired into the engine's dispatch.
extends "res://engine/ring/windows.gd"


## 8D:9F06 - the back sprite: the leave sprite's record, x $00C2, y $000E, flags $003A, emitted by 80:9032
## (dp $26/$28 the record, $02 / $04 the place, $06 the flags).
func controller_back_sprite() -> void:
	emit_sprite(win_LEAVE_SPRITE, 0x00C2, 0x000E, 0x003A)
