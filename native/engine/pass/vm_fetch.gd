## vm_fetch.gd — the event VM's fetch evaluator 8C:EE44 with its operator table 8C:F442, in readable native
## form (mission port-065). The port-041 block transcription this replaces is kept unchanged at
## native/checks/reference/pass/vm_fetch.gd; the differential that proves the rewrite run for run is
## native/checks/fetch_check.py, over synthetic operator streams and the captures the VM demo replay uses.
##
## What it is: the VM evaluates an operand expression by walking a byte program (the fetch program) whose
## cursor is the word at dp $82 with its bank at dp $84. Each byte is an operator code: the low 7 bits pick
## the operator through the ROM table at 8C:F442 (indexed by the code's double), and the top bit is the halt
## bit — the operator that carries it ends the expression. The evaluated value is the accumulator word at
## dp $02 (with its sign word at dp $04, the high half of a 32-bit value), which the evaluator returns in A;
## the operand stack is the original stack page, below the entry S. Game state keeps the WRAM layout (charter
## H4 Temporary): every cell the original owns is read and written at its own address, lazily — only on the
## paths the original touches it.
##
## The halt bits at dp $8A are the original's loop latch: the entry clears them and every operator rotates
## its own halt bit into them; the loop returns when they go non-zero. The operators no recording runs (the
## coverage receipt: the default demo and two --entropy High sessions, counted in this file's own dispatch
## loop — receipts/port-065/cov/) stay arms of the same table dispatch, rewritten the same way; the arms
## whose handler leaves the file for a modal callee: 8E:9FA8 (the shop ring's entry, at 8C:F3B6) runs through the
## ring engine (`run_story_shop`); 8E:9EBE (at 8C:F3FA) no recording reaches and stops by name. The text-choice arm calls text_choose. Nothing is set
## aside: the file's one routine is the entry 8C:EE44 and its table branches.
extends "res://engine/pass/text_hosts.gd"


# ---- the evaluator's cells, where the original keeps them -------------------------------------------------

const FETCH_ACCUM := 0x02              # the accumulator word: the value a fetch returns (its high byte dp $03
										# is the multiply operator's short operand)
const FETCH_SIGN := 0x04               # the sign word: the high half of a pushed 32-bit value
const FETCH_LEFT := 0x06               # the fixed-point product's cells: the popped word at $06 (copied to
const FETCH_RIGHT := 0x08              # $0A), the accumulator word at $08
const FETCH_PRODUCT_LO := 0x0A         # the multiply pair: low word at $0A, high word at $0xC (their bytes
const FETCH_PRODUCT_HI := 0x0C         # overlap at $0B / $0C exactly as the original laid them out)
const FETCH_DRAWN := 0x10              # the drawn random word (its two bytes are the multiply's operands)
const FETCH_CMP_MINUEND_HI := 0x0C     # the compare operators' scratch, the multiply pair's cells between
const FETCH_CMP_SUBTRAHEND_HI := 0x10  # multiplies: the difference's minuend high half at $0C, its
const FETCH_CMP_PULLED_WORD := 0x0E    # subtrahend high half at $10; the above family parks the pulled
					# word itself at $0E first
const FETCH_CALLEE_ARG := 0x05A7       # the modal-callee operators' cells: the argument word at $05A7, the
const FETCH_CALLEE_HEAD := 0x98        # header word at $98, the selector word at $97, the table index at
const FETCH_CALLEE_SEL := 0x97         # $0E6E, and the flag word at $05A9 a callee would leave (the
const FETCH_CALLEE_INDEX := 0x0E6E     # the shop's price-class bits, filled by VM opcode 89
const FETCH_CALLEE_FLAGS := 0x05A9     # the modal result: bit 5 -> 1, bit 4 -> 2, else 0
const FETCH_CURSOR := 0x82             # the fetch cursor: word at dp $82, bank at dp $84
const FETCH_CURSOR_BANK := 0x84
const FETCH_HALT_BITS := 0x8A          # the loop latch the halt bit rotates into
const FETCH_TICK := 0x0264             # the run's tick counter (the script's "advance one tick" operator)
const FETCH_SLOT_CURSOR := 0x0341      # the slot allocator: the cursor word, one flag word per slot at $3E
const FETCH_SLOT_FLAG := 0x003E
const FETCH_STATE_WORD := 0x0B19       # the two state words the state operators read
const FETCH_STATE_WORD_ALT := 0x0B1B
const FETCH_SLOT_WORD := 0x0F40        # the slot words beside the leader's slot ($0F44 is objpass.gd's
const FETCH_SLOT_WORD_ALT := 0x0F42    # LEADER_SLOT)

# ---- ROM data the evaluator reads (through the repo's gated image) -----------------------------------------

const FETCH_OP_TABLE := 0x8CF442      # the operator table: one word per operator code, at the code's double
const FETCH_OP_SPIN := 0x8CF440       # the table's idle entry: unknown codes spin here (a named stop below)
const FETCH_BIT_MASKS := 0x80A87E     # the eight bit masks the bit-test operators AND their cell with
const FETCH_RUN_TABLE := 0x000F       # the run-relative word table, indexed by the run base at dp $7E
const FETCH_CMP_TABLE_A := 0x002A    # the two run word tables the threshold operator compares, indexed
const FETCH_CMP_TABLE_B := 0x0076    # by the accumulator word itself
const FETCH_RUN_CLOCK := 0x000D       # the run's clock word at $000D + run base, and its flag byte at $0009
const FETCH_RUN_FLAG := 0x0009
const FETCH_WORD_TABLE_A := 0x2834    # the two direct-indexed word tables the table operators read
const FETCH_WORD_TABLE_B := 0x2258
const FETCH_SELECTOR_A := 0x8CE77C    # the modal-callee operators' selector tables (bank-8C ROM)
const FETCH_SELECTOR_B := 0x8CF438

