## windows.gd — the menu bank's window loops (mission port-210): the six window routines the zone
## sessions run around the ring's title box, and the text render's clear stub.
##
## Every loop is the same shape — a frame (8E:AE85, the ring's own model), the box cleared (8C:B2F2,
## this folder's asset.gd), the entry under the cursor's name drawn (8C:A198, the text host's
## text_run), the input wait (8E:ADBC, the ring's input) — and what its B answer runs differs per
## window: the plain window dispatches the entry's command through the table at $A444 (the ring's
## target choice, or a full screen that leaves the ring's level at once), the item window draws the
## entry's icon and its count (91:CD0B), the quantity window the icon and a stock byte, the list
## window steps into its inner page (8E:990A), the save window its two glyphs, its numbers and the
## confirmation (8E:8D6C), and the ally window the target choice over a free ally slot. The render
## stub 8C:A6B5 closes the set. Nothing here is wired into the engine's dispatch: the playthrough
## never reaches these entries.
extends "res://engine/menus_b/commands.gd"

const menusb_ICON_ITEM := 0xA774               # the item icon's word pair in bank $8E
const menusb_ICON_QUANTITY := 0xA870           # the quantity icon's word pair in bank $8E
const menusb_QUANTITY_STOCK := 0x2315          # the quantity window's stock words per entry
const menusb_ICON_LINE := 0x2FF4               # the WRAM line the icon and its number write
const menusb_SAVE_ICON := 0x0035               # the save window's icon word pair (two overlapping words)
const menusb_SAVE_ICON_HIGH := 0x0040
const menusb_TITLE_LEFT := 0x0357              # the title box's left edge (the record's +$0A word)
const menusb_COMMAND_TABLE := 0x8EA444         # the plain window's command dispatch (bank $8E)
const menusb_FULL_SCREENS := [0x92AE, 0x9325, 0x939C, 0x9450, 0x94C2, 0x9534, 0x95A6]


## The window's frame and its box: one ring frame, then the title box cleared and the entry's name
## drawn. Returns the entry's book (its list word and its record word).
func window_frame_name() -> Array:
	frame()                                     # 8E:AE85
	var book := window_book()
	if not stopped():
		window_clear(ring_TITLE_RECORD)         # 8C:B2F2
	if not stopped():
		window_name(book[1])
		h.text_run(ring_TITLE_RECORD)           # 8C:A198
		text_drawn = true
	return book


## The window's input wait and its answer: the frames until a button (the ring's input), then the
## answer's shape — nothing yet (the caller redraws), a plain answer (the window returns it), or
## the B press (the caller runs its own command arm).
func window_answer() -> Dictionary:
	var answer := input()                       # 8E:ADBC
	return {"redraw": not bool(answer.leave), "plain": (int(answer.value) & 0x0040) == 0,
		"value": int(answer.value)}


## The entry's icon (its word pair copied from bank $8E into the window's line) and the number
## after it: the count at the line's second word, then the line drawn as the box's numbers line
## (the layout bit set, the pen back at the box's left, the bit cleared after).
func window_icon_number(source: int, count: int) -> void:
	put(0x26, source & 0xFFFF)
	put(0x28, 0x008E)
	put(ring_TEXT_POINTER, menusb_ICON_LINE)
	put(ring_TEXT_POINTER + 2, 0x007E)
	copy_text()                                 # 80:B148: the icon's word pair copied
	put(ring_TEXT_POINTER, w16(word(ring_TEXT_POINTER) + 2))
	put(0x02, count)
	put(0x04, 0)
	number_text()                               # 80:B255: the count drawn
	put(ring_TEXT_POINTER, w16(word(ring_TEXT_POINTER) - 2))
	put(ring_TITLE_LAYOUT, word(ring_TITLE_LAYOUT) | 0x0020)
	put(ring_TITLE_RECORD, 0)
	h.text_run(ring_TITLE_RECORD)               # 8C:A198: the numbers line drawn
	put(ring_TITLE_LAYOUT, word(ring_TITLE_LAYOUT) & ~0x0020)


## 8E:A3EB - the plain window: the entry under the cursor's name in the title box, then the input;
## any plain answer leaves the window with it, and the B press runs the entry's command through the
## table at $A444: the target choice (8E:917A, the ring's own model) answers itself, and a full
## screen's command leaves the ring's level at once (the stub clears the ring's depth and loads the
## level's saved stack word into the answer — the recorded window's end, the screen's own picture
## past it).
func plain_window() -> int:
	while true:
		var book := window_frame_name()
		if stopped():
			return 0
		var answer := window_answer()
		if stopped():
			return 0
		if bool(answer.redraw):
			continue                           # the ring spun: the entry's name drawn again
		if bool(answer.plain):
			return int(answer.value)
		var command := rom16(ring_RECORD_COMMAND + book[1])
		var target := rom16(menusb_COMMAND_TABLE + command)
		if target == ring_TARGET_CHOICE:
			return target_choice(command)       # 8E:917A
		if menusb_FULL_SCREENS.has(target):
			# the full screen's stub: the depth cleared, the level stack's word the answer
			put(ring_DEPTH, 0)
			return word(ring_SAVED_STACK)
		ring_stop("8E:A43E (the entry's command %04X) is not brought back" % target)
		return 0
	return 0


