# README — the event VM's fetch evaluator (pass/vm_fetch.gd, mission port-065)

The fetch evaluator 8C:EE44 — the byte-program interpreter that evaluates an operand expression for the
event VM's opcodes — as readable native logic. The port-041 block transcription this replaces is kept
byte-identical at `native/checks/reference/pass/vm_fetch.gd` (md5 3b6339c02d77ff83fb5f304afc167196,
beed6c6). The differential that proves the rewrite run for run is `native/checks/fetch_check.py`
(1400/1400 cases PASS — every operator code in both table halves, 800 random multi-operator programs,
page-crossing cursor placements; compared: every written cell, every I/O row, every named event, every
stray read, the exit A/X/Y/S, and the refusals by name).

## What it is

The VM evaluates an operand expression by walking a byte program whose cursor is the word at dp $82 with
its bank at dp $84. Each byte is an operator code: the low 7 bits pick the operator through the ROM
table at 8C:F442 (indexed by the code's double — the dispatch's `TAX` of the doubled code), and the top
bit is the halt bit: the operator that carries it ends the expression. The evaluated value is the
accumulator word at dp $02 (with its sign word at dp $04, the high half of a 32-bit value), which the
evaluator returns in A; the operand stack is the original stack page below the entry S. The halt bits at
dp $8A are the loop latch: the entry clears them and every operator rotation shifts its own halt bit in;
the loop returns when they go non-zero.

The operators: immediates (a 4-bit literal from the code's low nibble, three ranges), stream literals
(byte and word, plain and sign-forced), logical not / complement / negate, add / subtract / the 32-bit
comparisons, the two shifts, equal / not-equal, the bitwise combiners, the two logical tests, the raw
word, the tick advance, the text call, the two random draws (the named RNG events), the slot claim, the
run/table loads and bit tests, the fixed-point product, the quotient, the run clock and flag words, the
slot / leader / state words, the peeks, and the two modal callees (the shop ring and its sibling). Every cell the original owns is read
and written at its own address, lazily — only on the paths the original touches it (the read-set law).

The dispatch is data-driven on the operator byte: the table word at 8C:F442 + (code << 1) selects the
arm (`match handler:`); no code dispatches on an instruction address.

## The entry (port-078: values in, values out)

`land_fetch(stack_top, data_bank, index_x, index_y, dispatch_high) -> Dictionary` — the entry point. vm_adapter.gd
`fetch` calls it; this file touches no CPU register.

- inputs (named parameters): `stack_top`, where the operand stack's first pushed byte lands (the caller's
  S below the three bytes its JSL left); `data_bank`, the bank the opcode runs on (DB80_OPS: $80, else $7E);
  `index_x` / `index_y`, the index bytes as the VM loop holds them (the dispatch's double of the code; the carried
  index); `dispatch_high`, the dispatch word's high byte. The cursor stays in dp $82/$83/$84 (the adapter's
  `ptr_lo` / `ptr_bank`), the seated WRAM read set is the host's.
- returns (named values): `word`, the evaluated word (the original's `LDA $02` at its return — the adapter's
  `v`); `index_x` / `index_y`, what the last operator leaves (8-bit through the return — the loop's
  `SEP #$30`); `stack_after`, the stack pointer on return (the entry top with the JSL's three bytes popped; on a
  refusal as the operator left it, the bytes its handler already pushed stay). The cursor cells advanced (the
  adapter re-reads dp $82..$84) and the WRAM cells / I/O rows / RNG draws the operators wrote are the host's.
- the adapter no longer pushes the JSL's three scratch bytes: no operator reads them, and pass_check's compare of
  written cells, I/O stores and events reads 0 differences without them (port-078 receipts a1/; fetch_check
  takes stack bytes below the entry S as scratch).
- the register entry the checks use, `v_run(entry)` (A / X / Y / S / DB in, A / X / Y / S out), is the test-side
  adapter `native/checks/fetch_adapter.gd` (loaded by fetch_check.py's drivers only; nothing under native/engine or
  native/poweron loads it). It also keeps the original's wide-register state (m8 / x8 false) the draw arms need.
