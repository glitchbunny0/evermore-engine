## text_hosts.gd — the VM's text-box hosts as readable logic (mission port-068; block form port-044, kept as the
## reference under native/checks/reference/pass/text_hosts.gd):
##   8C:A198  the text run: lays out the text stream at the pointer in dp $22..$24 word by word into the line buffer
##            ($05B1), wraps at the box width, then draws each line glyph by glyph into the box's tile buffer in bank
##            $7F and queues the changed tile columns for VRAM (80:8650, hud.gd); control codes come from the ROM's
##            code tables (read through the gated image, dispatched by their handler address)
##   8C:B051  the box open: clears the box (8C:B2F2 the window fill, a DMA copy of the frame pattern) and writes its
##            tilemap rows into $7F:C800
##   8C:B1AC  the box close: blanks the box's tilemap area by DMA and queues the rows back
## The text record (the caller's argument, $034D in the demo; bank $80) is kept in the original's WRAM layout; so are the direct
## page cells the original uses as working state (a check compares every written cell). The routines no recording
## ran are set aside (native/checks/reference/setaside/pass/text_hosts.gd, README-text.md): kept code that would
## enter one stops by name. The frame-logic pass a box can nest (JSL 8E:E3EF) stays a named stop, as in the block form.
extends "res://engine/pass/hud.gd"

const text_ROUTINES := [0x8CA198, 0x8CB051, 0x8CB1AC]

# ---- buses: the handlers run the hosts with DB = $80 (absolute operands reach low WRAM and the I/O ports there)
const text_BANK := 0x800000
const text_TILE_BANK := 0x7F0000            # the box's tile buffer and its tilemap copy
const text_FONT_BANK := 0xC40000            # glyph widths and glyph rows (the font record in bank $C4)

# ---- the text record (offsets from the record address)
const text_PEN_X := 0x00
const text_PEN_Y := 0x02
const text_SPACE_WIDTH := 0x04
const text_LETTER_GAP := 0x06
const text_LINE_GAP := 0x08
const text_LEFT := 0x0A
const text_TOP := 0x0C
const text_LINE_LIMIT := 0x0E
const text_DEPTH := 0x10                    # nested strings open
const text_FLAGS := 0x12
const text_BOX_ROW := 0x14
const text_BOX_COLUMN := 0x16
const text_TILE_BASE := 0x18
const text_VRAM_BASE := 0x1A
const text_BOX_WIDTH := 0x1C                # tiles
const text_BOX_HEIGHT := 0x1E               # tiles
const text_COLUMN_BYTES := 0x20
const text_PATTERN := 0x26                  # the frame pattern's offset in bank $C4
const text_MAP_BITS := 0x28
const text_BOX_STATE := 0x2A
# record flag bits
const text_FLAG_BOLD := 0x0002
const text_FLAG_SHADOW_PLANE := 0x0004
const text_FLAG_CENTER := 0x0010
const text_FLAG_RIGHT := 0x0020
const text_FLAG_ALIGNED := 0x0030
const text_FLAG_SLOW := 0x0040
const text_FLAG_END := 0x0080
const text_FLAG_SLOW_LATCH := 0x0200
const text_FLAG_NO_WRAP := 0x0400
const text_STATE_NO_BORDER := 0x0001
const text_STATE_OPEN := 0x0002

# ---- direct page working cells (bank 0)
const text_DP_PENDING_SPACE := 0x02         # measuring: the spaces before the next glyph
const text_DP_STRIDE := 0x02                # drawing: bytes from one tile column to the next
const text_DP_PLANE_FLAGS := 0x04           # drawing: the record's flags (low byte read)
const text_DP_LINE_FLAGS := 0x06            # measuring: the record's flags at the line start
const text_DP_SHIFT2 := 0x06                # drawing: 2 x (pen x mod 8)
const text_DP_WIDTH := 0x08                 # drawing: the glyph's width
const text_DP_WORD := 0x0A                  # measuring: the word's width
const text_DP_TILE_AT := 0x0A               # drawing: the tile column's offset in the tile buffer
const text_DP_LINE_USED := 0x0C             # measuring: the line's width so far
const text_DP_VRAM_AT := 0x0C               # drawing: the tile column's VRAM word address
const text_DP_GLYPH_BITS := 0x0E            # drawing: the glyph row placed at the pen (word)
const text_DP_SHADOW_BITS := 0x10           # drawing: the same row one pixel right (word)
const text_DP_CODE := 0x12
const text_DP_ROOM := 0x14
const text_DP_STREAM := 0x22                # the text pointer, 3 bytes
const text_DP_SOURCE := 0x26                # the VRAM transfer's source (word) and bank ($28)
const text_DP_SOURCE_HIGH := 0x27
const text_DP_SOURCE_BANK := 0x28
const text_DP_TARGET := 0x2E                # the VRAM transfer's word address
const text_DP_COUNT := 0x32
const text_DP_DRAWN := 0x42                 # drawing: pixels of the glyph done (by tile column)
const text_DP_GLYPH_X := 0x46
const text_DP_GLYPH_Y := 0x48
const text_DP_WAIT := 0x72
const text_DP_RECORD := 0x8E
const text_DP_WIDTHS := 0x92                # the font's width table pointer, 3 bytes
# box geometry working cells (box open / close)
const text_DP_ROW := 0x04
const text_DP_COLUMN := 0x02
const text_DP_WIDE := 0x06
const text_DP_ROWS_DONE := 0x08
const text_DP_MAP_AT := 0x0E
const text_DP_MAP_WORD := 0x10
const text_DP_MAP_END := 0x12

# ---- WRAM by DB $80 absolute
const text_LINE_BUFFER := 0x8005B1
const text_MARKS := 0x80061F                # the marked-glyph list: count, then [pen, code] pairs
const text_INPUT := 0x800104
const text_SCREEN := 0x800106
const text_GLYPH_ROWS := 0x800B3D
const text_GLYPH_BYTES := 0x800B3F
const text_FONT_ROWS := 0x800B41
const text_DIGITS := 0x7E2535
const text_DELAY_FRAMES := 0x800B6F
const text_TILEMAP := 0x7FC800
const text_TILEMAP_LOW := 0xC800            # its offset in bank $7F
const text_TILEMAP_VRAM := 0x0800

# ---- I/O ports (DB $80)
const text_MULTIPLY := 0x804202             # WRMPYA (word store: WRMPYB with it)
const text_PRODUCT := 0x804216
const text_M7_MATRIX_A := 0x80211B
const text_M7_MATRIX_B := 0x80211C
const text_WRAM_ADDRESS := 0x802181
const text_WRAM_BANK := 0x802183
const text_DMA1_CONTROL := 0x804310
const text_DMA1_PORT := 0x804311
const text_DMA1_SOURCE := 0x804312
const text_DMA1_SOURCE_BANK := 0x804314
const text_DMA1_COUNT := 0x804315
const text_DMA_ENABLE := 0x80420B
# provider-row labels of the port stores (the block each store sits in)
const text_ROW_CLOSE_DMA := 0x8CB1FD
const text_ROW_FILL_DMA := 0x8CB30C

# ---- the text-call entries and returns the provider's rows key on (chain/rows.gd)
const text_GLYPH_ENTRY := 0x8CA960
const text_FILL_ENTRY := 0x8CB2F2
const text_RET_BOLD_FIRST := 0x8CA934
const text_RET_BOLD_SECOND := 0x8CA93B
const text_RET_GLYPH := 0x8CA944
const text_RET_PAGE_FILL := 0x8CA6BA
const text_RET_OPEN_FILL := 0x8CB09B

# ---- ROM code tables (2-byte handler addresses, indexed by 2 x (code & $7F)); the handlers by their address
const text_MEASURE_TABLE := 0x8CA29C
const text_LAYOUT_TABLE := 0x8CA339
const text_RENDER_TABLE := 0x8CA57D
const text_CHAR_TABLE := 0x8CA785
const text_SHIFT_TABLE := 0x8CA9D7
const text_MEASURE_KIND := {0x8CA1FC: "operand", 0x8CA202: "mark_60", 0x8CA224: "mark_61", 0x8CA2F0: "end"}
const text_LAYOUT_KIND := {
	0x8CA3C7: "pause", 0x8CA3DC: "nest", 0x8CA3F7: "nest", 0x8CA412: "nest", 0x8CA43A: "nest",
	0x8CA462: "remeasure", 0x8CA466: "remeasure", 0x8CA46A: "remeasure", 0x8CA46E: "copy",
	0x8CA476: "align", 0x8CA48E: "align", 0x8CA4A3: "align", 0x8CA4BB: "break", 0x8CA4C9: "copy_word",
	0x8CA4D7: "plain", 0x8CA38D: "number"}
