#!/usr/bin/env python3
"""Tests for native/audio/web (port-117) — synthetic content only.

No browser, no godot, no capture, no library: these tests pin the web-chip tool's own laws on synthetic captures,
schedules and console logs (the pattern of audio/chipref/test_chipref.py). The full browser battery is
native/audio/web/README.md's run, not a unit test.

    python3 native/audio/web/test_webchip.py
"""
import os
import struct
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import webchip  # noqa: E402

HDR = webchip.HDR
RAM = webchip.RAM
DSP_LEN = webchip.DSP_LEN
FAILED = []


def check(name, cond, detail=""):
    print("%-52s %s%s" % (name, "ok" if cond else "FAILED", "" if cond else "  " + str(detail)[:200]))
    if not cond:
        FAILED.append(name)


def synth_capture(d, points=((0, 0), (1, 40), (2, 80)), writes=((0, 0, 2, 0x11), (1, 20, 3, 0x22), (2, 60, 0, 0x33)),
                  samples=(0, 3, 7), pcm=b"\x01\x02\x03\x04" * 7, j_of=lambda row: 1):
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "ports.txt"), "w") as fh:
        per_port = [0, 0, 0, 0]
        for f, n, p, v in writes:
            fh.write("w %d %d %d %d %d %x\n" % (f, n, n, j_of((f, n, p, v)), p, v))
            per_port[p] += 1
        for f, c in points:
            fh.write("p %d %d\n" % (f, c))
        fh.write("eof writes0=%d writes1=%d writes2=%d writes3=%d points=%d\n"
                 % (per_port[0], per_port[1], per_port[2], per_port[3], len(points)))
    with open(os.path.join(d, "points.bin"), "wb") as fh:
        for f, c in points:
            smp = bytes(range(3))
            body = smp + b"\xAA" * RAM + b"\x55" * 8 + b"\xBB" * 640
            fh.write(HDR.pack(b"CRPT", f, c, len(smp), DSP_LEN) + body)
    with open(os.path.join(d, "samples.bin"), "wb") as fh:
        fh.write(pcm)
    with open(os.path.join(d, "samples.bin.idx"), "w") as fh:
        for (f, _c), s in zip(points, samples):
            fh.write("s %d %d\n" % (f, s))
    return d


def refused(fn):
    try:
        fn()
    except webchip.Refused as exc:
        return str(exc)
    return None


def test_read_capture():
    with tempfile.TemporaryDirectory() as tmp:
        cap = webchip.read_capture(synth_capture(tmp + "/cap"))
        check("read_capture happy: points", cap["points"] == [(0, 0), (1, 40), (2, 80)], cap["points"])
        check("read_capture happy: writes keep value", cap["writes"][0] == (0, 0, 2, 0x11), cap["writes"])
        check("read_capture happy: counts", cap["counts"] == [0, 3, 7], cap["counts"])
        check("read_capture happy: pairs", cap["pairs"] == 7, cap["pairs"])
        import hashlib
        want = hashlib.md5(b"\xAA" * RAM + b"\xBB" * 128).hexdigest()
        check("read_capture happy: deciding-pair md5", cap["ref_md5"] == [want] * 3, cap["ref_md5"][0])
        check("read_capture happy: pcm md5", cap["pcm_md5"] == hashlib.md5(b"\x01\x02\x03\x04" * 7).hexdigest())

        why = refused(lambda: webchip.read_capture(tmp + "/cap-j2"))
        synth_capture(tmp + "/cap-j2", j_of=lambda row: 2)
        why = refused(lambda: webchip.read_capture(tmp + "/cap-j2"))
        check("read_capture refuses J != 1", why is not None and "J=2" in why, why)

        synth_capture(tmp + "/cap-trunc")
        with open(tmp + "/cap-trunc/points.bin", "r+b") as fh:
            fh.truncate(os.path.getsize(tmp + "/cap-trunc/points.bin") - 100)
        why = refused(lambda: webchip.read_capture(tmp + "/cap-trunc"))
        check("read_capture refuses truncated points.bin", why is not None and "truncated" in why, why)

        synth_capture(tmp + "/cap-idx")
        with open(tmp + "/cap-idx/samples.bin.idx", "w") as fh:
            fh.write("s 0 0\n")
        why = refused(lambda: webchip.read_capture(tmp + "/cap-idx"))
        check("read_capture refuses idx/points mismatch", why is not None and "rows" in why, why)

        synth_capture(tmp + "/cap-pcm")
        with open(tmp + "/cap-pcm/samples.bin", "wb") as fh:
            fh.write(b"\x00" * 4 * 5)
        why = refused(lambda: webchip.read_capture(tmp + "/cap-pcm"))
        check("read_capture refuses samples/last-count mismatch", why is not None and "pairs" in why, why)

        synth_capture(tmp + "/cap-nos")
        os.remove(tmp + "/cap-nos/samples.bin")
        why = refused(lambda: webchip.read_capture(tmp + "/cap-nos"))
        check("read_capture refuses missing samples.bin", why is not None and "samples.bin" in why, why)


