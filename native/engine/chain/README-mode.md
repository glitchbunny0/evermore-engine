# Mode entry and title / attract glue

> port-079: the engine keeps no 65816 register file any more (the root is `engine/entity/memory_host.gd`, memory and
> I/O only; `native/checks/register_census.py` reads measure 0 and strict 0 in every file). Every system is a plain
> call with named arguments and returned values; the register entries the unit replays need live test-side
> (`test_*.gd` adapters and the overlays in `native/checks/cpu/`). Sections below that describe seams, register-file
> adapters or functions port-079 deleted (`chain_pass_entry_state`, `chain_word_widths`) record earlier missions' state; the code and
> `engine/chain/README-registers.md` ("port-079") describe the current one.

The setup rooted at `80:8CC1` is readable logic (port-069): `mode_setup` and one function per routine of its
subtree, named after what it sets up. The seam `_m_808CC1` is the dispatcher's entry: it hands the incoming data bank
to `mode_setup` (the bank the original's absolute I/O stores address) and returns through the original RTL, so the
title and attract continuations below keep their contracts. No readable function returns a next pc or dispatches on
an instruction address; the only data-driven dispatch left is the caller's return address on the stack (`m_run`).

### One implementation per routine

Where the setup called a routine an ancestor already implements readable, it now calls that function and its block
copy is gone:

| Routine | Readable function called | Owner |
| --- | --- | --- |
| `8F:91E6` (and its copied callee `8F:8388`) | `leader_record()` | `objpass/objpass.gd` |
| `8F:9441` (and its copied callee `8F:855D`) | `second_record()` | `objpass/objpass.gd` |
| `8F:98E8` | `restart_track(track)` | `entity/path.gd` |
| `8F:A784` | `follow_path()` (dp $4E track, dp $4C object, as the original's callers stage them) | `entity/path.gd` |
| `80:85FA` | `upload_cgram(source, destination, size, bank)` | `entity/palette_request.gd` |
| `80:8650` | `hud_queue_vram(size)` | `pass/hud.gd` |
| `8C:B397` | `hud_upload_map()` | `pass/hud.gd` |
| `8F:A8EC` | `walk_class_for_tile(tile)` into the walk-class cell, as the ancestor's seam does | `objpass/objpass.gd` |
| `90:981A` | `map_tile_at(x, y, 0)` (its carry input adds nothing for masked coordinates) | `entity/movement.gd` |
| `90:CD7F` / `90:CDA3` | `request_palette(record, slot)` / `find_palette_line` inside it | `entity/palette_request.gd` |
| `90:CF5D` | `copy_palette_record(record, line)` | `entity/palette_request.gd` |
| `8F:B24C` | `move_list(slot, source_node, dest_node)` | `objpass/objpass.gd` |
| `90:817B` | `write_script_pointer(slot, pointer)` (bank-$C4 records: ROM image and bus agree) | `objpass/objpass.gd` |
| `8F:C4A9` | `sleep_object(slot)` (an untaken arm of the activity test) | `objpass/objpass.gd` |
| `80:870C`, `8F:911A` | called only inside the record copies above; `leader_record` / `second_record` reach the ancestors' own `decimal_digits` / `anim_draw_counter` | `objpass/objpass.gd`, `objpass/anim.gd` |

The lead's probe found two contracts that differ, and the rewrite found a third; these routines are written here:

- `8F:C279` -> `mode_place_object(slot)`: `movement.gd`'s `set_entity_position` stops on the outside-the-map arms
  (column at or past the map width, row at or past the height); the setup places objects there (its probe point is
  the map origin of a zone not yet loaded). It calls `follow_path()` for each enabled track.
- `90:CD19` -> `mode_init_object_palette(slot)`: `objpass.gd`'s `palette_init` stops on the fixed-record arm and enters
  `90:CD7F` through a legacy call; the setup version follows the original's arms and calls `request_palette` and
  `copy_palette_record`.
- `8F:C3A4` -> `mode_activate_object(slot)`: `objpass.gd`'s `activation_test` / `wake_object` read the definition
  through the ROM image (`rom8`, `rom16`), but the party's definitions live in WRAM (`$0A26`, `$0A70`: `$8E:0A26` is the
  low-RAM mirror), so the ancestor stops on the special-definition arm; the setup keeps the bus read.
- `8F:B055` -> `mode_init_object()`: `objpass.gd`'s `create_object` inlines this body after the allocation but stops on
  the layer-override arm the setup takes and reads the definition through the ROM image.

### Left in block form

None (port-076): `80:859B` (the RNG step) is `mode_random_word`, four rounds of `engine/rng.gd`'s law on the state
words, returning the new first word and the bit the last round spills (both live in `8F:B23E`'s spawn-timer sum).
See README-registers.md for the register traffic left in this fence.

### Routines and domain names

| Routine | Function | What it sets up |
| --- | --- | --- |
| `80:8CC1` | `mode_setup` | the order of the setup; three saved option bits survive the option-block clear |
| `80:9684` | `mode_reset_sprite_nodes` | the sprite-list nodes' forward/back links |
| `8E:E08B` | `mode_init_display` | forced blank, BG modes and maps, layer and colour-math registers |
| `8F:86E6` | `mode_init_status_frame` | the status bar's tiles, two palette rows and layout words |
| `80:8D4C` | `mode_clear_options` | WRAM DMA of a fixed zero over the option block; the thread-queue head (see below) |
| `8C:D20F` | `mode_start_root_script` | the root thread, alone in the queue |
| `8C:D2FD` | `mode_allocate_script_slot` | first free thread slot: script pointer, saved arguments, cleared locals |
| `8D:9EEC` | (in `mode_setup`) | text delay and repeat from the text-speed option |
| `8F:B15D` | `mode_reset_object_pools` | fade tasks, effects, sparks, the object and track free lists, the spawn timer (`8F:B23E`) |
| `8F:803C` | `mode_create_party`, `mode_create_party_member` | party defaults from ROM, equipment levels, the boy's and the dog's objects |
| `8F:9828` | `mode_acquire_track` | the dog's path track (own, else the first free one, restarted) |
| `8F:B055` | `mode_init_object` | an object's fields from its definition at the probe point |
| `8F:C279` | `mode_place_object` | position, map cell, grid offset and tile; path tracks followed |
| `8F:C3A4` | `mode_activate_object`, `mode_wake_object`, `mode_near_camera` | the activity test and the wake |
| `90:CD19` | `mode_init_object_palette` | fixed palette records or a palette-line request |
| `8E:9A86` | `mode_init_menu_rings` | the ring menus' entries and cursor resets |
| `8C:A17C` | (in `mode_setup`) | the window shade ramp `$7E:2000..200F` |
| `91:CAF4` | (in `mode_setup`) | nine latch bytes `$0AD2..$0ADA` set |
| `8C:AED7` | `mode_init_text_windows` | text-window buffers and VRAM slots, two fixed-word VRAM fills, colours, page tiles |
| `8C:AFDD` | `mode_page_colours_and_tiles` | the menu page's colours and tiles (the text-window set-up runs it) |
| `8C:B3B2` | `mode_fill_multiplication_rows` | 32 DMA reads of the PPU product into the map buffer |
| `8C:A144` | `mode_select_font` | the font record's glyph size and table |

Quirks kept as values: the thread-queue head store in `80:8D4C` addresses the caller's data bank (`$80`), so it lands
outside WRAM; the script pointer's bank byte (`mode_script_bank_byte`) shifts the offset's top bit in and carries the
index's top bit, and its signed overflow is the V flag the first pass entry still holds (`chain_pass_entry_state`); the
ring-cursor tests compare signed (`mode_signed_below`); `mode_any_word_set` reads overlapping words byte by byte.

The full original files are byte-identical references under `native/checks/reference/chain/`. Unrun block bodies
are parked unchanged under `native/checks/reference/setaside/chain/`. Runtime engine code loads neither reference.
The claim is **no recording ran it**, not unreachable. A retained caller entering parked code stops with
`set aside: routine_<address> <bank:address>`; direct `m_run` calls use the same named stop.

## Coverage provenance

The private counter increments immediately before `fn.call()` in THIS file's `m_run` dispatcher and in the old
mode host's title-exit dispatcher (which executes THIS file's table). It never counts inherited `lbl` calls, nor
blocks executing in other scripts with the same address. Session names: `default` is a fresh native demo segment;
`high-a` uses the banked port-051 review High timing and boot inputs; `high-b` uses the banked port-050 review High
inputs. These runs and their raw counters were produced by this mission, retained outside the repo in the
port-063 receipts. The instrumentation was removed before the rewrite.

Routine membership includes branches, fall-through and continuation after direct or indirect calls. A shared tail
owned by a recorded routine stays. No indirect dispatch is inside a retained routine here. Kept untaken branches
remain readable; where they call an unrun routine they reach its named stop.

## Seams

The table describes the frozen interface and its adapters (port-076: no block code of the setup remains). All CPU-model lines in
the readable region are confined to these marked functions. The dispatcher and its stack-return helpers belong to
the unchanged-setup diagnostic, not to the readable glue.

| Function | Contract / live values and outside caller |
| --- | --- |
| `_m_80B3DA` | Setup return continuation for title: preserves the scene caller frame, calls readable scene entry, yields at the pass. |
| `_m_808C78` | Setup return continuation for attract: same scene-frame and pass contract. |
| `_m_808D81` | Set aside by port-076 (no recording enters it): its table entry stops with `set aside: routine_808D81 80:8D81`. |
| `mode_send_sound` | Outbound sound command and argument; the existing named sender supplies its outcome. |
| `chain_pass_entry_state` | port-076: the first pass entry's CPU state from named values (thread slot in X/Y, the caller's DB, A = the pass-loop count, word widths, C clear, V = the allocator's bank-byte overflow, Z = no modal request) and the pass return frame 8E:E517. |
| `mode_script_bank` | Caller DB is saved for the temporary script-directory bank. |
| `mode_begin_pass` | Takes the thread slot and caller bank `mode_start_zone_scripts` returns and the request condition; sets the pass entry through `chain_pass_entry_state`. |
| `mode_flush_result` | Sprite-list splice outputs X/Y and word widths only when the pending list was flushed; retained by the dispatcher across waits. |
| `mode_hook_result` | The NMI hook installer leaves X=$858B; runner.gd run_exit serializes X for the next mode entry. |
| `mode_return_to_dispatcher` | Consumes the scene and title caller stack frames; runner.gd compares SP at the joined mode entry. |
| `mode_prepare_attract_setup` | Creates the next setup caller frame; runner.gd compares that start image and SP. |
| `_m_8CB96B` | Set aside by port-076 with `mode_window_corner`: `set aside: routine_8CB96B 8C:B96B`. |
| `_m_8CBB0A` | Set aside by port-076 with `mode_prepare_text_scene`: `set aside: routine_8CBB0A 8C:BB0A`; port-099: the name screen's own copy is readable (`name_screen.gd` `picture_setup`). |
| `_m_808CC1` | The dispatcher's JSL into the setup: incoming DB (the I/O bank) to `mode_setup`; returns through the original RTL to the title / attract continuation. No register the setup leaves is read before the scene glue sets it. |
| `chain_word_widths` | port-076: the word widths the scene's sends run at (the sender works at its caller's widths). |
| `iflag` | Boot block and host callers share the interrupt-enable state. |
| `rd8` | Inherited memory surface with the original read-before-write diagnostic. |
| `wr8` | Inherited byte-store surface; readable port-bus handling precedes the base write. |
| `_count` | Boot host uses the shared named-event counter. |
| `mode_sound_result` | Recorded sound-event return values, replay only; the native sender is unchanged. |
| `run_nmis` | Boot host public NMI timing surface; invokes the unchanged native NMI implementation. |
| `me_zone` | Incoming legacy values to the existing scene adapter; memory results and timing unchanged. |
| `me_pass` | First-pass boundary event; stops mode execution without running a frame pass. |
| `mode_entry` | runner.gd and test_mode.gd public mode entry; same stop/result contract. |
| `exit_run` | runner.gd run_exit public title-exit interval, original entry and stop arguments; same named stop/result contract. |

