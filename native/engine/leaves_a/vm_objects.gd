## leaves_a/vm_objects.gd — five leaf routines of the event VM's object calls (mission port-202).
##
## The VM's object opcodes read their operands from the stream cursor at dp $82 (word) / dp $84 (bank), scale
## cell coordinates by eight (dp $46 the target x, dp $48 the target y), and hand to the landed host routines:
## the definition select (8F:A8E4), the create (8F:B045), the alternate-ring create (8F:DE42), the position call
## (8F:C266) and the commit (8F:C279) — all of them the vmhost host's own routines (vmhost/routines.gd through
## `vmh()`. 8F:C997 copies a packed record stream into a run of words; 8C:DB08 writes two scaled bytes into two
## list slots. The create's palette request stops in the landed host on its zero arm, so this file also
## overrides the request (palette_init) for its own calls: the zero arm's line-eight park is transcribed here,
## every other arm inherited unchanged.
##
## Nothing here is wired into the playthrough: these entries run over the VM host (vmhost/host.gd) like the
## other vmhost routines; the recorded-call check drives them.
extends "res://engine/vmhost/host.gd"

const Fetch = preload("res://engine/pass/vm_fetch.gd")
const Cells = preload("res://engine/vmhost/cells.gd")

const VO_STREAM_CURSOR := 0x82                  # the stream cursor: word at dp $82, bank at dp $84
const RUNNING_SCRIPT := 0x7E                # the slot the stream belongs to (a list base for 8C:DB08)
const CELL_CURSOR := 0x5D                   # 8F:C997's record stream: word at dp $5D, bank at dp $5F
const OUTER_COUNT := 0x16                   # 8F:C997's record count and repeat count
const REPEAT_COUNT := 0x18
const PAIR_WORD := 0x1A                     # 8F:C997's copied pair
const PAIR_WORD_ALT := 0x1B
const DEFINITION_TABLE := 0x8EB55A          # the object definition words, two bytes an index
const PALETTE_REQUEST_WORD := 0x8E0009      # a definition's palette request word (+$09; zero: no line asked)
const PALETTE_ALT_WORD := 0x8E000B          # the request arm's first test word (+$0B; non-zero: the landed stop arm)
const CREATED_HANDLE := 0x0341              # where the create leaves the new object
const POSITION_WORD := 0x23DB               # the position tail's word (negative: place at the target)
const LIST_BASE_OFFSET := 0x0F              # 8C:DB08's list slots sit fifteen past the script's slot word
const SLOT_STRIDE := 0x0E                   # 8F:C997's stride between copied pairs
const FETCH_STACK_SCRATCH := 0x1F40         # the fetch evaluator's operand stack (scratch on the stack page)
const FETCH_DATA_BANK := 0x7E               # the bank the fetch's tables read in (the entry DB of every call)


## 8C:DB08 - write two three-bit-scaled bytes into two list slots: the slots are the byte at the cursor added to
## the script's slot word plus fifteen (one byte each, the cursor moving a byte at a time), and the next two
## bytes (times eight) are stored at those slots.
func pair_slots_from_bytes() -> void:
	var x := (get16(RUNNING_SCRIPT) + LIST_BASE_OFFSET + _cursor_byte()) & 0xFFFF
	var y := (get16(RUNNING_SCRIPT) + LIST_BASE_OFFSET + _cursor_byte()) & 0xFFFF
	put16(0x0000 + x, (_cursor_byte()) << 3)
	put16(0x0000 + y, (_cursor_byte()) << 3)


## 8C:E0C4 - spawn an object by its byte index: the index byte at the cursor selects a definition word in the
## table at $8E:B55A, the spawn flags are fixed to the alternate ring, and the shared spawn tail (8C:E102)
## creates the object at the two scaled coordinate bytes.
func spawn_object_by_byte() -> void:
	var index := _cursor_byte()
	put16(Cells.CREATE_DEFINITION, rom16(DEFINITION_TABLE + (index << 1)))
	put16(Cells.CREATE_FLAGS, Cells.CREATE_ALTERNATE)
	_spawn_tail()


