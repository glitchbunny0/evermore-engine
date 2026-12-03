# engine/entity — readable movement, contact, combat and palette requests

## Jungle strike continuation

`b597.gd` now dispatches the ordinary enemy effect at `8F:B67D` as `apply_enemy_damage`:
a successful accuracy check rolls damage, applies it, and links the attacker; a miss
continues the target walk without an experience award. `random_spread` also handles
the wide-range product at `80:AD76`, retaining the scratch writes and multiplier I/O.
No reference implementation runs in the engine.

`test_jungle_strike.gd` replays original calls recorded by
`native/checks/jungle_strike_check.py`. The comparison checks complete store sets,
store values, ordered I/O, named events, consumed draws, live return values, and
unrecorded reads. Synthetic checks cover misses, hit sequencing, multiplier cross
terms, and the object's blocked/reselect continuation. Capture content stays outside
repos. Commands and original-call records belong to the mission receipts.

`movement.gd`, `b597.gd`, `b885.gd` and `palette_request.gd` implement game decisions over named entity fields,
positions, walk classes, footprint corners, combat values and palette-cache lines. The WRAM layout is unchanged.
ROM table values are read through the caller's gated image, not embedded as cartridge content.
The matches on movement, slide and combat-effect values are dispatch on ROM table data, not next-instruction
interpreters. Functions return domain values or finish their operation; there is no instruction-block scheduler.

The unchanged originals are test oracles under `native/checks/reference/entity/`. The runtime never loads them.
The register-file host, the entity dispatcher and the path follower remain outside this rewrite. Position commits
call the path follower through `_follow_path_legacy`; that bridge uses its legacy entry point and call-site identity.

## Arithmetic and read sets

Wrapped sums, signed-difference comparisons and the byte-folded fallback step are named arithmetic helpers.
`_below16` means the top bit of a wrapped difference, ignoring signed overflow; `_at_least16` is an unsigned test.
A sum's overflow is a value used only by its containing arithmetic chain. It is not shared processor state.
Door, shape, class, contact and palette-list reads stay inside their deciding branches. In particular, a tile shape
reads the current slot only for the door classes which need it, and palette lists are walked only after a cache miss.
Inherited named stops remain named stops; this rewrite does not claim to implement arms absent from the reference.

## Legacy seams

A `# seam` function is the only place these files touch the inherited processor surface. The table below is the
output contract. Preserved caller state is left untouched unless an invoked legacy service itself changes it.
All legacy routine seams also discharge their existing return frame; the replay always checks the stack result.
The replay's root-routine table is in `test_entity_host.gd:LIVE_OUTPUTS`.