## the nested strings: [pointer, the depth counted before (0) or after (1) the pointer is set]
const text_NEST_TARGET := {0x8CA3DC: [0x7E2210, 0], 0x8CA3F7: [0x7E2234, 0], 0x8CA412: [0x8CA431, 1],
		0x8CA43A: [0x8CA459, 1]}
## the alignment codes: [flags kept, flags set]
const text_ALIGN := {0x8CA476: [0xFFDF, 0x0010], 0x8CA48E: [0xFFCF, 0x0000], 0x8CA4A3: [0xFFEF, 0x0020]}
const text_RENDER_KIND := {0x8CA5D1: "delay", 0x8CA605: "input", 0x8CA66A: "input_page", 0x8CA6B5: "clear",
		0x8CA6BD: "char"}
const text_CHAR_KIND := {0x8CA7D9: "none", 0x8CA7DA: "wait", 0x8CA7F4: "mark", 0x8CA830: "mark"}
## the marks: [the width table entry, the list's end marker]
const text_MARK := {0x8CA7F4: [0x60, 0x0080], 0x8CA830: [0x61, 0x0081]}
## the flag codes: [flags kept, flags set]
const text_FLAG_CODE := {0x8CA86C: [0xFFFE, 0], 0x8CA876: [0xFFFF, 1], 0x8CA880: [0xFFFF, 2],
		0x8CA88A: [0xFFFD, 0], 0x8CA894: [0xFFFF, 4], 0x8CA89E: [0xFFFB, 0], 0x8CA8A8: [0xFFFF, 0x40],
		0x8CA8B2: [0xFFBF, 0]}
## the glyph-row placement: the row byte moves left by this many bits (8 - pen x mod 8)
const text_SHIFT := {0x8CA9E9: 8, 0x8CA9EC: 7, 0x8CA9F0: 6, 0x8CA9F5: 5, 0x8CA9F6: 4, 0x8CA9F7: 3, 0x8CA9F8: 2,
		0x8CA9F9: 1, 0x8CA9FA: 0}

const text_TILE_CORNER := 0xE572            # the box's corner tile the run sets before it lays out

var text_saved_streams: Array = []          # the pointers of the strings a nested string interrupts (the original's stack)


# ======================================================================================================== seams
# seam: hud.gd's block table (engine_parse_check.py allow-lists this override by name): the text hosts add no blocks.
func _u_init() -> void:
	super._u_init()


## 80:8650 the VRAM transfer request (hud.gd): the byte count; the source in dp $26..$28 and the word address in
## dp $2E. The readable queue takes the count directly (port-072: the block-form detour through hud.gd's
## dispatcher is gone).
# seam: 80:8650 through hud.gd's queue (its readable function), its existing name
func text_vram_transfer(count: int) -> void:
	hud_queue_vram(count & 0xFFFF)


## the data bank the text hosts run on (the VM handlers' PEA $8080 / PLB / PLB before the call)
const text_CALL_BANK := 0x80


## A text call's provider row (chain/rows.gd text_entry: the code word, the record, the bank, the return address)
## and the run index's producer step (port-050) at the glyph draw 8C:A960 / the window fill 8C:B2F2.
func text_call_entry(entry: int, code: int, rec: int, ret: int) -> void:
	if has_method("interrupt_point"):
		call("interrupt_point", "step", 0 if entry == text_GLYPH_ENTRY else 1)
	if Rows.on:
		Rows.text_entry(self, entry, code & 0xFFFF, rec, text_CALL_BANK, ret)


# ======================================================================================================== helpers
## the end of a text call (its return address is the label the provider's open row waits for)
func text_call_return(ret: int) -> void:
	if Rows.on:
		Rows.block(self, ret)


func text_stopped() -> bool:
	return not errors.is_empty()


func text_word(bus: int) -> int:
	return rd16(bus)


func text_put(bus: int, value: int) -> void:
	store(bus, value & 0xFFFF, 2)


func text_put_byte(bus: int, value: int) -> void:
	store(bus, value & 0xFF, 1)


func text_field(rec: int, field: int) -> int:
	return rd16(text_BANK + field + rec)


## 8C:AEC1 (port-165): the tab stop after `at`: the first byte of the stop table 7E:2000 (a screen sets it, the
## formula screen to $68, $88) that is not below the low byte of `at` + 1 (8-bit signed compare; dp $12 keeps that
## byte); the result keeps the high byte of `at` (the routine works in 8-bit A).
const text_TAB_STOPS := 0x7E2000
const text_DP_TAB_AFTER := 0x12
const text_TAB_STOPS_SCANNED := 0x100

func text_tab_stop(at: int) -> int:
	var after: int = ((at & 0xFF) + 1) & 0xFF
	text_put_byte(text_DP_TAB_AFTER, after)
	for x in text_TAB_STOPS_SCANNED:
		var stop_at: int = rd8(text_TAB_STOPS + x)
		if ((stop_at - after) & 0x80) == 0:
			return (at & 0xFF00) | stop_at
	return -1


## A stop table with no stop in its first $100 bytes stops by name (the original scans on through WRAM).
func text_tab_stop_found(at: int) -> bool:
	var after: int = ((at & 0xFF) + 1) & 0xFF
	for x in text_TAB_STOPS_SCANNED:
		if ((rd8(text_TAB_STOPS + x) - after) & 0x80) == 0:
			return true
	stop("set aside: 8C:AEC1 the tab stop past the stop table's first $100 bytes")
	return false


func text_set_field(rec: int, field: int, value: int) -> void:
	store(text_BANK + field + rec, value & 0xFFFF, 2)


## A sum of words the original adds with the overflow running on (CLC, then ADC ADC ...): each bit out of 16 bits
## enters the next addition.
func text_sum(terms: Array) -> int:
	var total: int = int(terms[0]) & 0xFFFF
	var spill := 0
	for i in range(1, terms.size()):
		var s: int = total + (int(terms[i]) & 0xFFFF) + spill
		spill = 1 if s > 0xFFFF else 0
		total = s & 0xFFFF
	return total


## A difference the original subtracts with the borrow running on (SEC, then SBC SBC ...).
func text_difference(terms: Array) -> int:
	var total: int = int(terms[0]) & 0xFFFF
	var borrow := 0
	for i in range(1, terms.size()):
		var d: int = total - (int(terms[i]) & 0xFFFF) - borrow
		borrow = 1 if d < 0 else 0
		total = d & 0xFFFF
	return total


## The word with its two bytes exchanged (XBA).
func text_swap(value: int) -> int:
	return ((value & 0xFF) << 8) | ((value >> 8) & 0xFF)


## The hardware multiplier: the word store sets both factors (low byte x high byte); the product is read back.
func text_multiply(factors: int) -> int:
	port_store(text_MULTIPLY, factors & 0xFFFF, 2, 0)
	return rd16(text_PRODUCT)


## The text stream's pointer (dp $22..$24) and its byte at `pos` (the original reads a word and keeps the low byte).
func text_stream_pointer() -> int:
	return rd8(text_DP_STREAM) | (rd8(text_DP_STREAM + 1) << 8) | (rd8(text_DP_STREAM + 2) << 16)


func text_stream_byte(pos: int) -> int:
	return rd16((text_stream_pointer() + pos) & 0xFFFFFF) & 0xFF


func text_stream_word(pos: int) -> int:
	return rd16((text_stream_pointer() + pos) & 0xFFFFFF)


## The width of glyph `index` in the font's width table (dp $92..$94).
func text_width_entry(index: int) -> int:
	var table: int = rd8(text_DP_WIDTHS) | (rd8(text_DP_WIDTHS + 1) << 8) | (rd8(text_DP_WIDTHS + 2) << 16)
	return rd16((table + (index & 0xFFFF)) & 0xFFFFFF) & 0xFF


## The handler a code table names for `code` (ROM data, read through the gated image), by kind.
func text_code_kind(table: int, kinds: Dictionary, code: int) -> Array:
	var handler: int = 0x8C0000 | rom16(table + ((code & 0x7F) << 1))
	return [str(kinds.get(handler, "")), handler]


## A text pointer advance: the stream word moves on by `pos` bytes (the bank byte stays).
func text_advance_stream(pos: int) -> void:
	text_put(text_DP_STREAM, rd16(text_DP_STREAM) + pos)


func text_buffer_put(at: int, value: int) -> void:
	text_put(text_LINE_BUFFER + at, value)


