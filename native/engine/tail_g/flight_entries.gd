## flight_entries.gd - the flight scene's three small entry routines of the 80 bank (mission port-228, tail G).
##
## The scene's upload and friction routines are the readable models of flight/flight.gd; this file gives each census
## head its own entry over them (a helper over the pass host, like the rest of the flight scene): the staged source
## (dp $26 / $28) goes to the scene's store at once (characters to the high bytes, colours to colour 0), and the
## speed loses one friction step toward zero. The stores go through the model's port seam, so the recorded-call check
## compares the DMA and video-port stores. Nothing here is wired into the engine's dispatch.
extends "res://engine/flight/flight.gd"


## 80:C15B - the scene's character data (16 KiB from the staged source dp $26/$28) goes to the high bytes of the
## interleaved mode-seven store at VRAM word 0 (80:DD8B, the count $4000 in X; dp $2E cleared first).
func upload_scene_characters() -> void:
	upload_characters()


## 80:C17F - the scene's colours (512 bytes from the staged source dp $26/$28) go to colour 0 (80:85FA, the count
## $0200 in X; dp $2E cleared first).
func upload_scene_colours() -> void:
	upload_palette()


## 80:CF06 - the speed (7E:14B8) loses the friction step (7E:1482) toward zero and stops at zero: a positive speed
## falls, a negative one rises, the word wrapping the way the original's 16-bit subtraction does.
func speed_loses_friction() -> void:
	speed_friction()
