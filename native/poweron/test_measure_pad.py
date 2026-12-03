"""test_measure_pad.py — port-101: measure.py's scripted-pad option on synthetic data only (no ROM, no Godot run).

  ~/.local/bin/pytest native/poweron/test_measure_pad.py --basetemp=/tmp/port101-measure-pad
"""
import json
import os
import sys

import pytest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import measure as M  # noqa: E402


def parse(*argv):
    return M.build_parser().parse_args(list(argv))


def test_default_is_the_tape_pad_and_changes_nothing():
    a = parse("--json", "--frames", "10")
    assert a.pad_input == "tape" and a.pad_device == "key"
    assert M.pad_plan(a) == ({}, None)


def test_scripted_sets_the_runner_environment_only():
    a = parse("--pad-input", "scripted")
    env, detail = M.pad_plan(a)
    assert env == {"POWERON_PAD": "scripted", "POWERON_PAD_DEVICE": "key"}
    assert detail == {"pad_input": "scripted", "device": "key"}
    env, _ = M.pad_plan(parse("--pad-input", "scripted", "--pad-device", "joy"))
    assert env["POWERON_PAD_DEVICE"] == "joy"
    # the clock's environment is its own and is not touched
    cenv, _ = M.clock_plan(a, None)
    assert "POWERON_PAD" not in cenv


def test_parser_refuses_unknown_values():
    with pytest.raises(SystemExit):
        parse("--pad-input", "live")
    with pytest.raises(SystemExit):
        parse("--pad-input", "scripted", "--pad-device", "mouse")


def test_the_official_measure_refuses_the_pad_envs_by_name(monkeypatch):
    monkeypatch.delenv("POWERON_PAD", raising=False)
    monkeypatch.delenv("POWERON_PAD_DEVICE", raising=False)
    assert "POWERON_PAD" not in M.test_seam_refusal()
    monkeypatch.setenv("POWERON_PAD", "scripted")
    assert M.test_seam_refusal() == ["POWERON_PAD"]
    monkeypatch.setenv("POWERON_PAD_DEVICE", "joy")
    assert set(M.test_seam_refusal()) == {"POWERON_PAD", "POWERON_PAD_DEVICE"}


def test_engine_stop_digests_the_per_nmi_words(tmp_path):
    cells = [[10, 5, 0, 0, 0, 1], [11, 6, 0x1000, 0, 0x1000, 2], [12, 7, 0, 0, 0, 3]]
    doc = {"segments": [{"stop": ""}], "errors": [], "pad": {"rows": 1, "cells": cells}}
    (tmp_path / "native-out.json").write_text(json.dumps(doc))
    a = M.engine_stop(str(tmp_path))["pad"]
    assert a["cells"] == 3 and len(a["words_md5"]) == 32
    # the digest follows the words and their NMI numbers only
    cells2 = [[99, 5, 1, 1, 0, 1], [98, 6, 2, 2, 0x1000, 2], [97, 7, 3, 3, 0, 3]]
    doc["pad"]["cells"] = cells2
    (tmp_path / "native-out.json").write_text(json.dumps(doc))
    assert M.engine_stop(str(tmp_path))["pad"]["words_md5"] == a["words_md5"]
    cells2[1][4] = 0x8000
    (tmp_path / "native-out.json").write_text(json.dumps(doc))
    assert M.engine_stop(str(tmp_path))["pad"]["words_md5"] != a["words_md5"]
    # no cells, no digest (the default untaped result keeps its shape)
    doc["pad"] = {"rows": 0}
    (tmp_path / "native-out.json").write_text(json.dumps(doc))
    assert "words_md5" not in M.engine_stop(str(tmp_path))["pad"]
