# native/engine/vm — the event VM, native, on a pass clock (port-009)

What is here: the engine's event VM as a native runtime with state and a clock, running the two threads that run the
title (the director and the strike flicker) from their ROM programs, and the instruments that prove it op for op
against the oracle. It draws nothing: every effect that leaves the VM is a named event.

## Files

    vm.gd           class TitleVM: sparse WRAM image, slot table, queue, allocator, scheduler pass, fetch evaluator
    handlers.gd     the opcode handlers (table by opcode); engine calls are events, VM-visible cells are real
    test_vm.gd      headless job runner and self-tests (usage in the file header)
    test_vm_shift.gd  the fetch shift operators' vectors (28/29, read off the ROM's own arms) and a job mode that
                    reports which operand forms a run actually exercised; diagnostic, decides nothing
    README.md       this file

Outside the engine:

    ../importer/title_program.py   reads the thread entries, the program spans, the handler-table entries and the two
                                   bit-mask tables from named ROM sites into the gen root (private; never in the repo)
    ../checks/title_vm_check.py    capture (oracle), check (native against captures, negatives)
    ../checks/test_title_vm.py     second method: an independent Python model, run against the GDScript on random
                                   synthetic programs, plus importer refusal tests

No ROM byte, no program byte and no cell value is in the repository. `vm.gd` and `handlers.gd` hold the algorithm.

## Screen-engine calls and suspension

The runner enables `defer_engine_calls`: the screen-pause handler suspends its
current scheduler pass. `resume_pass` continues that slot without advancing the
pass clock. Synthetic check jobs keep the immediate handler path by default.
The fade-out handler writes the shared brightness target latch; it does not run
a scene-specific fade. Sprite-upload and object-property effects remain named
events. Scene change emits its operands and suspends for the incoming loader;
the candidate does not claim that loader is implemented. The event log names
this incomplete boundary rather than reporting a successful demo VM replay.

## The clock

`run_pass(frame)` is one frame-logic VM pass: the pass clock ($0B19/$0B1B) is incremented, then the scheduler walks
the slot queue ($2F28) once. The host decides on which frames a pass happens. At check time the pass frames are the
oracle's (an exec arm on the scheduler entry 8C:D3E2), a measurement input like the joypad; the runtime has no oracle
access. A slot in state 2 runs ops until a handler returns carry clear (yield 3A, wait A7/A8, call 29/B3, end 00); a
slot in state 4 (timed wait) runs when the pass clock has reached its target.

The VM pass flags are NOT the object-runner pass flags. Over f1601..2100 the two sets have the same size and differ on
39 frames in each direction (printed by the check as `vm_pass_vs_runner`); the director's ops on frames without a
runner entry are counted next to it. The runtime uses the VM's own flags.

The oracle stops report the frame counter at the stop. An engine call inside a pass can cross an NMI, so some ops
carry a stop frame later than their pass-entry frame: the first pass (it holds the sound opcodes 33 and 86) has stops
from f422 to f506, and 39 later director ops sit in palette-fade passes whose stop frame is one past the pass entry. The check compares the pass-entry frame (the frame the
native pass runs on, `pass_frames_equal`) and prints the halt-frame count next to it (`halt_frames_equal`).

## Threads and entry state

Both entries are read from the ROM directory, not typed in: the root thread (93:800C, a word and a byte) and the zone
thread (the 5-byte table at 93:801B, entry = the scene index, 97 for the title). The allocator's pointer law (8C:D2FD)
turns (word, byte) into a program pointer. The root thread (cell $28FC) runs 4 ops and ends; the zone thread (cell
$294B) is the director; the director calls a boot child (cell $28FC again) in its first pass and spawns the flicker
(cell $28FC, f1635) with the asynchronous call. Slots are cells in the WRAM image like in the game: the allocator picks
the first slot with state 0 from $28FC in steps of $4F.

## What the handlers do with the engine

