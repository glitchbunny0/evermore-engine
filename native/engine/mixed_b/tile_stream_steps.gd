## tile_stream_steps.gd — the entries into the middle of the scheme-A tile stream decoder (mission port-241, mixed
## set B).
##
## The decoder itself (8C:CD83, tail_a/tile_stream.gd) holds the whole machine: the control-bit loop and the sixteen
## nibble forms. The original enters that machine in the middle as well: the loop top (8C:CD9D) once per control bit,
## and each nibble form's arm through the form table (8C:D003) once the nibble is read. Each function below is the
## readable entry of one of those heads: it takes the stream position from the registers the original carries there
## (the control-stream cursor in Y, the stream's bank in the data bank register, handed in as one 24-bit address) and
## runs the landed decoder from that point to the end of the stream.
##
## Nothing here is wired into the playthrough: the recorded-call check drives these entries.
extends "res://engine/tail_a/tile_stream.gd"

const FORM_ZERO_WORD := 0x0
const FORM_BYTE_TWICE := 0x8
const FORM_LAST_ONCE := 0x9
const FORM_LAST_TWICE := 0xA
const FORM_LAST_THRICE := 0xB
const FORM_NEW_HIGH := 0xD
const FORM_NEW_LOW := 0xE
const FORM_LOW_AND_COMPLEMENT := 0xF


## Seat the stream position: the bank above the 16-bit cursor.
func _seat(position: int) -> void:
	bank = (position >> 16) & 0xFF
	cursor = position & 0xFFFF


## One nibble form's step from its arm, then the decoder goes on: a half that ran out ends (the stream ends after
## the second half), else the loop takes the next control bit.
func _arm_then_loop(position: int, form: int) -> void:
	_seat(position)
	if not _nibble_form(form) and _half_ends():
		return
	_run_stream()


## 8C:CD9D - the decoder's loop top: the next control bit (a fresh control byte when the count runs out) picks a
## stream word or a nibble form, until the second half ends. The stream position in Y with the data bank above it.
func decode_from_loop_top(position: int) -> void:
	_seat(position)
	_run_stream()


## 8C:CE07 - the arm of nibble form 0: the word $0000 is written and kept as the last word; the decoder goes on.
func arm_zero_word(position: int) -> void:
	_arm_then_loop(position, FORM_ZERO_WORD)


## 8C:CEC3 - the arm of nibble form 8: a stream byte as both halves of the word; the decoder goes on.
func arm_byte_twice(position: int) -> void:
	_arm_then_loop(position, FORM_BYTE_TWICE)


## 8C:CFC3 - the arm of nibble form 9: the last word once more; the decoder goes on.
func arm_last_word_once(position: int) -> void:
	_arm_then_loop(position, FORM_LAST_ONCE)


## 8C:CFD2 - the arm of nibble form 10: the last word twice more; the decoder goes on.
func arm_last_word_twice(position: int) -> void:
	_arm_then_loop(position, FORM_LAST_TWICE)


## 8C:CFE7 - the arm of nibble form 11: the last word three times more; the decoder goes on.
func arm_last_word_thrice(position: int) -> void:
	_arm_then_loop(position, FORM_LAST_THRICE)


## 8C:CF10 - the arm of nibble form 13: the last word's low byte with a new high byte from the stream; the decoder
## goes on.
func arm_new_high_byte(position: int) -> void:
	_arm_then_loop(position, FORM_NEW_HIGH)


## 8C:CEF7 - the arm of nibble form 14: a new low byte from the stream with the last word's high byte; the decoder
## goes on.
func arm_new_low_byte(position: int) -> void:
	_arm_then_loop(position, FORM_NEW_LOW)


## 8C:CEDC - the arm of nibble form 15: a stream byte as the low byte and its complement as the high byte; the
## decoder goes on.
func arm_low_and_complement(position: int) -> void:
	_arm_then_loop(position, FORM_LOW_AND_COMPLEMENT)
