# native/engine/anim — the zone tile animation system (port-029)

The background tile animation of a zone as an engine system: the zone load's animation setup, the driver
the frame-logic pass runs, and the retarget the event VM's op 62 calls — transcribed over the original
cells. No frame number, no captured phase.

## Files

    zone_anim.gd     class ZoneAnim: load_resource(res), load_zone(zone), drive(), retarget(id, a, c), cells()
    test_anim.gd     headless job runner (usage in the file header) + synthetic self-tests
    README.md        this file

Outside the engine:

    ../importer/zone_anim.py        the resource (gen root: 20-intro/zone_anim/zone_anim.json + atlas.png)
    ../checks/zone_anim_check.py    capture (oracle session), check (engine vs the oracle per zone and per
                                    driver call), atlas, import; PyAnim = the Python transcription (second method)
    ../checks/test_zone_anim.py     synthetic law tests, the engine against the transcription, importer gates

## The cells (named accessors; the WRAM homes are the original's)

| cell | WRAM | written by |
|---|---|---|
| ptr | dp [$A7] (24 bit) | the zone-stream parser 90:9110..911B: block bank : block + P1 + 3 |
| bound | $7E:106E | the parser 90:9107..910D: B(P1) of the zone block |
| base | $7E:1070 | the setup 90:A0C4..A0D7: ((d>>5)&7) \| ((d>>6)&$FFF8), d = dp $2E at the setup's entry |
| enable[X] | $7E:504A+X | setup ($FF below the bound and at the bound), driver (a finite value counts down per fire), retarget |
| timer[X] | $7E:5018+X | setup (0), driver (8-bit countdown, reload = duration + the negative timer), retarget (0) |
| idx[X] | $7E:4FE6+X | setup (0), driver (advance, wrap at the count byte), retarget |
| ids | $7E:507D | setup: offset 4X of each slot whose id byte differs from the previous slot's, $FFFF-terminated |

The table at [$A7] is read through header(x) (id byte, count byte, group word at 4X) and the frame records
at group + 3i (duration byte, word w; the transfer source is the $EF:0000 pointer entry at 3w, word + 1).
The importer decodes them from the ROM at the zone record's pointer and carries them per zone.

## Where each input comes from

- bound, ptr: the zone record (native/importer/import_zone.py's block walk, cells `106E` and `anim_table`,
  used unmodified).
- d (the loader exit): the tile loader's first list — the list start word (90:927E LDA #$2000) stepped by
  the loader loop's law (90:9364..9373) once per list-1 slot (import_zone's tile law and ALPHA count). The
  setup is called right after that list (90:9284/9288).
- the driver constants (fires per call, transfer size, second-half step and bit, the $EF table) and the
  setup/retarget code: opcode-checked sites in zone_anim.py (`SITES`).
- the chr base of the native tile mapping: the loader's list start (90:927E), equal to the BG12NBA base of
  the intro PPU setup (8E:E0B0) — the importer refuses if they differ.
- the setup's TDC stores the direct page's low byte as the timer/index start: the zone loader runs on
  direct page 0 (the premise import_zone's block walk reads every cell through).

## Who calls it in the runner

- `poweron/segments/20-intro.gd` begin (the scene's zone load) creates the engine, runs `load_zone(world zone)`
  and seats it in `poweron/title/frame_state.gd` (`FrameState.anim`).
- `poweron/segments/30-title.gd` runs `drive()` once in every frame-logic pass — the tape's object-runner pass
  flag, the pass the camera and the object runner use (the driver's one call site is 90:9846 in the pass
  routine 90:983E, beside the camera 90:987F) — and publishes the call's transfers with
  `visible_frame = pass frame + upload_delay` (`FrameState.publish_anim`). upload_delay is the cells
  engine's visible_delay: both queues drain in the NMI after the pass (the shared upload law of port-022).
- `20-intro.gd` applies a transfer AT its visible_frame as native atlas-tile swaps.

Without a tape no frame-logic pass runs, so the driver never runs and the tiles stay at the zone load's
frame 0 (the honest tape-less result).

## Recorded input (no producer in the port)

The event VM's op 62 (8C:E3D0 -> 90:A2A7) retargets slots from a demo scene's event script (S109: four calls
in the demo window, none on the measured path f1..2070). The port runs no demo VM, so the check feeds the
op-62 calls of its own session (id, a, c, and the driver call they precede) to `retarget()` as a named
recorded input; the measured runner never needs one.

## Known gaps (stated, not hidden)

- The driver's cost deduction from $00D8 (12 per fire, floored at 0; 90:A288..A2A2) is computed
  (`d8_cost`) but not wired into any other engine.
- The enqueue helper 80:8650 transfers at once (no queue) while the INIDISP shadow $0106 has force blank
  set; the runner applies every transfer at the pass's upload delay. The measured intro shows no
  difference (2070), but the immediate path is not modelled.
- Zones outside the resource (the title exit's zone 49 at the post scene load) have no animation resource;
  `load_zone` refuses them by name.
