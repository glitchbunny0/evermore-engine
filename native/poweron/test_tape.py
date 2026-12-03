"""test_tape.py — the input tape (port-016): schema audit, assembly from a capture, the measure's tape step and the
GDScript reader. Synthetic data only: no ROM byte, no oracle, no cartridge-derived value.

  ~/.local/bin/pytest native/poweron/test_tape.py --basetemp=/tmp/port016-tape
"""
import copy
import json
import os
import shutil
import subprocess
import sys
import tempfile
import textwrap

import pytest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import tape as T  # noqa: E402
import measure as M  # noqa: E402

NATIVE = os.path.dirname(HERE)
GODOT = os.path.expanduser("~/.local/bin/godot")
ROM_MD5 = "0" * 31 + "1"
ORA_MD5 = "f" * 32


def synthetic(frames=40):
    vm = [3, 5, 6, 20, 21]
    obj = [3, 5, 7, 20]
    draws = [(T.FLICKER_SITE, 0x1234), (T.BOLT_SITE, 0xFFFF), (T.FLICKER_SITE, 0), (T.FLICKER_SITE, 7)]
    return T.assemble(ROM_MD5, ORA_MD5, frames, vm, obj, draws)


# ------------------------------------------------------------------ the audit
def test_clean_tape_passes_the_audit():
    doc = synthetic()
    assert T.audit_doc(doc) == []
    st = T.stats(doc)
    assert (st["vm_passes"], st["obj_passes"], st["draws"]) == (5, 4, 4)
    assert st["vm_without_obj"] == 2 and st["obj_without_vm"] == 1      # the schedule keeps skipped frames


@pytest.mark.parametrize("field,value", [
    ("camera", [[0, 0]]), ("wram", [[0x2401, 0]]), ("handles", [0x3DE5]), ("seed", [1, 2, 3, 4]),
    ("palette", [0]), ("tiles", [0]), ("vram", "00"), ("sprites", []), ("pixels", []), ("results", [1]),
    ("spawn", [[1, 2]]), ("lookup", {"8CF057": 1})])
def test_a_forbidden_field_is_refused(field, value):
    doc = synthetic()
    doc[field] = value
    ref = T.audit_doc(doc)
    assert ref and ref[0]["field"] == field and "forbidden field" in ref[0]["rule"]


def test_missing_and_malformed_fields_are_refused():
    doc = synthetic()
    del doc["joypad"]
    assert any(r["field"] == "joypad" for r in T.audit_doc(doc))
    for mutate, field in (
            (lambda d: d.__setitem__("schema", "poweron-tape/9"), "schema"),
            (lambda d: d.__setitem__("rom_md5", "xyz"), "rom_md5"),
            (lambda d: d.__setitem__("frames", 0), "frames"),
            (lambda d: d["schedule"].append([0, 0]), "schedule"),
            (lambda d: d["schedule"].__setitem__(2, [2, 0]), "schedule[2]"),
            (lambda d: d["schedule"].__setitem__(2, [1]), "schedule[2]"),
            (lambda d: d["draws"].append([0x123456, 1]), "draws[4]"),             # not an authorized site
            (lambda d: d["draws"].append([T.FLICKER_SITE, 0x10000]), "draws[4]"),  # not 16 bit
            (lambda d: d["draws"].append([T.FLICKER_SITE, 1, 2]), "draws[4]"),     # a third column
            (lambda d: d["joypad"].append([0, 1]), "joypad[0]"),
            (lambda d: d["joypad"].extend([[9, 1], [3, 1]]), "joypad[1]")):
        d = copy.deepcopy(synthetic())
        mutate(d)
        ref = T.audit_doc(d)
        assert ref and ref[0]["field"] == field, (field, ref)


def test_non_object_and_bool_values_are_refused():
    assert T.audit_doc([1, 2])[0]["field"] == "<root>"
    d = synthetic()
    d["schedule"][0] = [True, False]       # json booleans are not integers
    assert T.audit_doc(d)[0]["field"] == "schedule[0]"


def test_two_vm_entries_in_one_frame_are_refused():
    with pytest.raises(T.Refusal):
        T.assemble(ROM_MD5, ORA_MD5, 10, [4, 4], [], [])


# ------------------------------------------------------------------ assembly from a capture (title_vm_check records)
def capture_dir(tmp_path, rows):
    d = tmp_path / "cap"
    d.mkdir()
    with open(d / "events.jsonl", "w") as fh:
        fh.write(json.dumps({"log": "title-vm-events/1"}) + "\n")
        for r in rows:
            fh.write(json.dumps(r) + "\n")
    return str(d / "events.jsonl")


def test_from_events_takes_schedule_and_draws_only(tmp_path):
    state = [0x0001, 0x0002, 0x0003, 0x0004]
    rows = [{"k": "SCHED", "f": 5, "a": 1}, {"k": "RUN", "f": 5}, {"k": "RUN", "f": 6},
            {"k": "VM", "f": 5, "t": 1, "pc": 2, "op": 3},                    # ignored: not tape material
            {"k": "RNG", "f": 5, "site": T.FLICKER_SITE, "state": state, "carry": 1},
            {"k": "RNG", "f": 5, "site": 0x808080, "state": state, "carry": 0},   # not an authorized site: dropped
            {"k": "OBJ_NEW", "f": 6, "x": 0x3DE5},                                 # a handle: never on the tape
            {"k": "SCHED", "f": 99, "a": 1}]                                       # past the tape
    doc = T.from_events(capture_dir(tmp_path, rows), 50, ROM_MD5, ORA_MD5)
    assert T.audit_doc(doc) == []
    assert doc["schedule"][4] == [1, 1] and doc["schedule"][5] == [0, 1]
    assert sum(r[0] for r in doc["schedule"]) == 1
    assert doc["draws"] == [[T.FLICKER_SITE, T.rng_step(state, 1)[0]]]
    assert set(doc) == set(T.TOP_KEYS)


def test_rng_step_is_a_pure_function_of_state_and_carry():
    s = [0x1234, 0x5678, 0x9ABC, 0xDEF0]
    assert T.rng_step(s, 0) == T.rng_step(list(s), 0)
    assert T.rng_step(s, 1) != T.rng_step(s, 0)
    assert all(0 <= w <= 0xFFFF for w in T.rng_step(s, 1))
    assert s == [0x1234, 0x5678, 0x9ABC, 0xDEF0]          # the input is not modified


# ------------------------------------------------------------------ the CLI audit
def write(path, doc):
    with open(path, "wb") as fh:
        fh.write(T.dump(doc))
    return str(path)


