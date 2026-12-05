## fmt7_heads.gd - the format-7 zone-asset unpack: its entry and six record arms (mission port-230, tail H).
##
## 8C:9EFA builds a 64 KiB record grid in the expansion WRAM ($7F:0000..base): the identity init first writes
## groups+1 eight-byte groups of stepping words from the base (dp $06, from $0FAA), then every grid word up to
## the base comes from the packed stream (the pointer dp $36/$38, three past its header) through the reader
## 8C:9F72 (the bit offset dp $0A; a fresh sixteen-bit window each read) and the 8C:A08C class table: the last
## word's record +2 (classes 0-3), the fold record +4 / the last word's +6 (class 4 / 5), the next fresh record
## (class 6-7: the cursor dp $0C with its one-hot width dp $10/$14), a record by index (class 8-15: the width's
## bits of a second window) or the fold record (class 16-31). The folds 8C:9F88 / 8C:9F9F rewrite the record
## links after each word. The engine's scene/scene_zone.gd already decodes this format for the zone loader
## (fmt7_decode, with 8C:9F72 as _fmt7_window); that model keeps its state in locals and answers bytes, so
## these entries transcribe the loop against the recorded dp cells and the grid it writes. Nothing here is
## wired into the engine's dispatch: the recorded-call check drives these entries.
extends "res://engine/chain/boot_blocks.gd"

var _f_y := 0             # the grid word being written (the original's Y)
var _f_a := 0             # the record the class chose


## 8C:9EFA - the format-7 unpack itself: the stream pointer dp $36 past its three-word header, the identity
## init from the base word $0FAA ($0FAC's groups), the fresh-record cursor ($0FC6) with its one-hot width, then
## the grid words to the base word, each from the stream's class table.
func unpack_record_grid() -> void:
	wr16dp(0x36, (rd16dp(0x36) + 3) & 0xFFFF)
	var base := rd16(0x0FAA)
	wr16dp(0x26, base)
	wr16dp(0x12, base)
	wr16dp(0x06, base)
	var groups := rd16(0x0FAC) >> 3
	var word := base
	var carry := 0
	for _group in range(groups + 1):
		for j in range(4):
			wr8(0x7F0000 | ((word + 2 * j) & 0xFFFF), word & 0xFF)
			wr8(0x7F0000 | ((word + 2 * j + 1) & 0xFFFF), (word >> 8) & 0xFF)
		var t := word + 8 + carry
		word = t & 0xFFFF
		carry = t >> 16
	var fresh := rd16(0x0FC6)
	wr16dp(0x0E, fresh)
	wr16dp(0x0C, ((fresh << 3) + base + ((fresh >> 13) & 1)) & 0xFFFF)
	wr16dp(0x10, 1)
	wr16dp(0x14, 0)
	var v := fresh
	while v != 0:
		wr16dp(0x10, (rd16dp(0x10) << 1) & 0xFFFF)
		wr16dp(0x14, rd16dp(0x14) + 1)
		v >>= 1
	wr16dp(0x0A, 0)
	wr16dp(0x2E, rd16(0x0F48))
	_f_y = 0
	grid_run()


## 8C:9FF7 - the classes that name the last word's record: the bit position advances three (the reader's class
## bits), the record is the word at the last record dp $12 plus two, and it goes into the grid at the position.
func record_from_last_two(y: int) -> void:
	_step_last_two()
	grid_word_put(y, _f_a)
	grid_fold_last(y)
	grid_run()


## 8C:A00A - the even class-two arm: the bit position advances five, the record is the word at the fold record
## dp $26 plus four, and it goes into the grid at the position.
func record_from_fold_four(y: int) -> void:
	_step_fold_four()
	grid_word_put(y, _f_a)
	grid_fold_last(y)
	grid_run()


## 8C:A01D - the odd class-two arm: the bit position advances five, the record is the word at the last record
## dp $12 plus six, and it goes into the grid at the position.
func record_from_last_six(y: int) -> void:
	_step_last_six()
	grid_word_put(y, _f_a)
	grid_fold_last(y)
	grid_run()


## 8C:9FC5 - the fresh-record classes: the bit position advances four, the grid word is the cursor dp $0C (a
## fresh record), and the cursor steps eight with the count dp $0E, widening the one-hot dp $10 (dp $14) each
## time the count carries into it.
func record_from_fresh_cursor(y: int) -> void:
	_step_fresh_cursor()
	grid_word_put(y, _f_a)
	grid_fold_last(y)
	grid_run()


## 8C:A030 - the indexed-record classes: the bit position advances two, a second window holds the record's
## index (the width dp $14's bits: one byte when the width is under nine, else two), and the record is the
## index's words of eight from the base (the index's top bit adding one).
func record_from_index(y: int) -> void:
	_step_index()
	grid_word_put(y, _f_a)
	grid_fold_last(y)
	grid_run()


## 8C:9FEA - the fold classes: the bit position advances one, and the fold record's own word (dp $26) goes into
## the grid at the position.
func record_from_fold(y: int) -> void:
	_step_fold()
	grid_word_put(y, _f_a)
	grid_fold_last(y)
	grid_run()


# The shared body of the format-7 loop (the original's shared tails; no census heads of their own).

## The classes 0-3 arm's own step (8C:9FF7 without its jump to the fold): the bit position advances three and
## the record is the last record's word +2.
func _step_last_two() -> void:
	wr16dp(0x0A, rd16dp(0x0A) + 3)
	_f_a = grid_word(rd16dp(0x12) + 2)


## The even class-two arm's own step (8C:A00A): the bit position advances five and the record is the fold
## record's word +4.
func _step_fold_four() -> void:
	wr16dp(0x0A, rd16dp(0x0A) + 5)
	_f_a = grid_word(rd16dp(0x26) + 4)


