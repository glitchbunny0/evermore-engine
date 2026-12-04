## name_screen.gd — the name-entry screen (mission port-099) as readable logic over the mode host (`h`, a
## chain/mode_host.gd): the title's exit runs it when the save options ask for a new game (80:8C02).
##   80:8CAD  the menu preparation: forced blank (80:85D8), the font record, the text windows, then the screen's
##            picture set-up 8C:BB0A (mode 4 registers, three colour uploads, three VRAM uploads)
##   8D:8000  the screen's load: the eight text records' buffers, the frames of its three panels in the map buffer,
##            the title text, the letter grid (8C:BE83), the name box and the help text
##   8C:85E7  the song load (objpass/sound.gd, native)
##   8D:824F  the entry loop 8C:BBE4 on the name 7E:2210 with the letter grid record $03A5 and the name record
##            $0379: per frame the grid cursor (8C:BE20) and the name cursor (8C:BDF5) objects, the sprite pass, the
##            brightness step and the frame wait (8C:BA02), then the pad with its auto-repeat (80:8838): Left/Right
##            step the grid cursor, Up/Down move it a row, B puts the letter under it (8C:BD6E), Y takes the last
##            letter back (8C:BDA9); Start or the grid's end cell confirms: an empty name is refused
##            (8C:BF53) and the entry goes on; a name is committed: the word check 80:B172, then run() returns
##            true and the title's exit goes on into the main loop's fade-out 8E:E563 and the next mode's setup
##            call 80:8CC1 (the prologue, port-104).
## Every record keeps the original's WRAM layout (the text record fields of pass/text_hosts.gd); the letter grid
## and the glyph widths are read from the gated ROM image.
extends RefCounted

const Sound = preload("res://engine/objpass/sound.gd")
const Small = preload("res://engine/pass/small.gd")
const SpriteSystem = preload("res://engine/sprites/system.gd")
const Rows = preload("res://engine/chain/rows.gd")

var h                                   # the mode host
var rubbed := PackedByteArray()         # port-100: the rub-out's tile buffer stores (the picture provider's rub row)
var modal_wait: Callable                # an in-pass name screen uses the pass's own frame waits

func _init(host) -> void:
	h = host

# ---- the text records of the screen (offsets of pass/text_hosts.gd's record fields)
const name_TITLE_RECORD := 0x034D        # the screen's title text
const name_NAME_RECORD := 0x0379         # the name being entered
const name_GRID_RECORD := 0x03A5         # the letter grid
const name_HELP_RECORD := 0x0435         # the help line
const name_RECORDS := [0x034D, 0x0379, 0x03A5, 0x03DD, 0x0409, 0x0435, 0x046D, 0x0499]
const name_TILE_BUFFERS := [0xA000, 0xA500, 0xAA00, 0xAF00, 0xB400, 0xB900, 0xBE00, 0xC300]
const name_VRAM_SLOTS := [0x0C00, 0x0E80, 0x1100, 0x1380, 0x1600, 0x1880, 0x1B00, 0x1D80]
## pen spacing per record: [record, left, top, space width, letter gap, line gap]
const name_SPACING := [[0x034D, 0, 7, 4, 1, 1], [0x0379, 0, 2, 4, 1, 1], [0x03A5, 0, 4, 4, 1, 1],
	[0x0435, 0, 4, 4, 1, 1]]
## the box of each record: [record, column, row, width, height, column bytes]
const name_BOXES := {0x034D: [2, 1, 0x14, 3, 0x18], 0x03A5: [2, 9, 0x1C, 8, 0x40], 0x0379: [2, 5, 0x0D, 2, 0x10],
	0x0435: [2, 0x13, 0x1C, 6, 0x30]}
const name_BOX_PATTERN := 0x1F64         # the frame pattern's offset in bank $C4
const name_BOX_FIELD_24 := 0x24          # cleared with the map bits for every box
const name_BOX_STATE_BORDERLESS := 0x0001
## the panel frames drawn into the map buffer: [column, row, width, height]
const name_PANELS := [[1, 4, 0x0F, 4], [1, 8, 0x1E, 0x0A], [1, 0x12, 0x1E, 8]]
const name_TITLE_TEXT := 0xC52190
const name_HELP_TEXT := 0xC521AA

# ---- the letter grid record (beyond the text record's fields)
const name_GRID_ROWS := 0x2C
const name_GRID_COLUMNS := 0x2E
const name_GRID_CELLS := 0x30
const name_GRID_CELL_WIDTH := 0x32
const name_GRID_CELL_HEIGHT := 0x34
const name_GRID_CURSOR := 0x36
const name_GRID_SIZE := [4, 0x12]        # rows, columns
const name_GRID_LAST := 0x47             # the cursor's wrap (the grid's cells counted from zero)
const name_GRID_LETTERS := 0x8CB9B9      # the grid's letters in ROM, zero ends
const name_LETTER_DELETE := 0x7F         # the grid cell that takes a letter back
const name_LETTER_END := 0x7E            # the grid cell that confirms
const name_GLYPH_SHIFTED := 0xC0         # codes from here map down by $39 to their glyph
const name_GLYPH_SHIFT := 0x39
const name_GLYPH_FIRST := 0x20           # the font's first glyph code
const name_SPACE := 0x20

# ---- the name and its objects
const name_STRING := 0x7E2210            # the name being entered (zero ends)
const name_STRING_POINTER := 0x22        # dp: the name's long pointer (3 bytes)
const name_RECORD_POINTER := 0x8E        # dp: the current text record
const name_WIDTHS := 0x92                # dp: the font's width table (long pointer)
const name_GLYPH_X := 0x46
const name_GLYPH_Y := 0x48
const name_SCRATCH_CODE := 0x12
const name_SCRATCH_HALF := 0x14
const name_NAME_CURSOR := 0x0858         # the object that marks the name's end
const name_GRID_CURSOR_OBJECT := 0x0868  # the object on the grid's cell
const name_CURSOR_SCRIPTS := [[0x0868, 0x5D06], [0x0858, 0x5D02]]    # [object, its script record in bank $C4]
const name_SCRIPT_RECORDS := 0xC40000
const name_OBJECT_CURSOR := 0x00         # the object's script position (word) and bank (+2)
const name_OBJECT_RESTART := 0x03        # the script's start (word)
const name_OBJECT_DURATION := 0x05
const name_OBJECT_SPRITE := 0x06         # the sprite record (word, bank +8), 0: none
const name_OBJECT_ATTRIBUTE := 0x0C
const name_OBJECT_TICKS := 0x0E
const name_EMIT_RECORD := 0x26           # dp: the emit's sprite record (long)
const name_EMIT_X := 0x02
const name_EMIT_Y := 0x04
const name_EMIT_FLAGS := 0x06
const name_EMIT_PRIORITY := 0x36         # the cursors' sprite flags
const name_PALETTE_SOURCE := 0x90A8D0    # the cursor's colours ($0F rows of 16) and its entry
const name_PALETTE_ENTRY := 0x010F    # high byte: the first colour; low byte: the colours
const name_PALETTE_ROW := 6