Real (VM-visible cells): the variable pages $2258 and $2834, slot-local words, the bit-set opcode, the wait state, the
slot queue, calls and ends, the argument park $0E82.., $0F3E (fade nesting), $0B29, $0B83, $0B8B, $0106, $243B,
$23DB, $23D9, $0341 and the object reference count at +$3E.

Events (stable names, arguments in fetch order): `cell_list_limit [list, limit]` (opcode 5C, 8C:E1CC -> 90:A372, the
banked ledger name "sound" is wrong for this use), `object_position_call` / `object_position_set` (43), `object_gate_pass`
(78), `sound_command` / `sound_select` / `sound_sequence` (86, 30, 33), `pause_call_*` (26), `object_call_CD0D` (2A, C0),
`palette_fade` (97, seven values), `object_release` (9B), `object_spawn` (B5, eight values), `object_table_call` (BA),
`screen_registers` (83), `thread_spawn` (07, 29, B3).

The object table is not ported: the engine call of opcode BA returns a handle through a replay list (`object_results`,
the handle the oracle's exec arm at 8C:E129 shows in X). The RNG draw of fetch operator 42 (called at 8C:F057) is
replayed in call order from the oracle's RNG log (state before the call, entry carry, `NativeRng.step_words`).

## The fetch shift operators and the spawn start points

The fetch evaluator's shift operators are the ROM's own (op 28 at 8C:EF06, op 29 at 8C:EF17): the operator pops the
pushed operand (the sign word first, then the value) and shifts the VALUE by the ACCUMULATOR as the count; the
result's sign word is the pushed sign word on every path. A count of 0 leaves the result at the count, that is 0.
Op 28 shifts left with a 16-bit A (count >= 16 gives 0). Op 29 shifts right logically, except when the pushed sign
word is nonzero and value bit 15 is set, where it takes the SEC/ROR arm (ones shift in at bit 15, count >= 16 gives
$FFFF). An earlier state of this file shifted the accumulator by the popped value with the operands swapped; the op
trace does not depend on the shift arms, but the object_spawn start arguments did.

That dependence is the point: the start arguments a2/a3 of `object_spawn` (opcode B5, the bolt start points) are VM
outputs. The check compares them, on every spawn pass, with the oracle's pass-exit WRAM words at dp $0046/$0048
(`start_words_equal` per draw), and two negatives must produce start mismatches: the landed swapped-operand
semantics run on the same job (N5), and a VM run paired with another session's capture (N6; a High capture is a
fresh draw per session). The vectors of `test_vm_shift.gd` are read off the ROM's arms; the job mode reports which
operand forms a run exercises (sign words, count 0, the ones-fill arm) from `vm.shift_ops`.

## Inputs: cells the VM reads and never writes

Every such cell is listed by the check (`input cell=...`) with its class:

- camera cells $2401/$2403/$2405/$2407 are written by the screen engine's publish
  (`camera_publish`, 90:9FB0..9FCD: x, x+$100, y, y+$E0). The runner's position is computed by
  `engine/screen/camera.gd`; the check independently supplies the oracle's $BF/$C1 at the pass entry
  (the check prints `camera_cells_equal_published`; the first pass precedes publication). This is the
  condition the director's long wait loop reads (f506..f1634).
- constants: cells with one value at every pass entry of the oracle run (object handles $0F40/$0F42 = the two title
  objects, screen shadows $0F82.., the object flags of those two objects, gate latches). Declared once.
- engine cells below the object area that change between passes are declared per pass from the pass-entry value.
- NAMED STOP-CLASS (unresolved): nine cells of the three objects the director creates at f1635 (flags +$10/+$11,
  +$2A, +$3E of the objects at $3DE5, $3E73, $3F01). The object engine writes them, also inside a pass; the pass-entry
  value is stale at the read. The runtime reads 0. Reads: fetch operator 92, opcodes 43 and 78, operator 45. In the
  checked runs no branch depended on them (the traces are equal), and opcode 78's interrupt path (a computed jump into
  engine code) stops the run by name instead of guessing. The object mission has to provide these cells.

