## leaves_b/packed_stream.gd — the bit-packed graphics stream decoder (mission port-216).
##
## 8C:9C92 is the decode loop of a packed stream: bits read most significant first from a far pointer (dp $2A
## word, $2C bank) at a byte index in Y and a bit position in dp $0A (0 to 8). A set bit is followed by a literal
## byte (the next eight bits); a clear bit is followed by a sixteen-bit copy code: eight bits and eight more, of
## which the high twelve are a distance into the history ring and the low four a length less two. Every byte
## produced goes both to the output (the pointer at dp $02) and to a history ring of $1000 bytes (the write
## pointer at dp $08, wrapping at dp $0C back to its start); both live in bank $7F. A copy code with a zero
## distance ends the stream. The eight literal entries 8C:9EB7 .. 8C:9EF4 (one per bit position) are the
## loop's jump targets and run on into it.
##
## Nothing here is wired into the playthrough; the recorded-call check drives these entries on the memory host.
extends "res://engine/entity/memory_host.gd"

const DP := 0x7E0000
const DEST_BANK := 0x7F0000              # output and history ring live in bank $7F
const DEST_CELL := 0x02                  # dp: the output pointer
const RING_WRITE := 0x08                 # dp: the history ring's write pointer
const RING_END := 0x0C                   # dp: the ring's end (its write and read pointers wrap here)
const BIT_POSITION := 0x0A               # dp: the bit position in the current byte
const BIT_MASK := 0x0E                   # dp: the mask of the control bit (scratch)
const CODE_HIGH := 0x12                  # dp: the first field of a copy code, in the high byte (scratch)
const SOURCE_POINTER := 0x2A             # dp: the source's far pointer, word then bank
const SOURCE_BANK := 0x2C
const RING_START := 0xA000
const CONTROL_MASKS := 0x8C9DDB          # the control-bit masks, a word per bit position
const LONG_CODE := 0xFEE0                # copy codes from here on read the ring wrapped


func _dp16(cell: int) -> int:
	return rd16(DP + cell)


func _set_dp16(cell: int, value: int) -> void:
	store(DP + cell, value & 0xFFFF, 2)


## The stream's sixteen bits at the byte index (low byte first), then swapped so that the byte at the index is
## the high one: bit zero of the stream is bit fifteen of the result.
func _stream_window(y: int) -> int:
	var base := (rd8(DP + SOURCE_BANK) << 16) | _dp16(SOURCE_POINTER)
	var word := rd16((base + y) & 0xFFFFFF)
	return ((word & 0xFF) << 8) | (word >> 8)


## Eight stream bits starting `skip` bits into the window at the byte index (skip zero to eight).
func _eight_bits(y: int, skip: int) -> int:
	return ((_stream_window(y) << skip) >> 8) & 0xFF


## 8C:9C92 - decode a packed stream from the byte index in Y until its end code: each pass reads the control bit
## at the bit position; a set bit puts the literal byte that follows to the output, a clear one reads a copy code
## and copies that many bytes from the ring (the ring and the output both take them).
func decode_packed_stream(y: int) -> void:
	while true:
		var position := _dp16(BIT_POSITION)
		var mask := rom16(CONTROL_MASKS + ((position * 2) & 0xFFFF))
		_set_dp16(BIT_MASK, mask)
		if (_stream_window(y) & mask) != 0:
			if position >= 8:
				position &= 7
				_set_dp16(BIT_POSITION, position)
				y = (y + 1) & 0xFFFF
			y = literal_after_control(position, y)
			continue
		var code := _read_copy_code(position, y)
		if code.distance == 0:
			return
		y = code.y
		_copy_from_ring(code.distance, code.length, code.wrapped)


## The literal byte after a set control bit at the bit position: the next eight bits go to the output and the
## ring, the position and the index move on. Returns the new byte index.
func literal_after_control(position: int, y: int) -> int:
	var byte := _eight_bits(y, position + 1)
	_set_dp16(BIT_POSITION, _dp16(BIT_POSITION) + 1)
	y = (y + 1) & 0xFFFF
	_put_output_byte(byte)
	return y