## port-106: the frame-logic pass a box nests while it prints or waits (PEI $22, PEI $24, JSL 8E:E3EF, then the two
## words back into dp $24 and $22): the whole pass runs nested on this host through the runner's `nested_pass` meta
## (its VM loop meets the re-entry guard $1438 and returns at once). Without that meta (unit replays) it stops by name.
func text_nested_pass(site: String) -> void:
	if not has_meta("nested_pass"):
		stop("8E:E3EF the frame-logic pass nested in a text host (JSL at %s) not transcribed" % site)
		return
	var stream_low: int = rd16(text_DP_STREAM)
	var stream_high: int = rd16(text_DP_STREAM + 2)
	(get_meta("nested_pass") as Callable).call(self, site)
	text_put(text_DP_STREAM + 2, stream_high)
	text_put(text_DP_STREAM, stream_low)


## The pad buttons a text wait ends on: B, Y, Start, A, X ($0104 & $D0C0).
const text_WAIT_BUTTONS := 0xD0C0


## 80:8597: the buttons in `buttons` are cleared from the pad latch $0104 (TRB).
func text_clear_buttons(buttons: int) -> void:
	text_put(text_INPUT, rd16(text_INPUT) & (~buttons & 0xFFFF))


## 8C:A5D4: the delay code: $0B6F = its operand / 2 (14 bits); a nested pass per frame until a wait button is down or
## the count runs out (a 16-bit DEC: 0 wraps), then the buttons seen are cleared from the latch.
func text_delay(operand: int) -> void:
	text_put(text_DELAY_FRAMES, (operand >> 1) & 0x3FFF)
	var buttons := 0
	while true:
		text_nested_pass("8CA5E2")
		if text_stopped():
			return
		buttons = rd16(text_INPUT) & text_WAIT_BUTTONS
		if buttons != 0:
			break
		text_put(text_DELAY_FRAMES, rd16(text_DELAY_FRAMES) - 1)
		if rd16(text_DELAY_FRAMES) == 0:
			break
	text_clear_buttons(buttons)


## The message box state (7E:0B79; bit 6 while a message is shown, bit 7 while it is going).
const text_MESSAGE_STATE := 0x800B79

## 8C:C9BA / 8C:C9D4 (port-108): a nested pass per frame while the message box state has `bit` (the JSL at `site`).
func text_wait_message_state(bit: int, site: String) -> void:
	while rd16(text_MESSAGE_STATE) & bit:
		text_nested_pass(site)
		if text_stopped():
			return


## 8C:A7DA: the wait code: a nested pass per frame until a wait button is down; those buttons are cleared.
func text_wait_button(site: String = "8CA7DE") -> void:
	while true:
		text_nested_pass(site)
		if text_stopped():
			return
		var buttons: int = rd16(text_INPUT) & text_WAIT_BUTTONS
		if buttons != 0:
			text_clear_buttons(buttons)
			return


# ==================================================================================================== the text run
## 8C:A198: draws the record's text from the stream pointer; returns the record (the exit Y).
func text_run(rec: int) -> int:
	text_corner_mark(rec)
	if text_stopped():
		return rec
	text_set_field(rec, text_LINE_LIMIT, text_difference([text_field(rec, text_BOX_WIDTH) << 3,
			text_field(rec, text_LEFT), text_field(rec, text_LEFT)]))
	text_put(text_LINE_BUFFER, 0)
	text_put(text_DP_RECORD, rec)
	text_set_field(rec, text_FLAGS, 0xFF7F & text_field(rec, text_FLAGS))
	text_saved_streams = []
	while not text_stopped():
		var outcome := text_line(rec)
		if outcome != "next_line":
			break
	return rd16(text_DP_RECORD) if not text_stopped() else rec


## One line: lay it out into the line buffer, then draw it. Returns "next_line", "done" or "stop".
func text_line(rec: int) -> String:
	if (text_field(rec, text_FLAGS) & text_FLAG_ALIGNED) != 0:
		text_put(text_DP_LINE_USED, 0)
	else:
		text_put(text_DP_LINE_USED, text_field(rec, text_PEN_X) - text_field(rec, text_LEFT))
	text_put(text_DP_PENDING_SPACE, 0)
	text_put(text_DP_LINE_FLAGS, text_field(rec, text_FLAGS))
	var filled := text_layout_line(rec)
	if text_stopped():
		return "stop"
	if not filled:
		return "stop"
	return text_draw_line(rec)


## The layout: word by word, measure the word (to the next space or line end), then copy it into the line buffer when
## it fits. Returns true when the line is ready to draw.
func text_layout_line(rec: int) -> bool:
	var at := 0                              # the line buffer's write position
	while not text_stopped():
		# measure (8C:A1D9)
		text_put(text_DP_WORD, 0)
		var pos := text_measure_word(rec)
		if text_stopped():
			return false
		var used: int = (rd16(text_DP_WORD) + rd16(text_DP_LINE_USED)) & 0xFFFF
		var limit: int = text_field(rec, text_LINE_LIMIT)
		var kept := used
		if used != limit and not below(used, limit):
			var flags: int = text_field(rec, text_FLAGS)
			if (flags & text_FLAG_NO_WRAP) != 0:
				kept = flags                 # the original keeps the flag word as the line's width here
			else:
				var word: int = rd16(text_DP_WORD)
				if below(word, text_field(rec, text_LINE_LIMIT)):
					return true              # the word moves to the next line: draw this one
				kept = word                  # a word wider than the line stays on it
		text_put(text_DP_LINE_USED, kept)
		# copy (8C:A311)
		var step := text_copy_word(rec, at)
		if text_stopped():
			return false
		at = int(step[1])
		if str(step[0]) == "draw":
			return true
	return false


## Measures one word from the stream pointer into dp $0A (and the trailing space into dp $02). Returns the stream
## offset reached (unused by the copy, which restarts at the pointer).
func text_measure_word(rec: int) -> int:
	var pos := 0
	while true:
		var code := text_stream_byte(pos)
		pos += 1
		if code == 0:
			return pos
		if code >= 0x80 and code < 0xC0:
			var k := text_code_kind(text_MEASURE_TABLE, text_MEASURE_KIND, code)
			match str(k[0]):
				"operand":
					pos += 2
				"mark_60":
					var w := text_sum([text_width_entry(0x60), rd16(text_DP_WORD)])
					text_put(text_DP_WORD, w + text_field(rd16(text_DP_RECORD), text_LETTER_GAP))
					if (text_field(rd16(text_DP_RECORD), text_FLAGS) & text_FLAG_BOLD) != 0:
						text_put(text_DP_WORD, rd16(text_DP_WORD) + 1)
				"mark_61":
					text_put(text_DP_WORD, text_sum([text_width_entry(0x61), rd16(text_DP_WORD),
							text_field(rd16(text_DP_RECORD), text_LETTER_GAP)]))
				"end":
					return pos
				_:
					stop("text run: measure code %02X has no handler (%06X)" % [code, int(k[1])])
					return pos
			continue
		if code == 0x0A:
			return pos
		if code == 0x20:
			var r: int = rd16(text_DP_RECORD)
			text_put(text_DP_PENDING_SPACE, text_sum([rd16(text_DP_PENDING_SPACE), text_field(r, text_SPACE_WIDTH),
					text_field(r, text_LETTER_GAP)]))
			return pos
		if code == 0x09:
			# 8C:A25A (port-165): the line so far moves on to the next tab stop; the step joins the trailing space
			var used: int = rd16(text_DP_LINE_USED)
			if not text_tab_stop_found(used):
				return pos
			var step: int = (text_tab_stop(used) - used) & 0xFFFF           # SEC SBC, then CLC ADC
			text_put(text_DP_PENDING_SPACE, step + rd16(text_DP_PENDING_SPACE))
			return pos
		# a glyph: the pending spaces join the word, then the glyph's width and the letter gap
		var glyph: int = ((code - 0x39 if code >= 0xC0 else code) - 0x20) & 0xFFFF
		text_put(text_DP_WORD, rd16(text_DP_PENDING_SPACE) + rd16(text_DP_WORD))
		text_put(text_DP_PENDING_SPACE, 0)
		var w2: int = (text_width_entry(glyph) + rd16(text_DP_WORD)) & 0xFFFF
		text_put(text_DP_WORD, w2 + text_field(rd16(text_DP_RECORD), text_LETTER_GAP))
	return pos


