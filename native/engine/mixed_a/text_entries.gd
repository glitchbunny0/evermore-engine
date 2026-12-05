## text_entries.gd - the text box routines of the 8C bank as entries over the text hosts (mission port-235, mixed
## set A).
##
## The pass host's text hosts (pass/text_hosts.gd) already draw glyphs and close boxes; the ring (ring/ring.gd)
## already opens and closes the event VM's text record. The entries below give each census head its own function in
## the original's calling convention (the record in Y, the glyph code in A, the entry zero flag) and write the event
## VM's two text-record opcodes from the disassembly over those models: the record number from the program, the
## record's box fields, the box opened; and the title record's box closed with the record. Stores to the video ports
## and the DMA registers go through the host's port seam in the original's order.
##
## They run on the mode host (the pass host with the mode entry around it) so the ring's record routines are
## reachable. Nothing here is wired into the playthrough: the VM's opcode arms keep calling the box routines through
## the adapter.
##
## The bordered-box entries (close, the box opcodes, the title close, the answer chooser) run the frame-logic pass
## nested inside them. The pass models its register reads natively (the PPU product port, the APU port compare, whose
## recorded value is a compare result only) instead of taking them through the read seam, so those entries are not
## bound to call checks yet and their doc lines start with words.
extends "res://engine/chain/mode_host.gd"

const MixedRing = preload("res://engine/ring/ring.gd")
const MixedSkeleton = preload("res://engine/pass/skeleton.gd")

const mixed_TITLE_RECORD := 0x034D        # the first text record (records follow every $2C bytes)
const mixed_RECORD_SIZE := 0x2C
const mixed_PROGRAM := 0x82               # dp: the event VM's program cursor (long)
const mixed_WIDE_OPEN := 0x8E             # the dispatch word of the opcode that opens a borderless box
const mixed_SYSTEM_BANK := 0x800000
const mixed_RETURN_NONE := 0

var mixed_skeleton = null


## The frame-logic pass (8E:E3EF) a bordered box's animation runs once a frame, run natively on this host by the
## pass skeleton (pass/skeleton.gd); the text host calls it through its nested-pass seat.
func mixed_nested_pass(host, _site: String) -> void:
	if mixed_skeleton == null:
		mixed_skeleton = MixedSkeleton.new()
		mixed_skeleton.discover()
	mixed_skeleton.run_pass(host)


func mixed_seat_nested_pass() -> void:
	if not has_meta("nested_pass"):
		set_meta("nested_pass", mixed_nested_pass)


## the next program byte at the event VM's cursor (dp $82..$84); the cursor's word steps by one
func mixed_program_byte() -> int:
	var at: int = rd16(mixed_PROGRAM) | (rd8(mixed_PROGRAM + 2) << 16)
	var value: int = rd8(at)
	text_put(mixed_PROGRAM, rd16(mixed_PROGRAM) + 1)
	return value


func mixed_field(rec: int, field: int) -> int:
	return rd16(mixed_SYSTEM_BANK | ((rec + field) & 0xFFFF))


func mixed_set_field(rec: int, field: int, value: int) -> void:
	text_put(mixed_SYSTEM_BANK | ((rec + field) & 0xFFFF), value)


## 8C:A960 - draw glyph `code` (A) at the glyph pen into the box of the record in Y, column by column, queueing every
## touched tile column for VRAM (text_hosts.gd). Hands back the glyph's width.
func draw_glyph(code: int, rec: int) -> int:
	return text_draw_glyph(rec, code, mixed_RETURN_NONE)


## Close the box of the record in Y (the routine at 8C:B1AC). With the entry zero flag clear the routine first waits a
## frame (the pending-wait cell cleared); an open box is then blanked row by row through the PPU multiplier's result
## port and queued back to VRAM, and its state cleared (text_hosts.gd).
func close_box(rec: int, zero: bool) -> void:
	mixed_seat_nested_pass()
	text_box_close(rec, not zero)


