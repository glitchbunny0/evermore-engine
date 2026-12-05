## leaves_b/id_slots.gd — seating an id into an object's open id slot (mission port-216).
##
## An object record carries four id slots, six bytes apart from +$46: an id word (the id with bit fifteen
## set once it is seated, $FFFF when the slot is free) and two words that go with it. 91:B514 takes an id and the
## record and seats the id in a free slot; when the id is already seated, or every slot is taken, the first slot
## that holds an id of the same pairing class is dismissed first (a handler per id class runs, the table at
## $91:AE13, indexed by the id) and its slot is taken instead. A seat records the id with bit fifteen set, clears
## bit fifteen of the other slots' ids, and — for the two party objects — hands the id class's mode mask to 90:C9B0.
##
## Nothing here is wired into the playthrough; the recorded-call check drives the entry over the object pass host (objpass/objpass.gd).
## The per-class dismissal handlers are outside this folder: a dismissal that needs one stops by name.
extends "res://engine/leaves_b/combat_math.gd"

const ID_SLOT_BASE := 0x46        # the first slot's id word; the next slots follow six bytes apart
const ID_SLOT_STRIDE := 6
const ID_SLOT_COUNT := 4
const SEATED_BIT := 0x8000
const FREE_ID := 0xFFFF
const ID_MASK := 0x7FFF
const ID_TABLE_MASK := 0x91AE15          # per id class: the mode mask the party objects take ...
const ID_TABLE_KIND := 0x91AE17          # ... and its kind word (two = a class that needs no dismissal flag)
const ID_TABLE_HANDLER := 0x91AE13       # ... and the handler word a dismissal runs
const WANTED_ID := 0x02                  # dp: the id being seated
const SLOT_FLAGS := 0x16                 # dp: the slot-state bits (below)
const SLOT_FLAGS_REDUCED := 0x18
const DISMISS_SLOT := 0x60               # dp: the dismissed slot's second word, and the word after it
const DISMISS_NEXT := 0x62
const SEAT_BUSY := 0x0FB4           # set to one while a seat is worked
const DISMISS_BUSY := 0x15D4             # all ones while a dismissal handler runs
const PARTY_OBJECT_A := 0x0F40
const PARTY_OBJECT_B := 0x0F42
const HAS_ID_SHIFT := 0                  # slot-state bits: bit k = slot k holds the wanted id; bit 4 + k = slot k free;
const FREE_SHIFT := 4                    # bit 8 + k = slot k holds an unseated id; bit 12 + k = slot k holds an id
const UNSEATED_SHIFT := 8                # whose class is not kind two
const NEEDS_FLAG_SHIFT := 12


## 91:B514 - seat the id in X into a id slot of the record in Y. Returns the carry: set = seated, clear =
## no slot could be taken. The state bits of the four slots are collected first, then the pairing rules pick the
## slot: a slot already holding the wanted id (and one of its class), then a free slot, then a held unseated one.
func seat_id_in_open_slot(wanted: int, record: int) -> bool:
	set_cell16(WANTED_ID, wanted)
	set_cell16(SLOT_FLAGS, 0)
	set_cell16(SEAT_BUSY, 1)
	var state := 0
	for k in range(ID_SLOT_COUNT):
		var word := _slot_word(record, k)
		if word == FREE_ID:
			state |= 1 << (FREE_SHIFT + k)
		elif ((word + 1) & 0x8000) == 0:
			state |= 1 << (UNSEATED_SHIFT + k)
	set_cell16(SLOT_FLAGS, state)
	for k in range(ID_SLOT_COUNT):
		var word := _slot_word(record, k)
		if word == FREE_ID:
			continue
		var id := word & ID_MASK
		if id == wanted:
			set_cell16(SLOT_FLAGS, cell16(SLOT_FLAGS) | (1 << (HAS_ID_SHIFT + k)))
		if rd16(ID_TABLE_KIND + id) != 2:
			set_cell16(SLOT_FLAGS, cell16(SLOT_FLAGS) | (1 << (NEEDS_FLAG_SHIFT + k)))
	state = cell16(SLOT_FLAGS)
	var pick := _slot_with_wanted_id_flagged(state, 0x1000, 0x0001)
	if pick < 0:
		if rd16(ID_TABLE_KIND + wanted) == 2:
			var reduced := state & 0xF0FF
			set_cell16(SLOT_FLAGS_REDUCED, reduced)
			pick = _first_set_bit_slot(reduced, HAS_ID_SHIFT)
	if pick >= 0:
		return _dismiss_and_seat(wanted, record, pick, true)
	pick = _first_set_bit_slot(state, FREE_SHIFT)
	if pick >= 0:
		return _dismiss_and_seat(wanted, record, pick, false)
	pick = _slot_with_wanted_id_flagged(state, 0x1000, 0x0100)
	if pick >= 0:
		return _dismiss_and_seat(wanted, record, pick, true)
	return false