## Copies the measured word into the line buffer from position `at`. Returns [what next, the new position]:
## "measure" (the next word), "draw" (the line is complete).
func text_copy_word(rec: int, at: int) -> Array:
	var pos := 0
	while true:
		var code := text_stream_byte(pos)
		pos += 1
		if code >= 0x80 and code < 0xC0:
			text_put(text_DP_CODE, code)
			var k := text_code_kind(text_LAYOUT_TABLE, text_LAYOUT_KIND, code)
			var handler: int = int(k[1])
			match str(k[0]):
				"pause":
					text_buffer_put(at, code)
					at += 1
					text_buffer_put(at, text_stream_word(pos))
					pos += 2
					at += 2
					text_buffer_put(at, 0)
					continue
				"nest":
					text_enter_string(rec, handler, pos)
					return ["measure", at]
				"remeasure":
					return ["measure", at]
				"copy":
					text_buffer_put(at, code)
					at += 1
					continue
				"align":
					text_advance_stream(pos)
					var a: Array = text_ALIGN[handler]
					text_set_field(rec, text_FLAGS, (text_field(rec, text_FLAGS) & int(a[0])) | int(a[1]))
					return ["measure", at]
				"break":
					text_buffer_put(at, code)
					text_advance_stream(pos)
					return ["draw", at]
				"copy_word":
					text_buffer_put(at, code)
					at += 1
					text_advance_stream(pos)
					return ["measure", at]
				"plain":
					pass
				"number":
					text_number(at, code, pos)
					return ["stop", at]
				_:
					stop("text run: layout code %02X has no handler (%06X)" % [code, handler])
					return ["stop", at]
		# a plain character (8C:A4D8)
		if code == 0x0A:
			text_buffer_put(at, 0)
			text_advance_stream(pos)
			return ["draw", at]
		text_buffer_put(at, code)
		at += 1
		if code == 0:
			text_put(text_DP_CODE, 0)
			if text_field(rec, text_DEPTH) == 0:
				text_set_field(rec, text_FLAGS, text_FLAG_END | text_field(rec, text_FLAGS))
				return ["draw", at]
			text_set_field(rec, text_DEPTH, text_field(rec, text_DEPTH) - 1)
			text_leave_string()
			return ["measure", at - 1]
		if code == 0x20:
			text_advance_stream(pos)
			return ["measure", at]
	return ["stop", at]


## A nested string (codes $81..$84): the depth counts up, the current pointer (moved past the code) is saved, the
## stream continues in the nested string.
func text_enter_string(rec: int, handler: int, pos: int) -> void:
	var target: Array = text_NEST_TARGET[handler]
	if int(target[1]) == 0:
		text_set_field(rec, text_DEPTH, text_field(rec, text_DEPTH) + 1)
	text_saved_streams.append([(rd16(text_DP_STREAM) + pos) & 0xFFFF, rd16(text_DP_STREAM + 2)])
	var p: int = int(target[0])
	text_put(text_DP_STREAM + 1, p >> 8)
	text_put(text_DP_STREAM, p & 0xFFFF)
	if int(target[1]) == 1:
		text_set_field(rec, text_DEPTH, text_field(rec, text_DEPTH) + 1)


## The end of a nested string: the saved pointer comes back.
func text_leave_string() -> void:
	if text_saved_streams.is_empty():
		stop("text run: a nested string ends with no saved pointer (depth from an earlier call)")
		return
	var saved: Array = text_saved_streams.pop_back()
	text_put(text_DP_STREAM + 2, int(saved[1]))
	text_put(text_DP_STREAM, int(saved[0]))


## Codes $A1..$A8: a number from the digit table, formatted by 80:B3B0 / 80:B255 (set aside).
func text_number(at: int, code: int, pos: int) -> void:
	text_put(text_DP_PENDING_SPACE, rd16(text_DIGITS + ((code << 1) & 0x0F)))
	text_put(text_DP_PLANE_FLAGS, 0)
	stop("set aside: number_buffer 80:B3B0")


## Draws the laid-out line: alignment, then each buffer entry. Returns "next_line", "done" or "stop".
func text_draw_line(rec: int) -> String:
	var flags: int = text_field(rec, text_FLAGS)
	if (flags & text_FLAG_CENTER) != 0:
		text_set_field(rec, text_PEN_X, ((text_field(rec, text_LINE_LIMIT) - rd16(text_DP_LINE_USED)) & 0xFFFF) >> 1)
	elif (flags & text_FLAG_RIGHT) != 0:
		text_set_field(rec, text_PEN_X, text_difference([text_field(rec, text_BOX_WIDTH) << 3,
				rd16(text_DP_LINE_USED), text_field(rec, text_LEFT)]))
	var at := 0
	while not text_stopped():
		var code: int = rd16(text_LINE_BUFFER + at) & 0xFF
		at += 1
		if code == 0:
			return text_end_line(rec)
		if code >= 0x80 and code < 0xC0:
			text_put(text_DP_CODE, code)
			var k := text_code_kind(text_RENDER_TABLE, text_RENDER_KIND, code)
			match str(k[0]):
				"delay":
					text_delay(rd16(text_LINE_BUFFER + at))
					if text_stopped():
						return "stop"
					at += 2                       # 8C:A600: past the operand word
					continue
				"input", "input_page":
					text_confirm(rec, "8CA691" if str(k[0]) == "input_page" else "8CA62C")
					if text_stopped():
						return "stop"
					if str(k[0]) == "input_page":
						text_window_fill(rec, code, 0x8CA6B1)
						return "next_line"
					continue
				"clear":
					text_window_fill(rec, code, text_RET_PAGE_FILL)
					return "next_line"
				"char":
					pass
				_:
					stop("text run: render code %02X has no handler (%06X)" % [code, int(k[1])])
					return "stop"
		text_put_char(rec, code)
		if text_stopped():
			return "stop"
		flags = text_field(rec, text_FLAGS)
		if (flags & text_FLAG_SLOW) != 0 and (flags & text_FLAG_SLOW_LATCH) == 0:
			text_set_field(rec, text_FLAGS, text_FLAG_SLOW_LATCH | text_field(rec, text_FLAGS))
			text_nested_pass("8CA6DE")
			if text_stopped():
				return "stop"
			continue                              # 8C:A6E8 BRA $A6F3: the latch stays set
		text_set_field(rec, text_FLAGS, text_field(rec, text_FLAGS) & 0xFDFF)
	return "stop"


## The line's end: the text's end returns; else the pen moves to the next line; a full box waits for input (set aside).
func text_end_line(rec: int) -> String:
	if (text_field(rec, text_FLAGS) & text_FLAG_END) != 0:
		return "done"
	text_set_field(rec, text_PEN_X, text_field(rec, text_LEFT))
	text_set_field(rec, text_PEN_Y, text_sum([text_field(rec, text_PEN_Y), rd16(text_GLYPH_ROWS),
			text_field(rec, text_LINE_GAP)]))
	var bottom: int = (text_field(rec, text_BOX_HEIGHT) << 3) - rd16(text_GLYPH_ROWS)
	if not below(bottom & 0xFFFF, text_field(rec, text_PEN_Y)):
		return "next_line"
	text_set_field(rec, text_PEN_Y, text_field(rec, text_TOP))
	text_clear_buttons(rd16(text_INPUT) & text_WAIT_BUTTONS)
	if (rd16(text_SCREEN) & 0x80) == 0:
		text_wait_button("8CA741")
	if text_stopped():
		return "stop"
	text_window_fill(rec, 0, 0x8CA75B)
	return "next_line"