| Seam | Inputs | Live outputs and consuming callers |
| --- | --- | --- |
| `f_8FAD02` | current slot, movement speed and direction scratch; entity and map state | `Y` restored to the slot: the negative step caller returns without reloading it (`objpass/objpass.gd:1880`), and the object runner's next handler or tick uses it (`objpass/objpass.gd:1630`). |
| `f_90981A` | pixel coordinates `X`, `Y`; map state and grid-pointer bank scratch | tile word in `A`: `objpass/objpass.gd:959`, the walk-class call at `objpass/objpass.gd:2115`, and `vmhost/hosts.gd:1268`, `:1303`, `:1529`. |
| `f_8FA8C5` | tile word `A`; walk-class scratch | none; callers consume the written class, then reload their own operands (`entity/path.gd:640`, `vmhost/hosts.gd:1547`). |
| `f_909DED` (deleted, port-077) | - | path.gd calls `tile_shape_index` directly. |
| `f_8FC279` | current slot; class and position scratch; grid and path state | none; the creation caller reloads state in its activation call (`objpass/objpass.gd:2154`); `pass/vm_hosts.gd:16` uses the written position. |
| `f_8FB597` | current attacker; reach-box, class and height scratch; active list | none; `objpass/objpass.gd:1968` reloads the slot. |
| `f_8FBFC0` | attacker `X` | scaled power in `A`, consumed by `objpass/objpass.gd:1436`; the effect-entry `Y` is preserved for that store. |
| `f_8FB885` | current slot and footprint record | blocking result in `C`, consumed by `objpass/objpass.gd:1976` and the semantic object runner's ground-test arm. |
| `f_90CDA3` | palette record `A`; cache and entity lists | cache-line offset in `X`, consumed by `objpass/objpass.gd:1446`; the effect-entry `Y` stays intact for its following store. |
| `f_90CF5D` | palette record `A`, cache line `X` | word widths restored; following stats logic uses word operands (`objpass/objpass.gd:468`, `:617`). No caller consumes the old arithmetic result. |
| `f_8085FA` | upload-source and destination scratch; byte count `X`; bus bank `DB` | word widths restored, including the enclosing fade/task return (`sprites/tasks.gd:80`) and blend return (`pass/small.gd:467`). No arithmetic exit result is consumed. |
| `f_90CD7F` | palette record `A`; current slot | word widths restored: following slot and cursor reads are word-width (`objpass/objpass.gd:1988`, `:1989`). No arithmetic exit result is consumed. |
| `_follow_path_legacy` (deleted, port-077) | - | movement.gd calls path.gd's `follow_path` directly (`call("follow_path")`: path.gd is a subclass). |
| `sound` | site, sender and legacy event arguments `A`, `X`, `Y` | none; retains the named-event interface inherited by outside systems. |
| `rng_step` | named draw site | draw in `A`; retains the recorded-draw interface, while subclasses may override it with their landed native RNG service. |
| `_draw_random` | draw site and the containing sum's extra bit | draw returned as a domain value; calls virtual `rng_step` rather than bypassing a native subclass. The event itself retains its landed state effects. |
| `_send_footprint_sound` | command and footprint-record offset | none; invokes virtual `sound` with the original sender arguments and temporary bank, then restores the caller's bank. |

Stores use explicit values and widths. The immediate palette upload emits the landed provider rows through
`Rows.cgram_now`; the bus-store helper does not read a processor operand. Queued uploads retain their WRAM rows.
RNG draws and sound senders still dispatch through their named-event surface, including native subclass overrides.
Dropped labels and the gated static text-call-return exclusion check are printed by the retained census script.

## Replays and independent reproduction

From the repository root, capture sessions into directories outside every git tree:

```sh
python3 native/checks/entity_host_check.py capture --out "$SESSION_DEFAULT"
python3 native/checks/entity_host_check.py capture --entropy High --out "$SESSION_HIGH"
python3 native/checks/entity_host_check.py check --session "$SESSION_DEFAULT" --out "$CHECK_DEFAULT" --mode readable --composed --scripts "$OBJECT_SCRIPTS"
python3 native/checks/entity_host_check.py check --session "$SESSION_HIGH" --out "$CHECK_HIGH" --mode readable --composed --scripts "$OBJECT_SCRIPTS"
python3 native/checks/entity_host_check.py check --session "$SESSION_DEFAULT" --out "$CHECK_REFERENCE" --mode full --composed --scripts "$OBJECT_SCRIPTS"
```

Readable mode checks declared live outputs, written cells, I/O stores, named events, draw consumption and unrecorded
reads. Differences in dead exit state are diagnostics, grouped by routine. Full mode makes a private native-resource
root beside the receipts, replaces the entire fenced inheritance chain with the unchanged reference, and runs the
landed full-register diagnostic there. It does not install reference code in the runtime tree. `--composed` also runs
the landed object-runner composition against the same session's own entity reads, with no callee outcomes supplied.
Without `--scripts`, the check asks the landed object-script importer to generate its input beside the receipts.

The current external object-script law has evolved beyond that importer's width interface. Its default import was
refused during this run, independently of the entity rewrite. No out-of-fence importer or law file was changed.
For composition, the retained `export_law.py` exports the historical law from its immutable git pin and executes the
unchanged importer to regenerate `OBJECT_SCRIPTS`; supply that output explicitly as shown above. The pin, command,
hashes and refusal are retained with the run, not hidden behind a compatibility patch.

Evidence and rerunnable scripts: retained with the run's private receipts, outside this repository.
The final report is generated from the executed receipts; the census uses the workloop readable-measure rules,
checks the write fence, verifies reference byte identity against the baseline and prints fenced-file hashes.
