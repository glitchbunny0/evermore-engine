## leaves_a/chain_spawns.gd — the object script batch of the mode block (mission port-202).
##
## 8E:AEBC walks a list of object scripts: the list word at dp $95 names a run whose count word sits at +0 and
## whose entry words follow every two bytes from +4; every entry names a record in the table at $8E:8000, the
## record's word at $8E:0004 asks the ring for a palette slot (90:CF10, ring.gd `palette_slot`) whose result is
## kept at $000C + Y (the object slots walking sixteen bytes from $06A3), and the record's word at $8E:0002
## starts the object's script (90:80CE, name_screen.gd `start_object`). The list's done word at $0BFB is
## marked at the end. The original's absolute stores run on DB $80, the WRAM mirror of the low page.
##
## Nothing here is wired into the playthrough: the entry runs over the mode host (chain/mode_host.gd) like the
## other mode-block routines; the recorded-call check drives it.
extends "res://engine/chain/mode_host.gd"

const Ring = preload("res://engine/ring/ring.gd")

const LIST_BASE := 0x95                  # the list word: the run of object script entries
const COUNT_CELL := 0x32                 # the count the loop keeps (the original's dp scratch)
const RECORD_TABLE := 0x8E8000           # the record words, an entry word an index
const RECORD_FIELD_SCRIPT := 0x8E0002    # the record's script word (the object script start's record)
const RECORD_FIELD_PALETTE := 0x8E0004   # the record's palette request word
const OBJECT_BASE := 0x06A3              # the object slots, sixteen bytes apart
const OBJECT_STRIDE := 0x10
const PALETTE_CELL := 0x000C             # where the palette result is kept (Y the object slot)
const LIST_DONE := 0x0BFB                # the list's done word


## 8E:AEBC - run a batch of object scripts: for every entry of the list at dp $95, the record's palette request
## takes a ring palette slot whose result is kept at the object's $000C cell, and the record's script word
## starts the object's script; the object slots run from $06A3, sixteen bytes apart, and the list's done word
## at $0BFB is marked at the end.
func object_script_batch() -> void:
	var base := get16(LIST_BASE)
	var count := get16(0x0000 + base)
	put16(COUNT_CELL, count)
	var x := base
	var y := OBJECT_BASE
	var screen := NameScreen.new(self)
	var ring := Ring.new(self)
	while get16(COUNT_CELL) != 0:
		var entry := get16(0x0004 + x)
		x = (x + 2) & 0xFFFF
		var record := rom16(RECORD_TABLE + entry)
		var palette := ring.palette_slot(rom16(RECORD_FIELD_PALETTE + record))
		put16(PALETTE_CELL + y, palette)
		screen.start_object(y, rom16(RECORD_FIELD_SCRIPT + record))
		y = (y + OBJECT_STRIDE) & 0xFFFF
		put16(COUNT_CELL, (get16(COUNT_CELL) - 1) & 0xFFFF)
	put16(LIST_DONE, 0xFFFF)
