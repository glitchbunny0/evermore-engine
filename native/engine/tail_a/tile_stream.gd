## tile_stream.gd — the tile loader's word-stream decoder and the VRAM repeat writer (mission port-222, tail A).
##
## A zone's tile set holds each tile as a stream of 64 VRAM words: two halves of 32, the second half written at the
## first half's VRAM address with bit 8 set. The decoder (8C:CD83) turns a stream into those words and writes them
## to the VRAM data port. Cells of the direct page carry its state: a control-bit reader (the byte at $0E, its
## remaining bit count at $10), a nibble reader ($06/$07 the nibble pointer, $0A the byte in hand, $0C which half of
## it is next) and the last word written ($08/$09), with the words left in the half at $04 and the VRAM address of
## the half at $2E. The stream's control bytes and literal words follow the header byte; the nibble pointer starts one
## byte past $12 and the control stream a header-length further, both inside the stream's data bank (kept in $14).
##
## One control bit per step: clear, the next stream word is written as it stands; set, the next nibble picks one of
## sixteen word forms: the words $0000 / $00FF / $FF00 / $FFFF, a stream byte as the low byte (high byte zero, $FF,
## or the byte moved up with the low byte zero or $FF), the byte twice, the last word again once, twice or three
## times, a run of the last word (the next nibble plus four), the last word with a new high byte, a new low byte, or a
## new low byte and its complement as the high byte. The VRAM address is written through $2116 where a half ends.
##
## The second routine here (8C:D025) writes one word as many times as the count it is handed, through the direct page
## moved onto the PPU register page, as the loader's fill arms do.
##
## The decoder runs over the mode host the loader's callers run on (its stores of VRAM data and addresses are the host's
## hardware stores). Nothing here is wired into the playthrough: the scene change keeps its own model of the same decode.
extends RefCounted

const WRAM := 0x7E0000
const DP_NIBBLE_POINTER := 0x06     # nibble pointer ($06/$07)
const DP_LAST_WORD := 0x08          # the last word written ($08 low, $09 high)
const DP_NIBBLE_BYTE := 0x0A        # the byte whose nibbles are being used
const DP_NIBBLE_HALF := 0x0C        # clear: the next nibble is the high one of a fresh byte
const DP_CONTROL := 0x0E            # the control byte, consumed from the top
const DP_CONTROL_BITS := 0x10       # control bits left in the byte, counting down to a negative reload
const DP_STREAM := 0x12             # the stream's start in its bank
const DP_BANK_OR_RUN := 0x14        # the stream's data bank at entry; a run's length during a run
const DP_WORDS_LEFT := 0x04         # words left in the current half, counting down
const DP_VRAM_ADDRESS := 0x2E       # the VRAM word address of the current half (bit 8 set in the second half)
const VRAM_ADDRESS_PORT := 0x002116
const VRAM_DATA_PORT := 0x002118
const SECOND_HALF := 0x0100
const HALF_WORDS := 0x1F            # the count a fresh half starts from (ended when it passes below zero)
const HEADER_LENGTH_MASK := 0x7F
const RUN_BIAS := 4                 # a run is its nibble plus four words

var h
var bank := 0      # the stream's data bank (the original's data bank register)
var cursor := 0    # the control stream's position in the bank (the original's Y)


func _init(host) -> void:
	h = host


func _byte(cell: int) -> int:
	return h.rd8(WRAM | cell)


func _word(cell: int) -> int:
	return h.rd16(WRAM | cell)


func _put_byte(cell: int, value: int) -> void:
	h.wr8(WRAM | cell, value & 0xFF)


func _put_word(cell: int, value: int) -> void:
	h.wr8(WRAM | cell, value & 0xFF)
	h.wr8(WRAM | (cell + 1), (value >> 8) & 0xFF)


## The next control-stream byte (the cursor moves on by one).
func _stream_byte() -> int:
	var value: int = h.rd8((bank << 16) + cursor)
	cursor = (cursor + 1) & 0xFFFF
	return value


## The next control-stream word, low byte first.
func _stream_word() -> int:
	var low := _stream_byte()
	return low | (_stream_byte() << 8)


## A word to the VRAM data port.
func _vram_word(value: int) -> void:
	h.store(VRAM_DATA_PORT, value & 0xFFFF, 2)


## The next nibble of the nibble stream: a fresh byte's high nibble (the byte is read through the nibble pointer,
## which steps), then the same byte's low nibble.
func _next_nibble() -> int:
	if _byte(DP_NIBBLE_HALF) != 0:
		_put_byte(DP_NIBBLE_HALF, 0)
		return _byte(DP_NIBBLE_BYTE) & 0x0F
	_put_byte(DP_NIBBLE_HALF, 1)
	var pointer := _word(DP_NIBBLE_POINTER)
	var value: int = h.rd8((bank << 16) + pointer)
	_put_word(DP_NIBBLE_POINTER, (pointer + 1) & 0xFFFF)
	_put_byte(DP_NIBBLE_BYTE, value)
	return value >> 4


## The words-left count after `used` words: stored, and true while it is still at or above zero.
func _count_down(used: int) -> bool:
	var left := (_byte(DP_WORDS_LEFT) - used) & 0xFF
	_put_byte(DP_WORDS_LEFT, left)
	return (left & 0x80) == 0


