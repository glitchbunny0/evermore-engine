## leaves_c/fetch_operators.gd — the fetch evaluator's operator arms 8C:EE4A..8C:F38F as readable
## engine routines (mission port-217).
##
## The landed evaluator (pass/vm_fetch.gd, the entry 8C:EE44) already runs every operator readably
## (its `fetch_op_*` functions); the census still counts each table arm a separate set-aside
## routine, so this file gives every arm the doc-headed readable entry the census reads, and the
## recorded-call check drives it: one function per head, each naming what the operator does and
## calling the landed operator (no inline copy of its body).
##
## The recorded call of an operator head is seated mid-evaluation: the recorder halts where the
## table dispatch lands (the code byte already fetched and its halt bit already rotated into dp
## $8A), and its walk ends where the original's stack rises past that entry — the first pull of an
## operand word pushed before the call. The model here follows that walk exactly:
##   - the entry builds the evaluation the landed operators take (the operand stack on a scratch
##     span of the stack page below the entry — its stores sit inside the check's excluded stack
##     span, exactly like the original's own pushes; the data bank $7E every fetch call enters
##     with; the carried high byte the first raw-word operator of the rest would see, from the
##     dispatch word the caller passed);
##   - it runs the landed operator, then the rest of the evaluation through the landed loop
##     (`fetch_evaluate`: its entry's halt-bits clear is a no-op because the entry returns first
##     when they are set);
##   - the first pull at relative depth zero — the original's walk end — cuts the evaluation: the
##     pull takes the word the original took, the pending pair's sign word under the caller's
##     return address, the cell stores after the cut are held back (the original's walk never
##     runs them), and the loop returns at the cut mark, which the entry clears before it
##     answers. A call whose evaluation ends on its own (the halt bit) returns the accumulator
##     word the original's RTL loaded.
##   - the answer the entry hands back is the walk's exit A only while one operand pair is
##     pending: the recorder seats calls mid-evaluation and ends its walk at the first pull past
##     the entry, and at a pending depth of two or more that exit word sits at the entry stack
##     top, below the pairs the earlier operators of the same expression pushed — the anchor scan
##     reads the first pending pair only, and the stack below the entry holds stale pairs of the
##     same shape, so no WRAM, ROM or bound-register signal reaches it. The rows therefore carry
##     no return compare (port-202's shape): the whole-exit-WRAM compare and the hardware stores
##     hold the exactness, and the returned word stays the depth-one model above.
## Nothing here is wired into the playthrough: the set-aside arms keep their engine stops, and
## only the recorded-call check drives this folder.
extends "res://engine/pass/vm_fetch.gd"


# ---- the evaluation this folder seats ---------------------------------------------------------------------

const CALLER_STACK_SPAN := 0x1F40          # the operand stack's scratch base: the span of the stack
	                                       # page below every recorded entry (its stores are the
	                                       # check's excluded stack span, like the original's pushes)
const CALLER_DATA_BANK := 0x7E             # the bank every fetch call's tables read in (the entry DB)
const CALL_ENTRY_BANK := 0x8C              # the bank the evaluator's callers run in
const FETCH_JSL := 0x8CEE44                # the evaluator's entry every caller JSLs
const PENDING_SIGN_BACK := 6               # the pending pair's sign word: the two bytes under the
const PENDING_SIGN_HIGH := 5               # caller's return address (the pair sits directly below it)

static var _call_returns: Array = []       # the return addresses of the evaluator's JSL sites
	                                       # (each site's last byte, what the caller pushed)

var _cut_marked := false                   # the walk's cut: set by the pull that ends it
var _cut_word := 0                         # the word that pull took (the pending pair's sign word)


