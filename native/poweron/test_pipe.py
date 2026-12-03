"""port-049: the BoundaryPipe (poweron/pipe/boundary_pipe.gd) through its Godot test job: order and the end marker,
a producer error by name, clean shutdown of a blocked producer, and the transport negatives."""
import json
import os
import re
import subprocess

import pytest

NATIVE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GODOT = os.path.expanduser("~/.local/bin/godot")


def job(case):
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", "res://poweron/pipe/test_pipe_job.gd",
                        "--", case], capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert "SCRIPT ERROR" not in r.stdout + r.stderr
    m = re.search(r"^PIPE %s got=(.+?) marker=(.+?) early=(\S+) census=(.+?) note=(.*)$" % case, r.stdout, re.M)
    assert m, r.stdout + r.stderr
    return json.loads(m.group(1)), json.loads(m.group(2)), m.group(3) == "true", json.loads(m.group(4)), m.group(5)


@pytest.mark.skipif(not os.path.exists(GODOT), reason="godot missing")
def test_order_and_end():
    got, marker, early, census, _ = job("order")
    assert got == list(range(20)) and marker == {"end": 19, "reason": "synthetic end"} and not early
    assert census["pushed"] == census["popped"] == 20 and census["max_depth"] <= census["capacity"] == 2


@pytest.mark.skipif(not os.path.exists(GODOT), reason="godot missing")
def test_error_by_name():
    got, marker, _, census, _ = job("error")
    assert got == list(range(7)) and marker["error"] == "synthetic-producer"
    assert census["error"].startswith("synthetic-producer")


@pytest.mark.skipif(not os.path.exists(GODOT), reason="godot missing")
def test_shutdown_joins_blocked_producer():
    got, marker, early, _, _ = job("shutdown")
    assert got == [0, 1, 2] and marker == {} and early


@pytest.mark.skipif(not os.path.exists(GODOT), reason="godot missing")
@pytest.mark.parametrize("case,want", [("drop", [4, 6]), ("dup", [4, 5, 5, 6]), ("swap", [4, 6, 5, 7])])
def test_negatives(case, want):
    got, marker, _, _, note = job(case)
    i = got.index(4)
    assert got[i:i + len(want)] == want and note


# ---- port-052: the native source's setup refusals (synthetic inputs: no ROM, no tape of a session)
@pytest.mark.skipif(not os.path.exists(GODOT), reason="godot missing")
def test_native_source_setup_refusals(tmp_path):
    """NativeSource.setup refuses by name: no tape v3 loaded (no chain timing); scene tables missing from the gen
    root; a ROM whose md5 is not the one the scene-table importer's gate recorded (rom-hash-gate). hold 0 = HOLD."""
    import textwrap
    sys_path = os.path.join(NATIVE, "poweron")
    import sys
    sys.path.insert(0, sys_path)
    import tape as T
    doc = T.assemble("0" * 32, "f" * 32, 4, [2], [2], [], wait_frames=[3])
    doc["schema"] = T.SCHEMA_V3
    doc["timing"] = {"schema": "chain-timing/3", "modes": [{"f": 1, "nmi": [["setup", 1]]}],
                     "passes": [{"f": 2, "nmi": [[0, "poll", 1]]}]}
    doc["boot_timing"] = {"boot_f1": 1, "boot_nmi": [], "boot_seed": [0, 0], "boot_waits": 0}
    assert T.audit_doc(doc) == []
    tp = tmp_path / "tape.json"
    tp.write_bytes(T.dump(doc))
    gen = tmp_path / "gen"
    sdir = gen / "43-scene" / "scene_tables"
    sdir.mkdir(parents=True)
    (sdir / "scene_import.json").write_text(json.dumps({"rom": {"md5": "0" * 32, "revision": "G"}, "zones": {}}))
    rom = tmp_path / "not-a-rom.bin"
    rom.write_bytes(b"x" * 64)
    run = tmp_path / "run"
    run.mkdir()
    probe = tmp_path / "probe.gd"
    probe.write_text(textwrap.dedent('''
        extends SceneTree
        const NS = preload("res://poweron/pipe/native_source.gd")
        const Tape = preload("res://poweron/tape.gd")
        const Audit = preload("res://poweron/audit.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var out: Array = []
            out.append("notape=" + NS.new().setup(a[1], a[2], a[3], 0))
            Tape.load_file(a[0])
            out.append("nogen=" + NS.new().setup(a[1] + "/missing", a[2], a[3], 0))
            Audit.reset()
            out.append("gate=" + NS.new().setup(a[1], a[2], a[3], 0))
            out.append("opened=" + JSON.stringify(Audit.opened.map(func(e): return e["path"].get_file())))
            print("NSPROBE " + JSON.stringify(out))
            quit(0)
    '''))
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(probe), "--", str(tp), str(gen), str(rom),
                        str(run)], capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert "SCRIPT ERROR" not in r.stdout + r.stderr
    m = re.search(r"^NSPROBE (.+)$", r.stdout, re.M)
    assert m, r.stdout + r.stderr
    got = dict(x.split("=", 1) for x in json.loads(m.group(1)))
    assert got["notape"].startswith("native-source: no chain timing")
    assert got["nogen"].startswith("native-source: scene tables missing")
    assert got["gate"].startswith("rom-hash-gate: ") and "0" * 32 in got["gate"]
    assert json.loads(got["opened"]) == ["scene_import.json", "not-a-rom.bin"]


