# The status bar (HUD routine 8F:8979) — readable

> port-079: the engine keeps no 65816 register file any more (the root is `engine/entity/memory_host.gd`, memory and
> I/O only; `native/checks/register_census.py` reads measure 0 and strict 0 in every file). Every system is a plain
> call with named arguments and returned values; the register entries the unit replays need live test-side
> (`test_*.gd` adapters and the overlays in `native/checks/cpu/`). Sections below that describe seams, register-file
> adapters or functions port-079 deleted (the register seams of the HUD) record earlier missions' state; the code and
> `engine/chain/README-registers.md` ("port-079") describe the current one.

`hud.gd` runs the HUD routine `8F:8979` and its subtree as readable logic over the pass host (mission port-067). The
block form of port-041 is the byte-identical reference `native/checks/reference/pass/hud.gd`; the blocks of the
routines no recording runs are parked unchanged in `native/checks/reference/setaside/pass/hud.gd`. Nothing under
`native/engine` or `native/poweron` loads either file.

| Original | Function | What it does |
| --- | --- | --- |
| 8F:8979 | `hud_status_bar` | bar off: clear it once (`hud_blank_bar`); bar on: place both panels by the party bits, draw the bar once when it appears, then each present character's gauge |
| 8F:898A .. 8F:89EB | `hud_place_panel`, `hud_set_bits`, `hud_clear_bits` | a panel follows the party (absent: hidden and parked at column $0B; present: its shown column); any change makes the bar redraw |
| 8F:8A20 | `hud_blank_bar` | the bar went away: blank its map rectangle and upload the buffer |
| 8F:87D4 | `hud_first_frame`, `hud_panel_visible`, `hud_draw_panel_frame` | the frame the bar appears: blank and upload the map, each shown panel's frame (three ROM tile rows, eight blank tiles) and a frame wait after it, then the status digits |
| 8F:8A48 | `hud_draw_gauge` | the gauge frame, then by charge: percent number, the full-charge countdown with 100, or a level picture |
| 8F:8A55 | `hud_low_health_warning` | the first character's low-health beep pairs |
| 8F:8B61 / 8F:8B9B | `hud_draw_number`, `hud_queue_number` | up to three digit tiles; the gauge buffer to the panel |
| 8F:8BC4 .. 8F:90D9 | `hud_draw_level`, `hud_charge_beep` | charge above full: the level picture (data tables `hud_PICTURES`, `hud_SEGMENT_FULL`, `hud_SEGMENT_LAST`), the charge beep |
| 80:870C | `hud_decimal_digits` | decimal digits by the hardware divider, `$FF` after the last |
| 80:8650 / 80:8657 | `hud_queue_vram`, `hud_upload_now`, `hud_request_upload` | the VRAM queue (an 8-byte entry in the ring at $013F) or the immediate DMA |
| 8C:B3AD / 8C:B397 | `hud_fill_map_rect`, `hud_upload_map` | one tile word over a rectangle of the $7F:C800 map buffer (PPU multiplier + B-bus DMA per row); the whole buffer to VRAM $0800 |

Game state keeps the original WRAM layout (charter H4 Temporary): every cell is a named `hud_` constant, read where
the original reads it, with the original's width. Quirks stay as arithmetic: "below" is the top bit of the 16-bit
difference (`below`, objpass.gd); a count-down loop of 0 runs 65536 times (`hud_loop_count`); the panel placement
pairs one character's party and hidden bits with the other character's column, as the original does.

## Set aside: no recording ran it

The claim is that no recording ran these routines, not that they are unreachable. Coverage provenance: a private
counter (receipts port-067 `cov/counter.patch`, not landed) counted every dispatch of THIS file's block dispatcher
`u_run` by block address, just before the block runs, on the HEAD tree. Sessions: `default` (a fresh native demo,
`demo_segment_check.py run --native --frames 6581`), `high-a` (banked port-051 review High inputs) and `high-b`
(banked port-050 review High inputs), both through `native_records.py run`. A routine is an entry (the header list or
a JSL target inside the file) with every block reachable from it inside the file.