A cell the VM writes shadows the engine's later writes (the image has one value per cell): a cell the engine keeps
changing after the VM wrote it would read stale. The check does not test for this.

## Opcodes

The 31 opcodes of the two threads (director and flicker, f422..2069) are ported (and the 32 demo opcodes below). An opcode without a handler stops the
run by name (`stopped.reason`). The jump family uses the engine's pointer arithmetic with the bank carry: the 16-bit
offset is little-endian and added to the pointer after the operand (the banked notes say big-endian; the oracle trace
decides).

## Checks

    python3 native/importer/title_program.py                                  # gen root: 09-title-vm/title_vm_program.json
    python3 native/checks/title_vm_check.py capture --mem --out DIR           # default draw
    python3 native/checks/title_vm_check.py capture --mem --entropy High --out DIR
    python3 native/checks/title_vm_check.py check --default DIR --default-b DIR --high DIR --high-b DIR --receipts DIR
    python3 native/checks/test_title_vm.py                                    # second method (needs godot)
    godot --headless --path native --script res://engine/vm/test_vm.gd -- JOB.json OUT.json
    godot --headless --path native --script res://engine/vm/test_vm_shift.gd [-- JOB.json OUT.json]

The High draw is a fresh draw per session (its power-on values are random): two High captures differ in their lag
frames, their director end frame and the first differing flicker op.

## Known gaps (stated, not hidden)

- The nine object-field cells above (stop-class), and every engine routine the events stand for.
- A native pass has no duration; the first oracle pass spans f422..f506 at its stops.
- The VM's pass frames come from the oracle at check time; deriving them needs a cycle-level CPU model.
- Fetch operators the two programs never use (multiply, divide, text-runner, flag-check) are not ported: they stop the
  run by name.

## The attract demo's opcodes (port-032)

The 32 opcodes the attract cycle runs (f2540..6600) beyond the title's set are transcribed into `handlers.gd`
(`_demo`) from the handlers the table at 8C:ECBE names: 14 17 1C 2E 3C 3D 3F 42 47 51 55 5D 62 6D 6E 6F 74 75 76
77 7A 82 91 95 9A A2 A3 A5 A6 AB BF C2. They work on the original cells: the variable page, the entity fields
(+$22, +$66/+$68, +$88/+$8A, the position cells +$1A/+$1C read by the move opcodes), the slot words, the argument
park $0EA4/$0EAE, the record table $034D + n x $2C (opcode 47 through the hardware multiplier), and the direct-page
scratch cells the handlers write ($02, $06/$0A/$0C, $08, $12, $26/$28/$2E, $44..$4C, $8E).

Register model (superseded by port-075, below): `vm.ra/rx/ry` were A/X/Y as the transcription left them.
A JSL into engine code is a named host event (`vm.host(target, keys)`, names in `HOST_NAMES`) whose arguments are
the registers and direct-page words the handler set up for that call (the keys); X/Y values the fetch evaluator
leaves behind are not modelled and never compared. The callee's declared result comes back through
`vm.host_results` in call order: A/X/Y after the return, and the declared result cells (8C:B051 leaves the record's
flag word +$12, which opcode 47 ORs its flag into). Opcode AB (JML 80:84C9) leaves the VM: event `far_jump`, the
VM suspends with `far_jump`. The calls opcodes A3/A5/A6 use the allocator 8C:D2FD exactly (`slot_alloc_dp`, the
bank byte with both carries); their thread_spawn event is informational.

Operand shapes against the banked ledger (gdvm/semantics.gd): the disassembly wins where they disagree:
47 reads five bytes (the record index, then four; ledger four), A2 reads word, word, fetch, fetch (ledger one word),
A3 one byte (ledger byte, word, byte), A5 one byte (ledger word, byte), C2 three bytes (ledger byte, word); the
ledger's `fp` is one fetch stream followed by STA $4C / TAY (8C:F08F), not a word pair; 14 stores a byte (SEP #$21).