## 8C:E0ED - spawn an object by its word index: the word at the cursor indexes the definition table directly,
## the next word is the spawn flags (bit 15: the alternate ring), and the shared spawn tail creates the object
## at the two scaled coordinate bytes.
func spawn_object_by_word() -> void:
	var index := _far_word(VO_STREAM_CURSOR)
	put16(VO_STREAM_CURSOR, (get16(VO_STREAM_CURSOR) + 2) & 0xFFFF)
	put16(Cells.CREATE_DEFINITION, rom16(DEFINITION_TABLE + index))
	var flags := _far_word(VO_STREAM_CURSOR)
	put16(VO_STREAM_CURSOR, (get16(VO_STREAM_CURSOR) + 2) & 0xFFFF)
	put16(Cells.CREATE_FLAGS, flags)
	_spawn_tail()


## 8C:E3EF - position an object at a packed cell: the object comes from the fetch evaluator (8C:F08F — the
## evaluated word goes to dp $4C, the cursor past the expression), the next word's two bytes (times eight)
## become the target's x and y, and the position tail (8C:E41E) places the object: one with its +$10 bit 3 set
## stays, a negative position word at $23DB places it at the target, otherwise the word is the walk class and
## the object is committed. `dispatch_high` is the accumulator's high byte the first raw-word operator of the
## fetch sees (the original's B register at the entry).
func position_object_at_cell(dispatch_high: int) -> void:
	var fetch_host := Fetch.new()
	fetch_host.adopt(self)
	var got: Dictionary = fetch_host.land_fetch(FETCH_STACK_SCRATCH, FETCH_DATA_BANK, dispatch_high)
	put16(Cells.OBJECT, int(got.word))
	var packed := _far_word(VO_STREAM_CURSOR)
	put16(VO_STREAM_CURSOR, (get16(VO_STREAM_CURSOR) + 2) & 0xFFFF)
	put16(Cells.TARGET_X, (packed & 0x00FF) << 3)
	put16(Cells.TARGET_Y, ((packed >> 8) & 0x00FF) << 3)
	_position_tail()


## 8F:C997 - copy a record stream into a run of packed words: the far cursor at dp $5D is rebased to its bank
## (its offset word into Y), each record gives the record count (dp $16), the repeat count (dp $18) and the
## copied pair (the overlapping words at dp $1A / dp $1B — three packed bytes), and the pair is written at the
## base X (four bytes in, then fourteen a repeat) until the record count runs out, a repeat count of zero
## pulling the next record (its counts and pair) from the stream. The cursor word goes back to dp $5D at the
## end.
func copy_cell_records(base: int) -> void:
	var bank := get8(CELL_CURSOR + 2)
	var y := get16(CELL_CURSOR)
	put16(CELL_CURSOR, 0)
	var outer := _stream_byte(bank, y)
	y = _stream_y(bank, y)
	put16(0x0002 + base, outer)
	put16(OUTER_COUNT, outer)
	var x := (base + 4) & 0xFFFF
	var repeat := _stream_byte(bank, y)
	y = _stream_y(bank, y)
	put16(REPEAT_COUNT, repeat)
	_put_pair(bank, x, y)
	y = _pair_y_after(y)
	while true:
		if _dec_cell(OUTER_COUNT) == 0:
			put16(CELL_CURSOR, y)
			return
		x = (x + SLOT_STRIDE) & 0xFFFF
		if _dec_cell(REPEAT_COUNT) != 0:
			put16(0x0000 + x, get16(PAIR_WORD))
			put16(0x0001 + x, get16(PAIR_WORD_ALT))
		else:
			repeat = _stream_byte(bank, y)
			y = _stream_y(bank, y)
			put16(REPEAT_COUNT, repeat)
			_put_pair(bank, x, y)
			y = _pair_y_after(y)