# ===================================================================================================== one character
## 8C:A761: one line-buffer entry at the pen: a control code's effect, a line feed, a space or a glyph.
func text_put_char(rec: int, code: int) -> void:
	text_put(text_DP_RECORD, rec)
	if code == 0:
		return
	var c := code
	if code >= 0x84:
		if code < 0xC0:
			var k := text_code_kind(text_CHAR_TABLE, text_CHAR_KIND, code)
			var handler: int = int(k[1])
			if text_FLAG_CODE.has(handler):
				var f: Array = text_FLAG_CODE[handler]
				text_set_field(rec, text_FLAGS, (text_field(rec, text_FLAGS) & int(f[0])) | int(f[1]))
				return
			match str(k[0]):
				"none":
					return
				"wait":
					text_wait_button()
					return
				"mark":
					text_mark(rec, handler)
					return
				_:
					stop("text run: character code %02X has no handler (%06X)" % [code, handler])
					return
		c = (code - 0x39) & 0xFFFF
	if c == 0x0A:
		text_set_field(rec, text_PEN_X, text_field(rec, text_LEFT))
		text_set_field(rec, text_PEN_Y, text_sum([rd16(text_GLYPH_ROWS), text_field(rec, text_LINE_GAP),
				text_field(rec, text_PEN_Y)]))
		return
	if c == 0x09:
		# 8C:A8D5 (port-165): the pen to the next tab stop after it (measured from the record's left edge)
		var from_left: int = text_difference([text_field(rec, text_PEN_X), text_field(rec, text_LEFT)])
		if not text_tab_stop_found(from_left):
			return
		text_set_field(rec, text_PEN_X, text_sum([text_tab_stop(from_left), text_field(rec, text_LEFT)]))
		return
	if c == 0x20:
		text_set_field(rec, text_PEN_X, text_field(rec, text_SPACE_WIDTH) + text_field(rec, text_PEN_X))
		return
	text_put(text_DP_CODE, c)
	text_put(text_DP_ROOM, text_difference([text_field(rec, text_BOX_WIDTH) << 3, text_field(rec, text_LEFT),
			text_field(rec, text_PEN_X)]))
	var width := text_width_entry((c - 0x20) & 0xFFFF)
	var r: int = rd16(text_DP_RECORD)
	if below(width, rd16(text_DP_ROOM)):
		text_put(text_DP_GLYPH_X, text_field(r, text_PEN_X))
		text_put(text_DP_GLYPH_Y, text_field(r, text_PEN_Y))
		if (text_field(r, text_FLAGS) & text_FLAG_BOLD) != 0:
			var glyph: int = rd16(text_DP_CODE)
			text_draw_glyph(r, glyph, text_RET_BOLD_FIRST)
			text_put(text_DP_GLYPH_X, rd16(text_DP_GLYPH_X) + 1)
			width = (text_draw_glyph(r, glyph, text_RET_BOLD_SECOND) + 1) & 0xFFFF
		else:
			width = text_draw_glyph(r, rd16(text_DP_CODE), text_RET_GLYPH)
		if text_stopped():
			return
	text_set_field(r, text_PEN_X, text_sum([width, text_field(r, text_LETTER_GAP), text_field(r, text_PEN_X)]))


## Codes $8A / $8B: a marked glyph (width table entry $60 / $61) at the pen, listed in the mark list.
func text_mark(rec: int, handler: int) -> void:
	var m: Array = text_MARK[handler]
	var count: int = rd16(text_MARKS) | 0x0400
	var product := text_multiply(count)
	text_put(text_MARKS, rd16(text_MARKS) + 1)
	var at: int = (4 + product) & 0xFFFF
	text_put(text_MARKS + at, text_swap(text_field(rec, text_PEN_X)) | text_field(rec, text_PEN_Y))
	at += 2
	var width := text_width_entry(int(m[0]))
	var r: int = rd16(text_DP_RECORD)
	text_set_field(r, text_PEN_X, text_sum([width, text_field(r, text_PEN_X), text_field(r, text_LETTER_GAP)]))
	text_put(text_MARKS + at, int(m[1]))


# ======================================================================================================= glyph draw
## 8C:A960: draws glyph `code` at the glyph pen (dp $46/$48) into the record's tile buffer, OR-ing each row with its
## one-pixel shadow (or the second plane), tile column by tile column, and queues every column it touches for VRAM.
## Returns the glyph's width.
func text_draw_glyph(rec: int, code: int, ret: int) -> int:
	text_call_entry(text_GLYPH_ENTRY, code, rec, ret)
	var glyph: int = (code - 0x20) & 0xFFFF
	text_put(text_DP_CODE, glyph)
	var at: int = (glyph + rd16(text_DP_WIDTHS)) & 0xFFFF
	text_put(text_DP_WIDTH, rd16(text_FONT_BANK + at) & 0xFF)
	var row_product := text_multiply(text_swap(rd16(text_DP_CODE)) | rd16(text_GLYPH_BYTES))
	var source: int = (rd16(text_FONT_ROWS) + row_product) & 0xFFFF
	var column_product := text_multiply(text_swap(rd16(text_DP_GLYPH_X) & 0x00F8) | text_field(rec, text_BOX_HEIGHT))
	var tile_row: int = rd16(text_DP_GLYPH_Y) + column_product
	text_put(text_DP_CODE, tile_row)
	text_put(text_DP_VRAM_AT, (tile_row & 0xFFFF) + text_field(rec, text_VRAM_BASE) + (1 if tile_row > 0xFFFF else 0))
	text_put(text_DP_STRIDE, text_field(rec, text_COLUMN_BYTES))
	text_put(text_DP_PLANE_FLAGS, text_field(rec, text_FLAGS))
	var tile: int = (((rd16(text_DP_CODE) << 1) & 0xFFFF) + text_field(rec, text_TILE_BASE)) & 0xFFFF
	text_put(text_DP_TILE_AT, tile)
	text_put(text_DP_SHIFT2, (rd16(text_DP_GLYPH_X) & 7) << 1)
	text_put(text_DP_DRAWN, 8)
	text_put(text_DP_COUNT, rd16(text_GLYPH_ROWS))
	while true:
		# one tile column: every glyph row
		while true:
			text_place_row(rd16(text_FONT_BANK + source) & 0xFF, tile)
			source = (source + 1) & 0xFFFF
			tile = (tile + 2) & 0xFFFF
			text_put(text_DP_COUNT, rd16(text_DP_COUNT) - 1)
			if rd16(text_DP_COUNT) == 0:
				break
		text_put(text_DP_SOURCE_HIGH, 0x7FA0)
		text_put(text_DP_SOURCE, rd16(text_DP_TILE_AT))
		text_put(text_DP_TARGET, rd16(text_DP_VRAM_AT))
		text_vram_transfer((rd16(0x000B3D) + 1) << 1)
		if not below(rd16(text_DP_DRAWN), rd16(text_DP_WIDTH)):
			break
		text_put(text_DP_DRAWN, rd16(text_DP_DRAWN) + 8)
		text_put(text_DP_COUNT, rd16(0x000B3D))
		text_put(text_DP_VRAM_AT, rd16(text_DP_VRAM_AT) + rd16(text_DP_STRIDE))
		tile = text_sum([rd16(text_DP_TILE_AT), rd16(text_DP_STRIDE), rd16(text_DP_STRIDE)])
		text_put(text_DP_TILE_AT, tile)
	# the shadow spills into the next tile column when the glyph ends at its edge
	var reach: int = ((rd16(text_DP_SHIFT2) >> 1) + rd16(text_DP_WIDTH)) & 0xFFFF
	if not below(reach, rd16(text_DP_DRAWN)):
		text_put(text_DP_SOURCE_HIGH, 0x7FA0)
		text_put(text_DP_SOURCE, text_sum([rd16(text_DP_TILE_AT), rd16(text_DP_STRIDE), rd16(text_DP_STRIDE)]))
		text_put(text_DP_TARGET, rd16(text_DP_VRAM_AT) + rd16(text_DP_STRIDE))
		text_vram_transfer((rd16(text_GLYPH_ROWS) + 1) << 1)
	var width: int = rd16(text_DP_WIDTH)
	text_call_return(ret)
	return width


## One glyph row into the tile at `tile` (bank $7F, 2 bytes a row: plane 0, plane 1) and the next tile column: the
## row's pixels left of the column edge go here, the rest into the next column; the shadow (one pixel right) goes one
## row down. Plane flags: bit 0 no shadow, bit 2 the second plane carries the ink, bit 3 ink in both planes.
func text_place_row(row: int, tile: int) -> void:
	var handler: int = 0x8C0000 | rom16(text_SHIFT_TABLE + rd16(text_DP_SHIFT2))
	if not text_SHIFT.has(handler):
		stop("text run: glyph shift handler %06X" % handler)
		return
	var bits: int = (row << int(text_SHIFT[handler])) & 0xFFFF
	text_put(text_DP_GLYPH_BITS, bits)
	text_put(text_DP_SHADOW_BITS, bits >> 1)
	var next_tile: int = tile
	for half in 2:
		# half 0: this tile column (the high bytes); half 1: the next column (the low bytes)
		var ink_cell: int = text_DP_GLYPH_BITS + (1 - half)
		var shadow_cell: int = text_DP_SHADOW_BITS + (1 - half)
		var t: int = text_TILE_BANK + next_tile
		var plane_flags: int = rd8(text_DP_PLANE_FLAGS)
		if (plane_flags & 0x04) != 0:
			if (plane_flags & 0x01) == 0:
				text_tile_store(t + 3, ~rd8(shadow_cell) & rd8(t + 3))
				text_tile_store(t + 2, rd8(shadow_cell) | rd8(t + 2))
			text_tile_store(t + 0, ~rd8(ink_cell) & rd8(t + 0))
			text_tile_store(t + 1, rd8(ink_cell) | rd8(t + 1))
		else:
			if (plane_flags & 0x01) == 0:
				text_tile_store(t + 2, ~rd8(shadow_cell) & rd8(t + 2))
				text_tile_store(t + 3, rd8(shadow_cell) | rd8(t + 3))
				plane_flags = rd8(text_DP_PLANE_FLAGS)
			if (plane_flags & 0x08) != 0:
				text_tile_store(t + 1, rd8(ink_cell) | rd8(t + 1))
				text_tile_store(t + 0, rd8(ink_cell) | rd8(t + 0))
			else:
				text_tile_store(t + 1, ~rd8(ink_cell) & rd8(t + 1))
				text_tile_store(t + 0, rd8(ink_cell) | rd8(t + 0))
		if half == 0:
			next_tile = text_sum([tile, rd16(text_DP_STRIDE), rd16(text_DP_STRIDE)])