## The end of a half: the first half goes on at the same address with bit 8 set (written to the VRAM address port),
## 32 more words to come; the second half ends the stream. True when the stream ends.
func _half_ends() -> bool:
	var address := _word(DP_VRAM_ADDRESS)
	if (address & SECOND_HALF) != 0:
		return true
	address |= SECOND_HALF
	h.store(VRAM_ADDRESS_PORT, address, 2)
	_put_word(DP_VRAM_ADDRESS, address)
	_put_word(DP_WORDS_LEFT, HALF_WORDS)
	return false


## A word that is written once and held as the last word.
func _write_form_word(word: int) -> void:
	_vram_word(word)
	_put_word(DP_LAST_WORD, word)


## One stream step of the nibble form `form` (0 to 15). True while words are left in the half.
func _nibble_form(form: int) -> bool:
	var used := 1
	match form:
		0x0:
			_write_form_word(0x0000)
		0x1:
			_write_form_word(0x00FF)
		0x2:
			_write_form_word(0xFF00)
		0x3:
			_write_form_word(0xFFFF)
		0x4:
			_write_form_word(_stream_byte())
		0x5:
			_write_form_word(_stream_byte() | 0xFF00)
		0x6:
			_write_form_word(_stream_byte() << 8)
		0x7:
			_write_form_word((_stream_byte() << 8) | 0x00FF)
		0x8:
			var twice := _stream_byte()
			_write_form_word(twice | (twice << 8))
		0x9:
			_vram_word(_word(DP_LAST_WORD))
		0xA:
			_vram_word(_word(DP_LAST_WORD))
			_vram_word(_word(DP_LAST_WORD))
			used = 2
		0xB:
			for repeat in range(3):
				_vram_word(_word(DP_LAST_WORD))
			used = 3
		0xC:
			var run := _next_nibble() + RUN_BIAS
			_put_byte(DP_BANK_OR_RUN, run)
			for repeat in range(run):
				_vram_word(_word(DP_LAST_WORD))
			# a run that would pass below zero ends the half without storing the count
			var rest := (_byte(DP_WORDS_LEFT) - run) & 0xFF
			if (rest & 0x80) != 0:
				return false
			_put_byte(DP_WORDS_LEFT, rest)
			return true
		0xD:
			var keep := _byte(DP_LAST_WORD)
			var high := _stream_byte()
			h.store(VRAM_DATA_PORT, keep, 1)
			h.store(VRAM_DATA_PORT + 1, high, 1)
			_put_byte(DP_LAST_WORD + 1, high)
		0xE:
			var low := _stream_byte()
			h.store(VRAM_DATA_PORT, low, 1)
			_put_byte(DP_LAST_WORD, low)
			h.store(VRAM_DATA_PORT + 1, _byte(DP_LAST_WORD + 1), 1)
		_:
			var paired := _stream_byte()
			h.store(VRAM_DATA_PORT, paired, 1)
			_put_byte(DP_LAST_WORD, paired)
			h.store(VRAM_DATA_PORT + 1, paired ^ 0xFF, 1)
			_put_byte(DP_LAST_WORD + 1, paired ^ 0xFF)
	return _count_down(used)


## The decode loop: one control bit per step until the second half ends.
func _run_stream() -> void:
	while true:
		var bits := (_byte(DP_CONTROL_BITS) - 1) & 0xFF
		_put_byte(DP_CONTROL_BITS, bits)
		if (bits & 0x80) != 0:
			_put_byte(DP_CONTROL_BITS, 7)
			_put_byte(DP_CONTROL, _stream_byte())
		var control := _byte(DP_CONTROL)
		_put_byte(DP_CONTROL, (control << 1) & 0xFF)
		var more: bool
		if (control & 0x80) == 0:
			var word := _stream_word()
			_put_word(DP_LAST_WORD, word)
			_vram_word(word)
			more = _count_down(1)
		else:
			more = _nibble_form(_next_nibble())
		if more:
			continue
		if _half_ends():
			return


## 8C:CD83 - decode one scheme-A tile stream to VRAM: the header byte in A (its low seven bits the header length)
## and the stream's start in $12 with its bank in $14; the nibble pointer, the last word, the nibble half and the
## control bit count are cleared and the first half of 32 words begins. Ends after the second half.
func decode_tile_stream(header: int) -> void:
	bank = _byte(DP_BANK_OR_RUN)
	var start := _word(DP_STREAM)
	_put_word(DP_NIBBLE_POINTER, (start + 1) & 0xFFFF)
	cursor = ((header & HEADER_LENGTH_MASK) + start) & 0xFFFF
	_put_word(DP_WORDS_LEFT, HALF_WORDS)
	_put_word(DP_LAST_WORD, 0)
	_put_word(DP_NIBBLE_HALF, 0)
	_put_word(DP_CONTROL_BITS, 0)
	_run_stream()


## 8C:D025 - write the word in X to the VRAM data port as many times as A says: the entry is computed into a chain of
## word stores made through the direct page moved onto the PPU register page ($2100), and the page is moved back.
func write_word_repeated(count: int, word: int) -> void:
	for step in range(count & 0xFFFF):
		_vram_word(word)