# the operator table's handler addresses (the dispatch's arms — the table's values, not its keys)
const FETCH_H_RETURN := 0x8CEE63
const FETCH_H_IMM_NEGATIVE := 0x8CEE66
const FETCH_H_IMM_SMALL := 0x8CEE74
const FETCH_H_IMM_MID := 0x8CEE7F
const FETCH_H_BYTE_NEGATIVE := 0x8CEE8D
const FETCH_H_BYTE_VALUE := 0x8CEE9E
const FETCH_H_WORD_NEGATIVE := 0x8CEEAC
const FETCH_H_WORD_VALUE := 0x8CEEBC
const FETCH_H_NOT := 0x8CEEC9
const FETCH_H_COMPLEMENT := 0x8CEED8
const FETCH_H_NEGATE := 0x8CEEE2
const FETCH_H_SUBTRACT := 0x8CEEF2
const FETCH_H_ADD := 0x8CEEFC
const FETCH_H_SHIFT_LEFT := 0x8CEF06
const FETCH_H_SHIFT_RIGHT := 0x8CEF17
const FETCH_H_BELOW := 0x8CEF6B
const FETCH_H_NOT_BELOW := 0x8CEF8E
const FETCH_H_ABOVE := 0x8CEFB1
const FETCH_H_NOT_ABOVE := 0x8CEFD6
const FETCH_H_EQUAL := 0x8CEF3D
const FETCH_H_NOT_EQUAL := 0x8CEF54
const FETCH_H_OR := 0x8CEFFB
const FETCH_H_AND := 0x8CF004
const FETCH_H_XOR := 0x8CF00D
const FETCH_H_EITHER := 0x8CF016
const FETCH_H_BOTH := 0x8CF02B
const FETCH_H_RAW_WORD := 0x8CF026
const FETCH_H_TICK := 0x8CF03A
const FETCH_H_TEXT_CALL := 0x8CF040
const FETCH_H_RANDOM := 0x8CF057
const FETCH_H_CLAIM_SLOT := 0x8CF062
const FETCH_H_RANDOM_FRACTION := 0x8CF097
const FETCH_H_PUSH := 0x8CF127
const FETCH_H_RUN_BIT := 0x8CF130
const FETCH_H_TABLE_A_BIT := 0x8CF142
const FETCH_H_TABLE_B_BIT := 0x8CF152
const FETCH_H_RUN_BYTE_NEGATIVE := 0x8CF17C
const FETCH_H_TABLE_A_BYTE_NEGATIVE := 0x8CF18C
const FETCH_H_TABLE_B_BYTE_NEGATIVE := 0x8CF198
const FETCH_H_RUN_BYTE := 0x8CF1C1
const FETCH_H_TABLE_A_BYTE := 0x8CF1D9
const FETCH_H_TABLE_B_BYTE := 0x8CF1ED
const FETCH_H_RUN_WORD_ZERO := 0x8CF201
const FETCH_H_RUN_WORD_NEGATIVE := 0x8CF205
const FETCH_H_TABLE_A_WORD_ZERO := 0x8CF21D
const FETCH_H_TABLE_A_WORD_NEGATIVE := 0x8CF221
const FETCH_H_TABLE_B_WORD_ZERO := 0x8CF235
const FETCH_H_TABLE_B_WORD_NEGATIVE := 0x8CF239
const FETCH_H_FIXED_PRODUCT := 0x8CF24D
const FETCH_H_QUOTIENT := 0x8CF2C5
const FETCH_H_RUN_CLOCK := 0x8CF315
const FETCH_H_SLOT_WORD := 0x8CF321
const FETCH_H_SLOT_WORD_ALT := 0x8CF32B
const FETCH_H_LEADER_WORD := 0x8CF335
const FETCH_H_LEADER_MARKED := 0x8CF33F
const FETCH_H_RUN_FLAG_BYTE := 0x8CF351
const FETCH_H_LEADER_MATCH := 0x8CF35D
const FETCH_H_PEEK_WORD_NEGATIVE := 0x8CF36E
const FETCH_H_PEEK_BYTE_NEGATIVE := 0x8CF37D
const FETCH_H_STATE_WORD := 0x8CF38F
const FETCH_H_STATE_WORD_ALT := 0x8CF399
const FETCH_H_MENU_CALL_A := 0x8CF3A3
const FETCH_H_MENU_CALL_B := 0x8CF3E7
const FETCH_H_RUN_WORD_ABOVE := 0x8CF075

# ---- the run's state, threaded through one evaluation ------------------------------------------------------

# No member: one evaluation's state is a Dictionary `evaluation` that land_fetch makes and every operator takes
# as its first argument: `stack_top`, the operand stack's next free byte (the operands live on the stack page,
# where the original pushes them); `data_bank`, the bank the opcode's tables are read in; `result_high`, the high
# byte of the last value an operator computed (the raw-word operator builds its word on it).


## The fetch entry (mission port-078, port-079): inputs are parameters, the result a returned value. Inputs:
## `stack_top`, where the operand stack's first pushed byte lands (scratch on the stack page); `data_bank`, the bank
## the opcode runs on; `dispatch_high`, the dispatch word's high byte (the accumulator's high byte the first raw-word
## operator sees). The cursor stays in dp $82..$84. Returns `word` (the original's LDA $02 at its return) and
## `stack_after`, the operand stack's top on return (the entry top with the JSL's three bytes popped, or as the
## operator left it on a refusal).
func land_fetch(stack_top: int, data_bank: int, dispatch_high: int) -> Dictionary:
	var evaluation := {"stack_top": stack_top & 0xFFFF, "data_bank": data_bank & 0xFF, "result_high": dispatch_high & 0xFF}
	var word := fetch_evaluate(evaluation) & 0xFFFF
	var popped := 3 if errors.is_empty() else 0
	return {"word": word, "stack_after": (int(evaluation.stack_top) + popped) & 0xFFFF}