def test_schedule():
    with tempfile.TemporaryDirectory() as tmp:
        cap = {"writes": [(1, 20, 3, 0x22), (2, 60, 0, 0x33)], "points": [(0, 0), (1, 40), (2, 80)]}
        path = os.path.join(tmp, "s.txt")
        webchip.write_schedule(path, cap["writes"], cap["points"])
        rows = open(path).read().splitlines()
        check("schedule header", rows[0] == webchip.SCHEDULE_HEADER, rows[:1])
        check("schedule stream order (point before later writes)",
              rows[1:5] == ["p 0 0", "w 1 20 3 34", "p 1 40", "w 2 60 0 51"], rows[1:5])
        check("schedule end row", rows[-1] == "end writes=2 points=3", rows[-1])
        # the write of instruction 0 lands at boundary 0 too (max(N,1)-1): it precedes the point at 0? No —
        # the point at boundary 0 is taken first (completed <= land): a write with N=0 lands at 1-1=0, and the
        # rule emits the point at 0 before writes landing after it; a write AT 0 lands inside instruction 1,
        # after the boundary-0 point. Re-check with N=0:
        cap0 = {"writes": [(0, 0, 2, 0x11)], "points": [(0, 0)]}
        webchip.write_schedule(path, cap0["writes"], cap0["points"])
        check("schedule N=0 lands after the boundary-0 point",
              open(path).read().splitlines()[1:3] == ["p 0 0", "w 0 0 2 17"], open(path).read().splitlines()[1:3])


def synth_scene_text(points=((0, 0, "a" * 32), (1, 40, "b" * 32), (2, 80, "c" * 32)), counts=None,
                     pairs=7, pcm="d" * 32, done=True, refused_line=None):
    lines = ["log: webchip scene up writes=2 points=3 test=none"]
    for f, c, m in points:
        lines.append("log: webchip point frame=%d completed=%d md5=%s" % (f, c, m))
    if counts is None:
        counts = [0, 3, 7]
    chunk = 2
    parts = (len(counts) + chunk - 1) // chunk
    for j in range(parts):
        row = ",".join(str(c) for c in counts[j * chunk:(j + 1) * chunk])
        lines.append("log: webchip tap-counts part=%d/%d counts=%s" % (j + 1, parts, row))
    lines.append("log: webchip tap points=%d pairs=%d md5=%s" % (len(counts), pairs, pcm))
    if done:
        lines.append("log: webchip done points=3 completed=80 instructions=80 run_ms=12 pushed=7 pending=0")
    if refused_line:
        lines.append("log: webchip REFUSED " + refused_line)
    lines.append("log: driver done=true console_errors=1 page_errors=0 wall_s=9.5")
    return "\n".join(lines) + "\n"