- port-079: vm_adapter.gd `fetch` sets no host register; it calls `land_fetch(FETCH_OPERAND_STACK, data_bank,
  dispatch_high)` with the operand stack's fixed top on the stack page, and the far jump and cross-seam calls take
  their inputs as arguments. The evaluator keeps no member either: one evaluation's state (`stack_top`, `data_bank`,
  `result_high`, the high byte of the last value an operator computed) is a Dictionary `land_fetch` makes and every
  operator takes as its first argument. fetch_check.py prints the recorded exit X / Y as a diagnostic
  (`diag exit_index_registers_not_modelled`); the diff mode compares A, cells, I/O, events and errors.
- 0 measure lines in this file; the `func` line of the entry is counted by the census as a code line only.

## Set-aside manifest

Nothing is set aside. The file's one routine is the entry 8C:EE44 plus the blocks reachable from it
through the operator table; the coverage receipt (../../.local/share/evermore/v3/receipts/port-065/cov/,
counted in this file's own dispatch loop, keyed by block pc) shows its dispatcher runs it in all three
sessions (the default demo 141530 block runs, the banked High inputs in-vhi1 141337 and in-vhi2 141488):
180 blocks in the file, 86 run (the same 86 in every session), 94 never run — every one of the 94 an
untaken table branch of the kept evaluator, rewritten readable like any other branch, verified by the
differential alone. `native/checks/reference/setaside/` holds nothing from this file.

## The named stops (arms no transcription holds)

The text-call arm now calls `text_choose` in `text_hosts.gd` (port-162). It passes the default text record
and the selected-answer index; the returned answer replaces the accumulator and clears the sign word.
The block reference retains its historical unresolved callee; it is not the choice implementation.
- `stop("fetch operator: the callee %06X is not transcribed")` — the modal arm 5B → 8E9EBE at 8CF405, after
  its preamble (the argument word at $05A7, the header at $98, the selector from the callee-index word at
  $0E6E, the bank dance, the return frame). A zero selector returns 0 without the callee, exactly as the
  original. Earlier text called both arms audio calls; they are not.
- port-170: the arm 5A → 8E9FA8 at 8CF3BE is the shop ring's entry. After the same preamble it hands the
  evaluation to the runner's `run_story_shop` (the ring engine's `shop`, `engine/ring/ring.gd`), then
  drops the ring's return frame (RTL), pulls the bank (PLB at 8C:F3C2) and decodes the modal result word
  $05A9 into the accumulator: bit 5 gives 1, bit 4 gives 2 (the refused purchase), else 0. The
  selector table 8C:E77C is indexed by the shop's price-class bits at $0E6E, which VM opcode 89 fills.
  Without a runner hook (the headless tests) the arm stops by name as before.
- `stop("fetch operator %02X: the idle spin at 8CF440")` — the table's idle entry (codes 19, 2F,
  5D-5F): the original spins there forever; the rewrite names the spin at its name.
- `stop("fetch operator %02X: handler %06X not transcribed")` — table words whose handlers leave the
  file for callees no transcription holds (the coverage receipt names them; none runs in any session).