## One evaluation: operators until one with its halt bit set completes, then the accumulator word (the
## original's loop 8C:EE4A..EE5E, with its 200000-block guard under its own name).
func fetch_evaluate(evaluation: Dictionary) -> int:
	fetch_set_byte(FETCH_HALT_BITS, 0)
	var guard := 0
	while true:
		if fetch_byte_at(FETCH_HALT_BITS) != 0:
			return fetch_word_at(FETCH_ACCUM)
		var code := fetch_code_byte()
		var rotate_in := (fetch_byte_at(FETCH_HALT_BITS) >> 7) & 1   # the bit the halt rotation shifts
		# out — the ROL $8A leaves it in the carry the named RNG draw (the only carry reader) rotates in
		fetch_set_byte(FETCH_HALT_BITS, ((fetch_byte_at(FETCH_HALT_BITS) << 1) | (code >> 7)) & 0xFF)
		var handler := 0x8C0000 | rom16(0x8C0000 | ((FETCH_OP_TABLE + ((code << 1) & 0xFF)) & 0xFFFF))
		match handler:
			FETCH_H_RETURN:
				return fetch_word_at(FETCH_ACCUM)          # the table's code 0 returns on the spot
			FETCH_H_IMM_NEGATIVE:
				fetch_op_immediate(evaluation, code, 0xFFF0, 0xFFFF)
			FETCH_H_IMM_SMALL:
				fetch_op_immediate(evaluation, code, 0x0000, 0x0000)
			FETCH_H_IMM_MID:
				fetch_op_immediate(evaluation, code, 0x0010, 0x0000)
			FETCH_H_BYTE_NEGATIVE:
				fetch_op_stream_byte(evaluation, 0xFF00, 0xFFFF)
			FETCH_H_BYTE_VALUE:
				fetch_op_stream_byte(evaluation, 0x0000, 0x0000)
			FETCH_H_WORD_NEGATIVE:
				fetch_op_stream_word(evaluation, 0xFFFF)
			FETCH_H_WORD_VALUE:
				fetch_op_stream_word(evaluation, 0x0000)
			FETCH_H_NOT:
				fetch_op_logical_not(evaluation)
			FETCH_H_COMPLEMENT:
				fetch_op_complement(evaluation)
			FETCH_H_NEGATE:
				fetch_op_negate(evaluation)
			FETCH_H_SUBTRACT:
				fetch_op_subtract(evaluation)
			FETCH_H_ADD:
				fetch_op_add(evaluation)
			FETCH_H_SHIFT_LEFT:
				fetch_op_shift_left(evaluation)
			FETCH_H_SHIFT_RIGHT:
				fetch_op_shift_right(evaluation)
			FETCH_H_BELOW:
				fetch_op_compare(evaluation, true, false)
			FETCH_H_NOT_BELOW:
				fetch_op_compare(evaluation, true, true)
			FETCH_H_ABOVE:
				fetch_op_compare(evaluation, false, false)
			FETCH_H_NOT_ABOVE:
				fetch_op_compare(evaluation, false, true)
			FETCH_H_EQUAL:
				fetch_op_equal(evaluation, true)
			FETCH_H_NOT_EQUAL:
				fetch_op_equal(evaluation, false)
			FETCH_H_OR:
				fetch_op_combine(evaluation, 0)
			FETCH_H_AND:
				fetch_op_combine(evaluation, 1)
			FETCH_H_XOR:
				fetch_op_combine(evaluation, 2)
			FETCH_H_EITHER:
				fetch_op_logical(evaluation, false)
			FETCH_H_BOTH:
				fetch_op_logical(evaluation, true)
			FETCH_H_RAW_WORD:
				fetch_op_raw_word(evaluation, code)
			FETCH_H_TICK:
				fetch_op_advance_tick(evaluation)
			FETCH_H_TEXT_CALL:
				fetch_op_text_call(evaluation)
			FETCH_H_RANDOM:
				fetch_op_random_value(evaluation, code, rotate_in)
			FETCH_H_CLAIM_SLOT:
				fetch_op_claim_slot(evaluation)
			FETCH_H_RANDOM_FRACTION:
				fetch_op_random_fraction(evaluation, code, rotate_in)
			FETCH_H_PUSH:
				fetch_op_push_value(evaluation)
			FETCH_H_RUN_BIT:
				fetch_op_bit_test(evaluation, true)
			FETCH_H_TABLE_A_BIT:
				fetch_op_bit_test(evaluation, false, FETCH_WORD_TABLE_A)
			FETCH_H_TABLE_B_BIT:
				fetch_op_bit_test(evaluation, false, FETCH_WORD_TABLE_B)
			FETCH_H_RUN_BYTE_NEGATIVE:
				fetch_op_load_byte_negative(evaluation, true)
			FETCH_H_TABLE_A_BYTE_NEGATIVE:
				fetch_op_load_byte_negative(evaluation, false, FETCH_WORD_TABLE_A)
			FETCH_H_TABLE_B_BYTE_NEGATIVE:
				fetch_op_load_byte_negative(evaluation, false, FETCH_WORD_TABLE_B)
			FETCH_H_RUN_BYTE:
				fetch_op_load_byte(evaluation, true)
			FETCH_H_TABLE_A_BYTE:
				fetch_op_load_byte(evaluation, false, FETCH_WORD_TABLE_A)
			FETCH_H_TABLE_B_BYTE:
				fetch_op_load_byte(evaluation, false, FETCH_WORD_TABLE_B)
			FETCH_H_RUN_WORD_ZERO:
				fetch_op_load_word(evaluation, true, 0x0000)
			FETCH_H_RUN_WORD_NEGATIVE:
				fetch_op_load_word(evaluation, true, 0xFFFF)
			FETCH_H_TABLE_A_WORD_ZERO:
				fetch_op_load_word(evaluation, false, 0x0000, FETCH_WORD_TABLE_A)
			FETCH_H_TABLE_A_WORD_NEGATIVE:
				fetch_op_load_word(evaluation, false, 0xFFFF, FETCH_WORD_TABLE_A)
			FETCH_H_TABLE_B_WORD_ZERO:
				fetch_op_load_word(evaluation, false, 0x0000, FETCH_WORD_TABLE_B)
			FETCH_H_TABLE_B_WORD_NEGATIVE:
				fetch_op_load_word(evaluation, false, 0xFFFF, FETCH_WORD_TABLE_B)
			FETCH_H_FIXED_PRODUCT:
				fetch_op_fixed_product(evaluation)
			FETCH_H_QUOTIENT:
				fetch_op_quotient(evaluation)
			FETCH_H_RUN_CLOCK:
				fetch_op_run_word(evaluation, FETCH_RUN_CLOCK)
			FETCH_H_SLOT_WORD:
				fetch_op_state_word(evaluation, FETCH_SLOT_WORD)
			FETCH_H_SLOT_WORD_ALT:
				fetch_op_state_word(evaluation, FETCH_SLOT_WORD_ALT)
			FETCH_H_LEADER_WORD:
				fetch_op_state_word(evaluation, LEADER_SLOT)
			FETCH_H_LEADER_MARKED:
				fetch_op_leader_marked(evaluation)
			FETCH_H_RUN_FLAG_BYTE:
				fetch_op_run_word(evaluation, FETCH_RUN_FLAG)
			FETCH_H_LEADER_MATCH:
				fetch_op_leader_match(evaluation)
			FETCH_H_PEEK_WORD_NEGATIVE:
				fetch_op_peek(evaluation, true)
			FETCH_H_PEEK_BYTE_NEGATIVE:
				fetch_op_peek(evaluation, false)
			FETCH_H_STATE_WORD:
				fetch_op_state_word(evaluation, FETCH_STATE_WORD)
			FETCH_H_STATE_WORD_ALT:
				fetch_op_state_word(evaluation, FETCH_STATE_WORD_ALT)
			FETCH_H_MENU_CALL_A:
				fetch_op_menu_call(evaluation, FETCH_SELECTOR_A, 0x8E9FA8, 0xF3C1)
			FETCH_H_MENU_CALL_B:
				fetch_op_menu_call(evaluation, FETCH_SELECTOR_B, 0x8E9EBE, 0xF405)
			FETCH_H_RUN_WORD_ABOVE:
				fetch_op_run_word_above(evaluation)
			FETCH_OP_SPIN:
				stop("fetch operator %02X: the idle spin at 8CF440" % code)
				return fetch_word_at(FETCH_ACCUM)
			_:
				stop("fetch operator %02X: handler %06X not transcribed" % [code, handler])
				return fetch_word_at(FETCH_ACCUM)
		if not errors.is_empty():
			return fetch_word_at(FETCH_ACCUM)
		guard += 1
		if guard > 200000:
			stop("fetch evaluator: no return after 200000 blocks")
			return 0
	return 0


# ---- the stream and the cells -----------------------------------------------------------------------------

## The next operator code byte: the cursor is the word at dp $82 with its bank at dp $84; the byte comes
## off the bus at that address (the low half of the cursor's bank is the system area, mirrored WRAM —
## the original's LDA [$82] sees the same), and the cursor's low byte wraps at its page and borrows into
## the high byte (the original's INC $82 / BNE / INC $83, 8-bit under the loop's SEP #$30).
func fetch_code_byte() -> int:
	var code := fetch_byte_at(fetch_cursor_address())
	var lo := (fetch_byte_at(FETCH_CURSOR) + 1) & 0xFF
	fetch_set_byte(FETCH_CURSOR, lo)
	if lo == 0:
		fetch_set_byte(FETCH_CURSOR + 1, (fetch_byte_at(FETCH_CURSOR + 1) + 1) & 0xFF)
	return code


