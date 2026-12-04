# engine/dispatch8f — the walk-probe arms and the planner entry of bank 8F (mission port-198)

`walk_probe.gd` holds nine readable routines for the nine heads 8F:9EFA, 8F:9FD3, 8F:A0AC, 8F:A113, 8F:A17A,
8F:A1F4, 8F:A26E, 8F:A2E8 and 8F:A47B. They are not wired into the engine's dispatch: the playthrough reaches the
original routines through the engine's own systems (the engine's named stops stay); these functions are checked
against calls recorded on the original by `native/checks/calls/call_check.py`
(registry `native/checks/calls/registry/dispatch8f.json`).

## The system

**The walk probe** (the path follower's and the planner's step test). One step from the cell under test (column dp
$66, row dp $67, walk class dp $68) in one of eight directions: 8F:9E74 validates the step at the grid's edge, the
step body 8F:9EC5 (shared with 8F:9EB6, which repeats it for a count) reads the cell's shape class (90:9DED) and
dispatches on the direction through the table at **8F:A389**, one word per direction (the dispatch site is 8F:9EF7,
`JMP ($A389,X)`; the frozen dispatch table of soe-re `tools/dispatch_tables.py` books all eight entries as used).
Each arm asks the map grid whether the step is open and returns to the shared tail 8F:A362 to commit it (the step code
dp $08, the entered cell's class and record, the walk class 8F:A8C5 into dp $44 and dp $68) or leaves it untouched.

| Entry | Direction | Head | Function |
| --- | --- | --- | --- |
| 0 | up | `8F:9EFA` | `probe_up` |
| 1 | up-right | `8F:A17A` | `probe_up_right` |
| 2 | right | `8F:A0AC` | `probe_right` |
| 3 | down-right | `8F:A1F4` | `probe_down_right` |
| 4 | down | `8F:9FD3` | `probe_down` |
| 5 | down-left | `8F:A2E8` | `probe_down_left` |
| 6 | left | `8F:A113` | `probe_left` |
| 7 | up-left | `8F:A26E` | `probe_up_left` |

An arm returns `{taken, code, consulted}`: whether the step was committed, the step code (-1 when blocked) and the
shape class of the last cell it looked at. The registry compares `consulted` with the exit index register: the
original leaves the class it last indexed with there.

**The planner** (8F:A47B): the phase handler of the track round robin (phase table 8F:9818, entity loop 8F:97C8). It
ages a track, restarts a full list, draws, extends the route toward the goal in legs (calling the probe arms through
8F:9EB6), tries the turn tables when stuck and rebuilds the turn records. `planner_round` is the entry named by its
address; the routine is `entity_loop/loop.gd`'s `run_planner`. The host is the entity loop's
(`entity_loop/loop.gd` extends `entity/entity.gd`, which extends the shared memory host).

## What was found

- The census marked the nine heads `unreached` because the engine's doc comments did not open with their addresses,
  not because the engine lacked the logic: the arms' steps already live in `entity/path.gd` (`orthogonal_step`,
  `diagonal_step`, `walk_steps`) and the planner in `entity_loop/loop.gd` (`run_planner`). `walk_probe.gd` writes the
  eight arms again as one function per head over the same host (own bodies: table-driven shapes, not calls into
  `path.gd`'s step functions) and names the planner by its address.
- The heads are not all closed leaves. The eight arms call 90:9DED (`tile_shape_index`) and 8F:A8C5
  (`set_walk_class`), which are readable; they run to the first return-stack pop of the shared tail (the recorder ends
  a call there). 8F:A47B is not a leaf: it calls 8F:9EB6 (the probe step loop), 8F:A94A and 8F:A92E (direction and
  distance helpers), 8F:A914, 8F:A962, 80:859B (the RNG step) and 8F:98E8; all of that is inside `run_planner` and its
  helpers in `entity_loop/loop.gd`.

## Checks

`python3 native/checks/calls/call_check.py run --calls REC... --registry registry/dispatch8f.json --work WORK` (recordings
from `native/checks/static_gen/record_calls.py --sessions auto`; the host load makes the oracle run slow, not the
check). Recordings, WRAM images and reference translations stay outside every git tree.