def test_cli_audit_exit_codes(tmp_path):
    clean = write(tmp_path / "clean.json", synthetic())
    bad = synthetic()
    bad["camera"] = [[1, 2]]
    dirty = write(tmp_path / "dirty.json", bad)
    cmd = [sys.executable, os.path.join(HERE, "tape.py"), "audit"]
    r0 = subprocess.run(cmd + [clean], capture_output=True, text=True)
    r4 = subprocess.run(cmd + [dirty], capture_output=True, text=True)
    assert r0.returncode == 0 and "tape clean" in r0.stdout
    assert r4.returncode == 4 and "REFUSED camera: forbidden field" in r4.stdout
    junk = tmp_path / "junk.json"
    junk.write_text("not json")
    assert subprocess.run(cmd + [str(junk)], capture_output=True, text=True).returncode == 4


def test_record_with_a_changed_rom_refuses_before_any_output(tmp_path):
    rom = tmp_path / "x.sfc"
    rom.write_bytes(b"\x00" * 4096)
    pin = tmp_path / "pin"
    (pin / "tools").mkdir(parents=True)
    out = tmp_path / "out" / "tape.json"
    r = subprocess.run([sys.executable, os.path.join(HERE, "tape.py"), "record", "--rom", str(rom),
                        "--re-pin", str(pin), "--out", str(out)], capture_output=True, text=True)
    assert r.returncode == 2 and "REFUSED" in r.stderr
    assert not out.exists() and not out.parent.exists()


# ------------------------------------------------------------------ the measure's tape step
class Args:
    def __init__(self, tape, re_pin=None):
        self.tape, self.re_pin = tape, re_pin


def store_with(tmp_path, doc, name=T.STORE_TAPE_V2):
    store = tmp_path / "store"
    store.mkdir(exist_ok=True)
    (store / name).write_bytes(T.dump(doc))
    return str(store)


def test_measure_tape_step_accepts_a_clean_store_tape(tmp_path):
    store = store_with(tmp_path, synthetic())
    raw, path, detail = M.tape_step(Args("auto"), store, {"rom_md5": ROM_MD5}, 40, {})
    assert path == os.path.join(store, T.STORE_TAPE_V2) and detail["audit"] == "clean"
    assert detail["md5"] == M.md5_bytes(raw) and detail["stats"]["vm_passes"] == 5


def test_measure_tape_step_refuses_forbidden_fields_before_anything_runs(tmp_path):
    doc = synthetic()
    doc["camera"] = [[0, 0]]
    store = store_with(tmp_path, doc)
    with pytest.raises(M.TapeRefusal) as e:
        M.tape_step(Args("auto"), store, {"rom_md5": ROM_MD5}, 40, {})
    assert "camera" in str(e.value) and "forbidden field" in str(e.value)


def test_measure_tape_step_refuses_another_rom_and_a_short_tape(tmp_path):
    store = store_with(tmp_path, synthetic(40))
    with pytest.raises(M.TapeRefusal, match="reference ROM"):
        M.tape_step(Args("auto"), store, {"rom_md5": "a" * 32}, 40, {})
    with pytest.raises(M.TapeRefusal, match="horizon never shrinks"):
        M.tape_step(Args("auto"), store, {"rom_md5": ROM_MD5}, 41, {})


def test_measure_cli_refuses_a_forbidden_field_tape_with_value_zero_exit_four(tmp_path):
    """the whole CLI path: a store, a tape with a camera field, `--tape FILE` -> one JSON line, value 0, exit 4"""
    store = tmp_path / "store"
    (store / "img").mkdir(parents=True)
    (store / "rows.jsonl").write_text("".join(json.dumps({"f": f, "md5": "0" * 32}) + "\n" for f in range(1, 41)))
    (store / "meta.json").write_text(json.dumps({"rom_md5": ROM_MD5, "oracle_md5": ORA_MD5}))
    doc = synthetic()
    doc["camera"] = [[0, 0]]
    tp = write(tmp_path / "t.json", doc)
    # the store lies inside a pytest tmp dir, which may sit in a git work tree: the measure refuses that by
    # name (exit 2) before the tape audit; only assert the tape path when the store placement is accepted
    r = subprocess.run([sys.executable, os.path.join(HERE, "measure.py"), "--json", "--store", str(store),
                        "--frames", "40", "--tape", tp], capture_output=True, text=True)
    out = json.loads(r.stdout.strip().splitlines()[-1])
    assert out["value"] == 0
    if r.returncode == 4:
        assert "forbidden field" in out["detail"]["refused"]["tape"]
    else:
        assert r.returncode == 2 and out["detail"]["store_refused"]


# ------------------------------------------------------------------ the GDScript reader (headless Godot)
@pytest.mark.skipif(not os.path.isfile(GODOT), reason="godot not installed")
def test_gdscript_reader_audits_consumes_and_reports(tmp_path):
    clean = write(tmp_path / "clean.json", synthetic())
    dirty_doc = synthetic()
    dirty_doc["camera"] = [[0, 0]]
    dirty = write(tmp_path / "dirty.json", dirty_doc)
    script = tmp_path / "probe.gd"
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            lines.append("dirty_loaded=%s refusals=%s" % [Tape.load_file(a[1]), JSON.stringify(Tape.refusals)])
            lines.append("clean_loaded=%s" % Tape.load_file(a[0]))
            var vm: Array = []
            for f in range(1, 41):
                if Tape.vm_pass(f):
                    vm.append(f)
            lines.append("vm_frames=%s" % JSON.stringify(vm))
            lines.append("obj3=%s obj4=%s" % [Tape.obj_pass(3), Tape.obj_pass(4)])
            var d: Array = []
            for i in range(4):
                d.append(Tape.draw(Tape.FLICKER_SITE))
            lines.append("flicker=%s bolt=%s" % [JSON.stringify(d), Tape.draw(Tape.BOLT_SITE)])
            lines.append("bolt_again=%s" % Tape.draw(Tape.BOLT_SITE))
            lines.append("late=%s" % Tape.vm_pass(41))
            var rep := Tape.report(40)
            lines.append("report=%s" % JSON.stringify([rep["vm_pass_rows"], rep["vm_pass_rows_taken"], rep["draws_total"],
                    rep["draws_unused"], rep["draws_exhausted_requests"], rep["vm_frames_past_tape"]]))
            var f := FileAccess.open(a[2], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / "res.txt"
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(script), "--", clean, dirty, str(res)],
                       capture_output=True, text=True, timeout=120)
    assert res.exists(), r.stderr[-400:]
    got = dict(l.split("=", 1) for l in res.read_text().splitlines())
    assert got["dirty_loaded"].startswith("false") and "forbidden field" in got["dirty_loaded"]
    assert got["clean_loaded"] == "true"
    assert json.loads(got["vm_frames"]) == [3, 5, 6, 20, 21]
    assert got["obj3"] == "true obj4=false"
    assert got["flicker"].startswith("[4660,0,7,-1] bolt=65535")        # the 4th flicker request is past the end
    assert got["bolt_again"] == "-1"
    assert got["late"] == "false"
    assert json.loads(got["report"]) == [5, 5, 4, 0, 2, 1]


