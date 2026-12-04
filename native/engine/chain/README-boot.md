# The power-on path (chain/boot_blocks.gd, chain/boot_host.gd)

> port-079: the engine keeps no 65816 register file any more (the root is `engine/entity/memory_host.gd`, memory and
> I/O only; `native/checks/register_census.py` reads measure 0 and strict 0 in every file). Every system is a plain
> call with named arguments and returned values; the register entries the unit replays need live test-side
> (`test_*.gd` adapters and the overlays in `native/checks/cpu/`). Sections below that describe seams, register-file
> adapters or functions port-079 deleted (`chain_mode_entry_state`, `chain_cpu_state`) record earlier missions' state; the code and
> `engine/chain/README-registers.md` ("port-079") describe the current one.

Readable native logic for the power-on path. It runs from the state right after the reset vector's jump
(80:802D, or the soft-reset entry 80:8034) to the first mode entry's call (80:B3D6, JSL 80:8CC1 taken). Game state keeps
the original WRAM layout: every cell and ROM table is a named constant (`boot_cell`, `boot_table`, `boot_port`).
The block-form originals live under `native/checks/reference/chain/` (byte-identical to the pin). No engine or
power-on code loads them.

## Routines and their readable form

| original entry | domain meaning | readable function |
|---|---|---|
| 80:802D, 80:8034 | power-on / soft-reset body | `boot_poweron(reset_marker)`; `boot_entry_marker` picks the marker |
| 80:8034 .. 80:8196 | hardware register reset, VRAM and WRAM clear by fixed-source DMA | `boot_hardware_setup` |
| 80:819A .. 80:81E9 | RNG seed state words from the recorded draw at 80:81C2 | `boot_seed_state` |
| 80:857F | idle NMI hook install | `boot_idle_hook` |
| 80:8597 | pending-bit acknowledgement (the bits of A cleared in $0104) | `boot_acknowledge` |
| 80:85D8 | frame wait (one NMI) / blank and wait | `boot_wait_frame`, `boot_blank_and_wait` |
| 80:85FA, 80:8650 | direct palette / tile transfer (display blanked) | `boot_direct_palette`, `boot_direct_tiles` |
| 80:8860 | VRAM strip upload | `boot_upload_strips` (the splash load runs it) |
| 80:8E99 | sprite cache and OAM reset, free lists | `boot_sprite_lists_reset` (the power-on cache reset runs it) |
| 80:B3CA | dispatcher glue before the first mode entry | `boot_mode_call` -> `chain_mode_entry_state` (seam) |
| 80:B3E6 | splash PPU configuration | `boot_configure_splash` |
| 80:B43C | splash asset load (unpack, upload) | `boot_load_splash` |
| 80:B53C, 80:B559 | frame wait with skip-button poll / counted wait | `boot_check_skip`, the fade loop in `boot_splash` |
| 80:B5EC | splash sequence (scroll curve, glow palette) | `boot_splash(skip_mask)`, `boot_glow_palette` |
| 80:B761 | (an RTL: no body) | none |
| 8C:8300 | interrupts off before the splash | `boot_interrupts_off` |
| 8C:830C | sound driver init | `boot_sound_init` (via the `be_sound` event) |
| 8C:9C22 | asset decompressor, format 0 (stored words) and format 3 (bit stream, 4 KiB ring) | `boot_decompress`, `boot_stored_copy`, `boot_packed_word`, `boot_unpacked_byte` |
| 8D:B22F | save-slot checksum | `boot_save_checksum` |
| 8D:C663 | save-slot validity scan | `boot_check_saves` |

The decompressor's arms reached through its shift jump tables (8C:9D38 .. 8C:9EF4) are kept and rewritten as
arithmetic on the bit position. Arms no recording took are rewritten too.

Quirks kept exact and written once: `boot_below(a, b)` (the high bit of the 16-bit difference, CMP + N, no
overflow correction); `boot_save_checksum` (a whole-word rotate, then a byte add into the low half only, with the
low-half carry dropped).

## Recorded inputs (charter P4) and their attachment points

The power-on timing stays a recorded input exactly as landed: the boot timing's `boot_nmi` list ([block, n]: after
the n-th run of that block the NMI runs), the frame waits (one native NMI each) and the seed draw at 80:81C2.
`boot_event(at)` is the named attachment point. It counts the progress points of the readable code and runs the
recorded NMI that the timing places there. It never selects what runs next. `boot_seed_state` consumes the draw.

The unchanged `checks/chain_check.py` derives `boot_nmi` by parsing the block file's listing lines
(`# XXXXXX ` then `func _b_XXXXXX()`). `boot_recording_attachment_index` keeps those lines as an inert string
constant: instruction address to block leader. No code reads it at run time.

## Seams (the only CPU-model lines; at most 12 code lines each)

