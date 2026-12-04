## formula_screen.gd — the alchemy formula screen (mission port-165) as readable logic over the mode host (`h`):
## VM opcode 63 (8C:E376) runs it inside a VM call, the way opcode 7F runs the name screen (chain/name_screen.gd):
##   8E:E53B  the screen fades out; 80:8FED; a frame (80:858C); the map buffer cleared and queued (8C:B2EA)
##   8C:BB0A  the full screen's picture (mode 4 registers, colours, VRAM: name_screen.gd picture_setup)
##   8D:B58D  the screen's load: the colours, three text records' layouts, three panels in the map buffer, the
##            records' boxes opened and the title drawn
##   8D:B738  the loop: the list of the formulas the boy knows (8D:BCDC), each listed with its two ingredient counts
##            (8D:BC7B), the equipped formulas' icons (8D:BB55); per frame the cursor and the list's arrows
##            (8D:BA92), the equipped icons (8D:BB8F), the ingredient icons of the shown rows (8D:BBEB), the frame
##            sprites (8D:BB1B), 80:8FED and the frame end (8C:BA02); the cursor row's description when the cursor
##            moved; then the pad with its auto-repeat (80:8838): Up/Left and Down/Right move the cursor, B equips or
##            unequips the formula under it (91:CBA2 / 91:CB6F / 91:CB8A on the nine slots 7E:0AD2), Y or Start ends
##            the loop
##   then the zone comes back as after the name screen: fade-out, 80:8FED, the map cleared, the display registers
##   (8E:E08B), the zone's picture again (90:92CC), a frame, the text windows (8C:AED7), the HUD's first frame.
## A list longer than its ten rows scrolls (8D:B894 / 8D:B978, block moves of the tile buffer); no recording reaches it
## and it stops by name, as does a second shown row's ingredient icons (8D:BC6D continues on 80:9032's exit carry).
extends "res://engine/ring/ring.gd"

# ---- 8D:B58D: the load
const formula_COLOURS := 0xC42524        # the screen's colour record (8 bytes to colour 0, 80:85FA)
const formula_COLOUR_COUNT := 0x0008
const formula_LOAD_PALETTE := [0xAA70, 0]                # 90:CFDB: [record, slot]
## the three text records' spacing and buffers: [cell, value] in the original's store order
const formula_LAYOUT_A := [[0x0357, 0x0000], [0x0359, 0x0007], [0x0351, 0x0004], [0x0353, 0x0001],
		[0x0355, 0x0001], [0x0383, 0x0000], [0x0385, 0x0000], [0x037D, 0x0004], [0x037F, 0x0001],
		[0x0381, 0x0001], [0x03AF, 0x0000], [0x03B1, 0x0002], [0x03A9, 0x0004], [0x03AB, 0x0001],
		[0x03AD, 0x0001], [0x0391, 0xA540], [0x03BD, 0xBBC0], [0x0393, 0x0EA0], [0x03BF, 0x19E0]]
## the panels drawn into the map buffer (8C:BA0E): [column, row, width, height]
const formula_PANELS := [[1, 4, 0x18, 0x13], [1, 0x17, 0x1E, 4], [0x19, 4, 6, 0x13]]
const formula_TITLE_RECORD := 0x034D     # the screen's title
const formula_LIST_RECORD := 0x0379      # the list of formulas
const formula_LIST_PEN_X := 0x0379       # its pen (the record's first two words)
const formula_LIST_PEN_Y := 0x037B
const formula_TEXT_RECORD := 0x03A5      # the cursor row's description
## each record's box: [cell, value] in the original's store order, then the box opened (8C:B051)
const formula_BOXES := [
	[0x034D, [[0x0363, 3], [0x0361, 1], [0x0369, 0x0E], [0x036B, 3], [0x036D, 0x18], [0x0371, 0], [0x0375, 0],
			[0x0373, 0x1F64], [0x0377, 1]]],
	[0x0379, [[0x038F, 3], [0x038D, 5], [0x0395, 0x14], [0x0397, 0x11], [0x0399, 0x88], [0x039D, 0], [0x03A1, 0],
			[0x039F, 0x1F64], [0x03A3, 1]]],
	[0x03A5, [[0x03BB, 2], [0x03B9, 0x18], [0x03C1, 0x1C], [0x03C3, 2], [0x03C5, 0x10], [0x03C9, 0], [0x03CD, 0],
			[0x03CB, 0x1F64], [0x03CF, 1]]]]
