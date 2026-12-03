# native/engine/cells — the title's zone cell-step chain (mission port-014)

`TitleCells` (cells.gd) is the native port of the bank-$90 cell chain that makes the title's
logo reveal and strike flicker: the director VM stores cell-list limits, the scan pass walks
the two lists, the setup routine walks a ROM record's rectangle, and every visited cell XORs
its 16-bit state with a ROM stream word and rewrites one map word of VRAM blocks $0000/$0400.
Everything it needs comes from the imported resource plus the two supplied inputs; it opens no
oracle file.

## The API the integration calls (fixed; mission port-011a's decision)

```gdscript
var cells = TitleCells.new()
cells.load(gen_dir)                 # the gen root, 14-title-cells/, or the resource file
cells.on_limit(list, raw_limit)     # one director cell_list_limit event (the raw VM value)
var edits = cells.scan_pass(frame)  # one scan pass; [{"vram_word": int, "value": int,
                                    #   "visible_frame": int}] — edits become visible at
                                    #   frame + 2 (the constant delay the oracle shows)
cells.map_word(vram_word)           # the chain's current word for a map position, or -1
```

Per session the harness supplies, in frame order: the limit events `[frame, list, raw_limit]`
(delivered through `on_limit` before the pass of their frame) and the frame each scan pass's
cell work runs on (one `scan_pass` call each — see the next section). The class predicts the
setups (which list, which record, which pass), the steps, the map words and the frame each
edit becomes visible.

## The per-pass frame input (the boundary rule)

`scan_pass(F)` means "this pass's cell work executes on frame F": the native caller passes
the engine's current frame and the class runs the pass synchronously, so F is by definition
the frame the steps execute on. The oracle's SCAN-arm label is a different thing — the frame
the scan *phase* started in — and the two disagree on one pass: a pass that the frame
boundary cuts in two carries its scan (and possibly its setup) on the earlier frame and its
steps on the next. Which side a pass falls on is draw-dependent sub-frame timing, so the raw
SCAN label is **not** draw-invariant and must not be fed to the class as-is.

Measured over the seven banked sessions (default-a/b, high-a/b, h2 whole; h1/h3 split —
receipts `review-r2/probe_timing.out`, `probe_law.out`), the law is:

- the only pass that ever splits is the session's **first work pass** — the one the FIRST
  limit event triggers (that event is `[1635, 1, 126]` in every banked draw), and its work
  always runs on `first_limit_frame + 1`:
  - *whole draw*: the first limit's frame is scanless (the power-on VM burst ate its scan
    slot) and the whole pass — scan, setup, steps — runs on the next frame;
  - *split draw*: the scan and setup squeeze onto the tail of the first limit's frame and
    the steps land on the next frame, which then carries no scan of its own;
- every later work pass runs inside its own scan's frame (no later pass ever split, across
  all ~600 work passes of the seven sessions); a scanless frame after a work pass late in
  the session is common and means nothing (the fade phase starves scan slots).

`cells_check.pass_frames(lim, scan)` turns the two supplied inputs into the per-pass frames:
the SCAN-arm frames with exactly one correction — a pass whose scan sits on the first limit
event's own frame **and** whose next frame is scanless (the split signature) is given the
next frame as its work frame. `check` then asserts per session, against the session's STEP
records (comparison side only), that every work pass's supplied frame is the frame its steps
really executed on (`pass_frames_equal W/W`), that the boundary pass is the first work pass,
and that no limit event lies inside the boundary span. This is also the honest naming of the
one-frame scan/runner difference the lab left open: the two frame sets differ only inside
the boundary pair {first limit frame, +1} (whole draws: runner f0 / scan f0+1; split draws:
both f0, neither f0+1) — asserted per session, not just the counts.

## Pre-registered predictions (the order proof)

`cells_check.py predict` is the only reader used before a prediction is written: it opens
`events.jsonl`, substring-filters each line on the record kind and parses **only** LIM and
SCAN lines — no STEP/SETUP/INDEX/WIN/VM record is ever parsed and no VRAM file is opened
(the round-1 tool built the full capture parse first; that defect is what this replaces).
The prediction file records the full sha256 of `events.jsonl`, the boundary kind, and its
write time. `check` later proves the order with no shortcuts: the session bytes hash to the
same sha256 (unchanged since the prediction), the prediction's mtime postdates the capture
and predates the check run, and the four totals re-derive from the session's LIM/SCAN lines
alone. Every fresh High draw is predicted this way before anything else reads its STEP
records or VRAM.

`map_word` is an **overlay**: it answers the word the chain last wrote to a position, `-1`
where the chain has not written it. The caller composes the overlay onto the background map
(the landed runner's map is exact outside the chain's cells — lab S62); the class claims
nothing about words it never wrote. The per-session check seeds the 2048 words of blocks
$0000/$0400 from the oracle's VRAM at f1634 (a named initial condition, not a prediction) and
then requires the composed map to equal the oracle's VRAM on every frame f1635..1810.

## The law (see cells.gd's header for the per-line statements)

