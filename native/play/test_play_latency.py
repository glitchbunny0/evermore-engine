"""test_play_latency.py — port-102: the play-mode press report (play.gd NATIVE_PLAY_PAD_REPORT) on one clock, and its
a3 judge. Synthetic data only (no ROM, no tape, no cartridge value).

  ~/.local/bin/pytest native/play/test_play_latency.py --basetemp=/tmp/port102-play-latency
  python3 native/play/test_play_latency.py judge REPORT [--max 6] [--min-presses 10] [--from F]

The report (one line per press) names, on the display-frame clock: the frame drawn when the key was sent
(issued_at_drawn), the label b of the first NMI that read the button (runner.gd nmi_label: boundary b precedes NMI b)
and the display frame of the picture that NMI made (picture_drawn_at = b + 1; 40-demo draws record b at frame b + 1
or stops by name), and latency_frames = picture_drawn_at - issued_at_drawn. A press no NMI read is listed with
read=no (never dropped). The judge passes when every press issued at or after --from was read and its latency is
at most --max display frames, with at least --min-presses such presses.
"""
import argparse
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
NATIVE = os.path.dirname(HERE)

LINE = re.compile(r"^press (\S+) frame=(-?\d+) issued_at_drawn=(-?\d+) released_at_drawn=(-?\d+) read=(yes|no) "
                  r"first_read_nmi_label=(-?\d+) picture_drawn_at=(-?\d+) latency_frames=(-?\d+) "
                  r"first_read_nmi_n=(-?\d+) tape_clock_nmi_frame=(-?\d+)$")
KEYS = ("button", "frame", "issued", "released", "read", "label", "picture", "latency", "n", "tape_frame")


def parse(text):
    """the press rows of a report (dicts); the head line's fields under key 'head'"""
    rows, head = [], {}
    for ln in text.splitlines():
        ln = ln.strip()
        if ln.startswith("play pad "):
            head = dict(kv.split("=", 1) for kv in ln.split()[2:] if "=" in kv)
            continue
        m = LINE.match(ln)
        if m:
            r = dict(zip(KEYS, m.groups()))
            for k in KEYS:
                if k not in ("button", "read"):
                    r[k] = int(r[k])
            r["read"] = r["read"] == "yes"
            rows.append(r)
    return rows, head


def judge(text, max_latency=6, min_presses=10, from_frame=0):
    """(ok, lines): every press issued at or after from_frame read, picture within max_latency display frames"""
    rows, head = parse(text)
    out, bad = [], 0
    scoped = [r for r in rows if r["frame"] >= from_frame]
    for r in rows:
        inside = r["frame"] >= from_frame
        cons = r["read"] and r["picture"] == r["label"] + 1 and r["latency"] == r["picture"] - r["issued"]
        ok = (not inside) or (r["read"] and cons and r["issued"] >= 0 and 0 <= r["latency"] <= max_latency)
        bad += 0 if ok else 1
        out.append("press %s frame=%d issued=%d read=%s picture=%d latency=%d scoped=%s ok=%s" % (
            r["button"], r["frame"], r["issued"], "yes" if r["read"] else "no", r["picture"], r["latency"],
            "yes" if inside else "no", "yes" if ok else "no"))
    lat = sorted(r["latency"] for r in scoped if r["read"])
    held = [r for r in scoped if r["released"] - r["issued"] >= 40]
    ok = bad == 0 and len(scoped) >= min_presses and head.get("stop", "none") == "none" and len(held) >= 1
    out.append("a3 %s presses=%d scoped=%d failing=%d held40=%d latency_min=%s latency_max=%s max_allowed=%d stop=%s" % (
        "PASS" if ok else "FAIL", len(rows), len(scoped), bad, len(held), lat[0] if lat else "none",
        lat[-1] if lat else "none", max_latency, head.get("stop", "none")))
    return ok, out


def _row(button, frame, issued, released, label, n=0, tape=0):
    pic = label + 1 if label >= 0 else -1
    lat = pic - issued if label >= 0 else -1
    return ("press %s frame=%d issued_at_drawn=%d released_at_drawn=%d read=%s first_read_nmi_label=%d "
            "picture_drawn_at=%d latency_frames=%d first_read_nmi_n=%d tape_clock_nmi_frame=%d") % (
        button, frame, issued, released, "yes" if label >= 0 else "no", label, pic, lat, n, tape)


