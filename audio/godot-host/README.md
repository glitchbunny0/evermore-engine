# audio/godot-host — M095 Godot host driver (wave N)

Godot-side host for the embedded APU module (`audio/`, M090), consuming
the APU-port hook contract (M092, `audio/docs/apu-port-hooks.md`). This
directory is NEW host-side code (mission-095): the embedded bsnes core
(`apu/`, `spc700/`) is untouched; the module is consumed as the built
`libsoe_audio.a` through the flat C API of `host/soe_audio.h` — the
boundary M090's header pre-declares as "GDExtension-shaped … so the
Godot binding (later lane) and the receipt drivers (ctypes) share one
boundary". License: GPLv3 (module law, `../LICENSE-bsnes.txt`).

## Layout

    SConstruct                 godot-cpp build script (links ../libsoe_audio.a)
    godot-cpp/                 symlink to a godot-cpp 4.x checkout (gitignored;
                               provision: git clone --depth 1 --branch 4.4
                               https://github.com/godotengine/godot-cpp)
    project/                   the Godot 4.7 host project (headless, M085 pattern)
      project.godot
      soe_audio.gdextension    extension manifest (entry soe_audio_library_init)
      bin/                     built extension .so (gitignored)
      scripts/register_types.cpp -> ../src (built here by SCons output path)
      scripts/host_driver.gd   THE host driver: boot epoch + f377 + B2 song-join
      reports/                 run receipts (gitignored)
    src/register_types.cpp     the GDExtension class (thin 1:1 wrapper over the
                               C API; no driver logic)

## Build + run

```
cd audio && make                      # libsoe_audio.a (M090 law)
python3 tools/extract_driver_image.py --rom ~/roms/soe/soe-G.sfc \
    --outdir /tmp/soe-oracle/m095/boot-in     # ROM-md5-gated (law)
cd godot-host
scons -j32 platform=linux target=template_debug arch=x86_64
cd project && ~/.local/bin/godot --headless --path . --script scripts/host_driver.gd
```

The driver writes `project/reports/host-run.json` plus `godot-boot.*`,
`godot-f377.*`, `godot-B2.*` state dumps (M090 serializer parity
format, comparable by `audio/tools/parity_diff.py`).

## Determinism law

Two from-zero runs must produce byte-identical `host-run.json` (no
timestamps in the report; M085 law). The verify gate (appended to
`audio/tools_verify.sh` by M095) checks the pair, the parity verdicts,
and re-runs the M090/M092 gates.

## The port's build (port-086)

    bash build.sh [OUTDIR]

builds the extension (`scons platform=linux target=template_debug arch=x86_64 use_static_cpp=no`) and copies
`libsoe_audio.linux.template_debug.x86_64.so` to OUTDIR, default `native/audio/bin/` — the directory
`native/audio/soe_audio.gdextension` names, gitignored there (`native/audio/.gitignore`). It prints the library's
path, md5, the godot-cpp commit and where the checkout came from (`godot_cpp_from=local|env|shared`). SCons' own
products stay here, gitignored (`build/`, `project/bin/`, `.sconsign.dblite`).

The checkout resolves itself, so a fresh worktree builds with no manual step: an existing `./godot-cpp` wins
(`godot_cpp_from=local`); else `GODOT_CPP=<godot-cpp 4.x checkout, static library built>` — `./godot-cpp` becomes
a symlink to it (`godot_cpp_from=env`); else the shared checkout `~/.local/share/evermore/workspace/godot-cpp`,
when it holds a SConstruct, gets the same symlink (`godot_cpp_from=shared`). When none of the three works the
build refuses, naming the places it looked; an explicit `GODOT_CPP` or an existing `./godot-cpp` is never
replaced by the fallback.

## The web build (port-117)

    EMSDK=<an emsdk dir with emcc 4.0.20> bash build.sh --web [threads|nothreads|both] [OUTDIR]

builds the web side modules the official 4.7 dlink web templates load —
`libsoe_audio.web.template_release.wasm32.nothreads.so` (threads=no) and
`libsoe_audio.web.template_release.wasm32.so` (threads=yes) — into OUTDIR (default `native/audio/bin/`, the
directory the manifest's web keys name). The desktop build is unchanged when `--web` is absent.

The web build REFUSES, naming why, unless `em++ --version` reports 4.0.20 — the emscripten of Godot 4.7.1's web
templates (the build-containers pin): a side module built by another emcc does not match the template's ABI.
`EMSDK` (an emsdk directory whose `emsdk_env.sh` is sourced read-only) or an `em++` on PATH both work.

The web objects never land in the shared godot-cpp checkout: `--web` builds against a private rsync copy
(`$SOE_WEB_CPP`, default `~/.local/share/evermore/web/godot-cpp`, outside every repo) refreshed from the resolved
checkout (`GODOT_CPP`, then `./godot-cpp`, then the shared `~/.local/share/evermore/workspace/godot-cpp`) minus
`bin/` and objects, keyed to its commit. The SConstruct's `godot_cpp_dir=<dir>` argument names the copy; the
module objects carry platform/target/threads in their names so desktop and web builds do not clobber each other.
`native/audio/web/webchip.py` is the browser check that judges the result.

Bindings added for the live chip (native/audio/feeder.gd): `set_dsp_fast(fast)` (bsnes' Hacks/DSP/Fast, the
oracle's mode; before `power`), `point_blob()` + `point_smp_len()` (the chipref `CRPT` record body,
`soe_audio_point_blob`), `run_bounded(count, sample_limit)` + `stall_pc()` (`soe_audio_run_bounded`: an
instruction that spins past `sample_limit` DSP samples is ended and reported, rc 3; the verbatim core never hangs
the caller) and `guard_max_samples()` (the most samples one instruction produced, a diagnostic).

Bindings added for the play scene (port-090, `native/play/play.gd`): the sample tap (`soe_audio_tap_*` in
`../host`, module state like the chip, so any SoeAudio handle reads it): `tap_arm(on)`, `tap_dump(path)` (raw int16
LE stereo; "" closes), `tap_total()`, `tap_pending()`, `tap_take(max)` (a PackedVector2Array, v / 32768),
`tap_push(playback, max)` (the next samples straight into an AudioStreamGeneratorPlayback from C++, as many as it has
room for), `tap_test(drop_index, zero)` (negative controls: one sample never pushed, or zeros pushed; the FIFO and
the dump keep every sample), `tap_taken()`, `tap_pushed()`, `tap_dropped()`.
