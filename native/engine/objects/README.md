# engine/objects — the title's object sprites, native from the objects' creation (missions port-018, port-028)

What is here: the whole sprite side of the title window (frames 1636..2070): the OAM the PPU renders each frame with
and the OBJ characters it fetches, produced from the title VM's own events and the tape's draws. Nothing is read from
a memory image, an oracle capture, a seed or the ROM at run time.

## Files

    title_objects.gd        class TitleObjects (the interface below)
    object_runner.gd        original-layout slot state and imported-bytecode interpreter
    test_object_runner.gd   replay of oracle handler entry/return records
    test_title_objects.gd   headless job runner (tape + title log -> per-frame OAM entries and character writes)
    README.md               this file

Outside the engine:

    ../../importer/title_objects.py     ROM -> <gen root>/18-objects/title_objects/title_objects.json (pinned, refuses by name)
    ../../checks/title_objects_check.py capture / snap / session / check (the oracle side; the negatives)
    ../../checks/test_title_objects.py  second method (an independent Python model) and the importer refusals

## Interface (decided by the lead)

| call | meaning |
| --- | --- |
| `load_resources(gen_dir) -> bool` | `18-objects/title_objects/title_objects.json` (this importer), `10-bolt/title_bolt/title_bolt.json`, `15-title-state/title_state.json`, `20-intro/intro_timeline/intro_timeline.json` (the landed importers) |
| `on_event(frame, name, args)` | the VM's events in emit order: `object_table_call`, `object_created`, `object_gate_pass`, `object_position_call`/`_set`, `object_release`, `object_spawn`; others are ignored |
| `on_frame(frame, vm_pass, obj_pass, draw)` | once per frame after its events; `draw.call(site, carry)` is the tape's next draw of `site` (the bolt site 91:CAB3) |
| `oam_entries(frame) -> Array` | 128 dictionaries in OAM slot order, obj_layer.md's shape `{x, y, tile, pal, prio, hflip, vflip, large}` |
| `char_writes(frame) -> Array` | `[[atlas tile 0..511, PackedByteArray(64) palette indices], ...]`: the characters shipped before `frame` renders |

`snapshot_state()` (diagnostics) returns the object fields, the budget and both cache lists.

## The law

* **Objects.** Object creation makes a slot image as well as a native sprite-request object. The walk visits the
  objects newest first. Gate events use the ROM's gate directory and pointer records, not a chain-name map.
  The interpreter reads the slot cursor, dispatches through the imported handler table, and interprets until a
  tick-end opcode. Its duration decrement either retains the saved cursor or saves the handler's continuation.
  Restart and parking follow slot flags and pointer writes; no expanded flipbook period or text gate-state law
  runs here. The imported gate roots include their reset and palette-request prologues; the common idle script
  also runs before an object's title gate. An empty frame pointer requests nothing. Release ends its requests.
* **The request.** `x = obj.x - cam.x`, `y = obj.y - cam.y` (the camera is the intro law's end point), attribute word
  the allocator's base (below) with the palette request, priority key from the record's layer bits and `y`; the
  consumer emits the records in key order.
* **The emit.** The text engine's multi-entry emit, unchanged (precheck, loop B, loop A with per-entry bounds).
* **The bolt.** The landed `NativeBolt` with spawn records from the VM's `object_spawn` events (start a2/a3,
  target a5/a6, life a7; the palette slot from `TitleBoltState.allocate_palette`, the ring slot from its ring law);
  every bolt entry goes through the 16x16 cache and the stores (x bit 8 for negative x, size bit set).