def test_parse_and_judge():
    cap = webchip.read_capture(synth_capture(os.path.join(tempfile.mkdtemp(), "cap")))
    scene = webchip.parse_scene(synth_scene_text())
    check("parse: points", scene["points"] == [(0, 0, "a" * 32), (1, 40, "b" * 32), (2, 80, "c" * 32)],
          scene["points"])
    check("parse: chunked counts reassemble", scene["counts"] == [0, 3, 7], scene["counts"])
    check("parse: tap md5/pairs", scene["pairs"] == 7 and scene["pcm_md5"] == "d" * 32)
    check("parse: done fields", scene["done"]["instructions"] == "80" and scene["done"]["run_ms"] == "12")
    check("parse: driver fields", scene["driver"]["console_errors"] == "1")

    import hashlib
    good = hashlib.md5(b"\xAA" * RAM + b"\xBB" * 128).hexdigest()
    pts = ((0, 0, good), (1, 40, good), (2, 80, good))
    v = webchip.judge(webchip.parse_scene(synth_scene_text(points=pts, pcm=cap["pcm_md5"])), cap, "threads")
    check("judge: all equal", (v["equal_prefix"], v["first_diff_frame"], v["pcm_equal"]) == (2, "none", "yes"), v)
    check("judge: points counts the frame-0 point", v["points"] == 3, v)
    v = webchip.judge(webchip.parse_scene(synth_scene_text(points=((0, 0, good), (1, 40, "x" * 32),
                                                                 (2, 80, good)))), cap, "threads")
    check("judge: mid diff stops the prefix", (v["equal_prefix"], v["first_diff_frame"]) == (0, 1), v)
    v = webchip.judge(webchip.parse_scene(synth_scene_text(points=((0, 0, "x" * 32), (1, 40, good),
                                                                 (2, 80, good)))), cap, "threads")
    check("judge: frame-0 diff zeroes the prefix", (v["equal_prefix"], v["first_diff_frame"]) == (0, 0), v)
    v = webchip.judge(webchip.parse_scene(synth_scene_text(points=pts[:2], counts=[0, 3])), cap, "threads")
    check("judge: missing tail counts as diff", (v["first_diff_frame"], v["pcm_equal"]) == (2, "no"), v)
    v = webchip.judge(webchip.parse_scene(synth_scene_text(points=pts, counts=[0, 3, 6])), cap, "threads")
    check("judge: one dropped pair flips pcm (counts)", v["pcm_equal"] == "no", v)
    v = webchip.judge(webchip.parse_scene(synth_scene_text(points=pts, pcm="e" * 32)), cap, "threads")
    check("judge: pcm md5 mismatch flips pcm", v["pcm_equal"] == "no", v)
    scene = webchip.parse_scene(synth_scene_text(refused_line="loader: extension not built (x missing)"))
    check("parse: the loader's named reason surfaces", scene["refused"] == "loader: extension not built (x missing)",
          scene["refused"])


def test_build_refusals():
    """build.sh --web names the em++ law: missing, and not 4.0.20. The script must refuse before any build."""
    build = os.path.join(webchip.REPO, "audio", "godot-host", "build.sh")
    with tempfile.TemporaryDirectory() as tmp:
        env = dict(os.environ)
        env["PATH"] = tmp + ":" + os.environ["PATH"]  # no em++ anywhere here unless faked below
        env.pop("EMSDK", None)
        p = subprocess.run(["bash", build, "--web", "nothreads"], env=env, capture_output=True, text=True,
                           cwd=tempfile.mkdtemp())
        out = p.stdout + p.stderr
        check("build.sh --web refuses without em++",
              p.returncode == 2 and "REFUSED" in out and "em++" in out, out.strip().splitlines()[-1:])
        fake = os.path.join(tmp, "em++")
        with open(fake, "w") as fh:
            fh.write("#!/bin/sh\necho 'emcc (Emscripten gcc/clang-like replacement) 3.1.47 (x)'\n")
        os.chmod(fake, 0o755)
        p = subprocess.run(["bash", build, "--web", "nothreads"], env=env, capture_output=True, text=True,
                           cwd=tempfile.mkdtemp())
        out = p.stdout + p.stderr
        check("build.sh --web refuses emcc != 4.0.20",
              p.returncode == 2 and "REFUSED" in out and "4.0.20" in out, out.strip().splitlines()[-1:])


def main():
    test_read_capture()
    test_schedule()
    test_parse_and_judge()
    test_build_refusals()
    print("\n%s" % ("ALL OK" if not FAILED else "FAILED: %s" % ", ".join(FAILED)))
    return 1 if FAILED else 0


if __name__ == "__main__":
    sys.exit(main())