const formula_TITLE_TEXT := 0xC52216

# ---- 8D:B738: the loop
const formula_SPRITE_HEAD := 0x7E2000    # set to $8868 at the loop's start
const formula_SPRITE_HEAD_VALUE := 0x8868
const formula_REPEAT_FIRST := 0x0347
const formula_REPEAT_NEXT := 0x0349
const formula_REPEAT_DELAYS := [0x000F, 0x0005]
const formula_LOOP_PALETTES := [[0xC310, 0], [0xC330, 2], [0xAA50, 6], [0xA990, 8]]   # 90:CFDB: [record, slot]
const formula_OPEN := 0x0B27             # counts up while the screen is open, cleared when it ends
const formula_ROW_Y := 0x0D0F            # the cursor row's pen y (8D:BA92)
const formula_ROWS_LEFT := 0x0D11        # rows still to list
const formula_CURSOR := 0x0D13           # the cursor (an offset into the list, two bytes a row)
const formula_SHOWN := 0x0D15            # the row whose description is drawn ($FFFF: none)
const formula_TOP := 0x0D19              # the list's first shown row
const formula_LAST_USED := 0x0D1B        # the row of the formula last used
const formula_LIST_END := 0x0D1D         # the list's end (two bytes a row)
const formula_LIST := 0x0D1F             # the list: formula numbers (two apart), $FFFF ends
const formula_LIST_END_MARK := 0xFFFF
const formula_ROWS := 0x000A             # rows the list shows
const formula_ROW_BYTES := 0x0014        # 2 x the shown rows
const formula_ROW_STEP := 0x000D         # pen y from one row to the next
const formula_SLOTS := 0x0AD2            # the nine equipped formulas (bytes, $FF: free)
const formula_SLOT_LAST := 8
const formula_SLOT_FREE := 0x80
const formula_LIST_FLAGS := 0x038B       # the list record's flags: bit 3 draws a row dim
const formula_DIM := 0x0008
const formula_CURRENT := 0x2445          # the formula last used
const formula_KNOWN_CELLS := 0xC502A1    # per formula: the cell of its known bit (word), and its mask
const formula_KNOWN_MASKS := 0xC502E7
const formula_COUNT_BYTES := 0x46        # 35 formulas, two bytes each
const formula_NAMES := 0xC5036F          # per formula: its name's text (bank $C5)
const formula_DESCRIPTIONS := 0xC503B7   # per formula: its description's text (bank $C5)
const formula_ICON_SCRIPTS := 0xC503FF   # per formula: the icon object's script record (bank $C4)
const formula_ICON_ATTRIBUTES := 0xC5048B
const formula_AMOUNTS := 0xC50687        # per formula (x 2): the two ingredients' amounts (bytes)
const formula_INGREDIENTS := 0xC50685    # per formula (x 2): the two ingredients (bytes, +1 the second)
const formula_INGREDIENT_SPRITES := 0xC5032D   # per ingredient (x 3): its sprite record (long)
const formula_ROW_YS := 0x8DBC71         # the ingredient icons' y per shown row (bytes)
const formula_ICON_OBJECTS := 0x06A3     # the first equipped icon's object; the next $10 on
const formula_ICON_STEP := 0x0010
const formula_ICON_PLACES := 0x8DBBD9    # the equipped icons' [x, y] (bytes)
const formula_NUMBER_BUFFER := 0x2FF4    # the counts' text: tab, amount, tab, amount
const formula_TAB := 0x0009
const formula_CURSOR_SPRITE := 0xCD3CBE
const formula_UP_SPRITE := 0xCD3CCA
const formula_DOWN_SPRITE := 0xCD3CD1
const formula_FRAME_SPRITES := [[0xCD478E, 0xA0], [0xCD471E, 0xD2]]   # [record, x] at y $0E, flags $38
const formula_PAD := 0x0104
const formula_PAD_MASK := 0xDF00
const formula_BUTTON_B := 0x8000
const formula_BUTTONS_LEAVE := 0x5000    # Y, Start
const formula_BUTTONS_UP := 0x0A00       # Up, Left
const formula_BUTTONS_DOWN := 0x0500     # Down, Right
const formula_SOUND_MOVE := 0x0003
const formula_SOUND_CHOOSE := 0x0012

var ns = null                            # the name screen's shared routines (panels, objects, pad repeat)


## The name screen's shared routines, built on first use when run_story has not built them (with its frame wait).
func name_routines():
	if ns == null:
		ns = NameScreen.new(h)
	return ns


