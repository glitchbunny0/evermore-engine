#!/usr/bin/env python3
"""webchip.py — the sound chip in the browser build, against the original's chip at every frame (port-117).

    webchip.py --capture DIR [--ipl FILE] [--variant threads|nothreads|both]
                [--flip I] [--tap-drop I] [--lib web|missing|linux]
                [--out DIR] [--timeout S] [--no-desktop] [--quiet-points]

DIR is a chip capture (audio/chipref/chipref.sh capture ... --chipref-samples DIR/samples.bin: ports.txt +
points.bin + samples.bin + samples.bin.idx, the original's chip at one point per frame). The tool

1. checks the capture (every row readable, every write with J == 1, positions and points in order, the eof totals
   equal to the rows, points.bin whole and naming the same points, samples.bin exactly the last point's pairs),
   the IPL, the export template of the variant, the built web library, godot, node, playwright-core and chromium;
   anything missing or malformed: `REFUSED <reason>`, exit 2;
2. makes a PRIVATE web export (under --out, default a new directory in $TMPDIR; never inside a repo) of the replay
   scene native/audio/web/replay.gd with the repo's own native/audio/soe_audio.gdextension + loader.gd, the web
   side module of the variant, the true IPL and the capture's recorded writes and points baked into the export's
   data (cartridge-derived: the export stays private, C1);
3. serves it (cross-origin isolation headers, so the threaded variant runs too), runs it in headless Chromium and
   captures the console. The scene powers the chip (true IPL, zero RAM, the oracle's fast DSP mode), lands each
   recorded write at its recorded instruction count (the port-081 landing law), runs whole instruction stretches
   between landings, prints one line per comparison point (frame, completed, md5 of APU RAM 64 KiB + the 128 DSP
   registers — the bytes chipref_compare.py decides on), drains the tap (armed before power) into a live
   AudioStreamGeneratorPlayback as the run goes and prints the pair count at every point's index plus the md5 of
   all pairs through the last point;
4. computes the same per-point md5s from the capture's points.bin and the PCM md5 + per-point counts from
   samples.bin / samples.bin.idx, judges, echoes the scene's per-point list and prints

    web-chip variant=<threads|nothreads> points=<n> equal_prefix=<n> first_diff_frame=<f|none> pcm_pairs=<p> pcm_equal=<yes|no>

   exit 0 only when every point and the PCM are equal (per-point md5s AND counts AND the PCM md5); 1 a difference
   or a failed run; 2 refused. The per-point lists also land in <out>/<variant>-scene-points.txt and
   <variant>-ref-points.txt (one `frame completed md5` row per point) for a byte-diff against an independent
   recomputation.

Test switches (off unless named; every run that uses one prints a `web-chip test-switch` line first):
--flip I (the I-th recorded write, counted from 0, delivered with its low bit flipped), --tap-drop I (the
extension's tap_test: tap pair I is taken but never pushed; default 1000000), --lib missing|linux (the export
without the web library, or the linux library under the web name) — the loader's named reason is the expected
outcome of the last one.

Diagnostics (printed, never blocking): browser wall per variant, the scene's instructions per second against the
same scene run headless on desktop (--no-desktop skips it), the godot --import core dump these minimal projects
are known for, the web playback-type warning, the browser's console error count.
"""
import argparse
import hashlib
import http.server
import importlib.util
import os
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
NATIVE_AUDIO = os.path.dirname(HERE)
REPO = os.path.dirname(os.path.dirname(NATIVE_AUDIO))
CHIPREF = os.path.join(REPO, "audio", "chipref")
HDR = struct.Struct("<4sIQII")
RAM = 65536
DSP_LEN = 65536 + 8 + 640
VARIANTS = ("threads", "nothreads")
TEMPLATES = {"threads": "web_dlink_release.zip", "nothreads": "web_dlink_nothreads_release.zip"}
WEB_LIB = {"threads": "libsoe_audio.web.template_release.wasm32.so",
           "nothreads": "libsoe_audio.web.template_release.wasm32.nothreads.so"}
LINUX_LIB = "libsoe_audio.linux.template_debug.x86_64.so"
CHROMIUM = os.environ.get("WEBCHIP_CHROMIUM",
                          os.path.expanduser("~/.cache/ms-playwright/chromium-1217/chrome-linux64/chrome"))
