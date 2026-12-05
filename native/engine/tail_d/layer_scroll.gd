## layer_scroll.gd — the background-layer scroll pair (mission port-225, tail D).
##
## The 90:D529 / 91:C49D component: the object scripts scroll background layers through the per-layer byte
## tables at $1374 (the scroll row), $13D4 (the layer's flag byte), $13F4 (its speed) and $13B4 / $1394 (its
## step accumulator, one per direction). The setter 90:D529 runs on the caller's direct-page arguments; the
## script command 91:C49D reads its three words out of the script and hands them over, writing the argument
## cells dp $02 / $04 / $06 / $08 first as the original does.
##
## Nothing here is wired into the engine's dispatch: the recorded-call check drives these entries. They run
## over the shared memory host on their own.
extends "res://engine/hub/helpers.gd"

const WRAM := 0x7E0000
const SCRIPT_BANK := 0x910000
const LAYER_ROWS := 0x1374
const LAYER_STEP_DOWN := 0x1394
const LAYER_STEP_UP := 0x13B4
const LAYER_FLAGS := 0x13D4
const LAYER_SPEED := 0x13F4


## 90:D529 - set the scroll of background layer dp $02 (the layer byte, bit $10 forced on) to the row dp $04:
## the row byte (the layer byte tripled plus dp $04 plus the shift chain's carry) lands in the layer's $1374
## entry and the flags byte dp $08 in its $13D4 entry — a layer whose $13D4 entry is zero, or whose $1374 entry
## already holds the row, is reused as it is; otherwise the layer above is tried the same way and, both busy,
## the layer below. A flags byte with bit 7 set scrolls downward: the speed entry takes the flags byte's
## magnitude, dp $06 lands in $1394 and $13B4 clears; otherwise the speed entry takes dp $08 itself, dp $06
## lands in $13B4 and $1394 clears.
func set_layer_scroll(layer: int, row: int, rate: int, flags: int) -> void:
	var wide := (layer | 0x0010) & 0xFFFF
	var index := wide & 0xFF
	var shifted := (wide << 3) & 0xFF
	var target := (shifted + (row & 0xFF) + ((wide >> 5) & 1)) & 0xFF
	var slot := index
	if rd8(WRAM | ((LAYER_FLAGS + slot) & 0xFFFF)) != 0 and target != rd8(WRAM | ((LAYER_ROWS + slot) & 0xFFFF)):
		var above := (slot + 1) & 0xFF
		if target == rd8(WRAM | ((LAYER_ROWS + above) & 0xFFFF)) or rd8(WRAM | ((LAYER_FLAGS + above) & 0xFFFF)) == 0:
			slot = above
		else:
			slot = (slot - 2) & 0xFF
	store(WRAM | ((LAYER_ROWS + slot) & 0xFFFF), target, 1)
	store(WRAM | ((LAYER_FLAGS + slot) & 0xFFFF), flags & 0xFF, 1)
	if (flags & 0x80) != 0:
		store(WRAM | ((LAYER_SPEED + slot) & 0xFFFF), (-(flags & 0xFF)) & 0xFF, 1)
		store(WRAM | ((LAYER_STEP_DOWN + slot) & 0xFFFF), rate & 0xFF, 1)
		store(WRAM | ((LAYER_STEP_UP + slot) & 0xFFFF), 0, 1)
	else:
		store(WRAM | ((LAYER_SPEED + slot) & 0xFFFF), flags & 0xFF, 1)
		store(WRAM | ((LAYER_STEP_UP + slot) & 0xFFFF), rate & 0xFF, 1)
		store(WRAM | ((LAYER_STEP_DOWN + slot) & 0xFFFF), 0, 1)


## 91:C49D - the script command that scrolls a background layer: the 8-byte command at the record's cursor
## holds the row, the rate and the direction flags in its +$02, +$04 and +$06 words, the layer is the record's
## +$0C word, and the set-scroll 90:D529 runs with all four (the argument cells dp $02 / $04 / $06 / $08 take
## them first, as the original hands them to the callee).
func script_scroll_layer(record: int) -> void:
	var cursor := rd16(WRAM | (record + 0x14))
	store(WRAM | (record + 0x14), (cursor + 8) & 0xFFFF, 2)
	var row := rd16((SCRIPT_BANK + 0x0002 + cursor) & 0xFFFFFF)
	var rate := rd16((SCRIPT_BANK + 0x0004 + cursor) & 0xFFFFFF)
	var flags := rd16((SCRIPT_BANK + 0x0006 + cursor) & 0xFFFFFF)
	var layer := rd16(WRAM | (record + 0x0C))
	store(WRAM | 0x0002, layer & 0xFFFF, 2)
	store(WRAM | 0x0004, row & 0xFFFF, 2)
	store(WRAM | 0x0006, rate & 0xFFFF, 2)
	store(WRAM | 0x0008, flags & 0xFFFF, 2)
	set_layer_scroll(layer, row & 0xFF, rate & 0xFF, flags & 0xFF)