# ---- pad, auto-repeat and sounds
const name_PAD := 0x0104
const name_PAD_MASK := 0xDF00            # all but Select and the low byte (A X L R)
const name_BUTTON_B := 0x8000
const name_BUTTON_Y := 0x4000
const name_BUTTON_START := 0x1000
const name_BUTTON_UP := 0x0800
const name_BUTTON_DOWN := 0x0400
const name_BUTTON_LEFT := 0x0200
const name_BUTTON_RIGHT := 0x0100
const name_REPEAT_COUNT := 0x0343
const name_REPEAT_HELD := 0x0345
const name_REPEAT_FIRST := 0x0347
const name_REPEAT_NEXT := 0x0349
const name_REPEAT_DELAYS := [0x000F, 0x0005]
const name_SOUND_MOVE := 0x0003
const name_SOUND_LETTER := 0x0040
const name_SOUND_DELETE := 0x003F
const name_SOUND_CONFIRM := 0x0012
const name_SONG := 0x0015

# ---- the load's NMIs outside a frame wait (CPU time: the original takes them inside its code)
## The text drawing of the load (8D:8000) runs through 14 frames, each ending in an NMI: two at the text hosts' frame
## waits (they take theirs there, runner.gd name_text_wait), the other 12 inside its code (taken after the drawing);
## the song load (8C:85E7) then runs 85 frames: the sender's echo waits and the IPL transfer with its NMIs mostly
## off, as runs [NMIs, frames without an NMI]. Witnessed the same, frame by frame, from 80:8CAD on, for Start at the
## title at 2300 and 2450 and entropy None and High; the engine takes them after the work they interrupt (no
## routine of the load reads the frame counter or the pad).
const name_TEXT_NMIS := 12
const name_SONG_FRAMES := [[20, 0], [0, 13], [1, 0], [0, 11], [1, 0], [0, 2], [1, 0], [0, 9], [1, 0], [0, 9],
	[1, 0], [0, 6], [10, 0]]

# ---- screen set-up (8C:BB0A)
const name_TEXT_STATE := 0x0B2B
const name_TEXT_QUEUE := [0x0B2F, 0x0B31]
const name_NMI_ENABLE := 0x4200
const name_NMI_ENABLE_SHADOW := 0x0E6D
const name_NMI_ENABLE_VALUE := 0x81
const name_NMI_SECOND_HOOK := 0x012B     # 3 bytes: 80:858B
const name_SCROLL_INVERSES := [0x0110, 0x0114, 0x0118]
const name_SCROLL_OFFSETS := [0x010E, 0x0112, 0x0116]
const name_PORTS := [0x2100, 0x2101, 0x2107, 0x2108, 0x210B, 0x2105, 0x212C, 0x212D, 0x2131, 0x2130, 0x2106]
const name_PORT_VALUES := [0x8F, 3, 0, 8, 2, 4, 0x13, 2, 0x41, 2, 0]
## colour uploads: [source, first colour byte, bytes]; VRAM uploads: [source, word address, bytes]
const name_COLOURS := [[0xC435B4, 0x0020, 0x0080], [0xC424E4, 0x0000, 0x0008], [0xC4252C, 0x0008, 0x0008]]
const name_VRAM := [[0xC42534, 0x1F80, 0x0080], [0xC425B4, 0x2000, 0x1000], [0xC43634, 0x0000, 0x0700]]
const name_TRANSFER_AUX := 0x30
const name_MAP_BUFFER := 0x7FC800
const name_FRAME_TILES := [0x0BF0, 0x0BF1, 0x0BF2, 0x0BF3, 0x0BF4, 0x0BF5, 0x0BF6, 0x0BF7]
const name_SAVE_SCREEN := 0x0B83
const name_SCREEN := 0x0106
const name_SCREEN_BLANK := 0x0080


# ================================================================================================ the screen
## 80:8C02 after the title's fade: the preparation, the load, the song, the entry loop. Returns false on a stop.
func run(bank: int) -> bool:
	h.set_meta("name_screen", "prepare")          # the runner logs the logic cells before each NMI from here on
	prepare_menu(bank)
	h.set_meta("name_screen", "load")
	if stopped():
		return false
	load_screen(bank)
	if stopped():
		return false
	h.run_nmis(name_TEXT_NMIS, "name_text")
	h.set_meta("name_screen", "song")
	sound(0x8C85E7, name_SONG, 0x8C8C0E)
	for run in name_SONG_FRAMES:
		h.run_nmis(run[0], "name_song")
		for i in run[1]:
			nmiless_frame()
	h.set_meta("name_screen", "loop")
	if stopped():
		return false
	h.put16(name_SCREEN, 0)
	h.put16(name_SAVE_SCREEN, 0x800F)
	h.put16(name_STRING_POINTER, name_STRING & 0xFFFF)
	h.put16(name_STRING_POINTER + 2, name_STRING >> 16)
	return enter_name()


## 8D:824F with the caller's string pointer already in dp $22..$24.
func enter_name() -> bool:
	var cursor: int = name_GRID_LAST
	while entry_loop(name_GRID_RECORD, name_NAME_RECORD, cursor):
		# 8D:825E: a confirmed empty name is refused (8C:BF53) and the entry goes on from the same cell
		if h.rd8(name_byte_at(0)) != 0:
			commit()
			return not stopped()
		refuse_empty_name()
		if stopped():
			return false
		cursor = h.get16(name_GRID_RECORD + name_GRID_CURSOR)
	return false