## Kept branches without a native caller

`mode_scene_should_exit` is the readable form of the pass-loop exit test at `8E:E518` and `mode_attract_return_requested`
the attract return test at `80:8C83`. Both are blocks of kept routines that no recording takes. In the original they
run only after the first pass returns: the pass loop at `8E:E518`, and the attract scene's return to `80:8C82` when
that loop ends. The native chain runs the pass loop in `pass_loop.gd`
and `runner.gd` (outside this fence), and `exit_run` serves the title-exit interval `8E:E533` to `80:8CC1` only (any
other interval returns the refusal `mode exit interval not supported`). They are kept readable, not set aside, and
no fenced code calls them.

## I/O and labels

`mode_io` delegates to the landed `port_store`: device stores keep their value, width, bank, I/O list, DMA descriptors
and provider rows; each store names the block label the original's row carried (`8C:AED7`, `8C:B3EB`, `80:8D4C`, ...).
The readable setup drops every `lbl()` of the removed blocks; none of them is a text-call entry (`8C:A960`, `8C:B2F2`)
or a static text-call return, and the setup makes no text call. Sound sends and frame waits keep their named events;
the RNG step is readable (above).

## Routines no recording ran

The session columns count own-dispatch hits over every block of that routine. Parked bodies retain their original
operands and source text. Shared bodies owned by a kept routine are not moved.

