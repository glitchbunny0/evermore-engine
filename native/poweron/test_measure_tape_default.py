"""test_measure_tape_default.py — port-020: no tape flag = the store tape (the default), `--tape FILE`
unchanged, `--no-tape` = the untaped run. This makes the ruled, taped measurement the one the goal wrapper
scores: goals.yaml decision t_5d0f38b3 (Timo's title-scoring ruling) has the measurement replay the
original's draws and skipped frames like joypad input, everything else native, frames exact. Synthetic data
only: no ROM byte, no oracle, no Godot run, no cartridge-derived value.

  ~/.local/bin/pytest native/poweron/test_measure_tape_default.py --basetemp=/tmp/port020-tape-default
"""
import json
import os
import subprocess
import sys

import pytest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import tape as T    # noqa: E402
import measure as M  # noqa: E402

ROM_MD5 = "0" * 31 + "1"
ORA_MD5 = "f" * 32


def synthetic(frames=40):
    vm = [3, 5, 6, 20, 21]
    obj = [3, 5, 7, 20]
    draws = [(T.FLICKER_SITE, 0x1234), (T.BOLT_SITE, 0xFFFF), (T.FLICKER_SITE, 0), (T.FLICKER_SITE, 7)]
    return T.assemble(ROM_MD5, ORA_MD5, frames, vm, obj, draws)


def write_tape(path, doc):
    with open(path, "wb") as fh:
        fh.write(T.dump(doc))
    return str(path)


def fake_store(tmp_path, doc, rows=40):
    """rows.jsonl + meta.json + img/ + tape-v2.json (port-026) = doc: everything the default path reads before the build."""
    store = tmp_path / "store"
    (store / "img").mkdir(parents=True)
    (store / "rows.jsonl").write_text(
        "".join(json.dumps({"f": f, "md5": "0" * 32}) + "\n" for f in range(1, rows + 1)))
    (store / "meta.json").write_text(json.dumps({"rom_md5": ROM_MD5, "oracle_md5": ORA_MD5}))
    write_tape(store / T.STORE_TAPE_V2, doc)
    return str(store)


class Args:
    """what tape_step reads on the default path (no flag) and on a bare `--tape`."""

    def __init__(self, tape, re_pin=None):
        self.tape, self.re_pin = tape, re_pin


# ------------------------------------------------------- argument resolution
def test_no_flag_resolves_to_the_store_tape():
    taped, file = M.tape_plan(M.build_parser().parse_args(["--json"]))
    assert taped and file is None                  # the store tape-v2.json, like a bare --tape


def test_bare_tape_and_tape_file_resolve_unchanged():
    assert M.tape_plan(M.build_parser().parse_args(["--json", "--tape"])) == (True, None)
    assert M.tape_plan(M.build_parser().parse_args(
        ["--json", "--tape", "/x/f.json"])) == (True, "/x/f.json")


def test_no_tape_is_the_opt_out():
    assert M.tape_plan(M.build_parser().parse_args(["--json", "--no-tape"])) == (False, None)


def test_tape_and_no_tape_are_mutually_exclusive():
    with pytest.raises(SystemExit):
        M.build_parser().parse_args(["--json", "--tape", "--no-tape"])


# ------------------------------------------ the default path IS the store path
def test_default_and_bare_tape_resolve_the_same_store_tape(tmp_path):
    store = fake_store(tmp_path, synthetic())
    ra, pa, da = M.tape_step(Args(None), store, {"rom_md5": ROM_MD5}, 40, {})
    rb, pb, db = M.tape_step(Args("auto"), store, {"rom_md5": ROM_MD5}, 40, {})
    assert pa == pb == os.path.join(store, T.STORE_TAPE_V2)
    assert ra == rb and da["md5"] == db["md5"] and da["audit"] == db["audit"] == "clean"


def test_default_path_refuses_a_forbidden_field(tmp_path):
    doc = synthetic()
    doc["camera"] = [[0, 0]]
    store = fake_store(tmp_path, doc)
    with pytest.raises(M.TapeRefusal) as e:
        M.tape_step(Args(None), store, {"rom_md5": ROM_MD5}, 40, {})
    assert "camera" in str(e.value) and "forbidden field" in str(e.value)


def test_default_path_copies_the_same_recording_when_absent(tmp_path):
    """no tape-v2.json in the store -> the default path records it there, like a bare --tape (the same
    resolution both paths take; the recording itself is the oracle path and is not run here)."""
    store = fake_store(tmp_path, synthetic())
    os.remove(os.path.join(store, T.STORE_TAPE_V2))
    seen = []

    def fake_record(ns):
        seen.append(ns.out)
        with open(ns.out, "wb") as fh:
            fh.write(T.dump(synthetic()))
        return 0

    orig = M.poweron_tape.record
    M.poweron_tape.record = fake_record
    try:
        raw, path, detail = M.tape_step(Args(None), store, {"rom_md5": ROM_MD5}, 40, {})
    finally:
        M.poweron_tape.record = orig
    assert seen == [os.path.join(store, T.STORE_TAPE_V2)]
    assert detail["recorded_now"] and os.path.isfile(os.path.join(store, T.STORE_TAPE_V2))
    assert raw == T.dump(synthetic())


# --------------------------------------------------------------- the CLI default
def test_cli_default_refuses_a_doctored_store_copy_value_zero_exit_four(tmp_path):
    """no tape flag, doctored store copy via --store: value 0, detail.refused, exit 4, before the build."""
    doc = synthetic()
    doc["camera"] = [[0, 0]]
    store = fake_store(tmp_path, doc)
    r = subprocess.run([sys.executable, os.path.join(HERE, "measure.py"), "--json", "--frames", "40",
                        "--store", store], capture_output=True, text=True)
    out = json.loads(r.stdout.strip().splitlines()[-1])
    assert out["value"] == 0
    if r.returncode == 4:
        assert "forbidden field" in out["detail"]["refused"]["tape"]
        assert "build" not in out["detail"]        # refused before the build step
    else:
        # the store lies inside a pytest tmp dir, which may sit in a git work tree: refused by name (exit 2)
        assert r.returncode == 2 and out["detail"]["store_refused"]


def test_cli_no_tape_skips_the_tape_step(tmp_path, monkeypatch, capsys):
    """--no-tape: the untaped run — the tape step never runs (a doctored store copy is not even read),
    no detail.tape, and the run proceeds to the (here refusing) build instead of stopping at the tape."""
    doc = synthetic()
    doc["camera"] = [[0, 0]]
    doctored = fake_store(tmp_path / "doctored", doc)
    calls = []

    def canary(*a, **k):
        calls.append(a)
        raise AssertionError("tape_step must not run on --no-tape")

    monkeypatch.setattr(M, "tape_step", canary)
    monkeypatch.setenv("POWERO" + "N_ROM", "/nonexistent")   # the build refuses; no Godot, no importers
    args = M.build_parser().parse_args(["--json", "--frames", "40", "--no-tape",
                                        "--store", str(doctored)])
    assert M.cmd_measure(args) == M.EXIT_RUNNER_FAILED
    assert calls == []
    out = json.loads(capsys.readouterr().out.strip().splitlines()[-1])
    assert out["value"] == 0
    assert "tape" not in out["detail"] and "refused" not in out["detail"]
    assert "build" in out["detail"]
