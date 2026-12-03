"""test_engine_stop.py — port-143: ENGINE-STOP-SAYS checks.

The law (the card's outcome): a person's run — the play scene in live pad mode, own clock — whose
native run ends by name prints exactly ONE "play: STOP <name>" line, where <name> is byte for byte
the engine's stop text as the runner records it in the run directory's native-out.json (measure.py's
`engine_stop` rule, port-096), carries the same name in the play summary's `stop=` field, and ends
the way a picture-path stop ends: `end=stop`, exit code 3, play and feeder summaries written.
A play summary without the `stop=` field is refused by name — master ac4245c's shape, banked as
port-141 verify-r2 pv1's play summary line. A window-close run (`end=window_close`, port-142) and a
run that ended without an engine stop (`stop=none`, the title's wait, the horizon) print no STOP
line and pass as their own shapes. Everything here is text-in/text-out: the same functions judge a
banked run's receipts and the battery's live runs.
"""
import json
import re
import sys
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
NATIVE = HERE.parent

sys.dont_write_bytecode = True

STOP_LINE = re.compile(r"^play: STOP (.+)$")
REASON_TAIL = re.compile(r"\sreason=(\S+)\s*$")

# Master ac4245c's banked silent-window shape (port-141 verify-r2 pv1): the play summary of a desk run
# whose native run ended by name at NMI 27268 and whose window ended only at its close (frame 36300).
# The stop name is the runner's own record; the summary carries no stop field at all.
MASTER_SUMMARY = ("play-scene status=tap frames=36300 mix_rate=32000 prefill=4000 play_frame=-1 "
                  "play_drawn=-1 first_push=-1 tap_total=0 taken=0 pushed=0 dropped=-1 pending_end=0 "
                  "generator_capacity=-1 generator_room_end=-1 skips=0 drain=no drain_steps=0 "
                  "drain_pushed=0 quit_intercepted=false end=none pushed_min=0 pushed_max=0 "
                  "pushed_min_live=-1 paced=true hold_bound=4096 hold_n=0 hold_ms=0 hold_max_ms=0 "
                  "queued_max=-1 capture_frames=0 server_mix_rate=44100 test=none movie= pid=2478570 "
                  "wall_ms=252797 reason=none")
MASTER_STOP = ("prologue: set aside at f27268: 8F:D97B after the jungle's first text box (E10): "
               "player control")

STOP_RUN_TEXT = (
    "play: scene up; sound=tap mix_rate=32000 prefill=4000 movie= test=none\n"
    "play: STOP prologue: set aside at f27268: 8F:D97B after the jungle's first text box (E10): player control\n"
    "poweron frames=27269 ms=54321 segments=2\n"
    "play pad mode=live source_reads=27269 nonzero=1568 presses=264 clock=display_frame stop=none\n"
    "play-scene status=tap frames=27269 mix_rate=32000 prefill=4000 play_frame=-1 play_drawn=-1 "
    "first_push=-1 tap_total=0 taken=0 pushed=0 dropped=-1 pending_end=0 generator_capacity=-1 "
    "generator_room_end=-1 skips=0 drain=no drain_steps=0 drain_pushed=0 quit_intercepted=true "
    "end=stop pushed_min=0 pushed_max=0 pushed_min_live=-1 paced=true hold_bound=4096 hold_n=0 "
    "hold_ms=0 hold_max_ms=0 queued_max=-1 capture_frames=0 server_mix_rate=44100 test=none movie= "
    "pid=1 wall_ms=54330 stop=prologue: set aside at f27268: 8F:D97B after the jungle's first text "
    "box (E10): player control reason=none\n")


class SummaryRefused(Exception):
    """A summary the check refuses, naming what is missing."""


class RunRefused(Exception):
    """A run's output the check refuses, naming what is wrong."""


def play_summary_line(text):
    """The `play-scene ...` line of a run's stdout (exactly it, so the judge reads one summary)."""
    lines = [ln for ln in text.splitlines() if ln.startswith("play-scene ")]
    if not lines:
        raise RunRefused("no play-scene summary line in the run output")
    if len(lines) != 1:
        raise RunRefused("expected one play-scene summary line, saw %d" % len(lines))
    return lines[0]


def summary_words(line):
    """The `key=value` words of a summary line, excluding the stop tail (its value holds spaces)."""
    words = {}
    stop = line.find(" stop=")
    body = line if stop < 0 else line[:stop]
    for tok in body.split()[1:]:
        if "=" in tok:
            k, v = tok.split("=", 1)
            words[k] = v
    return words