# ------------------------------------------------------------------ port-026: poweron-tape/2 (the NMI-wait column)
def synthetic_v2(frames=40, wait=(4, 5, 6, 7, 29, 30)):
    vm = [3, 5, 6, 20, 21]
    obj = [3, 5, 7, 20]
    draws = [(T.FLICKER_SITE, 0x1234), (T.BOLT_SITE, 0xFFFF)]
    return T.assemble(ROM_MD5, ORA_MD5, frames, vm, obj, draws, wait_frames=list(wait) + [29])


def test_v2_tape_carries_the_wait_column_and_passes_the_audit():
    doc = synthetic_v2()
    assert doc["schema"] == T.SCHEMA_V2 == T.SCHEMA and T.audit_doc(doc) == []
    assert [f + 1 for f, r in enumerate(doc["schedule"]) if r[2]] == [4, 5, 6, 7, 29, 30]   # a repeat is one flag
    assert T.stats(doc)["wait_frames"] == 6


def test_v1_tape_is_still_read_and_v1_v2_rows_do_not_mix():
    v1 = synthetic()
    assert v1["schema"] == T.SCHEMA_V1 and T.audit_doc(v1) == []
    d = copy.deepcopy(v1)
    d["schema"] = T.SCHEMA_V2                       # a v2 tape with two-column rows
    assert T.audit_doc(d)[0]["field"] == "schedule[0]"
    d = synthetic_v2()
    d["schedule"][3] = [0, 0, 2]                    # a wait flag is 0/1
    assert T.audit_doc(d)[0]["field"] == "schedule[3]"
    d = synthetic_v2()
    d["waits"] = [29]                               # the closed schema still refuses any other field
    assert T.audit_doc(d)[0]["field"] == "waits"


# ------------------------------------------------------------------ port-052: tape v3's timing fields in the reader
@pytest.mark.skipif(not os.path.isfile(GODOT), reason="godot not installed")
def test_gdscript_reader_keeps_the_v3_timing_fields(tmp_path):
    """tape.gd keeps tape v3's timing and boot_timing objects (40-demo's native source reads them); a v2 tape
    leaves both empty"""
    v3 = copy.deepcopy(synthetic_v2())
    v3["schema"] = T.SCHEMA_V3
    v3["timing"] = {"schema": "chain-timing/3", "modes": [{"f": 1, "nmi": [["setup", 1]]}],
                    "passes": [{"f": 3, "nmi": [[0, "poll", 2], [1, "run", [0, 1, 0, 0, 0]]]}]}
    v3["boot_timing"] = {"boot_f1": 9, "boot_nmi": [[1, 2]], "boot_seed": [3, 4], "boot_waits": 5}
    assert T.audit_doc(v3) == []
    p3 = write(tmp_path / "v3.json", v3)
    p2 = write(tmp_path / "v2.json", synthetic_v2())
    script = tmp_path / "probe3.gd"
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            lines.append("v3_loaded=%s" % Tape.load_file(a[0]))
            lines.append("v3_timing=%s" % JSON.stringify([Tape.timing.get("schema"), (Tape.timing["passes"] as Array).size(),
                    int(Tape.boot_timing["boot_f1"]), int(Tape.boot_timing["boot_waits"])]))
            lines.append("v2_loaded=%s" % Tape.load_file(a[1]))
            lines.append("v2_timing=%s" % JSON.stringify([Tape.timing.size(), Tape.boot_timing.size()]))
            var f := FileAccess.open(a[2], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / "res3.txt"
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(script), "--", p3, p2, str(res)],
                       capture_output=True, text=True, timeout=120)
    assert res.exists(), r.stderr[-400:]
    got = dict(l.split("=", 1) for l in res.read_text().splitlines())
    assert got["v3_loaded"] == "true" and json.loads(got["v3_timing"]) == ["chain-timing/3", 1, 9, 5]
    assert got["v2_loaded"] == "true" and json.loads(got["v2_timing"]) == [0, 0]


# ------------------------------------------------------------------ port-096: the joypad column and nmi_frames
def synthetic_v3_pad(joypad, nmi_frames):
    d = copy.deepcopy(synthetic_v2())
    d["schema"] = T.SCHEMA_V3
    d["timing"] = {"schema": "chain-timing/3", "modes": [{"f": 1, "nmi": [["setup", 1]]}],
                   "passes": [{"f": 3, "nmi": [[0, "poll", 2]]}]}
    d["boot_timing"] = {"boot_f1": 9, "boot_nmi": [[1, 2]], "boot_seed": [3, 4], "boot_waits": 5}
    d["joypad"] = joypad
    if nmi_frames is not None:
        d["nmi_frames"] = nmi_frames
    return d


# NMIs 1..3 in frames 4..6, no NMI in frames 7 and 8, NMIs 4.. from frame 9
NF = [[1, 4], [4, 9]]


def test_nmi_frames_maps_the_nmi_order_to_frames():
    assert [T.frame_of_nmi(NF, n) for n in (1, 2, 3, 4, 5, 30)] == [4, 5, 6, 9, 10, 35]
    assert [T.nmi_of_frame(NF, f) for f in (3, 4, 6, 7, 8, 9, 35)] == [None, 1, 3, None, None, 4, 30]
    assert T.frame_of_nmi(NF, 0) is None


