#!/usr/bin/env python3
"""build.py — the native resource build step of the power-on measure (port-002).

For every scene segment `segments/NN-name.gd` that has a manifest
`segments/NN-name.import.json` = {"importers": [{"name": str, "argv":
[str, ...]}]}, runs the importers in segment filename order (manifest order
within a segment) into `<gen root>/<NN-name>/<importer name>/`.

Placeholders substituted in argv:
  {python}  sys.executable
  {rom}     the gated ROM path (env POWERON_ROM, default ~/roms/soe/soe-G.sfc)
  {re_pin}  the ROM kit root (--re-pin, env SOERE_PATH,
            default native/importer/romkit in this repo) — the shared gate lives at its
            tools/rom_gate.py; the importers gate the ROM through it
  {port}    this soe-port checkout
  {out}     the importer's output directory under the gen root

Placement laws, checked before any importer runs: every output directory
must lie INSIDE the gen root (an importer name may climb within it, like
../18-objects/title_objects, but never out of it), must not lie inside a
git work tree, and no two importers may share one directory. Each
importer's output directory is EMPTIED before its run, so every file the
row lists is an output of THIS build — a kept gen root can never make a
re-run list (or read) a leftover as if it were built.

Gen root default ~/.local/share/evermore/port-gen/<rom md5[:8]>/ (override
with --gen-root or env PORT_GEN_ROOT); a gen root inside any git work tree
is refused by name (the same rule as reference.py's store). The ROM itself
is gated here once (for the md5 the gen root is named by) and again inside
every importer.

  build.py [--rom R] [--re-pin P] [--gen-root G] [--segments DIR] [--json]
      prints one line per importer and a final BUILD OK/REFUSED line; with
      --json prints one JSON document {"build": {...}} instead. Exit 0 only
      when every importer exited 0.

The importer rows (rc, wall, output-file md5s) are what measure.py embeds
as detail.build.
"""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time

sys.dont_write_bytecode = True

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
POWERON = os.path.dirname(os.path.abspath(__file__))
SEGMENTS_DIR = os.path.join(POWERON, "segments")
GEN_ROOT_DEFAULT = os.path.expanduser("~/.local/share/evermore/port-gen")
ROM_DEFAULT = os.path.expanduser("~/roms/soe/soe-G.sfc")
RE_PIN_DEFAULT = os.path.join(REPO, "native", "importer", "romkit")

PLACEHOLDERS = ("{python}", "{rom}", "{re_pin}", "{port}", "{out}")


class BuildRefusal(Exception):
    """named refusal (gate, placement, manifest shape)"""


def md5_file(path):
    with open(path, "rb") as fh:
        return hashlib.md5(fh.read()).hexdigest()


def inside_dir(parent, child):
    """child lies strictly inside parent (both realpaths)."""
    try:
        parent_rp = os.path.realpath(parent)
        child_rp = os.path.realpath(child)
    except (OSError, ValueError):
        return False
    if parent_rp == child_rp:
        return False
    try:
        return os.path.commonpath([parent_rp, child_rp]) == parent_rp
    except ValueError:
        return False


def inside_git_tree(path):
    probe = os.path.realpath(os.path.expanduser(path))
    while True:
        if os.path.exists(os.path.join(probe, ".git")):
            return True
        parent = os.path.dirname(probe)
        if parent == probe:
            return False
        probe = parent


def gate_rom(rom_path, re_pin):
    """The shared banked gate: rom bytes, revision, md5 (as reference.py
    and the importers gate)."""
    gate_path = os.path.join(re_pin, "tools", "rom_gate.py")
    if not os.path.isfile(gate_path):
        raise BuildRefusal("tools/rom_gate.py not found at %s" % gate_path)
    sys.path.insert(0, os.path.dirname(gate_path))
    import rom_gate  # noqa: E402  the shared banked gate, imported unmodified
    try:
        _data, revision, rom_md5 = rom_gate.gate_file(rom_path)
    except rom_gate.RomGateRefusal as exc:
        raise BuildRefusal("rom gate: %s" % exc)
    return revision, rom_md5, os.path.abspath(gate_path)


def resolve_gen_root(args, rom_md5):
    if args.gen_root:
        root = os.path.abspath(os.path.expanduser(args.gen_root))
    else:
        env_root = os.environ.get("PORT_GEN_ROOT")
        root = os.path.abspath(os.path.expanduser(
            env_root or os.path.join(GEN_ROOT_DEFAULT, rom_md5[:8])))
    if inside_git_tree(root):
        raise BuildRefusal("gen root %s lies inside a git work tree" % root)
    return root