## The caller's return address of the evaluation this call sits in: the highest triple on the stack
## page whose word names one of the evaluator's JSL sites (the pushed return is the site's last
## byte, so the site list is read from the gated ROM at first use and kept). Zero when no triple
## names a site.
func _call_anchor() -> int:
	if _call_returns.is_empty():
		var sites: Array = []
		var at := rom.find(0x22)
		while at >= 0:
			if rom[at + 1] == (FETCH_JSL & 0xFF) and rom[at + 2] == ((FETCH_JSL >> 8) & 0xFF) \
					and rom[at + 3] == CALL_ENTRY_BANK:
				sites.append((CALL_ENTRY_BANK << 16) | ((at & 0xFFFF) + 3))
			at = rom.find(0x22, at + 1)
		_call_returns = sites
	for p in range(0x1FFF, 0x1F01, -1):
		if rd8(p) == CALL_ENTRY_BANK:
			var word := rd8(p - 2) | (rd8(p - 1) << 8)
			if ((CALL_ENTRY_BANK << 16) | word) in _call_returns:
				return p
	return 0


## The word the original's walk-end pull took: the pending operand pair's sign word, the two bytes
## under the caller's return address (the pair was pushed directly below it). Zero when no anchor
## is on the stack.
func _pending_sign_word() -> int:
	var anchor := _call_anchor()
	if anchor == 0:
		return 0
	return rd8(anchor - PENDING_SIGN_BACK) | (rd8(anchor - PENDING_SIGN_HIGH) << 8)


# ---- the cut: the original's walk end ---------------------------------------------------------------------

## One operand word pulled off the evaluation's stack: at relative depth zero the pull is the
## original's walk end — the word it took is handed back as the cut, the mark stops the loop, and
## every later cell store of the aborted operator is held back (the original's walk never runs
## them). Above depth zero the pull is the landed pull unchanged.
func fetch_pop_word(evaluation: Dictionary) -> int:
	if int(evaluation.get("depth", 0)) == 0:
		_cut_marked = true
		_cut_word = _pending_sign_word()
		errors.append("leaves_c: the walk's cut (the stack rose past the entry)")
		evaluation["depth"] = -1
		return _cut_word
	evaluation["depth"] = int(evaluation["depth"]) - 1
	return super(evaluation)


## One operand word pushed: the pair count the cut rule reads.
func fetch_push_word(evaluation: Dictionary, word: int) -> void:
	evaluation["depth"] = int(evaluation.get("depth", 0)) + 1
	super(evaluation, word)


## A cell store while the cut holds: held back — the original's walk ended before the operator
## that would store it ran its stores.
func fetch_set_word(bus: int, word: int) -> void:
	if _cut_marked:
		return
	super(bus, word)


func fetch_set_byte(bus: int, byte: int) -> void:
	if _cut_marked:
		return
	super(bus, byte)


## The RNG step: the recorded-call harness seats the draws of the row (its generator seam), and
## the landed operators go through the host's own native step otherwise.
func random_draw(site: int, rotate_in: bool) -> Dictionary:
	if draw.is_valid():
		var value := int(draw.call(site)) & 0xFFFF
		return {"value": value, "add_one": false, "overflow": false, "state": []}
	return super(site, rotate_in)


## The compare operators, sequenced as the original's arms run them: the below family (pushed minus
## current) parks the current side's half in $10 BEFORE its pulls — the original's arm stores it
## ahead of its first PLA (`LDA $04; LDX $02; BMI; TDC; STA $10` — the branch tests the flag LDX
## set from the low word, the landed pair rule), so a walk the cut ends mid-arm still leaves it
## written — and the pulled half in $0C after them; the above family parks the pulled value word in
## $0E and both halves after the pulls (nothing of it runs before the first pull, a cut there keeps
## them all held back). The answer is the top bit of the 32-bit difference (the low word's borrow
## folded in), inverted for the not-forms.
func fetch_op_compare(evaluation: Dictionary, pushed_side: bool, invert: bool) -> void:
	var cur_hi := fetch_pair_high(fetch_word_at(FETCH_SIGN), fetch_word_at(FETCH_ACCUM))
	if pushed_side:
		fetch_set_word(FETCH_CMP_SUBTRAHEND_HI, cur_hi)
	var popped_sign := fetch_pop_word(evaluation)
	var popped_word := fetch_pop_word(evaluation)
	var pop_hi := fetch_pair_high(popped_sign, popped_word)
	var a_hi := pop_hi if pushed_side else cur_hi
	var b_hi := cur_hi if pushed_side else pop_hi
	var a_lo := popped_word if pushed_side else fetch_word_at(FETCH_ACCUM)
	var b_lo := fetch_word_at(FETCH_ACCUM) if pushed_side else popped_word
	if pushed_side:
		fetch_set_word(FETCH_CMP_MINUEND_HI, a_hi)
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