def test_joypad_rows_need_nmi_frames_and_an_nmi_in_their_frame():
    assert T.audit_doc(synthetic_v3_pad([], None)) == []                  # no rows: the column may be absent
    assert T.audit_doc(synthetic_v3_pad([[5, 0x1000], [9, 0x0010]], NF)) == []
    assert T.stats(synthetic_v3_pad([[5, 0x1000]], NF))["nmi_frames_rows"] == 2
    r = T.audit_doc(synthetic_v3_pad([[5, 0x1000]], None))
    assert r and r[0]["field"] == "nmi_frames" and "joypad rows need" in r[0]["rule"]
    r = T.audit_doc(synthetic_v3_pad([[5, 0x1000], [7, 0x1000]], NF))     # frame 7 ran no NMI
    assert r and r[0]["field"] == "joypad[1]" and "no NMI ran in frame 7" in r[0]["rule"]
    for bad_rows in ([], [[2, 4]], [[1, 4], [3, 6]], [[1, 4], [4, 7]], [[1, 4], [1, 9]], [[1, 0]], [[1, 41]],
                     [[1, 4.5]], "x"):
        r = T.audit_doc(synthetic_v3_pad([], bad_rows))
        assert r and r[0]["field"] == "nmi_frames", bad_rows
    d = synthetic_v2()
    d["nmi_frames"] = NF                                                  # v3 only
    assert T.audit_doc(d)[0]["field"] == "nmi_frames"


@pytest.mark.skipif(not os.path.isfile(GODOT), reason="godot not installed")
def test_gdscript_reader_keeps_and_audits_nmi_frames(tmp_path):
    """tape.gd reads the nmi_frames column (nmi_frame_rows) and refuses what tape.py's audit refuses"""
    good = write(tmp_path / "good.json", synthetic_v3_pad([[5, 0x1000], [9, 0x0010]], NF))
    nocol = write(tmp_path / "nocol.json", synthetic_v3_pad([[5, 0x1000]], None))
    gap = write(tmp_path / "gap.json", synthetic_v3_pad([[7, 0x1000]], NF))
    rise = write(tmp_path / "rise.json", synthetic_v3_pad([], [[1, 4], [4, 7]]))
    script = tmp_path / "probe4.gd"
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            lines.append("good=%s %s %s" % [Tape.load_file(a[0]), JSON.stringify(Tape.nmi_frame_rows()),
                    JSON.stringify(Tape.joypad_rows())])
            var of: Array = []
            for fr in [3, 4, 6, 7, 8, 9, 35]:
                of.append(Tape.nmi_of_frame(Tape.nmi_frame_rows(), fr))
            lines.append("of=%s" % JSON.stringify(of))
            for k in [1, 2, 3]:
                var ok := Tape.load_file(a[k])
                lines.append("bad%d=%s %s" % [k, ok, JSON.stringify(Tape.refusals)])
            var f := FileAccess.open(a[4], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / "res4.txt"
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(script), "--", good, nocol, gap, rise,
                        str(res)], capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert res.exists(), r.stderr[-400:]
    got = dict(l.split("=", 1) for l in res.read_text().splitlines())
    assert got["good"] == "true [[1,4],[4,9]] [[5,4096],[9,16]]"
    assert json.loads(got["of"]) == [-1, 1, 3, -1, -1, 4, 30]
    assert got["bad1"].startswith("false") and "joypad rows need the nmi_frames column" in got["bad1"]
    assert got["bad2"].startswith("false") and "no NMI ran in frame 7" in got["bad2"]
    assert got["bad3"].startswith("false") and "nmi_frames[1]" in got["bad3"]


# ------------------------------------------------------------------ port-108: the frame cap (room sessions run past 20000)
def long_synthetic(frames):
    if frames <= T.MAX_FRAMES:
        return T.assemble(ROM_MD5, ORA_MD5, frames, [3, frames - 1], [3, frames], [(T.FLICKER_SITE, 9)])
    doc = long_synthetic(T.MAX_FRAMES)        # assemble refuses past the cap itself: grow a capped tape by hand
    doc["schedule"] += [list(doc["schedule"][-1]) for _ in range(frames - T.MAX_FRAMES)]
    doc["frames"] = frames
    return doc


def test_a_tape_past_20000_frames_passes_and_one_past_the_cap_is_refused():
    assert T.MAX_FRAMES == 200000         # port-167: the forest fight, the calm after and the walk east
    for n in (20001, 21000, 30000, T.MAX_FRAMES):
        assert T.audit_doc(long_synthetic(n)) == [], n
    with pytest.raises(T.Refusal):
        T.assemble(ROM_MD5, ORA_MD5, T.MAX_FRAMES + 1, [3], [3], [])
    ref = T.audit_doc(long_synthetic(T.MAX_FRAMES + 1))
    assert ref and ref[0]["field"] == "frames" and "1..%d" % T.MAX_FRAMES in ref[0]["rule"]


def test_gdscript_reader_takes_a_long_tape_and_refuses_one_past_the_cap(tmp_path):
    ok = write(tmp_path / "long.json", long_synthetic(21000))
    cap = write(tmp_path / "cap.json", long_synthetic(T.MAX_FRAMES))
    over = write(tmp_path / "over.json", long_synthetic(T.MAX_FRAMES + 1))
    script = tmp_path / "probe.gd"
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            lines.append("max=%d" % Tape.MAX_FRAMES)
            lines.append("long=%s" % Tape.load_file(a[0]))
            lines.append("long_vm=%s" % Tape.vm_pass(20999))
            lines.append("cap=%s" % Tape.load_file(a[1]))
            lines.append("over=%s refusals=%s" % [Tape.load_file(a[2]), JSON.stringify(Tape.refusals)])
            var f := FileAccess.open(a[3], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / "res.txt"
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(script), "--", ok, cap, over, str(res)],
                       capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert res.exists(), r.stderr[-400:]
    got = dict(l.split("=", 1) for l in res.read_text().splitlines())
    assert got["max"] == str(T.MAX_FRAMES)
    assert got["long"] == "true" and got["long_vm"] == "true" and got["cap"] == "true"
    assert got["over"].startswith("false") and "1..%d" % T.MAX_FRAMES in got["over"]


def test_byte_ceiling_is_inclusive_in_both_readers(tmp_path):
    assert T.MAX_BYTES == 16 << 20
    raw = T.dump(long_synthetic(T.MAX_FRAMES))
    cap = tmp_path / "byte-cap.json"
    cap.write_bytes(raw + b" " * (T.MAX_BYTES - len(raw)))
    over = tmp_path / "byte-over.json"
    over.write_bytes(cap.read_bytes() + b" ")
    assert T.load_file(cap)["frames"] == T.MAX_FRAMES
    with pytest.raises(T.Refusal, match="bytes \\(cap"):
        T.load_file(over)
    script = tmp_path / "byte-probe.gd"
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            lines.append("max=%d" % Tape.MAX_BYTES)
            lines.append("cap=%s" % Tape.load_file(a[0]))
            lines.append("over=%s refusals=%s" % [Tape.load_file(a[1]), JSON.stringify(Tape.refusals)])
            var f := FileAccess.open(a[2], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / "byte-res.txt"
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(script), "--",
                        str(cap), str(over), str(res)], capture_output=True, text=True, timeout=120,
                       stdin=subprocess.DEVNULL)
    assert res.exists(), r.stderr[-400:]
    got = dict(l.split("=", 1) for l in res.read_text().splitlines())
    assert got["max"] == str(T.MAX_BYTES)
    assert got["cap"] == "true"
    assert got["over"].startswith("false") and "exceeds %d bytes" % T.MAX_BYTES in got["over"]


