"""test_desk.py — port-140 (DESK): the desk launcher's named refusals and its ROM / gen-root
resolution, the missing-root build wiring (a synthetic builder), and the scene's static law
(the desk scene hosts play.tscn, names the seam, and only a person's run gets its switches).
Synthetic data only (no ROM, no cartridge value): the gate refusal runs on junk bytes — except
the two launcher-propagation regressions, which run the repo's real build.py on the gated owner
ROM when it is present (skipped by name otherwise) and write only into pytest tmp.

  ~/.local/bin/pytest native/play/test_desk.py --basetemp=/tmp/port140-desk
"""
import argparse
import json
import os
import subprocess
import sys

import pytest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))

sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import desk  # noqa: E402

GODOT = os.path.expanduser("~/.local/bin/godot")
HAVE_GODOT = os.path.isfile(GODOT)
OWNER_ROM = desk.ROM_DEFAULT
HAVE_OWNER_ROM = os.path.isfile(OWNER_ROM)


def _run(argv, env=None):
    e = dict(os.environ)
    e.update(env or {})
    e.setdefault("DISPLAY", ":0")                 # a display unless the case removes it
    return subprocess.run([sys.executable, os.path.join(HERE, "desk.py")] + argv,
                          capture_output=True, text=True, env=e, timeout=120)


def _rom(tmp_path, name="bogus.sfc", size=64):
    p = tmp_path / name
    p.write_bytes(bytes(range(256))[:size])       # junk: exists, never a ROM the gate accepts
    return str(p)


def test_no_rom_refusal(tmp_path):
    home = tmp_path / "home"
    home.mkdir()
    pr = _run([], env={"HOME": str(home)})
    assert pr.returncode == 2
    assert "desk: refused: no rom: no --rom, POWERON_ROM unset and the default" in pr.stdout


def test_rom_not_found_refusal(tmp_path):
    pr = _run(["--rom", str(tmp_path / "none.sfc")], env={"HOME": str(tmp_path)})
    assert pr.returncode == 2
    assert "desk: refused: no rom: --rom names" in pr.stdout and "does not exist" in pr.stdout


def test_env_rom_not_found_refusal(tmp_path):
    pr = _run([], env={"POWERON_ROM": str(tmp_path / "none.sfc")})
    assert pr.returncode == 2
    assert "desk: refused: no rom: POWERON_ROM names" in pr.stdout


def test_no_godot_refusal(tmp_path):
    home = tmp_path / "home"
    home.mkdir()
    pr = _run(["--rom", _rom(tmp_path)], env={"HOME": str(home), "PATH": ""})
    assert pr.returncode == 2
    assert "desk: refused: no godot:" in pr.stdout


def test_no_display_refusal(tmp_path):
    if not HAVE_GODOT:
        return                                      # the real godot resolves it; skip elsewhere
    pr = _run(["--rom", _rom(tmp_path)], env={"DISPLAY": "", "WAYLAND_DISPLAY": ""})
    assert pr.returncode == 2
    assert "desk: refused: no display:" in pr.stdout


def test_gate_refusal(tmp_path):
    if not HAVE_GODOT:
        return
    pr = _run(["--rom", _rom(tmp_path)])
    assert pr.returncode == 2
    assert "desk: refused: rom gate refused" in pr.stdout


def test_rom_resolution_order(tmp_path):
    good = tmp_path / "g.sfc"
    good.write_bytes(b"x")
    a = argparse.Namespace(rom=None)
    # the default is only consulted when neither --rom nor POWERON_ROM names one
    old_default = desk.ROM_DEFAULT
    try:
        desk.ROM_DEFAULT = str(good)
        assert desk.resolve_rom(a) == str(good)
        os.environ["POWERON_ROM"] = str(tmp_path / "p.sfc")
        (tmp_path / "p.sfc").write_bytes(b"y")
        assert desk.resolve_rom(a) == str(tmp_path / "p.sfc")
        a.rom = str(tmp_path / "c.sfc")
        (tmp_path / "c.sfc").write_bytes(b"z")
        assert desk.resolve_rom(a) == str(tmp_path / "c.sfc")   # --rom wins
    finally:
        desk.ROM_DEFAULT = old_default
        os.environ.pop("POWERON_ROM", None)


