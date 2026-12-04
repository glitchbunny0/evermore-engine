# engine/objpass — the object pass 8F:AF5F (missions port-037, port-059)

## Jungle hand-over

The jungle's `8F:D97B` hand-over is an event, not a terminal rule. Its diagnostic
prints the logic frame, striker, selected target, and zone before the inherited
readable range/pursuit/strike decision runs. Target choice is not replaced or
forced; `anim.gd` already implements the party chooser and dog behaviour.
The object-script `90:8815` arm now reselects standing animation when its footprint
is clear and reloads the resulting cursor and bank, including when selection keeps
the existing script. The strict original-call replay also requires animation
selection to read the old cursor bank only when the script-word comparison ties;
`anim_set_animation` now preserves that conditional read. Unknown routines still
stop by name.

The recorded-call adapter is `engine/entity/test_jungle_strike.gd`; its capture and
comparison driver is `native/checks/jungle_strike_check.py`. Original sessions,
first-entry census, check-path results and own-clock logs live in mission receipts,
not in these sources. The menu reached by a Y press remains outside this work.

> port-079: the engine keeps no 65816 register file any more (the root is `engine/entity/memory_host.gd`, memory and
> I/O only; `native/checks/register_census.py` reads measure 0 and strict 0 in every file). Every system is a plain
> call with named arguments and returned values; the register entries the unit replays need live test-side
> (`test_*.gd` adapters and the overlays in `native/checks/cpu/`). Sections below that describe seams, register-file
> adapters or functions port-079 deleted (`legacy_call`, `random_word`, `anim_BRIDGES`, `anim_init_entries`, the engine `run_routine` dispatch) record earlier missions' state; the code and
> `engine/chain/README-registers.md` ("port-079") describe the current one.

The frame-logic pass 8E:E3EF calls the object pass 8F:AF5F once per pass. `objpass.gd` is the pass, the object
lifecycle and the object-script interpreter as readable native logic (port-059): game state keeps the original WRAM
layout (named cells and slot fields), ROM tables are read from the gated image at their original addresses, and the
control flow follows the game's decisions. The script bytecode stays original data: the interpreter dispatches on
the opcode read from the script (its handler table 90:8000 is read from the ROM and keys the `run_handler` match;
an address there is the table's value, never an instruction address of ours). `objpass.gd` extends `anim.gd` (the
animation step 8F:CBB3: its header routines readable since port-066, the object-type handlers since port-070),
which extends `../entity/entity.gd`; calls into those go through their legacy entry points unchanged (`legacy_call`). The line-by-line transcription the rewrite
replaced is kept as the test oracle at `native/checks/reference/objpass/objpass.gd` (byte-identical to the pin;
nothing under native/engine or native/poweron loads it at run time).

## Files

    system.gd         the shared contract: ROUTINES = [8F:AF5F], run(host, routine)
    objpass.gd        the readable pass, interpreter and lifecycle (port-059)
    anim.gd           the animation step 8F:CBB3, its header routines and the status bar 8F:911A (readable, port-066);
                      the object-type handlers of the 8F:CB75 table (readable, port-070; see "anim.gd" below)
    rng_step.gd       the RNG step 80:859B on its state cells (named event `rng_step`)
    sound.gd          the sound senders' main-CPU side (named events `sound`)
    test_objpass.gd   headless replay of recorded calls (checks/objpass_check.py drives it)

## What objpass.gd holds

| routine | readable function | what |
| --- | --- | --- |
| 8F:AF5F | `object_pass` | records, spawner, sweep, then per active object: map word, walk counters, timer pair, state hook, animation, scripts; the effect scan |
| 8F:91E6, 8F:81C9, 8F:8388 | `leader_record`, `load_plain_record`, `load_fixed_record`, `leader_stats` | the leader's record requests and derived stats |
| 8F:9441, 8F:855D | `second_record`, `second_stats` | the second record and its derived stats |
| 8F:DD65 | `spawn_tick`, `spawn_record` | the spawner (the PPU multiplier for the timer; the inner-view hold 8F:DDDB since port-166) |
| 8F:DBDE, 8F:DC7A, 8F:A8E4, 8F:A8EC | `activity_sweep`, `ambient_point`, `walk_class_at`, `walk_class_for_tile` | the activity sweep, the ambient point |
| 8F:C3A4, 8F:C446, 8F:C4A9, 8F:B24C, 90:817B | `activation_test`, `in_camera_window`, `wake_object`, `sleep_object`, `move_list`, `write_script_pointer` | wake / sleep and the list moves |
| 8F:B045, 8F:B26F, 8F:B055, 90:CD19 | `create_object`, `palette_init` | creation |
| 8F:DEEB, 8F:B2CF, 8F:B28F, 8F:A893 | `release_spawned`, `free_object`, `release_object`, `release_object_track` | release and freeing |
| 8F:C185, 90:8124, 90:D87B, 80:870C | `state_hook`, `restart_after_hit`, `damage_task`, `decimal_digits` | the state hook, the damage-number task, decimal digits (the hardware divider) |
| 90:80D2 and 23 handlers | `run_scripts`, `run_handler`, `handler_*`, `sound_bypass` | the object-script interpreter |
| 90:DE81, 90:DCE3, 90:DFCC, 91:CA79, 91:CA90, 80:AEAB | `effect_scan`, `spawn_effect`, `bolt_effect`, `bolt_walk`, `bolt_step`, `direction_of`, `tangent` | effect entries and the bolt walk |
| 90:94B0, 90:937E, 90:93AF, 90:93E4 | `pause_camera`, `redraw_map`, `redraw_map_rows`, `copy_map_words` | the pause camera and the BG map redraw |