## 8C:E57B (VM opcode 7F): name a script-selected party member, then restore the current zone.
## The table operand is a byte offset; its pointer and the initial dog string stay in the gated image.
func run_story(vm, scene) -> void:
	modal_wait = Callable(scene, "wait_frame")
	scene.fade_out()
	if stopped():
		return
	Small.run(h, 0x808FED)
	scene.wait_frame()
	scene.clear_map()
	picture_setup(0x80)
	if stopped():
		return
	load_screen(0x80)
	if stopped():
		return
	h.interrupt_point("ring_overrun", 1)
	h.put16(name_SCREEN, 0)
	h.put16(name_SAVE_SCREEN, 0x800F)
	var member: int = vm.rw()
	h.put16(name_STRING_POINTER + 2, h.rom16(0x8CE600 + member) & 0xFF)
	h.put16(name_STRING_POINTER, h.rom16(0x8CE5FE + member))
	if h.get16(name_STRING_POINTER) == 0x2234:
		h.mode_copy_name(0x2234, 0xC50712)
	if not enter_name():
		return
	scene.fade_out()
	if stopped():
		return
	Small.run(h, 0x808FED)
	scene.clear_map()
	h.mode_init_display(0x80)
	scene.zone_picture_again()
	if stopped():
		return
	scene.wait_frame()
	h.mode_init_text_windows(0x80)
	h.hud_first_frame()
	h.put16(name_SCREEN, 0)
	h.put16(name_SAVE_SCREEN, 0x800F)


func wait_frame() -> void:
	if modal_wait.is_valid():
		modal_wait.call()
	else:
		h.mode_wait_frame()


## A frame without an NMI: the runner repeats its last boundary (host meta `bnd_nmiless`; none without a consumer).
func nmiless_frame() -> void:
	if h.has_meta("bnd_nmiless"):
		h.get_meta("bnd_nmiless").call(h)


func stopped() -> bool:
	return not h.errors.is_empty()


## The run's end inside the loop (it has no exit before the confirm): the boundary consumer closed (the runner's
## meta `boundary_closed`, the label) or the game counter reached the host's `name_horizon` meta (a logic-only run).
func horizon_reached() -> bool:
	if h.has_meta("boundary_closed"):
		h.stop("name screen: the boundary consumer closed at b%d (the run's horizon)" % int(h.get_meta("boundary_closed")))
		return true
	if h.has_meta("name_horizon") and h.get16(0x0100) >= int(h.get_meta("name_horizon")):
		h.stop("name screen: horizon counter %d reached" % int(h.get_meta("name_horizon")))
		return true
	return false


## A send to the sound driver through the native senders (objpass/sound.gd).
func sound(target: int, command: int, site: int) -> void:
	if not bool(h.get("me_sound_native")):
		h.stop("sound sender %06X at %06X: the name screen needs the native senders" % [target, site])
		return
	if Sound.sender(h, target, command, 0, false).is_empty() and h.errors.is_empty():
		h.stop("sound sender %06X at %06X failed" % [target, site])


# ------------------------------------------------------------------------------------------- 80:8CAD
func prepare_menu(bank: int) -> void:
	h.mode_blank_screen()
	h.mode_select_font(bank, 0)
	h.mode_init_text_windows(bank)
	picture_setup(bank)


## 8C:BB0A: the text queue reset, NMI on, scroll cells, mode 4 registers, colours and VRAM.
func picture_setup(bank: int) -> void:
	reset_text_queue()
	if stopped():
		return
	enable_nmi(bank)
	for cell in name_SCROLL_INVERSES:
		h.put16(cell, 0xFFFF)
	for cell in name_SCROLL_OFFSETS:
		h.put16(cell, 0)
	for i in name_PORTS.size():
		h.mode_io(bank, name_PORTS[i], name_PORT_VALUES[i], 1, 0x8CBB27)
	for c in name_COLOURS:
		h.mode_upload_colours(bank, c[0], c[1], c[2])
	for i in name_VRAM.size():
		if i == name_VRAM.size() - 1:
			h.put16(name_TRANSFER_AUX, 0)
		h.mode_queue_vram(name_VRAM[i][0], name_VRAM[i][1], name_VRAM[i][2])


## 8C:C8B9: an open title box closes first (8C:C8C4: the box close 8C:B1AC on the title record, after its frame
## wait); the queue's positions clear; the state keeps only its top bit.
func reset_text_queue() -> void:
	if h.get16(name_TEXT_STATE) & 0x7FFF:
		h.text_box_close(name_TITLE_RECORD, true)
		if stopped():
			return
	for cell in name_TEXT_QUEUE:
		h.put16(cell, 0)
	h.put16(name_TEXT_STATE, h.get16(name_TEXT_STATE) & 0x8000)


## 80:8507: NMI and auto-joypad on (and its shadow), the second NMI hook 80:858B.
func enable_nmi(bank: int) -> void:
	h.mode_io(bank, name_NMI_ENABLE, name_NMI_ENABLE_VALUE, 1, 0x808509)
	h.put8(name_NMI_ENABLE_SHADOW, name_NMI_ENABLE_VALUE)
	h.put16(name_NMI_SECOND_HOOK + 2, 0x0080)
	h.put16(name_NMI_SECOND_HOOK, 0x858B)


# ------------------------------------------------------------------------------------------- 8D:8000
func load_screen(bank: int) -> void:
	for i in name_RECORDS.size():
		h.put16(name_RECORDS[i] + h.text_TILE_BASE, name_TILE_BUFFERS[i])
	for i in name_RECORDS.size():
		h.put16(name_RECORDS[i] + h.text_VRAM_BASE, name_VRAM_SLOTS[i])
	for s in name_SPACING:
		h.put16(s[0] + h.text_LEFT, s[1])
		h.put16(s[0] + h.text_TOP, s[2])
		h.put16(s[0] + h.text_SPACE_WIDTH, s[3])
		h.put16(s[0] + h.text_LETTER_GAP, s[4])
		h.put16(s[0] + h.text_LINE_GAP, s[5])
	h.mode_fill_multiplication_rows(bank)
	for p in name_PANELS:
		draw_panel(bank, p[0], p[1], p[2], p[3])
	h.hud_upload_map()
	set_box(name_TITLE_RECORD)
	h.text_box_open(name_TITLE_RECORD)
	if stopped():
		return
	set_text(name_TITLE_TEXT)
	h.text_run(name_TITLE_RECORD)
	if stopped():
		return
	set_box(name_GRID_RECORD)
	h.text_box_open(name_GRID_RECORD)
	if stopped():
		return
	h.put16(name_GRID_RECORD + name_GRID_COLUMNS, name_GRID_SIZE[1])
	h.put16(name_GRID_RECORD + name_GRID_ROWS, name_GRID_SIZE[0])
	lay_out_grid(bank, name_GRID_RECORD)
	if stopped():
		return
	set_box(name_NAME_RECORD)
	h.text_box_open(name_NAME_RECORD)
	if stopped():
		return
	set_box(name_HELP_RECORD)
	h.text_box_open(name_HELP_RECORD)
	if stopped():
		return
	set_text(name_HELP_TEXT)
	h.text_run(name_HELP_RECORD)