Script bytes: `../../importer/vm_scripts.py` walks the scripts statically from the ROM's own entries (the root
thread 93:800C; the zone threads of the scenes named by the directory header words 93:8006 and 93:8002, the words
the engine loads into $0ADB at 80:B3DA and 80:8C78; every scene of an opcode-22 instruction the walk meets) and
follows every jump and call target (07, 29, B3, A3 through the call directory 93:8000, A5/A6). The resource
(`32-demo-vm/demo_vm_scripts.json`, gen root only) also carries `instruction_starts` and the ROM tables the
handlers read (the definition words 8E:B55A at every static index, the sub-mode table 8C:EAE7, the call
directory words). Opcodes without a known operand shape end their path by name (`unwalked`).

Check: `../../checks/vm_demo_check.py capture` records every call of the 32 opcodes from one --accurate oracle
session (exec arm at the dispatch 8C:D494; the handler single-stepped; each store of its own code decoded and read
back; engine callees and the fetch evaluator run to their return under a temporary arm); `check` replays every
call through `test_vm.gd` (job mode `calls`, the call's bank-$7E image as the base) and compares the exit pointer,
the carry, the written cells (values and set; the pointer cells $82..$84 excluded), the I/O stores and the host
events. The replay is per call: the scheduler states 6/8/10/12 opcode 2E sets are not run by `run_pass`.

    python3 native/importer/vm_scripts.py [--out DIR]
    python3 native/checks/vm_demo_check.py capture --out DIR [--entropy High]
    python3 native/checks/vm_demo_check.py check --cap DIR [--cap DIR ...] --program FILE --receipts DIR
    ~/.local/bin/pytest native/checks/test_vm_demo_check.py --basetemp DIR

## The demo opcodes' engine hosts, native (port-040)

With `native_hosts` set (job key `native_hosts`, the gated ROM path `rom` and the calls' bank-$7F images
`images7f`), `vm.host()` still emits the named event with its keys, then runs the callee natively through
`../vmhost/host.gd` (`HOSTS`: the ten hosts of the demo opcodes and five more logic callees) over the VM's memory:
no recorded result is fed for them, and each native call is reported in the call's `host_calls`. Only the
presentation services (90:94B0, 8C:B051, 8C:B1AC, 8C:A198, 80:85D8) are fed from `host_results`, now with their
recorded P (the carry, `vm.rc` until port-075). `vm_demo_check.py check` prints the fed set by name with its values (receipt
`<tag>.fed.txt`); `--fed-hosts` restores port-032's form. The capture single-steps the host calls with port-033's
Stepper (units.jsonl) and keeps each call's bank-$7F image.

## port-075: no register mirrors (the VM's state and its host calls as named values)

The VM no longer keeps the 65816's registers: `vm.ra / rx / ry / rc` are gone (the reference copies of the landed
files are `native/checks/reference/vm/vm.gd`, `.../vm/handlers.gd`, `.../pass/vm_adapter.gd`).

