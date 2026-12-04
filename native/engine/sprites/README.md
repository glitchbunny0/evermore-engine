# engine/sprites — readable native sprite pipeline

> port-079: the engine keeps no 65816 register file any more (the root is `engine/entity/memory_host.gd`, memory and
> I/O only; `native/checks/register_census.py` reads measure 0 and strict 0 in every file). Every system is a plain
> call with named arguments and returned values; the register entries the unit replays need live test-side
> (`test_*.gd` adapters and the overlays in `native/checks/cpu/`). Sections below that describe seams, register-file
> adapters or functions port-079 deleted (the register entry values of the sprite seams) record earlier missions' state; the code and
> `engine/chain/README-registers.md` ("port-079") describe the current one.

The frame-logic pass runs three sprite systems in order:

```
8F:C5B3  request writer    active objects and HUD produce depth-sorted frame requests
90:D800  task-list builder sprite tasks, fades, and their single-frame emission
80:96BA  consumer          emits the sorted requests, then rebuilds the free-record pool
```

The implementation is native domain logic over named WRAM cells and ROM tables. The OAM shadow, tile caches,
request links, load queues, and direct-page scratch retain their original memory layout because neighbouring systems
consume those bytes. Reads remain lazy: each path reads only the cells the original path reads. Internal calls invoke
readable functions directly. The line-by-line originals under `native/checks/reference/sprites/` are test oracles only;
no runtime engine file loads them.

## Files

* `sprite_host.gd` — shared memory, I/O, signed-byte, and wrapped-comparison helpers.
* `loaders.gd` — small/large tile-cache misses, LRU lists, load queues, and tile-record expansion.
* `emit.gd` — frame bounds classification, clipped and fast entry loops, cache lookup, and OAM shadow stores.
* `requests.gd` — object attributes, request records, depth-bucket insertion, consumption, and pool rebuilding.
* `tasks.gd` — task programs, sprite-piece animation, fade arithmetic, and CGRAM upload handoff.
* `system.gd` — the shared system adapter and declared-output replay contract (`LIVE_OUTPUTS` is empty).
* `test_sprites.gd` — composed and unit replay; undeclared exit differences are diagnostics only.

## Entry contract (port-072: no register seams)

The per-address `f_` seams are gone. `system.gd` maps every routine address of the original to its readable
function in one data table (`show_ENTRIES`); `system.run(host, routine)` -- the system entry protocol
(`pass/skeleton.gd call_system(site, target)` -> `run(host, routine)`), unchanged -- adopts one pipeline, reads the
entry values the original's callers carry in the register file, and calls the readable function with them as
parameters. The callers outside the fence: the pass skeleton (`engine/pass/skeleton.gd:99`, `:102`, `:104`), the
bolt walk (`engine/objpass/objpass.gd:267`, 80:9032) and the unit replay (`test_sprites.gd run_call`).

**No routine in this fence has a live exit register**, so nothing marshals an exit:

* after `skeleton.gd:99`, `:102` and `:104` the skeleton pushes the next call's return address and runs the next
  system (9198EE, 8CC7F9, 9098F2 in `engine/pass/small.gd`), each of which loads its own A, X and Y before reading
  them; nothing reads A, X or the flags in between;
* after `objpass.gd:267` the bolt walk calls 91:CA90 (`objpass.gd` `f_91CA79`), which starts with `lda(mv(0x3E))`
  and reads no register the emit leaves;
* `LIVE_OUTPUTS` stays empty and the replay compares exactly that: written cells, I/O stores, rows, named events,
  unrecorded reads.

