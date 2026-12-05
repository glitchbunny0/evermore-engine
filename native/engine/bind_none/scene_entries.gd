## scene_entries.gd - thin entries of the bind_none cards over the scene change host (mission port-221).
##
## Each function is the entry of one head, seated on the scene change's memory image (the call check's `setup`
## memory rule); it only reaches the readable routine that already models the head - the zone loader's tile
## animation walk - through the helper the scene change itself builds for it (`zl()`).
extends "res://engine/scene/scene_change.gd"


## 90:A146 - the zone's animated tiles: each slot's current frame from the table at the pointer in dp $A7, two $40-byte
## uploads to its VRAM tile (zone_loader's anim_tiles, called unchanged over this host).
func zone_animated_tiles() -> void:
	zl().anim_tiles()