## Reads the copy code after a clear control bit: its first eight bits (the bit position moves one on, the index
## one byte), then its second eight; the position is folded back into a byte. Returns the index after the code,
## the distance, the length and whether the code reads the ring wrapped; the distance is zero for the end code.
func _read_copy_code(position: int, y: int) -> Dictionary:
	var seventh := position == 7
	if position > 7:
		position &= 7
		_set_dp16(BIT_POSITION, position)
		y = (y + 1) & 0xFFFF
	var first := (_eight_bits(y, position + 1) << 8) & 0xFF00
	_set_dp16(CODE_HIGH, first)
	_set_dp16(BIT_POSITION, _dp16(BIT_POSITION) + 1)
	y = (y + 1) & 0xFFFF
	var at := _dp16(BIT_POSITION)
	if at >= 9:
		at &= 7
		_set_dp16(BIT_POSITION, at)
		y = (y + 1) & 0xFFFF
	var second := _eight_bits(y, at)
	_set_dp16(BIT_POSITION, _dp16(BIT_POSITION) & 7)
	y = (y + (2 if seventh else 1)) & 0xFFFF
	var code := second | first
	return {"y": y, "distance": code >> 4, "length": (code & 0x000F) + 2, "wrapped": code >= LONG_CODE}


## Copies `length` bytes from the ring, starting `distance` bytes past the ring's start less one, to the output
## and the ring; a wrapped code takes the read position back to the ring's start at the ring's end.
func _copy_from_ring(distance: int, length: int, wrapped: bool) -> void:
	var read := (RING_START - 1 + distance) & 0xFFFF
	for step in range(length):
		_put_output_byte(rd8(DEST_BANK | read))
		read = (read + 1) & 0xFFFF
		if wrapped and read == _dp16(RING_END):
			read = RING_START


## One produced byte: to the output pointer's cell and the ring's write cell, both pointers on by one, the ring's
## write pointer back to its start when it reaches the ring's end.
func _put_output_byte(byte: int) -> void:
	store(DEST_BANK | _dp16(DEST_CELL), byte, 1)
	store(DEST_BANK | _dp16(RING_WRITE), byte, 1)
	_set_dp16(DEST_CELL, _dp16(DEST_CELL) + 1)
	_set_dp16(RING_WRITE, _dp16(RING_WRITE) + 1)
	if _dp16(RING_WRITE) == _dp16(RING_END):
		_set_dp16(RING_WRITE, RING_START)


## 8C:9EB7 - the literal entry for bit position zero: the literal after the control bit at position zero, then the
## decode loop.
func decode_from_literal_at_bit0(y: int) -> void:
	decode_packed_stream(literal_after_control(0, y))


## 8C:9EBE - the literal entry for bit position one.
func decode_from_literal_at_bit1(y: int) -> void:
	decode_packed_stream(literal_after_control(1, y))


## 8C:9EC6 - the literal entry for bit position two.
func decode_from_literal_at_bit2(y: int) -> void:
	decode_packed_stream(literal_after_control(2, y))


## 8C:9ECF - the literal entry for bit position three.
func decode_from_literal_at_bit3(y: int) -> void:
	decode_packed_stream(literal_after_control(3, y))


## 8C:9ED9 - the literal entry for bit position four.
func decode_from_literal_at_bit4(y: int) -> void:
	decode_packed_stream(literal_after_control(4, y))


## 8C:9EE3 - the literal entry for bit position five.
func decode_from_literal_at_bit5(y: int) -> void:
	decode_packed_stream(literal_after_control(5, y))


## 8C:9EEC - the literal entry for bit position six.
func decode_from_literal_at_bit6(y: int) -> void:
	decode_packed_stream(literal_after_control(6, y))


## 8C:9EF4 - the literal entry for bit position seven.
func decode_from_literal_at_bit7(y: int) -> void:
	decode_packed_stream(literal_after_control(7, y))