| Address | Name | Domain when identified | default | high-a | high-b |
| --- | --- | --- | --- | --- | --- |
| `80:8597` | `routine_808597` | pending-bit acknowledgement | 0 | 0 | 0 |
| `80:86B2` | `routine_8086B2` | VRAM transfer | 0 | 0 | 0 |
| `80:96FD` | `routine_8096FD` | sprite tile upload | 0 | 0 | 0 |
| `8C:835A` | `routine_8C835A` | not named | 0 | 0 | 0 |
| `8C:848C` | `routine_8C848C` | not named | 0 | 0 | 0 |
| `8C:8494` | `routine_8C8494` | not named | 0 | 0 | 0 |
| `8C:849D` | `routine_8C849D` | not named | 0 | 0 | 0 |
| `8C:84D3` | `routine_8C84D3` | not named | 0 | 0 | 0 |
| `8C:84F1` | `routine_8C84F1` | sound sender | 0 | 0 | 0 |
| `8C:8527` | `routine_8C8527` | not named | 0 | 0 | 0 |
| `8C:8581` | `routine_8C8581` | not named | 0 | 0 | 0 |
| `8C:85E7` | `routine_8C85E7` | sound sender | 0 | 0 | 0 |
| `8C:8605` | `routine_8C8605` | not named | 0 | 0 | 0 |
| `8C:860F` | `routine_8C860F` | not named | 0 | 0 | 0 |
| `8C:A198` | `routine_8CA198` | text command dispatch | 0 | 0 | 0 |
| `8C:A761` | `routine_8CA761` | not named | 0 | 0 | 0 |
| `8C:A960` | `routine_8CA960` | glyph drawing | 0 | 0 | 0 |
| `8C:AEC1` | `routine_8CAEC1` | not named | 0 | 0 | 0 |
| `8C:B051` | `routine_8CB051` | dialog window lifecycle | 0 | 0 | 0 |
| `8C:B097` | `routine_8CB097` | not named | 0 | 0 | 0 |
| `8C:B1AC` | `routine_8CB1AC` | dialog window request | 0 | 0 | 0 |
| `8C:B2F2` | `routine_8CB2F2` | window fill | 0 | 0 | 0 |
| `8C:B426` | `routine_8CB426` | not named | 0 | 0 | 0 |
| `8C:C7BB` | `routine_8CC7BB` | not named | 0 | 0 | 0 |
| `8C:C7DE` | `routine_8CC7DE` | not named | 0 | 0 | 0 |
| `8C:C906` | `routine_8CC906` | not named | 0 | 0 | 0 |
| `8C:C920` | `routine_8CC920` | not named | 0 | 0 | 0 |
| `8C:D3D9` | `routine_8CD3D9` | not named | 0 | 0 | 0 |
| `8E:99D2` | `routine_8E99D2` | not named | 0 | 0 | 0 |
| `8E:9B3A` | `routine_8E9B3A` | not named | 0 | 0 | 0 |
| `8E:9B6F` | `routine_8E9B6F` | not named | 0 | 0 | 0 |
| `8E:A091` | `routine_8EA091` | not named | 0 | 0 | 0 |
| `8E:A0B3` | `routine_8EA0B3` | not named | 0 | 0 | 0 |
| `8F:98C7` | `routine_8F98C7` | not named | 0 | 0 | 0 |
| `8F:9DFA` | `routine_8F9DFA` | not named | 0 | 0 | 0 |
| `8F:9E28` | `routine_8F9E28` | not named | 0 | 0 | 0 |
| `8F:9E74` | `routine_8F9E74` | not named | 0 | 0 | 0 |
| `8F:AA02` | `routine_8FAA02` | not named | 0 | 0 | 0 |
| `8F:B2CF` | `routine_8FB2CF` | object free-list unlink | 0 | 0 | 0 |
| `8F:C4E9` | `routine_8FC4E9` | not named | 0 | 0 | 0 |
| `8F:DEEB` | `routine_8FDEEB` | object release | 0 | 0 | 0 |
| `90:80CE` | `routine_9080CE` | object script loop | 0 | 0 | 0 |
| `90:80D2` | `routine_9080D2` | object script dispatch | 0 | 0 | 0 |
| `90:CCD8` | `routine_90CCD8` | not named | 0 | 0 | 0 |
| `90:CED9` | `routine_90CED9` | not named | 0 | 0 | 0 |
| `90:CEF9` | `routine_90CEF9` | not named | 0 | 0 | 0 |
| `90:D013` | `routine_90D013` | not named | 0 | 0 | 0 |

