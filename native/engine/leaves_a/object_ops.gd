## leaves_a/object_ops.gd — two leaf routines over the object records (mission port-202).
##
## 90:872A spawns an effect at offsets read from a record stream (dp $5D) relative to an object's position
## words, through the landed spawn (objpass.gd `spawn_effect_at`). 90:CAA0 picks an object's horizontal scroll
## word from the two-level table at $90:C990 by its mode word at +$9C, aging the second mode word at +$9E.
##
## Nothing here is wired into the playthrough: these entries run over the objpass host (objpass/objpass.gd)
## like the other objpass routines; the recorded-call check drives them.
extends "res://engine/objpass/objpass.gd"

const RECORD_CURSOR := 0x5D              # the record stream: word at dp $5D, bank at dp $5F
const RECORD_BANK := 0x5F
const EFFECT_DEFINITION := 0x06          # the definition word 90:872A reads for the spawn
const TARGET_X := 0x46                   # the spawn point, pixels
const TARGET_Y := 0x48
const TARGET_DEPTH := 0x4A
const MODE_WORD := 0x9C                  # 90:CAA0's mode words of an object
const MODE_MASK := 0x9A
const MODE_AGE := 0x9E
const SCROLL_TABLE := 0x90C990           # the scroll words, two bytes a mode bit
const SCROLL_TABLE_BANK := 0x90
const TABLE_WORD := 0x16                 # the second-level table pointer (dp $16 word, dp $18 bank)
const TABLE_BANK := 0x18
const OO_LEADER_SLOT := 0x0F40              # the leader object: its scroll goes to the first register pair
const SCROLL_A := 0x08A6
const SCROLL_B := 0x08C6
const AGED_MARK := 0x801E                # the age word's saturation mark
const AGED_LIMIT := 0x0020


## 90:872A - spawn an effect at offsets from an object: the object comes in as the index register the entry
## holds (X = Y at the entry), the definition word is read from the record stream at dp $5D (the cursor rebased
## to its bank), the next three offsets are signed bytes (a clear bit seven keeps the byte, a set one makes the
## word $FF-something), the first two added to the object's x and y words (+$1A / +$1C), the third shifted four
## left and added to its +$1E word, into dp $46 / $48 / $4A; the effect is spawned at that point (90:DCC7).
func effect_at_object_offsets(object_slot: int) -> void:
	var bank := get8(RECORD_BANK)
	var y := get16(RECORD_CURSOR)
	put16(RECORD_CURSOR, 0)
	put16(EFFECT_DEFINITION, _stream_word(bank, y))
	y = (y + 2) & 0xFFFF
	var offset := _signed_offset(_stream_word(bank, y))
	y = (y + 1) & 0xFFFF
	put16(TARGET_X, (offset + get16(object_slot + 0x1A)) & 0xFFFF)
	offset = _signed_offset(_stream_word(bank, y))
	y = (y + 1) & 0xFFFF
	put16(TARGET_Y, (offset + get16(object_slot + 0x1C)) & 0xFFFF)
	offset = _signed_offset(_stream_word(bank, y))
	y = (y + 1) & 0xFFFF
	put16(TARGET_DEPTH, ((offset << 4) + get16(object_slot + 0x1E)) & 0xFFFF)
	put16(RECORD_CURSOR, y)
	spawn_effect_at()


## 90:CAA0 - pick an object's horizontal scroll word: the mode word at +$9C is shifted left (a bit shifted out
## wraps to bit zero alone) until it meets the mask word at +$9A, its lowest set bit picks a word of the table
## at $90:C990 (bit k the word at $90:C990 + 2k), the age word at +$9E (plus two each call, the $801E mark at
## thirty-two; a negative word falls toward two and at two resets itself and rotates the mode word) indexes
## that word's table through dp $16/$18, and the value read goes to the scroll registers — the leader's
## ($0F40) at $08A6/$08A8, any other object's at $08C6/$08C8. Returns the value (the original leaves it in A).
func scroll_mode_word(object_slot: int) -> int:
	var mode := get16(object_slot + MODE_WORD)
	while (mode & get16(object_slot + MODE_MASK)) == 0:
		mode = 1 if (mode & 0x8000) != 0 else ((mode << 1) & 0xFFFF)
		put16(object_slot + MODE_WORD, mode)
	var bit := 0
	while bit < 15 and (mode & (1 << bit)) == 0:
		bit += 1
	var table_word := rom16(SCROLL_TABLE + 2 * bit)
	put16(TABLE_WORD, table_word)
	put16(TABLE_BANK, SCROLL_TABLE_BANK)
	var aged := _age_word(object_slot)
	var value := rom16(((SCROLL_TABLE_BANK << 16) | table_word) + aged)
	if object_slot == get16(OO_LEADER_SLOT):
		put16(SCROLL_A, value)
		put16(SCROLL_A + 2, value)
	else:
		put16(SCROLL_B, value)
		put16(SCROLL_B + 2, value)
	return value


## The age word of +$9E transformed and written back: a non-negative word ages by two (the $801E mark at
## thirty-two); a negative word's low half falls by two and keeps the mark, and at two the age word resets to
## zero while the mode word takes one rotate step. Returns the age index the table read uses.
func _age_word(object_slot: int) -> int:
	var word := get16(object_slot + MODE_AGE)
	if (word & 0x8000) == 0:
		var aged := (word + 2) & 0xFFFF
		if aged == AGED_LIMIT:
			aged = AGED_MARK
		put16(object_slot + MODE_AGE, aged)
		return word
	var low := word & 0x7FFF
	if low == 2:
		var mode := get16(object_slot + MODE_WORD)
		put16(object_slot + MODE_WORD, 1 if (mode & 0x8000) != 0 else ((mode << 1) & 0xFFFF))
		put16(object_slot + MODE_AGE, 0)
	else:
		put16(object_slot + MODE_AGE, ((low - 2) & 0xFFFF) | 0x8000)
	return low


## A stream word as the original's offset: a set bit seven makes the word negative (high byte $FF), a clear
## one keeps the low byte.
func _signed_offset(word: int) -> int:
	if (word & 0x0080) != 0:
		return (word & 0x00FF) | 0xFF00
	return word & 0x00FF


## The word at a banked stream position.
func _stream_word(bank: int, y: int) -> int:
	return rd16(((bank & 0xFF) << 16) | (y & 0xFFFF))