func formula_stop(what: String) -> void:
	h.stop("formula screen: " + what)


# ================================================================================================ 8C:E376
## VM opcode 63: the formula screen, then the zone again (8C:E3A1.., the name screen's tail).
func run_story() -> void:
	ns = NameScreen.new(h)
	ns.modal_wait = Callable(self, "wait_frame")
	fade_out()                              # 8E:E53B
	if stopped():
		return
	Small.run(h, 0x808FED)
	wait_frame()                            # 80:858C
	if stopped():
		return
	clear_map()                             # 8C:B2EA
	if stopped():
		return
	ns.picture_setup(ring_DATA_BANK)        # 8C:BB0A
	if stopped():
		return
	load_screen()                           # 8D:B58D
	if stopped():
		return
	h.interrupt_point("ring_overrun", 1)
	put(ring_SCREEN, 0)
	put(ring_SCREEN_TARGET, 0x800F)
	if not menu_loop():                     # 8D:B738
		return
	fade_out()                              # 8E:E53B
	if stopped():
		return
	Small.run(h, 0x808FED)
	clear_map()                             # 8C:B2EA
	if stopped():
		return
	h.mode_init_display(ring_DATA_BANK)     # 8E:E08B
	zone_picture_again()                    # 90:92CC
	if stopped():
		return
	wait_frame()                            # 80:858C
	if stopped():
		return
	h.mode_init_text_windows(ring_DATA_BANK)   # 8C:AED7
	h.hud_first_frame()                     # 8F:87D4 (X = $0F40)
	put(ring_SCREEN, 0)
	put(ring_SCREEN_TARGET, 0x800F)


# ================================================================================================ 8D:B58D
func load_screen() -> void:
	put(ring_EMIT_RECORD, formula_COLOURS & 0xFFFF)
	put(ring_EMIT_RECORD + 2, formula_COLOURS >> 16)
	put(0x2E, 0)
	SpriteSystem.run(h, 0x8085FA, 0, formula_COLOUR_COUNT)
	if stopped():
		return
	load_palette(int(formula_LOAD_PALETTE[0]), int(formula_LOAD_PALETTE[1]))   # 90:CFDB
	if stopped():
		return
	for field in formula_LAYOUT_A:
		put(int(field[0]), int(field[1]))
	h.mode_fill_multiplication_rows(ring_DATA_BANK)   # 8C:B3B2
	if stopped():
		return
	for p in formula_PANELS:
		ns.draw_panel(ring_DATA_BANK, int(p[0]), int(p[1]), int(p[2]), int(p[3]))   # 8C:BA0E
		if stopped():
			return
	h.hud_upload_map()                      # 8C:B397
	if stopped():
		return
	for box in formula_BOXES:
		for field in box[1]:
			put(int(field[0]), int(field[1]))
		h.text_box_open(int(box[0]))        # 8C:B051
		if stopped():
			return
	status_text(formula_TITLE_RECORD, formula_TITLE_TEXT)   # 8C:A198 (with the draw's NMI point)