- A handler's engine call is `vm.host(target, inputs, cells) -> results`: `inputs` holds the values the handler hands
  the callee by role (`{"amount": a, "object": obj}`), `cells` the direct-page cells the callee reads. handlers.gd
  `vmx_CALL_INPUTS` names, per target, the column of the original's call each role travels in (the callee's calling
  convention); `vm.vmx_call_columns` emits the named event in those columns, so `vm_demo_check.py` compares every
  host event with the recorded A / X / Y / dp words exactly as before. `vmx_CALL_RESULTS` names the results a handler
  uses (8F:B045's created object, 8C:B051 / 8C:B1AC's record, 80:85D8's word); `host()` returns them by role, from
  the native host's live results or from the recorded call.
- `vm.vmx_dispatch_word` is the dispatch's table offset (2 x opcode); `vm.vmx_carried_index` the index word the far
  jump (opcode AB, a JML straight from the dispatch) hands 80:84C9 and through it the main loop: the harness sets it
  from the recorded call, the pass adapter from the pass host's CPU at that call (K2, partner chain/runner.gd).
- engine/vmhost/host.gd `run_for_vm(vm, target, op, draws, inputs)` runs the readable routine with the handler's
  inputs (`vmx_run_routine`); only 8F:B045 (objpass.gd's seam: X the created object) and 80:84C9 (the far exit's
  CPU state) keep a register exchange, both listed below. The unit replays' register entry seams (h_XXXXXX) moved to
  the harness side: engine/vmhost/test_vmhost_seams.gd (test_vmhost.gd loads it; nothing under native/engine does).
- pass/vm_adapter.gd: each opcode's values are locals (the object, the property, the selector, the operand); the
  cross-fence register seams it still calls get exactly the registers the callee reads, set right before the call,
  and nothing is read back into VM state (the only result read is the text hosts' record in Y).
- The fetch evaluator's accumulator in vm.gd `_fetch_eval` is `value`; title_vm_check.py's neg5 anchor text follows
  the rename (the same planted swap).

Seams deleted or moved: host.gd h_8FA8E4 h_8FC266 h_8FAA33 h_8FAA84 h_8FCCE2 h_8FC03A h_8FDE42 h_8CA144 h_90A372
h_90A2A7 h_8CD0B8 h_8CC906 h_8CC920 moved to test_vmhost_seams.gd (harness-only callers); host.gd `_call_record`
deleted. Nothing is set aside.

Strict lines left in the fence (census rules of the lead's spike S188), each a boundary (K1 frame push / RTL of a
call into another fence, K2 register marshalling at a cross-fence call; partner = the function on the other side)
or left (a diagnostic):

Empty since port-079: no engine line works a 65816 register, flag, stack or instruction any more (native/checks/register_census.py: measure 0 and strict 0 in every file). The rows this manifest listed were deleted, moved to the harness side (native/checks/cpu/ register-file overlays, test_*.gd adapters) or became plain calls with named arguments and returned values.


Left, and why: the fade's two dp-indirect-long reads. Port-078: the fetch evaluator is entered by values
(pass/vm_fetch.gd `land_fetch(stack_top, data_bank, index_x, index_y, dispatch_high)` returns the word, the index
bytes and the stack pointer on return; its register entry `v_run` is the test-side adapter checks/fetch_adapter.gd);
pass/vm_adapter.gd `fetch` keeps four boundary lines (rows above); the pass VM host's two unit-entry seams
h_8FC279 / f_8085D8 and PASS_ENTRIES are deleted (no run reached them through `run_host`; the VM bridge runs both
targets). `vm.rdp` (the direct page, 0 in every recording) keeps its name.

Round two (review of port-075): the handler's continue / leave result is `vm.vmx_continue_slot` (was the carry-named
member). pass/scene_adapter.gd `run_on_vm` (PASS-TOP fence, frozen this wave) still writes it under the earlier name
after op 22; vm.gd `_set` routes exactly that one property name to `vmx_continue_slot` (boundary for the final card,
partner pass/scene_adapter.gd:run_on_vm). Locals renamed in the same round: pass/vm_fetch.gd `fetch_op_claim_slot`
`claim_mark`, vmhost/routines.gd `state_bits` (the object's state word, 8F:CCE2) and `change_bits` (`_next_cell_changes`).

## port-157: opcode AA (the party's lasting status effects end)
8C:EBF0 runs 91:B896 on the boy, then on the dog, with the carry set (its 91:B93C form: dp $12 counts the effects
of the ending class that it clears; a member with no effect clears none), and the slot goes on. The opening of the
village hut after the lost raptor fight runs it once. Set aside by name: the form with 7E:23C7 set (8C:EC07, the
flag cleared and the clear-carry form 91:B8A1) and a member that holds a status effect (91:B93C's arm table and
91:B9F0); no recording reaches them.

## port-157: opcode 87 (a sound command with a whole word)
8C:E696 fetches a word and sends it to the sound driver as command $2A (8C:84F1: A = $2A, Y = the word, DB = $80),
then the slot goes on. Its twin 86 sends command $28 with the fetched byte. The raptor clearing's entry scene runs
it once. The handler emits the named event `sound_command`; when the VM runs on the pass host (pass/vm_adapter.gd,
which carries the sender `_sound`) the handler sends it there itself, through the native sender objpass/sound.gd.

## Village conversation control

The mask-halt handler at 8C:DF13 reads its byte directly: bit 3 selects the slot's linked object when present,
bit 0 the boy, and bit 1 the dog, in that order. It preserves the mask across the native halt calls (8F:CD0D).
The mask-release handler at 8C:DEBD uses the existing 8C:DEC4 release helper, including its scratch-word reload
between native 8F:CCE2 calls. Neither handler suspends the slot. Their callees remain the landed native hosts.

The facing handler at 8C:E31E fetches the first object and then the second. Its helper at 8C:E334 compares wrapped
coordinate differences, selects the dominant axis (vertical on a tie), writes the first object's facing and returns
the opposite facing for the second. Scratch coordinate words are preserved as memory effects. It does not select
text or predict a villager's position. The existing text engine owns opening, paging, and closing; recording-clock
interrupt placement stays in the chain runner, not in these handlers. Unimplemented handlers still stop by name.

Synthetic checks cover mask selection and order, absent links, the differing mask lifetime across native calls,
and facing axes, signs, ties and wrapped coordinates. Private original-call and whole-path receipts live outside
the repository in the port-163 receipts directory.

## port-169: opcode 1D (the field-with-holes zone 89 script's variable-page write)

The handler table's 1D entry (8C:ECBE) sends the opcode to 8C:DBB5, the same body as opcode 19: the word operand
selects a cell of the $2834 page and the fetched value is stored there as a word. The zone 89 event program that
runs when the boy steps into the field's first hole calls it (port-168's master run set the aside at f58157 with
"opcode 1D is not implemented"; the sand-hole spike's disassembly names the table entry and the shared body).
The handler is straight-line: no branch, no engine call, nothing set aside. A synthetic check covers its
cell write and the slot's continuing; every recorded call replays through test_vm.gd's calls mode with the
receipts-side driver (the port-169 receipts directory).

## port-170: opcodes 0B, 88 and 89 (the merchant's shop in zone 53)

The merchant's event program in zone 53 runs three opcodes the table lacked:

- 0B (8C:D8B9): the money compare. A byte operand indexes the money counter at $0AC6 (three bytes); a stream
  word and byte give a 24-bit amount, parked at dp $02 / $04. When the money is below the amount (the borrow
  out of the 24-bit subtraction) the slot takes the word jump; else it steps over the jump word.
- 88 (8C:E6AB): clears the shop list (the terminator $FF at $0B97) and its price-class bits at $0E6E.
- 89 (8C:E6B6): appends an item. It finds the list's terminator, fetches the item index, maps it through the
  table at 8C:E712 (read from the ROM through the host, never a literal) into the list byte, writes the new
  terminator, ORs the item's price class (2, 4 or 8 by the index's range) into $0E6E and stores the fetched
  price word at $0BC7 + 2 * position. The fetch operator's modal arm reads $0E6E to pick the shop's ring
  (engine/pass/README-fetch.md).

None of them calls the engine. Synthetic checks cover the compare at its borrow edges, the clear and the
append for each price class; every recorded call of the beat replays through test_vm.gd's calls mode with
the receipts-side driver (the port-170 receipts directory).
