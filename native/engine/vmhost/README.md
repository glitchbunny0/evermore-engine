# native/engine/vmhost — the engine hosts of the event VM's demo opcodes (port-040, readable since port-060)

> port-079: the engine keeps no 65816 register file any more (the root is `engine/entity/memory_host.gd`, memory and
> I/O only; `native/checks/register_census.py` reads measure 0 and strict 0 in every file). Every system is a plain
> call with named arguments and returned values; the register entries the unit replays need live test-side
> (`test_*.gd` adapters and the overlays in `native/checks/cpu/`). Sections below that describe seams, register-file
> adapters or functions port-079 deleted (the register seams (jsl / rtl / push)) record earlier missions' state; the code and
> `engine/chain/README-registers.md` ("port-079") describe the current one.

The attract demo's VM opcodes (port-032, `../vm/handlers.gd`) call engine routines by JSL. They run here natively,
over the VM's own memory; the presentation services stay named events.

## Files

    routines.gd     the hosts as readable logic: one function per engine routine (and per callee), structured
                    control flow from the game's decisions, memory by original address through the host; no register,
                    flag or instruction helper
    cells.gd        the named WRAM cells, record fields and ROM tables the routines touch (original addresses)
    hosts.gd        the host object (the objpass.gd chain of entity/memory_host.gd: memory, the landed engine routines
                    outside this directory) with the port store helper and the OUTBOUND seams
    host.gd         the entry surface: HOSTS, the entry table, LIVE_OUTPUTS, the VM bridge `run_for_vm` and the
                    INBOUND seams (one per host routine)
    test_vmhost.gd  unit replay job (every recorded call from its recorded entry registers and read set)
    README.md       this file

The line-by-line block-form originals (port-040) are kept unchanged as the test oracle under
`native/checks/reference/` (vmhost/hosts.gd, host.gd, test_vmhost.gd; pass/vm_hosts.gd). Nothing under
native/engine or native/poweron loads them.

## Hosts (routines.gd)

| routine | function | what it does |
|---|---|---|
| 8F:A8E4 | select_walk_class_at_target | the walk class of the tile under the target position (dp $44) |
| 8F:AA33 | move_to_target | scripted move to the target; done at once when already on the goal cell and class |
| 8F:AA84 | move_by_offset | scripted relative move (walk class 0, the track flagged relative) |
| 8F:9866 | acquire_move_track | the object's move track: its own, a free one, or one stolen from a path-track owner |
| 8F:A893 | release_move_track | wake the waiting script, free the track, clear the moving flag |
| 8F:C266 / 8F:C279 | place_at_target / commit_position | position, cell, grid index and tile; tracks follow |
| 8F:C03A | add_to_counter | counter plus amount, capped at the definition's limit |
| 8F:CCE2 | stop_scripted_move | release the track, clear the move flags, restart a party member's follow track |
| 8F:DE42 / 8C:C8E4 | create_in_alternate_ring / log_text_pointer | alternate creation ring; full: log the overflow text |
| 8C:A144 | select_font | glyph size, data, bytes per glyph and width table of a C4 font record |
| 8C:D0B8 / 8C:D147 | select_text / unpack_text | text record; packed text unpacked into 7F:D81E (successor table) |
| 8C:C906 / 8C:C920 | open_text_record / close_text_record | the text record latch; the DMA arms are named stops |
| 90:A2A7 | retarget_zone_animations | retarget the slots of a zone animation group |
| 90:A372 (+ A3B1, A4AB, A5BF, A5D5) | set_cell_list_limit | cell-list frame limit; apply-now path with the map edit producer |
| 80:858C / 80:8F84 | wait_frame / finish_frame | frame wait; the sprite-list reset when requested |
| 80:85D8 | settle_two_frames | the pause's two-frame settle (pass host) |
| 80:84C9 | leave_attract_cycle | the attract cycle's far exit (its stores; the seam resets the stack) |
| 90:CD19 | init_object_palette | a new object's palette (the +$0B special arm is a named stop, untranscribed) |

Named stops (not logic): the DMA presentation services 8C:B1AC / 8C:B051 / 8C:A198 inside 8C:C906 / 8C:C920, the
frame wait's interrupt in unit replays (no provider), and 90:CD19's +$0B arm (no recording reaches it; the
reference did not transcribe it either). Callees with a landed transcription outside this directory are called
through the outbound seams: 90:981A, 8F:A8C5, 8F:A784, 8F:98E8, 8F:A75B, 8C:D3D9, 8F:98C7, 8F:911A, 90:CD7F.

## Seams

A seam is the only place a function here touches the register file or an instruction helper (jsl / rtl / push).

Inbound (code outside this directory, or the entry tables reached from it, call them):