Arms no recording reached end in `stop("<address> ... arm not transcribed")`: an error by name, never a guess.
Quirks of the original stay as arithmetic on values, each written once with a comment: `below(a, b)` (the top bit of
the 16-bit difference, a CMP read through N), carries folded into the sums that take them (the ambient point's
grid offsets, the bolt jitter, the spawner timer, the redraw's row stride), the state hook's facing flip indexed by
the timer value, the word increment of the duration byte in handler 44.

The RNG step rotates one bit into its state: the original hands it whatever carry its caller's last unsigned test
or sum left. The readable code computes that bit as a named value at each draw site (`random_word(site,
rotate_in)`): the spawner's exit bit — its last unsigned test on the no-spawn path, the creation's palette
request's bit when it spawned (`spawn_tick`/`spawn_record` return it, the sweep's first draw takes it) — the
idle logic's last test (into `ambient_point`), the ambient drop tests, the spawn window test, the opcode's tick-end
bit (handler
1F), clear after the operand doubling (handler 2F), set after the bolt's leg test. The animation step is entered
with the walk-counter sum's carry, or the state hook's last test when the hook runs (`state_hook` returns it).

## Seams

Seam functions (marked `# seam` above their `func` line) are the only code that touches the register file. Entry
seams take their inputs as the original's callers pass them and set only the registers some caller outside the
fence reads afterwards; they return like the original (`rtl()` / `rts()`).

| seam | inputs | live outputs | caller lines that read them |
| --- | --- | --- | --- |
| `f_8FAF5F` | none (memory) | none | engine/objpass/system.gd:24 (`run_routine`); the data bank is $7E for the legacy callees and given back |
| `f_8F91E6` `f_8F9441` `f_8F8388` `f_8F855D` `f_8FDD65` `f_8FDBDE` `f_8FDC7A` `f_8FAC34` `f_90A655` `f_90DE81` `f_8FC185` | none (memory, dp $4C) | none | the routine table (`run_routine`, system.gd TRANSCRIBED, the units replay) |
| `f_9080D2` | Y = the object | none | the units replay (the pass calls `run_scripts` directly) |
| `f_80870C` | A = the value | X = the digit count | engine/objpass/anim.gd `anim_decimal_digits` (8F:917E and 8F:91BB; `anim_draw_counter` keeps the first count, 8F:9182 STX $14) |
| `f_8FA8E4` | dp $46 / $48 | none | engine/objpass/anim.gd `anim_classify_probe` (8F:DA9C; `anim_aim_track_at_probe` reads memory only) |
| `f_8FA8EC` | A = the tile word | none | engine/vmhost/hosts.gd:1303 (8F:AA42; 8F:AA4A pulls A, the carry comes from 8F:9866) |
| `f_8FB045` | dp $02 / $08 / $46 / $48 | X = the object; A Y C as 90:CD19 left them | engine/vmhost/host.gd:72 (run_host) then host.gd:135-138 (vm.ra / rx / ry / rc) |
| `f_8FB28F` | Y = the object | A X Y | engine/pass/vm_adapter.gd:268 then vm_adapter.gd:271-273 (ra / rx / ry; ry reaches later sound senders) |
| `f_90DCE3` | dp $02..$08 / $46..$4A / $4C | A X Y | engine/pass/vm_adapter.gd:299 then vm_adapter.gd:302-304 |
| `f_9094B0` | none (memory) | A X Y | engine/pass/vm_adapter.gd:709 then vm_adapter.gd:718-720 |
| `f_90CD19` | dp $4C | the exit condition bit (`create_object` keeps it in `creation_condition`; `spawn_record` returns it) | engine/pass/vm_hosts.gd:58 overrides it (scene-start objects); `create_object` calls it through `legacy_call` so the override applies |
| `run_routine` | the routine address | per routine above | engine/objpass/system.gd:24 |
| `rng_step` | the site | A C V X Y (the draw) | anim.gd's `anim_random_draw`, the entity code (`_draw_random`) |
| `sound` | the site, the sender; A, Y | as the sender leaves them | the entity code (legacy sound sites) |
| `reset` | the recorded registers | none | the replays (test_objpass.gd run_call) |

Adapters (seams inside the fence, from readable code into the register world): `legacy_call` (a legacy routine
with its register inputs, its results returned as values), `legacy_map` (90:9A9D on the map system), `legacy_sprite`
(80:9032 on the sprite system), `random_word` (the RNG named event, its value and result bits returned),
`emit_sound` (a sender with explicit command and argument), `absent` (a fed call, named), `apply_named_result` and
`named_return` (a recorded named-event return, replays only).

## I/O, rows and events

Port stores go through `port_store(bus, value, width, row_pc)`: the io list gets the stored value and width at the
original bus address; for the ports the picture provider follows (chain/rows.gd PORTS and the DMA registers) the
row carries the same value and width. The RNG step and the sound senders stay named events. `lbl()` is dropped from
the readable code; the dropped labels are listed in the mission receipts with the check that none is a text call
entry (8C:A960 / 8C:B2F2) or a text call's return address.

## The RNG state after a draw

The RNG step 80:859B is a named event: its handed-back registers and the state it leaves in $0133..$013A (recorded
by the capture on the event as `state`) are its outcome. Code after a draw reads that state; the host serves it
from the event, never as the call's own writes.

## Replay modes (checks/objpass_check.py check --registers)