Unrun entries retained wholly as shared code (not set aside): `8F:C4A9`.

### Brought back by port-099 (the name screen)

The title's exit (`mode_exit_title`, 80:8C02) now runs the name-entry screen natively: `chain/name_screen.gd`
(readable, over this host's memory surface). These routines left the table above; their parked bodies stay under
`native/checks/reference/setaside/chain/` as the test oracle, and `native/checks/name_calls_check.py` runs the
readable forms against the original's recorded calls (`engine/chain/test_name_calls.gd`). The block table's
`mode_refuse` entries for these addresses remain: no block-form caller enters them (the exit calls `name_screen.gd`).

| Address | Readable form in `name_screen.gd` |
| --- | --- |
| `80:8507` | `enable_nmi` |
| `80:8CAD` | `prepare_menu` |
| `80:B159` | `name_length` |
| `8C:BA0E` | `draw_panel` |
| `8C:BBE4` | `entry_loop` |
| `8C:BE20` | `place_grid_cursor` |
| `8C:BE83` | `lay_out_grid` |
| `8C:C8B9` | `reset_text_queue` |
| `8D:8000` | `load_screen` |
| `8D:824F` | `enter_name` (called by `run` for title entry) |

## Caller read sites

port-076: the read sites are the boundary manifest of README-registers.md (file:line, kind, partner).

The joined title-exit A and condition byte are deliberately not restored: the runner explicitly excludes those values at the next setup entry. X/Y, the data bank and stack pointer remain live. The recorded mode test compares the complete first-pass register state as well as memory.

## Verification receipts

The mission's external receipts (port-069) hold the commands and outputs: the static block analysis and the
deduplication / assembly scripts, the per-function readable census, the dropped labels, the mode entries
(`chain_check.py modes`) and the chain from power-on on a default and a High recording, the demo segment, the official
frame measure, the held-out picture comparison against unmodified master, the parse check, the negative controls and
the fenced-file hashes. No result is inferred from an earlier mission's execution. This card set nothing new aside:
`mode_setup` calls every routine of its subtree unconditionally, so every mode entry of every recording runs each of
them; their untaken arms are written readable (calls into set-aside routines stop by name).

## Ring menu (port-146)

The pass loop's ring arm (8E:E4E1 / 8E:E500) runs the ring menu natively (`engine/ring/ring.gd`, called by
`runner.gd` `run_ring_menu`). The block table's set-aside refusals of the routines it brings back are gone
(`routine_8EA091`, `routine_8EA0B3`, `routine_8E99D2`, `routine_8E9B6F`, `routine_8E9B3A`, `routine_8CC7BB`,
`routine_8CC7DE`, `routine_90CCD8`, `routine_90D013`); `mode_routine_refused(address)` is the seam every ring routine
asks at its head, so a refusal put back into `_m_init` stops the run by its name. The modal open of the mode entry
(`mode_open_modal`, 8E:E4B3's call of 8E:A091) keeps its refusal: no recorded mode entry takes it. Their block-form
copies stay in `native/checks/reference/setaside/chain/mode_blocks.gd`.

## Ring commands (port-147)

The ring's commands (Down and Up switch rings, X the other character's ring, the weapon ring's handler, B on the
first entry into the status screen's start) run in `engine/ring/ring.gd`. Whether a ring frame takes its NMI inside
its work is a CPU-time race of the original; `runner.gd` `ring_overrun_due` answers the ring's question from the
tape's NMI-wait column on a recorded clock (job `boot_wait_frames`: a frame absent from it never entered 80:858C, so
its NMI came inside its work) and from the ring's own guess on the native clock.