## 8E:A6CC - the item window: the entry's name, then its icon (the word pair at $8E:A774 copied
## into the window's line) and the item's count beside it (91:CD0B, the request pair's smaller
## quotient), the line drawn as the box's numbers line; the input then as the plain window's, and
## its B answer's dispatch (the table at $A777) is not reached by the recorded calls.
func item_window() -> int:
	while true:
		var book := window_frame_name()
		if stopped():
			return 0
		if not stopped():
			window_icon_number(menusb_ICON_ITEM, icon_count(rom16(ring_RECORD_COMMAND + book[1])))
		if stopped():
			return 0
		var answer := window_answer()
		if stopped():
			return 0
		if bool(answer.redraw):
			continue
		if bool(answer.plain):
			return int(answer.value)
		var command := rom16(ring_RECORD_COMMAND + book[1])
		ring_stop("8E:A76B (the item window's command %04X) is not brought back" % command)
		return 0
	return 0


## 8E:A7BF - the quantity window: the entry's name, then its icon (the word pair at $8E:A870) and
## the stock byte the $2315 table holds for the entry (skipped whole when the entry's command word
## is eight), the line drawn as the box's numbers line; the B answer's dispatch (the table at
## $A873, the doubled command word) opens the button-assignment window: its set-button count and
## line words written off the joypad register's bits, the selected line reset past the list's end,
## the page's table switched to the button window's own, and the answer eight with the carry set.
func quantity_window() -> int:
	while true:
		var book := window_frame_name()
		if stopped():
			return 0
		var command := rom16(ring_RECORD_COMMAND + book[1])
		if not stopped() and command != 0x0008:
			window_icon_number(menusb_ICON_QUANTITY, word(w16(menusb_QUANTITY_STOCK + command)) & 0x00FF)
		if stopped():
			return 0
		var answer := window_answer()
		if stopped():
			return 0
		if bool(answer.redraw):
			continue
		if bool(answer.plain):
			return int(answer.value)
		return button_window(command)
	return 0


## The button-assignment window's opening (8E:8D05): the answer's buttons cleared, the window's
## set-button count (one, one further per set bit of the joypad register's pair) and its line words
## (the base word, one further word per set bit), the selected line reset when it sits past the
## list's end, the page's table switched to the button window's own; the answer eight, the carry
## set (the caller returns it).
func button_window(command: int) -> int:
	clear_pressed(command)                      # 80:8597: the answer's bits out of the pressed latch
	put(menusb_ASSIGN_COUNT, 0x0001)
	put(menusb_ASSIGN_LINES, 0x00F0)
	var at := 2
	for bit_and_word in [[0x0080, 0x00F2, word(menusb_PAD_LOW)], [0x0001, 0x00F4, word(menusb_PAD_HIGH)],
			[0x0002, 0x00F6, word(menusb_PAD_HIGH)]]:
		if int(bit_and_word[2]) & int(bit_and_word[0]) != 0:
			put(menusb_ASSIGN_COUNT, word(menusb_ASSIGN_COUNT) + 1)
			put(menusb_ASSIGN_LINES + at, int(bit_and_word[1]))
			at += 2
	if word(menusb_ASSIGN_CURSOR) >= word(menusb_ASSIGN_COUNT):
		put(menusb_ASSIGN_CURSOR, 0)
	put(ring_TABLE, menusb_BUTTONS_TABLE)
	return 0x0008


## 8E:A885 - the list window: the entry under the cursor's name in the title box, then the input;
## any plain answer leaves the window with it, and the B press steps into the window's inner page
## (8E:990A, this folder's list switch), whose answer eight leaves the window with it and whose
## plain step the window loops on.
func list_window() -> int:
	while true:
		window_frame_name()
		if stopped():
			return 0
		var answer := window_answer()
		if stopped():
			return 0
		if bool(answer.redraw):
			continue
		if bool(answer.plain):
			return int(answer.value)
		var stepped := list_switch(rom16(ring_RECORD_COMMAND + window_book()[1]))   # 8E:990A
		if stopped():
			return 0
		if not bool(stepped.keep):
			continue
		return int(stepped.value)
	return 0