`declared` (default): the readable engine; written cells, I/O stores, named events, RNG draw sites and unrecorded
reads compared exactly, exit registers only for the seams' declared live outputs (the undeclared ones that differ
are counted as a diagnostic). `full`: the reference transcription with every exit register compared (diagnostic).

## anim.gd (port-066): the animation step and its header routines, readable

`anim.gd` holds the animation step 8F:CBB3 and the routines its header lists as readable native logic (the section
"readable"), in the same form as objpass.gd: named cells and slot fields in the original WRAM layout, ROM tables
read at their addresses, structured control flow, functions with parameters and return values. Every new
class-level name carries the prefix `anim_`; the inherited names it reuses are path.gd's track and direction
constants and its readable routines (`restart_track`, `update_goal`, `direction_value`, `try_step`). The block-form
transcription it replaced is the test oracle at `native/checks/reference/objpass/anim.gd` (byte-identical to the
pin f29e429; never loaded at run time).

| routine | readable function | what |
| --- | --- | --- |
| 8F:CBB3, 8F:D284 | `anim_step`, `anim_raise_alert`, `anim_raise_party_alert`, `anim_idle` | the step: entry words, alert levels, track / stand / type handler / idle |
| 90:8124, 90:811B, 90:824B, 90:8279, 90:828E | `anim_set_animation`, `anim_set_scripted_animation`, `anim_set_type_animation` | animation sets (per-facing selection, restart only on a new script) |
| 8F:9828, 8F:9855, 8F:98AF | `anim_acquire_track`, `anim_acquire_near_track`, `anim_release_slot_track` | the object's track from / back to the free list |
| 8F:9BC6, 8F:9BD5, 8F:A914, 8F:A92E | `anim_follow_track`, `anim_facing8_of_bytes`, `anim_smaller_size`, `anim_axis_distance` | one step along a track (trial step, facing, step length) |
| 8F:9D6E, 80:AE77, 8F:A9B6 | `anim_face_point`, `anim_facing_of_delta`, `anim_facing8_of_delta` | facings toward points and vectors |
| 8F:A73B, 8F:A75B | `anim_aim_track_at_object`, `anim_aim_track_at_probe` | a track's goal (then path.gd's goal test 8F:A6D4) |
| 8F:AABC | `anim_route_cost` | the remaining route's cost (8-bit arithmetic of the original kept as values) |
| 8F:AB1F, 8F:AB43 | `anim_random_facing_toward_probe`, `anim_wander`, `anim_random_bit` | wandering about a point (random bit reservoir 7E:0E96) |
| 8F:D645, 8F:D678 | `anim_spot_party_member`, `anim_member_in_reach` | spotting the boy or the dog |
| 8F:D731, 8F:D7D9, 8F:D823 | `anim_choose_target`, `anim_target_in_reach`, `anim_pick_party_target` | targets |
| 8F:D932, 8F:D97B, 8F:DA51 | `anim_track_or_wait`, `anim_target_out_of_range`, `anim_keep_home_range` | track-or-wait, the striking box, the home range |
| 8F:D169, 8F:D1A0 | `anim_pursue`, `anim_pace_pursuit` | pursuit pacing by route cost |
| 8F:911A, 80:8650 | `anim_draw_counter`, `anim_draw_digits`, `anim_queue_vram_transfer` | the party counters on the status bar, the VRAM transfer queue |

