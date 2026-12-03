"""test_sound_waits.py — port-142: SOUND-WAITS checks.

The law (the card's a1): on a person's run — the play scene hosting the runner with the port's own
sound mode (NATIVE_AUDIO_MODE=own) — the number of printed `sound-wait-ran-out kind=<k> ...` lines
equals the play summary's `waits_<kind>_ran_out=<n>` for that kind and the feeder summary's
`waits[kind].ran_out`, exactly, for every kind; the seam run (NATIVE_AUDIO_TEST=starve=<kind>) must
have ran_out >= 1 for the seamed kind; a run with no run-out prints nothing and passes with zeros.
The refusals: `starve=<unknown-kind>` is refused by name, every older own-mode seam keeps its
measure-only refusal in play (port-138's design), and a play summary without the wait fields —
master 5b7f048's shape, checked against a real banked sound-on summary of that tree — is refused
by name. Everything here is text-in/text-out: the same functions judge a banked run's receipts.
"""
import json
import re
from collections import Counter
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent

# The own mode's wait kinds, in every report's order (feeder.gd WAITS).
KINDS = ["ipl_ready", "handshake", "dispatcher", "send_echo", "echo"]

RUNOUT = re.compile(r"^sound-wait-ran-out kind=(\S+) own_frame=(-?\d+) send=(-?\d+) port=(\d+) "
                    r"want=([0-9A-Fa-f]{2}) seen=([0-9A-Fa-f]{2},[0-9A-Fa-f]{2},[0-9A-Fa-f]{2},[0-9A-Fa-f]{2}) "
                    r"used=(\d+)")
PLAY_LINE = re.compile(r"^play-scene status=(\S+) .*\bend=(\S+).*\breason=(\S+)$")
SOUND_ON = re.compile(r"^sound on: own clock cpf=")
STARVE_REFUSAL = re.compile(r"^sound off: test switch unknown wait kind: (starve=\S+)$")
MEASURE_REFUSAL = re.compile(r"^sound off: test switch own tests require the measure path$")

# Master 5b7f048's play-summary shape, sound ON: the real banked line of the port-139 smoke run
# (receipts/port-139/smoke/play-summary.txt; play.gd is byte-identical between c5c382b and 5b7f048,
# port-140 touched no play.gd byte, so this line is that tree's summary shape).
MASTER_SUMMARY = ("play-scene status=playing frames=600 mix_rate=32000 prefill=4000 play_frame=6 "
                  "play_drawn=5 first_push=6 tap_total=520724 taken=520724 pushed=520724 dropped=-1 "
                  "pending_end=0 generator_capacity=16383 generator_room_end=16383 skips=29 drain=yes "
                  "drain_steps=224 drain_pushed=0 quit_intercepted=true end=drained pushed_min=0 "
                  "pushed_max=4307 pushed_min_live=0 paced=true hold_bound=4096 hold_n=87 hold_ms=7883 "
                  "hold_max_ms=3553 queued_max=46421 capture_frames=557056 server_mix_rate=32000 "
                  "test=none movie= pid=802002 wall_ms=17427 reason=none")


class SummaryRefused(Exception):
    """A summary the check refuses, naming what is missing."""


def play_summary_line(text):
    """The `play-scene ...` line of a run's stdout (exactly it, so the judge reads one summary)."""
    lines = [ln for ln in text.splitlines() if ln.startswith("play-scene ")]
    if not lines:
        raise AssertionError("no play-scene summary line in the run output")
    assert len(lines) == 1, "expected one play-scene summary line, saw %d" % len(lines)
    return lines[0]


def play_waits(line):
    """Per-kind (taken, ran_out) from a play summary line; a summary without the wait fields
    refuses by name (master 5b7f048's shape), `sound_waits=off` is an empty dict."""
    words = dict(t.split("=", 1) for t in line.split()[1:] if "=" in t)
    if "sound_waits" not in words:
        missing = [f for f in ["sound_waits"] + ["waits_%s_ran_out" % k for k in KINDS]
                   if f not in words]
        raise SummaryRefused("play summary has no wait counts (no %s field)" % missing[0])
    if words["sound_waits"] == "off":
        return {}
    waits = {}
    for kind in KINDS:
        tk, rk = "waits_%s_taken" % kind, "waits_%s_ran_out" % kind
        if tk not in words or rk not in words:
            raise SummaryRefused("play summary names sound_waits=%s but misses %s"
                                 % (words["sound_waits"], tk if tk not in words else rk))
        waits[kind] = (int(words[tk]), int(words[rk]))
    return waits