# ================================================================================================ 8D:B738
## Returns false on a stop; true when Y or Start ended the loop (8D:BA8B).
func menu_loop() -> bool:
	h.store(formula_SPRITE_HEAD, formula_SPRITE_HEAD_VALUE, 2)
	put(formula_REPEAT_FIRST, formula_REPEAT_DELAYS[0])
	put(formula_REPEAT_NEXT, formula_REPEAT_DELAYS[1])
	for p in formula_LOOP_PALETTES:
		load_palette(int(p[0]), int(p[1]))  # 90:CFDB
		if stopped():
			return false
	put(ring_TEXT_POINTER + 2, 0x00C5)
	put(formula_OPEN, w16(word(formula_OPEN) + 1))
	var end := build_list()                 # 8D:BCDC
	if end == 0:
		put(formula_OPEN, 0)                # 8D:BA8B: no formula known
		return true
	first_shown_row(end)
	put(formula_SHOWN, formula_LIST_END_MARK)
	put(formula_ROWS_LEFT, formula_ROWS)
	put(formula_LIST_PEN_X, 0)
	put(formula_LIST_PEN_Y, 4)
	put(ring_TEXT_POINTER + 2, 0x00C5)
	# 8D:B7DC: the shown rows, each dim unless equipped
	while true:
		var formula := word(formula_LIST + word(formula_CURSOR))
		if negative(formula):
			break
		if not equipped(formula):
			put(formula_LIST_FLAGS, word(formula_LIST_FLAGS) | formula_DIM)
		list_row(formula)                   # 8D:BC7B
		if stopped():
			return false
		put(formula_ROWS_LEFT, w16(word(formula_ROWS_LEFT) - 1))
		if word(formula_ROWS_LEFT) == 0:
			break
		put(formula_CURSOR, w16(word(formula_CURSOR) + 2))
		put(formula_LIST_PEN_X, 0)
		put(formula_LIST_PEN_Y, w16(word(formula_LIST_PEN_Y) + formula_ROW_STEP))
	start_icons()                           # 8D:BB55
	if stopped():
		return false
	put(formula_CURSOR, word(formula_LAST_USED))
	while true:                             # 8D:B820
		if not frame_draw():
			return false
		var pressed := 0
		if word(formula_PAD) == 0 and word(formula_CURSOR) != word(formula_SHOWN):
			describe(word(formula_CURSOR))  # the cursor row's description
			if stopped():
				return false
			continue
		pressed = ns.auto_repeat(word(formula_PAD) & formula_PAD_MASK)   # 80:8838
		if pressed & formula_BUTTONS_UP:
			if word(formula_CURSOR) == 0:
				continue
			put(formula_CURSOR, w16(word(formula_CURSOR) - 2))
			sound(formula_SOUND_MOVE)
			if negative(w16(word(formula_CURSOR) - word(formula_TOP))):
				formula_stop("8D:B894 (the list scrolled up) is not brought back")
				return false
			continue
		if pressed & formula_BUTTONS_DOWN:
			var next := w16(word(formula_CURSOR) + 2)
			if negative(word(formula_LIST + next)):
				continue
			sound(formula_SOUND_MOVE)
			put(formula_CURSOR, next)
			if not negative(w16(w16(next - formula_ROW_BYTES) - word(formula_TOP))):
				formula_stop("8D:B978 (the list scrolled down) is not brought back")
				return false
			put(formula_ROW_Y, w16(w16(next - formula_ROW_BYTES) + formula_ROW_STEP))
			continue
		if pressed & formula_BUTTON_B:
			sound(formula_SOUND_CHOOSE)
			choose(word(formula_LIST + word(formula_CURSOR)))
			if stopped():
				return false
			continue
		if pressed & formula_BUTTONS_LEAVE:
			sound(formula_SOUND_CHOOSE)
			put(formula_OPEN, 0)            # 8D:BA8B
			return not stopped()
	return false


## 8D:B7A4..B7B9: the first shown row: the last used formula's row when the list from it fits the shown rows
## (else the list's last page; the top when it is among the first rows), the cursor there too.
func first_shown_row(end: int) -> void:
	var last := word(formula_LAST_USED)
	var top := 0
	if not negative(w16(w16(end - last) - formula_ROW_BYTES)):
		top = last
	elif not negative(w16(last - formula_ROW_BYTES)):
		var page := w16(end - formula_ROW_BYTES)
		if negative(w16(page - last)):
			top = page
		elif end >= formula_ROW_BYTES + 2:
			top = last
	put(formula_TOP, top)
	put(formula_CURSOR, top)


## One frame of the loop: the cursor and arrows, the icons, the frame sprites, 80:8FED, the frame end.
func frame_draw() -> bool:
	cursor_sprites()                        # 8D:BA92
	if stopped():
		return false
	equipped_icons()                        # 8D:BB8F
	if stopped():
		return false
	ingredient_icons()                      # 8D:BBEB
	if stopped():
		return false
	frame_sprites()                         # 8D:BB1B
	if stopped():
		return false
	overrun_point()
	Small.run(h, 0x808FED)
	if stopped():
		return false
	status_frame()                          # 8C:BA02
	return not stopped()


## 8D:B843: the cursor row's description in the text box (cleared first, 8C:B2F2), drawn by 8C:A198.
func describe(row: int) -> void:
	put(formula_SHOWN, row)
	var formula := word(formula_LIST + row)
	put(ring_TEXT_POINTER, rom16(formula_DESCRIPTIONS + formula))
	put(ring_TEXT_POINTER + 2, 0x00C5)
	h.text_window_fill(formula_TEXT_RECORD, 0, 0x8DB85D)   # 8C:B2F2
	if stopped():
		return
	h.text_run(formula_TEXT_RECORD)         # 8C:A198
	text_drawn = true