# ---- the shared shape of every entry ----------------------------------------------------------------------

## The entry of an operator head: run `the_operator`, then answer as the original's walk does —
## the halt bits set answer the accumulator word (the loop head exits straight to the RTL),
## otherwise the rest of the evaluation runs through the landed loop until its own end or the
## walk's cut.
func _head_answer(evaluation: Dictionary, the_operator: Callable) -> int:
	the_operator.call(evaluation)
	if _cut_marked:
		errors.erase("leaves_c: the walk's cut (the stack rose past the entry)")
		return _cut_word
	if fetch_byte_at(FETCH_HALT_BITS) != 0:
		return fetch_word_at(FETCH_ACCUM)
	var answer := fetch_evaluate(evaluation) & 0xFFFF
	if _cut_marked:
		errors.erase("leaves_c: the walk's cut (the stack rose past the entry)")
		return _cut_word
	return answer


## The evaluation an entry seats: the scratch operand stack, the fetch bank, the carried high
## byte, and the pair depth zero (the pending pairs below it are the ones whose pull ends the
## walk).
func _seat_evaluation(carried_high: int) -> Dictionary:
	return {"stack_top": CALLER_STACK_SPAN, "data_bank": CALLER_DATA_BANK,
			"result_high": carried_high & 0xFF, "depth": 0}


# ---- the entries: one per head, the doc form the census reads ---------------------------------------------

## 8C:EE4A - the evaluator's loop head: the halt bits in dp $8A decide — set, the evaluation is
## over and the accumulator word (dp $02) is the answer the RTL loads; clear, the next operator
## byte comes off the cursor, its halt bit rotates in, and the table dispatch runs it, the loop
## answering the same way at its next turn.
func fetch_head_loop(carried_high: int) -> int:
	var evaluation := _seat_evaluation(carried_high)
	if fetch_byte_at(FETCH_HALT_BITS) != 0:
		return fetch_word_at(FETCH_ACCUM)
	var answer := fetch_evaluate(evaluation) & 0xFFFF
	if _cut_marked:
		errors.erase("leaves_c: the walk's cut (the stack rose past the entry)")
		return _cut_word
	return answer


## 8C:EEBC - the word literal: a word off the stream at the cursor (the cursor two on) becomes the
## accumulator, the sign word clear.
func fetch_head_word_literal(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_stream_word(e, 0x0000))


## 8C:EEC9 - the logical not: the accumulator word is one when it was zero, else zero.
func fetch_head_logical_not(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), fetch_op_logical_not)


## 8C:EEF2 - the subtract: the popped word less the accumulator (the popped sign word drops
## first), the difference the new accumulator.
func fetch_head_subtract(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), fetch_op_subtract)


## 8C:EEFC - the add: the popped word plus the accumulator (the popped sign word drops first),
## the sum the new accumulator.
func fetch_head_add(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), fetch_op_add)


## 8C:EF06 - the shift left: the popped word shifted left by the accumulator word's count (a zero
## count discards it), the popped sign word the new one.
func fetch_head_shift_left(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), fetch_op_shift_left)


## 8C:EF17 - the shift right: the popped word shifted right by the accumulator word's count —
## logical while the popped sign word is zero, arithmetic (ones shifted in) when it is set.
func fetch_head_shift_right(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), fetch_op_shift_right)


## 8C:EF3D - the equal test: one when the popped word equals the accumulator, else zero (the sign
## word clears either way).
func fetch_head_equal(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_equal(e, true))


## 8C:EF54 - the not-equal test: one when the popped word differs from the accumulator, else zero.
func fetch_head_not_equal(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_equal(e, false))


## 8C:EF6B - the below test: the 32-bit compare of the popped pair against the current one,
## pushed less than it — one or zero, the halves parked in the compare scratch as the original
## leaves them.
func fetch_head_below(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_compare(e, true, false))