Quirks stay arithmetic on values, each written once: `anim_below` / `anim_below8` (the top bit of the 16 / 8-bit
difference, CMP read through N), `anim_negate` and `anim_size` (DEC + EOR #$FFFF), carries folded into the sums that
take them (`anim_set_animation`'s facing-pair offset, `anim_target_y`, `anim_draw_counter`'s start column and
digit tiles, `anim_target_out_of_range`'s height chain), the condition bits a routine leaves for its caller returned
as values (`anim_facing8_of_delta`, `anim_face_point`, `anim_route_cost`, `anim_draw_counter`). The RNG step's
rotated-in bit is computed at every readable draw site (8F:AB1F: set; 8F:AB53: the bit the reservoir shifted out;
8F:D650: the alert test; 8F:D2A3: the waiting-state test). Port stores go through `anim_port_store` (the io list
and the provider rows with value and width, as objpass.gd's `port_store`); the ring end 7E:013D is written through
`store` so the pass host's ring hook sees it.

### Set aside (no recording ran them)

Counted per block of anim.gd in anim.gd's own dispatcher `g_run` (a private two-line counter patch, never landed;
coverage keyed by file and block), over the default demo (`demo_segment_check.py run --native --frames 6581`) and
the banked --entropy High inputs port-051 in-vhi1 and port-050 in-vhi2 (`native_records.py run`). A routine is an
entry (header, JSR/JSL target in the file) with every block reachable inside it (an indirect JSR continues after
its return). None of these routines' blocks ran in any of the three sessions; they moved unchanged to
`native/checks/reference/setaside/objpass/anim.gd`, and entering one stops by name
(`stop("set aside: <name> <address>")`, `anim_SET_ASIDE`):

| address | name | entered from (kept code) |
| --- | --- | --- |
| 80:8597 | `clear_request_bits` (TRB $0104) | 90:82CA (set aside by port-070) |
| 8C:D232 | `start_linked_thread` | 8F:ABEC (set aside) |
| 8C:D241 | `start_thread` (thread directory 93:8000) | 8C:D232, 8F:ACCF (both set aside) |
| 8C:D2FD | `queue_thread` | 8C:D241 (set aside) |
| 8F:A893 | `release_track_of_slot` | `anim_follow_track` (an inactive track with no step left) |
| 8F:A8A7 | `release_track_and_store` | 8F:A89F (set aside) |
| 8F:A8B0 | `store_track_handle` | 8F:A8AC (set aside) |
| 8F:AB9E | `find_object_ahead` | readable since port-108 (`anim_find_object_ahead`; the boy's and since port-155 the dog's caller) |
| 8F:AC35 | `probe_walk_class_around` (with its 8F:C394 table continuation 8F:AC4C..8F:AD01) | 8F:CF10 (set aside by port-070) |

### Block form left for the next wave

None since port-070: the object-type handlers are readable (section "anim.gd (port-070)" below).

### Seams (anim.gd)

Seam functions are marked `# seam` above their `func` line; they are the only code of anim.gd that touches the
register file (at most 12 code lines each).

| seam | inputs | live outputs | caller line that reads them |
| --- | --- | --- | --- |
| `f_8FCBB3` | Y = the object | none (its RTL, unless the type handler's return already was the step's) | engine/objpass/objpass.gd:491 (`legacy_call`; :492 `run_scripts(slot)` reads memory) |
| `f_8F911A` | X = the party record | C | engine/objpass/objpass.gd:1679-1680 (`condition_bit = last_callee_bit`); pass/hud.gd:1143, :1165 and vmhost/hosts.gd:88 read none |
| `f_8F98AF` | Y = the object | X, Y | engine/pass/vm_adapter.gd:315-317 (`h.Y`), :457-462 (`h.Y`, `h.X`) |
| `f_8FA75B` | dp $4E, $44, $46, $48 | none | engine/vmhost/hosts.gd:65 (`vmh_start_path` returns nothing) |
| `g_run` (with `_gb`, `_g_s0`, `_g_rts`, `_g_rtl`) | the entry address; registers as the original's callers pass them | per entry seam (below) | engine/objpass/objpass.gd:221-222 (`run_routine` for `G_ROUTINES` and 8F:911A), objpass/system.gd TRANSCRIBED (the units replay), engine/pass/vm_adapter.gd:390 (90:8124) |
| `G_ROUTINES` (frozen), `anim_BRIDGES` | the routine table and its entry seams (`anim_init_entries` fills `_gb`, set-aside entries stop by name) | - | objpass.gd:221 (`G_ROUTINES.has`) |
| `anim_bridge_set_animation` (90:8124) | X = the set, Y = the object | A, X, Y | engine/pass/vm_adapter.gd:390 then :393-395 (`ra` / `rx` / `ry`) |
| `anim_bridge_*` of the routine table (80:AE77, 8F:9828, 8F:9855, 8F:98AF, 8F:9BC6, 8F:9BD5, 8F:9D6E, 8F:A73B, 8F:A75B, 8F:A914, 8F:A92E, 8F:A9B6, 8F:AABC, 8F:AB1F, 8F:CBB3, 8F:D169, 8F:D645, 8F:D678, 8F:D731, 8F:D7D9, 8F:D823, 8F:D932, 8F:D97B, 8F:DA51, 8F:911A) | as the original's callers pass them | the registers and flags the original leaves (8F:9828 / 8F:9855: X, N, A; 8F:9D6E: A, C; 8F:D731 / 8F:D823: A = X, Z; 8F:D97B: C; 8F:D932: C set; 8F:D645: X = the member; 80:AE77: A; 8F:AABC: A, C; 8F:A914 / 8F:A92E: A low byte, Z; 8F:D7D9: C, A; 8F:AB1F: A; 8F:911A: C; the others none) | the units replay (system.gd TRANSCRIBED through `run_routine`); `anim_bridge_stand_animation` is also 8F:D645's exit when nothing is spotted |
| `anim_run_type_handler` | the object, the handler index, the script byte | none: the handler's own return is the step's RTL (S lifted) | `anim_step` (8F:CBB3); `anim_handler_runs` counts its dispatches per table value for the replays |
| `anim_random_draw`, `anim_decimal_digits`, `anim_classify_probe` | site / value | A and the add-one bit; X = digit count; none | outbound: the RNG named event, objpass.gd 80:870C, objpass.gd 8F:A8E4 |

The replay's declared outputs (test_objpass.gd `DECLARED_OUTPUTS`): 8F:911A `c`, 8F:CBB3 none.

## anim.gd (port-070): the object-type handlers, readable

The animation step dispatches an object's type handler on the value of the 8F:CB75 table at its type's handler
index (`anim_run_type_handler` -> `anim_type_handler`, a `match` on the table value: data, never an instruction
address of ours). The handlers and the routines they reach are readable functions in the form of the port-066 part:
named cells and slot fields, structured control flow, parameters and return values; every new class-level name
carries the prefix `anim_`. The bridges the block form needed (90:811B, 90:824B, 90:8279, 90:828E, 8F:AB43,
8F:D1A0) went with it; the block table `_g_init` and the block functions are gone (`g_run` runs one entry seam).

| routine | readable function | what |
| --- | --- | --- |
| 8F:CB75 table | `anim_type_handler` | the dispatch on the table value |
| 8F:D2F5 (type 0) | `anim_hunter` | a roaming-flagged step runs as a roamer; else track step or wait, home range, party target, attack or settle |
| 8F:D714 (type 2) | `anim_type_handler` (`anim_set_stand_animation`) | stands |
| 8F:D03D (type 6) | `anim_dog`, `anim_dog_idle`, `anim_dog_down`, `anim_dog_to_goal`, `anim_aim_dog_at_goal`, `anim_track_arrived` | the dog following the boy: follow track, pursuit pacing, goal, target, idle states (sit, look, play) |
| 8F:CE61, 8F:CF85 | `anim_dog_leading`, `anim_dog_steer`, `anim_face_pad`, `anim_clear_bits`, `anim_set_bits` | the dog as the leader: alert, pad facing, call requests, excitement, steering |
| 8F:D6A5 (type 8) | `anim_watcher` | engages a party member it spots |
| 8F:D718 (type A) | `anim_roamer` | track step or wait then rest; chase a given target; home range then settle |
| 8F:D965, 8F:D087 | `anim_attack_or_settle` | approach, chase or strike by alert level and striking box (the dog: signed test against its level cap) |
| 8F:D9F5, 8F:DBC7 | `anim_strike`, `anim_engage` | face and engage the target (state 7) |
| 8F:DA17 | `anim_chase` | state 8: a track aimed at the target, else wander about it |
| 8F:DB76 | `anim_approach` | state 3: turn toward the target plus a random turn (8F:DAF6 table) |
| 8F:D8C1, 8F:D8F5, 8F:D90F | `anim_settle`, `anim_rest`, `anim_stroll`, `anim_clock_after` | no target: rest and stroll by the frame clock 7E:0B19 |
| 90:82D8 | `anim_set_alert_animation` | the set per alert quarter, the limited sets' budget bytes, the facing rewrite |
| 90:8260 | `anim_set_moving_or_standing` | the moving or the standing set |

Quirks stay arithmetic on values, each written once: `anim_clock_after` (a state's end time: the ADC pair whose
first sum never carries), the RNG step's rotated-in bit computed at every draw site (8F:D100: the state test or the
time test; 8F:D125: the time test; 8F:D149: set, the equal state test; 8F:D8FB / 8F:D915: the time test, the state
against 5, or set after a track wait; 8F:DBAB: 8F:9D6E's condition bit), the add-one bit added into the sums that
take it, TRB / TSB as `anim_clear_bits` / `anim_set_bits` (the cell written either way).

### One implementation per routine

8F:98C7 (the track release the settling path calls at 8F:D8C6) is path.gd's readable `release_track(track)` (the
ancestor under the `f_8F98C7` seam); `anim_settle` calls it and stores the empty handle itself, as 8F:D8CA's STA
does (the seam's only live output, A = $FFFF). Exact on the recorded calls: the seam is the ancestor function plus
that A and its RTL; no frame wait, no register read after it but A. Every other routine the handlers reach is
anim.gd's own readable function (port-066).

### Set aside (no recording ran them, port-070)

Counted per block of anim.gd at 66c6d3f in anim.gd's own dispatcher `g_run` (a private counter patch, never
landed; coverage keyed by block address) over the default demo (`demo_segment_check.py run --native --frames
6581`) and the banked --entropy High inputs port-051 in-vhi1 and port-050 in-vhi2 (`native_records.py run`). Of the
handlers' 194 blocks the sessions ran 101. A routine is an entry (the table's handler values, JSR/JSL targets, the
bank-90 animation routines entered by JML) with every block reachable inside it; untaken branches of a kept routine
(the leading dog 8F:CE61, the dog that is down 8F:D236, ...) stay, rewritten readable. Moved unchanged to
`native/checks/reference/setaside/objpass/anim.gd`; entering one stops by name (`anim_SET_ASIDE`):