# ---- port-054: the row regroup (RowHold): rows onto the records of their own label f through the FIFO
def _regroup_job():
    import textwrap
    return textwrap.dedent('''
        extends SceneTree
        const NS = preload("res://poweron/pipe/native_source.gd")
        func _row(f: int, kind: String) -> Dictionary:
            return {"f": f, "kind": kind, "pc": "80:1234", "reg": "a", "op": "sta", "a": 1, "x": 0, "y": 0,
                    "mf": 1, "xf": 1}
        func _feed(g, lo: int, hi: int, extra: Dictionary) -> Array:
            var pushed: Array = []
            for b in range(lo, hi + 1):
                var ev: Array = []
                for r in extra.get(b, []):
                    ev.append(r)
                ev.append(_row(b - 1, "store"))
                if g.rows(b, ev) != "":
                    return [["STOP", g.error]]
                for item in g.record(b, PackedByteArray()):
                    pushed.append([item[0], (item[2] as Array).map(func(r): return "%s f%d" % [r["kind"], r["f"]])])
            return pushed
        func _finish(g, pushed: Array) -> Array:
            for item in g.flush():
                pushed.append([item[0], (item[2] as Array).map(func(r): return "%s f%d" % [r["kind"], r["f"]])])
            return pushed
        func _init() -> void:
            var out: Dictionary = {}
            # hold 16: a lag-5 glyph row delivered at b9 reaches its own record b4; every record exactly once, in order
            var g = NS.RowHold.new(16)
            var pushed := _feed(g, 2, 12, {9: [_row(4, "glyph")]})
            out["hold16"] = _finish(g, pushed)
            out["hold16_stats"] = {"lag_max": g.lag_max, "lag5": int(g.lag_hist.get(5, 0)), "late": g.rows_late,
                                   "error": g.error, "attached": g.attached, "first_b": g.first_b}
            # the clamp: a row labelled before the first record goes with the first record, row fields untouched
            var c = NS.RowHold.new(16)
            var clamp_row := _row(1, "win_fill")
            assert(c.rows(2, [clamp_row]) == "")
            var cpushed := _feed(c, 2, 3, {})
            out["clamp"] = _finish(c, cpushed)
            # hold 4: the same lag-5 row (f2 delivered at b7) is a named stop, never a silent clamp
            var k = NS.RowHold.new(4)
            out["hold4"] = _feed(k, 2, 7, {7: [_row(2, "glyph")]})
            out["hold4_stats"] = {"late": k.rows_late, "error": k.error}
            # hold 1: the transport depth of the S157 shape - normal rows flow, the first lag-2 row stops by name
            var h = NS.RowHold.new(1)
            var hpushed := _feed(h, 2, 10, {10: [_row(8, "glyph")]})
            out["hold1"] = hpushed
            out["hold1_stats"] = {"late": h.rows_late, "error": h.error}
            print("RGROUP " + JSON.stringify(out))
            quit(0)
    ''')


@pytest.mark.skipif(not os.path.exists(GODOT), reason="godot missing")
def test_native_source_row_regroup(tmp_path):
    """RowHold: rows reach the records of their own label f (lag <= hold), a row labelled before the first record
    goes with it, and a row whose record was already pushed stops by name (row-late), at any hold"""
    probe = tmp_path / "rgroup.gd"
    probe.write_text(_regroup_job())
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(probe)],
                       capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert "SCRIPT ERROR" not in r.stdout + r.stderr
    m = re.search(r"^RGROUP (.+)$", r.stdout, re.M)
    assert m, r.stdout + r.stderr
    got = json.loads(m.group(1))
    # hold 16: records b2..b12 in order, then the flush; the glyph row f4 (delivered at b9) rides record b4
    h16 = got["hold16"]
    assert [row[0] for row in h16] == list(range(2, 13))
    r4 = dict(h16)[4]
    assert r4 == ["store f4", "glyph f4"]
    st = got["hold16_stats"]
    assert st["lag_max"] == 5 and st["lag5"] == 1 and st["late"] == 0 and st["error"] == ""
    assert st["attached"] == 12 and st["first_b"] == 2
    # the clamp: the rows labelled f1 (the pre-first-record win_fill row and batch b2's own store row)
    # ride the first record b2 with their own f untouched; record b3 carries nothing (no row is labelled f3)
    assert dict(got["clamp"])[2] == ["win_fill f1", "store f1", "store f2"]
    assert dict(got["clamp"])[3] == []
    # hold 4: the lag-5 row stops by name
    assert got["hold4"] == [["STOP", "row-late: row glyph f2 after record b2 was pushed"]]
    assert got["hold4_stats"] == {"late": 1, "error": "row-late: row glyph f2 after record b2 was pushed"}
    # hold 1: the first lag-2 row stops by name (the S157-shaped transport depth)
    assert got["hold1"] == [["STOP", "row-late: row glyph f8 after record b8 was pushed"]]
    assert got["hold1_stats"] == {"late": 1, "error": "row-late: row glyph f8 after record b8 was pushed"}


@pytest.mark.skipif(not os.path.exists(GODOT), reason="godot missing")
def test_pipe_refuses_hold_as_a_transport_negative(tmp_path):
    """the pipe's transport negatives do not take hold:K (the segment routes it to the native source)"""
    import textwrap
    probe = tmp_path / "holdneg.gd"
    probe.write_text(textwrap.dedent('''
        extends SceneTree
        const Pipe = preload("res://poweron/pipe/boundary_pipe.gd")
        func _init() -> void:
            print("HOLDNEG " + Pipe.new().set_negative("hold:4"))
            quit(0)
    '''))
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(probe)],
                       capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert "SCRIPT ERROR" not in r.stdout + r.stderr
    m = re.search(r"^HOLDNEG (.+)$", r.stdout, re.M)
    assert m, r.stdout + r.stderr
    assert m.group(1).startswith("pipe-neg: 'hold:4' is not drop:B")
    assert "native source's hold" in m.group(1)