- the 200000-block guard under its own name (`stop("fetch evaluator: entry %06X is not the fetch entry")` is the
  test-side adapter's).

## Dropped labels

The readable code keeps no `lbl()` rows. The labels this file's blocks carried are operator-table
addresses inside the evaluator; the text-call entries (8C:A960 / 8C:B2F2) and the text-call returns are
NOT among them — they live in other files; the text-choice arm calls the readable text host.
The dropped-label list is in the receipts (rewrite/fetchdiff/ with the differential's job).

## Notable exactness (all verified by the differential)

- the operators run under `REP #$30`: their cursor advances (`INC $82`) are 16-bit word increments
  (the carry lands in the cursor's high byte, never wrapped at the page), while the main loop's
  code-byte advance is the 8-bit page-local `INC $82` with its explicit `INC $83` borrow.
- code and stream bytes come off the bus (`rd8`/`rd16`): bank 8C's low half mirrors WRAM, and the
  original's `LDA [$82]` sees the same.
- the RNG draws rotate in the halt-bits word's shifted-out bit (the dispatch's `ROL $8A` consumed the
  code's own halt carry before the handler runs).
- the 32-bit comparisons park their halves in the multiply pair's scratch cells ($0C the minuend's,
  $10 the subtrahend's high half; the above family parks the pulled word at $0E) — the next operator
  reads them back.
- the fixed product's negate arm, when the accumulator's sign word is zero, runs the dance with the
  loaded zero instead of the accumulator — the original's branch, kept as written; its odd count
  negates the packed pair before the final byte swap; its first byte add folds the dance's `REP #$21`
  carry in.
- the quotient's divisor normalisation is a cell write (the original's `STA $02`); the dividend's never
  is; the index register leaves with the negation parity.
- a shift by sixteen or more empties the word (GDScript masks its own shift counts, so the loop-free
  form only holds under sixteen).

## Checks

- `python3 native/checks/fetch_check.py diff --receipts <dir> [--cases N]` — the differential
  (this run: 1400 cases, PASS; `native/checks/test_fetch_check.py` — 18 passed).
- `python3 native/checks/engine_parse_check.py` — PASS (namespace findings 0, parse failures 0);
  the Godot reflection scan reports 41 overrides, the same 41 as master beed6c6 (none new).
- held-out: a fresh `--entropy High` session (chain-hi + demo-hi, recorded this run), `native_records.py run` then
  `demo_picture_check.py check` on this tree and on a `git archive HEAD` master tree: wram.bin and events.jsonl
  byte-identical (md5 591da302…, 7c3c5cd2…), check output identical (`a1 frames 3485 exact 1601 wrong 1884
  first_wrong 2719` on both) — the same result as master gives on that session.
- the recorded fetches (a1): `python3 native/checks/fetch_check.py capture --out DIR [--entropy High]`
  records an oracle session with `vm_demo_check.py`'s own recorder (imported unchanged; the capture's
  `calls_md5` / `units_md5` equal that tool's) and also single-steps every 8C:EE44 call from entry to return
  (`fetch-units.jsonl`: entry registers, read set with values, written cells, I/O stores, events).
  `fetch_check.py check --cap DIR --receipts R` runs this file's evaluator (`land_fetch`, through the adapter's `v_run(0x8CEE44)`) on every
  recorded fetch from the recorded registers and read set only, and compares per fetch: A, X, Y and S on
  return, every written cell (set and value, the operand stack below the entry S excluded), the I/O rows,
  the named events; a read outside the recorded set fails the fetch by name. This run: default session
  302/302, `--entropy High` session 302/302, 0 unrecorded reads. The demo's fetches draw no random number
  and send no sound (0 events in both sessions) — the RNG arms are covered by the differential only.
  `fetch_check.py negatives` shows the comparison bites: poisoned expectations (result, written value,
  dropped / added write, stack pointer) and a read set without the cursor cell are all rejected; the
  one-token mutation `(code & 0xF) | base` -> `0xE` in a private export fails 62/302 fetches on each session
  (`--native-dir` replays another tree). The unchanged `vm_demo_check.py units|check` replays (0 mismatches)
  do not run this file's evaluator (its VM is `engine/vm/vm.gd`); they stay as the VM-side control.
- `python3 native/checks/demo_segment_check.py run --native --frames 6581` — 6581/6581, zero wrong
  frames; `python3 native/poweron/measure.py --json --frames 6581` — value 6581 (a2).
- the census (measures/port_readable.py's rules): 728 code lines, zero CPU-model lines, no register-named
  identifiers (port-078: the two seam functions are gone).

port-075: the adapter no longer copies X / Y after the call into VM registers (there are none); the evaluated word
is the only value it takes back. port-078: the index registers are no longer set on the pass host except Y (the
carried index, one boundary line), and A / X are not written at all.
