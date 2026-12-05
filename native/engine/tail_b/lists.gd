## lists.gd — the menu bank's remaining list setters and gathers (mission port-223).
##
## The routines the ring's windows run between their frames: the button window's assign step
## (8E:8D05), the scroll list's two page setters and their shared tail (8E:9CE5 / 8E:9CF4 /
## 8E:9D5E), the item-kind gather (8E:99D2), the spell-table store step (8E:9B9D) and the two
## spell-list gathers (8E:9BF4 / 8E:9C28). Every cell these write keeps the original's WRAM
## layout; the tables stay ROM data read by address. The lower routines they call are the
## engine's readable ones (the pressed latch's clear, the first free ally slot, the slot scans).
## Nothing here is wired into the engine's dispatch: the recorded-call check drives these
## entries on the mode host.
extends "res://engine/menus_b/windows.gd"

const tailb_TARGET_TABLE := 0xC5055D        # the target choice's mode words, per command word
const tailb_SPELL_TABLE := 0x0B97           # the spell masks, a byte per spell, bit 7 the end
const tailb_SPELL_LIST_COUNT := 0x0BA3      # the window's spell list: the count
const tailb_SPELL_LIST_CURSOR := 0x0BA5     # the selected line
const tailb_SPELL_LIST_LINES := 0x0BA7      # the line words, two bytes apart
const tailb_SPELL_NAMES_ALT := 0xC50176     # the second spell-name table (the field spells)
const tailb_PRICE_CLASS := 0x0BFD           # the price-class words the second gather arms
const tailb_SPELLS_LIST := 0x07C8           # the ring's spell list: the count
const tailb_SPELLS_CURSOR := 0x07CA         # the selected line
const tailb_SPELL_FLAGS := 0x2315           # the spell-known flags, a word per spell


## 8E:8D05 - the button window's assign step: the answer's bits out of the pressed latch, the
## set-button count (one, one further per set bit of the joypad register's pair: the low word's
## bit 7, the high word's bits 0 and 1) and its line words (the base word, one further word per
## set bit), the selected line reset when it sits past the list's end, and the page's table
## switched to the button window's own; the answer eight with the carry set and the old table
## back in the index register. The answer mask arrives in the accumulator.
func assign_button_arm(mask: int) -> Dictionary:
	clear_pressed(mask)                      # 80:8597: the answer's bits out of the pressed latch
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
	var old_table := word(ring_TABLE)
	put(ring_TABLE, menusb_BUTTONS_TABLE)
	return {"value": 0x0008, "table": old_table, "keep": true}


## 8E:9CE5 - the scroll list's first page: the list's count four and its first line word (the
## plain commands' page), then the shared tail (8E:9CF4) with the second line word in the
## accumulator. The cursor's word comes back in the accumulator.
func first_list_page() -> int:
	put(menusb_SCROLL_COUNT, 0x0004)
	put(menusb_SCROLL_LINES, 0x00F8)
	return first_list_tail(0x00FA)


## 8E:9CF4 - the scroll list's shared tail: the line word in the accumulator and the two fixed
## words after it written, the selected line reset when it sits past the list's end (a reset
## cursor answers zero). The line word arrives in the accumulator.
func first_list_tail(line: int) -> int:
	put(menusb_SCROLL_LINES + 2, line)
	put(menusb_SCROLL_LINES + 4, 0x00FC)
	put(menusb_SCROLL_LINES + 6, 0x00FE)
	var cursor := word(menusb_SCROLL_CURSOR)
	if cursor >= 0x0004:
		put(menusb_SCROLL_CURSOR, 0)
		return 0
	return cursor


## 8E:9D5E - the scroll list's second page: the list's count four and the four line words of the
## assign commands' page, the selected line reset when it sits past the list's end (a reset
## cursor answers zero). The cursor's word comes back in the accumulator.
func second_list_page() -> int:
	put(menusb_SCROLL_COUNT, 0x0004)
	for k in 4:
		put(menusb_SCROLL_LINES + 2 * k, [0x010A, 0x010C, 0x010E, 0x0110][k])
	var cursor := word(menusb_SCROLL_CURSOR)
	if cursor >= 0x0004:
		put(menusb_SCROLL_CURSOR, 0)
		return 0
	return cursor