def count_runout_lines(text):
    """`sound-wait-ran-out kind=<k> ...` lines per kind, with the fixed form of every line checked."""
    counts = Counter()
    for ln in text.splitlines():
        m = RUNOUT.match(ln)
        if m:
            assert m.group(1) in KINDS, "run-out line names an unknown kind: %s" % ln
            counts[m.group(1)] += 1
    return counts


def feeder_waits(text):
    """Per-kind (taken, ran_out) from the feeder's summary (the own-feeder JSON, file or stdout line)."""
    raw = text.strip()
    for ln in raw.splitlines():
        if ln.startswith("own-feeder "):
            raw = ln[len("own-feeder "):]
            break
    doc = json.loads(raw)
    assert doc.get("mode") == "own", "feeder summary is not an own-mode report"
    return {k: (int(doc["waits"][k]["taken"]), int(doc["waits"][k]["ran_out"])) for k in doc["waits"]}


def sound_on_line(text):
    """The feeder's `sound on: own clock ...` line (its test= field names the starve seam)."""
    lines = [ln for ln in text.splitlines() if SOUND_ON.match(ln)]
    assert lines, "no sound on line (the own mode never started)"
    return lines[0]


def starve_refusal(text):
    """The unknown-kind refusal line, or None; the named part is the refusal's own name."""
    for ln in text.splitlines():
        m = STARVE_REFUSAL.match(ln)
        if m:
            return m.group(1)
    return None


def measure_refusal(text):
    """The measure-only refusal line (an older seam in play), or None."""
    for ln in text.splitlines():
        if MEASURE_REFUSAL.match(ln):
            return ln
    return None


def check_run(text, play_summary_text=None, feeder_summary_text=None, seam_kind=None):
    """The card's a1 check over one run: per kind, the printed line count equals the play summary's
    ran_out and the feeder summary's, exactly; a seam run has ran_out >= 1 for the seamed kind.
    Returns {kind: (lines, play_ran_out, feeder_ran_out)}. Raises AssertionError naming any mismatch."""
    counts = count_runout_lines(text)
    line = play_summary_line(play_summary_text if play_summary_text is not None else text)
    try:
        pw = play_waits(line)
    except SummaryRefused as e:
        raise AssertionError(str(e)) from e
    feeder = feeder_waits(feeder_summary_text) if feeder_summary_text is not None else None
    for kind in KINDS:
        p = pw.get(kind, (0, 0))
        if counts.get(kind, 0) != p[1]:
            raise AssertionError("kind %s: %d run-out lines but the play summary's ran_out is %d"
                                 % (kind, counts.get(kind, 0), p[1]))
        if feeder is not None:
            f = feeder.get(kind, (0, 0))
            if p != f:
                raise AssertionError("kind %s: play summary %s != feeder summary %s"
                                     % (kind, p, f))
    if seam_kind is not None:
        if pw.get(seam_kind, (0, 0))[1] < 1:
            raise AssertionError("seam run: ran_out for the seamed kind %s is %d, not >= 1"
                                 % (seam_kind, pw.get(seam_kind, (0, 0))[1]))
    return {k: (counts.get(k, 0), pw.get(k, (0, 0))[1],
                (feeder.get(k, (0, 0))[1] if feeder is not None else None)) for k in KINDS}


# ---------------------------------------------------------------- fixtures (synthetic runs)

def seam_run_lines(kind, n, frame=289):
    return "".join("sound-wait-ran-out kind=%s own_frame=%d send=%d port=2 want=05 "
                   "seen=aa,bb,05,00 used=%d\n" % (kind, frame + i, i, 200000) for i in range(n))