* **One pass, in the game's store order.** At the VM pass start: the ship (below), store cursor 0, the high-table walk
  reset, the load budget refilled (the pass init's site). At the object pass (the same frame, or the next one when the VM pass spills):
  the bolt's entries, then the consumer's entries, then the E0 fill (all four bytes) of every entry between the new
  extent and the previous pass's extent.
* **The caches.** 16x16: 0x60 slots, a miss pops the free cursor and costs 7 of the budget, a hit moves the slot to
  the head; 8x8: 0x80 slots, cost 3, VRAM word `0x6000 + 16 * slot`. Both start empty with the free list in slot
  order (the check prints the session's dump at f1630: `diag.start_state`).
* **The ship.** The NMI of every VM pass start copies the shadow to OAM (80:8309, 544 bytes from $7E:AC42) and the
  staged loads to VRAM (80:8261): the PPU renders frame f with the shadow shipped at the last pass start below f, and
  the characters shipped at pass start f - 1 are in VRAM when frame f renders.
* **The start state.** The shadow is all E0 (544 bytes) before the first title pass (`diag.start_state` prints the
  session's boundary dumps f1630..f1634).

## The creation path (mission port-028)

The title's objects are created by the director's op BA (8C:E0DA): the type byte indexes the definition-record word
table the handler reads (8C:E0E3), and the creation routine 8F:B045 runs; `create()` transcribes it over the original
record layout, every value read by `importer/title_objects.py` at a named, opcode-checked site (`CREATE_SITES`, code
ranges pinned by md5 in `CREATE_PINS`; the store runs' field offsets read off the code):

* **The pool** (the title scene's object boot 8F:B1DA): the counters, the active list's head, the new-objects list
  cleared, the free list in record order (each record's link +$5E to the next, flags cleared).
* **Allocate** (8F:B26F): pop the free list, push onto the new-objects list, flags := the allocator's word.
* **Init** (8F:B055): the counters, the definition record pointer (+$60), flags |= the record's flags word, the
  fixed fields and the empty-link and zero runs, +$24 from its cell (cleared), +$2A/+$2C/+$40 from the record,
  the origin (+$26/+$28: the override cells hold their empty value).
* **Position set** (8F:C279 with 90:981A, 8F:A8EC): +$18 the map word's layer bits, +$1A/+$1C, the cell index
  +$62, the map index +$3A and the map word +$3C; the map is the cells importer's state words and table
  (`30-title/title_cells/title_cells.json`).
* **Activate** (8F:C3A4 -> C443): the counters, flags ^= the toggle word, the list move (8F:B24C) from the
  new-objects list to the active list, the zero run, and the pointer writer (90:817B) installing the definition's
  script pointer record (the idle script) with duration 1.
* **Palette init** (90:CD19 -> CD67): the fixed palette fields +$0C and +$74.

Every arm the title does not take is a named stop. The walk visits the objects newest first (the active list).
The request's attribute base is the allocator's law (8F:C708..C756) over the record's flags, map word and layer
bits, with the imported bases; the priority key uses the record's layer bits. The pass init refills the load
budget from its site (80:8FE5); the emit's mask cell is the one-entry emit's store with the multi-entry emit's
TRB bit cleared (80:9034, 80:9041). The text chain's root is the text gate's pointer record target past the gate
prologue (`importer/title_text.py` `chain_root`).

`title_objects_check.py` records every creation at exec arms (8C:E11A, the call; 8C:E12C, the return after the
handle store): the new record's image (0x8E bytes) and the cells the creation writes (`CREATE_CELLS`), and its
`check` compares them with the native creation rows (`diag.creations`) in call order (the creation section).

## Constants still captured (named)

`GATE_W` 0x0A (the landed title palette-request callback, called by the palette opcode), the all-E0 start shadow,
the cache start state. The +$40 override cell ($23DD) arm of the init is not transcribed: the check prints the
cell at every creation (negative in the recorded sessions, so the record's word stands). The map words are the
cells importer's initial state: a creation on a cell the cell-step chain has already rewritten would read the
stepped word (the creation section would show it as a +$3C/+$18 difference).

## Not modelled (named)

* The budget's other consumers. The game's budget cell is shared with other engine paths; the oracle's dp $D8 at a
  frame boundary can read below the native value (the port-018 diagnostics: 126 against the refill value at f1756). The native budget never refuses a load
  in the checked sessions; a session where another consumer starves a title load would show as a dropped entry.
* The pre-title objects 20279/20105: they keep requesting through the window but insert nothing after f1400.

## Run

    python3 native/importer/title_objects.py --out <gen root>/18-objects/title_objects
    python3 native/checks/title_objects_check.py session --out S --gen GEN [--entropy High]
    python3 native/checks/title_objects_check.py snap --out SNAP --frames 1636,1638,...      (default draw)
    python3 native/checks/title_objects_check.py check --gen GEN --sessions S1,S2,S3 --snap SNAP --receipts R
    python3 native/checks/test_title_objects.py --work /tmp/port018-test
    godot --headless --path native --script res://engine/objects/test_title_objects.gd -- JOB.json OUT.json

Every Godot run goes under `systemd-run --user --scope -p MemoryMax=6G -p MemorySwapMax=0` plus `timeout`.

## Object interpreter checks

`object_scripts.py` is invoked by the existing title importer at build time, so no manifest or power-on wiring
changes are needed. It emits script bytes, dispatch targets, gate pointer records and pin receipts inside the
private resource. The old unit list stays only for the independent Python presentation model and diagnostics;
changing that list alone cannot alter the live interpreter.

`object_runner_check.py session --out S --gen GEN [--entropy High]` records an accurate oracle session, its own
tape, handler entry/dispatch-return pairs, per-slot runner returns, and the enclosing entity-walk return. The
latter samples every title slot together, including parked and released slots. These are exec halts, not frame
boundaries. The comparison pairs ordered invocation streams rather than pretending an entry frame and a return
frame must be equal. Coverage, missing returns, cursor, bank, restart and duration all participate in the verdict;
it keeps reading after discrepancies. The bootstrap pass is included, not silently skipped.

`object_runner_check.py check --session S --gen GEN --out R [--presentation-required]` replays the captured calls
through the native handlers and compares complete slot images plus operand cursors. It also runs the landed
OAM/character check and prints a whole-picture run-26 timing census. Use presentation-required for the store draw;
High-draw presentation is diagnostic. The handler set printed by capture includes the idle script and gate
prologues, not just the chain's frame-setting portion. No record is loaded by the live runner.

Out-of-title object opcodes, effectful loop requests, live-thread wakeups and release effects are named stops.
The native sprite request/emit and title palette callback are unchanged; this rung does not generalize the palette
allocator. `engine/text/text_sprites.gd` and its seed-based checks retain the earlier independent model for tests,
not the title's runtime script driver. The camera resource read is unchanged.

The mutation controls change a hold operand in a private imported-bytecode copy, ignore the tick-end bit in the
headless test harness, or exchange imported gate targets. The hold control runs before deciding sessions. The
ROM gate must refuse a flipped owner image before an importer or measure can use it.

## The attract demo's handlers (mission port-031)

The demo window (frames 2717..6581) runs 24 handlers of the dispatch table; 14 are new to the runner (opcodes 1F 2E
2F 3F 40 42 44 45 47 48 4D 4E 4F 50), and the demo also runs 2C (908434, a byte to +$09 and a word to +$0A), the
effect arm of 41 (9086B8) and the stay arm of 53 (9083D3 +$2A nonzero). `object_runner.gd` transcribes them over the
original slot image (`demo_handler`); the landed handlers keep their title behaviour (41's effect arm and 53's stay
and release arms run only when a host is present, which the title never supplies; 4B now moves its cursor after the
palette request, as the ROM does, with the same result).

* **State.** Besides the slot image and the cursor (`ptr`, dp $5D-$5F): the direct page (`dp`, D = 0), the absolute
  cells a handler reads (`cells`: $7E:0F38 for 42, $7E:0E98 for 44, $7E:4EB7 for 3F), Y (`y`, the slot handle; 42's
  negative arm keeps the Y its helper hands back), the multiplier product (`product`, 1F's $4202/$4203 writes) and
  the sound-id table $8C:8700 (`tables`, imported).
* **Host calls are named events** through `host.call(site, callee, args)`: the RNG step 80:859B (sites 908389 for
  1F and 908971 for 2F, new draw sites; its A is the result), the sound senders 8C:8662 (args A) and 8C:84F1 (args A
  and Y), the step helper 8F:AD02 (args dp $02/$04; sites 908684, 9086A4, 9086BF), 8F:B597 (args dp $3E $40 $44 $46
  $48 $4A), 8F:B885 (its carry is the result) and the reselect 90:828E (never taken in the recorded sessions), and the
  palette request 90:CD7F (4B, through `palette_request`). The callee's outcome is fed back: its writes to the slot
  and the direct page and the registers it hands back. Those writes are the callee's own: 8F:AD02 moves the object
  (+$1A/+$1C, +$12, +$3A/+$62/+$63, ...), 8F:B597 writes +$24 once. The handler's own state at each call (its
  arguments, the slot image and the direct page) is compared before the outcome is applied.
* **Named stops.** 4F's release arm (9084C4), 53's release arm when a host is present (9083D8), the bypass of 2E 2F
  3F 40 is transcribed (a pool object with +$14 bit $20) but never met in the recorded sessions.

The scripts: `importer/object_scripts.py --out DIR` (its `main`; the title importer's `build` is unchanged, so the
title's resource is byte-identical) writes `object_scripts_demo.json`: the bytes and instruction starts of the
walk by the comprehension-014 law (the soe-re pin's `tools/object_scripts.py` widths and rules; the transcribed walk
is asserted equal to the banked walk first) from comprehension-016's frozen roots (first-fetch and C4 records,
addresses only) plus the title's gate records and the idle root, with two named additions: 53's stay arm falls
through to the next instruction (the walk rule), and every $C4 pointer record contiguous on the 4-byte lattice with
a witnessed record is a root too (`c4_runs`: the reselect 90:8124 indexes the table by direction and state, so the
records of an object's family sit side by side; a High-entropy session ran the player's script from such a record,
C4:4AEE, which no sweep had witnessed). The record shape is the readers' (a script-family target and bank, a flag
byte of the family bits only); a run ends at the first record outside it. The demo handler code is pinned by md5
(`DEMO_PINS`) and refuses by name.

Checks (`checks/object_runner_check.py`):

    python3 native/importer/object_scripts.py --out GEN_DEMO
    python3 native/checks/object_runner_check.py demo-capture --out S [--entropy High]
    python3 native/checks/object_runner_check.py demo-check --session S --scripts GEN_DEMO/object_scripts_demo.json --out R

`demo-capture` arms every dispatch-table handler, the returns 90:80EF/80FF and the host-call sites from f2717 and
records each handler call (entry, host events, exit; a return point that is also a branch join is not an event).
`demo-check` replays every call through `test_object_runner.gd` (headless) and compares the exit slot image,
cursor, Y, direct page and (1F) the product, plus every host event's target and arguments in order; every entry
cursor must be an imported instruction start. It prints the per-handler counts, handlers outside S98's set, the
distinct slots and scripts, the cells each handler reads and the callee outcomes fed.

## Native entity callees (mission port-033)

The four engine routines the demo handlers call for movement and combat run natively in the runner's engine
(`engine/entity/`, see its README) instead of feeding their recorded outcome: 8F:AD02 (41's effect arm, 42),
8F:B597 (47), 8F:B885 (48) and the palette request 90:CD7F (4B). `object_runner.gd` holds `entity` (an
`engine/entity/entity.gd` instance) and `run_entity`: the routine runs over the runner's slot image and direct page
(with the cursor) plus the world it reads at the call (other slots, the decoded grid at $7F:0000, the zone cells
$08EE.., the track records $3BC0.., ROM tables from the gated ROM); its writes to the slot and the direct page land in
the runner state and its registers come back as the handler's (Y from 8F:AD02, the carry of 8F:B885, the palette
line of 90:CD7F). The RNG step 80:859B stays the tape's draw (a named draw site); the sound senders stay host events.

    python3 native/checks/entity_host_check.py capture --out S [--entropy High]
    python3 native/checks/object_runner_check.py demo-check --native-callees --session S --scripts GEN_DEMO/object_scripts_demo.json --out R

`entity_host_check.py capture` is the demo capture above plus every call of the four, single-stepped (f2700..6650);
`demo-check --native-callees` hands the replay only each call's world reads (its read set and entry registers from
the same session) and prints the fed set per callee (`fed_set ... fed empty`).
