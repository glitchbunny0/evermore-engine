"""port-102: the native source's release rule (poweron/pipe/native_source.gd RowHold, rule mode) on synthetic rows
only (no ROM, no tape, no cartridge value).

  ~/.local/bin/pytest native/poweron/pipe/test_row_release.py --basetemp=/tmp/port102-row-release

A held record b leaves as soon as no row labelled <= b can still arrive: the boundary after b has delivered its rows
AND no text call queued in chain/rows.gd's tq carries a label <= b. HOLD stays as an upper bound (forced releases are
counted; a row that then comes late is the named row-late stop), so an open call can never stall the pipe.
"""
import json
import os
import re
import subprocess
import textwrap

import pytest

HERE = os.path.dirname(os.path.abspath(__file__))
NATIVE = os.path.dirname(os.path.dirname(HERE))
GODOT = os.path.expanduser("~/.local/bin/godot")
SRC = open(os.path.join(HERE, "native_source.gd")).read()

JOB = textwrap.dedent('''
    extends SceneTree
    const NS = preload("res://poweron/pipe/native_source.gd")
    const Rows = preload("res://engine/chain/rows.gd")
    func _row(f: int, kind: String) -> Dictionary:
        return {"f": f, "kind": kind, "pc": "801234", "reg": "2118", "op": "sta", "a": 1, "x": 0, "y": 0,
                "mf": 1, "xf": 1}
    func _text(f: int, kind: String) -> Array:
        return [{"f": f, "kind": kind, "pc": "8CA960" if kind == "glyph" else "8CB2F2", "ret": "8CB09B"}, 0, true]
    # boundaries lo..hi: each batch carries its own store row (labelled b - 1) plus extra[b]; calls[b] = the text
    # queue as it stands when boundary b is emitted (absent: unchanged). Returns the pushes [b, at, rows] or a STOP.
    func _feed(g, lo: int, hi: int, extra: Dictionary, calls: Dictionary) -> Array:
        var pushed: Array = []
        for b in range(lo, hi + 1):
            if calls.has(b):
                g.calls = calls[b]
            var ev: Array = []
            for r in extra.get(b, []):
                ev.append(r)
            ev.append(_row(b - 1, "store"))
            if g.rows(b, ev) != "":
                pushed.append(["STOP", g.error])
                return pushed
            for item in g.record(b, PackedByteArray()):
                pushed.append([item[0], b, (item[2] as Array).map(func(r): return "%s f%d" % [r["kind"], r["f"]])])
        return pushed
    func _census(g) -> Dictionary:
        return {"released": g.released, "wait_hist": g.wait_hist, "held_max": g.held_max, "wait_max": g.wait_max,
                "wait_call": g.wait_call, "forced": g.forced, "late": g.rows_late, "error": g.error,
                "lag_max": g.lag_max}
    func _init() -> void:
        var out: Dictionary = {}
        # no text call: every record leaves at the next boundary (wait 1)
        var a = NS.RowHold.new(16, true)
        a.calls = []
        out["plain"] = _feed(a, 2, 8, {}, {})
        out["plain_census"] = _census(a)
        # a window fill that begins in frame 4 and returns at boundary 9 (its row f4 arrives with batch 9):
        # records 4..8 wait for it, then leave together; record 3 is not held (its label is below the call's)
        var w = NS.RowHold.new(16, true)
        var open4 := [_text(4, "win_fill")]
        out["fill"] = _feed(w, 2, 11, {9: [_row(4, "win_fill")]}, {5: open4, 9: []})
        out["fill_census"] = _census(w)
        # a nested call that returned (closed) waits in the queue behind the open outer call: the outer call's
        # label holds the records until both rows leave together (rows leave in call order)
        var q = NS.RowHold.new(16, true)
        var closed_behind := [_text(5, "glyph"), _text(6, "glyph")]
        closed_behind[1][2] = false
        out["queued"] = _feed(q, 2, 9, {8: [_row(5, "glyph"), _row(6, "glyph")]}, {6: closed_behind, 8: []})
        out["queued_census"] = _census(q)
        # the upper bound: a call that never returns never stalls the pipe: records leave once HOLD are held
        var u = NS.RowHold.new(3, true)
        out["bound"] = _feed(u, 2, 10, {}, {3: [_text(2, "win_fill")]})
        out["bound_census"] = _census(u)
        # ... and its row, arriving after its record was forced out, is the named row-late stop (never a clamp)
        var v = NS.RowHold.new(3, true)
        out["bound_late"] = _feed(v, 2, 10, {9: [_row(2, "win_fill")]}, {3: [_text(2, "win_fill")], 9: []})
        out["bound_late_census"] = _census(v)
        # a non-text row two boundaries late (no call holds its record) is the named row-late stop
        var l = NS.RowHold.new(16, true)
        l.calls = []
        out["late"] = _feed(l, 2, 8, {6: [_row(4, "store")]}, {})
        # the rule reads chain/rows.gd's static tq when no queue is given (the runner's own)
        var s = NS.RowHold.new(16, true)
        Rows.tq = [_text(3, "glyph")]
        var st := _feed(s, 2, 5, {}, {})
        Rows.tq = []
        st += _feed(s, 6, 6, {}, {})
        out["static"] = st
        # the fixed FIFO (check-side hold:K) is the old rule: K records held, whatever the text calls
        var k = NS.RowHold.new(2, false)
        k.calls = [_text(2, "win_fill")]
        out["fixed2"] = _feed(k, 2, 7, {}, {})
        print("RRULE " + JSON.stringify(out))
        quit(0)
''')


