## stream_entries.gd — two entries of the object bank over the scene family's host (mission port-224, tail C):
## one reads a part entry of an object's part list from the script stream, one retires an object.
##
## part_entry_from_stream reads one part entry of an object's part list from the script stream whose long pointer
## sits at dp $5D (the offset word, then the bank). retire_object_with_partner empties the object's partner record
## and ends in the engine's free_object_at_dp (hub/scene.gd), the routine that returns an object to the free list.
##
## Nothing here is wired into the engine's dispatch.
extends "res://engine/hub/scene.gd"

const STREAM_POINTER := 0x5D          # dp $5D: offset word, bank byte at dp $5F
const OBJECT_RECORD_ADJUNCT := 0x008C # the object's second record (its pooled partner)


## 8F:C873 - one part entry of the part-list record X from the script stream: the stream's first byte is the
## entry's offset into the record; the words that follow fill the entry's +3 (one byte on from the offset), +4
## and +$C (two bytes on each); the stream's offset word is left six bytes past the offset byte and the word the
## pointer holds is cleared while the reads run through the bank.
func part_entry_from_stream(record: int) -> void:
	w16(0x12, record)
	var entry: int = (ind_long_y16(STREAM_POINTER, 0) & 0x00FF) + record
	entry &= 0xFFFF
	var cursor: int = (r16(STREAM_POINTER) + 1) & 0xFFFF
	w16(STREAM_POINTER, 0)
	w16(entry + 0x03, ind_long_y16(STREAM_POINTER, cursor))
	cursor = (cursor + 1) & 0xFFFF
	w16(entry + 0x04, ind_long_y16(STREAM_POINTER, cursor))
	cursor = (cursor + 2) & 0xFFFF
	w16(entry + 0x0C, ind_long_y16(STREAM_POINTER, cursor))
	cursor = (cursor + 2) & 0xFFFF
	w16(STREAM_POINTER, cursor)


## 8F:DEEB - retire the object in dp $4C: its partner record (+$8C) is emptied (+8 cleared) and counts one more
## (+$C), then the object itself is freed (8F:B2CF, free_object_at_dp).
func retire_object_with_partner() -> void:
	var slot: int = r16(0x4C)
	var partner: int = r16(slot + OBJECT_RECORD_ADJUNCT)
	w16(partner + 0x08, 0)
	w16(partner + 0x0C, (r16(partner + 0x0C) + 1) & 0xFFFF)
	free_object_at_dp()