func set_box(rec: int) -> void:
	var b: Array = name_BOXES[rec]
	h.put16(rec + h.text_BOX_COLUMN, b[0])
	h.put16(rec + h.text_BOX_ROW, b[1])
	h.put16(rec + h.text_BOX_WIDTH, b[2])
	h.put16(rec + h.text_BOX_HEIGHT, b[3])
	h.put16(rec + h.text_COLUMN_BYTES, b[4])
	h.put16(rec + name_BOX_FIELD_24, 0)
	h.put16(rec + h.text_MAP_BITS, 0)
	h.put16(rec + h.text_PATTERN, name_BOX_PATTERN)
	h.put16(rec + h.text_BOX_STATE, name_BOX_STATE_BORDERLESS)


func set_text(pointer: int) -> void:
	h.put16(name_STRING_POINTER, pointer & 0xFFFF)
	h.put16(name_STRING_POINTER + 2, pointer >> 16)


## 8C:BA0E: a panel's frame in the map buffer: corners, edges, the inside untouched. dp $02..$08 keep its geometry
## and dp $12 the last row's start (as the original leaves them).
func draw_panel(bank: int, column: int, row: int, width: int, height: int) -> void:
	h.put16(0x02, column)
	h.put16(0x04, row)
	h.put16(0x06, width)
	h.put16(0x08, height)
	h.mode_io(bank, h.mode_MULTIPLICAND, row | 0x2000, 2, 0x8CBA0E)
	var row_start: int = ((column + h.rd16((bank << 16) | h.mode_PRODUCT)) << 1) & 0xFFFF
	var t: Array = name_FRAME_TILES
	panel_row(row_start, width, t[0], t[1], t[2])
	for r in height - 2:
		row_start = (row_start + 0x40) & 0xFFFF
		map_put(row_start, t[3])
		map_put(row_start + 2 * width - 2, t[4])
	row_start = (row_start + 0x40) & 0xFFFF
	panel_row(row_start, width, t[5], t[6], t[7])
	h.put16(0x12, row_start)


func panel_row(at: int, width: int, left: int, middle: int, right: int) -> void:
	map_put(at, left)
	for i in width - 2:
		map_put(at + 2 + 2 * i, middle)
	map_put(at + 2 * width - 2, right)


func map_put(offset: int, tile: int) -> void:
	h.store(name_MAP_BUFFER + (offset & 0xFFFF), tile, 2)


## The glyph code of a letter (codes from $C0 map down) and its width from the font's width table.
func glyph_code(letter: int) -> int:
	return letter - name_GLYPH_SHIFT if letter >= name_GLYPH_SHIFTED else letter


func glyph_width(code: int) -> int:
	var table: int = h.get16(name_WIDTHS) | (h.get8(name_WIDTHS + 2) << 16)
	return h.rd16(((table & 0xFF0000) | ((table + code - name_GLYPH_FIRST) & 0xFFFF))) & 0xFF


## 8C:BE83: the letter grid: cells (columns x rows), the cell size from the box, then each letter centred in its
## cell, a new row when the next would pass the box's line limit.
func lay_out_grid(bank: int, rec: int) -> void:
	var columns: int = h.get16(rec + name_GRID_COLUMNS)
	h.mode_io(bank, h.mode_MULTIPLICAND, swap_bytes(columns) | h.get16(rec + name_GRID_ROWS), 2, 0x8CBE83)
	h.put16(rec + name_GRID_CELLS, h.rd16((bank << 16) | h.mode_PRODUCT))
	h.put16(rec + name_GRID_CURSOR, 0)
	h.put16(rec + name_GRID_CELL_WIDTH, divide(bank, h.get16(rec + h.text_LINE_LIMIT), columns & 0xFF, 0x8CBE9A))
	var tall: int = (h.get16(rec + h.text_COLUMN_BYTES) - h.get16(rec + h.text_TOP)) & 0xFFFF
	h.put16(rec + name_GRID_CELL_HEIGHT, divide(bank, tall, 4, 0x8CBEB4))
	h.put16(rec + h.text_PEN_X, (h.get16(rec + name_GRID_CELL_WIDTH) >> 1) + h.get16(rec + h.text_LEFT))
	h.put16(rec + h.text_PEN_Y, h.get16(rec + h.text_TOP))
	var i: int = 0
	while true:
		var letter: int = h.rom8(name_GRID_LETTERS + i)
		i += 1
		if letter == 0:
			return
		var code: int = glyph_code(letter)
		h.put16(name_SCRATCH_CODE, code)
		var cur: int = h.get16(name_RECORD_POINTER)
		var half: int = glyph_width(code) >> 1
		h.put16(name_SCRATCH_HALF, half)
		var used: int = (half + h.get16(cur + h.text_PEN_X) - h.get16(cur + h.text_LEFT)) & 0xFFFF
		if not h.mode_signed_below(used, h.get16(cur + h.text_LINE_LIMIT)):
			h.put16(cur + h.text_PEN_X, (h.get16(cur + name_GRID_CELL_WIDTH) >> 1) + h.get16(cur + h.text_LEFT))
			h.put16(cur + h.text_PEN_Y, (h.get16(cur + name_GRID_CELL_HEIGHT) + h.get16(cur + h.text_PEN_Y)) & 0xFFFF)
		h.put16(name_GLYPH_X, (h.get16(cur + h.text_PEN_X) - half) & 0xFFFF)
		h.put16(name_GLYPH_Y, h.get16(cur + h.text_PEN_Y))
		h.text_draw_glyph(cur, code, 0x8CBF45)
		if stopped():
			return
		h.put16(cur + h.text_PEN_X, (h.get16(cur + h.text_PEN_X) + h.get16(cur + name_GRID_CELL_WIDTH)) & 0xFFFF)


## The hardware divider ($4204 / $4206, results $4214): the quotient.
func divide(bank: int, dividend: int, divisor: int, row: int) -> int:
	h.mode_io(bank, 0x4204, dividend & 0xFFFF, 2, row)
	h.mode_io(bank, 0x4206, divisor & 0xFF, 1, row)
	return h.rd16((bank << 16) | 0x4214)