def test_gen_root_resolution_order(tmp_path):
    a = argparse.Namespace(gen_root=None)
    assert desk.resolve_gen_root(a, "0123456789abcdef") == \
        os.path.join(desk.GEN_ROOT_DEFAULT, "01234567")
    os.environ["PORT_GEN_ROOT"] = str(tmp_path / "envroot")
    assert desk.resolve_gen_root(a, "0123456789abcdef") == str(tmp_path / "envroot")
    a.gen_root = str(tmp_path / "named")
    assert desk.resolve_gen_root(a, "0123456789abcdef") == str(tmp_path / "named")
    os.environ.pop("PORT_GEN_ROOT", None)


def test_tree_files_and_present_root(tmp_path):
    root = tmp_path / "gen"
    assert desk.tree_files(str(root)) == []                       # missing dir: no files
    root.mkdir()
    assert desk.tree_files(str(root)) == []                       # empty dir: no files
    (root / "42-demo").mkdir()
    (root / "42-demo" / "a.bin").write_bytes(b"1")
    assert desk.tree_files(str(root)) == [os.path.join("42-demo", "a.bin")]


def test_missing_root_builds_once(tmp_path, capsys):
    # a synthetic builder: creates one file under the --gen-root it is given
    builder = tmp_path / "fake_build.py"
    builder.write_text("import os, sys\n"
                       "root = sys.argv[sys.argv.index('--gen-root') + 1]\n"
                       "os.makedirs(os.path.join(root, '42-demo'), exist_ok=True)\n"
                       "open(os.path.join(root, '42-demo', 'a.bin'), 'wb').write(b'x')\n"
                       "print('BUILD OK')\n")
    old = desk.BUILD
    try:
        desk.BUILD = str(builder)
        root = tmp_path / "gen"
        desk.ensure_gen_root(str(root), "rom")
        out = capsys.readouterr().out
        assert "gen root missing" in out and desk.tree_files(str(root)) == [os.path.join("42-demo", "a.bin")]
        desk.ensure_gen_root(str(root), "rom")                    # present now: no rebuild
        assert capsys.readouterr().out.count("gen root missing") == 0
    finally:
        desk.BUILD = old


def test_failing_build_is_a_refusal(tmp_path):
    builder = tmp_path / "bad_build.py"
    builder.write_text("import sys\nsys.exit(3)\n")
    old = desk.BUILD
    try:
        desk.BUILD = str(builder)
        try:
            desk.ensure_gen_root(str(tmp_path / "gen"), "rom")
            assert False, "the failed build must refuse"
        except desk.DeskRefusal as exc:
            assert "generated root build failed rc=3" in str(exc)
    finally:
        desk.BUILD = old


def test_scene_statics():
    tscn = open(os.path.join(HERE, "desk.tscn")).read()
    assert 'path="res://play/play.tscn"' in tscn and 'path="res://play/desk.gd"' in tscn
    assert 'instance=ExtResource' in tscn                     # the play scene is a child node
    gd = open(os.path.join(HERE, "desk.gd")).read()
    # a person's run only: the switches sit behind the POWERON_OUT guard (captured in _init,
    # before the play child and its runner read any environment)
    assert '_person = OS.get_environment(OUT_ENV) == ""' in gd and 'OS.set_environment(DISCARD_ENV, "1")' in gd
    assert 'OS.set_environment(FRAMES_ENV, str(NO_BUDGET))' in gd
    # the window close becomes a stop request through the runner's own API; the seam emits the signal
    assert "close_requested" in gd and "request_stop" in gd and "auto_accept_quit = false" in gd
    assert "DESK_TEST_CLOSE_AT" in gd and gd.count('print("desk: window-close stop at game frame') == 1
    poweron = open(os.path.join(REPO, "native", "poweron", "poweron.gd")).read()
    assert 'POWERON_DISCARD' in poweron and "func request_stop()" in poweron
    # the discard switch never opens the picture file; the off path keeps its open
    assert 'if not discard:' in poweron and 'FileAccess.open(out_path, FileAccess.WRITE)' in poweron
    # the runner's quit line is pinned by sound_latch_check's whitelist (poweron.gd:317): the file
    # stays line-neutral and the quit stays on its line
    plines = poweron.split("\n")
    assert plines[316].strip() == "get_tree().quit(0)" and len(plines) == 318


