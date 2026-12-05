## asset.gd — the menu windows' assets and list mechanics: the box clear that refills a window's
## tile buffer (8C:B2F2), the item count a window shows beside its icon (91:CD0B), and the entry
## bookkeeping the window loops share (the entry list at the direct page's $95), mission port-210.
##
## These are the leaves every window loop of this folder runs between its frames: the clear
## redraws the box's whole tile pattern through the WRAM port (the text host's model of the fill,
## engine/pass/text_hosts.gd text_window_fill — the readable callee), and the count reads the
## request pair of the entry's item out of bank $C5 and divides the icon's stock cells by it.
## Game state keeps the original's WRAM layout ($7E:xxxx through the mode host's store); tables
## stay ROM data read by address. Nothing here is wired into the engine's dispatch: the playthrough
## never reaches these entries (the set-aside ones keep their engine stops).
extends "res://engine/content/load_screen.gd"

const menusb_STOCK := 0x22FF                  # the stock cells the counts divide
const menusb_REQUEST_COUNT := 0xC50685        # the request pairs: the count word
const menusb_REQUEST_LIMIT := 0xC50687        # the request pairs: the limit word


## 8C:B2F2 - the window's box cleared: its tile buffer in bank $7F refilled with the box's frame
## pattern (bank $C4, one WRAM-port DMA of sixteen bytes per tile, the box's width times its
## height), then the buffer queued for VRAM in $800-byte parts; the pen back at the box's top left.
## The record is the window's text record (the title box $034D, the save box $03DD); the box's
## fields are the record's words at +$18 (the buffer base), +$1C/+$1E (the box's size in tiles) and
## +$26 (the pattern's offset in bank $C4). The engine's text host runs the fill; this entry is the
## readable head the window loops call.
func window_clear(rec: int) -> void:
	h.text_window_fill(rec, 0, 0x8CB396)


## 91:CD0B - the count an entry's icon shows: the request word pair of the entry's item (bank $C5,
## two words off the entry's doubled command word), each byte of the pair dividing the stock cell
## the $22FF table holds for it, and the smaller quotient of the two is the count. The request pair
## lands at the direct page's $02/$04 cells and the first quotient at $12, as the caller's number
## draw (80:B255) reads them; the command word passed in is the entry's own (the word at the
## entry's record +$06), so the entry under the cursor keeps its own stock.
func icon_count(command: int) -> int:
	var at := (command & 0xFFFF) << 1
	var limit := rom16(menusb_REQUEST_LIMIT + at)
	var stock := rom16(menusb_REQUEST_COUNT + at)
	put(0x04, limit)
	put(0x02, stock)
	h.divide(word(menusb_STOCK + (stock & 0x00FF)), limit & 0x00FF)
	var first: int = h.rd16(0x804214)
	put(0x12, first)
	h.divide(word(menusb_STOCK + (stock >> 8)), limit >> 8)
	var second: int = h.rd16(0x804214)
	# the smaller quotient, the branch's polarity kept: a negative difference keeps the second
	return second if negative(w16(second - first)) else first


## The entry list's cursor: the word at the list's own +$02 (the list's offset sits at the direct
## page's $95, the list itself in the low WRAM mirror).
func window_cursor() -> int:
	return word(w16(word(ring_LIST) + ring_LIST_CURSOR))


## The book of the entry under the cursor: its list word and its record word (the record table in
## bank $8E's $8000 page, one word per entry). The record's +$00 word is the entry's name (bank
## $C5), its +$06 word the entry's command.
func window_book() -> Array:
	var list := word(ring_LIST)
	var cursor := window_cursor()
	var entry := word(w16(list + ring_LIST_ENTRIES + 2 * cursor))
	return [entry, rom16(ring_ENTRY_RECORDS + entry)]


## The entry's name pointer: the record's +$00 word as a long pointer with bank $C5, put at the
## direct page's text pointer ($22) for the text run.
func window_name(record: int) -> void:
	put(ring_TEXT_POINTER, rom16(ring_RECORD_TEXT + record))
	put(ring_TEXT_POINTER + 2, ring_NAME_BANK)