def summary_with_waits(waits, **over):
    """A play summary line with the port-142 wait fields; `over` overrides field values."""
    words = dict(status="playing", frames="3000", mix_rate="32000", prefill="4000", play_frame="6",
                 play_drawn="5", first_push="6", tap_total="520724", taken="520724", pushed="520724",
                 dropped="-1", pending_end="0", generator_capacity="16383", generator_room_end="16383",
                 skips="29", drain="yes", drain_steps="224", drain_pushed="0", quit_intercepted="true",
                 end="drained", pushed_min="0", pushed_max="4307", pushed_min_live="0", paced="true",
                 hold_bound="4096", hold_n="87", hold_ms="7883", hold_max_ms="3553", queued_max="46421",
                 capture_frames="557056", server_mix_rate="32000", sound_waits="on", test="none",
                 movie="", pid="802002", wall_ms="17427", reason="none")
    words.update(over)
    parts = ["play-scene"] + ["%s=%s" % (k, v) for k, v in words.items()]
    for kind in KINDS:
        t, r = waits.get(kind, (0, 0))
        parts.append("waits_%s_taken=%d" % (kind, t))
        parts.append("waits_%s_ran_out=%d" % (kind, r))
    return " ".join(parts)


def feeder_report(waits, test="starve=echo"):
    doc = {"mode": "own", "completed": 1200000, "waits": {}, "test": test,
           "frame": 3000, "late_frames": 0}
    for kind in KINDS:
        t, r = waits.get(kind, (0, 0))
        doc["waits"][kind] = {"taken": t, "ran_out": r, "instructions": t * 100, "max_instructions": 9999}
    return json.dumps(doc)


def consistent_seam_run(kind="echo", lines=3, seed_waits=None):
    waits = dict(seed_waits or {})
    waits[kind] = (waits.get(kind, (lines, 0))[0], lines)
    stdout = ("sound on: own clock cpf=880685338668.583 prime=3475 handshake_budget=1000 "
              "send_budget=200000 ready_budget=200000 frame_budget=200000 test=starve=%s\n" % kind
              + seam_run_lines(kind, lines)
              + summary_with_waits(waits, test="starve=%s" % kind) + "\n")
    return stdout, summary_with_waits(waits, test="starve=%s" % kind), feeder_report(waits)


# ---------------------------------------------------------------- the a1 consistency law

def test_seam_run_lines_equal_both_summaries():
    stdout, play, feeder = consistent_seam_run()
    got = check_run(stdout, play, feeder, seam_kind="echo")
    assert got["echo"] == (3, 3, 3)
    assert got["handshake"] == (0, 0, 0)


def test_zero_runout_run_passes_with_zeros():
    stdout, play, feeder = consistent_seam_run(lines=0)
    got = check_run(stdout, play, feeder)
    assert got["echo"] == (0, 0, 0)


def test_run_out_per_kind_independent():
    waits = {"echo": (4, 4), "send_echo": (9, 2), "dispatcher": (7, 1)}
    stdout = ("sound on: own clock cpf=1 test=none\n"
              + seam_run_lines("echo", 4) + seam_run_lines("send_echo", 2)
              + "sound-wait-ran-out kind=dispatcher own_frame=40 send=3 port=0 want=00 "
                "seen=aa,bb,cc,dd used=200000\n"
              + summary_with_waits(waits) + "\n")
    got = check_run(stdout, stdout, feeder_report(waits, test="none"))
    assert got["send_echo"] == (2, 2, 2) and got["dispatcher"] == (1, 1, 1) and got["echo"] == (4, 4, 4)


# ---------------------------------------------------------------- the failures each control needs

def test_dropped_lines_break_the_check_n1():
    """(n1's law): a feeder whose run-out print is missing shows lines < the summary's ran_out."""
    stdout, play, feeder = consistent_seam_run(lines=3)
    printed_less = stdout.replace(seam_run_lines("echo", 3), seam_run_lines("echo", 2))
    with pytest.raises(AssertionError, match=r"kind echo: 2 run-out lines but the play summary's ran_out is 3"):
        check_run(printed_less, play, feeder, seam_kind="echo")
    all_gone = stdout.replace(seam_run_lines("echo", 3), "")
    with pytest.raises(AssertionError, match=r"kind echo: 0 run-out lines"):
        check_run(all_gone, play, feeder, seam_kind="echo")


def test_play_summary_disagreeing_with_feeder_fails():
    stdout, play, feeder = consistent_seam_run()
    other = feeder_report({"echo": (3, 2)})
    with pytest.raises(AssertionError, match=r"kind echo: play summary \(3, 3\) != feeder summary \(3, 2\)"):
        check_run(stdout, play, other, seam_kind="echo")