- `on_limit`: `limit[list] = min(raw_limit, record count of the list)`; the progress flag
  becomes 0xFF when the list's counter already equals that limit, else 0.
- `scan_pass`: lists from the last index down; top-bit flag -> skip; zero -> call; positive ->
  decrement, call on reaching zero; at most one call per pass.
- the call: counter below limit -> record = counter, counter increments after; above ->
  counter decrements first, record = the decremented value; equal -> record = counter, no
  move. Flag after the call: 0xFF when counter == limit, else the setup return byte (1).
- the walk: row-major over the record's rectangle, cell index x + y*48; one mask byte per
  eight cells, one stream word per visited cell; state = old XOR word.
- the write: destination `((row & 0x1F) << 5) | (col & 0x1F)`, row = index/48, col = index%48;
  destinations below 0xA0 (grid rows 0..4, the logo rows) are map block $0400 (the destination
  gains 0x400) and take their word from the table's second column (byte offset `state | 2`);
  destinations at or above 0xA0 are block $0000 and take the word at the state itself. The two
  columns are the two BG maps' word tables; the empty word 0xE800 sits in a column wherever
  that block has no tile for the state (the f1690 step stores it as an ordinary word).
- visibility: frame + 2.

## Declared constants (imported into the resource; evidence in the mission receipts)

| constant | value | evidence |
|---|---|---|
| list table site | $A9:B630 (word per list: 0, 66) | M478 fields.tsv + my SETUP dp/cells dumps |
| record base / stride | $A9:C380, 5 bytes per record | M478; the importer's walk reproduces all 85 setups' geometry |
| stream base | $A9:C37E (w,h at base+pointer) | M478 fields.tsv rows (ptr 72 -> $A9:C3C6, ptr 195 -> $A9:C441) |
| grid stride | 48 | cell $08EE = 0x0030 (M460); every recorded cell index = x + y*48 |
| fmt-7 block / params | $A9:B636, base 0x11A0 bound 96 y_init 6096 p0e_init 0 | M460; decode == the bank-$7F dump (check prints state0_equal) |
| fmt-3 block | $A9:BA0C, size word 4572, tokens 692, consumed 2417 | M462 claims; payload md5 == M462's pin |
| layout | 3 passes x 762 words | M462 layout claims; the placed bytes == the bank-$7F dump |
| empty word | 0xE800 | the filler of a column wherever that block has no tile for the state (stored as-is when the block split selects that column) |
| block split | destination 0xA0 (= grid row 5) | the f1690 step (state 0x11A0, empty word, plain path) vs every rows-0..4 step; asserted per step against the recorded WIN kind |
| setup return byte | 1 | flag0 == 1 after every list-0 call (all draws) |
| visible delay | 2 frames | ordered pairing step frames <-> map-change frames (85/77/87 per draw; per-session `pairing` print) |
| list count | 2 | list-count cell $0FB0 == 2 at every pass |
| run starts | counters 0/0, flags 0xFF/0xFF, limits 0/0 | no CPU store before the first call (M514); the first pass cells |
| first limit event | [1635, 1, 126] (derived, not asserted as a fixed answer) | the first LIM record of every banked session; the boundary rule is anchored on it |

Named open inputs NOT modelled (evidence they never matter in the window): the pending word
$0FB2 (rotates +8 mod 48 per pass, independent of events; calls occur at every value); the
flag byte the scan stores at a call is always the return byte 1 or 0xFF in all four draws.

## Files

- `cells.gd` — the class (this fence's only engine file).
- `test_cells.gd` — six synthetic self-tests (walk law, XOR + sentinel branch, destination
  mask, the scan machine, the limit clamp/flag law, the visible delay) and the headless job
  runner the check drives:
  `godot --headless --path native --script res://engine/cells/test_cells.gd -- JOB.json OUT.json`
- `native/importer/title_cells.py` — the gated importer (ROM -> the gen-root resource).
- `native/checks/cells_check.py` — the acceptance battery (predict + check subcommands; the
  LIM/SCAN-only prediction reader, the boundary rule `pass_frames`, and the order proof).
- `native/checks/test_cells_check.py` — synthetic tests of the check's own law functions.

The per-session evidence (fixed/default answers, the per-pass frame input asserted against
the STEP records, pre-registered High predictions with their order proof, per-frame map
equality f1635..1810, step fields, the two limit-event sources, the Python second method,
the five negatives) is printed by `cells_check.py check` into the mission receipts.

## Round-2 repair note (review r1)

Two defects fixed after the r1 verdict: (1) the per-pass frame input was the raw SCAN-arm
label, which is not draw-invariant at the f1635/f1636 boundary pass (fresh High draws h1/h3
gave 175/176) — replaced by the work-frame input above; (2) the prediction tool parsed the
full capture (STEP records and VRAM) before writing its prediction and the printed order
proof was vacuous (`... or True`) — replaced by the LIM/SCAN-only reader and the real order
proof. Dead code removed; the receipts' `numbers.py` (stdlib shadowing) moved away.