# ------------------------------------------------------------------------------------------- 8C:BBE4
## The entry loop on the grid `grid` and the name record `name_rec` from the cell `cursor`. Returns true on the
## confirm (Start, or B on the grid's end cell), false on a stop.
func entry_loop(grid: int, name_rec: int, cursor_cell: int) -> bool:
	var bank: int = 0x80
	h.put16(grid + name_GRID_CURSOR, cursor_cell)
	h.put16(name_REPEAT_FIRST, name_REPEAT_DELAYS[0])
	h.put16(name_REPEAT_NEXT, name_REPEAT_DELAYS[1])
	h.put16(name_RECORD_POINTER, name_rec)
	var count: int = name_length()
	if count != 0:
		var saved: int = h.get16(name_STRING_POINTER)
		h.text_run(name_rec)
		if stopped():
			return false
		h.put16(name_STRING_POINTER, saved)
	load_cursor_colours()
	for o in name_CURSOR_SCRIPTS:
		start_object(o[0], o[1])
	while true:
		if horizon_reached():
			return false
		place_grid_cursor(bank, grid)
		if stopped():
			return false
		place_name_cursor(h.get16(name_RECORD_POINTER))
		if stopped():
			return false
		SpriteSystem.run(h, 0x8096BA)
		Small.run(h, 0x808FED)
		end_frame()
		if stopped():
			return false
		var pressed: int = auto_repeat(h.get16(name_PAD) & name_PAD_MASK)
		if pressed == 0:
			continue
		var cursor: int = h.get16(grid + name_GRID_CURSOR)
		if pressed & name_BUTTON_LEFT:
			sound(0x8C8662, name_SOUND_MOVE, 0x8CBC5A)
			cursor -= 1
			if cursor < 0:
				cursor = name_GRID_LAST
			h.put16(grid + name_GRID_CURSOR, cursor)
		elif pressed & name_BUTTON_RIGHT:
			sound(0x8C8662, name_SOUND_MOVE, 0x8CBC7D)
			cursor += 1
			if h.mode_signed_below(cursor, name_GRID_LAST + 1):
				h.put16(grid + name_GRID_CURSOR, cursor)
			else:
				h.put16(grid + name_GRID_CURSOR, 0)
		elif pressed & name_BUTTON_UP:
			sound(0x8C8662, name_SOUND_MOVE, 0x8CBCA1)
			cursor = (cursor - h.get16(grid + name_GRID_COLUMNS)) & 0xFFFF
			if cursor & 0x8000:
				cursor = (cursor + h.get16(grid + name_GRID_CELLS)) & 0xFFFF
			h.put16(grid + name_GRID_CURSOR, cursor)
		elif pressed & name_BUTTON_DOWN:
			sound(0x8C8662, name_SOUND_MOVE, 0x8CBCC9)
			cursor = (cursor + h.get16(grid + name_GRID_COLUMNS)) & 0xFFFF
			if not h.mode_signed_below(cursor, h.get16(grid + name_GRID_CELLS)):
				cursor = (cursor - h.get16(grid + name_GRID_CELLS)) & 0xFFFF
			h.put16(grid + name_GRID_CURSOR, cursor)
		elif pressed & name_BUTTON_B:
			restart_object(name_NAME_CURSOR)
			var letter: int = h.rom8(name_GRID_LETTERS + h.get16(grid + name_GRID_CURSOR))
			if letter == name_LETTER_DELETE:
				count = take_back(count)
			elif letter == name_LETTER_END:
				return confirm()
			else:
				sound(0x8C8662, name_SOUND_LETTER, 0x8CBD13)
				count = put_letter(count, letter, h.get16(name_RECORD_POINTER))
		elif pressed & name_BUTTON_Y:
			count = take_back(count)
		elif pressed & name_BUTTON_START:
			return confirm()
		if stopped():
			return false
	return false


## 8C:BD54, the confirm (Start, or B on the grid's end cell): its sound, two frames, then the loop ends.
func confirm() -> bool:
	sound(0x8C8662, name_SOUND_CONFIRM, 0x8CBD57)
	for i in 2:
		if stopped():
			return false
		Small.run(h, 0x808FED)
		wait_frame()
	return not stopped()


## port-100 r2: a confirmed name. 8D:826E calls the word check 80:B172 and returns (8D:8272); run() then returns true
## and the title's exit goes on at 80:8C70 into the main loop's fade-out 8E:E563 (mode_blocks.gd mode_exit_title).
## port-104: the fade-out's first frame wait keeps the tag `commit` (the runner logs the image before its NMI under
## it and retags the rows after it `fade`), so a picture check still finds the name screen's last frame.
func commit() -> void:
	h.set_meta("name_screen", "commit")
	word_check(name_byte_at(0))


## 80:B172: the name word check. From each name position in turn the letters are matched against the word; the
## name's end stops the search, a whole match sets bit $20 of 7E:22E9. The word is the routine's own: letter k is
## matched by the two 16-bit immediate compares (CMP #imm, opcode $C9) at 80:B185 + 18 * k (the capital) and
## 80:B18A + 18 * k (the small form), read from the ROM; the word ends at the first k whose sites hold no compare.
const name_WORD_CAPITAL_AT := 0x80B185
const name_WORD_SMALL_AT := 0x80B18A
const name_WORD_STRIDE := 18
const name_COMPARE_IMMEDIATE := 0xC9
const name_WORD_FLAGS := 0x22E9
const name_WORD_FLAG := 0x0020

## the word's compare pairs [capital, small], each the 16-bit operand after a compare opcode
func word_compares() -> Array:
	var pairs: Array = []
	while true:
		var capital_at: int = name_WORD_CAPITAL_AT + name_WORD_STRIDE * pairs.size()
		var small_at: int = name_WORD_SMALL_AT + name_WORD_STRIDE * pairs.size()
		if h.rom8(capital_at) != name_COMPARE_IMMEDIATE or h.rom8(small_at) != name_COMPARE_IMMEDIATE:
			return pairs
		pairs.append([h.rom16(capital_at + 1), h.rom16(small_at + 1)])
	return pairs

func word_check(start: int) -> void:
	var word: Array = word_compares()
	if word.is_empty():
		h.stop("name screen: the word check 80:B172 holds no compare at 80:B185")
		return
	var at: int = start
	while true:
		var k: int = 0
		while k < word.size():
			var letter: int = h.rd8((at & 0xFF0000) | ((at + k) & 0xFFFF))
			if letter == 0:
				return
			if letter != word[k][0] and letter != word[k][1]:
				break
			k += 1
		if k == word.size():
			h.put16(name_WORD_FLAGS, h.get16(name_WORD_FLAGS) | name_WORD_FLAG)
			return
		at = (at & 0xFF0000) | ((at + 1) & 0xFFFF)


