# pass/text_hosts.gd — the text-box hosts (readable)

Mission port-068 rewrote the event VM's text-box hosts from the block form (port-044, one function per basic block
returning the next pc; kept unchanged as `native/checks/reference/pass/text_hosts.gd`) into readable logic, and set
aside the routines no recording runs (`native/checks/reference/setaside/pass/text_hosts.gd`). Neither reference file
is loaded by the engine.

## What the hosts do

| entry | name | what it does |
|---|---|---|
| 8C:A198 | `text_run` | Draws the text of a record (Y; $034D in the demo) from the stream pointer in dp $22..$24. Per line: lay out word by word into the line buffer $05B1 (measure the word to the next space, wrap when it does not fit the line width, copy it), align it (centre / right flags), then draw each entry: control codes, line feeds, spaces, glyphs. Ends at the stream's end ($00 outside a nested string). |
| 8C:A761 | `text_put_char` | One line-buffer entry at the pen (code tables, glyph or space advance, the bold double draw). |
| 8C:A960 | `text_draw_glyph` | One glyph into the box's tile buffer in bank $7F: each row placed at the pen's bit offset, ORed with its one-pixel shadow (or the second plane), column by column; every touched tile column queued for VRAM. |
| 8C:B96B | `text_corner_mark` | The corner tile at the box's bottom-right map cell. |
| 8C:B2F2 | `text_window_fill` | Clears the box's tiles: a DMA of the frame pattern (bank $C4) through the WRAM port per tile, then the buffer queued for VRAM in $800-byte parts with a frame wait between. |
| 8C:B051 | `text_box_open` | Opens a closed box: window fill, the tilemap rows into $7F:C800 (`text_frame_fill`, `text_map_row`), the pen to the top left, state open. |
| 8C:B1AC | `text_box_close` | Closes an open box: the PPU multiplier set to $03FF x 1, a DMA from its result port blanks each tilemap row, rows queued back bottom-up, state cleared. |

Control codes are read from the ROM's code tables (measure 8C:A29C, layout 8C:A339, render 8C:A57D, character
8C:A785, glyph shift 8C:A9D7) through the gated image and dispatched by the handler address the table names (the
`text_*_KIND` / `text_NEST_TARGET` / `text_ALIGN` / `text_MARK` / `text_FLAG_CODE` / `text_SHIFT` maps are keyed by those
handler addresses only). A table entry naming no known handler stops by name.

The record fields, the direct-page working cells, the WRAM cells and the I/O ports are named constants
(`text_PEN_X`.., `text_DP_*`, `text_LINE_BUFFER`.., `text_MULTIPLY`..); game state keeps the original's WRAM layout and
every cell is read only where the original reads it on that path. Carry-chained sums and borrow-chained differences
are `text_sum` / `text_difference`; "a is below b" is objpass.gd's `below` (the top bit of the 16-bit difference).
The nested strings' saved pointers (the original keeps them on the CPU stack) are `text_saved_streams`; a string end
at a depth the call did not open stops by name.

I/O stores go through objpass.gd's `port_store` (Rows.io rows for the provider ports with the block label of the
store); the multiplier through `text_multiply`. Frame waits are hud.gd's `frame_wait` (the shared "wait" interrupt
point); the glyph draw and the window fill are the run index's producer steps and the provider's text-call rows
(`text_call_entry`, `text_call_return`).

## Seams

