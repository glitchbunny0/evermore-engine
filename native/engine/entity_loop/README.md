# engine/entity_loop — the entity update loop 8F:97C8 and the path follower 8F:A784 (readable native logic)

Mission port-036 transcribed these routines line by line; mission port-058 rewrote them as readable native logic over
named accessors. The line-by-line originals are kept, byte-identical, as the test oracle under
`../../checks/reference/` (`entity_loop/loop.gd`, `entity_loop/system.gd`, `entity_loop/test_entity_loop.gd`,
`entity/path.gd`); nothing under `engine/` or `poweron/` loads them at run time. Game state keeps the original WRAM
layout (track records at $3BC0 + $59 k, the direct page cells, the map grid at $7F:0000), read and written through
named constants and small accessors (`_track_word`, `_waypoint_cell`, ...).

- `loop.gd` — `update_entities` (8F:97C8): a round robin over the six track records. After every handler round it
  polls the frame counter $0100 through `frame_poll` (8F:97D2): the pass host's NMI lands at that poll
  (`interrupt_point("poll", k)` after k handler rounds), and the loop ends when the counter has moved. Each live
  track runs the handler its phase names in the phase table 8F:9818: `run_turn_phase` (8F:9A77: walk the turn
  records one cell at a time and merge straight runs) or `run_planner` (8F:A47B: extend the route toward the goal by
  straight and diagonal runs of validated steps, try the turn tables when stuck, then rebuild the turn records and
  test the goal). The loop ends in `reset_free_lists` (80:8F84). The planner's RNG draw is `draw_random` (80:859B on
  the state words $0133..$0139, engine/rng.gd's law, the carry the game hands in passed as a value).
- `../entity/path.gd` — `follow_path` (8F:A784) and its helpers: `pop_waypoint` (8F:9DFA), `open_waypoint`
  (8F:9E28), `try_step` / `walk_steps` (8F:9E74 / the step body 8F:9EC5 shared with 8F:9EB6), `rebuild_turns`
  (8F:9918), `restart_track` (8F:98E8), `update_goal` (8F:A6D4), `direction_value` (8F:AA02), `release_track`
  (8F:98C7), `set_link_bits` (8C:D3D9), `finish_track` (8F:A871).
- `system.gd` — the shared contract: `ROUTINES := [0x8F97C8]`, `run(host, routine)`.
- `test_entity_loop.gd` — the replay driven by `checks/entity_loop_check.py check` (readable mode: exit registers
  compared only for the seams' live outputs below; `--register-mode all --reference` replays the reference with every
  register compared, a diagnostic).

## Seams