def stop_field(line):
    """The raw stop text of a summary's `stop=` field (everything after `stop=` up to ` reason=`).

    A summary without the field refuses by name — master ac4245c's shape (the card's n3)."""
    tail = REASON_TAIL.search(line)
    head = line if tail is None else line[:tail.start()]
    stop = head.find(" stop=")
    if stop < 0:
        raise SummaryRefused("play summary has no stop= field")
    value = head[stop + len(" stop="):]
    if value == "":
        raise SummaryRefused("play summary carries an empty stop= field")
    return value


def stop_lines(text):
    """Every `play: STOP <name>` line's name, in order."""
    return [m.group(1) for m in (STOP_LINE.match(ln) for ln in text.splitlines()) if m]


def engine_stop(run_dir):
    """The engine's stop by name from a run directory's native-out.json — measure.py's own rule
    (port-096), the same implementation the byte-for-byte laws compare against."""
    sys.path.insert(0, str(NATIVE / "poweron"))
    try:
        import measure as M  # noqa: E402  the port's own runner plumbing
    finally:
        sys.path.pop(0)
    return M.engine_stop(str(run_dir))["stop"]


def local_rule(doc):
    """play.gd's own reading of a native-out.json document (the GDScript rule mirrored here): the
    last segment's stop, else `runner error: <first error>`, else the last named stop, else ''."""
    stops = [str(sg.get("stop") or "") for sg in doc.get("segments") or []
             if isinstance(sg, dict)]
    named = [x for x in stops if x]
    errors = [str(e) for e in doc.get("errors") or []]
    if named and stops and stops[-1]:
        return named[-1]
    if errors:
        return "runner error: " + errors[0]
    return named[-1] if named else ""


CONSUMER_CLOSED = "boundary consumer closed"


def play_rule(doc):
    """play.gd's full rule (local_rule + the run's-own-end exclusion): when the frame budget or the
    desk's close shuts the boundary consumer, the replay's last stop names that close — the session
    ending itself, never the engine ending the person's run; the rule leaves it unnamed."""
    stop = local_rule(doc)
    return "" if CONSUMER_CLOSED in stop else stop


def engine_stop_play(run_dir):
    """The stop by play.gd's full rule, from a run directory's native-out.json (the file read, not
    the measure's law alone)."""
    doc = json.loads((Path(run_dir) / "native-out.json").read_text())
    return play_rule(doc)


def _nout(tmp_path, segments, errors=()):
    run_dir = tmp_path / "run"
    run_dir.mkdir()
    (run_dir / "native-out.json").write_text(
        json.dumps({"segments": segments, "errors": list(errors)}))
    return run_dir


def judge(text, run_dir, exit_code):
    """The card's law on a stop-ended run: exactly one STOP line, byte-equal to native-out.json's
    stop and to the summary's stop= field; end=stop; exit code 3. Returns the name."""
    name = engine_stop(run_dir)
    if name == "":
        raise RunRefused("the run's native-out.json names no stop")
    lines = stop_lines(text)
    if len(lines) != 1:
        raise RunRefused("expected exactly one play: STOP line, saw %d" % len(lines))
    if lines[0] != name:
        raise RunRefused("the STOP line's name differs from the runner's stop (byte for byte)")
    line = play_summary_line(text)
    field = stop_field(line)
    if field != name:
        raise RunRefused("the play summary's stop= field differs from the runner's stop")
    words = summary_words(line)
    if words.get("end") != "stop":
        raise RunRefused("a stop-ended run's summary carries end=%s" % words.get("end"))
    if exit_code != 3:
        raise RunRefused("a stop-ended run exits %d, not 3" % exit_code)
    return name


def judge_no_stop(text, run_dir, exit_code, end):
    """The shape of a run that ended without an engine stop (the title's wait, the horizon, the
    budget's consumer close) and of a window-close run: no STOP line, the summary's stop=none, the
    caller's end and exit code."""
    if engine_stop_play(run_dir) != "":
        raise RunRefused("the run's native-out.json names a stop; this judge takes a no-stop run")
    if stop_lines(text):
        raise RunRefused("a run that ended without an engine stop prints a play: STOP line")
    line = play_summary_line(text)
    if stop_field(line) != "none":
        raise RunRefused("a no-stop run's summary carries stop=%s" % stop_field(line))
    words = summary_words(line)
    if words.get("end") != end:
        raise RunRefused("the run's summary carries end=%s, not %s" % (words.get("end"), end))
    if exit_code != (3 if end == "stop" else 0):
        raise RunRefused("an end=%s run exits %d" % (end, exit_code))
    return True