## 8D:BA10: B on a formula: an equipped one leaves its slot (91:CB8A), another takes the last free slot (91:CB6F; all
## nine taken: nothing more); the icons start again and the row is drawn again (dim when it left its slot).
func choose(formula: int) -> void:
	var slot := slot_of(formula)            # 91:CBA2
	if slot >= 0:
		free_slot(slot)                     # 91:CB8A
		start_icons()                       # 8D:BB55
		if stopped():
			return
		put(formula_LIST_FLAGS, word(formula_LIST_FLAGS) | formula_DIM)
	else:
		if not take_slot(formula):          # 91:CB6F
			return
		start_icons()                       # 8D:BB55
		if stopped():
			return
	put(formula_LIST_PEN_X, 0)
	put(formula_LIST_PEN_Y, word(formula_ROW_Y))
	list_row(formula)                       # 8D:BC7B


# ---------------------------------------------------------------------------------------------- the slots
## 91:CBA2: the slot (8 down to 0) holding the formula (its low byte), -1 when none does.
func slot_of(formula: int) -> int:
	for slot in range(formula_SLOT_LAST, -1, -1):
		if byte(formula_SLOTS + slot) == (formula & 0xFF):
			return slot
	return -1


func equipped(formula: int) -> bool:
	return slot_of(formula) >= 0


## 91:CB8A: the slot's formula goes: the slots below it move up one, the first slot becomes free.
func free_slot(slot: int) -> void:
	var k := slot
	while k != 0:
		put8(formula_SLOTS + k, byte(formula_SLOTS + k - 1))
		k -= 1
	put8(formula_SLOTS, 0xFF)


## 91:CB6F: the formula into the last free slot (8 down to 0); false when every slot is taken.
func take_slot(formula: int) -> bool:
	put(0x12, formula)
	for slot in range(formula_SLOT_LAST, -1, -1):
		if byte(formula_SLOTS + slot) & formula_SLOT_FREE:
			put8(formula_SLOTS + slot, formula & 0xFF)
			return true
	return false


# ---------------------------------------------------------------------------------------------- the list
## 8D:BCDC: every known formula (its bit set) into the list; the row of the formula last used; the list's end.
## Returns the end (two bytes a row).
func build_list() -> int:
	put(formula_LAST_USED, 0)
	var row := 0
	for formula in range(0, formula_COUNT_BYTES, 2):
		var cell := rom16(formula_KNOWN_CELLS + formula)
		put(0x12, cell)
		if word(cell) & rom16(formula_KNOWN_MASKS + formula):
			put(formula_LIST + row, formula)
			if formula == word(formula_CURRENT):
				put(formula_LAST_USED, row)
			row += 2
	put(formula_LIST + row, formula_LIST_END_MARK)
	put(formula_LIST_END, row)
	return row


## 8D:BC7B: a list row: the formula's name, then its two ingredient amounts after tabs (80:B255 into $2FF4), both
## drawn by 8C:A198 in the list record; the row's dim flag cleared.
func list_row(formula: int) -> void:
	put(ring_TEXT_POINTER + 2, 0x00C5)
	put(ring_TEXT_POINTER, rom16(formula_NAMES + formula))
	h.text_run(formula_LIST_RECORD)         # 8C:A198
	if stopped():
		return
	put(formula_NUMBER_BUFFER, formula_TAB)
	var amounts := rom16(formula_AMOUNTS + 2 * formula)
	put(0x12, amounts)
	put(ring_EMIT_X, amounts & 0xFF)
	put(ring_EMIT_Y, 0)
	put(ring_TEXT_POINTER, formula_NUMBER_BUFFER + 1)
	put(ring_TEXT_POINTER + 2, 0x007E)
	var end := w16(formula_NUMBER_BUFFER + 1 + number_text())   # 80:B255 (its exit X: the text's end)
	put(end, formula_TAB)
	put(ring_TEXT_POINTER, w16(end + 1))
	put(ring_EMIT_X, byte(0x13))
	number_text()                           # 80:B255
	put(ring_TEXT_POINTER, formula_NUMBER_BUFFER)
	h.text_run(formula_LIST_RECORD)         # 8C:A198
	if stopped():
		return
	put(formula_LIST_FLAGS, word(formula_LIST_FLAGS) & ~formula_DIM & 0xFFFF)