## A word of immediate data: the original reads it wide off the stream through the bus (both bytes at
## the cursor), then advances the cursor WORD by `step` — its INC $82 runs 16-bit here (REP #$30 at the
## dispatch), so the carry lands in the cursor's high byte rather than wrapping at the page.
func fetch_stream_word(step: int) -> int:
	var word := fetch_word_at(fetch_cursor_address())
	fetch_set_word(FETCH_CURSOR, (fetch_word_at(FETCH_CURSOR) + step) & 0xFFFF)
	return word


## The cursor's full address: the word at dp $82 with its bank at dp $84.
func fetch_cursor_address() -> int:
	return (fetch_byte_at(FETCH_CURSOR_BANK) << 16) | (fetch_byte_at(FETCH_CURSOR + 1) << 8) | fetch_byte_at(FETCH_CURSOR)


## The run base: the word at dp $7E the run-relative operators index their tables by.
func fetch_run_base() -> int:
	return fetch_word_at(0x7E)


# ---- the operand stack (the original's stack page, below the entry S) --------------------------------------

## One word onto the operand stack (the original's wide PHA: two bytes below the top).
func fetch_push_word(evaluation: Dictionary, word: int) -> void:
	wr8(int(evaluation.stack_top), (word >> 8) & 0xFF)
	wr8((int(evaluation.stack_top) - 1) & 0xFFFF, word & 0xFF)
	evaluation.stack_top = (int(evaluation.stack_top) - 2) & 0xFFFF


## One byte of call scratch onto the stack (the original's PHB / PEA byte at the top).
func fetch_push_byte(evaluation: Dictionary, byte: int) -> void:
	wr8(int(evaluation.stack_top), byte & 0xFF)
	evaluation.stack_top = (int(evaluation.stack_top) - 1) & 0xFFFF


## One byte of call scratch back off the stack (the original's PLB).
func fetch_pull_byte(evaluation: Dictionary) -> int:
	evaluation.stack_top = (int(evaluation.stack_top) + 1) & 0xFFFF
	return rd8(int(evaluation.stack_top))


## One word off the operand stack (the original's wide PLA: the low byte comes off first).
func fetch_pop_word(evaluation: Dictionary) -> int:
	var low := fetch_pull_byte(evaluation)
	return low | (fetch_pull_byte(evaluation) << 8)


# ---- cell and port helpers (one named surface, never a register) -------------------------------------------

func fetch_byte_at(bus: int) -> int:
	return rd8(bus & 0xFFFFFF)


func fetch_word_at(bus: int) -> int:
	return rd16(bus & 0xFFFFFF)


## The original's wide store into one of its WRAM cells: both bytes at the cell.
func fetch_set_word(bus: int, word: int) -> void:
	store(bus & 0xFFFFFF, word & 0xFFFF, 2)


func fetch_set_byte(bus: int, byte: int) -> void:
	store(bus & 0xFFFFFF, byte & 0xFF, 1)


## The data-bank address of a cell (the original's absolute operands resolve on its DB; both banks the
## adapter sets mirror the low WRAM page, so the cell is the same either way).
func fetch_banked(evaluation: Dictionary, offset: int) -> int:
	return ((int(evaluation.data_bank) << 16) | (offset & 0xFFFF)) & 0xFFFFFF


## One store to an I/O register (the original's STA / STX / STY to hardware): the landed io row with its
## value and width, and the register's modeled effect.
func fetch_port_store(bus: int, value: int, width: int) -> void:
	if Rows.on:
		Rows.io(self, bus & 0xFFFFFF, "sta", value & (0xFF if width == 1 else 0xFFFF), width)
	store(bus & 0xFFFFFF, value, width)


## The multiplier's product word after a port pair (the original's LDA $4216, data bank at $80).
func fetch_product() -> int:
	return rd16(0x804216)


## True when a is below b as signed words: the top bit of their difference (the original's compare-and-
## branch on the sign of a - b, the carry folded into the difference).
func fetch_is_below(a: int, b: int) -> bool:
	return ((a - b) & 0x8000) != 0


## The high half of a 32-bit value the original carries as a word pair: the sign word when its low word is
## negative, else zero (its LDA sign / BMI / TDC pattern — the direct page is always 0).
func fetch_pair_high(sign_word: int, low_word: int) -> int:
	return sign_word if (low_word & 0x8000) != 0 else 0


# ---- the operators -----------------------------------------------------------------------------------------

## Is the word at the run table $2A's accumulator-indexed row strictly above the $76 table's row there?
## The original clears the carry before its subtract, so the difference loses one more — its BPL tests
## (a - b - 1), a strictly-above compare; the sign word clears and the index register leaves with the
## row index. No recording runs this arm; the differential drives it on synthetic streams.
func fetch_op_run_word_above(evaluation: Dictionary) -> void:
	fetch_set_word(FETCH_SIGN, 0)
	var index := fetch_word_at(FETCH_ACCUM)
	var left := fetch_word_at(fetch_banked(evaluation, FETCH_CMP_TABLE_A) + index)
	var right := fetch_word_at(fetch_banked(evaluation, FETCH_CMP_TABLE_B) + index)
	fetch_set_word(FETCH_ACCUM, 1 if ((left - right - 1) & 0x8000) == 0 else 0)
	evaluation.result_high = 0


## The immediate operators: a 4-bit literal from the code's low nibble, offset by `base` (0, +16, or 0xFFF0
## for the negative range — 0xFFF0 | n is the two's complement of 16 - n), with the sign word set to `sign`.
func fetch_op_immediate(evaluation: Dictionary, code: int, base: int, sign: int) -> void:
	var value := (code & 0xF) | base
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, sign)
	evaluation.result_high = 0xFF if sign != 0 else 0


## A byte literal off the stream (read wide, the cursor one on), its top byte forced: 0xFF00 for the
## negative form, 0x0000 for the plain one.
func fetch_op_stream_byte(evaluation: Dictionary, top: int, sign: int) -> void:
	var value := (fetch_stream_word(1) & 0xFF) | top
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, sign)
	evaluation.result_high = 0xFF if sign != 0 else 0


## A word literal off the stream (the cursor two on) with the sign word `sign`.
func fetch_op_stream_word(evaluation: Dictionary, sign: int) -> void:
	var value := fetch_stream_word(2)
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, sign)
	evaluation.result_high = 0xFF if sign != 0 else (value >> 8) & 0xFF


## Logical not: 1 when the accumulator word is zero, else 0. The sign word keeps its value.
func fetch_op_logical_not(evaluation: Dictionary) -> void:
	var old := fetch_word_at(FETCH_ACCUM)
	fetch_set_word(FETCH_ACCUM, 1 if old == 0 else 0)
	evaluation.result_high = 0 if old == 0 else (old >> 8) & 0xFF


