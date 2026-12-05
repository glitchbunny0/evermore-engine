# soe-port public copy -- a native Godot port of Secret of Evermore's opening

Clean-room native port of the game's opening (splash, title, attract demo,
jungle hand-over) as a Godot 4 project. No game code, no game assets and no
cartridge data are in this repository: the importer builds every resource
the engine runs from YOUR OWN ROM (revision G; the shared known-revision
gate refuses anything else).

Cut from the development repository soe-port as one fresh root commit at
eed856f09d3c40014a2de3677e05dbba705c12f4, by release/export.py (the export tool and its checks live in the
development repository, not here).

## Status at this commit

- The port renders the first 6581 frames from power-on (splash, title, one
  full attract-demo cycle) exactly equal to the reference emulator, in one
  Godot process, from importer-built resources only. The engine census
  reads 100% readable native code (no register-file model left).
- The jungle's opening scene plays to the hand-over to the player.

## Build and play

Requirements: Python 3 with numpy, Godot 4.7 (gl_compatibility renderer),
and your own ROM. Nothing else is needed to build resources and play silently.
The importer-owned native/importer/romkit provides the ROM gate and codecs;
no soe-re checkout or staging directory is needed. Only revision G is
supported; other known revisions are refused by name. Leave SOERE_PATH unset
to use this kit (maintainers may override with --re-pin or SOERE_PATH).

1. Build the engine's resources from your ROM (the gen root is written
   outside this repository by default):

       python3 native/poweron/build.py --rom /path/to/your/rom.sfc

2. Play:

       godot --path native res://play/play.tscn

## Release verification (maintainers only)

Self-measure renders 6581 frames and scores them against the private
~/.local/share/evermore/port-ref store, which is NOT part of this copy.
Its tape validator chain_check comes from the matching development commit's
native/checks directory through PYTHONPATH. The workloop-v3 measure harness
and soe-re cartridge-content scanner are also maintainer tools outside this
repository. They are not dependencies of Build and play. fmt3/table are
already inside the importer's own romkit; never add staging to PYTHONPATH.

    PYTHONPATH=/path/to/development/native/checks \
        python3 native/poweron/measure.py --json --frames 6581

Release checks cover resource building and the frame measure, not interactive
play or audio output on another machine.

## Sound

The sound chip is the game's own: the embedded SPC700 + DSP cores (bsnes
v115, GPLv3; licence at audio/LICENSE-bsnes.txt, kept next to the code) run
the sound program loaded from your ROM, fed live by the engine. The
extension is optional -- without the built library the port runs silent
(native/audio/README.md).

## Licence facts (this repository's licence is not yet chosen)

- audio/apu/, audio/spc700/ and the nall/endian headers in audio/host/:
  bsnes v115 code, GPLv3 -- audio/LICENSE-bsnes.txt.
- audio/godot-host/: new code; builds against godot-cpp (MIT), which is
  fetched at build time and is not part of this copy.
- The importer kit includes attributable soe-re algorithm copies; see
  native/importer/romkit/README.md for sources and cuts.
- Remaining code: original soe-port project code. The project-wide public
  licence must be settled before publication; this export does not choose it.