## 8E:99D2 - the item entries gathered: per item kind (26 down to 2, two apart) whose cell (the
## kind's cell table in bank $C5) has its mask bit, the kind's name entry into the item list
## $07A8 (the last kind a fixed entry $40), the current kind's place remembered at $07A6 when
## the kind matches the current-kind cell $0ABA; the count $07A4 cleared first.
func item_kind_gather() -> void:
	put(0x07A4, 0)
	put(0x07A6, 0)
	put(ring_SCRATCH2, 0)
	var kind := 0x001A
	while true:
		var cell := rom16(ring_ITEM_CELLS + kind)
		if (rom16(ring_ITEM_MASKS + kind) & word(cell)) != 0:
			put(ring_SCRATCH, kind)
			if kind == 0x001A:
				put(0x07A8 + word(ring_SCRATCH2), 0x0040)
			else:
				put(0x07A8 + word(ring_SCRATCH2), rom16(ring_ITEM_NAMES + rom16(ring_ITEM_INDEX + kind)))
			if word(0x0ABA) == kind:
				put(0x07A6, word(0x07A4))
			put(0x07A4, w16(word(0x07A4) + 1))
			put(ring_SCRATCH2, w16(word(ring_SCRATCH2) + 2))
			kind = word(ring_SCRATCH)
		kind -= 2
		if kind == 0:
			break


## 8E:9B9D - one spell-table entry stored: the entry's flags word (masked to its low byte, in
## the accumulator) — set, the entry's index (the direct page's $12) doubled into the
## spell-name table and the name word put at the spell list's write offset (the index
## register), the list's count one further; the index stepped, the entry counter (the direct
## page's $42) counted down, the table's remaining entries read the same way, and the list's
## cursor reset when it sits past the count. The write offset comes back in the index register.
func spell_table_store(value: int, offset: int) -> int:
	var masked := value
	while true:
		if masked != 0:
			put(tailb_SPELLS_LIST + offset, rom16(ring_SPELL_NAMES + 2 * word(ring_SCRATCH)))
			offset = w16(offset + 2)
			put(tailb_SPELLS_LIST, w16(word(tailb_SPELLS_LIST) + 1))
		put(ring_SCRATCH, w16(word(ring_SCRATCH) + 1))
		put(ring_COUNTER, w16(word(ring_COUNTER) - 1))
		if word(ring_COUNTER) == 0:
			break
		masked = word(tailb_SPELL_FLAGS + word(ring_SCRATCH)) & 0x00FF
	if word(tailb_SPELLS_CURSOR) >= word(tailb_SPELLS_LIST):
		put(tailb_SPELLS_CURSOR, 0)
	return offset


## 8E:9BF4 - the window's spell list gathered: per spell of the mask table $0B97 (a byte each, a
## byte with bit 7 the end) whose byte is set, the spell's name word (bank $C5, the byte
## doubled) into the list $0BA7 at the direct page's $12 write index, the list's count $0BA3 one
## further; the cursor $0BA5 reset when it sits past the count.
func spell_name_gather() -> void:
	var at := 0
	put(ring_SCRATCH, 0)
	put(tailb_SPELL_LIST_COUNT, 0)
	while true:
		var mask := byte(tailb_SPELL_TABLE + at)
		if mask & 0x0080 != 0:
			break
		put(tailb_SPELL_LIST_LINES + word(ring_SCRATCH), rom16(ring_SPELL_NAMES + 2 * mask))
		put(ring_SCRATCH, w16(word(ring_SCRATCH) + 2))
		put(tailb_SPELL_LIST_COUNT, w16(word(tailb_SPELL_LIST_COUNT) + 1))
		at += 1
	if word(tailb_SPELL_LIST_CURSOR) >= word(tailb_SPELL_LIST_COUNT):
		put(tailb_SPELL_LIST_CURSOR, 0)


## 8E:9C28 - the window's second spell list gathered: the same mask table $0B97 walk with the
## second spell-name table (bank $C5, $0176), and both price-class words armed at $0BFD/$0BFF
## with the unpriced class $FFFB; the cursor $0BA5 reset when it sits past the count.
func spell_name_gather_second() -> void:
	var at := 0
	put(ring_SCRATCH, 0)
	put(tailb_SPELL_LIST_COUNT, 0)
	while true:
		var mask := byte(tailb_SPELL_TABLE + at)
		if mask & 0x0080 != 0:
			break
		put(tailb_SPELL_LIST_LINES + word(ring_SCRATCH), rom16(tailb_SPELL_NAMES_ALT + 2 * mask))
		put(ring_SCRATCH, w16(word(ring_SCRATCH) + 2))
		put(tailb_SPELL_LIST_COUNT, w16(word(tailb_SPELL_LIST_COUNT) + 1))
		at += 1
	if word(tailb_SPELL_LIST_CURSOR) >= word(tailb_SPELL_LIST_COUNT):
		put(tailb_SPELL_LIST_CURSOR, 0)
	put(tailb_PRICE_CLASS, 0xFFFB)
	put(tailb_PRICE_CLASS + 2, 0xFFFB)