def run_job(tmp_path):
    probe = tmp_path / "rrule.gd"
    probe.write_text(JOB)
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(probe)],
                       capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert "SCRIPT ERROR" not in r.stdout + r.stderr, r.stdout + r.stderr
    m = re.search(r"^RRULE (.+)$", r.stdout, re.M)
    assert m, r.stdout + r.stderr
    return json.loads(m.group(1))


@pytest.fixture(scope="module")
def got(tmp_path_factory):
    if not os.path.exists(GODOT):
        pytest.skip("godot missing")
    return run_job(tmp_path_factory.mktemp("rrule"))


def at(pushes):
    """record label -> the boundary it left at"""
    return {int(p[0]): int(p[1]) for p in pushes if p[0] != "STOP"}


def test_plain_records_wait_one_boundary(got):
    assert at(got["plain"]) == {b: b + 1 for b in range(2, 8)}
    c = got["plain_census"]
    assert c["wait_hist"] == {"1": 6} and c["held_max"] == 1 and c["forced"] == 0 and c["error"] == ""
    # each record carries its own store row (made while b + 1 was next, labelled b)
    assert [p[2] for p in got["plain"]][1:] == [["store f%d" % b] for b in range(3, 8)]


def test_open_window_fill_holds_its_records(got):
    a = at(got["fill"])
    assert a[3] == 4                                  # below the call's label: not held
    assert all(a[b] == 9 for b in range(4, 9))        # 4..8 wait for the call's return (its row rides batch 9)
    assert a[9] == 10 and a[10] == 11
    rows4 = [p[2] for p in got["fill"] if p[0] == 4][0]
    assert "win_fill f4" in rows4
    c = got["fill_census"]
    assert c["wait_max"] == 5 and c["wait_call"]["kind"] == "win_fill" and c["wait_call"]["f"] == 4
    assert c["held_max"] == 5 and c["forced"] == 0 and c["late"] == 0 and c["lag_max"] == 5


def test_closed_call_behind_open_one_still_holds(got):
    a = at(got["queued"])
    assert a[4] == 5 and a[5] == 8 and a[6] == 8 and a[7] == 8
    assert got["queued_census"]["error"] == ""


def test_upper_bound_never_stalls(got):
    a = at(got["bound"])
    assert sorted(a) == list(range(2, 8))             # records keep flowing although the call never returns
    c = got["bound_census"]
    assert c["forced"] > 0 and c["held_max"] == 3 and c["error"] == ""


def test_late_row_after_forced_release_is_named(got):
    assert got["bound_late"][-1] == ["STOP", "row-late: row win_fill f2 after record b2 was pushed"]
    assert got["bound_late_census"]["late"] == 1


def test_late_plain_row_is_named(got):
    assert got["late"][-1] == ["STOP", "row-late: row store f4 after record b4 was pushed"]


def test_rule_reads_rows_static_queue(got):
    a = at(got["static"])
    assert a[2] == 3 and a[3] == 6 and a[4] == 6 and a[5] == 6


def test_fixed_hold_is_the_old_fifo(got):
    assert at(got["fixed2"]) == {2: 4, 3: 5, 4: 6, 5: 7}


def test_source_text():
    """the source uses the rule unless hold:K asks for a fixed FIFO; a row-late stop ends the runner's run"""
    assert "grp = RowHold.new(hold, hold_k <= 0)" in SRC
    assert "var q: Array = calls if calls != null else Rows.tq" in SRC
    assert 'const Rows = preload("res://engine/chain/rows.gd")' in SRC
    assert "return not _stopped and error == \"\"" in SRC
    for k in ("released", "release_wait_hist", "held_max", "wait_max", "wait_call", "forced_releases"):
        assert 'census["%s"]' % k in SRC
    seg = open(os.path.join(NATIVE, "poweron", "segments", "40-demo.gd")).read()
    assert "const QUEUE := 1\n" in seg