## 8C:DD50 - the text record the next program byte names: $034D + byte x $2C (the CPU multiplier), the cursor stepped.
func record_from_program() -> int:
	var number: int = mixed_program_byte()
	return (mixed_TITLE_RECORD + number * mixed_RECORD_SIZE) & 0xFFFF


## The event VM's box opcodes (the routine at 8C:DC79, the dispatch word in X): the text record opens (8C:C906), the
## record the program names takes its column, row, width and height from the next four program bytes (the height also
## as the column's bytes, x8) and the direct page as its map bits; the borderless opcode ($8E) takes the fixed frame
## pattern and state 1 with its left and top margins zero, the others the current frame pattern and state 0. Every box
## gets gap 1, line gap 0, space width 4 and margins 4 before it is opened (8C:B051); the borderless opcode then marks
## the record centred (flag $10). The slot goes on (carry set).
func open_named_box(dispatch: int) -> bool:
	mixed_seat_nested_pass()
	var ring = MixedRing.new(self)
	ring.open_text_record()
	if text_stopped():
		return true
	var rec: int = record_from_program()
	mixed_set_field(rec, text_BOX_COLUMN, mixed_program_byte())
	mixed_set_field(rec, text_BOX_ROW, mixed_program_byte())
	mixed_set_field(rec, text_BOX_WIDTH, mixed_program_byte())
	var height: int = mixed_program_byte()
	mixed_set_field(rec, text_BOX_HEIGHT, height)
	mixed_set_field(rec, text_COLUMN_BYTES, (height << 3) & 0xFFFF)
	mixed_set_field(rec, text_MAP_BITS, 0)
	var flag_bits: int = 0
	if dispatch == mixed_WIDE_OPEN:
		mixed_set_field(rec, text_PATTERN, 0x1F64)
		mixed_set_field(rec, text_BOX_STATE, 1)
		mixed_set_field(rec, text_LEFT, 0)
		mixed_set_field(rec, text_TOP, 0)
		flag_bits = text_FLAG_CENTER
	else:
		mixed_set_field(rec, text_PATTERN, rd16(0x800B15))
		mixed_set_field(rec, text_BOX_STATE, 0)
	mixed_box_defaults_and_open(rec, flag_bits)
	return true


## The tail both box opcodes share (8C:DD2A): gap 1, line gap 0, space width 4, margins 4, the box opened (8C:B051),
## then the flag bits the opcode asked for set in the record.
func mixed_box_defaults_and_open(rec: int, flag_bits: int) -> void:
	mixed_set_field(rec, text_LETTER_GAP, 1)
	mixed_set_field(rec, text_LINE_GAP, 0)
	mixed_set_field(rec, text_SPACE_WIDTH, 4)
	mixed_set_field(rec, text_TOP, 4)
	mixed_set_field(rec, text_LEFT, 4)
	text_box_open(rec)
	if text_stopped():
		return
	mixed_set_field(rec, text_FLAGS, flag_bits | mixed_field(rec, text_FLAGS))


## The event VM's close opcode (the routine at 8C:DD71): the title record's box closes after a frame wait (8C:B1AC,
## entered with the zero flag clear), then the text record closes (8C:C920). The slot goes on (carry set).
func close_title_box() -> bool:
	close_box(mixed_TITLE_RECORD, false)
	if text_stopped():
		return true
	MixedRing.new(self).close_text_record()
	return true


## Choose (the routine at 8C:AB84) among the marked answers of the record in Y, starting at the answer in A: the marker
## glyph is drawn at the answer's pen, then each frame runs the frame-logic pass until the pad repeat gate passes a
## button; up and down move the marker (wrapping, or leaving with $FFFF / $FFFE when the list says so), cancel leaves
## with $FFFF and confirm with the answer (text_hosts.gd). Hands back the answer in A.
func choose_answer(selected: int, rec: int) -> int:
	mixed_seat_nested_pass()
	return text_choose(rec, selected)
