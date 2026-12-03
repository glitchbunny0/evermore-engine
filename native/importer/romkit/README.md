# Importer-owned ROM kit

The default resource build needs this directory, Python and the user's ROM;
it does not need a soe-re checkout or the private staging lane. The layout
is a ROM pin (`tools/` and `docs/`) so existing `--re-pin` callers still work.
The default is resolved relative to `native/poweron/build.py`, not HOME.
An explicit `--re-pin` wins over `SOERE_PATH`, which wins over this kit.
The importer supports revision G only. The shared gate recognizes the retail
revisions for identification, but importers refuse a different revision by name.

## Attributable source copies

| module | source | retained / cut |
|---|---|---|
| `tools/rom_gate.py` | soe-re `e9b8b4d`, same path | unchanged standard-library gate; parses the checksum document at runtime |
| `tools/zone_fmt7_decode.py` | soe-re `e9b8b4d`, same path | exact `Fmt7`, `Halt`, `w16`, `rom_bank_read` bodies and dispatch construction; retained `struct` and word mask; cut unused register-level `Fmt3`, file reader, shift helpers, CLI, captured-pair checks and history prose |
| `tools/decomp_probe.py` | soe-re `e9b8b4d`, same path | exact `decode_tile` body (SoETilesViewer algorithm attribution retained); cut cross-test, signature scan, pointer walker, ROM reader and CLI |
| `tools/title_decoder_bind.py` | soe-re `e9b8b4d`, same path | exact `header_class`, `raw_pad_decode`, `decode_stream`; retained `decomp_probe` import and `TILE_WORDS`; cut all capture, oracle, watch, witness, scoring and CLI code |
| `tools/fmt3.py` | soe-port `8b4ff9a`, `staging/fmt3.py` | unchanged clean-room stream codec |
| `tools/table.py` | soe-port `8b4ff9a`, `staging/table.py` | unchanged plane-major table builder |
| `docs/rom-info.md` | soe-re `e9b8b4d`, `docs/rom-info.md` | retail headings and checksum rows from public no-intro Datomatic / RetroAchievements records; cut build stamps, cartridge text and internal investigation notes |

No codec contains assets, recorded state, cartridge tables or a ROM excerpt.
The module bodies implement algorithms; input bytes come from the gated ROM
at runtime. Imports within `tools/` are standard library or sibling modules.

`import_zone.py` and `import_splash.py` load fmt3/table by absolute paths
inside their own kit, irrespective of `--re-pin`, `--port-pin`, PYTHONPATH
or a module cache entry. Historical manifest labels `staging/fmt3.py` and
`staging/table.py` remain stable for byte-comparison compatibility; these are
labels, not lookup paths. The development `staging/` directory is untouched.

## ROM-free checks

```sh
pytest native/importer/romkit/test_romkit.py
```

The checks cover named unknown-ROM refusal, a synthetic literal plus
self-overlapping ring copy, a plane-major known answer and malformed payload,
import closure, local codec ownership and the build default. Release
verification additionally compares complete fresh generated trees against
the archived pre-kit baseline and plants codec defects in private copies.
