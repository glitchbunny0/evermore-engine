"""test_fresh_gen.py — port-098: a clean checkout builds every gen-root
resource the engine reads on the measured path (ONE-RUN).

Since port-092 the measured path is ONE engine run from power-on: the
picture segments (10-splash, 20-intro, 30-title, 50-replay) and their
import manifests are retired, and native/poweron/segments/ holds only
40-demo. What the engine reads from the gen root on that path is the
demo provider's output dir (42-demo/demo_provider: the manifest, the
two sprite atlases and every zone_<z>.bin the manifest names — read by
poweron/segments/40-demo.gd and demo/provider.gd) and the scene tables
(43-scene/scene_tables: scene_import.json plus zones/<z>.<part>.bin for
every zone it names — read by pipe/native_source.gd and handed to
chain/runner.gd as job scene_gen). That list is measured, not guessed:
the open audit of a fresh-gen-root `measure.py --frames 6581` run names
exactly these files (57 distinct paths, zero refusals) and the run reads
6581 of 6581.

The build runs the REAL importers (the owner ROM behind the shared gate,
--re-pin default) into an EMPTY directory outside every git tree — no
Godot, no oracle. Every file in the list is an output of the named row
of 40-demo.import.json, and a second build into the SAME directory lists
the same md5 for every output file (a re-run never reads or lists a
leftover; each output dir is emptied first).

Two row outputs are never opened by the engine at run time and are
documented, not claimed as reads: 43-scene/scene_program/
demo_vm_scripts.json (the scene_tables importer's build-time --program
input, named in that row's argv) and 43-scene/scene_tables/scene_rom.bin
(written by scene_import.py, opened by nothing).

Diagnostic, not touched (the fence is this file): the retired title
objects engine (engine/objects/title_objects.gd load_resources) still
reads 18-objects/title_objects/title_objects.json,
10-bolt/title_bolt/title_bolt.json, 15-title-state/title_state.json,
30-title/title_cells/title_cells.json and
20-intro/intro_timeline/intro_timeline.json — no build row writes any of
them since port-092, and the measured run's open audit names none of
them (nothing on the runner path instantiates TitleObjects): a dead
loader on the measured path.

  ~/.local/bin/pytest native/poweron/test_fresh_gen.py --basetemp=/tmp/port098-fresh
"""
import hashlib
import os
import shutil
import sys

import pytest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import build  # noqa: E402

ROM = os.path.expanduser(os.environ.get("POWERON_ROM") or build.ROM_DEFAULT)

# every gen-root file the engine reads on the measured path (ONE-RUN),
# as (resource rel path, owning (segment, importer name)) — the open
# audit of the fresh 6581-frame run measured above. Zone sets are the
# importers' defaults (demo_provider.py ZONES_DEFAULT; scene_import.py
# from the demo program), deterministic per ROM/pin.
DEMO_ROW = ("40-demo", "../42-demo/demo_provider")
SCENE_ROW = ("40-demo", "../43-scene/scene_tables")
PROVIDER_ZONES = (0, 10, 16, 24, 25, 26, 49, 84, 97)
SCENE_ZONES = (3, 10, 16, 24, 25, 26, 49, 56, 70, 84, 97)
ZONE_PARTS = ("grid", "table", "alpha", "gamma")

GEN_ROOT_READS = (
    [("42-demo/demo_provider/demo_provider.json", DEMO_ROW),
     ("42-demo/demo_provider/atlas16.bin", DEMO_ROW),
     ("42-demo/demo_provider/atlas8.bin", DEMO_ROW)]
    + [("42-demo/demo_provider/zone_%d.bin" % z, DEMO_ROW)
       for z in PROVIDER_ZONES]
    + [("43-scene/scene_tables/scene_import.json", SCENE_ROW)]
    + [("43-scene/scene_tables/zones/%d.%s.bin" % (z, p), SCENE_ROW)
       for z in SCENE_ZONES for p in ZONE_PARTS]
)

# row outputs the engine never opens at run time (see the module
# docstring): the closed-world counterpart of GEN_ROOT_READS.
BUILD_ONLY_WRITES = (
    "43-scene/scene_program/demo_vm_scripts.json",
    "43-scene/scene_tables/scene_rom.bin",
)