## 8C:BF53: the empty name's refusal: the mosaic ($2106) grows from $1F by $10 a frame to $4F, then shrinks from $5F
## to $1F, and goes off; the step lives in the grid cursor object's cell $0878.
const name_MOSAIC_STEP := 0x0878
const name_MOSAIC := 0x2106

func refuse_empty_name() -> void:
	h.put16(name_MOSAIC_STEP, 0x001F)
	var level: int = 0x001F
	while true:
		h.mode_io(0x80, name_MOSAIC, level & 0xFF, 1, 0x8CBF5B)
		end_frame()
		if stopped():
			return
		level = (h.get16(name_MOSAIC_STEP) + 0x10) & 0xFFFF
		h.put16(name_MOSAIC_STEP, level)
		if level == 0x005F:
			break
	while true:
		h.mode_io(0x80, name_MOSAIC, level & 0xFF, 1, 0x8CBF75)
		end_frame()
		if stopped():
			return
		level = (h.get16(name_MOSAIC_STEP) - 0x10) & 0xFFFF
		h.put16(name_MOSAIC_STEP, level)
		if level == 0x000F:
			break
	h.mode_io(0x80, name_MOSAIC, 0, 1, 0x8CBF8D)


## 8C:BD2A: the take-back sound, the name cursor restarts, the last letter goes (none: nothing).
func take_back(count: int) -> int:
	sound(0x8C8662, name_SOUND_DELETE, 0x8CBD30)
	restart_object(name_NAME_CURSOR)
	if count == 0:
		return 0
	return remove_letter(count - 1, h.get16(name_RECORD_POINTER))


## 80:B159: the name's length (bytes to its zero).
func name_length() -> int:
	var at: int = h.get16(name_STRING_POINTER) | (h.get8(name_STRING_POINTER + 2) << 16)
	var n: int = 0
	while h.rd8((at & 0xFF0000) | ((at + n) & 0xFFFF)) != 0:
		n += 1
	return n


func name_byte_at(i: int) -> int:
	var at: int = h.get16(name_STRING_POINTER) | (h.get8(name_STRING_POINTER + 2) << 16)
	return (at & 0xFF0000) | ((at + i) & 0xFFFF)


## 8C:BD6E: the letter goes in at `count` when it fits the name box (pen + width below left + line limit) and is
## drawn (8C:A761); returns the new count.
func put_letter(count: int, letter: int, rec: int) -> int:
	h.put16(name_RECORD_POINTER, rec)
	h.put16(name_SCRATCH_CODE, letter)
	var limit: int = (h.get16(rec + h.text_LINE_LIMIT) + h.get16(rec + h.text_LEFT)) & 0xFFFF
	h.put16(name_SCRATCH_HALF, limit)
	var reach: int = (glyph_width(glyph_code(letter)) + h.get16(rec + h.text_PEN_X)) & 0xFFFF
	if not h.mode_signed_below(reach, limit):
		return count
	h.store(name_byte_at(count), letter, 2)
	h.text_put_char(rec, letter)
	return count + 1


## 8C:BDA9: the letter at `at` is cleared (with the byte after it, a word store) and the pen moves back over it: a
## space by the record's space width, a glyph by its width and the letter gap, rubbed out by 8C:ACE6.
func remove_letter(at: int, rec: int) -> int:
	var letter: int = h.rd8(name_byte_at(at))
	h.put16(name_SCRATCH_CODE, letter)
	h.store(name_byte_at(at), 0, 2)
	if letter == name_SPACE:
		h.put16(rec + h.text_PEN_X, (h.get16(rec + h.text_PEN_X) - h.get16(rec + h.text_SPACE_WIDTH)) & 0xFFFF)
		return at
	var code: int = glyph_code(letter)
	h.put8(name_GLYPH_Y, h.get8(rec + h.text_PEN_Y))
	# two chained 8-bit subtractions: a borrow out of the first takes one more off the second
	var after_gap: int = h.get8(rec + h.text_PEN_X) - h.get8(rec + h.text_LETTER_GAP)
	var pen: int = (after_gap - glyph_width(code) - (1 if after_gap < 0 else 0)) & 0xFF
	h.put8(name_GLYPH_X, pen)
	h.put8(rec + h.text_PEN_X, pen)
	rub_out(rec, letter)
	return at


# ---- 8C:ACE6: the rub-out of one glyph (dp cells as the original leaves them)
const name_RUB_WIDTH := 0x08             # the glyph's width + 1
const name_RUB_PATTERN := 0x16           # the record's frame pattern (its first row) in bank $C4
const name_RUB_VRAM := 0x0C              # the tile column's VRAM word address
const name_RUB_STRIDE := 0x02            # bytes from one tile column to the next
const name_RUB_TILE := 0x0A              # the tile column's offset in bank $7F
const name_RUB_SHIFT2 := 0x06            # 2 x (glyph x mod 8)
const name_RUB_EDGE := 0x42              # the pixel column after this tile column (8, 16, ...)
const name_RUB_ROWS := 0x32              # rows left in this tile column
const name_RUB_MASK := 0x0E              # high byte: this column's pixels, low byte: the next column's
const name_TILE_BANK := 0x7F0000
const name_PATTERN_BANK := 0xC40000

## The first table's mask (8C:AD64, from $00FF): the pixels from the glyph's x to the column's right edge.
static func rub_start_mask(shift: int) -> int:
	return 0xFF00 >> shift

## The second table (8C:AD9E): its handlers work on 2 x the end pixel as the original hands them (not a mask).
static func rub_end_value(end_pixel: int) -> int:
	var v: int = end_pixel * 2
	match end_pixel:
		0, 1, 2:
			return (((v & 0xFF) << 8) | ((v >> 8) & 0xFF)) >> end_pixel
		_:
			return (v << (8 - end_pixel)) & 0xFFFF