# --------------------------------------------------------------------------- tests


def test_judge_passes_on_a_stop_run(tmp_path):
    run_dir = _nout(tmp_path, [{"stop": ""}, {"stop": MASTER_STOP}])
    assert judge(STOP_RUN_TEXT, run_dir, 3) == MASTER_STOP


def test_stop_line_must_be_byte_for_byte(tmp_path):
    run_dir = _nout(tmp_path, [{"stop": ""}, {"stop": MASTER_STOP}])
    text = STOP_RUN_TEXT.replace("f27268: 8F", "f27269: 8F", 1)
    with pytest.raises(RunRefused, match=r"differs from the runner's stop"):
        judge(text, run_dir, 3)


def test_summary_field_must_be_byte_for_byte(tmp_path):
    run_dir = _nout(tmp_path, [{"stop": ""}, {"stop": MASTER_STOP}])
    text = STOP_RUN_TEXT.replace("box (E10): player control reason", "box (E10): control reason", 1)
    with pytest.raises(RunRefused, match=r"stop= field differs"):
        judge(text, run_dir, 3)


def test_exactly_one_stop_line(tmp_path):
    run_dir = _nout(tmp_path, [{"stop": MASTER_STOP}])
    text = STOP_RUN_TEXT + "play: STOP " + MASTER_STOP + "\n"
    with pytest.raises(RunRefused, match=r"exactly one play: STOP line, saw 2"):
        judge(text, run_dir, 3)


def test_end_and_exit_law(tmp_path):
    run_dir = _nout(tmp_path, [{"stop": MASTER_STOP}])
    text = STOP_RUN_TEXT.replace(" end=stop ", " end=drained ", 1)
    with pytest.raises(RunRefused, match=r"carries end=drained"):
        judge(text, run_dir, 3)
    with pytest.raises(RunRefused, match=r"exits 0, not 3"):
        judge(STOP_RUN_TEXT, run_dir, 0)


def test_summary_without_field_refused_by_name(tmp_path):
    """n3: the field removed from a stop run's summary — the refusal names it."""
    line = [ln for ln in STOP_RUN_TEXT.splitlines() if ln.startswith("play-scene ")][0]
    field = stop_field(line)
    stripped = line.replace(" stop=" + field, "", 1)
    assert stripped != line
    with pytest.raises(SummaryRefused, match=r"no stop= field"):
        stop_field(stripped)


def test_master_banked_summary_refused():
    """n1's shape: master ac4245c's banked play summary (port-141 verify-r2 pv1) has no stop field
    while the runner recorded a named stop — the silence this card cut, refused by name."""
    with pytest.raises(SummaryRefused, match=r"no stop= field"):
        stop_field(MASTER_SUMMARY)
    assert stop_lines("play: scene up\nplay-scene status=tap\n") == []


def test_master_stop_names_through_the_same_rule(tmp_path):
    run_dir = _nout(tmp_path, [{"stop": ""}, {"stop": MASTER_STOP}], errors=[])
    assert engine_stop(run_dir) == MASTER_STOP
    assert local_rule(json.loads((run_dir / "native-out.json").read_text())) == MASTER_STOP


def test_rule_matches_measure_on_documents(tmp_path):
    """play.gd's reading mirrors measure.py's engine_stop on every document shape."""
    docs = [
        {"segments": [{"stop": ""}, {"stop": "title mode's exit: set aside: routine_808CAD 80:8CAD"}],
         "errors": []},
        {"segments": [{"stop": ""}, {"stop": ""}], "errors": ["timing has no mode entry 2"]},
        {"segments": [{"stop": "earlier: arm 80:1234"}, {"stop": ""}], "errors": []},
        {"segments": [], "errors": []},
        {"segments": [{"stop": "room: stop_fight_start 8F:B691 (in the pass of f9)"}], "errors": []},
        {"segments": [{"stop": ""}], "errors": ["a", "b"]},
    ]
    for doc in docs:
        run_dir = tmp_path / ("d%d" % len(list(tmp_path.iterdir())))
        run_dir.mkdir()
        (run_dir / "native-out.json").write_text(json.dumps(doc))
        assert engine_stop(run_dir) == local_rule(doc), doc