| Routine | Readable function (`show_ENTRIES`) | Entry value | Carried in |
|---|---|---|---|
| `0x8FC5B3` | `write_requests` | -- | -- |
| `0x8FC65A` | `request_object` | object handle | `OBJECT_HANDLE` cell |
| `0x8FC6EF` | `attribute_gate` | object handle | `OBJECT_HANDLE` cell |
| `0x8FC6F6` | `show_request_after_gate` | object handle | `OBJECT_HANDLE` cell |
| `0x8FC708` | `attribute_gate` | object handle | Y |
| `0x8FC801` | `request_list` | request-list address | X |
| `0x809609` | `insert_request` | -- | -- |
| `0x809684` | `rebuild_pool` | -- | -- |
| `0x8096BA` | `consume_requests` | -- | -- |
| `0x809032` | `emit_single_frame` | -- | -- |
| `0x80903F` | `emit_frame` | -- | -- |
| `0x8096FD` | `load_16` | cache slot | Y |
| `0x80A4B4` | `load_8` | cache slot | Y |
| `0x90D800` | `build_task_list` | -- | -- |
| `0x90D6B0` | `show_task_wait` (no work) | -- | -- |
| `0x90D6B2` | `fade_to_slot_colour` | task slot | Y |
| `0x90D6E7` | `fade_to_black` | -- | -- |
| `0x90D6F5` | `fade_to_white` | -- | -- |
| `0x90D706` | `show_task_fade_back` | -- | -- |
| `0x90D70E` | `step_sprite_task(slot, true)` | task slot | Y |
| `0x90D71C` | `step_sprite_task(slot, false)` | task slot | Y |
| `0x90D74F` | `draw_task` | task slot | Y |
| `0x90D755` | `step_held_task` | task slot | Y |
| `0x90D766` | `stop_task` | task slot | Y |
| `0x90D76C` | `draw_task` | task slot | Y |
| `0x90D2C9` | `colour_blend` | -- | -- |
| `0x8085FA` | `f_8085FA` (the frozen seam itself) | byte count | X |

### Routine heads with doc comments (port-197)

The request consumer and the emit it calls carry a doc comment that opens with the routine's address directly
above their function (the form `native/checks/routine_census.py` reads): `requests.gd` `consume_requests` (80:96BA),
`emit.gd` `emit_frame` (80:903F) and `emit_single_frame` (80:9032, both entries share `_emit_entries`), `loaders.gd`
`load_16` (80:96FD) and `load_8` (80:A4B4). Their recorded calls are checked by `native/checks/calls/call_check.py`
over `native/checks/calls/registry/sprites.json`. Copies outside this folder, not folded here: `engine/text/text_sprites.gd`
(`_emit_frame`, its own model of the consumer and the multi-entry emit for the title text) and
`engine/objects/title_objects.gd` (`_emit_frame`); neither calls these functions.

The task handlers' advance decision (the original's carry) is the return value of `_run_task_handler`, consumed by
`build_task_list` inside the fence; no outside caller reads it.

The fade colour's CGRAM queue row keeps the frozen cross seam `_enqueue_fade_colour` (see the boundary manifest
below: its live outputs feed the bolt walk). `system.undeclared_exit_differences` moved to the replay side
(`test_sprites.gd`) in port-072; it was a replay-only diagnostic, never a game-routine output.

### Boundary manifest (the fence's only register/flag lines)

Empty since port-079: no engine line works a 65816 register, flag, stack or instruction any more (native/checks/register_census.py: measure 0 and strict 0 in every file). The rows this manifest listed were deleted, moved to the harness side (native/checks/cpu/ register-file overlays, test_*.gd adapters) or became plain calls with named arguments and returned values.

`_enqueue_fade_colour` stays byte-identical to its landed form (a cross seam call): its declared live outputs --
the upload width in `X` and the 16-bit widths the seam sets -- are read by the bolt walk's block-form continuation
after the emit (objpass.gd:267), so replacing it with a direct `upload_cgram` call (run 1 tried) changes the splash
pictures. The `0x8085FA` table entry routes to the frozen seam itself (it pops its own return address). No strict
line is left anywhere else in `sprites/` (census receipt `logs/census-after-edit-all.txt`: 6 boundary lines, 0
left; the wave-3 baseline was 41). The dispatch's return-protocol pops are required: without them the pushed
return addresses leak and the pass chain's stack page shifts (run 1 measured 2719 of 6581 before the fix, 6581
after).

## Replay modes

`test_sprites.gd` runs the readable mode (`register_mode declared`): per call it compares the declared live outputs
(`LIVE_OUTPUTS`, empty), all non-stack written cells, I/O stores, the RNG draw sites and unrecorded reads; composed
passes add the pass-end cells, the complete OAM shadow and the tile-load queues. Exit registers outside the declared
set are counted per routine as a diagnostic. `sprite_pass_check.py check --reference` runs the frozen reference
(`native/checks/reference/sprites`, its own landed full-register replay) on a private copy of the tree, as a
diagnostic.
