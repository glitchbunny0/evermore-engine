#!/usr/bin/env python3
"""native/audio/audible.py — the audible value: the sound chip inside the port's own run, fed live by the engine,
against the original's chip at every frame (mission port-086, charter G2 milestone 4).

    audible.py --capture DIR [--ipl FILE] [--out DIR]
               [--test-change I] [--test-suppress I] [--test-dsp-slow]

DIR is a chip capture (audio/chipref/chipref.sh capture: `ports.txt` + `points.bin`, the original's chip at one
point per frame). The tool

1. checks the capture (every row readable, every write with J == 1, positions and points in order, the `eof` totals
   equal to the rows, `points.bin` whole and naming the same points), the IPL and the built extension
   (native/audio/bin/, audio/godot-host/build.sh); any of them missing or malformed: `REFUSED <reason>`, exit 2;
2. writes the positions-only schedule (`w <frame> <N>`, `p <frame> <completed>`: no recorded value, no port);
3. runs the port's measure run, `native/poweron/measure.py --json --frames 6581` (unchanged), with the feeder on
   through the environment only (NATIVE_AUDIO_*): inside the runner's Godot process native/audio/feeder.gd powers one
   chip and lands the engine's i-th delivered byte at the capture's i-th write position, writing one CRPT point record
   per comparison point from that chip;
4. checks that the judged records are the feeder's (their md5 equals the md5 the feeder printed in the run), judges
   them with audio/chipref/chipref_compare.py and prints

    audible frames=<n> equal_prefix=<n> first_diff_frame=<f|none> delivered=<d> recorded=<r> extra=<e> missing=<m> stopped=<frame|none>

   exit 0 only when equal_prefix == frames == 6581, delivered == recorded, extra == missing == 0 and stopped=none;
   exit 1 otherwise (and when the run or the judge fails: `FAILED <reason>`).

The IPL: --ipl FILE, else the true 64 bytes read by audio/chipref/chipref_ipl.py from the oracle source tree
($BSNES_SRC, default ~/tools/src/bsnes; the bytes chipref.sh's `ipl` writes). The test switch (--test-*) alters the
LIVE delivery inside the run (a byte changed, a delivery suppressed, the DSP's one-clock mode); it is off unless
named and every run that uses it prints an `audible test-switch` line first.

Everything the run writes goes to --out (default: a new directory under $TMPDIR): schedule.txt, ipl.rom,
points.bin (the feeder's records), feeder.txt (its summary line), measure.json/.err, judge.txt/.table/.json. The
capture is cartridge-derived: keep it and --out outside every repo (C1). The measure's ~450 MB frame stream is
deleted after the run.
"""
import argparse
import hashlib
import json
import os
import struct
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
MEASURE = os.path.join(REPO, "native", "poweron", "measure.py")
COMPARE = os.path.join(REPO, "audio", "chipref", "chipref_compare.py")
CHIPREF = os.path.join(REPO, "audio", "chipref")
LIBRARY = os.path.join(HERE, "bin", "libsoe_audio.linux.template_debug.x86_64.so")
FRAMES = 6581
HDR = struct.Struct("<4sIQII")
DSP_LEN = 65536 + 8 + 640
EXIT_OK, EXIT_DIFF, EXIT_REFUSED = 0, 1, 2


class Refused(Exception):
    pass