# ------------------------------------------------------------------ port-108: the object pass NMI positions
def test_obj_nmi_draws_column_is_optional_v3_and_shaped():
    d = synthetic_v3_pad([], None)
    d["obj_nmi_draws"] = [[3, 0, [0]], [5, 3, [1, 2]]]
    assert T.audit_doc(d) == []
    for bad_rows in ([], [[3, 0, []]], [[3, 0, [-1]]], [[0, 0, [0]]], [[41, 0, [0]]], [[3, -1, [0]]],
                     [[5, 0, [0]], [3, 0, [0]]], [[3, 0, [0]], [3, 1, [0]]], [[3, 0, 0]], [[3, 0, [0.5]]], "x"):
        d["obj_nmi_draws"] = bad_rows
        r = T.audit_doc(d)
        assert r and r[0]["field"] == "obj_nmi_draws", bad_rows
    d = synthetic_v2()
    d["obj_nmi_draws"] = [[3, 0, [0]]]                                    # v3 only
    assert T.audit_doc(d)[0]["field"] == "obj_nmi_draws"


@pytest.mark.skipif(not os.path.isfile(GODOT), reason="godot not installed")
def test_gdscript_reader_keeps_and_audits_obj_nmi_draws(tmp_path):
    """tape.gd reads the obj_nmi_draws column (obj_nmi_draw_rows) and refuses what tape.py's audit refuses"""
    d = synthetic_v3_pad([], None)
    d["obj_nmi_draws"] = [[3, 0, [0]], [5, 3, [1, 2]]]
    good = write(tmp_path / "good.json", d)
    d2 = dict(d)
    d2["obj_nmi_draws"] = [[5, 3, [1]], [3, 0, [0]]]
    fall = write(tmp_path / "fall.json", d2)
    d3 = dict(d)
    d3["obj_nmi_draws"] = [[3, 0, [-1]]]
    neg = write(tmp_path / "neg.json", d3)
    script = tmp_path / "probe5.gd"
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            lines.append("good=%s %s" % [Tape.load_file(a[0]), JSON.stringify(Tape.obj_nmi_draw_rows())])
            for k in [1, 2]:
                var ok := Tape.load_file(a[k])
                lines.append("bad%d=%s %s" % [k, ok, JSON.stringify(Tape.refusals)])
            var f := FileAccess.open(a[3], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / "res5.txt"
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(script), "--", good, fall, neg,
                        str(res)], capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert res.exists(), r.stderr[-400:]
    got = dict(l.split("=", 1) for l in res.read_text().splitlines())
    assert got["good"] == "true [[3,0,[0]],[5,3,[1,2]]]"
    assert got["bad1"].startswith("false") and "rows rise in f" in got["bad1"]
    assert got["bad2"].startswith("false") and "obj_nmi_draws[0]" in got["bad2"]


def test_call_nmi_stores_column_is_optional_v3_and_shaped():
    """port-108: the stepped calls' NMI positions (call_nmi_stores) follow the obj_nmi_draws shape rule"""
    d = synthetic_v3_pad([], None)
    d["call_nmi_stores"] = [[3, 15, [0]], [5, 15, [96, 400]]]
    assert T.audit_doc(d) == []
    d["obj_nmi_draws"] = [[3, 0, [0]]]
    assert T.audit_doc(d) == []
    for bad_rows in ([], [[3, 0, []]], [[3, 0, [-1]]], [[0, 0, [0]]], [[41, 0, [0]]], [[3, -1, [0]]],
                     [[5, 0, [0]], [3, 0, [0]]], [[3, 0, 0]], "x"):
        d["call_nmi_stores"] = bad_rows
        r = T.audit_doc(d)
        assert r and r[0]["field"] == "call_nmi_stores", bad_rows
    d = synthetic_v2()
    d["call_nmi_stores"] = [[3, 0, [0]]]                                  # v3 only
    assert T.audit_doc(d)[0]["field"] == "call_nmi_stores"


