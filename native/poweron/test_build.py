"""pytest for the power-on build step: manifest law, placeholder
substitution, importer execution/order/failure, gen-root placement refusals.

Synthetic importers only — no ROM, no gate, no Godot: every importer here is
`python -c` writing deterministic bytes into {out}.
"""
import json
import os
import shutil
import subprocess
import sys

import pytest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import build  # noqa: E402

GOOD_MANIFEST = {
    "importers": [
        {"name": "one",
         "argv": ["{python}", "-c",
                  "import sys, os; open(os.path.join(sys.argv[1], 'a.txt'),"
                  "'wb').write(b'A' * 10)", "{out}"]},
        {"name": "two",
         "argv": ["{python}", "-c",
                  "import sys, os; open(os.path.join(sys.argv[1], 'b.bin'),"
                  "'wb').write(bytes(range(32)))", "{out}"]},
    ]
}


@pytest.fixture(scope="session")
def outside_git(tmp_path_factory):
    """a base temp dir that is not inside any git work tree (the gen-root
    guard refuses one, and TMPDIR itself may live inside a work tree)."""
    base = str(tmp_path_factory.getbasetemp())
    if not build.inside_git_tree(base):
        yield base
        return
    for candidate in ("/tmp", "/var/tmp"):
        if os.path.isdir(candidate) and not build.inside_git_tree(candidate):
            path = os.path.join(candidate, "poweron-build-test-%d" % os.getpid())
            os.makedirs(path, exist_ok=True)
            yield path
            shutil.rmtree(path, ignore_errors=True)
            return
    pytest.skip("no directory outside a git work tree")


@pytest.fixture
def segments_dir(tmp_path):
    d = tmp_path / "segments"
    d.mkdir()
    return str(d)


def write_manifest(segments, name, doc):
    with open(os.path.join(segments, name + ".import.json"), "w") as fh:
        json.dump(doc, fh)
    with open(os.path.join(segments, name + ".gd"), "w") as fh:
        fh.write("extends Node\n")


# ------------------------------------------------------------ manifests
def test_manifest_shape_law(segments_dir):
    write_manifest(segments_dir, "10-a", GOOD_MANIFEST)
    segs = build.load_manifests(segments_dir)
    assert [s[0] for s in segs] == ["10-a"]
    assert [i["name"] for i in segs[0][2]] == ["one", "two"]

    # a .gd without a manifest is not built, and does not disturb the order
    with open(os.path.join(segments_dir, "05-bare.gd"), "w") as fh:
        fh.write("extends Node\n")
    write_manifest(segments_dir, "20-z", GOOD_MANIFEST)
    assert [s[0] for s in build.load_manifests(segments_dir)] == ["10-a", "20-z"]

    # refused shapes
    for bad in ({"importers": []},
                {"importers": [{"name": "x", "argv": ["{python}", "{port}"]}]},
                {"importers": [{"argv": ["{out}"]}]},
                {"importers": [{"name": 7, "argv": ["{out}"]}]},
                {"importers": "no"}):
        write_manifest(segments_dir, "30-bad", bad)
        with pytest.raises(build.BuildRefusal):
            build.load_manifests(segments_dir)
        os.remove(os.path.join(segments_dir, "30-bad.import.json"))

    with open(os.path.join(segments_dir, "40-notjson.import.json"), "w") as fh:
        fh.write("{nope")
    with open(os.path.join(segments_dir, "40-notjson.gd"), "w") as fh:
        fh.write("extends Node\n")
    with pytest.raises(build.BuildRefusal):
        build.load_manifests(segments_dir)


# ----------------------------------------------------------- placement
def test_gen_root_refused_inside_git_tree(tmp_path):
    repo = tmp_path / "repo"
    repo.mkdir()
    subprocess.run(["git", "init", "-q", str(repo)], check=True)
    args = build.argparse.Namespace(gen_root=str(repo / "gen"), rom=None,
                                    re_pin=None, segments=None)
    with pytest.raises(build.BuildRefusal) as exc:
        build.resolve_gen_root(args, "0123456789abcdef")
    assert "git work tree" in str(exc.value)


def test_gen_root_default_is_md5_named(outside_git, monkeypatch):
    monkeypatch.setenv("PORT_GEN_ROOT", None)
    monkeypatch.delenv("PORT_GEN_ROOT", raising=False)
    args = build.argparse.Namespace(gen_root=None, rom=None, re_pin=None,
                                    segments=None)
    root = build.resolve_gen_root(args, "0d131ff1d7896d6994b03fe2751d820b")
    assert root == os.path.join(build.GEN_ROOT_DEFAULT, "0d131ff1")
    assert not build.inside_git_tree(root)


