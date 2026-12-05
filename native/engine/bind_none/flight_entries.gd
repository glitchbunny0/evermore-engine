## flight_entries.gd - thin entries of the bind_none cards over the flight scene's helper (mission port-221).
##
## flight/flight.gd is a helper over the pass host; its mode-seven upload takes the transfer's parts as values, the
## original keeps them in X (the size) and the direct page (the VRAM word dp $2E, the long source pointer dp $26).
extends "res://engine/flight/flight.gd"


func _dp_long(cell: int) -> int:
	return h.rd8(0x7E0000 | cell) | (h.rd8(0x7E0000 | (cell + 1)) << 8) | (h.rd8(0x7E0000 | (cell + 2)) << 16)


## 80:DD8B - the upload to the high byte of the interleaved store: size in X, destination dp $2E, source dp $26.
func interleaved_high_upload(size: int) -> void:
	interleaved_upload(true, _dp_long(0x26), h.rd16(0x7E002E), size)
