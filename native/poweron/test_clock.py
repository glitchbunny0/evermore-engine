"""port-091: measure.py's clock switch (clock_plan): the default tape clock is unchanged, the hybrid refuses by name."""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import measure  # noqa: E402


def ns(**kw):
    a = argparse.Namespace(clock="tape", policy=None, clock_out=None)
    for k, v in kw.items():
        setattr(a, k, v)
    return a


def test_default_tape_clock_sets_no_environment():
    env, det = measure.clock_plan(ns(), b"{}")
    assert env == {} and det == {"clock": "tape"}


def test_parser_default_is_tape():
    a = measure.build_parser().parse_args([])
    assert a.clock == "tape" and a.policy is None and a.clock_out is None


def test_hybrid_refuses_tape_v2_and_no_boot_timing(tmp_path):
    env, det = measure.clock_plan(ns(clock="hybrid"), json.dumps({"schema": "poweron-tape/2"}).encode())
    assert "not poweron-tape/3" in det["refused"]
    env, det = measure.clock_plan(ns(clock="hybrid"), json.dumps({"schema": "poweron-tape/3", "timing": {}}).encode())
    assert "no boot timing" in det["refused"]
    env, det = measure.clock_plan(ns(clock="hybrid"), None)
    assert "no tape" in det["refused"]


def test_hybrid_policy_must_be_this_tapes(tmp_path):
    raw = json.dumps({"schema": "poweron-tape/3", "timing": {"x": 1}, "boot_timing": {"y": 1}}).encode()
    pol = tmp_path / "p.json"
    pol.write_text(json.dumps({"schema": "clock-policy/1", "tape_md5": "0" * 32}))
    env, det = measure.clock_plan(ns(clock="hybrid", policy=str(pol)), raw)
    assert "is not this tape's" in det["refused"]
    pol.write_text(json.dumps({"schema": "clock-policy/1", "tape_md5": hashlib.md5(raw).hexdigest()}))
    env, det = measure.clock_plan(ns(clock="hybrid", policy=str(pol)), raw)
    assert "refused" not in det
    assert env == {"POWERON_CLOCK": "hybrid", "POWERON_CLOCK_POLICY": str(pol)}
    env, det = measure.clock_plan(ns(clock="hybrid", policy=str(tmp_path / "absent.json")), raw)
    assert "no policy input" in det["refused"]


def test_native_needs_no_tape():
    env, det = measure.clock_plan(ns(clock="native"), None)
    assert env == {"POWERON_CLOCK": "native"} and "refused" not in det
