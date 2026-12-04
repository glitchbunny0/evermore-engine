## Tile-cache miss loaders. A miss unlinks a free slot, makes it the most-recently-used slot, records its
## tile identity, queues the destination VRAM word, and expands the tile record into the loader staging buffer.
extends "res://engine/sprites/sprite_host.gd"

const TILE_ID := 0x00DD
const LOAD16_QUEUE_CURSOR := 0x00CD
const LOAD8_QUEUE_CURSOR := 0x00CB
const LOAD16_BUFFER_CURSOR := 0x00D1
const LOAD8_BUFFER_CURSOR := 0x00CF
const HEADER_SCRATCH := 0x0012

const FREE16 := 0x7EABDC
const HEAD16 := 0x7EABDD
const NEXT16 := 0x7EAB7C
const LINK16 := 0x7EABDE
const SLOT16_ID := 0x7E97B2
const SLOT16_TILE := 0x7EAABC
const QUEUE16 := 0x7E163E
const BUFFER16 := 0x7E72D1
const TABLE16 := 0xEE0000
const VRAM16_TABLE := 0x809538

const FREE8 := 0x7E972E
const HEAD8 := 0x7E972F
const NEXT8 := 0x7E96AE
const LINK8 := 0x7E9730
const SLOT8_ID := 0x7E7D51
const SLOT8_TILE := 0x7E95AE
const QUEUE8 := 0x7E15D8
const BUFFER8 := 0x7E6C91
const TABLE8 := 0xD90000


## 80:96FD - the 16x16 tile-cache miss: the free slot `slot` becomes the most-recently-used large slot, the
## tile's slot and identity are recorded, the slot's VRAM word is queued, and the tile record (raw, or four
## header-coded halves of eight words) is expanded into the large staging buffer.
func load_16(slot: int) -> void:
	_unlink_free_slot(slot, NEXT16, LINK16, FREE16, HEAD16, 0x60, 0x61)
	var tile := rd16(TILE_ID)
	wr8(SLOT16_ID + tile, slot)
	put16(SLOT16_TILE + 2 * slot, tile)
	put16(QUEUE16 + rd16(LOAD16_QUEUE_CURSOR), rom16(VRAM16_TABLE + 2 * slot))
	put16(LOAD16_QUEUE_CURSOR, (rd16(LOAD16_QUEUE_CURSOR) + 2) & 0xFFFF)
	_expand_record(tile, TABLE16, 0x5A00, 0xDA00, LOAD16_BUFFER_CURSOR, 0x80, BUFFER16, 8)


## 80:A4B4 - the 8x8 tile-cache miss: the same steps for the small cache (VRAM word $6000 + 16 * slot,
## records in the small table, two halves into the small staging buffer).
func load_8(slot: int) -> void:
	_unlink_free_slot(slot, NEXT8, LINK8, FREE8, HEAD8, 0x80, 0x81)
	var tile := rd16(TILE_ID)
	wr8(SLOT8_ID + tile, slot)
	put16(SLOT8_TILE + 2 * slot, tile)
	put16(QUEUE8 + rd16(LOAD8_QUEUE_CURSOR), (0x6000 + 16 * slot) & 0xFFFF)
	put16(LOAD8_QUEUE_CURSOR, (rd16(LOAD8_QUEUE_CURSOR) + 2) & 0xFFFF)
	_expand_record(tile, TABLE8, 0x5200, 0xD200, LOAD8_BUFFER_CURSOR, 0x20, BUFFER8, 2)


func _unlink_free_slot(slot: int, next: int, link: int, free: int, head: int, free_mark: int, used_mark: int) -> void:
	var next_free := rd8(next + slot)
	wr8(free, next_free)
	wr8(link + next_free, free_mark)
	var old_head := rd8(head)
	wr8(next + slot, old_head)
	wr8(link + old_head, slot)
	wr8(head, slot)
	wr8(link + slot, used_mark)


func _expand_record(tile: int, table: int, compressed_bank_add: int, raw_bank_add: int,
		cursor_cell: int, buffer_stride: int, buffer: int, half_count: int) -> void:
	# The original forms 3*tile with ASL+ADC, then adds the bank bias with that carry. The bank add's carry
	# also reaches the staging-cursor addition; both carries are values of this formula, not hidden state.
	var triple := 3 * tile
	var record_offset := triple & 0xFFFF
	var second_word := rom16(table + record_offset + 1)
	var bank_sum := second_word + (compressed_bank_add if second_word & 0x8000 else raw_bank_add) + (1 if triple > 0xFFFF else 0)
	var source_bank := (bank_sum >> 8) & 0xFF
	var source_word := rom16(table + record_offset)
	var destination_offset := rd16(cursor_cell)
	put16(cursor_cell, (destination_offset + buffer_stride + (1 if bank_sum > 0xFFFF else 0)) & 0xFFFF)
	var source := (source_bank << 16) | source_word
	if not (second_word & 0x8000):
		for word_index in (64 if half_count == 8 else 16):
			put16(buffer + destination_offset + 2 * word_index, rd16(source + 2 * word_index))
		return
	for half in half_count:
		var header := rd16(source + half)
		if header == 0:
			for word_index in 8:
				put16(buffer + destination_offset + 16 * half + 2 * word_index,
						rd16(source + half + 1 + 2 * word_index))
			source = (source & 0xFF0000) | (((source & 0xFFFF) + 0x10) & 0xFFFF)
		else:
			source = _expand_half(source, half + 1, header, buffer + destination_offset + 16 * half)


func _expand_half(source: int, stream_offset: int, header: int, destination: int) -> int:
	put16(HEADER_SCRATCH, header)
	var source_word := source & 0xFFFF
	var source_bank := source & 0xFF0000
	var consumed := 0
	for group in 4:
		var first_from_stream := (header & 1) == 0
		header >>= 1
		put16(HEADER_SCRATCH, header)
		var second_from_stream := (header & 1) == 0
		header >>= 1
		put16(HEADER_SCRATCH, header)
		var first := 0
		var second := 0
		if first_from_stream:
			first = rd16(source_bank + source_word + stream_offset + consumed)
			consumed += 2
		if second_from_stream:
			second = rd16(source_bank + source_word + stream_offset + consumed)
			consumed += 2
		put16(destination + 4 * group, first)
		put16(destination + 4 * group + 2, second)
	return source_bank | ((source_word + consumed) & 0xFFFF)