## Restores the frame pattern under the glyph `letter` at the glyph pen (dp $46/$48) in record `rec`'s tile
## buffer, tile column by tile column (two bytes a row, both planes from the pattern row), each column queued for
## VRAM; returns the glyph's width + 1.
func rub_out(rec: int, letter: int) -> int:
	var glyph: int = (glyph_code(letter) - name_GLYPH_FIRST) & 0xFFFF
	if glyph == 0:
		return h.get16(rec + h.text_SPACE_WIDTH)
	h.put16(name_SCRATCH_CODE, glyph)
	var width_at: int = (glyph + h.get16(name_WIDTHS)) & 0xFFFF
	h.put16(name_RUB_WIDTH, (h.rom16(name_PATTERN_BANK | width_at) & 0xFF) + 1)
	var pattern: int = h.get16(rec + h.text_PATTERN)
	h.put16(name_RUB_PATTERN, pattern)
	var gx: int = h.get16(name_GLYPH_X)
	var gy: int = h.get16(name_GLYPH_Y)
	var source: int = (((gy & 7) << 1) + pattern) & 0xFFFF
	h.mode_io(0x80, h.mode_MULTIPLICAND, swap_bytes(gx & 0xF8) | h.get16(rec + h.text_BOX_HEIGHT), 2, 0x8CACF9)
	var cell: int = (gy + h.rd16(0x800000 | h.mode_PRODUCT)) & 0xFFFF
	h.put16(name_SCRATCH_CODE, cell)
	h.put16(name_RUB_VRAM, (cell + h.get16(rec + h.text_VRAM_BASE)) & 0xFFFF)
	h.put16(name_RUB_STRIDE, h.get16(rec + h.text_COLUMN_BYTES))
	var tile: int = ((cell << 1) + h.get16(rec + h.text_TILE_BASE)) & 0xFFFF
	h.put16(name_RUB_TILE, tile)
	h.put16(name_RUB_SHIFT2, (gx & 7) << 1)
	h.put16(name_RUB_EDGE, 8)
	h.put16(name_RUB_ROWS, (h.get16(h.text_GLYPH_ROWS & 0xFFFF) + 1) & 0xFFFF)
	rubbed = PackedByteArray()
	var at: int = tile
	while true:
		rub_row(at, source)
		source = (source + 2) & 0xFFFF
		if not h.mode_signed_below((source - 0x10) & 0xFFFF, h.get16(name_RUB_PATTERN)):
			source = h.get16(name_RUB_PATTERN)
		at = (at + 2) & 0xFFFF
		var rows: int = (h.get16(name_RUB_ROWS) - 1) & 0xFFFF
		h.put16(name_RUB_ROWS, rows)
		if rows != 0:
			continue
		rub_queue(h.get16(name_RUB_TILE), h.get16(name_RUB_VRAM))
		source = (((gy & 7) << 1) + h.get16(name_RUB_PATTERN)) & 0xFFFF
		if not h.mode_signed_below(h.get16(name_RUB_EDGE), h.get16(name_RUB_WIDTH)):
			break
		h.put16(name_RUB_EDGE, (h.get16(name_RUB_EDGE) + 8) & 0xFFFF)
		h.put16(name_RUB_ROWS, h.get16(h.text_GLYPH_ROWS & 0xFFFF))
		h.put16(name_RUB_VRAM, (h.get16(name_RUB_VRAM) + h.get16(name_RUB_STRIDE)) & 0xFFFF)
		h.put16(name_RUB_TILE, (h.get16(name_RUB_TILE) + 2 * h.get16(name_RUB_STRIDE)) & 0xFFFF)
		at = h.get16(name_RUB_TILE)
	var reach: int = (h.get16(name_RUB_SHIFT2) >> 1) + h.get16(name_RUB_WIDTH)
	if not h.mode_signed_below(reach & 0xFFFF, h.get16(name_RUB_EDGE)):
		rub_queue((h.get16(name_RUB_TILE) + 2 * h.get16(name_RUB_STRIDE)) & 0xFFFF,
			(h.get16(name_RUB_VRAM) + h.get16(name_RUB_STRIDE)) & 0xFFFF)
	Rows.rub(rubbed)
	return h.get16(name_RUB_WIDTH)


## One row: the mask for this tile column and the next, then the pattern byte under the mask into both planes of the
## row here (high byte) and in the next tile column (low byte).
func rub_row(at: int, source: int) -> void:
	var shift: int = h.get16(name_RUB_SHIFT2) >> 1
	var mask: int = rub_start_mask(shift)
	h.put16(name_RUB_MASK, mask)
	var end_pixel: int = shift + h.get16(name_RUB_WIDTH) + 1
	if h.mode_signed_below(end_pixel & 0xFFFF, h.get16(name_RUB_EDGE)):
		mask = (rub_end_value(end_pixel & 7) ^ mask) & 0xFF00
		h.put16(name_RUB_MASK, mask)
	var ink: int = h.rom8(name_PATTERN_BANK | source)
	rub_merge(at, (mask >> 8) & 0xFF, ink)
	rub_merge((at + 2 * h.get16(name_RUB_STRIDE)) & 0xFFFF, mask & 0xFF, ink)


func rub_merge(at: int, mask: int, ink: int) -> void:
	for plane in 2:
		var bus: int = name_TILE_BANK | ((at + plane) & 0xFFFF)
		h.put8(name_SCRATCH_CODE, h.rd8(bus) & (mask ^ 0xFF))
		var value: int = (ink & mask) | h.get8(name_SCRATCH_CODE)
		h.store(bus, value, 1)
		rubbed.append_array(PackedByteArray([bus & 0xFF, (bus >> 8) & 0xFF, value]))


## A rubbed tile column back to VRAM (80:8650 from bank $7F).
func rub_queue(tile: int, vram: int) -> void:
	h.put16(0x27, 0x7FA0)
	h.put16(0x26, tile)
	h.put16(0x2E, vram)
	h.hud_queue_vram(((h.get16(h.text_GLYPH_ROWS & 0xFFFF) + 1) << 1) & 0xFFFF)


## The cursor colours: row 6 of the sprite colours from 90:A8D0 (90:CFDB's colours 1 to 15).
func load_cursor_colours() -> void:
	load_colours(name_PALETTE_SOURCE & 0xFFFF, name_PALETTE_ROW)


