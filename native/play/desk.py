#!/usr/bin/env python3
"""desk.py — one command from the user's ROM to the game in a window (port-140, DESK).

    python3 native/play/desk.py [--rom PATH] [--gen-root DIR]

Gates the ROM through the repo's shared banked gate (native/importer/romkit/tools/rom_gate.py,
the same gate build.py and every importer use), builds the generated-resource root with
native/poweron/build.py when it is missing, then runs the desk scene
(native/play/desk.tscn) in a window on this display: the game from power-on, on its own
clock, with sound, no picture stream on disk and no frame budget — a window a person can
close at any moment (the close ends the run by name and the process exits 0; the run's
files land in the user:// run directory). The godot process replaces this one, so its exit
code is the command's.

ROM: --rom, else env POWERON_ROM, else ~/roms/soe/soe-G.sfc (build.py's own default).
The winner is resolved to an absolute path in the CALLER's directory before anything else
runs, and that absolute selection is what the gate reads, the builder is handed (both as
--rom and as the builder's POWERON_ROM, which build.py prefers over --rom) and the scene
inherits: an inherited POWERON_ROM that disagrees with --rom, or a builder running in the
repo's directory under a relative --rom, cannot change the ROM that is gated, built and run.
Gen root: --gen-root, else env PORT_GEN_ROOT, else ~/.local/share/evermore/port-gen/<rom
md5[:8]> (build.py's own default rule); built when the directory is missing or empty, kept
as-is when it holds files.

Named refusals (exit 2, nothing started): no ROM, a ROM that does not exist, a ROM the gate
refuses, no generated root after the build, no godot, no display.

Big runs one at a time: the game writes its run files into the user:// directory shared by
every person's run of this project (see native/play/DESK.md).
"""
import argparse
import os
import shutil
import subprocess
import sys

sys.dont_write_bytecode = True

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
POWERON = os.path.join(REPO, "native", "poweron")
BUILD = os.path.join(POWERON, "build.py")
RE_PIN = os.path.join(REPO, "native", "importer", "romkit")
GEN_ROOT_DEFAULT = os.path.expanduser("~/.local/share/evermore/port-gen")
ROM_DEFAULT = os.path.expanduser("~/roms/soe/soe-G.sfc")
GODOT = os.path.expanduser("~/.local/bin/godot")       # measure.py's own godot path
SCENE = "res://play/desk.tscn"


class DeskRefusal(Exception):
    """named refusal (nothing started)"""


def resolve_rom(args):
    """The selected ROM as an absolute caller-resolved path (the caller's directory, never
    the builder's): --rom, else POWERON_ROM, else the default."""
    if args.rom:
        rom = os.path.abspath(os.path.expanduser(args.rom))
        if not os.path.isfile(rom):
            raise DeskRefusal("no rom: --rom names %s, which does not exist" % rom)
        return rom
    env_rom = os.environ.get("POWERON_ROM")
    if env_rom:
        rom = os.path.abspath(os.path.expanduser(env_rom))
        if not os.path.isfile(rom):
            raise DeskRefusal("no rom: POWERON_ROM names %s, which does not exist" % rom)
        return rom
    if not os.path.isfile(ROM_DEFAULT):
        raise DeskRefusal("no rom: no --rom, POWERON_ROM unset and the default %s does not exist" % ROM_DEFAULT)
    return ROM_DEFAULT


def gate_rom(rom):
    gate_path = os.path.join(RE_PIN, "tools", "rom_gate.py")
    if not os.path.isfile(gate_path):
        raise DeskRefusal("rom gate missing: %s (the repo's romkit)" % gate_path)
    sys.path.insert(0, os.path.dirname(gate_path))
    import rom_gate                                    # noqa: E402  the shared banked gate
    try:
        _data, revision, rom_md5 = rom_gate.gate_file(rom)
    except rom_gate.RomGateRefusal as exc:
        raise DeskRefusal("rom gate refused %s: %s" % (rom, exc))
    return revision, rom_md5


def resolve_gen_root(args, rom_md5):
    if args.gen_root:
        return os.path.abspath(os.path.expanduser(args.gen_root))
    env_root = os.environ.get("PORT_GEN_ROOT")
    if env_root:
        return os.path.abspath(os.path.expanduser(env_root))
    return os.path.join(GEN_ROOT_DEFAULT, rom_md5[:8])


def tree_files(root):
    out = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        for fn in sorted(filenames):
            out.append(os.path.relpath(os.path.join(dirpath, fn), root))
    return out


def ensure_gen_root(root, rom):
    if os.path.isdir(root) and tree_files(root):
        print("desk: gen root present: %s" % root)
        return
    print("desk: gen root missing: %s — building with %s" % (root, BUILD))
    cmd = [sys.executable, BUILD, "--rom", rom, "--gen-root", root]
    benv = dict(os.environ)
    benv["POWERON_ROM"] = rom            # build.py prefers the env ROM: pin it to the selection
    proc = subprocess.run(cmd, cwd=REPO, env=benv)
    if proc.returncode != 0:
        raise DeskRefusal("generated root build failed rc=%d: %s" % (proc.returncode, " ".join(cmd)))
    if not (os.path.isdir(root) and tree_files(root)):
        raise DeskRefusal("generated root still empty after the build: %s" % root)


def resolve_godot():
    for cand in (GODOT, shutil.which("godot")):
        if cand and os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
    raise DeskRefusal("no godot: %s not found and no godot on PATH" % GODOT)


def main():
    ap = argparse.ArgumentParser(description="one command from the user's ROM to the game in a window")
    ap.add_argument("--rom", help="the ROM to run (default POWERON_ROM, else ~/roms/soe/soe-G.sfc)")
    ap.add_argument("--gen-root", help="the generated-resource root (default PORT_GEN_ROOT, else "
                                       "~/.local/share/evermore/port-gen/<rom md5[:8]>)")
    args = ap.parse_args()

    try:
        rom = resolve_rom(args)
        godot = resolve_godot()
        if not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):
            raise DeskRefusal("no display: DISPLAY and WAYLAND_DISPLAY are unset — the game needs a window")
        revision, rom_md5 = gate_rom(rom)
        print("desk: rom gated: %s revision %s md5 %s" % (rom, revision, rom_md5))
        root = resolve_gen_root(args, rom_md5)
        ensure_gen_root(root, rom)
    except DeskRefusal as exc:
        print("desk: refused: %s" % exc)
        return 2

    env = dict(os.environ)
    env["NATIVE_GEN_DIR"] = root
    env["POWERON_ROM"] = rom
    argv = [godot, "--path", os.path.join(REPO, "native"), SCENE, "--rendering-driver", "opengl3"]
    print("desk: launching: %s" % " ".join(argv))
    sys.stdout.flush()
    sys.stderr.flush()
    os.execvpe(godot, argv, env)
    return 0                                        # unreached (exec replaces the process)


if __name__ == "__main__":
    sys.exit(main())