The status screen's draw (8D:9F56) runs blanked and outlasts frames: its text calls are NMI points the same race
decides (on the tape: every in-work frame), except that the draw leaves the last of a run of in-work frames to the
status loop's set-up (`RING_LEAVE_LAST`, asked bit 1): there it lands after the five colour loads, whose queue that NMI
ships. The stat bars' script opcode 90:8D7E is the mode host's (`mode_host.gd` `run_handler` / `mode_script_bar`).

## Text NMI splits (port-150)

`runner.gd` reads the job's `text_nmi_splits` (the tape's column, recorded clocks only) into `split_rec` (frame ->
class and counts; classes 1..5, the frame-wait class 0 is left to the waits). While the ring runs,
`host.split_steps` makes the point before every glyph-draw tile-buffer store (`text_hosts.gd` `text_tile_store`),
before every queue enqueue's end store (`hud.gd` `hud_queue_vram`) and before every window-fill tile DMA an
interrupt point; `ring_point` counts the steps since the previous native NMI (`native_nmi` resets `split_n`). A
record of classes 1..4 takes the frame's NMI at the point where the counts equal the record (`text_split_nmis`;
the frame's `ring_overrun` points stand aside, `text_split_overrun_aside`); a class-5 record (the NMI came in other
work after the text) keeps the frame's `ring_overrun` points while the counts equal the record; every record takes
the NMI at the latest at the point whose step would carry a count past it (`text_split_bound_nmis`). A record
still open at the frame's wait is counted `text_split_missed` and the wait takes the NMI. Frames without a record
keep today's points; the native clock keeps the ring's guesses.