def test_rule_missing_file_is_no_stop(tmp_path):
    assert engine_stop(tmp_path) == ""
    assert local_rule({}) == ""


def test_no_stop_run_shape(tmp_path):
    """n2's shape: a no-input run to the title — no named stop anywhere, stop=none, end=none, rc 0."""
    run_dir = _nout(tmp_path, [{"stop": "", "frames": 6000}])
    text = ("play: scene up; sound=tap mix_rate=32000 prefill=4000 movie= test=none\n"
            "poweron frames=6000 ms=60000 segments=1\n"
            "play-scene status=tap frames=6000 mix_rate=32000 prefill=4000 play_frame=-1 "
            "play_drawn=-1 first_push=-1 tap_total=0 taken=0 pushed=0 dropped=-1 pending_end=0 "
            "generator_capacity=-1 generator_room_end=-1 skips=0 drain=no drain_steps=0 "
            "drain_pushed=0 quit_intercepted=false end=none pushed_min=0 pushed_max=0 "
            "pushed_min_live=-1 paced=true hold_bound=4096 hold_n=0 hold_ms=0 hold_max_ms=0 "
            "queued_max=-1 capture_frames=0 server_mix_rate=44100 test=none movie= pid=1 "
            "wall_ms=60001 stop=none reason=none\n")
    assert judge_no_stop(text, run_dir, 0, "none")


def test_window_close_shape(tmp_path):
    """a3's shape: a window close mid-run — end=window_close, stop=none, no STOP line, rc 0."""
    run_dir = _nout(tmp_path, [{"stop": ""}])
    text = ("play: window close\n"
            "play-scene status=tap frames=1500 mix_rate=32000 prefill=4000 play_frame=-1 "
            "play_drawn=-1 first_push=-1 tap_total=0 taken=0 pushed=0 dropped=-1 pending_end=0 "
            "generator_capacity=-1 generator_room_end=-1 skips=0 drain=no drain_steps=0 "
            "drain_pushed=0 quit_intercepted=false end=window_close pushed_min=0 pushed_max=0 "
            "pushed_min_live=-1 paced=true hold_bound=4096 hold_n=0 hold_ms=0 hold_max_ms=0 "
            "queued_max=-1 capture_frames=0 server_mix_rate=44100 test=none movie= pid=1 "
            "wall_ms=15001 stop=none reason=none\n")
    assert judge_no_stop(text, run_dir, 0, "window_close")


def test_close_run_with_a_named_stop_refused_as_close(tmp_path):
    """A summary that claims window_close while carrying a stop name is refused: the close owns the
    end, the field stays none."""
    run_dir = _nout(tmp_path, [{"stop": MASTER_STOP}])
    text = (STOP_RUN_TEXT.replace(" end=stop ", " end=window_close ", 1)
            .replace(" reason=none", " reason=window_close", 1))
    with pytest.raises(RunRefused, match=r"native-out.json names a stop"):
        judge_no_stop(text, run_dir, 0, "window_close")


def test_runner_error_shape_names_the_error(tmp_path):
    """A last segment without a stop but with a runner error ends on that error, by name — the same
    name the poll would print."""
    doc = {"segments": [{"stop": ""}], "errors": ["timing has no mode entry 2"]}
    run_dir = tmp_path / "run"
    run_dir.mkdir()
    (run_dir / "native-out.json").write_text(json.dumps(doc))
    assert engine_stop(run_dir) == local_rule(doc) == "runner error: timing has no mode entry 2"


def test_play_rule_leaves_the_budget_own_end_unnamed():
    """n2's shape at the rule level: the budget's consumer close names itself in the replay's own
    result — the session ending, never the engine ending the person's run; play.gd's rule leaves it
    unnamed where the measure's law names it (the measure wants it for its own accounting)."""
    doc = {"segments": [{"stop": ""}, {"stop": "terminal pass (the VM's non-returning exit, far pc 808034)"},
                        {"stop": "the boundary consumer closed at b6001 (the picture path ended; "
                                 "the run stops with it)"}],
           "errors": []}
    assert local_rule(doc).startswith("the boundary consumer closed")
    assert play_rule(doc) == ""
    assert engine_stop_play(_dir_with(doc)) == ""


def _dir_with(doc):
    import tempfile
    d = Path(tempfile.mkdtemp())
    (d / "native-out.json").write_text(json.dumps(doc))
    return d


if __name__ == "__main__":
    raise SystemExit(pytest.main([__file__]))
