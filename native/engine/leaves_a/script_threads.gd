## leaves_a/script_threads.gd — the script-table entry reader arms of the zone's thread start (mission port-202).
##
## The zone's script start walks a byte stream whose cursor is the far pointer at dp $82 (word) / dp $84 (bank).
## Three arms of it start a thread: 8C:D729 reads a two-byte relative offset, 8C:D745 a one-byte negative offset,
## 8C:D789 an entry number into the script directory table at $93:8000. Every arm leaves the target script's
## address in the thread directory (dp $26 word, dp $28 bank), then hands to the shared seat: the first free
## thread slot (8C:D2FD, mode_blocks.gd `mode_allocate_script_slot`) takes the script, and the new slot is linked
## behind the running script's slot (dp $7E) into the thread queue at $2F28 (dp $80 the queue tail, two bytes a
## link).
##
## Nothing here is wired into the playthrough: these entries run over the mode host
## (chain/mode_host.gd) like the other mode-block routines; the recorded-call check drives them.
extends "res://engine/chain/mode_host.gd"

const SCRIPT_BANK_BASE := 0x93              # the script banks the cursor's bank word counts from
const SCRIPT_TABLE := 0x938000              # the script directory: three bytes an entry, base words at +0 / +8
const SCRIPT_TABLE_ALT := 0x938008
const ST_STREAM_CURSOR := 0x82                  # the stream cursor: word at dp $82, bank at dp $84
const ST_STREAM_BANK := 0x84
const RELATIVE_WORD := 0x02                 # the literal an arm read (the fetch accumulator cell)
const SOURCE_WORD := 0x2E                   # the source word (cursor minus one) a relative target builds on
const RUNNING_SCRIPT := 0x7E                # the slot of the script the stream belongs to
const QUEUE_TAIL := 0x80                    # the thread queue's write tail


## 8C:D729 - start a thread from a word literal: the two bytes at the cursor are the target's relative offset,
## the cursor moves past them, and the directory address is the source word (cursor minus one) with the bank
## parity bit, plus the literal. Returns the thread slot (the original leaves it in A) and the word the slot's
## link took (X).
func thread_from_word_literal() -> Dictionary:
	var cursor := get16(ST_STREAM_CURSOR)
	var literal := _far_word(ST_STREAM_CURSOR)
	put16(ST_STREAM_CURSOR, (cursor + 2) & 0xFFFF)
	return _thread_from_relative(literal, (cursor - 1) & 0xFFFF)


## 8C:D745 - start a thread from a byte literal: the byte at the cursor with its high byte forced to $FF (a
## negative offset), the cursor one byte on; the directory address as the word arm builds it.
func thread_from_byte_literal() -> Dictionary:
	var cursor := get16(ST_STREAM_CURSOR)
	var literal := (_far_word(ST_STREAM_CURSOR) & 0x00FF) | 0xFF00
	put16(ST_STREAM_CURSOR, (cursor + 1) & 0xFFFF)
	return _thread_from_relative(literal, (cursor - 1) & 0xFFFF)


## 8C:D789 - start a thread from a script-table entry: the entry number is the byte at the cursor, the entry sits
## in the table at $93:8000 (three bytes an entry, at three times the number plus the two base words), and the
## directory takes the entry's offset word and bank byte. Returns the thread slot and the linked word.
func thread_from_table_entry() -> Dictionary:
	var number := _far_word(ST_STREAM_CURSOR) & 0x00FF
	put16(ST_STREAM_CURSOR, (get16(ST_STREAM_CURSOR) + 1) & 0xFFFF)
	put16(RELATIVE_WORD, number)
	var at := (3 * number + rom16(SCRIPT_TABLE) + rom16(SCRIPT_TABLE_ALT)) & 0xFFFF
	put16(mode_THREAD_DIRECTORY, rom16(SCRIPT_TABLE + at))
	put16(mode_THREAD_DIRECTORY + 2, rom16(SCRIPT_TABLE + 2 + at) & 0x00FF)
	return _seat_thread()


## The word at the far cursor (dp $82 / dp $84), the cursor itself untouched.
func _far_word(cell: int) -> int:
	return rd16(((get8(cell + 2) & 0xFF) << 16) | get16(cell))


## A relative target: the literal goes to dp $02, the source word to dp $2E, and the directory address is the
## source with the bank-parity bit (the cursor's bank word minus $93, its low bit) in bit 15, plus the literal;
## the bank byte is the shifted parity word minus one, plus the literal add's carry.
func _thread_from_relative(literal: int, source: int) -> Dictionary:
	put16(RELATIVE_WORD, literal)
	put16(SOURCE_WORD, source)
	var step := (get16(ST_STREAM_BANK) - SCRIPT_BANK_BASE) & 0xFFFF
	put16(mode_THREAD_DIRECTORY + 2, (step >> 1) & 0xFFFF)
	var base := (source | 0x8000) if (step & 1) != 0 else (source & 0x7FFF)
	var total := base + literal
	put16(mode_THREAD_DIRECTORY, total & 0xFFFF)
	var bank_word := (get16(mode_THREAD_DIRECTORY + 2) + 0xFFFF + (1 if total > 0xFFFF else 0)) & 0xFFFF
	put16(mode_THREAD_DIRECTORY + 2, bank_word)
	return _seat_thread()


## The shared seat (8C:D7C3 on): a free thread slot is allocated and takes the script, then the new slot is
## linked behind the running script — the running slot's word at $000D goes to the new slot's $000D, a nonzero
## link bumps the link's own count at $003E, and the slot joins the thread queue at $2F28 as the tail's word,
## the tail falling two bytes. The original leaves the slot in A and the linked word in X.
func _seat_thread() -> Dictionary:
	var slot := mode_allocate_script_slot()
	var runner := get16(RUNNING_SCRIPT)
	put16(0x000B + slot, runner)
	var linked := get16(0x000D + runner)
	put16(0x000D + slot, linked)
	if linked != 0:
		put16(0x003E + linked, (get16(0x003E + linked) + 1) & 0xFFFF)
	var tail := get16(QUEUE_TAIL)
	put16(mode_THREAD_QUEUE + tail, slot)
	put16(QUEUE_TAIL, (tail - 2) & 0xFFFF)
	return {"slot": slot, "linked": linked}