## 90:CFDB - a bank-$90 colour record `record` to sprite colour row `row`: `entry` (high byte the first colour, low
## byte the count; $010F at this head) names the colours; the queue cells get the source (dp $26/$28) and the CGRAM
## index (dp $2E: row x 8 + $80 + the first colour), then 80:85FA queues twice the count in bytes. The adds keep the
## original's carries (each shift's top bit carried into the next add).
func load_colours(record: int, row: int, entry: int = name_PALETTE_ENTRY) -> void:
	var first: int = (entry >> 8) & 0xFF
	var doubled: int = first << 1
	var source: int = (doubled & 0xFFFF) + (record & 0xFFFF) + (doubled >> 16)
	h.put16(0x26, source & 0xFFFF)
	h.put16(0x28, name_PALETTE_SOURCE >> 16)
	var index: int = row & 0xFFFF
	var carry := 0
	for shift in 3:
		carry = (index >> 15) & 1
		index = (index << 1) & 0xFFFF
	index += 0x80 + carry
	carry = index >> 16
	index = ((index & 0xFFFF) + first + carry) & 0xFFFF
	h.put16(0x2E, index)
	SpriteSystem.run(h, 0x8085FA, 0, (entry & 0xFF) << 1)


## 90:80CE: the object's script record (90:817B), then one run of its script (90:80D2).
func start_object(obj: int, record: int) -> void:
	var start: int = h.rom16(name_SCRIPT_RECORDS | record)
	h.put16(obj + name_OBJECT_RESTART, start)
	h.put16(obj + name_OBJECT_CURSOR, start)
	h.put16(obj + name_OBJECT_TICKS, 0)
	h.put8(obj + name_OBJECT_CURSOR + 2, h.rom8(name_SCRIPT_RECORDS | (record + 2)))
	h.put8(obj + name_OBJECT_DURATION, 1)
	h.run_scripts(obj)


## 90:8115: the object's script back to its start.
func restart_object(obj: int) -> void:
	h.put16(obj + name_OBJECT_CURSOR, h.get16(obj + name_OBJECT_RESTART))


## 8C:BE20: the grid cursor object at the cursor's cell (row and column by the divider), then its sprite.
func place_grid_cursor(bank: int, grid: int) -> void:
	var cursor: int = h.get16(grid + name_GRID_CURSOR)
	h.mode_io(bank, 0x4204, cursor, 2, 0x8CBE20)
	h.mode_io(bank, 0x4206, h.get8(grid + name_GRID_COLUMNS), 1, 0x8CBE26)
	var row: int = h.rd16((bank << 16) | 0x4214)
	h.put16(name_EMIT_Y, row)
	var column: int = h.rd16((bank << 16) | h.mode_PRODUCT)
	h.mode_io(bank, h.mode_MULTIPLICAND, swap_bytes(column) | h.get16(grid + name_GRID_CELL_WIDTH), 2, 0x8CBE37)
	h.put16(name_EMIT_X, ((h.get16(grid + h.text_BOX_COLUMN) << 3) + h.rd16((bank << 16) | h.mode_PRODUCT)
		+ h.get16(grid + h.text_LEFT)) & 0xFFFF)
	h.mode_io(bank, h.mode_MULTIPLICAND, swap_bytes(h.get16(name_EMIT_Y)) | h.get16(grid + name_GRID_CELL_HEIGHT), 2,
		0x8CBE37)
	h.put16(name_EMIT_Y, ((h.get16(grid + h.text_BOX_ROW) << 3) + h.get16(grid + h.text_TOP)
		+ h.rd16((bank << 16) | h.mode_PRODUCT)) & 0xFFFF)
	h.put16(name_EMIT_FLAGS, name_EMIT_PRIORITY)
	h.run_scripts(name_GRID_CURSOR_OBJECT)
	if stopped():
		return
	emit_object(name_GRID_CURSOR_OBJECT)


func swap_bytes(v: int) -> int:
	return ((v & 0xFF) << 8) | ((v >> 8) & 0xFF)


## 8C:BDF5: the name cursor object at the name record's pen, then its sprite.
func place_name_cursor(rec: int) -> void:
	h.put16(name_EMIT_X, ((h.get16(rec + h.text_BOX_COLUMN) << 3) + h.get16(rec + h.text_PEN_X)) & 0xFFFF)
	h.put16(name_EMIT_Y, ((h.get16(rec + h.text_BOX_ROW) << 3) + h.get16(rec + h.text_PEN_Y)
		+ h.get16(h.text_GLYPH_ROWS & 0xFFFF)) & 0xFFFF)
	h.put16(name_EMIT_FLAGS, name_EMIT_PRIORITY)
	h.run_scripts(name_NAME_CURSOR)
	if stopped():
		return
	emit_object(name_NAME_CURSOR)


## 90:81BD: an object's sprite (its record, bank and attribute bits into the emit's cells), drawn by 80:9032.
func emit_object(obj: int) -> void:
	var record: int = h.get16(obj + name_OBJECT_SPRITE)
	if record == 0:
		return                              # 90:81EF: no sprite this frame
	h.put16(name_EMIT_RECORD, record)
	h.put8(name_EMIT_RECORD + 2, h.get8(obj + name_OBJECT_SPRITE + 2))
	h.put8(name_EMIT_FLAGS, h.get8(name_EMIT_FLAGS) | h.get8(obj + name_OBJECT_ATTRIBUTE))
	SpriteSystem.run(h, 0x809032)


## 8C:BA02: the brightness step (8E:E5BD: toward the latch $0B83 while it is active and the screen is not blanked),
## the music fade step (8C:89B7), the frame wait.
func end_frame() -> void:
	var latch: int = h.get16(name_SAVE_SCREEN)
	if not (h.get16(name_SCREEN) & name_SCREEN_BLANK) and (latch & 0x8000):
		var target: int = latch & 0xFF
		var current: int = h.get8(name_SCREEN)
		if current != target:
			current += 1 if target > current else -1
			h.put8(name_SCREEN, current)
		if current == target:
			h.put16(name_SAVE_SCREEN, 0)
	Small.run(h, 0x8C89B7)
	wait_frame()


## 80:8838: the pad's auto-repeat: a new press passes at once and arms the first delay; held, it passes again each
## time the delay runs out (then the shorter delay); nothing pressed clears it. Returns the buttons that pass.
func auto_repeat(buttons: int) -> int:
	if buttons == 0 or (buttons & h.get16(name_REPEAT_HELD)) == 0:
		h.put16(name_REPEAT_HELD, buttons)
		h.put16(name_REPEAT_COUNT, h.get16(name_REPEAT_FIRST))
		return buttons
	var left: int = (h.get16(name_REPEAT_COUNT) - 1) & 0xFFFF
	h.put16(name_REPEAT_COUNT, left)
	if left != 0:
		return 0
	h.put16(name_REPEAT_COUNT, h.get16(name_REPEAT_NEXT))
	return buttons
