## palette.gd — zone palette-change gate, colour-cycle slots, and the zone-fade gate.
extends "res://engine/mappass/edits.gd"

const PALETTE_GENERATION := 0x7E2437
const PALETTE_LOADED := 0x7E0F8C
const FADE_ENABLE := 0x7E150E
const CYCLE_DISABLE := 0x7E22EB
const CYCLE_RATE := 0x7E13D4
const CYCLE_TIMER := 0x7E13F4
const CYCLE_FORWARD := 0x7E1394
const CYCLE_BACKWARD := 0x7E13B4
const CYCLE_START := 0x7E1374
const CYCLE_STAGE := 0x6187


func palette_pass() -> void:
	if rd16(PALETTE_GENERATION) != rd16(PALETTE_LOADED):
		stop_arm(0x90CBC1, 0x90D043)
		return
	colour_cycles()
	fade_gate()


func fade_gate() -> void:
	if rd16(FADE_ENABLE) & 1:
		stop_arm(0x90D4AA, 0x90D4AD)


func colour_cycles() -> void:
	if rd16(CYCLE_DISABLE) & 1:
		return
	var slot := 0x1E
	while slot >= 0:
		var rate := rd16(CYCLE_RATE + slot)
		if rate != 0:
			if rate & 0x00FF:
				cycle_slot(slot)
			if rate & 0xFF00:
				cycle_slot(slot + 1)
		slot -= 2


## Age one half-slot; on expiry rotate its two colour runs and queue the staged colours.
func cycle_slot(slot: int) -> void:
	var timer := bump8(CYCLE_TIMER + slot, -1)
	if timer != 0:
		return
	var rate := rd8(CYCLE_RATE + slot)
	var forward := 0
	var backward := 0
	if not (rate & 0x80):
		put8(CYCLE_TIMER + slot, rate)
		forward = bump8(CYCLE_FORWARD + slot, 1)
		backward = bump8(CYCLE_BACKWARD + slot, -1)
		if backward == 0:
			put8(CYCLE_BACKWARD + slot, forward)
			put8(CYCLE_FORWARD + slot, 0)
			forward = 0
	else:
		put8(CYCLE_TIMER + slot, ((rate - 1) & 0xFF) ^ 0xFF)
		backward = bump8(CYCLE_BACKWARD + slot, 1)
		forward = bump8(CYCLE_FORWARD + slot, -1)
		if forward == 0:
			put8(CYCLE_FORWARD + slot, backward)
			put8(CYCLE_BACKWARD + slot, 0)
			backward = 0
	put16(SOURCE_BANK, 0x007E)
	var start := rd16(CYCLE_START + slot) & 0xFF
	put16(DEST_WORD, start)
	var source := wrap16(2 * (wrap16(start + rd16(CYCLE_BACKWARD + slot)) & 0xFF) + CYCLE_STAGE)
	put16(SOURCE_PTR, source)
	var count := rd16(CYCLE_FORWARD + slot) & 0xFF
	if count != 0:
		cgram_upload(2 * count)
	put16(DEST_WORD, wrap16(rd16(CYCLE_START + slot) + rd16(CYCLE_FORWARD + slot)) & 0xFF)
	put16(SOURCE_PTR, wrap16(2 * (rd16(CYCLE_START + slot) & 0xFF) + CYCLE_STAGE))
	count = rd16(CYCLE_BACKWARD + slot) & 0xFF
	if count != 0:
		cgram_upload(2 * count)


