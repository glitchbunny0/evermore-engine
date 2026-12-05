## pass_entries.gd - thin entries of the bind_none cards over the frame-logic pass host (mission port-221).
##
## Each function is the entry of one head on the pass host's memory: it reads the call's arguments from the cells and
## registers the original takes them in, then calls the readable routine that already models the head (pass/small.gd,
## pass/hud.gd). Nothing is copied.
extends "res://engine/pass/pass_host.gd"

const Small = preload("res://engine/pass/small.gd")

const DP_BLEND_WEIGHT := 0x12      # the blend's weight
const DP_BLEND_COUNT := 0x14       # how many colours
const DP_BLEND_SOURCE := 0x26      # long pointers: the source colours, the colours blended toward, the output
const DP_BLEND_TOWARD := 0x2A
const DP_BLEND_OUT := 0x2E


## One long pointer kept in the direct page: the 24-bit address at the cell.
func _dp_pointer(cell: int) -> int:
	return rd8(0x7E0000 | cell) | (rd8(0x7E0000 | (cell + 1)) << 8) | (rd8(0x7E0000 | (cell + 2)) << 16)


## 90:D36F - the colour blend: the count, the weight and the three long pointers come from the direct page, the
## blend itself is pass/small.gd's pass_blend.
func blend_colours() -> void:
	Small.pass_blend(self, rd16(0x7E0000 | DP_BLEND_COUNT), rd16(0x7E0000 | DP_BLEND_WEIGHT),
		_dp_pointer(DP_BLEND_SOURCE), _dp_pointer(DP_BLEND_TOWARD), _dp_pointer(DP_BLEND_OUT))


## 8C:B3C3 - fill the map rectangle in the direct page (x dp $02, y dp $04, width dp $06, height dp $08) with the tile
## word in A: hud.gd's rectangle fill (the ports in the system bank, as the routine's callers have them).
func fill_map_rectangle(tile: int) -> void:
	hud_fill_map_rect(get16(0x02), get16(0x04), get16(0x06), get16(0x08), tile & 0xFFFF, 0x80)


## 8C:B3AD - the same fill with the blank-tile word the HUD uses.
func fill_map_rectangle_blank() -> void:
	fill_map_rectangle(0x23FF)