def test_missing_rom_refused(tmp_path, monkeypatch):
    monkeypatch.setenv("POWERON_ROM", str(tmp_path / "no-rom.sfc"))
    args = build.argparse.Namespace(rom=str(tmp_path / "no-rom.sfc"),
                                    re_pin=None, gen_root=None, segments=None)
    with pytest.raises(build.BuildRefusal) as exc:
        build.resolve_only(args)
    assert "ROM not present" in str(exc.value)


# ------------------------------------------------------------- running
def test_importers_run_in_order_with_md5s(outside_git, segments_dir):
    write_manifest(segments_dir, "10-a", GOOD_MANIFEST)
    segs = build.load_manifests(segments_dir)
    gen_root = os.path.join(outside_git, "gen-ok")
    rows = build.run_importers(segs, "rom.sfc", "/pin", gen_root)
    assert [r["name"] for r in rows] == ["one", "two"]
    assert all(r["rc"] == 0 for r in rows)
    # placeholders substituted; {out} per importer name under the segment
    for row in rows:
        out_dir = row["out_dir"]
        assert out_dir == os.path.join(gen_root, "10-a", row["name"])
        assert row["argv"][0] == sys.executable
        assert row["argv"][-1] == out_dir
        assert "{python}" not in " ".join(row["argv"])
    one = rows[0]["outputs"]
    two = rows[1]["outputs"]
    assert sorted(one) == ["a.txt"]
    assert sorted(two) == ["b.bin"]
    import hashlib
    assert one["a.txt"] == hashlib.md5(b"A" * 10).hexdigest()
    assert two["b.bin"] == hashlib.md5(bytes(range(32))).hexdigest()


def test_importer_failure_refuses_and_names_it(outside_git, segments_dir):
    bad = {"importers": [
        {"name": "boom",
         "argv": ["{python}", "-c",
                  "import sys; sys.stderr.write('kaputt\\n'); sys.exit(3)",
                  "{out}"]}]}
    write_manifest(segments_dir, "10-a", bad)
    segs = build.load_manifests(segments_dir)
    with pytest.raises(build.BuildRefusal) as exc:
        build.run_importers(segs, "rom.sfc", "/pin",
                            os.path.join(outside_git, "gen-bad"))
    assert "kaputt" in str(exc.value)


def test_unresolved_placeholder_refused(outside_git, segments_dir):
    doc = {"importers": [{"name": "x",
                          "argv": ["{python}", "-c", "pass", "{out}",
                                   "{unknown}"]}]}
    write_manifest(segments_dir, "10-a", doc)
    segs = build.load_manifests(segments_dir)
    with pytest.raises(build.BuildRefusal) as exc:
        build.run_importers(segs, "rom.sfc", "/pin",
                            os.path.join(outside_git, "gen-ph"))
    assert "{unknown}" in str(exc.value)


def test_output_dir_inside_git_refused(outside_git, tmp_path, segments_dir):
    write_manifest(segments_dir, "10-a", GOOD_MANIFEST)
    segs = build.load_manifests(segments_dir)
    repo = tmp_path / "repo2"
    repo.mkdir()
    subprocess.run(["git", "init", "-q", str(repo)], check=True)
    with pytest.raises(build.BuildRefusal) as exc:
        build.run_importers(segs, "rom.sfc", "/pin", str(repo / "gen"))
    assert "git work tree" in str(exc.value)


# --------------------------------------------- placement + emptying (port-025)
def test_output_dir_emptied_before_run(outside_git, segments_dir):
    """a leftover inside an importer's output dir is removed before the
    run: no build row lists it, and it is gone from the dir."""
    write_manifest(segments_dir, "10-a", GOOD_MANIFEST)
    segs = build.load_manifests(segments_dir)
    gen_root = os.path.join(outside_git, "gen-empty")
    rows = build.run_importers(segs, "rom.sfc", "/pin", gen_root)
    one = os.path.join(gen_root, "10-a", "one")
    # plant a leftover file AND a leftover directory inside the written dir
    with open(os.path.join(one, "leftover.json"), "w") as fh:
        fh.write("{}")
    os.makedirs(os.path.join(one, "stale_dir"))
    with open(os.path.join(one, "stale_dir", "x.bin"), "wb") as fh:
        fh.write(b"x")
    rows2 = build.run_importers(segs, "rom.sfc", "/pin", gen_root)
    assert sorted(os.listdir(one)) == ["a.txt"]
    assert rows2[0]["outputs"].keys() == {"a.txt"}
    assert "leftover.json" not in rows2[0]["outputs"]
    assert sorted(rows2[0]["emptied"]) == ["a.txt", "leftover.json",
                                           "stale_dir"]
    assert rows2[0]["outputs"]["a.txt"] == rows[0]["outputs"]["a.txt"]


