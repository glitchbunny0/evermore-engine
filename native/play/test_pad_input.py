"""test_pad_input.py — port-101: the pad input on synthetic data only (no ROM, no tape, no cartridge value).

  ~/.local/bin/pytest native/play/test_pad_input.py --basetemp=/tmp/port101-pad-input

The Godot half (native/play/test_pad_input.gd, headless) runs the 12 buttons alone by key and by joypad button, the
opposite pairs, combinations, the scripted source (key / joy / mixed devices, from a worker thread) and the runner's
pad source branch; this file runs it, checks its verdict line, and holds the text-level facts: the word layout equals
the capture tool's, every binding is documented in the README, play.gd hands the live source to the runner.
"""
import os
import re
import subprocess
import sys

import pytest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
NATIVE = os.path.dirname(HERE)
CHECKS = os.path.join(NATIVE, "checks")
sys.path.insert(0, CHECKS)

import combined_capture as CB  # noqa: E402

GODOT = os.path.expanduser("~/.local/bin/godot")
GD = open(os.path.join(HERE, "pad_input.gd")).read()
README = open(os.path.join(HERE, "README.md")).read()
BUTTONS = ["B", "Y", "Select", "Start", "Up", "Down", "Left", "Right", "A", "X", "L", "R"]


def table(name, text=GD):
    m = re.search(r"^\s*const %s := \{(.*?)\}" % name, text, re.S | re.M)
    assert m, name
    out = {}
    for k, v in re.findall(r'"(\w+)":\s*(\w+)', m.group(1)):
        out[k] = v
    return out


def test_bit_table_is_the_capture_tools_layout():
    bits = {k: int(v, 16) for k, v in table("BIT").items()}
    assert bits == {k: int(v) for k, v in CB.BUTTONS.items()}
    assert list(bits) == BUTTONS


def test_tables_cover_the_twelve_buttons_once():
    for name in ("BIT", "KEY", "JOY"):
        assert list(table(name)) == BUTTONS
    assert len(set(table("KEY").values())) == 12
    assert len(set(table("JOY").values())) == 12


def test_script_tables_equal_the_default_binding():
    # the scripted source's own copies (a swapped binding in the shipped tables must show as a wrong word)
    inner = GD[GD.index("class Scripted"):]
    for outer, own in (("KEY", "SCRIPT_KEY"), ("JOY", "SCRIPT_JOY")):
        assert table(own, inner) == table(outer)
    assert {k: int(v, 16) for k, v in table("SCRIPT_BIT", inner).items()} == {k: int(v, 16) for k, v in table("BIT").items()}


def test_readme_documents_every_button_and_both_bindings():
    sec = README[README.index("## The pad (port-101)"):]
    keys = table("KEY")
    joys = table("JOY")
    bits = table("BIT")
    names = {"KEY_BACKSPACE": "Backspace", "KEY_ENTER": "Enter", "KEY_UP": "Up arrow", "KEY_DOWN": "Down arrow",
             "KEY_LEFT": "Left arrow", "KEY_RIGHT": "Right arrow"}
    for b in BUTTONS:
        rows = [ln for ln in sec.splitlines() if ln.startswith("| %s |" % b)]
        assert len(rows) == 1, "README pad table needs exactly one row for %s" % b
        cells = [c.strip() for c in rows[0].strip("|").split("|")]
        assert cells[1] == names.get(keys[b], keys[b].replace("KEY_", "")), (b, cells)
        assert cells[2] == joys[b].replace("JOY_BUTTON_", ""), (b, cells)
        assert int(cells[3], 16) == int(bits[b], 16), (b, cells)
    assert "Left+Right" in sec and "0300" in sec


def test_play_gd_sets_the_runner_source_and_keeps_movie_runs_on_the_tape():
    play = open(os.path.join(HERE, "play.gd")).read()
    assert "ChainRunner.pad_source = Callable(self, \"_pad_source\")" in play
    assert 'Engine.get_write_movie_path() != ""' in play
    runner = open(os.path.join(NATIVE, "engine", "chain", "runner.gd")).read()
    assert "static var pad_source: Callable = Callable()" in runner
    assert "pad_source.is_valid()" in runner


def test_scripted_events_are_sent_on_the_main_thread_by_service():
    # the events leave only _apply (parse + flush); the engine thread's source() applies only when it is itself the
    # main thread (the unit test's single-thread runs); poweron.gd calls service() on the main thread every frame
    inner = GD[GD.index("class Scripted"):]
    assert inner.count("Input.parse_input_event(") == 1 and inner.count("Input.flush_buffered_events()") == 1
    assert "events_off_main_thread" in inner and "OS.get_main_thread_id()" in inner
    src = inner[inner.index("func source("):inner.index("func census(")]
    assert "if on_main:\n\t\t\t\t_apply(want)" in src
    assert "func service()" in inner and "_apply(wanted(_announced))" in inner
    poweron = open(os.path.join(NATIVE, "poweron", "poweron.gd")).read()
    loop = poweron[poweron.index("for i in range(1, n + 1):"):poweron.index("out.close()")]
    assert loop.index("_segment_pump(i)") < loop.index("_pad_script.service()") < loop.index("await RenderingServer.frame_post_draw")
    runner = open(os.path.join(NATIVE, "engine", "chain", "runner.gd")).read()
    assert "pad_source.call(pad_frame, pad_frame_of(pad_n + 1))" in runner
    assert "on the main thread" in README


@pytest.mark.skipif(not os.path.exists(GODOT), reason="godot missing")
def test_godot_half_passes():
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", "res://play/test_pad_input.gd"],
                       capture_output=True, text=True, timeout=180, stdin=subprocess.DEVNULL)
    lines = r.stdout.splitlines()
    fails = [ln for ln in lines if ln.startswith("FAIL")]
    assert not fails, fails
    verdict = [ln for ln in lines if ln.startswith("test_pad_input ")]
    assert verdict and verdict[-1].startswith("test_pad_input PASS"), r.stdout[-600:]
    assert r.returncode == 0