## The pair read of one record: the two overlapping words at the stream (dp $1A, then dp $1B one byte on),
## stored into the packed words at X and X + 1.
func _put_pair(bank: int, x: int, y: int) -> void:
	put16(PAIR_WORD, _stream_word(bank, y))
	put16(0x0000 + x, get16(PAIR_WORD))
	put16(PAIR_WORD_ALT, _stream_word(bank, (y + 1) & 0xFFFF))
	put16(0x0001 + x, get16(PAIR_WORD_ALT))


## The stream position after a pair read: one byte on for the first word, two for the second.
func _pair_y_after(y: int) -> int:
	return (y + 3) & 0xFFFF


## The palette request's zero arm (the 90:CD6B..90:CD7A tail of 90:CD19, the request the create's last call
## makes — the landed host stops there, so this family transcribes the arm itself): a definition whose request
## word (the table's +$09) is zero asks for no palette line, and the object is parked on line eight instead —
## the line word at its +$0C set to eight and its line-pair word at +$74 to the pair of eights — with the
## request's condition bit clear. Every other arm (the +$0B stop arm, the request itself) is the landed host's.
func palette_init(slot: int) -> bool:
	var definition := slot16(slot, OBJ_DEFINITION)
	if rom16(PALETTE_ALT_WORD + definition) == 0 and rom16(PALETTE_REQUEST_WORD + definition) == 0:
		put_slot16(slot, 0x000C, 0x0008)
		put_slot16(slot, 0x0074, 0x0808)
		return false
	return super.palette_init(slot)


## The shared spawn tail (8C:E102): the next two bytes (times eight) become the target's x and y, the walk
## class of the target point is taken (8F:A8E4), and the create runs — the plain one leaves the new handle at
## $0341 (8F:B045), the alternate-ring one (8F:DE42) when the flags' bit 15 is set.
func _spawn_tail() -> void:
	put16(Cells.TARGET_X, _cursor_byte() << 3)
	put16(Cells.TARGET_Y, _cursor_byte() << 3)
	vmh().select_walk_class_at_target()
	if (get16(Cells.CREATE_FLAGS) & Cells.CREATE_ALTERNATE) == 0:
		put16(CREATED_HANDLE, vmx_create_object())
	else:
		vmh().create_in_alternate_ring()


## The shared position tail (8C:E41E): an object with its +$10 bit 3 set stays; a negative position word at
## $23DB places the object at the target (8F:C266); otherwise the word is the walk class and the object is
## committed at the target (8F:C279).
func _position_tail() -> void:
	var obj := get16(Cells.OBJECT)
	if (get16(obj + 0x10) & 0x0008) != 0:
		return
	var position_word := get16(POSITION_WORD)
	if (position_word & 0x8000) != 0:
		vmh().place_at_target()
	else:
		put16(Cells.WALK_CLASS, position_word)
		put16(POSITION_WORD, 0xFFFF)
		vmh().commit_position()


## The byte at the stream cursor (the cursor's word read masked to its low byte), the cursor one byte on.
func _cursor_byte() -> int:
	var byte := _far_word(VO_STREAM_CURSOR) & 0x00FF
	put16(VO_STREAM_CURSOR, (get16(VO_STREAM_CURSOR) + 1) & 0xFFFF)
	return byte


## The word at the far cursor (dp $82 / dp $84), the cursor itself untouched.
func _far_word(cell: int) -> int:
	return rd16(((get8(cell + 2) & 0xFF) << 16) | get16(cell))


## The word at a banked stream position, the position untouched.
func _stream_word(bank: int, y: int) -> int:
	return rd16(((bank & 0xFF) << 16) | (y & 0xFFFF))


## The byte of a banked stream position.
func _stream_byte(bank: int, y: int) -> int:
	return _stream_word(bank, y) & 0x00FF


## One byte on in a banked stream position.
func _stream_y(bank: int, y: int) -> int:
	return (y + 1) & 0xFFFF


## A dp count cell one down (the original's 16-bit DEC), the new value.
func _dec_cell(cell: int) -> int:
	var value := (get16(cell) - 1) & 0xFFFF
	put16(cell, value)
	return value