def test_docs_name_the_seam_and_the_run_dir():
    doc = open(os.path.join(HERE, "DESK.md")).read()
    for needle in ("DESK_TEST_CLOSE_AT", "no picture stream", "user://", "window-close stop",
                   "no godot", "no display", "rom gate refused", "100000000"):
        assert needle in doc, needle


FAKE_GODOT = """#!/usr/bin/env python3
import json, os, sys
json.dump({"argv": sys.argv[1:],
           "POWERON_ROM": os.environ.get("POWERON_ROM"),
           "NATIVE_GEN_DIR": os.environ.get("NATIVE_GEN_DIR")},
          open(os.environ["FAKE_GODOT_OUT"], "w"), indent=1, sort_keys=True)
"""


def _fake_godot_env(tmp_path, out_name):
    """A minimal isolated environment whose only godot is a recording stub: HOME moves (so the
    launcher's hardcoded ~/.local/bin/godot misses) and PATH leads with the stub's directory."""
    home = tmp_path / "home"
    bin_ = tmp_path / "fakebin"
    home.mkdir(exist_ok=True)
    bin_.mkdir(exist_ok=True)
    fake = bin_ / "godot"
    fake.write_text(FAKE_GODOT)
    fake.chmod(0o755)
    env = {"HOME": str(home), "PATH": str(bin_) + os.pathsep + os.environ.get("PATH", ""),
           "DISPLAY": ":987", "FAKE_GODOT_OUT": str(tmp_path / out_name)}
    return env


def _run_iso(argv, cwd, env, timeout=300):
    return subprocess.run([sys.executable, os.path.join(HERE, "desk.py")] + argv,
                          capture_output=True, text=True, env=env, cwd=str(cwd), timeout=timeout)


def _assert_propagated(pr, env, gen_root, selected_abs):
    assert pr.returncode == 0, pr.stdout + pr.stderr
    assert "desk: refused" not in pr.stdout and "BUILD REFUSED" not in pr.stdout
    assert "desk: rom gated: %s revision" % selected_abs in pr.stdout
    assert "desk: launching: " in pr.stdout
    assert len(desk.tree_files(str(gen_root))) > 0              # the fresh root was really built
    rec = json.load(open(env["FAKE_GODOT_OUT"]))
    assert rec["POWERON_ROM"] == selected_abs                   # the scene inherits the selection
    assert rec["NATIVE_GEN_DIR"] == str(gen_root)


def test_selected_rom_beats_conflicting_env_rom(tmp_path):
    """Regression (review round 1): an explicit --rom must survive the builder boundary even
    when an inherited POWERON_ROM names a missing file (build.py prefers the env ROM)."""
    if not HAVE_OWNER_ROM:
        pytest.skip("owner ROM absent at %s — launcher-propagation regression needs it" % OWNER_ROM)
    env = _fake_godot_env(tmp_path, "fakeA.json")
    env["POWERON_ROM"] = str(tmp_path / "missing-env-rom.sfc")  # a name only, never a file
    gen_root = tmp_path / "genA"
    gen_root.mkdir()
    cwd = tmp_path / "cwdA"
    cwd.mkdir()
    pr = _run_iso(["--rom", OWNER_ROM, "--gen-root", str(gen_root)], cwd, env)
    _assert_propagated(pr, env, gen_root, OWNER_ROM)


def test_relative_rom_survives_the_build_cwd(tmp_path):
    """Regression (review round 1): a relative --rom is resolved in the CALLER's directory and
    must still gate, build and launch although the builder runs with cwd=REPO."""
    if not HAVE_OWNER_ROM:
        pytest.skip("owner ROM absent at %s — launcher-propagation regression needs it" % OWNER_ROM)
    env = _fake_godot_env(tmp_path, "fakeB.json")
    env["POWERON_ROM"] = ""                                     # neither inherited nor consulted
    cwd = tmp_path / "cwdB"
    cwd.mkdir()
    os.symlink(OWNER_ROM, cwd / "owned-rom.sfc")
    gen_root = tmp_path / "genB"
    gen_root.mkdir()
    pr = _run_iso(["--rom", "owned-rom.sfc", "--gen-root", str(gen_root)], cwd, env)
    _assert_propagated(pr, env, gen_root, os.path.join(str(cwd), "owned-rom.sfc"))
