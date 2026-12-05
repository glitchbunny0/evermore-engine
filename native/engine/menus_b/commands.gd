## commands.gd — the menu windows' command arms: the inner window's list switch (8E:990A) and the
## save window's confirmation (8E:8D6C), mission port-210.
##
## Both are what a window loop's B answer runs: the list switch is the plain window's inner step
## (the scroll list's cells rewritten, the table at the direct page's $97 switched, the answer
## eight back to the ring's dispatcher), and the confirmation is the save window's coin step (the
## stock cells read, the window redrawn with the number) whose underflow arms leave the ring's
## level at once. The lower routines they call are the engine's readable ones: the text host's
## window fill and text run, the ring's number draw, its sound and its leave, this folder's own
## box clear and entry bookkeeping. Nothing here is wired into the engine's dispatch.
extends "res://engine/menus_b/asset.gd"

const menusb_SCROLL_COUNT := 0x0CB7           # the scroll list's cell count
const menusb_SCROLL_CURSOR := 0x0CB9          # the scroll list's selected line (reset past the end)
const menusb_SCROLL_LINES := 0x0CBB           # the scroll list's four line words, two bytes apart
const menusb_SAVE_RECORD := 0x03DD            # the save window's text record
const menusb_NUMBER_TARGET := 0x2FF4          # the WRAM line the number draw writes
const menusb_SAVE_CELLS := 0x0AC6             # the save window's countdown pair per slot
const menusb_SLOT := 0x2348                   # the current save slot's index cell
const menusb_PRICE := 0x0BC7                  # the save price words per list position
const menusb_SWITCH_TABLE := 0x99C2           # the table the list switch points the page at
const menusb_BUTTONS_TABLE := 0x99B0          # the table the button window points the page at
const menusb_ASSIGN_COUNT := 0x0CDB           # the button window's set-button count
const menusb_ASSIGN_LINES := 0x0CDF           # the button window's line words
const menusb_ASSIGN_CURSOR := 0x0CDD          # the button window's selected line
const menusb_PAD_LOW := 0x225C                # the joypad register words (the assignment bits)
const menusb_PAD_HIGH := 0x225D


## 8E:990A - the plain window's inner step: the answer's buttons cleared, the window's scroll list
## rewritten (its count, its four line words — the codes the entry's command word picks: the word
## is the list's own offset, its zero arm the first list, its other arm the second), the selected
## line reset when it sits past the list's end, and the page's table at the direct page's $97
## switched to the inner window's own; the answer back is eight with the carry set, the ring
## dispatcher's inner-window bit. The command word arrives in the accumulator (the same word in the
## index register, the caller's dispatch).
func list_switch(command: int) -> Dictionary:
	clear_pressed(command)                      # 80:8597: the answer's bits out of the pressed latch
	var lines: Array
	if (command & 0xFFFF) == 0x0000:
		lines = [0x00F8, 0x00FA, 0x00FC, 0x00FE]
	else:
		lines = [0x010A, 0x010C, 0x010E, 0x0110]
	put(menusb_SCROLL_COUNT, 0x0004)
	for k in lines.size():
		put(menusb_SCROLL_LINES + 2 * k, int(lines[k]))
	if word(menusb_SCROLL_CURSOR) >= 0x0004:
		put(menusb_SCROLL_CURSOR, 0)
	put(ring_TABLE, menusb_SWITCH_TABLE)
	return {"value": 0x0008, "keep": true}


## 8E:8D6C - the save window's confirmation: the answer's buttons cleared, the entry's stock cells
## read (the entry's command word at the direct page's $12, the price word of the list position
## under the cursor at $02, the save slot's countdown pair at $0A/$0C), and the countdown stepped:
## a slot still counting draws the window again (the stock cell five further under its cap, the
## confirmation's sound, the countdown pair copied out, the box cleared, the number and the text
## redrawn, the carry clear so the window loops); a countdown that ran out sets the ring state's
## save bit and leaves the ring's level at once (the ring's depth cleared, the level's stack
## restored from its saved word — the leave's own first stores, the recorded window's end). The
## mask arrives in the accumulator.
func save_confirm(mask: int) -> Dictionary:
	clear_pressed(mask)                        # 80:8597: the answer's bits out of the pressed latch
	var book := window_book()
	put(0x12, rom16(ring_RECORD_COMMAND + book[1]))
	var price := word(w16(menusb_PRICE + 2 * window_cursor()))
	put(0x02, price)
	var slot := word(menusb_SLOT) & 0x00FF
	var counted := word(w16(menusb_SAVE_CELLS + slot))
	var cap := word(w16(menusb_SAVE_CELLS + 2 + slot)) & 0x00FF
	put(0x0C, cap)
	put(0x0A, w16(counted - price))
	if counted < price:
		# the countdown below the price: the cap cell one less, and past its end the level left
		put(0x0C, w16(cap - 1))
		if cap < 1:
			put(ring_STATE, word(ring_STATE) | 0x0010)
			put(ring_DEPTH, 0)
			return {"value": word(ring_SAVED_STACK), "left": true}
	var stock := (byte(menusb_STOCK + (rom16(ring_RECORD_COMMAND + book[1]) & 0xFFFF)) + 5) & 0xFF
	if stock >= 0x0064:
		# the stock cell full: the ring state's second save bit, the level left the same way
		put(ring_STATE, word(ring_STATE) | 0x0020)
		put(ring_DEPTH, 0)
		return {"value": word(ring_SAVED_STACK), "left": true}
	put8(menusb_STOCK + (rom16(ring_RECORD_COMMAND + book[1]) & 0xFFFF), stock)
	sound(0x43)                                  # 8C:8662: the confirmation's sound
	h.store(0x7E0000 | w16(menusb_SAVE_CELLS + slot), word(0x0A), 2)
	window_clear(menusb_SAVE_RECORD)             # 8C:B2F2: the save box cleared
	put(0x02, word(w16(menusb_SAVE_CELLS + slot)))
	put(0x04, word(w16(menusb_SAVE_CELLS + 2 + 2 * slot)) & 0x00FF)
	put(ring_TEXT_POINTER, menusb_NUMBER_TARGET)
	put(ring_TEXT_POINTER + 2, 0x007E)
	number_text()                                # 80:B255: the countdown drawn
	h.text_run(menusb_SAVE_RECORD)               # 8C:A198: the save text drawn
	return {"value": 0, "left": false}
