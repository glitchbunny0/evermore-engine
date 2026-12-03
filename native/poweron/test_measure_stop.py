#!/usr/bin/env python3
"""port-096: measure.py names the engine's stop (top-level `stop`, detail.engine) from the runner's native-out.json."""
import json
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import measure as M  # noqa: E402


def _out(tmp_path, segments, errors=(), cells=None):
    pad = {"rows": 6, "nmis_read_nonzero": 6}
    if cells is not None:
        pad["cells"] = cells
    (tmp_path / "native-out.json").write_text(json.dumps({"segments": segments, "errors": list(errors), "pad": pad}))
    return M.engine_stop(str(tmp_path))


def test_last_segment_stop_is_the_run_stop(tmp_path):
    r = _out(tmp_path, [{"stop": ""}, {"stop": "title mode's exit: set aside: routine_808CAD 80:8CAD"}],
             cells=[[1, 2, 3, 4, 5]])
    assert r["stop"] == "title mode's exit: set aside: routine_808CAD 80:8CAD"
    assert r["pad"]["cells"] == 1 and r["pad"]["rows"] == 6


def test_runner_error_named_when_the_last_segment_has_no_stop(tmp_path):
    r = _out(tmp_path, [{"stop": ""}, {"stop": ""}], errors=["timing has no mode entry 2"])
    assert r["stop"] == "runner error: timing has no mode entry 2"


def test_no_stop_no_error(tmp_path):
    assert _out(tmp_path, [{"stop": ""}])["stop"] == ""


def test_missing_out_file(tmp_path):
    assert M.engine_stop(str(tmp_path)) == {"stop": "", "stops": [], "out": None}


def test_emit_carries_top_level_stop(capsys):
    doc = M.emit(5, {}, {}, 5, stop="x")
    assert doc["stop"] == "x" and json.loads(capsys.readouterr().out)["stop"] == "x"