## One store of the glyph draw into the tile buffer (8C:A960's STA abs,Y sites); on the tape clock with recorded
## text NMI splits each is an interrupt point (hud.gd split_steps)
func text_tile_store(at: int, value: int) -> void:
	if split_steps:
		hud_split_step("split_store")
	text_put_byte(at, value)


# ==================================================================================================== box corner
## 8C:B96B: the corner tile at the box's bottom-right map cell (skipped for borderless boxes), queued for VRAM.
func text_corner_mark(rec: int) -> void:
	if (text_field(rec, text_BOX_STATE) & text_STATE_NO_BORDER) != 0:
		return
	var product := text_multiply((text_field(rec, text_BOX_ROW) + text_field(rec, text_BOX_HEIGHT)) | 0x2000)
	var cell: int = text_sum([text_field(rec, text_BOX_COLUMN), text_field(rec, text_BOX_WIDTH), product, 0xFFFE])
	text_put(text_DP_CODE, cell)
	var at: int = (cell << 1) & 0xFFFF
	text_put(text_TILEMAP + at, text_TILE_CORNER)
	text_put(text_DP_SOURCE, at + text_TILEMAP_LOW)
	text_put(text_DP_SOURCE_BANK, 0x007F)
	text_put(text_DP_TARGET, rd16(text_DP_CODE) + text_TILEMAP_VRAM)
	text_vram_transfer(2)


# ===================================================================================================== window fill
## 8C:B2F2: clears the box's tile buffer: one DMA of the frame pattern (bank $C4) through the WRAM port per tile column
## (box width x height tiles of 16 bytes), then queues the buffer for VRAM in $800-byte parts (a frame wait between
## parts); the pen goes to the box's top left.
func text_window_fill(rec: int, caller_value: int, ret: int) -> void:
	text_call_entry(text_FILL_ENTRY, caller_value, rec, ret)
	var tiles := text_multiply(text_swap(text_field(rec, text_BOX_WIDTH)) | text_field(rec, text_BOX_HEIGHT))
	text_put(text_DP_COUNT, tiles)
	text_put(text_DP_SHIFT2, (tiles << 4) & 0xFFFF)
	text_put(text_DP_STRIDE, 0)
	while true:
		port_store(text_WRAM_ADDRESS, text_field(rec, text_TILE_BASE) + rd16(text_DP_STRIDE), 2, text_ROW_FILL_DMA)
		text_put_byte(text_DP_SOURCE_BANK, 0x7F)
		port_store(text_WRAM_BANK, 0x7F, 1, text_ROW_FILL_DMA)
		port_store(text_DMA1_PORT, 0x80, 1, text_ROW_FILL_DMA)
		port_store(text_DMA1_SOURCE, text_field(rec, text_PATTERN), 2, text_ROW_FILL_DMA)
		port_store(text_DMA1_SOURCE_BANK, 0xC4, 1, text_ROW_FILL_DMA)
		port_store(text_DMA1_COUNT, 0x0010, 2, text_ROW_FILL_DMA)
		port_store(text_DMA1_CONTROL, 0x00, 1, text_ROW_FILL_DMA)
		if split_steps:
			hud_split_step("split_fill")
		port_store(text_DMA_ENABLE, 0x02, 1, text_ROW_FILL_DMA)
		var s: int = rd16(text_DP_STRIDE) + 0x0010
		text_put(text_DP_STRIDE, s)
		text_put(text_DP_PLANE_FLAGS, rd16(text_DP_PLANE_FLAGS) + 0x0008 + (1 if s > 0xFFFF else 0))
		text_put(text_DP_COUNT, rd16(text_DP_COUNT) - 1)
		if rd16(text_DP_COUNT) == 0:
			break
	text_put(text_DP_SOURCE, text_field(rec, text_TILE_BASE))
	text_put(text_DP_TARGET, text_field(rec, text_VRAM_BASE))
	while true:
		var rest: int = rd16(text_DP_SHIFT2) - 0x0800
		if (rest & 0x8000) != 0:
			break
		text_put(text_DP_SHIFT2, rest)
		text_vram_transfer(0x0800)
		frame_wait(0x8CB36E)
		text_put(text_DP_SOURCE, 0x0800 + rd16(text_DP_SOURCE))
		text_put(text_DP_TARGET, 0x0400 + rd16(text_DP_TARGET))
	text_vram_transfer(rd16(text_DP_SHIFT2))
	text_set_field(rec, text_PEN_X, text_field(rec, text_LEFT))
	text_set_field(rec, text_PEN_Y, text_field(rec, text_TOP))
	text_call_return(ret)


# ======================================================================================================== box open
## 8C:B051: opens the record's box (after a pending frame wait): clear it, write its tilemap, set the pen, mark it open.
func text_box_open(rec: int) -> void:
	if rd16(text_DP_WAIT) != 0:
		text_put(text_DP_WAIT, 0)
		frame_wait(0x8CB057)
	text_put(text_DP_RECORD, rec)
	if (text_field(rec, text_BOX_STATE) & text_STATE_OPEN) != 0:
		return
	text_frame_fill(rec)
	if text_stopped():
		return
	text_set_field(rec, text_LINE_LIMIT, text_difference([text_field(rec, text_BOX_WIDTH) << 3,
			text_field(rec, text_LEFT), text_field(rec, text_LEFT)]))
	text_set_field(rec, text_PEN_X, text_field(rec, text_LEFT))
	text_set_field(rec, text_PEN_Y, text_field(rec, text_TOP))
	text_set_field(rec, text_BOX_STATE, text_STATE_OPEN | text_field(rec, text_BOX_STATE))
	text_put(text_MARKS, 0)
	text_set_field(rec, text_FLAGS, 0)


const Jungle = preload("res://engine/jungle/jungle.gd")

## The bordered open and close animations preserve their rectangle scratch while a nested pass runs.
func text_border_pass(site: String) -> void:
	var cells := [0x02, 0x04, 0x06, 0x08, 0x0E, 0x10]
	var saved: Array = []
	for cell in cells:
		saved.append(rd16(cell))
	if (rd16(text_SCREEN) & 0x80) == 0:
		text_nested_pass(site)
	for k in cells.size():
		text_put(int(cells[k]), int(saved[k]))


## Blink the input marker while the text's confirm latch is empty.
func text_confirm(rec: int, site: String) -> void:
	text_clear_buttons(rd16(text_INPUT) & text_WAIT_BUTTONS)
	while not text_stopped():
		var tick: int = rd16(0x800100) & 0x1F
		if tick == 0:
			text_corner_blank(rec)
		elif tick == 0x10:
			text_corner_mark(rec)
		text_nested_pass(site)
		if text_stopped():
			return
		var buttons: int = rd16(text_INPUT) & text_WAIT_BUTTONS
		if buttons != 0:
			text_clear_buttons(buttons)
			text_corner_mark(rec)
			return


## 8C:B922: the blank phase of the corner marker, read from the gated image.
func text_corner_blank(rec: int) -> void:
	if (text_field(rec, text_BOX_STATE) & text_STATE_NO_BORDER) != 0:
		return
	var product := text_multiply((text_field(rec, text_BOX_ROW) + text_field(rec, text_BOX_HEIGHT)) | 0x2000)
	var cell: int = text_sum([text_field(rec, text_BOX_COLUMN), text_field(rec, text_BOX_WIDTH), product, 0xFFFE])
	text_put(text_DP_CODE, cell)
	var at: int = (cell << 1) & 0xFFFF
	text_put(text_TILEMAP + at, rom16(0x8CB94A))
	text_put(text_DP_SOURCE, at + text_TILEMAP_LOW)
	text_put(text_DP_SOURCE_BANK, 0x007F)
	text_put(text_DP_TARGET, rd16(text_DP_CODE) + text_TILEMAP_VRAM)
	text_vram_transfer(2)