| address | name | entered from (kept code) |
| --- | --- | --- |
| 90:82A8 | `turn_draining_alert` (8 blocks: alert drain, 80:8597, the turning set) | `anim_dog_leading` (8F:CF53, a turn request) |
| 8F:CEE0..8F:CF13 | the continuation of the 8F:AB9E call (its carry test, the 8F:C338 table call, the 8F:AC35 call; 4 blocks) | readable since port-155 (`anim_dog_leading`'s probe-request block) |



## Port-077: register passing inside the OBJECTS fence

Readable this round (no register passing inside the fence):

- objpass/sound.gd: the senders as functions of named values: `send(h, command, parameter, byte_caller)` (8C:84F1),
  `play_effect(h, effect)` (8C:8662), `load_song(h, song)` (8C:85E7), `start_song(h, song, parameter)` (8C:8581),
  `upload_program(h, bank, list_position)` (8C:835A), `echo_wait(h)` (8C:84D3); each returns its outcome (the
  handshake word, the upload's read position and last byte, the song order bits). The line-by-line form is
  native/checks/reference/objpass/sound.gd. The register entries other fences call stay: `run(h, target)`
  (chain/boot_host.gd, chain/mode_host.gd, pass/vm_adapter.gd, objpass.gd's frozen `emit_sound`) and the boot's
  `_835A` / `_84D3` / `_8527` (chain/boot_blocks.gd).
- objpass/rng_step.gd: `step(h, rotate_in)` returns {value, add_one, overflow}; `run(h)` maps it onto the register
  file for the frozen register seams (`rng_step(site)`, `random_word`). Reference: checks/reference/objpass/rng_step.gd.
- Seams only harnesses enter moved to test-side adapters (bodies unchanged except 8F:A8E4, which calls
  `obj_classify_probe_point()` in place of the same `walk_class_at` statement): anim.gd's routine-table entry seams
  (`anim_bridge_*` but 90:8124's, `_g_rts`) and objpass.gd's ENTRY_NAMES seams 8F:91E6, 8F:9441, 8F:8388, 8F:855D,
  8F:DD65, 8F:DBDE, 8F:DC7A, 8F:AC34, 90:A655, 90:DE81, 8F:C185, 8F:A8EC, 8F:A8E4, 80:870C live in
  test_objpass.gd `ObjUnitHost` (the units replay); entity_loop/loop.gd's 80:8F84, 8F:9A77, 8F:A47B, 8F:9E54,
  8F:9EB6, 8F:A409, 8F:A725, 8F:A914, 8F:A92E, 8F:A94A, 8F:A962 and path.gd's 8F:9E74 live in test_entity_loop.gd
  `ObjLoopUnitHost`. The engine's `anim_BRIDGES` keeps 90:8124 (pass/vm_adapter.gd `g_run(0x908124)`);
  `ROUTINE_ENTRIES` keeps 8F:97C8.
- Calls inside the fence that went through a register seam call the readable function: anim.gd
  `anim_decimal_digits` (objpass.gd `decimal_digits`), `anim_classify_probe` (`obj_classify_probe_point`),
  path.gd `_tile_shape` (`tile_shape_index`; seam f_909DED deleted), `_classify_current_tile` (`set_walk_class`),
  movement.gd's path follower calls (`follow_path`; `_follow_path_legacy` deleted); path.gd f_8FAA02 deleted (no
  caller). title_objects.gd's loop variable `rc` renamed `request` (not a register; the census's mirror rule).

Boundary manifest (every strict line left in the fence's engine files: file:line, kind, function, partner; `left`
= a diagnostic, its partner sits inside the fence or it is not a boundary). Totals: K1 22, K2 86, left 50.

Empty since port-079: no engine line works a 65816 register, flag, stack or instruction any more (native/checks/register_census.py: measure 0 and strict 0 in every file). The rows this manifest listed were deleted, moved to the harness side (native/checks/cpu/ register-file overlays, test_*.gd adapters) or became plain calls with named arguments and returned values.

## Port-084: the engine's whole sound-port stream (ENGINE-SOUND)

- The driver transfer 8C:8417: `sound.gd transfer_driver(h, bank, list_position)` (the IPL protocol by value: the
  ready signature and every echo taken as given; per block the address, $2141 := 1, the kick $CC / the next counter,
  then index and byte per byte; the end entry's start address with $2141 := 0; $9F := 1). chain/boot_blocks.gd
  `boot_sound_init` runs it for the lists `boot_DRIVER_LISTS` in bank `boot_DRIVER_BANK`; the upload command $0E
  that follows carries `final_list_position`, the read position the second transfer leaves behind (8C:8527 sends it
  as its parameter).
- The echo law: 8C:84F1's wait for the driver's echo runs out after $2800 tries and then takes the echo on port 2
  as the old counter. The soft reset clears WRAM (the DMA at 80:8136..8171) before its three sends (80:8201), so $9F
  reads 0 while the driver still echoes the last counter it was sent: the sends continue from that echo. The
  driver reset (command $48) restarts the driver, which echoes its start value 1 (as after a transfer's start
  jump), so the next send (the options send $16) continues from 1. `Sound.echo_law` is on only in the free run
  (chain/runner.gd `replay_free`); recorded-call replays keep the recorded law (the echo equals $9F).
- The second cycle: the runner's job field `second_cycle` (set by poweron/pipe/native_source.gd, the measure path)
  continues the run after the soft reset's boot path (runner.gd `bnd_after_terminal`, `mode_call`) with the next
  mode entry and its passes on the tape's timing, as after power-on, to the timing's last pass. The demo's records
  still end at the native run's own soft reset (the pipe counts the later records, never pushes them).
- The stream export: the environment variable `ENGINE_APU_STREAM=<file>` makes `replay_free` write every port store
  as bytes, one per line `<frame> <port 0-3> <byte hex>` (a word store low byte first; frame = the runner's current
  timing step: 0 on the power-on path, the mode entry's or the pass's frame, the terminal pass's frame on the soft
  reset's boot path). An environment switch keeps the measure's job and audit unchanged. Check it with
  `native/checks/apu_stream_check.py check --capture <chipref capture dir> --stream <file>` (strict, no resync).

## Port-086: the live sound chip (AUDIBLE)

- `sound.gd _port` hands every byte it stores to an APU port to `Feeder.deliver(port, value)` (native/audio/feeder.gd)
  while the feeder is on, in the same order as the port-084 stream (a word store low byte first). chain/runner.gd
  `replay_free` calls `Feeder.start()` right after it sets `Sound.stream_on`, and `free_finish` calls
  `Feeder.finish()` first. Plain calls only: the feeder reads no engine state and writes none.
- The feeder is on only when native/audio/audible.py sets it up through the environment (`NATIVE_AUDIO_*`); every
  other run prints one line `sound off: <reason>` and runs exactly as before. Without the built extension
  (audio/godot-host/build.sh -> native/audio/bin/) the reason names the missing library.

## Own audio consumer

The historical schedule-only activation note above is superseded by explicit
`NATIVE_AUDIO_MODE=own`. The default remains unchanged. `sound.gd` now declares
protocol at the originating sites: `transfer_driver` calls `ipl_ready`; transfer
index bytes are `handshake`, their accompanying data bytes are `partner`;
`send` calls `begin_send` and marks its stores `send`; `echo_wait` announces the
engine's current counter before returning the same engine value as before.
The word-store adapter labels its high byte as a data partner only for an
upload handshake word, not for a command word.

The `stream_frame` setter forwards frame requests to the feeder for the
measure runner. Its stored frame and the exported stream stay unchanged.
The feeder's waits and clock affect only the chip. No return value changes
the host, the engine's `driver_echo`, or the handshake counter. See the own
mode section in `native/audio/README.md` and the latch integration checker;
play-default activation is deliberately not part of this change.

## port-148: the boy as the follower
- 8F:CFFB `anim_boy_following`: with the dog leading (SELECT, pass/small.gd `pass_switch_leader`), the boy's type
  handler 8F:CFF3 aims his follow track at the dog (8F:A73B), paces the pursuit (8F:D169), takes a target at his
  target level 7E:0B09 (8F:D731) and approaches (8F:DB76, alert below his level setting's cap, 7E:0B0B), chases
  (8F:DA17) or strikes (8F:D9F5) it; with no target his track goes back (8F:98AF), state 4, standing set (90:828E).
  Checked on the original's recorded animation steps of the boy by checks/dog_switch_check.py.

## port-155: the dog's action probe
- 8F:CEDD with its continuation 8F:CEE0..8F:CF13, in `anim_dog_leading`: a probe request (the mask 7E:0B25 taken
  from 7E:0104) runs the action probe 8F:AB9E — `anim_find_object_ahead`, readable since port-108 for the boy's
  caller (8F:CDAC); with port-155 both callers are readable. A find ahead ends the step standing
  (8F:CF57 → 90:828E; the found object's own thread is started inside the probe, 8F:ABEC). No find, and the walk
  attributes of the dog's map cell ahead decide (8F:CEE2, `anim_cell_ahead_attributes(dog, 8F:CEEB)` — the same
  routine as the boy's 8F:CDAF, the multiplier store at the dog's own site) — a tile without bit 15 hands the step
  to the excitement test's member branch (8F:CF5B: a down dog's excitement clears, an alive unheld one gets excited
  and takes its alert set 90:82D8, a held one goes on to the tail), a tile with it runs the trigger probe around
  the dog (8F:CF10 → 8F:AC35, `anim_probe_triggers_around`, its return ignored) and the step continues at the
  excitement test (8F:CF14).
- On the recordings every dog B takes the no-find road: S447's pA/pB (oracle exec arms at 8F:AB9E with the
  pushed return 8F:CEDF) and the a1 list enter it from the dog's caller and find no object — the probe starts no
  thread (8C:D232, armed in S445, never ran) — so no recording reaches the found branch; that branch is
  transcribed with the rest (the standing set; the found object's thread starts inside `anim_find_object_ahead`).
  90:82A8 (a turn request) remains set aside.

## port-157: a party member's fall
- 90:84C4 `object_defeated` takes the party's branch for a slot at 7E:4E89 and up. A member with a pending defeat
  thread (+$68 bit 9) starts that thread (8C:D232, as for an enemy) and leaves the rest to it; a member without one
  falls through 90:84E9 (`party_member_falls`): its status effects end (91:BA16 `end_status_effects`: its own
  palette line back first, 90:CDFF `restore_own_palette_line`, the member's record reloaded into the cache), and
  any member but the dog (7E:4F37) hands its slot to the pass's scene state 7E:143E, which the next frame-logic pass
  reads (8E:E41F: the fall scene 8E:E124 before the VM). Both roads end in the step's common tail 90:84B1 (no
  damage pending, +$76 = 0: the state word +$12 drops its hit bits).
- Set aside by name (no recording reaches them): the second-chance arm 90:84F0 (+$AC set: health 1 and 91:9759,
  8F:C02F, 91:973E, 8C:C8E4) and the end of a running status effect (91:BA61 with its arm table and 91:B9F0).

## port-166: the spawner's inner-view hold
- 8F:DDDB (`spawn_tick`): a point whose row lies inside the inner view (dy from $FFF0 to below $0110) spawns only
  when its column (dx, kept in Y) lies outside the inner view; inside it on both axes the record waits for a later
  visit (8F:DDE5). The exit condition bit is the column test's.
- Reached by the boy's walk out of the starting village by its east exit: the Eastern Forest's spawn record (its
  first enemy flower) waits in the inner view, then spawns; the dog's fight with the flower runs on the landed
  watcher, dog and defeat routines. An oracle dispatch census over the forest arrival and fight (VM opcodes,
  object-script handlers, type handlers) named no routine outside the landed set.
- Set aside by name (no recording reaches it): the record's running-timer arm 8F:DD90 (+$08 nonzero: the timer
  counted down by the clock period 7E:6183); an exec arm at 8F:DD92 on the original over the forest arrival and
  fight never fired. Checked headless by test_spawn_calls.gd.

## port-168: the spawner's running-timer arm
- 8F:DD90 (`spawn_tick`): a record whose timer (+$08, written by 8F:DDED's spawn through the PPU multiplier) is
  nonzero counts it down by the clock period (7E:6183, the wrap's stored clock) on every visit; a difference that
  stays non-negative leaves the record for a later visit (8F:DD99 BPL back to the ten-record loop), one that runs
  past zero clears the timer (8F:DD9B) and the spawn checks run in the same visit. The subtraction's borrow is the
  spawner's exit condition bit while the record waits.
- Reached by the boy's walk east through the Eastern Forest: a record set by an earlier spawn waits out its timer
  while the walk east passes the forest's further spawn records, and the run continues exact through the dog's
  fight at the exit, the zone change into the Quicksand Field (zone 89) and the boy's walk-in. Checked headless by
  test_spawn_calls.gd (the waits, the clear-past-zero, the exit bit).

## port-170: the shop ring's window icons
- 90:8CF3 (`shop_style_icon`) and 90:8D32 (`shop_currency_icons`): two object-script handlers the shop ring's
  window objects run (dispatched from 90:80EC like every handler). The first takes the window pattern's sprite
  from the script's long-pointer table (indexed by the pattern word $0B15), the second the active currency's
  sprite (indexed by $2348) and, when $05AB bit 0 is set, a second icon; each requests its sprite through
  80:9032 and steps the script cursor past its table. The tables stay in the ROM.
- Reached only inside the shop (zone 53's merchant). Checked headless by the shop ring's composed replay
  (`engine/ring/test_ring.gd` with a shop job, every frame wait of the recorded ring compared).

## port-172: the swamp's first wake (partial)
- 8F:C458 (`wake_object`): a definition whose byte at 8E:0007 has bit 0 set wakes only with a free part-list
  record ($58AF up to $5DC3 in steps of $82; free while its first word is 0). The record is cleared (8F:C4E9,
  `clear_part_list`), names its object, and the object's +$86 names the record; with none free the object stays
  asleep for this visit (8F:C46B: the counts keep their bumps). The sprite requests read the record as the
  object's part list (sprites/requests.gd).
- 90:8872 (`handler_part_list`): the object-script opcode that fills the record from the script stream (8F:C997):
  a part count into the record +2, then runs of a repeat count and a three-byte frame pointer written into that
  many 14-byte part entries from the record +4; the cursor ends past the last run.
- 90:88B3 (`handler_part_entry`): the opcode that sets one part entry (8F:C873): a byte offset into the record
  picks the entry, then words from the stream into its +3, +4 and +$C; the cursor ends six bytes on.
- 90:8880 (`handler_part_list_frame`): the opcode that steps the record a frame (8F:C89A, `part_list_step`), then
  takes the first entry's x and y positions (record +$0B and +$0D), sign-extended, into the object's +$42 and +$44.
  Per part (14-byte entries from +4) each axis eases toward its target: a counter below 3 lands the position on the
  target; otherwise the counter counts down and the PPU multiplier (D = $2100, `ppu_multiply`) weighs the distance
  left by the count's table word at 8F:CAAD and the speed by the word at 8F:C9E5; their middle words add onto the
  position word, and the speed becomes that step / 16, rounded. The tables stay in the ROM.
- 8F:D6BF (anim.gd `anim_ambusher`, with 80:ADEF `anim_eight_way_facing`): a type handler. An alert object rolls
  under its type's spotting chance, tests the leader against its type's reach box and, inside it, faces the leader
  eight ways and engages it; otherwise it takes its type's moving animation (90:824B).
- Reached by zone 103's first enemy (a multi-part enemy of 50 HP) as it wakes; checked headless by
  test_objpass.gd (job modes wake_calls, handler_calls, part_list_calls, part_list_frame_calls) on recorded calls
  of the original.

## port-175: the swamp's first sleep (partial)
- 8F:C4B6 (`release_part_list`, the +$86 nonzero arm of the sleep 8F:C4A9): an object that holds a part-list
  record gives it back as it sleeps. The record's first word — the word the wake's free scan reads, the owning
  slot while held — is zeroed and the object's +$86 link is cleared; the record's other words keep their values
  (a wake that takes the record again clears the whole $82 bytes itself, 8F:C4E9). On the banked banks3 route the
  first such sleep is zone 103's first enemy (a multi-part enemy of 50 HP, holding the record since its wake) at
  f68215, off camera; the record it frees is re-taken by the next wake six frames later (f68221).
- Checked headless by test_objpass.gd (job mode wake_calls) on recorded calls of the original (the sleeps of the
  stretch 67371..68440, two of them with a record); job.plant "keepword" (the release skips the record's word)
  fails those two calls.
- Set aside by name (no recording reaches it): a record with no parts at 8F:C89A (its count would wrap).

## port-201: repairs for the recorded-call check
- The trigger probes 8F:AC35 (`anim_probe_triggers_around`) and 8F:AC62 (`anim_probe_step_triggers`) and their
  shared box scan 8F:AC7F return the original's carry: clear when a script started (8C:D241 leaves it clear), set
  when none did. The boy's control takes that carry as it is.
- The state hook's doc comment (8F:C185) sits above `state_hook`; `miss_hook` keeps 8F:C150's.
- 8F:D1A0 is `anim_pace_decide`: the route cost and the decided step with the carry the original leaves where its
  call ends (an RTS, or the PLA that drops the caller's return); `anim_pace_pursuit` runs the decided step.
- The fixed palette lines have an entry each, 90:CE9B `fixed_palette_line_6` and 90:CEB5 `fixed_palette_line_4`,
  over the shared body `fixed_palette_line`; the timed effect 90:DEAB is `timed_effect_any_class` over
  `timed_effect` (90:DEA3 pushes the current object's +$18 instead).
- The end of a running status effect (91:BA16 `end_status_effects`) is transcribed for the arms the recordings
  reach: 91:BA61 `end_status_effect` (the arm table 91:AE13), the arm 91:B3A9 `end_arm_unbind`, an arm that only
  returns, 91:B896 `remove_status_effect` (its carry-clear arm) and 91:B9F0 `drop_status_palette` with 90:C9B7
  `clear_palette_bits`. Other arms stay a named stop; 91:B896's carry-set arm 91:B93C is not transcribed (the
  arm 91:B3A9 enters with the carry clear).