@pytest.mark.skipif(not os.path.isfile(GODOT), reason="godot not installed")
def test_gdscript_reader_keeps_and_audits_call_nmi_stores(tmp_path):
    """tape.gd reads the call_nmi_stores column (call_nmi_store_rows) and refuses what tape.py's audit refuses"""
    d = synthetic_v3_pad([], None)
    d["call_nmi_stores"] = [[3, 15, [0]], [5, 15, [96, 400]]]
    good = write(tmp_path / "good.json", d)
    d2 = dict(d)
    d2["call_nmi_stores"] = [[5, 15, [1]], [3, 15, [0]]]
    fall = write(tmp_path / "fall.json", d2)
    d3 = dict(d)
    d3["call_nmi_stores"] = [[3, 15, [-1]]]
    neg = write(tmp_path / "neg.json", d3)
    script = tmp_path / "probe6.gd"
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            lines.append("good=%s %s" % [Tape.load_file(a[0]), JSON.stringify(Tape.call_nmi_store_rows())])
            for k in [1, 2]:
                var ok := Tape.load_file(a[k])
                lines.append("bad%d=%s %s" % [k, ok, JSON.stringify(Tape.refusals)])
            var f := FileAccess.open(a[3], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / "res6.txt"
    r = subprocess.run([GODOT, "--headless", "--path", NATIVE, "--script", str(script), "--", good, fall, neg,
                        str(res)], capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert res.exists(), r.stderr[-400:]
    got = dict(l.split("=", 1) for l in res.read_text().splitlines())
    assert got["good"] == "true [[3,15,[0]],[5,15,[96,400]]]"
    assert got["bad1"].startswith("false") and "rows rise in f" in got["bad1"]
    assert got["bad2"].startswith("false") and "call_nmi_stores[0]" in got["bad2"]


def test_vm_nmi_fades_column_is_optional_v3_and_shaped():
    """port-108: the VM loop's after-fade NMI positions (vm_nmi_fades) follow the same shape rule"""
    d = synthetic_v3_pad([], None)
    d["vm_nmi_fades"] = [[3, 1, [2]], [5, 1, [0, 3]]]
    assert T.audit_doc(d) == []
    for bad_rows in ([], [[3, 0, []]], [[3, 0, [-1]]], [[41, 0, [0]]], [[5, 0, [0]], [3, 0, [0]]], "x"):
        d["vm_nmi_fades"] = bad_rows
        r = T.audit_doc(d)
        assert r and r[0]["field"] == "vm_nmi_fades", bad_rows
    d = synthetic_v2()
    d["vm_nmi_fades"] = [[3, 0, [0]]]                                     # v3 only
    assert T.audit_doc(d)[0]["field"] == "vm_nmi_fades"


def test_map_nmi_edits_is_an_optional_closed_position_column():
    d = synthetic_v3_pad([], None)
    d['map_nmi_edits'] = [[3, 10, [0, 1]]]
    assert T.audit_doc(d) == []
    for rows in ([], [[3, 10, []]], [[3, 10, [2]]], [[3, 10, [-1]]], [[3, 10, [True]]], 'bad'):
        d['map_nmi_edits'] = rows
        assert T.audit_doc(d)[0]['field'] == 'map_nmi_edits'
    d = synthetic_v2()
    d['map_nmi_edits'] = [[3, 10, [1]]]
    assert T.audit_doc(d)[0]['field'] == 'map_nmi_edits'


@pytest.mark.skipif(not os.path.isfile(GODOT), reason='godot not installed')
def test_gdscript_reader_keeps_and_audits_map_nmi_edits(tmp_path):
    d = synthetic_v3_pad([], None)
    d['map_nmi_edits'] = [[3, 10, [0, 1]]]
    good = write(tmp_path / 'good.json', d)
    d['map_nmi_edits'] = [[3, 10, [2]]]
    bad = write(tmp_path / 'bad.json', d)
    script = tmp_path / 'edit.gd'
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            lines.append("good=%s %s" % [Tape.load_file(a[0]), JSON.stringify(Tape.map_nmi_edit_rows())])
            lines.append("bad=%s %s" % [Tape.load_file(a[1]), JSON.stringify(Tape.refusals)])
            var f := FileAccess.open(a[2], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / 'res.txt'
    r = subprocess.run([GODOT, '--headless', '--path', NATIVE, '--script', str(script), '--', good, bad, str(res)],
                       capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert 'SCRIPT ERROR' not in r.stdout + r.stderr
    got = dict(l.split('=', 1) for l in res.read_text().splitlines())
    assert got['good'] == 'true [[3,10,[0,1]]]'
    assert got['bad'].startswith('false') and 'map edit positions' in got['bad']


def test_flight_frames_is_optional_v3_with_an_optional_loop_frame():
    """port-112/113: rows [entry, poll] or [entry, poll, loop] with poll < loop <= poll + 2"""
    d = synthetic_v3_pad([], None)
    for rows in ([[3, 10]], [[3, 10, 11]], [[3, 10, 12]]):
        d['flight_frames'] = rows
        assert T.audit_doc(d) == [], rows
    for rows in ([[3, 10, 10]], [[3, 10, 13]], [[3, 10, 41]], [[10, 3]], [[3, 10, 11, 12]], [[3, 41]], 'x'):
        d['flight_frames'] = rows
        r = T.audit_doc(d)
        assert r and r[0]['field'] == 'flight_frames', rows
    d = synthetic_v2()
    d['flight_frames'] = [[3, 10]]                                        # v3 only
    assert T.audit_doc(d)[0]['field'] == 'flight_frames'


@pytest.mark.skipif(not os.path.isfile(GODOT), reason='godot not installed')
def test_gdscript_reader_keeps_and_audits_flight_frames(tmp_path):
    d = synthetic_v3_pad([], None)
    d['flight_frames'] = [[3, 10, 11]]
    good = write(tmp_path / 'good.json', d)
    d['flight_frames'] = [[3, 10, 13]]
    bad = write(tmp_path / 'bad.json', d)
    script = tmp_path / 'flight.gd'
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            lines.append("good=%s %s" % [Tape.load_file(a[0]), JSON.stringify(Tape.flight_rows())])
            lines.append("bad=%s %s" % [Tape.load_file(a[1]), JSON.stringify(Tape.refusals)])
            var f := FileAccess.open(a[2], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / 'res.txt'
    r = subprocess.run([GODOT, '--headless', '--path', NATIVE, '--script', str(script), '--', good, bad, str(res)],
                       capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert 'SCRIPT ERROR' not in r.stdout + r.stderr
    got = dict(l.split('=', 1) for l in res.read_text().splitlines())
    assert got['good'] == 'true [[3,10,11]]'
    assert got['bad'].startswith('false') and 'poll < loop' in got['bad']


# ------------------------------------------------------------------ port-118: the vm_intro_nmis column
def synthetic_v3_intro(rows=None):
    d = copy.deepcopy(synthetic_v2())
    d["schema"] = T.SCHEMA_V3
    d["timing"] = {"schema": "chain-timing/3", "modes": [{"f": 1, "nmi": [["setup", 1]]}],
                   "passes": [{"f": 10, "nmi": [[1, "run", [0, 1, 0, 7, 0]], [1, "run", [0, 1, 0, 7, 0]],
                                                [1, "poll", 3], [4, "poll", 2]]},
                              {"f": 20, "nmi": [[1, "run", [0, 0, 0, 0, 0]]]}]}
    d["boot_timing"] = {"boot_f1": 9, "boot_nmi": [[1, 2]], "boot_seed": [3, 4], "boot_waits": 5}
    if rows is not None:
        d[T.INTRO_KEY] = rows
    return d


def test_intro_rows_shape_rule():
    assert T.audit_doc(synthetic_v3_intro()) == []                       # absent is fine
    assert T.audit_doc(synthetic_v3_intro([[10, 1, 1], [20, 1, 1]])) == []
    for bad in ([[10, 1, 0]], [[0, 1, 1]], [[41, 1, 1]], [[10, 1, 1], [10, 1, 2]], [[10, 1, 1], [9, 1, 1]],
                [[10, 1]], "nope"):
        ref = T.audit_doc(synthetic_v3_intro(bad))
        assert ref and ref[0]["field"] == T.INTRO_KEY, bad


def _cap_line(f, segs):
    return json.dumps({"f": f, "segs": segs}) + "\n"


def _call(name):
    return {"kind": "call", "name": name, "in": {}, "out": {}}


def test_intro_derivation_counts_only_pre_sweep_run_nmis(tmp_path):
    """the seg-order walk: an in-call NMI before the call's first rng_step is an intro NMI; a boundary re-report
    (parent 'irq'), a before-call NMI, one after the sweep and one of another call are not"""
    cap = tmp_path / "cap"
    cap.mkdir()
    (cap / "passes.jsonl").write_text(
        _cap_line(10, [_call("8CF522"), {"kind": "skel"}, _call("8CD3E2"),
                        {"kind": "irq"}, {"kind": "irq", "parent": "irq"},      # one NMI and its re-report
                        {"kind": "event", "name": "rng_step"},
                        {"kind": "irq"},                                         # after the sweep: not intro
                        {"kind": "irq", "before_call": True}])
        + _cap_line(11, [_call("8CD3E2"), {"kind": "irq"}, {"kind": "irq"}])     # two intro NMIs
        + _cap_line(12, [_call("8CD3E2"), {"kind": "event", "name": "rng_step"}, {"kind": "irq"}])  # none
        + _cap_line(13, [_call("8FAF5F"), {"kind": "irq"}]))                     # another call: never counted
    rows, census = T.intro_nmis_rows(str(cap))
    # f10: the VM loop is call 1 there (the leading 8CF522), one NMI and its re-report, then the sweep;
    # f11: the VM loop is call 0, two intro NMIs; f12 takes none (its sweep comes first); f13 is another call
    assert rows == [[10, 1, 1], [11, 0, 2]]
    assert census["intro_rows"] == 2 and census["intro_nmis"] == 3


def test_intro_splice_writes_the_column_and_refuses_a_count_beyond_the_timing(tmp_path):
    doc = synthetic_v3_intro()
    cap = tmp_path / "cap"
    cap.mkdir()
    # the splice writes outside every git tree (the guard): pytest's tmp sits under the Hermes scratch repo
    out_dir = tempfile.mkdtemp(prefix="port118-intro-", dir="/var/tmp")
    try:
        (cap / "passes.jsonl").write_text(
            _cap_line(10, [_call("8CF522"), {"kind": "skel"}, _call("8CD3E2"),
                            {"kind": "irq"}, {"kind": "event", "name": "rng_step"}]))
        src = write(os.path.join(out_dir, "in.json"), doc)
        out = os.path.join(out_dir, "out.json")
        r = subprocess.run([sys.executable, "-B", T.__file__, "intro-nmis", "--capture", str(cap),
                            "--tape", str(src), "--out", str(out)], capture_output=True, text=True)
        assert r.returncode == 0, r.stderr
        d = json.loads(open(out).read())
        assert d[T.INTRO_KEY] == [[10, 1, 1]] and T.audit_doc(d) == []
        # f20's call holds exactly one run row: a second intro NMI there refuses
        (cap / "passes.jsonl").write_text(
            _cap_line(20, [_call("8CD3E2"), {"kind": "irq"}, {"kind": "irq"}, {"kind": "event", "name": "rng_step"}]))
        r = subprocess.run([sys.executable, "-B", T.__file__, "intro-nmis", "--capture", str(cap),
                            "--tape", str(src), "--out", os.path.join(out_dir, "no.json")],
                           capture_output=True, text=True)
        assert r.returncode == 2 and "intro NMIs but the timing holds only" in r.stderr
    finally:
        shutil.rmtree(out_dir, ignore_errors=True)


# ------------------------------------------------------------------ port-150: tape v4, the text_nmi_splits column
def synthetic_v4_splits(rows):
    d = synthetic_v3_pad([], None)
    d["schema"] = T.SCHEMA_V4
    d[T.SPLIT_KEY] = rows
    return d


def test_text_nmi_splits_is_tape_v4_only_and_shape_checked():
    """port-150: rows [f, class 0..5, stores, enqueues, fills, return pc, direct page], f rising strictly; v4 only;
    a v4 tape without the column and a v3 tape still pass"""
    good = [[3, 1, 32, 23, 0, 0x8CAA9C, 0], [10, 2, 1344, 23, 0, 0x80869C, 0x0100]]
    assert T.audit_doc(synthetic_v4_splits(good)) == []
    d = synthetic_v4_splits(good)
    del d[T.SPLIT_KEY]
    assert T.audit_doc(d) == []
    assert T.audit_doc(synthetic_v3_pad([], None)) == []
    for rows in ([[3, 6, 0, 0, 0, 0, 0]], [[3, 1, -1, 0, 0, 0, 0]], [[3, 1, 0, 0, 0, 0]], [[0, 1, 0, 0, 0, 0, 0]],
                 [[41, 1, 0, 0, 0, 0, 0]], [[3, 1, 0, 0, 0, 0, 0], [3, 1, 0, 0, 0, 0, 0]],
                 [[3, 1, 0, 0, 0, 0x1000000, 0]], [[3, 1, 0, 0, 0, 0, 0x10000]], [], 'x'):
        r = T.audit_doc(synthetic_v4_splits(rows))
        assert r and r[0]["field"] == T.SPLIT_KEY, rows
    d = synthetic_v3_pad([], None)
    d[T.SPLIT_KEY] = good                                                 # v4 only
    assert T.audit_doc(d)[0]["field"] == T.SPLIT_KEY
    assert T.stats(synthetic_v4_splits(good))["text_nmi_splits"] == 2


@pytest.mark.skipif(not os.path.isfile(GODOT), reason='godot not installed')
def test_gdscript_reader_reads_v4_as_v3_plus_the_split_column(tmp_path):
    """tape.gd: a v4 tape loads with the v3 reader family (schema) and its own tag (file_schema); the split rows are
    handed on without the evidence columns; a malformed row refuses"""
    good = write(tmp_path / 'good.json', synthetic_v4_splits([[3, 1, 32, 23, 0, 0x8CAA9C, 0]]))
    bad = write(tmp_path / 'bad.json', synthetic_v4_splits([[3, 7, 32, 23, 0, 0x8CAA9C, 0]]))
    v3 = write(tmp_path / 'v3.json', synthetic_v3_pad([], None))
    script = tmp_path / 'split.gd'
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            var ok := Tape.load_file(a[0])
            lines.append("good=%s %s %s %s %s" % [ok, Tape.schema, Tape.file_schema, Tape.has_wait(), JSON.stringify(Tape.text_nmi_split_rows())])
            lines.append("bad=%s %s" % [Tape.load_file(a[1]), JSON.stringify(Tape.refusals)])
            ok = Tape.load_file(a[2])
            lines.append("v3=%s %s %s" % [ok, Tape.file_schema, JSON.stringify(Tape.text_nmi_split_rows())])
            var f := FileAccess.open(a[3], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / 'res.txt'
    r = subprocess.run([GODOT, '--headless', '--path', NATIVE, '--script', str(script), '--', good, bad, v3, str(res)],
                       capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert 'SCRIPT ERROR' not in r.stdout + r.stderr
    got = dict(l.split('=', 1) for l in res.read_text().splitlines())
    assert got['good'] == 'true poweron-tape/3 poweron-tape/4 true [[3,1,32,23,0]]'
    assert got['bad'].startswith('false') and 'text_nmi_splits' in got['bad']
    assert got['v3'] == 'true poweron-tape/3 []'


def synthetic_v4_banner(rows):
    d = synthetic_v4_splits([[3, 1, 32, 23, 0, 0x8CAA9C, 0]])
    d[T.BANNER_KEY] = rows
    return d


def test_banner_passes_is_tape_v4_only_and_shape_checked():
    """port-152: rows {f, nmi}: the entity loop's [5, poll, k] once, other entries [ci 0..5, call|before, 0]; f rising
    strictly; v4 only; a v4 tape without the column still passes"""
    good = [{'f': 3, 'nmi': [[5, 'poll', 338]]}, {'f': 4, 'nmi': [[1, 'call', 0], [5, 'poll', 340]]},
            {'f': 6, 'nmi': [[2, 'before', 0], [5, 'poll', 0]]}]
    assert T.audit_doc(synthetic_v4_banner(good)) == []
    for rows in ([{'f': 3, 'nmi': []}], [{'f': 3, 'nmi': [[4, 'poll', 3]]}], [{'f': 3, 'nmi': [[5, 'poll', 1], [5, 'poll', 2]]}],
                 [{'f': 3, 'nmi': [[6, 'call', 0], [5, 'poll', 1]]}], [{'f': 3, 'nmi': [[1, 'call', 2], [5, 'poll', 1]]}],
                 [{'f': 3, 'nmi': [[1, 'run', 0], [5, 'poll', 1]]}], [{'f': 0, 'nmi': [[5, 'poll', 1]]}],
                 [{'f': 41, 'nmi': [[5, 'poll', 1]]}], [{'f': 3, 'nmi': [[5, 'poll', 1]]}, {'f': 3, 'nmi': [[5, 'poll', 1]]}],
                 [{'f': 3, 'nmi': [[5, 'poll', 1]], 'x': 1}], [], 'x'):
        r = T.audit_doc(synthetic_v4_banner(rows))
        assert r and r[0]["field"] == T.BANNER_KEY, rows
    d = synthetic_v3_pad([], None)
    d[T.BANNER_KEY] = good                                                # v4 only
    assert T.audit_doc(d)[0]["field"] == T.BANNER_KEY
    assert T.stats(synthetic_v4_banner(good))["banner_passes"] == 3


@pytest.mark.skipif(not os.path.isfile(GODOT), reason='godot not installed')
def test_gdscript_reader_reads_the_banner_column(tmp_path):
    """tape.gd: the banner rows are handed on as {f, nmi} with integer entries; a malformed row refuses; a tape without
    the column hands on none"""
    good = write(tmp_path / 'good.json', synthetic_v4_banner([{'f': 3, 'nmi': [[1, 'call', 0], [5, 'poll', 338]]}]))
    bad = write(tmp_path / 'bad.json', synthetic_v4_banner([{'f': 3, 'nmi': [[4, 'poll', 338]]}]))
    plain = write(tmp_path / 'plain.json', synthetic_v4_splits([[3, 1, 32, 23, 0, 0x8CAA9C, 0]]))
    script = tmp_path / 'banner.gd'
    script.write_text(textwrap.dedent('''
        extends SceneTree
        const Tape = preload("res://poweron/tape.gd")
        func _init() -> void:
            var a := OS.get_cmdline_user_args()
            var lines: Array = []
            var ok := Tape.load_file(a[0])
            lines.append("good=%s %s" % [ok, JSON.stringify(Tape.banner_pass_rows())])
            lines.append("bad=%s %s" % [Tape.load_file(a[1]), JSON.stringify(Tape.refusals)])
            ok = Tape.load_file(a[2])
            lines.append("plain=%s %s" % [ok, JSON.stringify(Tape.banner_pass_rows())])
            var f := FileAccess.open(a[3], FileAccess.WRITE)
            f.store_string("\\n".join(lines))
            f.close()
            quit(0)
    '''))
    res = tmp_path / 'res.txt'
    r = subprocess.run([GODOT, '--headless', '--path', NATIVE, '--script', str(script), '--', good, bad, plain, str(res)],
                       capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    assert 'SCRIPT ERROR' not in r.stdout + r.stderr
    got = dict(l.split('=', 1) for l in res.read_text().splitlines())
    assert got['good'] == 'true [{"f":3,"nmi":[[1,"call",0],[5,"poll",338]]}]'
    assert got['bad'].startswith('false') and 'banner_passes' in got['bad']
    assert got['plain'] == 'true []'


# ------------------------------------------------------------------ port-182: boot_timing.restarts
def test_boot_timing_restarts_passes_the_audit_and_is_refused_by_name_when_malformed():
    d = synthetic_v3_pad([], [[1, 4]])
    assert T.audit_doc(d) == []
    plain = T.dump(d)
    e = {"at_f": 20, "boot_f1": 30, "boot_nmi": [[1, 2], [1, 3]], "boot_seed": [7, 8], "boot_waits": 6}
    d["boot_timing"]["restarts"] = [e]
    assert T.audit_doc(d) == []
    # the extra key changes only its own bytes: without it the tape is the plain tape, byte for byte
    d2 = copy.deepcopy(d)
    del d2["boot_timing"]["restarts"]
    assert T.dump(d2) == plain
    for bad, needle in (([], "non-empty list"), ([dict(e, wram=[])], "extra field wram"),
                        ([{k: v for k, v in e.items() if k != "at_f"}], "closed schema"),
                        ([dict(e, boot_seed=[7])], "boot_seed is not")):
        d3 = copy.deepcopy(d)
        d3["boot_timing"]["restarts"] = bad
        ref = T.audit_doc(d3)
        assert [r["field"] for r in ref] == ["boot_timing"] and needle in ref[0]["rule"]
    d4 = copy.deepcopy(d)
    d4["boot_timing"]["restart"] = [e]
    assert "extra field restart" in T.audit_doc(d4)[0]["rule"]