## 8C:B097: the window fill, then the box's tilemap rows into $7F:C800 (tile numbers counting down each column by the
## box height from the first tile), each row queued for VRAM; a box with a border has it drawn by 8C:B426 (set aside).
func text_frame_fill(rec: int) -> void:
	text_window_fill(rec, text_field(rec, text_BOX_STATE), text_RET_OPEN_FILL)
	text_put(text_DP_ROWS_DONE, 0)
	text_put(text_DP_ROW, text_field(rec, text_BOX_ROW))
	text_put(text_DP_COLUMN, text_field(rec, text_BOX_COLUMN))
	text_put(text_DP_WIDE, text_field(rec, text_BOX_WIDTH))
	var product := text_multiply(rd16(text_DP_ROW) | 0x4000)
	text_put(text_DP_MAP_AT, ((rd16(text_DP_COLUMN) << 1) & 0xFFFF) + product)
	text_put(text_DP_MAP_WORD, ((text_field(rec, text_VRAM_BASE) >> 3) | 0x2000) | text_field(rec, text_MAP_BITS))
	text_put(text_DP_MAP_END, ((rd16(text_DP_WIDE) << 1) & 0xFFFF) + rd16(text_DP_MAP_AT))
	text_map_row(rec)
	while true:
		# the row's end: 2 x width + start, the carry of the doubling joining the sum (ASL then ADC)
		var wide: int = rd16(text_DP_WIDE)
		text_put(text_DP_MAP_END, ((wide << 1) & 0xFFFF) + rd16(text_DP_MAP_AT) + ((wide >> 15) & 1))
		text_map_row(rec)
		if (text_field(rec, text_BOX_STATE) & text_STATE_NO_BORDER) == 0:
			Jungle.border(self, rec)
			if text_stopped():
				return
			if rd16(text_DP_ROWS_DONE) == text_field(rec, text_BOX_HEIGHT):
				text_corner_mark(rec)
				return
			text_border_pass("8CB18C")
			if text_stopped():
				return
		if rd16(text_DP_ROWS_DONE) == text_field(rec, text_BOX_HEIGHT):
			return


## One tilemap row: the map words from dp $0E up to dp $12, each the previous plus the box height; queued for VRAM.
func text_map_row(rec: int) -> void:
	var at: int = rd16(text_DP_MAP_AT)
	var word: int = rd16(text_DP_MAP_WORD)
	while true:
		text_put(text_TILEMAP + at, word)
		at = (at + 2) & 0xFFFF
		word = (word + text_field(rec, text_BOX_HEIGHT)) & 0xFFFF
		if at == rd16(text_DP_MAP_END):
			break
	text_put(text_DP_SOURCE, rd16(text_DP_MAP_AT) + text_TILEMAP_LOW)
	text_put(text_DP_SOURCE_BANK, 0x007F)
	text_put(text_DP_TARGET, (rd16(text_DP_MAP_AT) >> 1) + text_TILEMAP_VRAM)
	text_vram_transfer(rd16(text_DP_WIDE) << 1)
	text_put(text_DP_MAP_AT, rd16(text_DP_MAP_AT) + 0x0040)
	text_put(text_DP_MAP_WORD, rd16(text_DP_MAP_WORD) + 1)
	text_put(text_DP_ROWS_DONE, rd16(text_DP_ROWS_DONE) + 1)


# ======================================================================================================= box close
## 8C:B1AC: closes an open box (after a frame wait when asked): the PPU multiplier is set to $03FF x 1 so that a
## DMA from its result port fills each tilemap row of the box (one row wider and taller on each side) with $03FF,
## then the rows are queued back to VRAM bottom-up; the box state clears.
func text_box_close(rec: int, wait_first: bool) -> void:
	if wait_first:
		text_put(text_DP_WAIT, 0)
		frame_wait(0x8CB1B0)
	if (text_field(rec, text_BOX_STATE) & text_STATE_OPEN) == 0:
		return
	text_put(text_DP_RECORD, rec)
	port_store(text_M7_MATRIX_A, 0xFF, 1, 0)
	port_store(text_M7_MATRIX_A, 0x03, 1, 0)
	port_store(text_M7_MATRIX_B, 0x01, 1, 0)
	text_put(text_DP_ROW, text_field(rec, text_BOX_ROW))
	text_put(text_DP_COLUMN, text_field(rec, text_BOX_COLUMN))
	text_put(text_DP_WIDE, text_field(rec, text_BOX_WIDTH))
	var product := text_multiply((rd16(text_DP_ROW) - 1) | 0x4000)
	text_put(text_DP_MAP_AT, (((rd16(text_DP_COLUMN) - 1) << 1) & 0xFFFF) + product)
	text_put(text_DP_ROWS_DONE, text_field(rec, text_BOX_HEIGHT))
	text_put(text_DP_COUNT, text_field(rec, text_BOX_HEIGHT) + 2)
	while true:
		port_store(text_DMA1_SOURCE, rd16(text_DP_MAP_AT) + text_TILEMAP_LOW, 2, text_ROW_CLOSE_DMA)
		port_store(text_DMA1_COUNT, (rd16(text_DP_WIDE) + 2) << 1, 2, text_ROW_CLOSE_DMA)
		port_store(text_DMA1_SOURCE_BANK, 0x7F, 1, text_ROW_CLOSE_DMA)
		port_store(text_DMA1_PORT, 0x34, 1, text_ROW_CLOSE_DMA)
		port_store(text_DMA1_CONTROL, 0x81, 1, text_ROW_CLOSE_DMA)
		port_store(text_DMA_ENABLE, 0x02, 1, text_ROW_CLOSE_DMA)
		text_put(text_DP_MAP_AT, rd16(text_DP_MAP_AT) + 0x0040)
		text_put(text_DP_COUNT, rd16(text_DP_COUNT) - 1)
		if rd16(text_DP_COUNT) == 0:
			break
	product = text_multiply((rd16(text_DP_ROW) + rd16(text_DP_ROWS_DONE)) | 0x4000)
	text_put(text_DP_MAP_AT, (((rd16(text_DP_COLUMN) - 1) << 1) & 0xFFFF) + product)
	while true:
		text_put(text_DP_SOURCE_BANK, 0x007F)
		if below(rd16(text_DP_ROWS_DONE), 3):
			break
		text_close_row()
		if (text_field(rec, text_BOX_STATE) & text_STATE_NO_BORDER) == 0:
			Jungle.border(self, rec)
			text_border_pass("8CB29F")
			if text_stopped():
				return
	text_put(text_DP_ROWS_DONE, rd16(text_DP_ROWS_DONE) + 1)
	text_put(text_DP_ROWS_DONE, rd16(text_DP_ROWS_DONE) + 1)
	while true:
		text_close_row()
		if (rd16(text_DP_ROWS_DONE) & 0x8000) != 0:
			break
	text_set_field(rec, text_BOX_STATE, 0)


## One blanked tilemap row back to VRAM (the row above next).
func text_close_row() -> void:
	text_put(text_DP_SOURCE, rd16(text_DP_MAP_AT) + text_TILEMAP_LOW)
	text_put(text_DP_TARGET, (rd16(text_DP_MAP_AT) >> 1) + text_TILEMAP_VRAM)
	text_vram_transfer((rd16(text_DP_WIDE) + 2) << 1)
	text_put(text_DP_MAP_AT, rd16(text_DP_MAP_AT) - 0x0040)
	text_put(text_DP_ROWS_DONE, rd16(text_DP_ROWS_DONE) - 1)