## One's complement of the accumulator word. The sign word keeps its value.
func fetch_op_complement(evaluation: Dictionary) -> void:
	var value := (~fetch_word_at(FETCH_ACCUM)) & 0xFFFF
	fetch_set_word(FETCH_ACCUM, value)
	evaluation.result_high = (value >> 8) & 0xFF


## Negate: -(a) as the original writes it, DEC then complement, sign word -1.
func fetch_op_negate(evaluation: Dictionary) -> void:
	var value := (~(fetch_word_at(FETCH_ACCUM) - 1)) & 0xFFFF
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, 0xFFFF)
	evaluation.result_high = 0xFF


## popped - accumulator. The sign word keeps its value: the original never rewrites it here.
func fetch_op_subtract(evaluation: Dictionary) -> void:
	var _dropped_sign := fetch_pop_word(evaluation)
	var value := (fetch_pop_word(evaluation) - fetch_word_at(FETCH_ACCUM)) & 0xFFFF
	fetch_set_word(FETCH_ACCUM, value)
	evaluation.result_high = (value >> 8) & 0xFF


## popped + accumulator. The sign word keeps its value.
func fetch_op_add(evaluation: Dictionary) -> void:
	var _dropped_sign := fetch_pop_word(evaluation)
	var value := (fetch_pop_word(evaluation) + fetch_word_at(FETCH_ACCUM)) & 0xFFFF
	fetch_set_word(FETCH_ACCUM, value)
	evaluation.result_high = (value >> 8) & 0xFF


## Shift the popped value left by the accumulator word (a count of zero discards it: the original stores
## nothing then). The popped sign word becomes the current one; the count register counts down to zero.
func fetch_op_shift_left(evaluation: Dictionary) -> void:
	fetch_set_word(FETCH_SIGN, fetch_pop_word(evaluation))
	var word := fetch_pop_word(evaluation)
	var count := fetch_word_at(FETCH_ACCUM)
	if count != 0:
		word = 0 if count >= 16 else (word << count) & 0xFFFF   # a shift by 16 or more empties the
		fetch_set_word(FETCH_ACCUM, word)                       # word (GDScript masks its own shift
	evaluation.result_high = (word >> 8) & 0xFF                           # counts, so the loop-free form only
	# holds under sixteen)


## Shift the popped value right by the accumulator word. With the popped sign word zero the shift is
## logical whatever the value's own sign; with a sign word set, a negative value shifts with ones (the
## original's SEC / ROR loop sets the carry in before every rotation). A count of zero discards the value.
func fetch_op_shift_right(evaluation: Dictionary) -> void:
	var sign := fetch_pop_word(evaluation)
	var word := 0
	var ones := false
	if sign == 0:
		fetch_set_word(FETCH_SIGN, 0)
		word = fetch_pop_word(evaluation)
	else:
		fetch_set_word(FETCH_SIGN, sign)
		word = fetch_pop_word(evaluation)
		ones = (word & 0x8000) != 0
	var count := fetch_word_at(FETCH_ACCUM)
	if count != 0:
		for _i in count:
			word = (word >> 1) | (0x8000 if ones else 0)
		fetch_set_word(FETCH_ACCUM, word)
	evaluation.result_high = (word >> 8) & 0xFF


## The 32-bit comparisons: the popped pair (its sign word popped first, as pushed) against the current one;
## each side's high half is its sign word when its low word is negative, else zero. `pushed_side` picks the
## subtract's direction (pushed - current, or current - pushed); `invert` picks below vs not-below: the
## test is the top bit of the high half's difference with the low half's borrow folded in. The scratch the
## original parks the halves in stays written ($0C the minuend's, $10 the subtrahend's — the next
## operator's multiply reads them back), and the pulled word ends in the index register the adapter reads.
func fetch_op_compare(evaluation: Dictionary, pushed_side: bool, invert: bool) -> void:
	var cur_hi := fetch_pair_high(fetch_word_at(FETCH_SIGN), fetch_word_at(FETCH_ACCUM))
	var popped_sign := fetch_pop_word(evaluation)
	var popped_word := fetch_pop_word(evaluation)
	var pop_hi := fetch_pair_high(popped_sign, popped_word)
	var a_hi := pop_hi if pushed_side else cur_hi
	var b_hi := cur_hi if pushed_side else pop_hi
	var a_lo := popped_word if pushed_side else fetch_word_at(FETCH_ACCUM)
	var b_lo := fetch_word_at(FETCH_ACCUM) if pushed_side else popped_word
	if pushed_side:
		fetch_set_word(FETCH_CMP_MINUEND_HI, a_hi)
		fetch_set_word(FETCH_CMP_SUBTRAHEND_HI, b_hi)
	else:
		fetch_set_word(FETCH_CMP_PULLED_WORD, popped_word)
		fetch_set_word(FETCH_CMP_MINUEND_HI, a_hi)
		fetch_set_word(FETCH_CMP_SUBTRAHEND_HI, b_hi)
	var borrow := 1 if a_lo - b_lo < 0 else 0
	var hi := (a_hi - b_hi - borrow) & 0xFFFF
	fetch_set_word(FETCH_SIGN, 0)
	fetch_set_word(FETCH_ACCUM, 0)
	if ((hi & 0x8000) != 0) != invert:
		fetch_set_word(FETCH_ACCUM, 1)
	evaluation.result_high = (hi >> 8) & 0xFF


## popped == accumulator (or !=), as 1 / 0 with the sign word cleared.
func fetch_op_equal(evaluation: Dictionary, want_equal: bool) -> void:
	var _dropped_sign := fetch_pop_word(evaluation)
	var popped := fetch_pop_word(evaluation)
	var hit := (popped == fetch_word_at(FETCH_ACCUM)) == want_equal
	fetch_set_word(FETCH_ACCUM, 1 if hit else 0)
	fetch_set_word(FETCH_SIGN, 0)
	evaluation.result_high = 0 if hit else (popped >> 8) & 0xFF


## The bitwise combiners: popped OP accumulator (0 or, 1 and, 2 xor). The sign word keeps its value.
func fetch_op_combine(evaluation: Dictionary, which: int) -> void:
	var _dropped_sign := fetch_pop_word(evaluation)
	var popped := fetch_pop_word(evaluation)
	var value := fetch_word_at(FETCH_ACCUM)
	if which == 0:
		value = (popped | value) & 0xFFFF
	elif which == 1:
		value = (popped & value) & 0xFFFF
	else:
		value = (popped ^ value) & 0xFFFF
	fetch_set_word(FETCH_ACCUM, value)
	evaluation.result_high = (value >> 8) & 0xFF