def test_outputs_in_subdirectories_are_listed(outside_git, segments_dir):
    """port-052: a row lists the files its importer writes in subdirectories
    too, by '/'-separated relative path (the scene tables write
    zones/<z>.<part>.bin), so the measure's gen-root guard knows them as
    this build's outputs; a re-run lists the same md5s."""
    doc = {"importers": [
        {"name": "../43-x/tables",
         "argv": ["{python}", "-c",
                  "import sys, os; d = sys.argv[1]; os.makedirs(os.path.join(d, 'zones'));"
                  "open(os.path.join(d, 'm.json'), 'wb').write(b'{}');"
                  "open(os.path.join(d, 'zones', '7.grid.bin'), 'wb').write(b'G' * 3)", "{out}"]},
        {"name": "../43-x/reader",
         "argv": ["{python}", "-c",
                  "import sys, os; open(os.path.join(sys.argv[1], 'r.txt'), 'wb').write("
                  "open(sys.argv[2], 'rb').read())", "{out}", "{out}/../tables/zones/7.grid.bin"]}]}
    write_manifest(segments_dir, "40-a", doc)
    segs = build.load_manifests(segments_dir)
    gen_root = os.path.join(outside_git, "gen-subdirs")
    rows = build.run_importers(segs, "rom.sfc", "/pin", gen_root)
    import hashlib
    assert list(rows[0]["outputs"]) == ["m.json", "zones/7.grid.bin"]
    assert rows[0]["outputs"]["zones/7.grid.bin"] == hashlib.md5(b"G" * 3).hexdigest()
    assert rows[1]["outputs"] == {"r.txt": hashlib.md5(b"G" * 3).hexdigest()}
    rows2 = build.run_importers(segs, "rom.sfc", "/pin", gen_root)
    assert [r["outputs"] for r in rows2] == [r["outputs"] for r in rows]
    sys.path.insert(0, HERE)
    import measure
    entries = [{"path": os.path.join(gen_root, "43-x", "tables", "zones", "7.grid.bin"), "purpose": "x"}]
    assert measure.genroot_refusals(entries, gen_root, rows) == []


def test_climbing_name_within_gen_root_allowed(outside_git, segments_dir):
    """an importer name may climb within the gen root (the engine's
    canonical paths: ../18-objects/title_objects) and the row's outputs
    land at the climbed location."""
    doc = {"importers": [
        {"name": "../20-b/shared",
         "argv": ["{python}", "-c",
                  "import sys, os; open(os.path.join(sys.argv[1], 's.txt'),"
                  "'wb').write(b'S')", "{out}"]}]}
    write_manifest(segments_dir, "10-a", doc)
    segs = build.load_manifests(segments_dir)
    gen_root = os.path.join(outside_git, "gen-climb")
    rows = build.run_importers(segs, "rom.sfc", "/pin", gen_root)
    assert os.path.isfile(os.path.join(gen_root, "20-b", "shared", "s.txt"))
    assert rows[0]["outputs"].keys() == {"s.txt"}


def test_output_dir_escaping_gen_root_refused(outside_git, segments_dir):
    doc = {"importers": [
        {"name": "../../escape",
         "argv": ["{python}", "-c", "pass", "{out}"]}]}
    write_manifest(segments_dir, "10-a", doc)
    segs = build.load_manifests(segments_dir)
    gen_root = os.path.join(outside_git, "gen-escape-root", "gen")
    os.makedirs(gen_root)
    with pytest.raises(build.BuildRefusal) as exc:
        build.run_importers(segs, "rom.sfc", "/pin", gen_root)
    assert "not a directory inside the gen root" in str(exc.value)
    assert not os.path.exists(os.path.join(outside_git, "gen-escape-root",
                                           "escape"))


def test_two_importers_one_output_dir_refused(outside_git, segments_dir):
    """the second importer would empty the first's outputs: refused before
    any importer runs."""
    doc = {"importers": [
        {"name": "shared",
         "argv": ["{python}", "-c",
                  "import sys, os; open(os.path.join(sys.argv[1], 'a.txt'),"
                  "'wb').write(b'A')", "{out}"]},
        {"name": "../10-a/shared",
         "argv": ["{python}", "-c",
                  "import sys, os; open(os.path.join(sys.argv[1], 'b.txt'),"
                  "'wb').write(b'B')", "{out}"]}]}
    write_manifest(segments_dir, "10-a", doc)
    segs = build.load_manifests(segments_dir)
    gen_root = os.path.join(outside_git, "gen-dup")
    with pytest.raises(build.BuildRefusal) as exc:
        build.run_importers(segs, "rom.sfc", "/pin", gen_root)
    assert "written by two importers" in str(exc.value)
    assert not os.path.exists(os.path.join(gen_root, "10-a"))


# --------------------------------------------------------------- main
def test_main_json_refusal(tmp_path, monkeypatch):
    monkeypatch.setenv("POWERON_ROM", str(tmp_path / "no-rom.sfc"))
    rc = build.main(["--rom", str(tmp_path / "no-rom.sfc"), "--json"])
    assert rc == 2