| seam | routine | inputs (registers) | live outputs | caller lines reading the outputs |
|---|---|---|---|---|
| host.gd h_8FA8E4 | 8F:A8E4 | none (dp $46/$48) | none | handlers.gd:589 overwrites A from dp $08 |
| host.gd h_8FC266 | 8F:C266 | none (dp $4C/$46/$48) | none | handlers.gd:605 returns (end of handler) |
| host.gd h_8FAA33 | 8F:AA33 | A = wake mask | none | handlers.gd:624 end of handler |
| host.gd h_8FAA84 | 8F:AA84 | A = wake mask | none | handlers.gd:622 end of handler |
| host.gd h_8FCCE2 | 8F:CCE2 | none (dp $4C) | none | handlers.gd:637/642 overwrite A from dp $02 |
| host.gd h_8FC03A | 8F:C03A | Y = object, A = amount | none | handlers.gd:528 end of handler |
| host.gd h_8FDE42 | 8F:DE42 | none (dp $02/$08/$46/$48) | none | handlers.gd:591 end of _object_tail |
| host.gd h_8CA144 | 8C:A144 | X = font record offset | none | handlers.gd:533 end of handler |
| host.gd h_90A372 | 90:A372 | X = cell list, A = requested frame | none | handlers.gd:464 end of handler |
| host.gd h_90A2A7 | 90:A2A7 | none (dp $06/$0A/$0C/$0D) | none | handlers.gd:470 end of handler |
| host.gd h_8CD0B8 | 8C:D0B8 | A = text record | none | handlers.gd:448 sets Y from dp $8E; the next host's A is dead |
| host.gd h_8CC906 | 8C:C906 | none | none | handlers.gd:412 fetches, sets Y |
| host.gd h_8CC920 | 8C:C920 | none | none | handlers.gd:455 restores Y |
| host.gd h_8084C9 | 80:84C9 | A (high byte kept) | A, X, Y, S, P (N/Z/m/x set, carry and V as they came), DB as it came; the checks compare A X Y carry S | vm_adapter.gd:548-558 copies them to the pass host; chain/runner.gd:724 host_regs -> term_regs -> runner.gd:336 host.reset for the boot run at 80:8034 |
| (landed objpass.gd f_8FB045) | 8F:B045 | its own | X | handlers.gd:594 `vm.wr16(0x0341, vm.rx)` (run_for_vm hands X to the VM) |
| pass/vm_hosts.gd h_8FC279 | 8F:C279 | none (dp $4C/$44/$46/$48) | none | handlers.gd:609 end of _position_tail |
| pass/vm_hosts.gd f_8085D8 | 80:85D8 | none | none | handlers.gd:519 next host 90:94B0 loads A/X/Y itself (objpass.gd:1207-1216) |
| pass/vm_hosts.gd f_90CD19 | 90:CD19 | none (dp $4C) | none | objpass.gd:2156 reloads X from dp $4C |
| host.gd _push_handler_return | the handler's JSL | none | S (the RTL target) | the seams' RTL |
| host.gd exit_snapshot | (checks) | A X Y C S | the snapshot | test_vmhost.gd, vm_demo_check.py (live ones compared) |

`vm.rc` (the carry the VM hands to the next host call) is no host's input: every host sets or ignores carry before
reading it, so no seam hands carry back. `run_for_vm` (callers vm.gd:191, vm_adapter.gd:531) writes back only the
declared live outputs (`LIVE_OUTPUTS`).

Outbound (hosts.gd; the readable routines call landed register-model routines outside this directory):

| seam | routine | registers set | register read back |
|---|---|---|---|
| vmh_tile_at | 90:981A (entity/movement.gd) | X = x, Y = y | A = tile |
| vmh_tile_class | 8F:A8C5 (entity/movement.gd) | A = tile | none (dp $44) |
| vmh_follow_track | 8F:A784 (entity/path.gd) | none | none |
| vmh_restart_track | 8F:98E8 (entity/path.gd) | none | none |
| vmh_start_path | 8F:A75B (objpass/anim.gd) | A = script, X = track, Y = object | none |
| vmh_wake_script | 8C:D3D9 (entity/path.gd) | A = wake mask, X = script | none |
| vmh_free_track | 8F:98C7 (entity/path.gd) | X = track | A (= no track) |
| vmh_counter_changed | 8F:911A (objpass/anim.gd) | A = counter, X = Y = object, carry set | none |
| vmh_palette_request | 90:CD7F (entity/palette_request.gd) | A = request word | none (it returns for 90:CD19) |

## The bridge

`run_for_vm(vm, target, op, draws)`: the host starts from the VM's A/X/Y and its carry, D = 0, DB = $80 for the
handlers that set it (opcodes 47, 51, 55, 9A) and $7E otherwise; a WRAM read falls through to the VM state (its
stores over the call's bank-$7E image) and to the call's bank-$7F image; the host's stores go into the VM after the
return, and the declared live exit registers become the handler's. Nothing the original computed is fed.

## Checks

    python3 native/checks/vm_demo_check.py capture --out DIR [--entropy High] [--f1 6650]   # calls.jsonl + units.jsonl
    python3 native/checks/vm_demo_check.py units --cap DIR [--cap DIR ...] --receipts DIR    # every host call (unit)
    python3 native/checks/vm_demo_check.py check --cap DIR ... --program FILE --receipts DIR # composed
    godot --headless --path native --script res://engine/vmhost/test_vmhost.gd -- JOB.json OUT.json

Readable mode (the default): written cells, I/O stores, named events, RNG draw sites and unrecorded reads are
compared exactly, exit registers only where a seam declares them live; every other differing exit register is
printed per routine (`undeclared`). `--full-registers` keeps the landed rule (A/X/Y and carry, equal or untouched
on both sides when the VM does not model the register at the call) and is meant for the reference files run from a
tree that has them at their engine paths (`--vm-dir`).

port-075: the VM bridge `run_for_vm` runs each routine with the handler's inputs by role (`vmx_run_routine`); the
h_XXXXXX seams in the table above now live in test_vmhost_seams.gd (the unit replays' entry surface), `vm.rc` and
the VM's register mirrors are gone (engine/vm/README.md, port-075 section, lists the remaining boundary lines).