## The logical operators: 1 when both (or either) of the popped word and the accumulator word is non-zero.
func fetch_op_logical(evaluation: Dictionary, both: bool) -> void:
	var _dropped_sign := fetch_pop_word(evaluation)
	var popped := fetch_pop_word(evaluation)
	var old := fetch_word_at(FETCH_ACCUM)
	var value := 0
	if both:
		value = 1 if (popped != 0 and old != 0) else 0
	else:
		value = 1 if (popped != 0 or old != 0) else 0
	fetch_set_word(FETCH_ACCUM, value)
	evaluation.result_high = 0 if value != 0 else (old >> 8) & 0xFF


## The raw dispatched word: the original enters mid-instruction (8C:F026) and stores the accumulator as the
## 8-bit dispatch left it — its carried-in high byte over the code's double. No recording runs this arm.
func fetch_op_raw_word(evaluation: Dictionary, code: int) -> void:
	var value := (int(evaluation.result_high) << 8) | ((code << 1) & 0xFF)
	fetch_set_word(FETCH_ACCUM, value)
	evaluation.result_high = (value >> 8) & 0xFF


## Advance the run's tick counter (the word at $0264) by one.
func fetch_op_advance_tick(evaluation: Dictionary) -> void:
	fetch_set_word(fetch_banked(evaluation, FETCH_TICK), (fetch_word_at(fetch_banked(evaluation, FETCH_TICK)) + 1) & 0xFFFF)


## The text choice: bank $80, the default text record and the accumulator's selected-answer index.
## The returned answer replaces the accumulator and clears its sign; the caller's data bank is restored.
func fetch_op_text_call(evaluation: Dictionary) -> void:
	fetch_push_byte(evaluation, int(evaluation.data_bank))
	fetch_push_byte(evaluation, 0x80)
	fetch_push_byte(evaluation, 0x80)
	fetch_pull_byte(evaluation)
	fetch_pull_byte(evaluation)
	var answer := text_choose(0x034D, fetch_word_at(FETCH_ACCUM))
	if not errors.is_empty():
		return
	fetch_set_word(FETCH_ACCUM, answer)
	fetch_set_word(FETCH_SIGN, 0)
	fetch_pull_byte(evaluation)
	evaluation.result_high = (answer >> 8) & 0xFF


## The random word: the named RNG draw with the operator's own halt bit rotated in; its word is the new
## value, the sign word cleared.
func fetch_op_random_value(evaluation: Dictionary, code: int, rotate_in: int) -> void:
	var value := int(random_draw(0x8CF057, rotate_in != 0)["value"]) & 0xFFFF
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, 0)
	evaluation.result_high = (value >> 8) & 0xFF


## Claim a slot: the value is the slot cursor's word at $0341; the flag word at $3E + slot, when zero,
## becomes one (the slot was free and is now taken).
func fetch_op_claim_slot(evaluation: Dictionary) -> void:
	var slot := fetch_word_at(fetch_banked(evaluation, FETCH_SLOT_CURSOR))
	fetch_set_word(FETCH_ACCUM, slot)
	fetch_set_word(FETCH_SIGN, 0)
	var claim_mark := fetch_word_at(fetch_banked(evaluation, FETCH_SLOT_FLAG) + slot)
	if claim_mark == 0:
		fetch_set_word(fetch_banked(evaluation, FETCH_SLOT_FLAG) + slot, 1)
	evaluation.result_high = (claim_mark >> 8) & 0xFF


## Is the object at the accumulator's index healthy — its health word (dp $2A + i) strictly above its
## damage word (dp $76 + i)? The original compares with the carry cleared, so the difference it tests is
## health - damage - 1: equality reads as below. 1 / 0, sign word cleared, the index left in Y.
func fetch_op_health_test(evaluation: Dictionary) -> void:
	fetch_set_word(FETCH_SIGN, 0)
	var index := fetch_word_at(FETCH_ACCUM)
	var health := fetch_word_at(fetch_banked(evaluation, OBJ_HEALTH) + index)
	var damage := fetch_word_at(fetch_banked(evaluation, OBJ_DAMAGE) + index)
	var diff := (health - damage - 1) & 0xFFFF
	evaluation.result_high = (diff >> 8) & 0xFF
	fetch_set_word(FETCH_ACCUM, 0 if (diff & 0x8000) != 0 else 1)


## The random fraction: the accumulator scaled by the drawn word — the product's high word, (accumulator x
## drawn) >> 16 — assembled exactly as the original's byte dance does it: the banking bytes on the stack,
## the multiplier port pairs with the data bank at $80, and the product cells $0A..$0D (their bytes overlap
## at $0B / $0C by its layout). The drawn word is kept at dp $10; the bytes the dance leaves in the index
## registers are the accumulator's and the drawn word's (the adapter reads X / Y after it).
func fetch_op_random_fraction(evaluation: Dictionary, code: int, rotate_in: int) -> void:
	fetch_push_byte(evaluation, int(evaluation.data_bank))
	fetch_push_byte(evaluation, 0x80)
	fetch_push_byte(evaluation, 0x80)
	fetch_pull_byte(evaluation)
	fetch_pull_byte(evaluation)
	var drawn := int(random_draw(0x8CF09D, rotate_in != 0)["value"]) & 0xFFFF
	fetch_set_word(FETCH_DRAWN, drawn)
	var word := fetch_word_at(FETCH_ACCUM)
	var hi := (word >> 8) & 0xFF
	var lo := word & 0xFF
	var d_hi := (drawn >> 8) & 0xFF
	var d_lo := drawn & 0xFF
	if hi == 0:
		fetch_port_store(0x804202, lo, 1)
		fetch_port_store(0x804203, d_lo, 1)
		var p1 := fetch_product()
		fetch_set_word(FETCH_PRODUCT_LO, p1)
		fetch_port_store(0x804202, lo, 1)
		fetch_port_store(0x804203, d_hi, 1)
		var p3 := fetch_product()
		fetch_set_word(FETCH_PRODUCT_HI, 0)
		var low_half := p3 + fetch_word_at(FETCH_PRODUCT_LO + 1)
		fetch_set_word(FETCH_PRODUCT_LO + 1, low_half & 0xFFFF)
		if low_half > 0xFFFF:
			fetch_set_word(FETCH_PRODUCT_HI + 1, (fetch_word_at(FETCH_PRODUCT_HI + 1) + 1) & 0xFFFF)
	else:
		fetch_port_store(0x804202, lo, 1)
		fetch_port_store(0x804203, d_lo, 1)
		var p1 := fetch_product()
		fetch_set_word(FETCH_PRODUCT_LO, p1)
		fetch_port_store(0x804202, hi, 1)
		fetch_port_store(0x804203, d_hi, 1)
		var p2 := fetch_product()
		fetch_set_word(FETCH_PRODUCT_HI, p2)
		fetch_port_store(0x804202, lo, 1)
		fetch_port_store(0x804203, d_hi, 1)
		var p3 := fetch_product()
		fetch_port_store(0x804202, hi, 1)
		fetch_port_store(0x804203, d_lo, 1)
		var p4 := fetch_product()
		var s1 := p3 + fetch_word_at(FETCH_PRODUCT_LO + 1)
		fetch_set_word(FETCH_PRODUCT_LO + 1, s1 & 0xFFFF)
		if s1 > 0xFFFF:
			fetch_set_word(FETCH_PRODUCT_HI + 1, (fetch_word_at(FETCH_PRODUCT_HI + 1) + 1) & 0xFFFF)
		var s2 := p4 + fetch_word_at(FETCH_PRODUCT_LO + 1)
		fetch_set_word(FETCH_PRODUCT_LO + 1, s2 & 0xFFFF)
		if s2 > 0xFFFF:
			fetch_set_word(FETCH_PRODUCT_HI + 1, (fetch_word_at(FETCH_PRODUCT_HI + 1) + 1) & 0xFFFF)
	fetch_pull_byte(evaluation)                                     # the dance's closing PLB: the bank back
	var result := fetch_word_at(FETCH_PRODUCT_HI)
	evaluation.result_high = (result >> 8) & 0xFF
	fetch_set_word(FETCH_ACCUM, result)
	fetch_set_word(FETCH_SIGN, 0)