## 8E:A8DC - the save window: the entry's name, then the two fixed glyphs beside it (8C:A761), the
## stock cell's number at the window's line, the line drawn again, its icon word pair and the price
## word of the list position under the cursor drawn after it as the box's numbers line, then the
## input; any plain answer leaves the window with it, and the B press runs the confirmation
## (8E:8D6C), whose level-leaving arms end the window with the saved stack word and whose redraw
## the window loops on.
func save_window() -> int:
	while true:
		var book := window_frame_name()
		if stopped():
			return 0
		var command := rom16(ring_RECORD_COMMAND + book[1])
		if not stopped():
			status_char(ring_TITLE_RECORD, 0x0020)     # 8C:A761: the window's two fixed glyphs
			status_char(ring_TITLE_RECORD, 0x002A)
			put(0x02, word(w16(menusb_STOCK + command)) & 0x00FF)
			put(0x04, 0)
			put(ring_TEXT_POINTER, menusb_ICON_LINE)
			put(ring_TEXT_POINTER + 2, 0x007E)
			number_text()                             # 80:B255: the stock cell's number
			h.text_run(ring_TITLE_RECORD)             # 8C:A198
			h.store(0x7E0000 | menusb_ICON_LINE, menusb_SAVE_ICON, 2)
			h.store(0x7E0000 | (menusb_ICON_LINE + 1), menusb_SAVE_ICON_HIGH, 2)
			put(0x02, word(w16(menusb_PRICE + 2 * window_cursor())))
			put(0x04, 0)
			put(ring_TEXT_POINTER, menusb_ICON_LINE + 2)
			put(ring_TEXT_POINTER + 2, 0x007E)
			number_text()                             # 80:B255: the price word's number
			put(ring_TITLE_LAYOUT, word(ring_TITLE_LAYOUT) | 0x0020)
			put(ring_TITLE_RECORD, 0x0010)
			put(menusb_TITLE_LEFT, 0x0010)
			put(ring_TEXT_POINTER, menusb_ICON_LINE)
			put(ring_TEXT_POINTER + 2, 0x007E)
			h.text_run(ring_TITLE_RECORD)             # 8C:A198: the numbers line drawn
			put(ring_TITLE_LAYOUT, word(ring_TITLE_LAYOUT) & ~0x0020)
			put(menusb_TITLE_LEFT, 0x0004)
		if stopped():
			return 0
		var answer := window_answer()
		if stopped():
			return 0
		if bool(answer.redraw):
			continue
		if bool(answer.plain):
			return int(answer.value)
		var confirmed := save_confirm(int(answer.value))    # 8E:8D6C
		if stopped():
			return 0
		if bool(confirmed.left):
			return int(confirmed.value)           # the level left: the window ends with its word
		continue                                   # the confirmation redraws: the window loops
	return 0


## 8E:ACEC - the ally window: the entry under the cursor's name in the title box, then the input;
## any plain answer leaves the window with it, and the B press runs the ally-target choice: the
## answer's buttons cleared, the entry's colour record loaded into the sprite palette cell, the
## first free ally slot found (91:9759: the first of the eight $40-stride slots whose word at
## +$14 is clear), and over that slot the target choice (8C:8C6A, the ring's own model) — no free
## slot or no target chosen answers four with the carry set, and a chosen target's follow-up is
## not reached by the recorded calls.
func ally_window() -> int:
	while true:
		window_frame_name()
		if stopped():
			return 0
		var answer := window_answer()
		if stopped():
			return 0
		if bool(answer.redraw):
			continue
		if bool(answer.plain):
			return int(answer.value)
		var command := rom16(ring_RECORD_COMMAND + window_book()[1])
		clear_pressed(command)                  # 80:8597: the answer's bits out of the pressed latch
		put(0x05AD, rom16(0xC5055D + command))
		var slot := free_ally_slot()            # 91:9759
		if slot == 0:
			return 0x0004
		put(0x0B71, w16(slot + 0x002E))
		var chosen := choose_target(word(ring_LAST_TARGET))     # 8C:8C6A
		if stopped():
			return 0
		if not chosen:
			return 0x0004
		ring_stop("8E:874D (the chosen target's follow-up) is not brought back")
		return 0
	return 0


## The first free ally slot (91:9759): the first of the eight $40-stride slots from $3364 whose
## word at +$14 is clear (the slot's object handle: clear means free), zero when none is.
func free_ally_slot() -> int:
	var at := 0x3364
	while at < 0x3564:
		if word(w16(at + 0x0014)) == 0:
			return at
		at = w16(at + 0x0040)
	return 0


## 8C:A6B5 - the text run's clear code ($87): the render dispatch's stub pulls the line position
## the render loop pushed, clears the box (8C:B2F2) and starts the run again at the box's top
## (8C:A1BA). The dispatch jumps rather than calls, so the pull is the recorded window's whole
## step: the pushed word leaves with the index register and nothing of the window changes — the
## box clear and the run's restart are the text host's own model of the code (the render code's
## clear arm inside the text run), and this entry is the readable head the census reads. The
## record stays in the index register (the window's text record).
func render_clear(_rec: int) -> void:
	pass