def read_capture(cap):
    """the capture's write positions and comparison points, checked; Refused on anything missing or malformed"""
    ports = os.path.join(cap, "ports.txt")
    pbin = os.path.join(cap, "points.bin")
    if not os.path.isdir(cap):
        raise Refused("capture: no directory %s" % cap)
    for p in (ports, pbin):
        if not os.path.isfile(p):
            raise Refused("capture: %s missing" % os.path.basename(p))
    writes, points, eof = [], [], None
    per_port = [0, 0, 0, 0]
    with open(ports) as fh:
        for no, line in enumerate(fh, 1):
            t = line.split()
            if not t:
                continue
            if eof is not None:
                raise Refused("capture: ports.txt has rows after eof (line %d)" % no)
            try:
                if t[0] == "w":
                    if len(t) != 7:
                        raise ValueError
                    f, n, _k, j, port, value = int(t[1]), int(t[2]), int(t[3]), int(t[4]), int(t[5]), int(t[6], 16)
                    if not (0 <= port <= 3 and 0 <= value <= 255):
                        raise ValueError
                    if n >= 1 and j != 1:
                        raise Refused("capture: ports.txt line %d: J=%d (the landing law needs J == 1)" % (no, j))
                    if writes and n < writes[-1][1]:
                        raise Refused("capture: ports.txt line %d: write positions out of order" % no)
                    writes.append((f, n))
                    per_port[port] += 1
                elif t[0] == "p":
                    if len(t) != 3:
                        raise ValueError
                    f, c = int(t[1]), int(t[2])
                    if points and c < points[-1][1]:
                        raise Refused("capture: ports.txt line %d: points out of order" % no)
                    points.append((f, c))
                elif t[0] == "eof":
                    eof = dict(kv.split("=", 1) for kv in t[1:])
                else:
                    raise ValueError
            except Refused:
                raise
            except (ValueError, IndexError):
                raise Refused("capture: ports.txt line %d unreadable" % no)
    if eof is None:
        raise Refused("capture: ports.txt has no eof row (truncated)")
    try:
        want = [int(eof["writes%d" % k]) for k in range(4)] + [int(eof["points"])]
    except (KeyError, ValueError):
        raise Refused("capture: ports.txt eof row unreadable")
    if want != per_port + [len(points)]:
        raise Refused("capture: ports.txt eof totals %s differ from its rows %s (truncated)"
                      % (want, per_port + [len(points)]))
    if not points:
        raise Refused("capture: no comparison points")
    size = os.path.getsize(pbin)
    k = 0
    with open(pbin, "rb") as fh:
        pos = 0
        while pos < size:
            h = fh.read(HDR.size)
            if len(h) != HDR.size:
                raise Refused("capture: points.bin truncated (record %d header)" % k)
            magic, f, c, sl, dl = HDR.unpack(h)
            if magic != b"CRPT" or dl != DSP_LEN:
                raise Refused("capture: points.bin record %d malformed" % k)
            if k >= len(points) or (f, c) != points[k]:
                raise Refused("capture: points.bin record %d (frame %d) is not the ports.txt point" % (k, f))
            pos += HDR.size + sl + dl
            if pos > size:
                raise Refused("capture: points.bin truncated (record %d body)" % k)
            fh.seek(pos)
            k += 1
    if k != len(points):
        raise Refused("capture: points.bin has %d records, ports.txt %d points (truncated)" % (k, len(points)))
    return writes, points


def get_ipl(path, out):
    """the 64 IPL bytes: --ipl FILE, else audio/chipref/chipref_ipl.py on the oracle source tree"""
    if path:
        if not os.path.isfile(path):
            raise Refused("ipl: %s missing" % path)
        ipl, source = open(path, "rb").read(), path
    else:
        src = os.path.expanduser(os.environ.get("BSNES_SRC") or "~/tools/src/bsnes")
        res = os.path.join(src, "bsnes", "target-libretro", "resources.hpp")
        if not os.path.isfile(res):
            raise Refused("ipl: no --ipl and no oracle source at %s" % res)
        sys.path.insert(0, CHIPREF)
        try:
            import chipref_ipl
            ipl = chipref_ipl.parse_resources(res)
        except SystemExit as exc:
            raise Refused("ipl: %s" % exc)
        finally:
            sys.path.remove(CHIPREF)
        alt = os.path.join(src, "bsnes", "target-bsnes", "resource", "system", "ipl.rom")
        if os.path.isfile(alt) and open(alt, "rb").read() != ipl:
            raise Refused("ipl: resources.hpp and system/ipl.rom differ")
        source = res
    if len(ipl) != 64:
        raise Refused("ipl: %d bytes, not 64" % len(ipl))
    if ipl[62:64] != b"\xc0\xff":
        raise Refused("ipl: reset vector %02X%02X is not FFC0" % (ipl[63], ipl[62]))
    with open(out, "wb") as fh:
        fh.write(ipl)
    return source, hashlib.md5(ipl).hexdigest()


def write_schedule(path, writes, points):
    """the positions-only schedule the feeder reads (native/audio/feeder.gd): `w <frame> <N>`, `p <frame> <completed>`
    in stream order (also used by native/play/movie.py)"""
    with open(path, "w") as fh:
        fh.write("audible-schedule 1\n")
        wi = pi = 0
        # stream order by position: a point at boundary c comes before the writes that land after it
        while wi < len(writes) or pi < len(points):
            if pi < len(points) and (wi >= len(writes) or points[pi][1] <= max(writes[wi][1], 1) - 1):
                fh.write("p %d %d\n" % points[pi])
                pi += 1
            else:
                fh.write("w %d %d\n" % writes[wi])
                wi += 1
        fh.write("end writes=%d points=%d\n" % (len(writes), len(points)))


def md5_file(path):
    h = hashlib.md5()
    with open(path, "rb") as fh:
        for block in iter(lambda: fh.read(1 << 22), b""):
            h.update(block)
    return h.hexdigest()


def summary_fields(line):
    return dict(kv.split("=", 1) for kv in line.split()[1:] if "=" in kv)