def _row_prefix(owner):
    """a row's out dir as a gen-root-relative path (the name may climb)."""
    return os.path.normpath(os.path.join(owner[0], owner[1])).replace(os.sep, "/")


@pytest.fixture(scope="module")
def outside_git(tmp_path_factory):
    """a base temp dir that is not inside any git work tree (the gen-root
    guard refuses one, and TMPDIR itself may live inside a work tree)."""
    base = str(tmp_path_factory.getbasetemp())
    if not build.inside_git_tree(base):
        yield base
        return
    for candidate in ("/tmp", "/var/tmp"):
        if os.path.isdir(candidate) and not build.inside_git_tree(candidate):
            path = os.path.join(candidate, "poweron-fresh-gen-test-%d"
                                % os.getpid())
            os.makedirs(path, exist_ok=True)
            yield path
            shutil.rmtree(path, ignore_errors=True)
            return
    pytest.skip("no directory outside a git work tree")


@pytest.fixture(scope="module")
def fresh_root(outside_git):
    """an EMPTY gen root outside every git tree (the clean-checkout state)."""
    if not os.path.isfile(ROM):
        pytest.skip("owner ROM not present: %s" % ROM)
    root = os.path.join(outside_git, "port098-fresh-gen")
    shutil.rmtree(root, ignore_errors=True)
    os.makedirs(root)
    assert os.listdir(root) == []
    assert not build.inside_git_tree(root)
    return root


def _build(root):
    args = build.argparse.Namespace(rom=ROM, re_pin=None, gen_root=str(root),
                                    segments=build.SEGMENTS_DIR)
    return build.build(args)


def _row_map(rows):
    return {(r["segment"], r["name"], fn): md5
            for r in rows for fn, md5 in r["outputs"].items()}


def test_fresh_build_writes_what_the_engine_reads(fresh_root):
    """from an empty root, every gen-root file the engine reads on the
    measured path exists and is an output of the named importer row of
    40-demo.import.json (no hand-run importer left); the rows write
    nothing else in the gen root beyond the two documented build-time
    outputs."""
    gen, rows, _meta = _build(fresh_root)
    assert os.path.realpath(gen) == os.path.realpath(str(fresh_root))
    assert rows and all(r["rc"] == 0 for r in rows)
    names = {(r["segment"], r["name"]) for r in rows}
    written = set()
    for rel, owner in GEN_ROOT_READS:
        assert owner in names, "%s has no importer row" % rel
        path = os.path.join(gen, rel)
        assert os.path.isfile(path), path
        owners = [r for r in rows
                  if build.inside_dir(r["out_dir"], path)]
        assert len(owners) == 1, rel
        inrow = os.path.relpath(path, owners[0]["out_dir"]).replace(os.sep, "/")
        assert inrow in owners[0]["outputs"], rel
        assert owners[0]["outputs"][inrow] == hashlib.md5(
            open(path, "rb").read()).hexdigest()
        written.add(rel)
    # closed world: the rows' whole gen-root output set is the reads plus
    # the two documented build-time-only outputs
    for r in rows:
        prefix = _row_prefix((r["segment"], r["name"]))
        for fn in r["outputs"]:
            written.add(prefix + "/" + fn if prefix else fn)
    extra = sorted(written - set(rel for rel, _o in GEN_ROOT_READS)
                   - set(BUILD_ONLY_WRITES))
    assert written == set(rel for rel, _o in GEN_ROOT_READS) | set(BUILD_ONLY_WRITES), extra


def test_second_build_into_same_dir_lists_same_md5s(fresh_root):
    """a re-run into the kept (now populated) dir lists the same md5 per
    file: the empty-first law keeps every listed output a product of THIS
    build, and the importers are deterministic. Every gen-root file the
    engine reads is among the listed outputs of its own row."""
    _gen, rows1, _m1 = _build(fresh_root)
    _gen2, rows2, _m2 = _build(fresh_root)
    m1, m2 = _row_map(rows1), _row_map(rows2)
    assert m1 and m1 == m2
    names = set(m1)
    for rel, owner in GEN_ROOT_READS:
        prefix = _row_prefix(owner)
        inrow = rel[len(prefix) + 1:]
        assert (owner[0], owner[1], inrow) in names, rel