| Address | Name | Blocks | Why no session ran it here |
| --- | --- | --- | --- |
| 80:858C | `wait_for_frame` (the frame wait loop and its tail 80:8F84) | 10 | the HUD's frame waits are the named event `frame_wait` |
| 8F:911A | `status_digits` (this file's block form) | 17 | the HUD calls the transcription in anim.gd (`f_8F911A`) |

A block-table entry for either address stops with `set aside: <name> <bank:address>` (`hud_set_aside`); kept code
never enters them.

## Seams

The only lines that touch the register file. Live outputs are the registers some caller outside this file reads.

| Seam | Inputs | Live outputs | Caller (and the line that reads the outputs) |
| --- | --- | --- | --- |
| `f_8F8979` | none (memory) | S (the RTL pop), DB untouched, 16-bit widths | engine/pass/small.gd:26 (`Small.run`, the pass skeleton and the unit replays); small.gd:245-249 (8C:CA8E: PHB, then a word load) |
| `f_808650` | X = byte count | 16-bit widths, S | the name contract of mappass/mappass.gd:12 (its own host) |
| `_u_init` | none | `_ub` entries 80:8650 and the set-aside stops | engine/pass/text_hosts.gd:17 (`super._u_init()`) |
| `_u_808650` | X = byte count | 16-bit widths; the RTL to the caller's continuation | text_hosts.gd blocks returning 0x808650 (e.g. 8C:AB2A); text_hosts.gd:3200-3201 (8C:AB2E PLB, PLX at the index width) |
| `u_run`, `hud_block_loop`, `hud_text_step`, `hud_untranscribed` | the entry address | as the blocks leave them | text_hosts.gd:339, 342, 345 |
| `_u_rtl` | S and the stack | pc, S | text_hosts.gd blocks (RTL) |
| `hud_status_digits` | X = the object, DB $7E | none | outbound: anim.gd:802 `f_8F911A` (8F:911A CPX) |
| `hud_send_sound` | A = command, Y = argument, DB $8F | none | outbound: objpass.gd `emit_sound` |
| `frame_wait` (no register lines) | the site | the named event | text_hosts.gd:3351, 3778, 4286; test_small.gd:136 |

## I/O, rows and events

Port stores go through objpass.gd `port_store(bus, value, width, row_pc)` at the original bus address (the bank the
original's data bank gave it): the I/O list keeps value and width, the provider rows keep value and width, `row_pc` is
the block the original store sits in. The frame wait, the sound senders and the status digits keep their named
events. `lbl()` is dropped from the readable code; the dropped labels and the check that none is a text call entry
(8C:A960 / 8C:B2F2) or a text call's return are in the mission receipts (`dropped-labels.txt`).

## Replay modes (checks/pass_check.py check --registers)

`declared` (default): the HUD call's exit registers are compared on its declared live outputs (S, DB, the m/x
widths); the undeclared ones that differ are counted (`diag.undeclared_exit.8F8979.*`) and reseated from the
recording so every later call runs as landed. Every HUD unit record also replays alone from its read set
(`declared_units`: written cells, I/O stores, named events, unrecorded reads, declared registers). `landed`: every
exit register (the reference form). `--call-log` writes every call with its differences.


## Wave-4 register traffic (port-072)

What changed: the status digits call anim.gd's readable counter directly (`hud_status_digits(slot)` ->
`anim_draw_counter`; the old seam set X/DB and JSL'd `f_8F911A` -- the HUD path reads neither the exit carry nor a
data bank after it, objpass.gd's legacy callers do); the sound senders call `emit_sound` with command and argument
(objpass.gd's `emit_sound`/`Sound.run` read no data bank, so the DB save/restore was dead); `f_808650` is deleted
(no caller anywhere: the text hosts went through the block table, everything else calls `hud_queue_vram`); and the
port-044 block contract is gone -- its last user was the text hosts' VRAM transfer (see README-text.md). `_u_init`
stays as the one-line override anchor engine_parse_check.py allow-lists (text_hosts.gd's `_u_init`), and the
set-aside stops (`hud_set_aside`, `hud_SET_ASIDE`) stay: kept code that would enter one still stops by name.

Boundary manifest (the file's only register/flag lines; all inside the frozen cross seam `f_8F8979`, entered by
`pass/small.gd:26` `h.f_8F8979()` with the return address pushed):

Empty since port-079: no engine line works a 65816 register, flag, stack or instruction any more (native/checks/register_census.py: measure 0 and strict 0 in every file). The rows this manifest listed were deleted, moved to the harness side (native/checks/cpu/ register-file overlays, test_*.gd adapters) or became plain calls with named arguments and returned values.

No other strict line is left in hud.gd (census receipt `logs/census-after-edit-all.txt`: 3 boundary lines, 0 left;
the wave-3 baseline was 24).