def main(argv=None):
    ap = argparse.ArgumentParser(prog="audible.py", description=__doc__.split("\n")[0])
    ap.add_argument("--capture", required=True)
    ap.add_argument("--ipl", default=None)
    ap.add_argument("--out", default=None)
    ap.add_argument("--test-change", type=int, default=None, help="test switch: deliver engine byte I changed")
    ap.add_argument("--test-suppress", type=int, default=None, help="test switch: never deliver engine byte I")
    ap.add_argument("--test-dsp-slow", action="store_true", help="test switch: the DSP's one-clock mode")
    args = ap.parse_args(argv)

    out = os.path.abspath(args.out) if args.out else tempfile.mkdtemp(prefix="audible-", dir=os.environ.get("TMPDIR"))
    os.makedirs(out, exist_ok=True)
    try:
        writes, points = read_capture(os.path.abspath(args.capture))
        ipl_source, ipl_md5 = get_ipl(args.ipl, os.path.join(out, "ipl.rom"))
        if not os.path.isfile(LIBRARY):
            raise Refused("extension: %s missing (build it with audio/godot-host/build.sh)" % LIBRARY)
    except Refused as exc:
        print("REFUSED %s" % exc)
        return EXIT_REFUSED

    schedule = os.path.join(out, "schedule.txt")
    write_schedule(schedule, writes, points)

    test = []
    if args.test_change is not None:
        test.append("change=%d" % args.test_change)
    if args.test_suppress is not None:
        test.append("suppress=%d" % args.test_suppress)
    if args.test_dsp_slow:
        test.append("dsp_fast=0")
    if test:
        print("audible test-switch %s (the live delivery is altered: a negative control, never a measurement)"
              % ",".join(test))

    points_path = os.path.join(out, "points.bin")
    summary_path = os.path.join(out, "feeder.txt")
    for p in (points_path, summary_path):
        if os.path.exists(p):
            os.remove(p)
    tmp = os.path.join(out, "tmp")
    os.makedirs(tmp, exist_ok=True)
    env = dict(os.environ)
    env.update({"NATIVE_AUDIO_SCHEDULE": schedule, "NATIVE_AUDIO_IPL": os.path.join(out, "ipl.rom"),
                "NATIVE_AUDIO_POINTS": points_path, "NATIVE_AUDIO_SUMMARY": summary_path,
                "TMPDIR": tmp, "PYTHONDONTWRITEBYTECODE": "1"})
    env.pop("NATIVE_AUDIO_TEST", None)
    if test:
        env["NATIVE_AUDIO_TEST"] = ",".join(test)
    cmd = [sys.executable, "-B", MEASURE, "--json", "--frames", str(FRAMES)]
    t0 = time.time()
    with open(os.path.join(out, "measure.json"), "w") as mo, open(os.path.join(out, "measure.err"), "w") as me:
        rc = subprocess.run(cmd, cwd=REPO, env=env, stdout=mo, stderr=me, stdin=subprocess.DEVNULL).returncode
    wall = time.time() - t0
    for root, _dirs, files in os.walk(tmp):
        for name in files:
            if name == "frames.raw":
                os.remove(os.path.join(root, name))
    try:
        value = json.load(open(os.path.join(out, "measure.json"))).get("value")
    except (OSError, ValueError):
        value = None
    print("audible run measure_rc=%s frame_value=%s wall_s=%.1f out=%s ipl_md5=%s ipl_source=%s"
          % (rc, value, wall, out, ipl_md5, ipl_source))

    if not os.path.isfile(summary_path):
        print("FAILED the feeder wrote no summary (measure rc %s; see %s)" % (rc, os.path.join(out, "measure.err")))
        return EXIT_DIFF
    line = open(summary_path).read().strip()
    print("audible feeder %s" % line)
    fields = summary_fields(line)
    if fields.get("status") != "on":
        print("REFUSED sound off inside the run: %s" % fields.get("reason", "?").replace("_", " "))
        return EXIT_REFUSED
    if not os.path.isfile(points_path) or md5_file(points_path) != fields.get("points_md5"):
        print("FAILED the point records on disk are not the ones the feeder wrote (md5)")
        return EXIT_DIFF

    jp = os.path.join(out, "judge")
    j = subprocess.run([sys.executable, "-B", COMPARE, os.path.join(os.path.abspath(args.capture), "points.bin"),
                        points_path, "--table", jp + ".table", "--json", jp + ".json"],
                       capture_output=True, text=True)
    with open(jp + ".txt", "w") as fh:
        fh.write(j.stdout)
    for jl in j.stdout.splitlines():
        print("audible judge %s" % jl)
    if j.returncode not in (0, 1):
        print("FAILED judge rc %d" % j.returncode)
        return EXIT_DIFF
    jd = json.load(open(jp + ".json"))
    frames, prefix = int(jd["frames"]), int(jd["equal_prefix"])
    first = "none" if jd["first_diff"] is None else str(jd["first_diff"][0])
    delivered, recorded = int(fields["delivered"]), int(fields["recorded"])
    extra, missing, stopped = int(fields["extra"]), int(fields["missing"]), fields["stopped"]
    print("audible frames=%d equal_prefix=%d first_diff_frame=%s delivered=%d recorded=%d extra=%d missing=%d "
          "stopped=%s" % (frames, prefix, first, delivered, recorded, extra, missing, stopped))
    ok = (frames == FRAMES and prefix == FRAMES and delivered == recorded and extra == 0 and missing == 0
          and stopped == "none")
    return EXIT_OK if ok else EXIT_DIFF


if __name__ == "__main__":
    sys.exit(main())