def test_seam_run_without_ran_out_fails():
    stdout, play, feeder = consistent_seam_run(lines=0)
    with pytest.raises(AssertionError, match=r"seam run: ran_out for the seamed kind echo is 0"):
        check_run(stdout, play, feeder, seam_kind="echo")


def test_master_summary_refused_by_name_n3():
    """(n3): master 5b7f048's play summary carries no wait counts; the check refuses, naming the field."""
    with pytest.raises(AssertionError, match=r"no sound_waits field"):
        check_run("sound on: own clock cpf=1 test=none\n" + MASTER_SUMMARY + "\n",
                  MASTER_SUMMARY, feeder_report({}))
    with pytest.raises(SummaryRefused, match=r"^play summary has no wait counts \(no sound_waits field\)$"):
        play_waits(MASTER_SUMMARY)


def test_sound_waits_off_summary_is_legal_with_zero_lines():
    line = summary_with_waits({})
    words = dict(t.split("=", 1) for t in line.split()[1:] if "=" in t)
    words["sound_waits"] = "off"
    for kind in KINDS:
        words.pop("waits_%s_taken" % kind)
        words.pop("waits_%s_ran_out" % kind)
    off_line = " ".join(["play-scene"] + ["%s=%s" % kv for kv in words.items()])
    stdout = "sound off: no capture (NATIVE_AUDIO_SCHEDULE unset)\n" + off_line + "\n"
    got = check_run(stdout, off_line, None)
    assert got["echo"] == (0, 0, None)


def test_summary_missing_one_kind_refused_by_name():
    line = summary_with_waits({"echo": (1, 1)})
    line = line.replace(" waits_echo_ran_out=1", "")
    with pytest.raises(SummaryRefused, match=r"misses waits_echo_ran_out"):
        play_waits(line)


# ---------------------------------------------------------------- the seam and the refusals

def test_sound_on_line_names_the_seam():
    stdout, _p, _f = consistent_seam_run()
    assert "test=starve=echo" in sound_on_line(stdout)


def test_starve_unknown_kind_refused_by_name_n2():
    """(n2): `starve=<unknown kind>` is refused by name; a run without the refusal line is caught."""
    out = ("sound off: test switch unknown wait kind: starve=bogus\n"
           "play: sound off: the feeder turned the chip off (its own line above)\n")
    assert starve_refusal(out) == "starve=bogus"
    assert starve_refusal("sound on: own clock cpf=1 test=starve=echo\n") is None


def test_old_seam_keeps_its_play_refusal_n2():
    """(n2): one of the feeder's older seams (here drop_send) is still refused in play."""
    out = ("sound off: test switch own tests require the measure path\n"
           "play: sound off: the feeder turned the chip off (its own line above)\n")
    ln = measure_refusal(out)
    assert ln == "sound off: test switch own tests require the measure path"
    assert measure_refusal("sound on: own clock cpf=1 test=starve=echo\n") is None


def test_refusals_absent_are_reported_absent():
    """A refusal check that finds nothing must say so — a silent pass would green an unrefused seam."""
    quiet = "sound on: own clock cpf=1 test=none\nplay-scene status=playing frames=1 end=none reason=none\n"
    assert starve_refusal(quiet) is None and measure_refusal(quiet) is None


# ---------------------------------------------------------------- the line form is fixed

def test_runout_line_form_is_the_documented_one():
    m = RUNOUT.match("sound-wait-ran-out kind=echo own_frame=289 send=12 port=2 want=05 "
                     "seen=aa,bb,05,00 used=200000")
    assert m and m.groups() == ("echo", "289", "12", "2", "05", "aa,bb,05,00", "200000")
    # a stopped chip's wait can run out under budget; the form carries the instructions actually used
    m = RUNOUT.match("sound-wait-ran-out kind=handshake own_frame=2 send=-1 port=0 want=07 "
                     "seen=00,00,00,00 used=17")
    assert m and int(m.group(3)) == -1 and int(m.group(7)) == 17


def test_runout_lines_of_unknown_kind_are_refused():
    with pytest.raises(AssertionError, match="unknown kind"):
        count_runout_lines("sound-wait-ran-out kind=nosuch own_frame=1 send=0 port=0 want=00 "
                           "seen=00,00,00,00 used=1\n")
