## unpack_arms.gd - the asset decompressor's bit-stream entry and its fourteen shift arms (mission port-230, tail H).
##
## 8C:9C5E enters the format-3 unpack the engine's chain/boot_blocks.gd models (boot_decompress): the packed
## stream after its three-word header (dp $36/$38), the output dp $02/$04, the 4 KiB dictionary ring dp $08 with
## its end dp $0C, the bit position dp $0A and the token's reference word dp $12. The routine's two dispatch
## tables (8C:9DFB for the reference half, 8C:9E4D for the low half) land here as one entry per arm: each shifts
## the big-endian stream word a fixed count (the left shifts and the rotated right shifts of the original give
## the same bits once masked), hands the flow to the loop's tail, and one recorded call runs the rest of the
## stream to the routine's RTL. The published bytes go through the landed model's seam (boot_unpacked_byte), so
## the output, ring and wrap writes match the recording. Nothing here is wired into the engine's dispatch: the
## recorded-call check drives these entries.
extends "res://engine/chain/boot_blocks.gd"

var _u_cursor := 0        # the stream position in bytes (the original's Y index over the dp $2A pointer)
var _u_token := 0         # the token being assembled: the reference word dp $12 OR the stream's low bits


## 8C:9C5E - the format-3 unpack itself: the stream pointer (dp $36/$38, three past the header) and the output
## (dp $3A/$3C) seed the loop state (the ring at $A000, its end $B000, the bit position zero), then the token
## stream runs to its end word.
func unpack_bit_stream() -> void:
	boot_word("stream", (boot_read("packed_src") + 3) & 0xFFFF)
	boot_word("stream_bank", boot_read("packed_bank"))
	boot_word("output", boot_read("unpacked_dest"))
	boot_word("output_bank", boot_read("unpacked_bank"))
	boot_word("ring", boot_dictionary_start)
	boot_word("ring_end", boot_dictionary_end)
	boot_word("bits", 0)
	_u_cursor = 0
	unpack_run()


## 8C:9E0B - the token's reference half when the bit position is zero: the big-endian word at the cursor shifted
## up by one place (the first arm of the 8C:9DFB table) is the reference word dp $12; the loop then finishes the
## token and runs the stream to its end.
func reference_half_one(at: int) -> void:
	_reference_shift(1, at)
	_dispatch_token()
	if _apply_token():
		return
	unpack_run()


## 8C:9E12 - the token's reference half when the bit position is one: the word at the cursor shifted up by two
## (the table's second arm) is the reference word dp $12.
func reference_half_two(at: int) -> void:
	_reference_shift(2, at)
	_dispatch_token()
	if _apply_token():
		return
	unpack_run()


## 8C:9E1A - the token's reference half when the bit position is two: the word at the cursor shifted up by three
## (the table's third arm) is the reference word dp $12.
func reference_half_three(at: int) -> void:
	_reference_shift(3, at)
	_dispatch_token()
	if _apply_token():
		return
	unpack_run()


## 8C:9E23 - the token's reference half when the bit position is three: the word at the cursor shifted up by
## four (the table's fourth arm) is the reference word dp $12.
func reference_half_four(at: int) -> void:
	_reference_shift(4, at)
	_dispatch_token()
	if _apply_token():
		return
	unpack_run()


## 8C:9E2D - the token's reference half when the bit position is four: the word at the cursor rotated right by
## three and byte-swapped (the table's fifth arm) leaves, once masked, the reference word dp $12.
func reference_half_five(at: int) -> void:
	_reference_shift(5, at)
	_dispatch_token()
	if _apply_token():
		return
	unpack_run()


## 8C:9E37 - the token's reference half when the bit position is five: the word at the cursor rotated right by
## two and byte-swapped (the table's sixth arm) leaves, once masked, the reference word dp $12.
func reference_half_six(at: int) -> void:
	_reference_shift(6, at)
	_dispatch_token()
	if _apply_token():
		return
	unpack_run()


## 8C:9E40 - the token's reference half when the bit position is six: the word at the cursor rotated right by
## one and byte-swapped (the table's seventh arm) leaves, once masked, the reference word dp $12.
func reference_half_seven(at: int) -> void:
	_reference_shift(7, at)
	_dispatch_token()
	if _apply_token():
		return
	unpack_run()


## 8C:9E65 - the token's low half when one bit of the word remains: the big-endian word at the cursor shifted
## down seven (the second arm of the 8C:9E4D table) is the token's low byte; with the reference word the loop
## applies the token and runs the stream to its end.
func token_low_one(at: int) -> void:
	_token_shift(7, at)
	if _apply_token():
		return
	unpack_run()


## 8C:9E6C - the token's low half when two bits of the word remain: the word at the cursor shifted down six
## (the table's third arm) is the token's low byte.
func token_low_two(at: int) -> void:
	_token_shift(6, at)
	if _apply_token():
		return
	unpack_run()


## 8C:9E74 - the token's low half when three bits of the word remain: the word at the cursor shifted down five
## (the table's fourth arm) is the token's low byte.
func token_low_three(at: int) -> void:
	_token_shift(5, at)
	if _apply_token():
		return
	unpack_run()


## 8C:9E7D - the token's low half when four bits of the word remain: the word at the cursor shifted down four
## (the table's fifth arm) is the token's low byte.
func token_low_four(at: int) -> void:
	_token_shift(4, at)
	if _apply_token():
		return
	unpack_run()