## The pass of play under the target banner (port-152)

The target choice (8C:8C6A, `engine/ring/ring.gd` `choose_target`) runs a pass of play each frame under its banner:
8E:E48C, outside every frame pass (`ring.gd` `play_under_banner`: 8C:CA8E, 90:987B, 8F:C5B3, 80:96BA, 80:8FED, the
entity loop 8F:97C8). `runner.gd` reads the job's `banner_passes` (the tape's column, recorded clocks only) into
`banner_rec` (frame -> the row's NMI entries, the timing passes' row shape with the banner's call indexes 0..5). The
ring opens a banner pass at the interrupt point `banner_begin` and closes it at `banner_end`; in between the host's
call hooks run `banner_call_begin` / `banner_call_end` and its interrupt points `banner_interrupt`: the row of the
frame the pass's NMI ends (`ring_frame0 + 1 + ring_nmis`) seats the entity loop's polls (k reads of the entry
counter, then the tick: the NMI at the k-th poll), runs a `before` entry ahead of its call and a `call` entry at its
call's end. Every banner NMI counts as the ring's (`ring_nmis`; census `banner_nmis_poll` / `_call` / `_before`,
`banner_passes`). A recorded clock with no row for the frame stops by name (`8E:E48C (a pass of play under the target
banner) at f<frame>: the tape has no banner row for it`); the native clock keeps its own poll round.

## Script-selected party naming (port-164)

The event VM's name-entry arm (`8C:E57B`, opcode `7F`) calls `runner.gd` `run_story_name` while its VM call remains
open. `name_screen.gd` `run_story` fades the scene, reuses the readable screen setup and grid, and restores the
current zone and HUD afterwards. Unlike title entry, it keeps the script's string pointer, reads the pointer table
and initial dog string from the gated image, and does not load the title's song. `enter_name` uses the caller's
pointer for edits, empty-name refusal and confirmation; title entry still supplies its original pointer.

The modal screen uses the ring's frame-wait and text-cut points. Its native NMIs consume the open call's queued
run positions; producer-step placement stands aside until the screen returns, then resumes from the last consumed
counts. Only timing positions are consumed: no recorded name, memory outcome or picture is applied. A VM host
without this timing surface stops by name. The synthetic `test_name_calls.gd --story-selftest` checks that entry
and letter storage preserve the caller's pointer. External mission receipts hold the full power-on check, the
storage-only plant, the capture identity, and the regression commands.

## The formula screen (port-165)

The event VM's opcode `63` (`8C:E376`) calls `runner.gd` `run_story_formula` while its VM call stays open, the way
opcode `7F` runs the party naming. `formula_screen.gd` (it extends `ring/ring.gd` for the ring's fade, map, palette,
number and frame-end routines, and borrows the name screen's panel, object and pad-repeat routines) fades the scene
out, sets up the full screen (`8C:BB0A`), loads it (`8D:B58D`) and runs the loop (`8D:B738`): the list of the
formulas the boy knows with their two ingredient amounts, the equipped formulas' icons, the cursor and the cursor
row's description. B equips or unequips the formula under the cursor (the nine slots `7E:0AD2`, routines `91:CBA2`,
`91:CB6F`, `91:CB8A`); Y or Start leaves, and the zone and HUD come back as after the naming. The modal screen takes
the ring's frame-wait and text-cut NMI points and consumes the open call's run positions as the naming does. The
list's scrolling (`8D:B894`, `8D:B978`) and a second shown row's ingredient icons (`8D:BC6D`, which goes on on
`80:9032`'s exit carry) stop by name. `test_formula_calls.gd` checks the slot and list routines on a small memory
host.