## 8C:EF8E - the not-below test: the pushed side's 32-bit compare the other way — one when the
## pushed pair is not below the current one.
func fetch_head_not_below(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_compare(e, true, true))


## 8C:EFB1 - the above test: the current pair's 32-bit compare against the popped one — one when
## the current one is above (or equal), the halves parked as the original leaves them.
func fetch_head_above(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_compare(e, false, false))


## 8C:EFD6 - the not-above test: the current side's 32-bit compare the other way — one when the
## current pair is strictly below the popped one.
func fetch_head_not_above(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_compare(e, false, true))


## 8C:EFFB - the bitwise or: the popped word OR the accumulator.
func fetch_head_or(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_combine(e, 0))


## 8C:F004 - the bitwise and: the popped word AND the accumulator.
func fetch_head_and(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_combine(e, 1))


## 8C:F00D - the bitwise xor: the popped word XOR the accumulator.
func fetch_head_xor(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_combine(e, 2))


## 8C:F016 - the either test: one when either the popped word or the accumulator is non-zero.
func fetch_head_either(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_logical(e, false))


## 8C:F02B - the both test: one when both the popped word and the accumulator are non-zero.
func fetch_head_both(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_logical(e, true))


## 8C:F057 - the random word: the named RNG draw (the row serves its recorded draws) is the new
## accumulator, the sign word clear.
func fetch_head_random_word(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_random_value(e, 0, false))


## 8C:F062 - the slot claim: the slot cursor's word is the new accumulator, and the slot's flag
## word, when free, is taken.
func fetch_head_claim_slot(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), fetch_op_claim_slot)


## 8C:F127 - the push: the accumulator word and then its sign word go onto the operand stack (the
## sign word lands on top).
func fetch_head_push_value(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), fetch_op_push_value)


## 8C:F21D - the table-A word: the word at the direct-indexed table A (bank $7E's $2834) at the
## stream's index is the new accumulator, the sign word clear.
func fetch_head_table_a_word(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_load_word(e, false, 0x0000, FETCH_WORD_TABLE_A))


## 8C:F235 - the table-B word: the word at the direct-indexed table B (bank $7E's $2258) at the
## stream's index is the new accumulator, the sign word clear.
func fetch_head_table_b_word(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_load_word(e, false, 0x0000, FETCH_WORD_TABLE_B))


## 8C:F250 - the fixed-point product: the popped word times the accumulator word, both normalised
## to their magnitudes and the product negated when an odd count of them was negative, kept
## byte-truncated exactly as the original's byte adds are (the entry sits three bytes into the arm,
## its counter-loading prologue already run: the count starts at zero).
func fetch_head_fixed_product(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), fetch_op_fixed_product)


## 8C:F321 - the slot word: the word beside the leader's slot (the $0F40 cell) is the new
## accumulator, the sign word clear.
func fetch_head_slot_word(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_state_word(e, FETCH_SLOT_WORD))


## 8C:F32B - the second slot word: the word at the $0F42 cell beside the leader's slot.
func fetch_head_slot_word_alt(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_state_word(e, FETCH_SLOT_WORD_ALT))


## 8C:F335 - the leader's slot word: the leader's own slot word (the $0F44 cell).
func fetch_head_leader_word(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_state_word(e, LEADER_SLOT))


## 8C:F33F - the leader's mark word: the leader's slot word, the non-zero one XOR the two fixed
## words the original folds through, else zero.
func fetch_head_leader_marked(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), fetch_op_leader_marked)


## 8C:F35D - the leader match: one when the leader's slot word equals the word beside the leader's
## slot, else zero.
func fetch_head_leader_match(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), fetch_op_leader_match)


## 8C:F38F - the state word: the run's first state word (the $0B19 cell) is the new accumulator,
## the sign word clear.
func fetch_head_state_word(carried_high: int) -> int:
	return _head_answer(_seat_evaluation(carried_high), func(e: Dictionary): fetch_op_state_word(e, FETCH_STATE_WORD))
