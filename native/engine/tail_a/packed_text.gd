## packed_text.gd — the nibble-packed text expansion loop of the text fetch (mission port-222, tail A).
##
## Packed text is read a nibble at a time from a long source pointer in dp $22..$24 and expanded into bytes of the
## text buffer in bank $7F. A nibble of 1..13 indexes a context table in bank $92: the byte just written (the
## context) times 14, plus the nibble, picks the next output byte; a nibble of 14 or 15 writes one or two bytes
## through the table's first entry of the context (each byte the next context); a nibble of zero is a literal byte:
## the whole next source byte when the nibble was the low half of the byte in hand, or the byte that straddles
## the two source bytes when it was the high half. A zero byte (from the table or a literal) ends the text and is
## written as its terminator. dp $02 says whether the high half of the byte in hand ($03) is still to be used.
##
## The expansion loop is entered at its top by the routine's own jumps; the function below is that loop as the
## original runs it from there: the context byte (the high byte of the accumulator) and the output index (Y) come in
## the registers, the rest from the direct page. It ends when the terminator has been written (the saved cells are
## then restored by the epilogue, which the recorded window does not reach).
##
## Nothing here is wired into the playthrough.
extends RefCounted

const WRAM_BANK_F := 0x7F0000       # the text buffer's bank
const CONTEXT_TABLE := 0x92A41E     # the context table: 14 entries per context byte
const CONTEXT_STRIDE := 14
const DP_HALF_PENDING := 0x02       # one: the high half of the byte in hand is still to be used
const DP_BYTE_IN_HAND := 0x03       # the source byte whose halves are being used
const DP_REPEAT := 0x04             # the nibble (or the repeat count below zero) in work
const DP_CONTEXT_STEP := 0x06       # twice the context byte, the table index's scratch
const DP_SOURCE := 0x22             # the long source pointer ($22 low, $23 high, $24 bank)
const LONG_REPEAT_BASE := 0x0E      # nibbles from here up repeat the context's first entry

var h


func _init(host) -> void:
	h = host


func _byte(cell: int) -> int:
	return h.rd8(0x7E0000 | cell)


func _put_byte(cell: int, value: int) -> void:
	h.wr8(0x7E0000 | cell, value & 0xFF)


## The source pointer moves on by one byte (the carry reaches the middle byte only).
func _next_source_byte() -> void:
	var low := (_byte(DP_SOURCE) + 1) & 0xFF
	_put_byte(DP_SOURCE, low)
	if low == 0:
		_put_byte(DP_SOURCE + 1, _byte(DP_SOURCE + 1) + 1)


## The source byte under the pointer.
func _source_byte() -> int:
	return h.rd8((_byte(DP_SOURCE + 2) << 16) | (_byte(DP_SOURCE + 1) << 8) | _byte(DP_SOURCE))


## The context table's byte for a context and a nibble (the index is 14 times the context plus the nibble).
func _table_byte(context: int, nibble: int) -> int:
	h.wr8(0x7E0000 | DP_CONTEXT_STEP, (context << 1) & 0xFF)
	h.wr8(0x7E0000 | (DP_CONTEXT_STEP + 1), (context << 1) >> 8)
	return h.rom8(CONTEXT_TABLE + context * CONTEXT_STRIDE + nibble)


## 8C:D160 - the expansion loop of the packed-text fetch from its top: `context` is the byte last written (the
## accumulator's high byte) and `out` the output index (Y); every byte goes to bank $7F at the index before the
## index steps on. Ends after the terminator is written.
func expand_packed_text(context: int, out: int) -> void:
	var last := context & 0xFF
	var at := out & 0xFFFF
	while true:
		var nibble: int
		if _byte(DP_HALF_PENDING) != 0:
			_put_byte(DP_HALF_PENDING, _byte(DP_HALF_PENDING) - 1)
			nibble = _byte(DP_BYTE_IN_HAND) >> 4
		else:
			_next_source_byte()
			_put_byte(DP_HALF_PENDING, _byte(DP_HALF_PENDING) + 1)
			var fresh := _source_byte()
			_put_byte(DP_BYTE_IN_HAND, fresh)
			nibble = fresh & 0x0F
		var produced := -1          # the byte written by this step
		var zero_ends := true       # a zero byte ends the text, except in the straddling literal
		if nibble == 0:
			if _byte(DP_HALF_PENDING) == 0:
				_next_source_byte()
				produced = _source_byte()
			else:
				# the byte that straddles the byte in hand and the next one
				var here := _source_byte()
				_next_source_byte()
				produced = (here >> 4) | ((_source_byte() & 0x0F) << 4)
				_put_byte(DP_BYTE_IN_HAND, _source_byte())
				zero_ends = false
		elif nibble < LONG_REPEAT_BASE:
			_put_byte(DP_REPEAT, nibble)
			produced = _table_byte(last, nibble)
		else:
			var repeats := nibble - LONG_REPEAT_BASE
			_put_byte(DP_REPEAT, repeats)
			while true:
				var entry := _table_byte(last, 0)
				if entry == 0:
					produced = 0
					break
				at = (at + 1) & 0xFFFF
				h.wr8(WRAM_BANK_F | at, entry)
				last = entry
				repeats = (repeats - 1) & 0xFF
				_put_byte(DP_REPEAT, repeats)
				if (repeats & 0x80) != 0:
					break
			if produced == 0:
				at = (at + 1) & 0xFFFF
				h.wr8(WRAM_BANK_F | at, 0)
				return
			continue
		at = (at + 1) & 0xFFFF
		h.wr8(WRAM_BANK_F | at, produced)
		if produced == 0 and zero_ends:
			return
		last = produced