def load_manifests(segments_dir):
    """[(segment name, manifest path, importer list)] in segment filename
    order; a .gd file without a manifest is simply not built (the runner
    still runs it)."""
    if not os.path.isdir(segments_dir):
        raise BuildRefusal("segments dir missing: %s" % segments_dir)
    out = []
    for name in sorted(os.listdir(segments_dir)):
        if not name.endswith(".gd"):
            continue
        manifest = os.path.join(segments_dir, name[:-3] + ".import.json")
        if not os.path.isfile(manifest):
            continue
        try:
            doc = json.load(open(manifest))
        except ValueError as exc:
            raise BuildRefusal("manifest %s is not json: %s" % (manifest, exc))
        importers = doc.get("importers")
        if not isinstance(importers, list) or not importers:
            raise BuildRefusal("manifest %s has no importers list" % manifest)
        for imp in importers:
            if not isinstance(imp, dict) or not isinstance(imp.get("name"), str) \
                    or not isinstance(imp.get("argv"), list) \
                    or not all(isinstance(a, str) for a in imp["argv"]):
                raise BuildRefusal(
                    "manifest %s: every importer needs a str name and a "
                    "str-list argv" % manifest)
            if "{out}" not in imp["argv"]:
                raise BuildRefusal(
                    "manifest %s: importer %s argv has no {out} placeholder"
                    % (manifest, imp["name"]))
        out.append((name[:-3], manifest, importers))
    return out


def check_placements(segments, gen_root):
    """Every importer's output dir, with the placement laws checked BEFORE
    any importer runs: the dir must stay inside the gen root (a name may
    climb within it — ../18-objects/title_objects — but never out of it),
    must not lie inside a git work tree, and no two importers may share
    one (the second would empty the first's outputs). Returns
    {importer name -> out dir}."""
    dirs = {}
    for seg_name, _manifest, importers in segments:
        for imp in importers:
            out_dir = os.path.join(gen_root, seg_name, imp["name"])
            if inside_git_tree(out_dir):
                raise BuildRefusal(
                    "importer output %s lies inside a git work tree" % out_dir)
            if not inside_dir(gen_root, out_dir):
                raise BuildRefusal(
                    "importer output %s is not a directory inside the gen "
                    "root %s" % (out_dir, gen_root))
            owner = dirs.get(os.path.realpath(out_dir))
            if owner is not None:
                raise BuildRefusal(
                    "importer output %s is written by two importers (%s and "
                    "%s)" % (out_dir, owner, imp["name"]))
            dirs[os.path.realpath(out_dir)] = imp["name"]
    return dirs


def empty_dir(path):
    """remove every entry of an existing directory (the importer output
    law: a re-run never lists a leftover as an output)."""
    removed = sorted(os.listdir(path))
    for fn in removed:
        p = os.path.join(path, fn)
        if os.path.isdir(p) and not os.path.islink(p):
            shutil.rmtree(p)
        else:
            os.remove(p)
    return removed


def list_outputs(out_dir):
    """{relative path ('/'-separated) -> md5} of every file under out_dir,
    subdirectories included (port-052), in sorted order"""
    outputs = {}
    for dirpath, dirnames, filenames in os.walk(out_dir):
        dirnames.sort()
        for fn in sorted(filenames):
            p = os.path.join(dirpath, fn)
            if os.path.isfile(p):
                rel = os.path.relpath(p, out_dir).replace(os.sep, "/")
                outputs[rel] = md5_file(p)
    return dict(sorted(outputs.items()))