## Push the current value: the accumulator word, then the sign word (the sign word lands on top).
func fetch_op_push_value(evaluation: Dictionary) -> void:
	fetch_push_word(evaluation, fetch_word_at(FETCH_ACCUM))
	var sign := fetch_word_at(FETCH_SIGN)
	fetch_push_word(evaluation, sign)
	evaluation.result_high = (sign >> 8) & 0xFF


## The bit tests: is bit (stream word & 7) of a table word set? The run-relative form reads the stream word
## wide but advances one byte, and indexes the run table by the word's top five bits plus the run base plus
## 15 (the original's masked triple shift and its two adds, the first add's carry folded into the second);
## the direct forms advance two and shift the whole word three onto the table base. The mask is the ROM
## table's at 80:A87E; the index registers leave with the bit and the row address.
func fetch_op_bit_test(evaluation: Dictionary, run_relative: bool, table := 0) -> void:
	var word := 0
	var row := 0
	if run_relative:
		word = fetch_stream_word(1)
		var top := (word & 0xF8) >> 3
		var first := fetch_run_base() + top
		row = (first + 0x000F + (1 if first > 0xFFFF else 0)) & 0xFFFF
	else:
		word = fetch_stream_word(2)
		row = ((word >> 3) + table) & 0xFFFF
	var cell := fetch_word_at(fetch_banked(evaluation, 0) + row)
	evaluation.result_high = 0
	fetch_set_word(FETCH_ACCUM, 1 if (rom8(FETCH_BIT_MASKS + (word & 7)) & cell) != 0 else 0)
	fetch_set_word(FETCH_SIGN, 0)


## The sign-extended byte loads: a table byte whose top byte is forced by the WORD's bit 7 (the original
## tests the loaded word's own bit 7, then forces the byte's top either way; the sign word is -1 in both
## arms). The run-relative form reads the stream wide, advances one, masks the byte and adds the run base;
## the direct forms advance two and index raw.
func fetch_op_load_byte_negative(evaluation: Dictionary, run_relative: bool, table := 0) -> void:
	var index := 0
	if run_relative:
		index = ((fetch_stream_word(1) & 0xFF) + fetch_run_base()) & 0xFFFF
	else:
		index = fetch_stream_word(2)
	var word := fetch_word_at(fetch_banked(evaluation, FETCH_RUN_TABLE if run_relative else table) + index)
	var value := (word | 0xFF00) if (word & 0x0080) != 0 else (word & 0x00FF)
	evaluation.result_high = 0xFF
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, 0xFFFF)


## The plain byte loads: a table byte, zero-extended, the sign word cleared.
func fetch_op_load_byte(evaluation: Dictionary, run_relative: bool, table := 0) -> void:
	var index := 0
	if run_relative:
		index = ((fetch_stream_word(1) & 0xFF) + fetch_run_base()) & 0xFFFF
	else:
		index = fetch_stream_word(2)
	var value := fetch_word_at(fetch_banked(evaluation, FETCH_RUN_TABLE if run_relative else table) + index) & 0xFF
	evaluation.result_high = 0
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, 0)


## The word loads: a table word with the sign word set as the operator's arm chooses (0 or -1).
func fetch_op_load_word(evaluation: Dictionary, run_relative: bool, sign: int, table := 0) -> void:
	fetch_set_word(FETCH_SIGN, sign)
	var index := 0
	if run_relative:
		index = ((fetch_stream_word(1) & 0xFF) + fetch_run_base()) & 0xFFFF
	else:
		index = fetch_stream_word(2)
	var value := fetch_word_at(fetch_banked(evaluation, FETCH_RUN_TABLE if run_relative else table) + index)
	evaluation.result_high = (value >> 8) & 0xFF
	fetch_set_word(FETCH_ACCUM, value)


## The fixed-point product: the popped word times the accumulator word — the original normalises both
## operands to their magnitudes (counting the normalisations), banks $80, runs three byte products on the
## multiplier ports (its XBA packs two bytes into each port pair), and negates on an odd count before its
## final byte swap. The product it keeps is byte-truncated exactly as its byte adds are. No recording runs
## this arm; the differential drives it on synthetic streams.
func fetch_op_fixed_product(evaluation: Dictionary) -> void:
	var negations := 0
	var popped_sign := fetch_pop_word(evaluation)
	var popped := fetch_pop_word(evaluation)
	var left := popped
	if popped_sign != 0 and (popped & 0x8000) != 0:
		left = (~(popped - 1)) & 0xFFFF
		negations += 1
	fetch_set_word(FETCH_LEFT, left)
	fetch_set_word(FETCH_PRODUCT_LO, left)
	var right := 0
	if negations > 0 and fetch_word_at(FETCH_SIGN) == 0:
		right = 0                                     # the negate arm's equal branch runs straight in
		fetch_set_word(FETCH_RIGHT, right)            # with the sign word it just loaded — zero: the
	else:                                             # original's quirk, kept as written
		right = fetch_word_at(FETCH_ACCUM)
		if fetch_word_at(FETCH_SIGN) != 0 and (right & 0x8000) != 0:
			right = (~(right - 1)) & 0xFFFF
			negations += 1
		fetch_set_word(FETCH_RIGHT, right)
	fetch_push_byte(evaluation, 0x7E)                                 # the dance's PEA $7E80: its high byte below,
	fetch_push_byte(evaluation, 0x80)                                 # its low ($80, the port bank) on top for the
	fetch_pull_byte(evaluation)                                     # first PLB; the high waits for the closing PLB
	fetch_port_store(0x804202, ((right & 0xFF) << 8) | (left & 0xFF), 2)
	var p1 := fetch_product()                             # left low x right low, the full word
	fetch_port_store(0x804202, ((right & 0xFF) << 8) | ((left >> 8) & 0xFF), 2)
	var p2 := fetch_product()                             # left high x right low
	fetch_port_store(0x804202, ((left & 0xFF) << 8) | ((right >> 8) & 0xFF), 2)
	var p3 := fetch_product()                             # right high x left low
	# the dance's last packed pair
	var sum := ((p1 >> 8) + (p2 & 0xFF) + (p3 & 0xFF)) & 0xFF
	var value := (sum << 8) | (p1 & 0xFF)
	if negations == 1:
		var packed := (((p1 & 0xFF) << 8) | sum) & 0xFFFF    # the dance's A: the swapped product's low
		var neg := (~(packed - 1)) & 0xFFFF                  # byte over the summed highs, negated whole
		value = ((neg & 0xFF) << 8) | ((neg >> 8) & 0xFF)    # before its final byte swap
		fetch_set_word(FETCH_SIGN, 0xFFFF)
	else:
		fetch_set_word(FETCH_SIGN, 0)
	fetch_set_word(FETCH_ACCUM, value)
	evaluation.result_high = (value >> 8) & 0xFF
	fetch_pull_byte(evaluation)                                     # the dance's closing PLB