HEAD = "play pad mode=live source_reads=10 nonzero=5 presses=%d clock=display_frame stop=%s"


def _report(lags, stop="none", hold_at=5, unread_inside=False):
    rows = [_row("Start", 100, 100, 106, -1)]                 # a press inside the load: listed, never read
    f = 300
    for i, lag in enumerate(lags):
        rel = f + (40 if i == hold_at else 6)
        rows.append(_row("B", f, f, rel, -1 if (unread_inside and i == 0) else f + lag - 1))
        f += 50
    return "\n".join([HEAD % (len(rows), stop)] + rows) + "\n"


def test_play_report_text():
    """play.gd writes the report on the display clock from the runner's nmi_label; a stop ends play mode by name"""
    src = open(os.path.join(HERE, "play.gd")).read()
    assert "p.first_read_label = ChainRunner.nmi_label" in src
    assert "var pic := int(p.first_read_label) + 1 if read else -1" in src
    assert "var lat := pic - int(p.issued) if read and int(p.issued) >= 0 else -1" in src
    assert 'picture_drawn_at=%d latency_frames=%d' in src and 'read=%s' in src
    assert 'str(DemoState.demo.get("stop", "")) != ""' in src and '_finish("stop")' in src
    assert 'get_tree().quit(3 if reason == "stop" else 0)' in src
    run = open(os.path.join(NATIVE, "engine", "chain", "runner.gd")).read()
    assert "static var nmi_label := -1" in run
    i = run.index("nmi_label = blabel")
    assert i < run.index("var taken = on_bnd.call(blabel, im.duplicate(), ev)") and run.index("func bemit(") < i


def test_report_line_matches_play_format():
    """the judge's line pattern equals the format play.gd writes (field order and names)"""
    src = open(os.path.join(HERE, "play.gd")).read()
    fmt = re.search(r'rows\.append\(\("(press [^"]+) "\s*\+\s*"([^"]+)"\)', src)
    assert fmt, "play.gd's press row format moved"
    line = (fmt.group(1) + " " + fmt.group(2)).replace("%s", "X").replace("%d", "1")
    line = line.replace("read=X", "read=yes")
    assert LINE.match(line), line


def test_judge_pass_and_fail():
    ok, out = judge(_report([3] * 10), from_frame=200)
    assert ok and out[-1].startswith("a3 PASS presses=11 scoped=10 failing=0 held40=1 latency_min=3 latency_max=3")
    # master's lead (17..21) fails
    ok, out = judge(_report([17, 20, 21, 21, 21, 21, 21, 21, 21, 21]), from_frame=200)
    assert not ok and "failing=10" in out[-1]
    # one press over the bound fails; exactly the bound passes
    assert not judge(_report([3] * 9 + [7]), from_frame=200)[0]
    assert judge(_report([3] * 9 + [6]), from_frame=200)[0]
    # an unread press inside the scope fails; the unread press inside the load (before --from) is listed only
    ok, out = judge(_report([3] * 10, unread_inside=True), from_frame=200)
    assert not ok and any("read=no" in ln and "scoped=yes ok=no" in ln for ln in out)
    assert any(ln.startswith("press Start frame=100") and "scoped=no" in ln for ln in judge(_report([3] * 10), from_frame=200)[1])
    # too few presses, no 40-frame hold, or a stop: FAIL
    assert not judge(_report([3] * 9), from_frame=200)[0]
    assert not judge(_report([3] * 10, hold_at=-1), from_frame=200)[0]
    assert not judge(_report([3] * 10, stop="row-late"), from_frame=200)[0]


def main(argv):
    ap = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    j = sub.add_parser("judge")
    j.add_argument("report")
    j.add_argument("--max", type=int, default=6)
    j.add_argument("--min-presses", type=int, default=10)
    j.add_argument("--from", dest="from_frame", type=int, default=0)
    a = ap.parse_args(argv)
    ok, out = judge(open(a.report).read(), a.max, a.min_presses, a.from_frame)
    print("\n".join(out))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