## 8C:9E87 - the token's low half when five bits of the word remain: the word at the cursor rotated right by
## three and byte-swapped (the table's sixth arm) leaves, once masked, the token's low byte.
func token_low_five(at: int) -> void:
	_token_shift(3, at)
	if _apply_token():
		return
	unpack_run()


## 8C:9E91 - the token's low half when six bits of the word remain: the word at the cursor rotated right by two
## and byte-swapped (the table's seventh arm) leaves, once masked, the token's low byte.
func token_low_six(at: int) -> void:
	_token_shift(2, at)
	if _apply_token():
		return
	unpack_run()


## 8C:9E9A - the token's low half when seven bits of the word remain: the word at the cursor rotated right by
## one and byte-swapped (the table's eighth arm) leaves, once masked, the token's low byte.
func token_low_seven(at: int) -> void:
	_token_shift(1, at)
	if _apply_token():
		return
	unpack_run()


# The shared body of the arms (the original's shared tails; no census head of their own).

## A reference arm's shift (8C:9CE9's tail): the big-endian word at `at` moved up by `count` places (the left
## shifts of the low-numbered arms and the rotate-and-swap of the high ones give the same bits once the
## reference word is masked) becomes the reference word dp $12; the bit position advances past it.
func _reference_shift(count: int, at: int) -> void:
	boot_word("reference_high", (boot_packed_word(at) << count) & 0xFF00)
	boot_word("bits", (boot_read("bits") + 1) & 0xFFFF)
	_u_cursor = (at + 1) & 0xFFFF
	if boot_read("bits") >= 9:                    # 8C:9CF1: the position folds back onto the table's range
		boot_word("bits", boot_read("bits") & 7)
		_u_cursor = (_u_cursor + 1) & 0xFFFF


## A low-half arm's shift (8C:9D03's tail): the big-endian word at `at` moved down by `right` places (the left
## shifts and the rotate-and-swap arms give the same bits once the low byte is masked) is the token's low half;
## the token is that OR the reference word.
func _token_shift(right: int, at: int) -> void:
	_u_token = ((boot_packed_word(at) >> right) & 0xFF) | boot_read("reference_high")
	boot_word("bits", boot_read("bits") & 7)
	_u_cursor = (at + 1) & 0xFFFF


## 8C:9CFE: the low-half arm the bit position chooses (the 8C:9E4D table's entry; the zero entry is the
## unshifted word).
func _dispatch_token() -> void:
	match boot_read("bits") & 0xFF:
		1: _token_shift(7, _u_cursor)
		2: _token_shift(6, _u_cursor)
		3: _token_shift(5, _u_cursor)
		4: _token_shift(4, _u_cursor)
		5: _token_shift(3, _u_cursor)
		6: _token_shift(2, _u_cursor)
		7: _token_shift(1, _u_cursor)
		_: _token_shift(8, _u_cursor)


## 8C:9D5E's tail: the token's high five bits name the dictionary record, its low four the length (plus two); a
## token whose high half is zero ends the stream. True when the stream ended.
func _apply_token() -> bool:
	if (_u_token >> 4) == 0:
		return true
	var wrapping := _u_token >= 0xFEE0
	var dictionary := (boot_dictionary_start - 1 + (_u_token >> 4)) & 0xFFFF
	var length := (_u_token & 0xF) + 2
	for _index in range(length):
		boot_unpacked_byte(rd8(boot_wram_expansion | dictionary), false, wrapping)
		dictionary = (dictionary + 1) & 0xFFFF
		if wrapping and dictionary == boot_read("ring_end"):
			dictionary = boot_dictionary_start
	return false


## 8C:9C92 - the unpack loop: the mask table's word for the bit position tests the stream word's control bit; a
## set bit publishes the next eight bits as a literal byte, a clear bit dispatches the reference arm the
## position chooses (the arms above) and the token that follows it.
func unpack_run() -> void:
	while errors.is_empty():
		var bit := boot_read("bits")
		boot_word("mask", rom16(int(boot_table.bit_masks) + bit * 2))
		var word := boot_packed_word(_u_cursor)
		if (word & boot_read("mask")) != 0:
			if bit >= 8:                          # 8C:9CAC: the position folds back before the literal's read
				bit &= 7
				boot_word("bits", bit)
				_u_cursor = (_u_cursor + 1) & 0xFFFF
			word = boot_packed_word(_u_cursor)
			var value := (word >> (7 - bit)) & 0xFF
			boot_word("bits", (boot_read("bits") + 1) & 0xFFFF)
			_u_cursor = (_u_cursor + 1) & 0xFFFF
			boot_unpacked_byte(value, true, false)
			continue
		if bit == 7:                              # 8C:9D16: the whole-word reference, then the walk's step
			boot_word("reference_high", (word << 8) & 0xFF00)
			boot_word("bits", boot_read("bits") + 1)
			_u_cursor = (_u_cursor + 1) & 0xFFFF
			_u_token = (boot_packed_word(_u_cursor) & 0xFF) | boot_read("reference_high")
			_u_cursor = (_u_cursor + 2) & 0xFFFF   # 9D5B's INY and the tail 9D0C's: the walk reads one word further
			boot_word("bits", boot_read("bits") & 7)
			if _apply_token():
				return
			continue
		if bit > 7:                               # 8C:9CDE: the position folds back onto the table's range
			boot_word("bits", bit & 7)
			_u_cursor = (_u_cursor + 1) & 0xFFFF
			bit &= 7
		_reference_shift(bit + 1, _u_cursor)
		_dispatch_token()
		if _apply_token():
			return
