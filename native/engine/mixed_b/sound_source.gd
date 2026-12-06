## sound_source.gd — the sound-data source pointer steps of the sound uploader (mission port-241, mixed set B).
##
## The uploader that sends sound blocks to the sound processor (8C:8387) reads its data through a long pointer in the
## direct page ($A0 offset, $A2 bank) with the offset in Y. The data sits in the upper halves of its banks, so when the
## offset passes $FFFF it goes on at $8000 of the next bank. These two steps move the offset on by one or two bytes.
##
## They run over the mode host the uploader's chain runs on. Nothing here is wired into the playthrough.
extends RefCounted

const WRAM := 0x7E0000
const DP_SOURCE_BANK := 0xA2         # the bank byte of the source pointer ($A0/$A1 offset, $A2 bank)
const BANK_UPPER_HALF := 0x8000      # where the offset goes on in the next bank

var h


func _init(host) -> void:
	h = host


## 8C:8494 - step the source one byte: the offset (Y) moves on by one; past the end of the bank it goes on at $8000
## and the bank byte $A2 moves on. Returns the new offset (Y).
func step_source_byte(offset: int) -> int:
	var next := (offset + 1) & 0xFFFF
	if next == 0:
		h.wr8(WRAM | DP_SOURCE_BANK, (h.rd8(WRAM | DP_SOURCE_BANK) + 1) & 0xFF)
		next = BANK_UPPER_HALF
	return next


## 8C:848C - step the source two bytes (the one-byte step twice, the bank moving on where either crosses the end of
## a bank). Returns the new offset (Y).
func step_source_word(offset: int) -> int:
	return step_source_byte(step_source_byte(offset))