## The odd class-two arm's own step (8C:A01D): the bit position advances five and the record is the last
## record's word +6.
func _step_last_six() -> void:
	wr16dp(0x0A, rd16dp(0x0A) + 5)
	_f_a = grid_word(rd16dp(0x12) + 6)


## The fresh-record arm's own step (8C:9FC5): the bit position advances four, the record is the cursor dp $0C,
## and the cursor steps eight with the count dp $0E (the one-hot dp $10 widening, dp $14 counting it).
func _step_fresh_cursor() -> void:
	wr16dp(0x0A, rd16dp(0x0A) + 4)
	_f_a = rd16dp(0x0C)
	wr16dp(0x0C, (rd16dp(0x0C) + 8) & 0xFFFF)
	wr16dp(0x0E, (rd16dp(0x0E) + 1) & 0xFFFF)
	if (rd16dp(0x0E) & rd16dp(0x10)) != 0:
		wr16dp(0x10, (rd16dp(0x10) << 1) & 0xFFFF)
		wr16dp(0x14, rd16dp(0x14) + 1)


## The indexed-record arm's own step (8C:A030): the bit position advances two, a second window holds the
## record's index over the width dp $14's bits, and the record is the index's words of eight from the base.
func _step_index() -> void:
	wr16dp(0x0A, rd16dp(0x0A) + 2)
	var window := grid_window()
	var hi := (window >> 8) & 0xFF
	var width := rd16dp(0x14)
	var idx := 0
	if width < 9:
		wr16dp(0x0A, rd16dp(0x0A) + width)
		idx = hi >> (8 - width)
	else:
		wr16dp(0x28, window & 0xFF00)
		wr16dp(0x0A, (rd16dp(0x0A) + 8) & 0xFFFF)
		var window2 := grid_window()
		idx = (((window2 >> 8) & 0xFF) | (window & 0xFF00)) >> (16 - width)
		wr16dp(0x0A, (rd16dp(0x0A) + width - 8) & 0xFFFF)
	_f_a = (((idx << 3) & 0xFFFF) + rd16dp(0x06) + ((idx >> 13) & 1)) & 0xFFFF


## The fold classes' own step (8C:9FEA): the bit position advances one and the record is the fold record's
## own word.
func _step_fold() -> void:
	wr16dp(0x0A, rd16dp(0x0A) + 1)
	_f_a = grid_word(rd16dp(0x26))


## 8C:9F72's reader: the bit offset dp $0A folds past eight onto the next stream byte (the pointer dp $36
## stepping), and the answer is the big-endian word at the pointer shifted up by what remains.
func grid_window() -> int:
	if rd16dp(0x0A) >= 8:
		wr16dp(0x0A, rd16dp(0x0A) & 7)
		wr16dp(0x36, (rd16dp(0x36) + 1) & 0xFFFF)
	var ptr := (rd8(0x38) << 16) | rd16dp(0x36)
	var word := rd16(ptr & 0xFFFFFF)
	return ((((word & 0xFF) << 8) | (word >> 8)) << (rd16dp(0x0A) & 0xFF)) & 0xFFFF


## The grid word at record address `at` (the expansion WRAM, records are words).
func grid_word(at: int) -> int:
	return rd16(0x7F0000 | (at & 0xFFFF))


## The grid word written at position `y`.
func grid_word_put(y: int, a: int) -> void:
	wr8(0x7F0000 | (y & 0xFFFF), a & 0xFF)
	wr8(0x7F0000 | ((y + 1) & 0xFFFF), (a >> 8) & 0xFF)


## 8C:9F88 / 8C:9F9F: the record links after a grid word: the fold record (dp $26, only past the bound dp $2E)
## keeps its successor when the word differs, the last record (dp $12) its; then the position steps a word and
## the fold becomes the word at the new distance past the bound.
func grid_fold_last(y: int) -> void:
	if ((y - rd16dp(0x2E)) & 0x8000) == 0:
		var fold := rd16dp(0x26)
		if _f_a != grid_word(fold + 4):
			grid_word_put(fold + 4, grid_word(fold))
		grid_word_put(fold, _f_a)
	var last := rd16dp(0x12)
	if _f_a != grid_word(last + 6):
		grid_word_put(last + 6, grid_word(last + 2))
	grid_word_put(last + 2, _f_a)
	wr16dp(0x12, _f_a)
	_f_y = (y + 2) & 0xFFFF
	if ((_f_y - rd16dp(0x2E)) & 0x8000) == 0:
		wr16dp(0x26, grid_word(_f_y - rd16dp(0x2E)))


## 8C:9F5F - the grid loop: each word to the base dp $06 reads the class table's arm (the five class bits of
## the window), the arm's record goes into the grid and the links fold; the loop leaves at the base word.
func grid_run() -> void:
	while errors.is_empty() and _f_y != rd16dp(0x06):
		var window := grid_window()
		var cls := (window >> 11) & 0x1F
		var y := _f_y
		match cls >> 1:
			0, 1:
				_step_last_two()
			2:
				if (cls & 1) == 0:
					_step_fold_four()
				else:
					_step_last_six()
			3:
				_step_fresh_cursor()
			4, 5, 6, 7:
				_step_index()
			_:
				_step_fold()
		grid_word_put(y, _f_a)
		grid_fold_last(y)


## A word of the direct page (cells the loop keeps its state in).
func rd16dp(cell: int) -> int:
	return rd16(cell) & 0xFFFF


## A word of the direct page written.
func wr16dp(cell: int, value: int) -> void:
	wr8(cell, value & 0xFF)
	wr8(cell + 1, (value >> 8) & 0xFF)