PLAYWRIGHT = os.environ.get(
    "WEBCHIP_PLAYWRIGHT",
    "~/.hermes/node/lib/node_modules/@askjo/camofox-browser/node_modules/playwright-core")
DRIVER = os.path.join(HERE, "browser_webchip.cjs")
EXIT_OK, EXIT_DIFF, EXIT_REFUSED = 0, 1, 2


class Refused(Exception):
    pass


def load_audible():
    spec = importlib.util.spec_from_file_location("audible", os.path.join(NATIVE_AUDIO, "audible.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def md5_bytes(data):
    return hashlib.md5(data).hexdigest()


# ---------------------------------------------------------------- the capture

def read_capture(cap):
    """the capture's writes (frame, N, port, value), points (frame, completed), per-point md5s of the deciding
    pair, the per-point sample counts, the PCM pair count and md5 — checked; Refused on anything malformed"""
    ports = os.path.join(cap, "ports.txt")
    pbin = os.path.join(cap, "points.bin")
    samples = os.path.join(cap, "samples.bin")
    sidx = os.path.join(cap, "samples.bin.idx")
    if not os.path.isdir(cap):
        raise Refused("capture: no directory %s" % cap)
    for p in (ports, pbin, samples, sidx):
        if not os.path.isfile(p):
            raise Refused("capture: %s missing (capture with --chipref-samples)" % os.path.basename(p))
    writes, points = [], []
    per_port = [0, 0, 0, 0]
    eof = None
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
                    writes.append((f, n, port, value))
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
    # the reference per-point md5s (the deciding pair: APU RAM + the 128 DSP registers)
    ref_md5, seen = [], []
    size = os.path.getsize(pbin)
    with open(pbin, "rb") as fh:
        pos = 0
        k = 0
        while pos < size:
            h = fh.read(HDR.size)
            if len(h) != HDR.size:
                raise Refused("capture: points.bin truncated (record %d header)" % k)
            magic, f, c, sl, dl = HDR.unpack(h)
            if magic != b"CRPT" or dl != DSP_LEN:
                raise Refused("capture: points.bin record %d malformed" % k)
            if k >= len(points) or (f, c) != points[k]:
                raise Refused("capture: points.bin record %d (frame %d) is not the ports.txt point" % (k, f))
            body = fh.read(sl + dl)
            if len(body) != sl + dl:
                raise Refused("capture: points.bin truncated (record %d body)" % k)
            ram = body[sl:sl + RAM]
            regs = body[sl + RAM + 8:sl + RAM + 8 + 128]
            ref_md5.append(md5_bytes(ram + regs))
            seen.append((f, c))
            pos += HDR.size + sl + dl
            k += 1
    if k != len(points):
        raise Refused("capture: points.bin has %d records, ports.txt %d points (truncated)" % (k, len(points)))
    # the reference PCM: per-point counts and the md5 of all pairs through the last point
    counts = []
    with open(sidx) as fh:
        for no, line in enumerate(fh, 1):
            t = line.split()
            if t and t[0] == "s":
                try:
                    counts.append((int(t[1]), int(t[2])))
                except (ValueError, IndexError):
                    raise Refused("capture: samples.bin.idx line %d unreadable" % no)
    if len(counts) != len(points) or any(counts[k][0] != points[k][0] for k in range(len(points))):
        raise Refused("capture: samples.bin.idx holds %d rows, points.bin %d points" % (len(counts), len(points)))
    data = open(samples, "rb").read()
    pairs = len(data) // 4
    last = counts[-1][1]
    if len(data) % 4 != 0 or pairs != last:
        raise Refused("capture: samples.bin holds %d pairs, the last point's index says %d" % (pairs, last))
    return {"writes": writes, "points": points, "ref_md5": ref_md5, "counts": [c for _f, c in counts],
            "pairs": pairs, "pcm_md5": md5_bytes(data)}


# ---------------------------------------------------------------- the private export

PROJECT_GODOT = """config_version=5

[application]

config/name="soe-webchip"
run/main_scene="res://audio/web/replay.tscn"
config/features=PackedStringArray("4.7")

[audio]

driver/enable_input=false
"""

EXPORT_PRESETS = """[preset.0]

name="Web"
platform="Web"
runnable=true
export_filter="all_resources"
include_filter="*.gd,*.rom,*.txt"
export_path="out/index.html"

[preset.0.options]

variant/extensions_support=true
variant/thread_support=%s
vram_texture_compression/for_desktop=true
html/export_icon=false
"""

SCHEDULE_HEADER = "webchip-replay 1"


def write_schedule(path, writes, points):
    """the replay schedule the scene reads: `w <frame> <N> <port> <value>` (values decimal), `p <frame>
    <completed>`, in stream order (a point at boundary c comes before the writes landing after it)"""
    with open(path, "w") as fh:
        fh.write(SCHEDULE_HEADER + "\n")
        wi = pi = 0
        while wi < len(writes) or pi < len(points):
            land = max(writes[wi][1], 1) - 1 if wi < len(writes) else None
            if pi < len(points) and (land is None or points[pi][1] <= land):
                fh.write("p %d %d\n" % points[pi])
                pi += 1
            else:
                f, n, port, value = writes[wi]
                fh.write("w %d %d %d %d\n" % (f, n, port, value))
                wi += 1
        fh.write("end writes=%d points=%d\n" % (len(writes), len(points)))


def build_project(proj, variant, cap, flip, tap_drop, lib_mode):
    """the private export project: the repo's manifest + loader + scene, the variant's web library, the baked
    capture data. lib_mode: web | missing (no library at all) | linux (the linux library under the web name)"""
    for sub in ("audio/bin", "audio/web", "data"):
        os.makedirs(os.path.join(proj, sub), exist_ok=True)
    shutil.copyfile(os.path.join(NATIVE_AUDIO, "soe_audio.gdextension"), os.path.join(proj, "audio",
                                                                                     "soe_audio.gdextension"))
    shutil.copyfile(os.path.join(NATIVE_AUDIO, "loader.gd"), os.path.join(proj, "audio", "loader.gd"))
    for name in ("replay.gd", "replay.tscn"):
        shutil.copyfile(os.path.join(HERE, name), os.path.join(proj, "audio", "web", name))
    if lib_mode != "missing":
        src = os.path.join(NATIVE_AUDIO, "bin", LINUX_LIB if lib_mode == "linux" else WEB_LIB[variant])
        if not os.path.isfile(src):
            raise Refused("library: %s missing (build it with audio/godot-host/build.sh --web)" % src)
        shutil.copyfile(src, os.path.join(proj, "audio", "bin", WEB_LIB[variant]))
    linux = os.path.join(NATIVE_AUDIO, "bin", LINUX_LIB)
    if os.path.isfile(linux):
        # the manifest's linux key resolves too (the web export ignores it; the same project then runs on desktop)
        shutil.copyfile(linux, os.path.join(proj, "audio", "bin", LINUX_LIB))
    write_schedule(os.path.join(proj, "data", "schedule.txt"), cap["writes"], cap["points"])
    shutil.copyfile(os.path.join(OUT_DIR, "ipl.rom"), os.path.join(proj, "data", "ipl.rom"))
    with open(os.path.join(proj, "data", "config.txt"), "w") as fh:
        fh.write("flip=%d\ntap_drop=%d\n" % (flip if flip is not None else -1,
                                             tap_drop if tap_drop is not None else -1))
    with open(os.path.join(proj, "project.godot"), "w") as fh:
        fh.write(PROJECT_GODOT)
    with open(os.path.join(proj, "export_presets.cfg"), "w") as fh:
        fh.write(EXPORT_PRESETS % ("true" if variant == "threads" else "false"))


def run(cmd, log, cwd=None, timeout=600, env=None):
    with open(log, "w") as fh:
        p = subprocess.run(cmd, cwd=cwd, env=env, stdout=fh, stderr=subprocess.STDOUT,
                           stdin=subprocess.DEVNULL, timeout=timeout)
    return p.returncode


def do_export(proj, out_logs, lib_mode="web"):
    """godot --import (a known core dump on these minimal projects: recorded, never blocking) then the export"""
    rc = run([GODOT, "--headless", "--path", proj, "--import"], out_logs["import"], timeout=300)
    import_note = "ok" if rc == 0 else "rc=%d (the known --import core dump; the export and the run go on)" % rc
    os.makedirs(os.path.join(proj, "out"), exist_ok=True)
    rc = run([GODOT, "--headless", "--path", proj, "--export-release", "Web", "out/index.html"],
             out_logs["export"], cwd=proj, timeout=600)
    if rc != 0 and lib_mode == "missing" and os.path.isfile(os.path.join(proj, "out", "index.html")) is False:
        # a manifest whose library file is absent can fail the export itself: drop the manifest (the loader then
        # names the missing library at run time) and export once more — still the removed-library control
        note = "manifest-without-library"
        os.remove(os.path.join(proj, "audio", "soe_audio.gdextension"))
        rc = run([GODOT, "--headless", "--path", proj, "--export-release", "Web", "out/index.html"],
                 out_logs["export"], cwd=proj, timeout=600)
        import_note += " " + note if rc == 0 else ""
    if rc != 0 or not os.path.isfile(os.path.join(proj, "out", "index.html")):
        raise Refused("export: godot export-release rc=%d (see %s)" % (rc, out_logs["export"]))
    return import_note


# ---------------------------------------------------------------- the server

class Server:
    """a local https server with the cross-origin-isolation headers the threaded variant needs"""

    def __init__(self, root):
        handler = type("H", (http.server.SimpleHTTPRequestHandler,), {
            "extensions_map": {**http.server.SimpleHTTPRequestHandler.extensions_map, ".wasm": "application/wasm"},
            "__init__": lambda self, *a, **k: http.server.SimpleHTTPRequestHandler.__init__(
                self, *a, directory=root, **k),
            "end_headers": lambda self: (
                self.send_header("Cross-Origin-Opener-Policy", "same-origin"),
                self.send_header("Cross-Origin-Embedder-Policy", "require-corp"),
                self.send_header("Cache-Control", "no-store"),
                http.server.SimpleHTTPRequestHandler.end_headers(self),
            ),
            "log_message": lambda self, fmt, *a: None,
        })
        self.httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        self.port = self.httpd.server_address[1]
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *exc):
        self.httpd.shutdown()
        self.httpd.server_close()


# ---------------------------------------------------------------- the browser leg

def run_browser(url, timeout, log):
    if not os.path.isfile(DRIVER):
        raise Refused("browser: no driver %s" % DRIVER)
    t0 = time.time()
    # hand the resolved paths to the driver: the .cjs takes no literal defaults
    env = dict(os.environ)
    env["WEBCHIP_CHROMIUM"] = os.path.expanduser(CHROMIUM)
    env["WEBCHIP_PLAYWRIGHT"] = os.path.expanduser(PLAYWRIGHT)
    rc = run(["node", DRIVER, url, str(timeout)], log, timeout=timeout + 120, env=env)
    wall = time.time() - t0
    text = open(log, errors="replace").read() if os.path.isfile(log) else ""
    return rc, wall, text


def parse_scene(text):
    """the scene's console lines -> the judged record"""
    scene = {"points": [], "counts": None, "pairs": None, "pcm_md5": None, "done": None, "stopped": None,
             "refused": None, "error": None, "driver": None, "console_errors": None, "up": None}
    counts, parts = [], {}
    for line in text.splitlines():
        body = line.split(": ", 1)[1] if ": " in line else line
        if body.startswith("webchip point frame="):
            t = body.split()
            try:
                scene["points"].append((int(t[2].split("=")[1]), int(t[3].split("=")[1]), t[4].split("=")[1]))
            except (IndexError, ValueError):
                raise Refused("scene: unreadable point line: %s" % body)
        elif body.startswith("webchip tap-counts part="):
            t = body.split(" counts=", 1)
            k = t[0].split(" part=")[1]
            if "/" not in k:
                raise Refused("scene: unreadable tap-counts line: %s" % body)
            parts[int(k.split("/")[0])] = [int(c) for c in t[1].split(",")] if t[1].strip() else []
        elif body.startswith("webchip tap points="):
            t = dict(kv.split("=", 1) for kv in body.split()[2:])
            scene["pairs"] = int(t["pairs"])
            scene["pcm_md5"] = t["md5"]
        elif body.startswith("webchip done"):
            scene["done"] = dict(kv.split("=", 1) for kv in body.split()[2:])
        elif body.startswith("webchip stopped"):
            scene["stopped"] = body
        elif body.startswith("webchip REFUSED"):
            scene["refused"] = body[len("webchip REFUSED "):]
        elif body.startswith("webchip error"):
            scene["error"] = body
        elif body.startswith("webchip scene up"):
            scene["up"] = body
        elif body.startswith("driver done="):
            scene["driver"] = dict(kv.split("=", 1) for kv in body.split()[1:])
    if parts:
        counts = [c for k in sorted(parts) for c in parts[k]]
        scene["counts"] = counts
    return scene


def judge(scene, cap, variant):
    """the equalities against the capture: the per-point list and the PCM (counts at every point, the last pair
    count, the md5 of all pairs)"""
    ref_points = cap["points"]
    sp = scene["points"]
    n = max(len(sp), len(ref_points))
    equal_prefix, prefix_open, first = 0, True, None
    for k in range(n):
        a = sp[k] if k < len(sp) else None
        b = ref_points[k]
        ok = a is not None and a[0] == b[0] and a[1] == b[1] and a[2] == cap["ref_md5"][k]
        if not ok:
            prefix_open = False
            if first is None:
                first = b[0]
        elif prefix_open and b[0] >= 1:
            equal_prefix += 1
    if len(sp) > len(ref_points) and first is None:
        first = ref_points[-1][0]   # the scene wrote more points than the capture holds
    sc = scene["counts"] or []
    rc = cap["counts"]
    counts_equal = len(sc) == len(rc) and sc == rc
    pairs = scene["pairs"] if scene["pairs"] is not None else (sc[-1] if sc else -1)
    pcm_equal = (counts_equal and pairs == cap["pairs"] and scene["pcm_md5"] == cap["pcm_md5"])
    return {"points": len(ref_points), "scene_points": len(sp), "equal_prefix": equal_prefix,
            "first_diff_frame": "none" if first is None else first, "pcm_pairs": pairs,
            "pcm_equal": "yes" if pcm_equal else "no", "counts_equal": counts_equal}


# ---------------------------------------------------------------- main

def check_tools(variant, lib_mode):
    global GODOT
    if not os.path.isfile(DRIVER):
        raise Refused("browser: no driver %s" % DRIVER)
    GODOT = shutil.which("godot") or os.path.expanduser("~/.local/bin/godot")
    if not os.path.isfile(GODOT):
        raise Refused("godot: no binary (%s)" % GODOT)
    ver = subprocess.run([GODOT, "--version"], capture_output=True, text=True).stdout.strip()
    # the templates dir drops the official-build suffix: 4.7.1.stable.official.<hash> -> 4.7.1.stable
    tver = ver.split(".official")[0]
    tdir = os.path.expanduser("~/.local/share/godot/export_templates/%s" % tver)
    zip_path = os.path.join(tdir, TEMPLATES[variant])
    if not os.path.isfile(zip_path):
        raise Refused("template: %s missing (godot %s needs the official web dlink template)" % (zip_path, ver))
    if not shutil.which("node"):
        raise Refused("browser: no node on PATH")
    if not os.path.isdir(os.path.expanduser(PLAYWRIGHT)):
        raise Refused("browser: no playwright-core at %s (set WEBCHIP_PLAYWRIGHT)" % PLAYWRIGHT)
    if not os.path.isfile(CHROMIUM):
        raise Refused("browser: no chromium at %s (set WEBCHIP_CHROMIUM)" % CHROMIUM)
    if lib_mode != "missing" and not os.path.isfile(os.path.join(NATIVE_AUDIO, "bin", WEB_LIB[variant])):
        raise Refused("library: %s missing (build it with audio/godot-host/build.sh --web)"
                      % os.path.join(NATIVE_AUDIO, "bin", WEB_LIB[variant]))
    return ver


def desktop_diag(cap, variant, out_logs):
    """the same scene headless on desktop with the linux library: instructions per second against the browser's"""
    linux = os.path.join(NATIVE_AUDIO, "bin", LINUX_LIB)
    if not os.path.isfile(linux):
        return {"note": "desktop library missing (%s): no desktop comparison" % linux}
    proj = os.path.join(OUT_DIR, "proj-desktop")
    if not os.path.isdir(proj):
        try:
            build_project(proj, variant, cap, None, None, "web")
        except Refused as exc:
            return {"note": "desktop project: %s" % exc}
        shutil.copyfile(linux, os.path.join(proj, "audio", "bin", LINUX_LIB))
    t0 = time.time()
    try:
        rc = run([GODOT, "--headless", "--path", proj], out_logs["desktop"], cwd=proj, timeout=900)
    except subprocess.TimeoutExpired:
        return {"note": "desktop run timed out"}
    wall = time.time() - t0
    text = open(out_logs["desktop"], errors="replace").read()
    d = parse_scene(text)
    got = d["done"] or {}
    return {"rc": rc, "wall_s": round(wall, 1), "done": got,
            "run_ms": int(got.get("run_ms", -1)), "note": ""}


def main(argv=None):
    global OUT_DIR
    ap = argparse.ArgumentParser(prog="webchip.py", description=__doc__.split("\n")[0])
    ap.add_argument("--capture", required=True)
    ap.add_argument("--ipl", default=None)
    ap.add_argument("--variant", choices=VARIANTS + ("both",), default="both")
    ap.add_argument("--flip", type=int, default=None, help="test switch: deliver recorded write I (from 0) flipped")
    ap.add_argument("--tap-drop", type=int, default=None,
                    help="test switch: tap pair I never pushed (default 1000000 when --tap-drop-any is given)")
    ap.add_argument("--tap-drop-any", action="store_true", help="test switch: drop tap pair 1000000")
    ap.add_argument("--lib", choices=("web", "missing", "linux"), default="web",
                    help="test switch: the export's web library")
    ap.add_argument("--out", default=None)
    ap.add_argument("--timeout", type=int, default=300)
    ap.add_argument("--no-desktop", action="store_true")
    ap.add_argument("--quiet-points", action="store_true", help="do not echo the per-point list on stdout")
    args = ap.parse_args(argv)

    OUT_DIR = os.path.abspath(args.out) if args.out else tempfile.mkdtemp(prefix="webchip-",
                                                                          dir=os.environ.get("TMPDIR"))
    os.makedirs(OUT_DIR, exist_ok=True)
    variants = list(VARIANTS) if args.variant == "both" else [args.variant]
    tap_drop = args.tap_drop if args.tap_drop is not None else (1000000 if args.tap_drop_any else None)
    exit_code = EXIT_OK
    try:
        audible = load_audible()
        cap = read_capture(os.path.abspath(args.capture))
        ipl_source, ipl_md5 = audible.get_ipl(args.ipl, os.path.join(OUT_DIR, "ipl.rom"))
        check_tools(variants[0], args.lib)
        for v in variants:
            check_tools(v, args.lib)
    except Refused as exc:
        print("REFUSED %s" % exc)
        return EXIT_REFUSED

    if args.flip is not None and not (0 <= args.flip < len(cap["writes"])):
        print("REFUSED flip: the capture has %d writes, no write %d" % (len(cap["writes"]), args.flip))
        return EXIT_REFUSED
    switch = []
    if args.flip is not None:
        f, n, _p, _v = cap["writes"][args.flip]
        switch.append("flip=%d (write %d of %d: frame=%d n=%d)" % (args.flip, args.flip, len(cap["writes"]), f, n))
    if tap_drop is not None:
        switch.append("tap_drop=%d (tap pair %d taken but never pushed)" % (tap_drop, tap_drop))
    if args.lib != "web":
        switch.append("lib=%s (%s)" % (args.lib, "no web library in the export" if args.lib == "missing"
                                       else "the linux library under the web name"))
    if switch:
        print("web-chip test-switch %s (the run is altered: a negative control, never a measurement)"
              % ", ".join(switch))
    print("web-chip capture points=%d writes=%d pairs=%d pcm_md5=%s ipl_md5=%s ipl_source=%s out=%s"
          % (len(cap["points"]), len(cap["writes"]), cap["pairs"], cap["pcm_md5"], ipl_md5, ipl_source, OUT_DIR))

    for v in variants:
        tag = "%s-%s" % (v, args.lib)
        logs = {k: os.path.join(OUT_DIR, "%s-%s.log" % (v, k)) for k in ("import", "export", "browser", "desktop")}
        try:
            proj = os.path.join(OUT_DIR, "proj-%s" % tag)
            if os.path.isdir(proj):
                shutil.rmtree(proj)
            build_project(proj, v, cap, args.flip, tap_drop, args.lib)
            import_note = do_export(proj, logs, args.lib)
            t0 = time.time()
            with Server(os.path.join(proj, "out")) as srv:
                rc, wall, text = run_browser("http://127.0.0.1:%d/index.html" % srv.port, args.timeout,
                                             logs["browser"])
            export_wall = time.time() - t0 - wall
            scene = parse_scene(text)
        except Refused as exc:
            print("REFUSED %s" % exc)
            return EXIT_REFUSED

        # the receipts: the browser console, the per-point lists, the summary
        with open(os.path.join(OUT_DIR, "%s-console.txt" % v), "w") as fh:
            fh.write(text)
        scene_rows = "".join("%d %d %s\n" % p for p in scene["points"])
        ref_rows = "".join("%d %d %s\n" % (cap["points"][k][0], cap["points"][k][1], cap["ref_md5"][k])
                           for k in range(len(cap["points"])))
        with open(os.path.join(OUT_DIR, "%s-scene-points.txt" % v), "w") as fh:
            fh.write(scene_rows)
        with open(os.path.join(OUT_DIR, "%s-ref-points.txt" % v), "w") as fh:
            fh.write(ref_rows)
        if not args.quiet_points and not scene["refused"]:
            sys.stdout.write(scene_rows)
            sys.stdout.flush()

        if scene["refused"]:
            print("REFUSED the scene named it: %s (variant=%s)" % (scene["refused"], v))
            exit_code = max(exit_code, EXIT_REFUSED)
            continue
        if not scene["done"] and not scene["stopped"] and "wasm magic" in text:
            print("FAILED the export's engine died loading the side module (browser: \"need to see wasm magic "
                  "number\" — the library under the web name is not a web module); the scene never ran "
                  "(variant=%s)" % v)
            exit_code = max(exit_code, EXIT_DIFF)
            continue
        if scene["error"]:
            print("FAILED the scene errored: %s (variant=%s)" % (scene["error"], v))
            exit_code = max(exit_code, EXIT_DIFF)
            continue
        if not scene["done"] and not scene["stopped"]:
            print("FAILED the scene never finished (variant=%s; driver rc=%d, see %s)" % (v, rc, logs["browser"]))
            exit_code = max(exit_code, EXIT_DIFF)
            continue

        verdict = judge(scene, cap, v)
        instr = int(scene["done"]["instructions"]) if scene["done"] else -1
        run_ms = int(scene["done"]["run_ms"]) if scene["done"] else -1
        ips = instr / run_ms * 1000 if run_ms > 0 else -1
        if not args.no_desktop and v == variants[0]:
            desk = desktop_diag(cap, v, logs)
            d_ips = (int(desk["done"]["instructions"]) / int(desk["done"]["run_ms"]) * 1000
                     if desk.get("done") and int(desk["done"].get("run_ms", -1)) > 0 else -1)
        else:
            desk, d_ips = {"note": "skipped"}, -1
        drv = scene["driver"] or {}
        warning = "cannot be sampled" in text
        print("webchip diag variant=%s import=%s export_wall_s=%.1f browser_wall_s=%s scene_run_ms=%d "
              "instructions=%d browser_ips=%.0f desktop_wall_s=%s desktop_run_ms=%s desktop_ips=%.0f "
              "console_errors=%s page_errors=%s playback_warning=%s%s"
              % (v, import_note, export_wall, drv.get("wall_s", "%.1f" % wall), run_ms, instr, ips,
                 desk.get("wall_s", "?"), desk.get("run_ms", "?"), d_ips,
                 drv.get("console_errors", "?"), drv.get("page_errors", "?"), "yes" if warning else "no",
                 "" if not desk["note"] else " desktop_note=%s" % desk["note"].replace(" ", "_")))
        if scene["stopped"]:
            print("webchip stopped-line %s" % scene["stopped"])
        print("webchip counts scene=%d ref=%d equal=%s pcm_scene_md5=%s pcm_ref_md5=%s"
              % (len(scene["counts"] or []), len(cap["counts"]), "yes" if verdict["counts_equal"] else "no",
                 scene["pcm_md5"], cap["pcm_md5"]))
        print("web-chip variant=%s points=%d equal_prefix=%d first_diff_frame=%s pcm_pairs=%d pcm_equal=%s"
              % (v, verdict["points"], verdict["equal_prefix"], verdict["first_diff_frame"],
                 verdict["pcm_pairs"], verdict["pcm_equal"]))
        ok = (verdict["equal_prefix"] == verdict["points"] - 1 and verdict["first_diff_frame"] == "none"
              and verdict["pcm_equal"] == "yes" and scene["done"] is not None)
        if not ok:
            exit_code = max(exit_code, EXIT_DIFF)
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
