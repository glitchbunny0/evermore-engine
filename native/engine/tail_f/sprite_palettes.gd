## tail_f/sprite_palettes.gd — the field sprites' palette reset (mission port-227).
##
## 90:CCD8 puts the field sprites' colour record into sprite colour row eight, points every character object whose
## palette bits ($0300 of its +$10 word) are set at that row, and frees the three palette slots. The ring
## (engine/ring/ring.gd) holds the readable model (reset_sprite_palettes) but asks the mode block table at its head
## whether the routine is set aside; this entry runs the same model with nothing refused, over the mode host.
##
## Nothing here is wired into the playthrough; the recorded-call check drives this entry over the mode host.
extends "res://engine/ring/ring.gd"


## No mode block is set aside here: the question the ring's routines ask at their heads is always "no".
func refused(_address: int) -> bool:
	return false


## 90:CCD8 - reset the field sprites' palettes: the colour record at 90:A8F0 into sprite colour row eight, every
## character object with palette bits set takes row eight, and the three palette slots free. The routine is the
## ring's reset_sprite_palettes, named here by its address.
func reset_field_sprite_palettes() -> void:
	reset_sprite_palettes()