## The quotient: the popped word over the accumulator word through the divider ports — the dividend word
## stored at $00:4204, the divisor byte at $00:4206, the quotient word read back at $00:4214 — with the
## operands normalised like the fixed-point product's and the result negated on an odd count. The
## divisor's normalisation is the cell write the original makes (its STA $02); the dividend's never is.
## No recording runs this arm; the differential drives it on synthetic streams.
func fetch_op_quotient(evaluation: Dictionary) -> void:
	var negations := 0
	var popped_sign := fetch_pop_word(evaluation)
	var popped := fetch_pop_word(evaluation)
	var dividend := popped
	if (popped_sign & 0x8000) != 0 and (popped & 0x8000) != 0:
		dividend = (~(popped - 1)) & 0xFFFF
		negations += 1
	var divisor := fetch_word_at(FETCH_ACCUM)
	if (fetch_word_at(FETCH_SIGN) & 0x8000) != 0 and (divisor & 0x8000) != 0:
		divisor = (~(divisor - 1)) & 0xFFFF
		negations += 1
		fetch_set_word(FETCH_ACCUM, divisor)
	fetch_port_store(0x004204, dividend, 2)
	fetch_port_store(0x004206, divisor & 0xFF, 1)
	var quotient := fetch_word_at(0x004214)
	if negations == 1:
		fetch_set_word(FETCH_SIGN, 0xFFFF)
		fetch_set_word(FETCH_ACCUM, (~quotient + 1) & 0xFFFF)
		evaluation.result_high = 0xFF
	else:
		fetch_set_word(FETCH_SIGN, 0)
		fetch_set_word(FETCH_ACCUM, quotient)
		evaluation.result_high = (quotient >> 8) & 0xFF


## A run-relative word: the clock word at $000D + run base, the flag word at $0009 + run base (the
## original's LDA ... ,X reads the word — its handlers run 16-bit).
func fetch_op_run_word(evaluation: Dictionary, offset: int) -> void:
	var base := fetch_run_base()
	var value := fetch_word_at(fetch_banked(evaluation, offset) + base)
	evaluation.result_high = (value >> 8) & 0xFF
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, 0)


## A bare state word (the slot words beside the leader's slot, or the two state words).
func fetch_op_state_word(evaluation: Dictionary, cell: int) -> void:
	var value := fetch_word_at(fetch_banked(evaluation, cell))
	evaluation.result_high = (value >> 8) & 0xFF
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, 0)


## The leader's slot word, xored with the two constants the original folds in (0x4E89 ^ 0x4F37) when it is
## non-zero.
func fetch_op_leader_marked(evaluation: Dictionary) -> void:
	var value := fetch_word_at(fetch_banked(evaluation, LEADER_SLOT))
	if value != 0:
		value = value ^ 0x4E89 ^ 0x4F37
	evaluation.result_high = (value >> 8) & 0xFF
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, 0)


## Is the leader's slot word equal to the slot word beside it? 1 / 0.
func fetch_op_leader_match(evaluation: Dictionary) -> void:
	var leader := fetch_word_at(fetch_banked(evaluation, LEADER_SLOT))
	fetch_set_word(FETCH_ACCUM, 0)
	if leader == fetch_word_at(fetch_banked(evaluation, FETCH_SLOT_WORD_ALT)):
		fetch_set_word(FETCH_ACCUM, 1)
	fetch_set_word(FETCH_SIGN, 0)
	evaluation.result_high = (leader >> 8) & 0xFF


## Deref the accumulator as an offset: the word at dp $0000 + accumulator, whole or byte, sign word -1.
func fetch_op_peek(evaluation: Dictionary, whole: bool) -> void:
	var index := fetch_word_at(FETCH_ACCUM)
	var value := fetch_word_at(fetch_banked(evaluation, 0) + index)
	if not whole:
		value &= 0xFF
	evaluation.result_high = (value >> 8) & 0xFF
	fetch_set_word(FETCH_ACCUM, value)
	fetch_set_word(FETCH_SIGN, 0xFFFF)


## The modal calls: argument $05A7 and selector $97 (table indexed by the shop price classes at $0E6E).
## A null selector returns zero. The shop entry 8E:9FA8 runs through the in-pass timing host, then decodes
## $05A9's result bits at 8C:F3C2; the alternative callee 8E:9EBE stays a named stop.
func fetch_op_menu_call(evaluation: Dictionary, table: int, callee: int, resume: int) -> void:
	fetch_set_word(fetch_banked(evaluation, FETCH_CALLEE_ARG), fetch_word_at(FETCH_ACCUM))
	fetch_set_word(FETCH_CALLEE_HEAD, 0x8E99)
	var index := fetch_word_at(fetch_banked(evaluation, FETCH_CALLEE_INDEX))
	var selector := rom16(table + index)
	if selector == 0:
		fetch_set_word(FETCH_ACCUM, 0)
		evaluation.result_high = 0
		return
	fetch_set_word(FETCH_CALLEE_SEL, selector)
	fetch_push_byte(evaluation, int(evaluation.data_bank))
	fetch_push_byte(evaluation, 0x80)
	fetch_push_byte(evaluation, 0x80)
	fetch_pull_byte(evaluation)
	fetch_pull_byte(evaluation)
	fetch_push_byte(evaluation, 0x8C)
	fetch_push_byte(evaluation, (resume >> 8) & 0xFF)
	fetch_push_byte(evaluation, resume & 0xFF)
	var observer = get("hooks")
	if callee != 0x8E9FA8 or observer == null or not observer.has_method("run_story_shop"):
		stop("fetch operator: the callee %06X is not transcribed" % callee)
		return
	observer.run_story_shop(evaluation)
	if not errors.is_empty():
		return
	# RTL from the shared ring level, then PLB at 8C:F3C2.
	evaluation.stack_top = (int(evaluation.stack_top) + 3) & 0xFFFF
	fetch_pull_byte(evaluation)
	fetch_set_word(FETCH_SIGN, 0)
	var flags := fetch_word_at(FETCH_CALLEE_FLAGS)
	var answer := 1 if (flags & 0x0020) != 0 else (2 if (flags & 0x0010) != 0 else 0)
	fetch_set_word(FETCH_ACCUM, answer)
	evaluation.result_high = 0