A seam is a function that code outside this fence (or the replay's routine table) calls by its original entry. It
takes its inputs from the registers the original passes them in, calls the readable function, sets only the
registers a caller reads afterwards and returns like the original. Seam lines are the only CPU-model lines here.

| seam | routine | inputs | live outputs | callers that read them |
|---|---|---|---|---|
| `loop.gd run_loop_routine` | the routine table | the entry address | none | system.gd `run`, the replay |
| `loop.gd f_8F97C8` | 8F:97C8 | the overflow bit (kept when no round runs) | carry and overflow (the last comparison and the last signed overflow the loop leaves) | skeleton.gd: 8F:97C8 is the pass's last call; the pass loop 8E:E518 keeps C and V into the next pass's entry status (chain_check compares it) |
| `test_entity_loop.gd ObjLoopUnitHost.f_808F84` | 80:8F84 | carry (the comparison before it) | carry | as above (the loop's tail); replay table (`LIVE_OUTPUTS`) |
| `test_entity_loop.gd ObjLoopUnitHost.f_8F9A77` | 8F:9A77 | dp $4E (WRAM) | none | replay table only |
| `test_entity_loop.gd ObjLoopUnitHost.f_8FA47B` | 8F:A47B | dp $4E (WRAM), the overflow bit | overflow | the loop's exit (above); replay table (`LIVE_OUTPUTS`) |
| `test_entity_loop.gd ObjLoopUnitHost.f_8F9E54` | 8F:9E54 | dp $66..$6B (WRAM) | carry (segment walkable) | replay table (test_entity_loop.gd `LIVE_OUTPUTS`) |
| `test_entity_loop.gd ObjLoopUnitHost.f_8F9EB6` | 8F:9EB6 | A = count << 8, direction | carry (every step valid) | replay table (`LIVE_OUTPUTS`) |
| `test_entity_loop.gd ObjLoopUnitHost.f_8FA409` | 8F:A409 | A = direction | none | replay table only |
| `test_entity_loop.gd ObjLoopUnitHost.f_8FA725` | 8F:A725 | Y = the old route end | overflow | the planner's exit (above); replay table (`LIVE_OUTPUTS`) |
| `test_entity_loop.gd ObjLoopUnitHost.f_8FA914`, `f_8FA92E`, `f_8FA94A`, `f_8FA962` | 8F:A914 .. 8F:A962 | dp $12/$13 (WRAM) | A low byte (run length or direction) | replay table (`LIVE_OUTPUTS`) |
| `path.gd f_8FA784` | 8F:A784 | dp $4C/$4E (WRAM) | none | movement.gd:817, :822, :829, vmhost/hosts.gd:1658, :1679, :1707 (each reloads Y from dp $4C next) |
| `path.gd f_8CD3D9` | 8C:D3D9 | X = the record, A = the bits | none | objpass.gd:1345 (TDC next), objpass.gd:1376, anim.gd:2590, vmhost/hosts.gd:1209 (LDY, LDX next) |
| `path.gd f_8F98C7` | 8F:98C7 | X = the track | A = $FFFF (no track) | objpass.gd:1098, :1380, :2217, anim.gd 8F:A8B0 and 8F:D8CA, vmhost/hosts.gd 8F:A8B0 (STA $006C,Y or $006A,Y) |
| `path.gd f_8F98E8` | 8F:98E8 | dp $4C/$4E (WRAM) | none | anim.gd:1558 (8F:984F LDX $4E), vmhost/hosts.gd:1128 (8F:988D SEC), :1763 (8F:CD0C RTL) |
| `path.gd f_8FAA02` (deleted, port-077) | 8F:AA02 | - | - | no engine or harness caller is left (the readable callers use `direction_value`) |
| `test_entity_loop.gd ObjLoopUnitHost.f_8F9E74` | 8F:9E74 | A = direction, dp $66..$68 | carry (the step was taken) | anim.gd 8F:9C66 (BCS); replay table (`LIVE_OUTPUTS`) |

Port-077: the routine-table seams that only the unit replay enters (8F:9A77 .. 8F:A962, 80:8F84, 8F:9E74) live in
the test-side adapter `ObjLoopUnitHost` of test_entity_loop.gd (moved unchanged; the replay maps the recorded entry
registers to their arguments and their results onto the recorded exit registers). The engine's routine table
`ROUTINE_ENTRIES` holds the system entry 8F:97C8 only. `path.gd _tile_shape` and `_classify_current_tile` call
movement.gd's readable `tile_shape_index` and `set_walk_class` directly (no register passing).

The carry and the overflow of 8F:97C8 carry no game meaning, but the pass loop keeps them in the status it enters
the next pass with, so they are computed as values: the carry is the last comparison (`update_entities` and
`reset_free_lists` return it), the overflow is `leaked_overflow`, set where the original's last overflowing
operation is (the planner's goal test 8F:A6D4 near the goal: the signed byte differences of the cell and the goal,
`_difference_overflows`; 8F:A725's bit test of the next-turn word; zero after the additions that never overflow).

## Named events

The frame poll at 8F:97D2 (`frame_poll`: the values $0100 reads while the NMI ticks it), the RNG step 80:859B
(`draw_random`; a replay offering the recording's draws gets each as a named event whose outcome, the state it
leaves, is served, never stored, and every draw after the first in a call is checked against the law from the state
the draw before it left) and the sound senders. Multiplier stores ($4202/$4203) go through the host's `store` helper
with value and width. Arms no recording reached are named stops (`stop`). No cartridge byte lives in these files:
the phase table, the turn tables and the tile tables are read from the gated ROM image the caller hands in.
