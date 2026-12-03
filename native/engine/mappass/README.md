# Map pass: readable native engine

> port-079: the engine keeps no 65816 register file any more (the root is `engine/entity/memory_host.gd`, memory and
> I/O only; `native/checks/register_census.py` reads measure 0 and strict 0 in every file). Every system is a plain
> call with named arguments and returned values; the register entries the unit replays need live test-side
> (`test_*.gd` adapters and the overlays in `native/checks/cpu/`). Sections below that describe seams, register-file
> adapters or functions port-079 deleted (the register-file `run_routine` entry) record earlier missions' state; the code and
> `engine/chain/README-registers.md` ("port-079") describe the current one.

The per-frame map pipeline is expressed as game operations rather than processor instructions: palette cycling,
edit scheduling, zone animation, camera following, visible-map streaming, and upload-queue bookkeeping. Game state
keeps its WRAM layout. Named constants identify every cell and table; memory reads stay lazy so replay sees exactly
the original path's read set.

The line-by-line oracle is under `native/checks/reference/mappass/`. Runtime engine and power-on code never load it.
The Python replay driver can run that oracle in full-register mode through a private native mirror; normal readable
replay compares only the declared outputs below, plus all writes, I/O stores, events, draw sites, and read-set
violations.

## Files

- `mappass.gd`: frame pipeline and replay dispatch.
- `camera.gd`: followed-entity selection, dead-zone clamping, subpixel approach, and shown scroll.
- `stream.gd`: BG scroll, row/column streaming, screen shake, VRAM/CGRAM queue operations.
- `edits.gd`: edit scheduling, rectangular bitstream application, visible-cell rings, script-slot scan.
- `palette.gd`: palette generation gate, colour-cycle rotation, fade gate.
- `anim_adapter.gd`: ZoneAnim seating and the game's slot stores and transfer order.
- `map_host.gd`: memory, named events, unsupported-arm stops, and explicit-width port stores.
- `system.gd`: composition onto a pass host; it restores the live stack pointer and returns the engine object for
  replay diagnostics.
- `test_mappass.gd`: recorded-call replay in declared-output or full-reference mode.

## Declared seams

Every integrated or replay entry keeps its original `f_<address>` name. Calls inside this fence invoke readable
functions directly. `run_routine` is the replay's address-table seam. The integrated callers consume the restored
stack pointer at `90:983E` and `90:9A9D`; no other exit register is consumed. `engine/pass/skeleton.gd` line 134
returns from `90:983E` to the instruction stream, whose next stack operation is the pull at line 108.
`engine/objpass/objpass.gd` line 1246 calls `90:9A9D`, and the nested call at line 1247 immediately consumes the
restored stack pointer.

| Routine | Inputs at the seam | Live outputs and consuming caller lines |
| --- | --- | --- |
| `90:983E` / `f_90983E` | Map state on the host | S; `engine/pass/skeleton.gd` lines 134 and 108 |
| `90:98AA` / `f_9098AA` | Shake state and recorded draw | none |
| `90:98FF` / `f_9098FF` | BG scroll and map cursors | none |
| `90:99A1` / `f_9099A1` | Row stream state | none |
| `90:9A00` / `f_909A00` | Column stream state | none |
| `90:9A9D` / `f_909A9D` | Shown camera position | S; `engine/objpass/objpass.gd` lines 1246 and 1247 |
| `90:9E98` / `f_909E98` | Camera and entity state | none |
| `90:9FCE` / `f_909FCE` | A = entity x; Y = entity y | none |
| `90:A1B9` / `f_90A1B9` | Animation slots and ROM table | none |
| `90:A421` / `f_90A421` | Edit slots and pending state | none |
| `90:A4AB` / `f_90A4AB` | Active edit bitstream | none |
| `90:A5D5` / `f_90A5D5` | X = edit slot; A = edit step | none |
| `90:A6F4` / `f_90A6F4` | Script scanner state | none |
| `90:CBB8` / `f_90CBB8` | Palette generation state | none |
| `90:D4A4` / `f_90D4A4` | Fade enable | none |
| `90:D582` / `f_90D582` | Colour-cycle slots | none |
| `90:D5AF` / `f_90D5AF` | X = colour half-slot | none |
| `80:8650` / `f_808650` | X = transfer byte count | none |
| `80:85FA` / `f_8085FA` | X = transfer byte count | none |

`system.run` is the host-composition seam. It copies entry state into the map engine, shares memory/event surfaces,
restores only S for the integrated caller, and returns the engine to the replay for undeclared-output diagnostics. `prepare_host` and `compare_exit` are test-only seams for recorded entry state and reference diagnostics.

## Named events and unsupported arms

Queue and buffer cells remain WRAM stores. The corresponding `vram_queue` / `vram_now`, `cgram_queue` / `cgram_now`,
`map_stream`, `map_edit`, and `rng_step` events preserve the landed provider contract. Port stores pass value and
width explicitly.

Unrecorded camera-effect hooks, palette reload/fade arms, live edit-script slots, and nonzero camera modes stop by
name rather than inventing behavior. The recordings cover every labelled fenced routine.


## Boundary manifest (port-072: the register lines that stay, and why)

The entry dispatch is frozen cross-fence surface: `system.gd run(host, routine)` (sites.tsv `cross`, byte-identical;
79 harness files) fills the register file by `HOST_STATE` and calls `mappass.gd run_routine(addr)` (also `cross`,
called by `engine/objpass/objpass.gd:224`/`259` at run time), which dispatches the `f_` names. Those functions must
keep their zero-argument signatures, so each reads its entry values from the register file the frozen copy filled
and returns like the original. Every remaining register/flag line in `mappass/` is one of those boundary lines:

Empty since port-079: no engine line works a 65816 register, flag, stack or instruction any more (native/checks/register_census.py: measure 0 and strict 0 in every file). The rows this manifest listed were deleted, moved to the harness side (native/checks/cpu/ register-file overlays, test_*.gd adapters) or became plain calls with named arguments and returned values.

No other strict line is left in `mappass/` (census receipt `logs/census-after-edit-all.txt`: 26 boundary lines,
0 left).