# ---------------------------------------------------------------------------------------------- the sprites
## 8D:BB55: per equipped slot (8 down to 0) an icon object from $06A3 on: its attribute and its script (90:80CE).
func start_icons() -> void:
	var obj := formula_ICON_OBJECTS
	for slot in range(formula_SLOT_LAST, -1, -1):
		var formula := byte(formula_SLOTS + slot)
		if formula & formula_SLOT_FREE:
			continue
		put(obj + ring_OBJECT_ATTRIBUTE, rom16(formula_ICON_ATTRIBUTES + formula))
		ns.start_object(obj, rom16(formula_ICON_SCRIPTS + formula))   # 90:80CE
		if stopped():
			return
		obj += formula_ICON_STEP


## 8D:BB8F: per equipped slot (8 down to 0) its icon object's script step (90:80D2) and sprite (90:81BD) at the
## slot's place, flags $30.
func equipped_icons() -> void:
	var obj := formula_ICON_OBJECTS
	put(0x02, obj)
	put(0x42, 0)
	for slot in range(formula_SLOT_LAST, -1, -1):
		if byte(formula_SLOTS + slot) & formula_SLOT_FREE:
			continue
		put(ring_EMIT_FLAGS, 0x0030)
		obj = word(0x02)
		var place := word(0x42)
		put(ring_EMIT_X, h.rom8(formula_ICON_PLACES + place))
		put(ring_EMIT_Y, h.rom8(formula_ICON_PLACES + place + 1))
		put(0x42, place + 2)
		h.run_scripts(obj)                  # 90:80D2
		if stopped():
			return
		name_routines().emit_object(obj)    # 90:81BD
		if stopped():
			return
		put(0x02, obj + formula_ICON_STEP)


## 8D:BBEB: per shown row its two ingredients' icons at x $88 and $A8 (flags $36), from the list's top row.
func ingredient_icons() -> void:
	var row := word(formula_TOP)
	var formula := word(formula_LIST + row)
	var shown := 9
	while true:
		for k in 2:
			var ingredient: int = h.rom8(formula_INGREDIENTS + 2 * formula + k)
			put(0x12, ingredient)
			var at := formula_INGREDIENT_SPRITES + 3 * ingredient
			put(ring_EMIT_RECORD, rom16(at))
			put(ring_EMIT_RECORD + 1, rom16(at + 1))
			put(ring_EMIT_X, 0x88 if k == 0 else 0xA8)
			if k == 0:
				put(ring_EMIT_Y, h.rom8(formula_ROW_YS + shown))
			put(ring_EMIT_FLAGS, 0x0036)
			SpriteSystem.run(h, 0x809032)
			if stopped():
				return
		row += 2
		formula = word(formula_LIST + row)
		if negative(formula):
			return
		shown -= 1
		if shown < 0:
			return
		formula_stop("8D:BC6D (a second shown row's icons: 80:9032's exit carry) is not brought back")
		return


## 8D:BA92: the cursor (CD:3CBE at x $0E, by its row), the up arrow when the list does not start at its top, the
## down arrow when rows follow the shown ones (flags $30).
func cursor_sprites() -> void:
	h.mode_io(ring_DATA_BANK, h.mode_MULTIPLICAND, (w16(word(formula_CURSOR) - word(formula_TOP)) >> 1) | 0x0D00, 2,
			0x8DBA9D)
	put(formula_ROW_Y, w16(4 + h.rd16((ring_DATA_BANK << 16) | h.mode_PRODUCT)))
	emit(formula_CURSOR_SPRITE, 0x0E, w16(word(formula_ROW_Y) + 0x28), 0x30)
	if stopped():
		return
	if word(formula_TOP) != 0:
		emit(formula_UP_SPRITE, 0x5F, 0x26, 0x30)
		if stopped():
			return
	var below := w16(word(formula_LIST_END) - formula_ROW_BYTES)
	if below != word(formula_TOP) and not negative(w16(below - word(formula_TOP))):
		emit(formula_DOWN_SPRITE, 0x5F, 0xAE, 0x30)


## 8D:BB1B: the screen's two frame sprites.
func frame_sprites() -> void:
	for s in formula_FRAME_SPRITES:
		emit(int(s[0]), int(s[1]), 0x0E, 0x38)
		if stopped():
			return


## 80:9032 for the sprite record `record` at (x, y) with flags `flags`.
func emit(record: int, x: int, y: int, flags: int) -> void:
	put(ring_EMIT_RECORD, record & 0xFFFF)
	put(ring_EMIT_RECORD + 2, record >> 16)
	put(ring_EMIT_X, x)
	put(ring_EMIT_Y, y)
	put(ring_EMIT_FLAGS, flags)
	SpriteSystem.run(h, 0x809032)