| seam | routine | inputs | live outputs | the caller line that reads each |
|---|---|---|---|---|
| `f_8CA198` | 8C:A198 text run | Y = record | Y = record ($8E) | vm_adapter.gd:711 calls; vm_adapter.gd:720 `ry = h.Y` |
| `f_8CB051` | 8C:B051 box open | Y = record | Y (unchanged) | vm_adapter.gd:713 calls, vm_adapter.gd:720; handlers.gd:440 `var r12: int = vm.ry` |
| `f_8CB1AC` | 8C:B1AC box close | Y = record, Z (the caller's LDY, BEQ at the entry) | Y (unchanged) | vm_adapter.gd:715 calls, vm_adapter.gd:720; handlers.gd:453 `var y55: int = vm.ry` |
| `_u_init` | hud.gd's block-contract anchor | none | none | the override engine_parse_check.py allow-lists by name; the block table itself is gone (port-072) |
| `text_vram_transfer` | 80:8650 (hud.gd, outbound) | count | none | calls hud.gd's `hud_queue_vram(count)` directly (port-072; the block-form detour through `u_run` is gone) |
| `text_call_entry` | Rows.block 8C:A960 / 8C:B2F2 (outbound) | code -> A, record -> Y, the return address on the stack | none | chain/rows.gd `text_entry` reads A, Y, DB and S+1..S+3 |

`text_LIVE_OUTPUTS` declares the live exit registers (Y for all three). vm_adapter.gd:718-719 copy A and X into the
VM's `ra` / `rx` after every text host; both are dead: opcode 47 sets `ra` (handlers.gd:441) before any read, opcodes
51 and 55 end their handler, and the next dispatch sets `ra` / `rx` (vm_adapter.gd:101-102). The carry is not read:
`_host_on_pass` leaves `rc` alone and 8C:C920 runs on the VM's own `rc` (vmhost/host.gd `run_for_vm`).

## Set aside (no recording ran them)

Counted per (file, block) in hud.gd's dispatcher `u_run` (the one loop that runs this file's blocks; the counter
key is the block method's name, which no other file defines) on a private counter tree, over the default demo
(`demo_segment_check.py run --native --frames 6581`) and the banked High inputs in-vhi1 (port-051) and in-vhi2
(port-050) through `native_records.py run`. A routine = an entry (header, or a JSL/JSR/JML target) plus every block
reachable through branches, fall-through, call continuations and jump-table targets. None of these routines' blocks
ran in any of the three sessions:

| entry | name | reached from (kept code stops by name) |
|---|---|---|
| 80:8597 | input_latch_clear (TRB $0104) | render codes $85 / $86 / $A9, a full box (`text_draw_line`, `text_end_line`) |
| 80:86B2 | vram_transfer_vmain | only 8C:B426 |
| 80:B255 | number_digits | only after 80:B3B0 |
| 80:B2B9 | number_bcd | only 80:B255 |
| 80:B3B0 | number_buffer | layout codes $A1..$A8 (`text_number`) |
| 8C:AEC1 | tab_stop | a tab ($09) in measuring or drawing |
| 8C:B426 | window_border | a box with a border (`text_frame_fill`, `text_box_close`) |
| 8C:B922 | corner_blank | only after 80:8597 |

Kept code that would enter one calls `stop("set aside: <name> <address>")`. The frame-logic pass a box can nest
(JSL 8E:E3EF: render code $80, slow text, character code $85) stays the named stop the block form had. The text-call
returns 8C:A6B1 and 8C:A75B follow 80:8597 only and are not reached.

## Text NMI split steps (port-150)

The glyph draw's tile-buffer stores go through `text_tile_store` (one call per STA abs,Y site of 8C:A960, all
plane-flag branches), and the window fill's per-tile DMA has a step; with `split_steps` set (hud.gd, the
runner's ring on a tape with the `text_nmi_splits` column) each is the interrupt point `split_store` /
`split_fill` (called before the store / the DMA), and the point before an enqueue's end store (80:8650, `$013D`)
is `split_enqueue`. Without the flag the hosts run as before.

## Checks

`native/checks/vm_demo_check.py capture` single-steps every text-host call of the demo opcodes (TextStepper: the frame
wait 80:858C runs over as a named event carrying the cells it changed; the WRAM image at the return is kept for the
cells DMA writes) and `units` replays them through this file: written cells, I/O stores, frame waits by site,
unrecorded reads, declared live exits. The composed replay (`check`) still feeds their recorded results.


## Wave-4 register traffic (port-072)

What changed: `text_vram_transfer` calls hud.gd's `hud_queue_vram(count)` directly (the old body set X and the
16-bit widths, ran the block dispatcher `u_run(0x808650)` and restored S; hud_queue_vram is readable and takes the
count, and the stack page below the entry S is scratch nothing compares). Everything else in the file already was
readable; the three VM host seams below are frozen (`cross` in the lead's sites.tsv) and stay byte-identical.

Boundary manifest (the file's only register/flag lines):

Empty since port-079: no engine line works a 65816 register, flag, stack or instruction any more (native/checks/register_census.py: measure 0 and strict 0 in every file). The rows this manifest listed were deleted, moved to the harness side (native/checks/cpu/ register-file overlays, test_*.gd adapters) or became plain calls with named arguments and returned values.

No other strict line is left in text_hosts.gd (census receipt `logs/census-after-edit-all.txt`: 8 boundary lines,
0 left; the wave-3 baseline was 13).


## Hut answer selection (port-162)

`text_choose` implements 8C:AB84 over the marked-answer list in WRAM: draw the selected marker, run nested
frame passes, apply the pad repeat gate, move or wrap the selection, and return the confirmed answer.
The erase helper implements 8C:ACE6 by restoring the runtime frame pattern through a pixel mask; glyph widths,
pattern bytes and marked-answer glyphs are read from the supplied image and live state, never copied here.

The fetch evaluator calls this host directly by values. Nested passes retain the text stream through the
existing `text_nested_pass` seam. Marker glyphs use the existing text-call provider rows; erasures emit rub
rows from their actual buffer stores. An empty marked list remains a named set-aside entry.
The historical block reference remains unchanged and is not the implementation of the newly reached choice.

Synthetic menu checks are available through `test_pass.gd -- --choice-selftest`; they substitute glyph and
erase operations to exercise navigation, wrap, escape, confirm, pad repeats and the fetch result seam.
The recording check exercises the actual glyph, erase, sound and nested-pass composition.
