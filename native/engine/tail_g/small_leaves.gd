## small_leaves.gd - two small pure routines of the 80 bank (mission port-228, tail G).
##
## 80:AE77 decides which of four directions a displacement points to, and 80:B172 is the name word check the name
## screen runs when a name is confirmed. Both run over the shared memory host; neither is wired into the engine's
## dispatch: the recorded-call check drives these entries over the fixed sessions' calls (the name screen keeps its
## own word check, chain/name_screen.gd word_check, for the playthrough).
extends "res://engine/entity/memory_host.gd"

const DIR_DX := 0x02                   # direct page: the displacement's first word (horizontal)
const DIR_DY := 0x04                   # direct page: the displacement's second word (vertical)

const NAME_POINTER := 0x22             # direct page: the name's offset in its bank
const NAME_BANK := 0x24                # direct page: the name's bank
const NAME_WORD_CAPITAL_AT := 0x80B185 # the word's k-th letter is matched by two compare-immediate sites, 18 bytes apart
const NAME_WORD_SMALL_AT := 0x80B18A
const NAME_WORD_STRIDE := 18
const NAME_COMPARE_IMMEDIATE := 0xC9
const NAME_FLAGS := 0x7E22E9           # the word's flag word (bit $20 is set by a whole match)
const NAME_FLAG := 0x0020


## the 16-bit compare's sign flag: bit 15 of a - b
func _below_sign(a: int, b: int) -> bool:
	return ((a - b) & 0x8000) != 0


## 80:AE77 - the direction code of the displacement (dp $02, dp $04): 0 when the vertical part is negative and wins,
## 4 and 8 the two middle codes, 12 when the horizontal part is negative and wins. Each side tests the signs, folds a
## negative value to its magnitude and compares it with the other. Returns the code (the original leaves it in A).
func direction_code_of_displacement() -> int:
	var dx := rd16(DIR_DX)
	var dy := rd16(DIR_DY)
	if (dy & 0x8000) == 0:
		if (dx & 0x8000) == 0:
			return 8 if _below_sign(dx, dy) else 4
		var magnitude := (~((dx - 1) & 0xFFFF)) & 0xFFFF
		return 8 if _below_sign(magnitude, dy) else 12
	if (dx & 0x8000) == 0:
		var negated := (~((dx - 1) & 0xFFFF)) & 0xFFFF
		return 4 if _below_sign(negated, dy) else 0
	return 12 if _below_sign(dx, dy) else 0


## the word's letters as [capital, small] pairs, each the 16-bit operand after a compare opcode at the sites
func _name_word_letters() -> Array:
	var pairs: Array = []
	while true:
		var capital_at: int = NAME_WORD_CAPITAL_AT + NAME_WORD_STRIDE * pairs.size()
		var small_at: int = NAME_WORD_SMALL_AT + NAME_WORD_STRIDE * pairs.size()
		if rom8(capital_at) != NAME_COMPARE_IMMEDIATE or rom8(small_at) != NAME_COMPARE_IMMEDIATE:
			return pairs
		pairs.append([rom16(capital_at + 1) & 0xFF, rom16(small_at + 1) & 0xFF])
	return pairs


## 80:B172 - the name word check: from each position of the name (offset dp $22 in the bank dp $24) the letters are
## matched against the routine's word, capital or small; a zero byte ends the search (nothing is set), a whole match
## sets bit $20 of 7E:22E9.
func name_contains_the_word() -> void:
	var bank := rd8(NAME_BANK)
	var start := rd16(NAME_POINTER)
	var word := _name_word_letters()
	var at := start
	while true:
		var k := 0
		while k < word.size():
			var letter := rd8((bank << 16) + at + k)
			if letter == 0:
				return
			if letter != int(word[k][0]) and letter != int(word[k][1]):
				break
			k += 1
		if k == word.size():
			wr8(NAME_FLAGS, rd8(NAME_FLAGS) | NAME_FLAG)
			return
		at = (at + 1) & 0xFFFF