| seam | inputs | live outputs | the reader outside the fence |
|---|---|---|---|
| `boot_io` (boot_blocks) | port name, value, width | `A`, `m8` for the provider row | `engine/chain/rows.gd` `Rows.io` -> `store_row(h, ..., h.A, h.X, h.Y, m8, x8)` (rows.gd:103) |
| `boot_send` (boot_blocks) | command -> `A`, argument -> `Y` | none (`be_sound` -> `Sound.run`) | `engine/objpass/sound.gd` `_84F1` reads `h.Y`, `h.C`/`m8`/`x8` (sound.gd:64-80) |
| `boot_upload_program` (boot_blocks) | bank -> `A`, source -> `X` | `Y` (returned as the next argument) | `engine/objpass/sound.gd` `_835A` (sound.gd:149), `_84D3` (sound.gd:112) |
| `boot_init_command` (boot_blocks) | command -> `A`, argument -> `Y` | none | `engine/objpass/sound.gd` `_8527` (sound.gd:106), `_84D3` |
| `rd8`, `wr8` (boot_host) | bus address | memory (SRAM window 30-3F:6000-7FFF) | the whole chain (frozen names; engine_parse_check allow-list) |
| `be_sound`, `be_mode` (boot_host) | site, target | none | frozen event names (engine_parse_check allow-list) |
| `lbl` (boot_host) | label | none | inherited block-row hook; boot code no longer calls it (see dropped labels) |
| `boot_entry_marker` (boot_host) | entry | `S` (reset) / the saved marker (soft reset, pulled from the stack) | `engine/chain/runner.gd` soft-reset run (runner.gd:344, runner.gd:1816) |
| `chain_mode_entry_state` (boot_host, port-076) | stack top, call returns, bank, sound command and argument (named constants in `boot_mode_call`) | `S` with the caller frames, `DB`, word widths, `Y`, `A`, `N`/`Z`, `C` | `engine/chain/runner.gd` `run_boot` (`chain_cpu_state`), compared by `run_mode_joined` |

Frozen non-seam names used outside the fence: `boot_run` (runner.gd:344, runner.gd:410, runner.gd:1816), `be_nmi_i`,
`be_nmi_run`, `be_blocks`, `be_seed_used` (runner.gd:352, runner.gd:353, runner.gd:415, runner.gd:418), `sram`.

## Set aside (no recording ran it)

Counting method: a private counter (not landed) in the old `boot_run` dispatch loop, keyed by implementing file and
block (`chain/boot_blocks.gd:<block>` apart from host overrides). Sessions: the default demo
(`demo_segment_check.py run --native --frames 6581`) and the banked High inputs vhi1 and vhi2
(`native_records.py run`). A routine is an entry (a header entry or a JSR/JSL target in the file) with every block
it reaches inside the routine. No block of the routines below ran in any of the three sessions. The claim is
"no recording ran it", never "unreachable". The code is moved unchanged to
`native/checks/reference/setaside/chain/boot_blocks.gd`. Kept code that would enter one calls
`boot_setaside(name, address)`, which stops with `set aside: <name> <address>`.

| address | name |
|---|---|
| 80:0000 | unidentified block copy |
| 80:8020 | reset vector copy (the reset vector runs natively, never through this file) |
| 80:8507 | NMI hook installer copy |
| 80:858C | frame wait block copy |
| 8C:8530 | sound echo helper copy |
| 8C:CC4F | zone tile loader copy |
| 8C:D025 | tile repeat writer copy |
| 8E:E4B3 | mode entry setup copy |
| 8E:E53B | splash fade (entered from `boot_splash` when a skip arrives with the display lit) |
| 8F:B1DA | object pool initializer copy |
| 90:8E85 | grid adjustment copy |
| 90:8E95 | zone loader copy |
| 90:9350 | zone tile staging copy |
| 90:A325 | zone queue initializer copy |
| 90:CBCD | zone palette initializer copy |
| 90:D043 | zone colour initializer copy |
| 90:D532 | palette interpolation copy |
| 91:9795 | scene slot initializer copy |

"copy" marks routines whose blocks are also transcribed in another block file. The address-keyed coverage there
does not count for this file.

## Dropped block labels

The readable code no longer calls `lbl()`. None of the dropped labels is a text-call entry (8C:A960, 8C:B2F2). The
power-on path makes no text call, so no text-call return is queued while it runs.

## Flight-tail counter lifetime

The retained producer counts belong to the open flight tail. When its final VM call takes the remaining timing
rows, it also inherits those counts; later VM calls start fresh. The runner samples whether the tail is live
before moving its remaining rows, so consuming the final rows does not discard their counter origin. The marker
that the tail was entered remains available, but that historical marker alone must not revive its counters.

This is timing-input ownership, not dialogue logic: villagers use the same native text, border, nested pass and
NMI machinery. The timing selftest checks a live tail, the call consuming its last rows, and a subsequent call
with the tail already closed. The tape's text split positions remain in the runner.

A nested frame pass retains ownership of its entity-loop poll interrupt even before its first RNG draw. The
outer VM call's intro count is accounting, not an extra interrupt: a producer step inside the nested pass does
not spend that poll's queued timing row. The poll itself consumes the row and counts toward the intro total.
The synthetic timing check contrasts producer work outside a nested pass with producer work inside it, then
checks that the poll consumes the retained row without a second interrupt.