# --------------------------------------------- port-052: the native source's scene tables
SCENE_TABLES = ("40-demo", "../43-scene/scene_tables")


def test_fresh_build_writes_the_scene_tables_the_native_source_reads(fresh_root):
    """from an empty root the scene-table rows of 40-demo write scene_import.json and every zone file it names;
    every file the native source opens (the manifest, zones/<z>.<part>.bin) is an output of that row by its relative
    path, and the bytes equal chain_check.scene_tables' own import (the two importers it runs) file for file."""
    gen, rows, _meta = _build(fresh_root)
    row = [r for r in rows if (r["segment"], r["name"]) == SCENE_TABLES]
    assert len(row) == 1 and row[0]["rc"] == 0
    out = row[0]["outputs"]
    sdir = os.path.join(gen, "43-scene", "scene_tables")
    man = __import__("json").load(open(os.path.join(sdir, "scene_import.json")))
    reads = ["scene_import.json"] + ["zones/%s.%s.bin" % (z, p) for z in man["zones"]
                                     for p in ("grid", "table", "alpha", "gamma")]
    for rel in reads:
        assert rel in out, rel
        assert out[rel] == hashlib.md5(open(os.path.join(sdir, rel), "rb").read()).hexdigest()
    assert man["rom"]["md5"] == _meta["rom_md5"]
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), "checks"))
    import chain_check as CC  # noqa: E402
    rec = os.path.join(os.path.dirname(str(fresh_root)), "port052-cc-scene")
    shutil.rmtree(rec, ignore_errors=True)
    os.makedirs(rec)
    cc = CC.scene_tables(build.argparse.Namespace(scene_gen=None, re_pin=os.path.expanduser(
        os.environ.get("SOERE_PATH") or build.RE_PIN_DEFAULT)), ROM, rec)
    ref = {}
    for dp, _dn, fns in os.walk(cc):
        for fn in fns:
            p = os.path.join(dp, fn)
            ref[os.path.relpath(p, cc).replace(os.sep, "/")] = hashlib.md5(open(p, "rb").read()).hexdigest()
    assert ref == out


# --------------------------------------------- the measure's leftover guard
def test_guard_refuses_an_existing_leftover_not_a_missing_read(outside_git):
    """genroot_refusals: an opened path under the gen root that exists but
    no row wrote is the named refusal; an open whose file is MISSING never
    refused anyone (nothing was read — the honest low value stands); a
    climbed out_dir spelling (../42-demo/demo_provider) matches the direct
    path."""
    import measure  # noqa: E402

    gen = os.path.join(outside_git, "port098-guard-gen")
    os.makedirs(os.path.join(gen, "42-demo", "demo_provider"), exist_ok=True)
    os.makedirs(os.path.join(gen, "43-scene", "scene_tables"), exist_ok=True)
    rows = [{"segment": "40-demo", "name": "../42-demo/demo_provider",
             "out_dir": os.path.join(gen, "40-demo", "../42-demo/demo_provider"),
             "outputs": {"demo_provider.json": "0" * 32}}]
    canon = os.path.join(gen, "42-demo", "demo_provider", "demo_provider.json")
    # missing read (no file on disk): never a refusal
    entries = [{"path": canon, "purpose": "demo provider manifest"}]
    assert measure.genroot_refusals(entries, gen, rows) == []
    # an existing leftover no row wrote: refused by name
    leftover = os.path.join(gen, "43-scene", "scene_tables", "scene_import.json")
    with open(leftover, "w") as fh:
        fh.write("{}")
    try:
        entries.append({"path": leftover, "purpose": "scene tables manifest"})
        assert measure.genroot_refusals(entries, gen, rows) == [
            {"path": leftover, "rule": measure.GENROOT_RULE}]
        # a written output (via the climbed out_dir spelling) is clean
        with open(canon, "w") as fh:
            fh.write("{}")
        try:
            assert measure.genroot_refusals(entries[:1], gen, rows) == []
        finally:
            os.remove(canon)
    finally:
        os.remove(leftover)
    # no build rows (a --no-build run): the guard is off
    assert measure.genroot_refusals(entries, gen, []) == []
    # a path outside the gen root is none of the guard's business
    assert measure.genroot_refusals(
        [{"path": "/etc/hostname", "purpose": "x"}], gen, rows) == []