## The id word of slot k of a record.
func _slot_word(record: int, k: int) -> int:
	return rd16(WRAM + record + ID_SLOT_BASE + ID_SLOT_STRIDE * k)


## The first slot k whose bits (high_mask << k) and (low_mask << k) are both set in the state (the pairing
## passes: a held id that is the wanted one, or an unseated one, in a class that needs the flag), or -1.
func _slot_with_wanted_id_flagged(state: int, high_mask: int, low_mask: int) -> int:
	for k in range(ID_SLOT_COUNT):
		var wanted_bits := (high_mask << k) | (low_mask << k)
		if (state & wanted_bits) == wanted_bits:
			return k
	return -1


## The first slot whose bit (shift + k) is set in the word, or -1.
func _first_set_bit_slot(bits: int, shift: int) -> int:
	for k in range(ID_SLOT_COUNT):
		if bits & (1 << (shift + k)):
			return k
	return -1


## Optionally dismiss the id held in slot k, then seat the wanted id there: the slot's id word becomes the id
## with bit fifteen set, its two companion words are cleared, every other seated or unseated slot loses bit
## fifteen of its id, and a party object hands the id class's mode mask on. Returns the carry (set).
func _dismiss_and_seat(wanted: int, record: int, k: int, dismiss: bool) -> bool:
	if dismiss:
		_dismiss_slot_object(record, k)
	var base := WRAM + record + ID_SLOT_BASE + ID_SLOT_STRIDE * k
	_put_word(base, rd16(WANTED_ID) | SEATED_BIT)
	_put_word(base + 2, 0)
	_put_word(base + 4, 0)
	for other in range(ID_SLOT_COUNT):
		if other == k:
			continue
		var word := _slot_word(record, other)
		if word != FREE_ID:
			_put_word(WRAM + record + ID_SLOT_BASE + ID_SLOT_STRIDE * other, word & ID_MASK)
	if record == rd16(PARTY_OBJECT_A) or record == rd16(PARTY_OBJECT_B):
		var id := _slot_word(record, k) & ID_MASK
		var mask := rd16(ID_TABLE_MASK + id)
		if mask != 0:
			set_object_mode_bits(mask, record)
	return true


## Dismiss the id held in slot k: the slot's second word and the one after are remembered (dp $60 / $62), the
## wanted id is parked while the held id's class handler runs (the busy word at $15D4 all ones around it), and
## the wanted id comes back.
func _dismiss_slot_object(record: int, k: int) -> void:
	var second := record + ID_SLOT_BASE + ID_SLOT_STRIDE * k + 2
	set_cell16(DISMISS_SLOT, second)
	set_cell16(DISMISS_NEXT, second + 2)
	var parked := cell16(WANTED_ID)
	set_cell16(DISMISS_BUSY, 0xFFFF)
	var held := rd16(WRAM + cell16(DISMISS_SLOT) - 2) & ID_MASK
	set_cell16(WANTED_ID, held)
	run_id_class_handler(rd16(ID_TABLE_HANDLER + held))
	set_cell16(DISMISS_BUSY, 0)
	set_cell16(WANTED_ID, parked)


## The handler of an id class, by its address in the table's bank. The handlers are other routines; none is
## written in this folder, so a dismissal that reaches one stops by name.
func run_id_class_handler(address: int) -> void:
	stop("91:%04X dismissal handler not transcribed" % address)


## 90:C9B0 - set bits in an object's mode word: the mask in A is ORed into the word at +$9A of the object in X.
func set_object_mode_bits(mask: int, object_slot: int) -> void:
	_put_word(WRAM + object_slot + 0x9A, rd16(WRAM + object_slot + 0x9A) | mask)