# ===================================================================================================== text choice
## 8C:AB84: select a marked answer. The marked list carries the pen and glyph for each answer; the current
## marker is drawn, then a nested pass and the pad repeat gate run until movement, cancellation or confirmation.
## The selected index and marker cursor survive nested passes as locals, just as the original keeps them stacked.
func text_choose(rec: int, selected: int) -> int:
	if rd16(text_MARKS) == 0:
		stop("set aside: text choice without marks 8CAB89")
		return 0
	text_put(text_DP_RECORD, rec)
	text_put(0x800347, 0x000F)
	text_put(0x800349, 0x0005)
	text_put(text_DP_PENDING_SPACE, selected)
	var cursor := (4 + text_multiply(selected | 0x0400)) & 0xFFFF
	while not text_stopped():
		text_choice_pen(cursor)
		var saved_choice: int = rd16(text_DP_PENDING_SPACE)
		text_draw_glyph(rd16(text_DP_RECORD), rd16(text_MARKS + cursor + 2), 0x8CABC8)
		if text_stopped():
			return 0
		var buttons := 0
		while buttons == 0 and not text_stopped():
			text_nested_pass("8CABCC")
			if text_stopped():
				return 0
			buttons = text_choice_repeat(rd16(text_INPUT) & 0xDF00)
		text_put(text_DP_PENDING_SPACE, saved_choice)
		var moving_up: bool = (buttons & 0x0A00) != 0
		var moving_down: bool = (buttons & 0x0500) != 0
		if moving_up or moving_down:
			emit_sound(0x8CABF1 if moving_up else 0x8CAC49, 0x8C8662, 0x0003, rec)
			var next: int = (saved_choice + (-1 if moving_up else 1)) & 0xFFFF
			var outside: bool = (next & 0x8000) != 0 if moving_up else not below(next, rd16(text_MARKS))
			if outside:
				if (rd16(text_MARKS + 2) & 2) != 0:
					text_put(text_MARKS, 0)
					return 0xFFFF if moving_up else 0xFFFE
				next = (rd16(text_MARKS) - 1) & 0xFFFF if moving_up else 0
			text_choice_pen(cursor)
			text_choice_erase(rec, rd16(text_MARKS + cursor + 2))
			text_put(text_DP_PENDING_SPACE, next)
			cursor = (4 + text_multiply(next | 0x0400)) & 0xFFFF
		elif (buttons & 0x4000) != 0:
			text_clear_buttons(buttons)
			text_put(text_MARKS, 0)
			return 0xFFFF
		elif (buttons & 0x8000) != 0:
			emit_sound(0x8CACB7, 0x8C8662, 0x0012, rec)
			text_clear_buttons(0xFFF0)
			text_choice_pen(cursor)
			var answer: int = rd16(text_DP_PENDING_SPACE)
			text_choice_erase(rec, rd16(text_MARKS + cursor + 2))
			text_put(text_MARKS, 0)
			return answer
	return 0


## The answer's packed pen is stored as row in the low byte and horizontal pixel in the high byte.
func text_choice_pen(cursor: int) -> void:
	text_put(text_DP_GLYPH_Y, rd16(text_MARKS + cursor) & 0xFF)
	text_put(text_DP_GLYPH_X, (rd16(text_MARKS + cursor) >> 8) & 0xFF)


## 80:8838: a new button passes immediately; a held button passes after the initial and subsequent delays.
func text_choice_repeat(buttons: int) -> int:
	if buttons == 0 or (buttons & rd16(0x800345)) == 0:
		text_put(0x800345, buttons)
		text_put(0x800343, rd16(0x800347))
		return buttons
	text_put(0x800343, rd16(0x800343) - 1)
	if rd16(0x800343) != 0:
		return 0
	text_put(0x800343, rd16(0x800349))
	return buttons


## 8C:ACE6: restore the frame pattern under a marked glyph, including the following pixel column.
## This is the same erase operation used by the name screen; buffer stores remain native, with a provider rub row.
func text_choice_erase(rec: int, code: int) -> int:
	var glyph: int = code & 0xFFFF
	if not below(glyph, 0x00C0):
		glyph = (glyph - 0x0039) & 0xFFFF
	glyph = (glyph - 0x0020) & 0xFFFF
	if glyph == 0:
		return text_field(rec, text_SPACE_WIDTH)
	text_put(text_DP_CODE, glyph)
	text_put(text_DP_WIDTH, (rd16(text_FONT_BANK + ((glyph + rd16(text_DP_WIDTHS)) & 0xFFFF)) & 0xFF) + 1)
	text_put(0x16, text_field(rec, text_PATTERN))
	var gy: int = rd16(text_DP_GLYPH_Y)
	var source: int = (((gy & 7) << 1) + rd16(0x16)) & 0xFFFF
	var product := text_multiply(text_swap(rd16(text_DP_GLYPH_X) & 0xF8) | text_field(rec, text_BOX_HEIGHT))
	var cell: int = gy + product
	text_put(text_DP_CODE, cell)
	text_put(text_DP_VRAM_AT, cell + text_field(rec, text_VRAM_BASE) + (1 if cell > 0xFFFF else 0))
	text_put(text_DP_STRIDE, text_field(rec, text_COLUMN_BYTES))
	var tile: int = (((rd16(text_DP_CODE) << 1) & 0xFFFF) + text_field(rec, text_TILE_BASE)) & 0xFFFF
	text_put(text_DP_TILE_AT, tile)
	text_put(text_DP_SHIFT2, (rd16(text_DP_GLYPH_X) & 7) << 1)
	text_put(text_DP_DRAWN, 8)
	text_put(text_DP_COUNT, rd16(text_GLYPH_ROWS) + 1)
	var rubbed := PackedByteArray()
	while true:
		text_choice_erase_row(tile, source, rubbed)
		source = (source + 2) & 0xFFFF
		if not below((source - 0x10) & 0xFFFF, rd16(0x16)):
			source = rd16(0x16)
		tile = (tile + 2) & 0xFFFF
		text_put(text_DP_COUNT, rd16(text_DP_COUNT) - 1)
		if rd16(text_DP_COUNT) != 0:
			continue
		text_choice_erase_queue(rd16(text_DP_TILE_AT), rd16(text_DP_VRAM_AT))
		source = (((gy & 7) << 1) + rd16(0x16)) & 0xFFFF
		if not below(rd16(text_DP_DRAWN), rd16(text_DP_WIDTH)):
			break
		text_put(text_DP_DRAWN, rd16(text_DP_DRAWN) + 8)
		text_put(text_DP_COUNT, rd16(text_GLYPH_ROWS))
		text_put(text_DP_VRAM_AT, rd16(text_DP_VRAM_AT) + rd16(text_DP_STRIDE))
		tile = text_sum([rd16(text_DP_TILE_AT), rd16(text_DP_STRIDE), rd16(text_DP_STRIDE)])
		text_put(text_DP_TILE_AT, tile)
	var reach: int = ((rd16(text_DP_SHIFT2) >> 1) + rd16(text_DP_WIDTH)) & 0xFFFF
	if not below(reach, rd16(text_DP_DRAWN)):
		text_choice_erase_queue(text_sum([rd16(text_DP_TILE_AT), rd16(text_DP_STRIDE), rd16(text_DP_STRIDE)]),
				(rd16(text_DP_VRAM_AT) + rd16(text_DP_STRIDE)) & 0xFFFF)
	Rows.rub(rubbed)
	return rd16(text_DP_WIDTH)


## Restore the pattern through the erase mask in this tile column and the next, in the original store order.
func text_choice_erase_row(tile: int, source: int, rubbed: PackedByteArray) -> void:
	var shift: int = rd16(text_DP_SHIFT2) >> 1
	var mask: int = 0xFF00 >> shift
	text_put(text_DP_GLYPH_BITS, mask)
	var edge: int = (shift + rd16(text_DP_WIDTH) + 1) & 0xFFFF
	if below(edge, rd16(text_DP_DRAWN)):
		var end_pixel: int = edge & 7
		var value: int = end_pixel * 2
		var end_mask: int = (text_swap(value) >> end_pixel) if end_pixel < 3 else ((value << (8 - end_pixel)) & 0xFFFF)
		mask = (end_mask ^ mask) & 0xFF00
		text_put(text_DP_GLYPH_BITS, mask)
	var ink: int = rd16(text_FONT_BANK + source) & 0xFF
	for half in 2:
		var bits: int = (mask >> (8 if half == 0 else 0)) & 0xFF
		for plane in 2:
			var bus: int = text_TILE_BANK + ((tile + plane) & 0xFFFF)
			text_put_byte(text_DP_CODE, rd8(bus) & (bits ^ 0xFF))
			var value: int = (ink & bits) | rd8(text_DP_CODE)
			text_put_byte(bus, value)
			rubbed.append_array(PackedByteArray([bus & 0xFF, (bus >> 8) & 0xFF, value]))
		tile = text_sum([tile, rd16(text_DP_STRIDE), rd16(text_DP_STRIDE)])


func text_choice_erase_queue(tile: int, target: int) -> void:
	text_put(text_DP_SOURCE_HIGH, 0x7FA0)
	text_put(text_DP_SOURCE, tile)
	text_put(text_DP_TARGET, target)
	text_vram_transfer((rd16(text_GLYPH_ROWS) + 1) << 1)