def run_importers(segments, rom, re_pin, gen_root, timeout=600):
    """Run every importer; returns the rows measure.py embeds. Raises
    BuildRefusal on the first importer failure. Each importer's output
    directory is EMPTIED before its run, so every file listed after it is
    an output of this build (a kept gen root cannot make a later run list
    a leftover)."""
    check_placements(segments, gen_root)
    rows = []
    for seg_name, manifest_path, importers in segments:
        for imp in importers:
            out_dir = os.path.join(gen_root, seg_name, imp["name"])
            argv = [a.replace("{python}", sys.executable)
                    .replace("{rom}", rom)
                    .replace("{re_pin}", re_pin)
                    .replace("{port}", REPO)
                    .replace("{out}", out_dir)
                    for a in imp["argv"]]
            import re as _re
            left = [tok for a in argv for tok in _re.findall(r"\{[a-z_]+\}", a)]
            if left:
                raise BuildRefusal(
                    "manifest %s: unresolved placeholder(s) %s"
                    % (manifest_path, ", ".join(sorted(set(left)))))
            os.makedirs(out_dir, exist_ok=True)
            emptied = empty_dir(out_dir)
            started = time.time()
            try:
                proc = subprocess.run(argv, capture_output=True, text=True,
                                      timeout=timeout, cwd=REPO)
                rc, out_txt, err_txt = proc.returncode, proc.stdout, proc.stderr
            except subprocess.TimeoutExpired:
                rc, out_txt, err_txt = None, "", "importer timeout"
            wall = round(time.time() - started, 1)
            # every file in the importer's output dir after the run (a
            # re-run into a kept gen root must list the same md5s); port-052:
            # files in subdirectories too, by their relative path
            # (scene_tables writes zones/<z>.<part>.bin)
            outputs = list_outputs(out_dir)
            row = {"segment": seg_name, "name": imp["name"],
                   "out_dir": out_dir, "argv": argv, "rc": rc,
                   "wall_s": wall, "outputs": outputs,
                   "emptied": emptied,
                   "stdout_tail": out_txt.strip()[-200:],
                   "stderr_tail": err_txt.strip()[-200:]}
            rows.append(row)
            if rc != 0:
                raise BuildRefusal(
                    "importer %s/%s failed rc=%s: %s"
                    % (seg_name, imp["name"], rc, err_txt.strip()[-400:]))
    return rows


def resolve_only(args):
    """Resolve + gate + name the gen root WITHOUT running importers (the
    --no-build path still needs the gen root to hand the runner)."""
    rom = os.path.expanduser(os.environ.get("POWERON_ROM") or args.rom)
    if not os.path.isfile(rom):
        raise BuildRefusal("ROM not present: %s" % rom)
    re_pin = os.path.abspath(os.path.expanduser(
        args.re_pin or os.environ.get("SOERE_PATH") or RE_PIN_DEFAULT))
    revision, rom_md5, gate_path = gate_rom(rom, re_pin)
    gen_root = resolve_gen_root(args, rom_md5)
    segments = load_manifests(args.segments)
    return gen_root, [], {"rom_md5": rom_md5, "rom_revision": revision,
                          "rom_gate_md5": md5_file(gate_path),
                          "gen_root": gen_root,
                          "segments": [s[0] for s in segments]}


def build(args):
    """resolve + gate + run; returns (gen_root, rows) or raises."""
    rom = os.path.expanduser(os.environ.get("POWERON_ROM") or args.rom)
    if not os.path.isfile(rom):
        raise BuildRefusal("ROM not present: %s" % rom)
    re_pin = os.path.abspath(os.path.expanduser(
        args.re_pin or os.environ.get("SOERE_PATH") or RE_PIN_DEFAULT))
    revision, rom_md5, gate_path = gate_rom(rom, re_pin)
    gen_root = resolve_gen_root(args, rom_md5)
    segments = load_manifests(args.segments)
    rows = run_importers(segments, rom, re_pin, gen_root)
    return gen_root, rows, {"rom_md5": rom_md5, "rom_revision": revision,
                            "rom_gate_md5": md5_file(gate_path),
                            "segments": [s[0] for s in segments]}


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom", default=ROM_DEFAULT)
    ap.add_argument("--re-pin", default=None)
    ap.add_argument("--gen-root", default=None)
    ap.add_argument("--segments", default=SEGMENTS_DIR)
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args(argv)
    try:
        gen_root, rows, meta = build(args)
    except BuildRefusal as exc:
        if args.json:
            print(json.dumps({"build": {"refused": str(exc)}}, sort_keys=True))
        else:
            print("BUILD REFUSED: %s" % exc)
        return 2
    if args.json:
        print(json.dumps({"build": {"gen_root": gen_root,
                                    "importers": rows, "meta": meta}},
                         sort_keys=True))
    else:
        for row in rows:
            print("IMPORTER %s/%s rc=%d wall=%ss outputs=%d"
                  % (row["segment"], row["name"], row["rc"], row["wall_s"],
                     len(row["outputs"])))
        print("BUILD OK gen_root=%s importers=%d" % (gen_root, len(rows)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
