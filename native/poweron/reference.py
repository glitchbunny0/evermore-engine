#!/usr/bin/env python3
"""reference.py — build the power-on oracle reference into a PRIVATE store.

ONE interactive --accurate session of the shared bsnes-oracle (env
BSNES_ORACLE, default ~/tools/bsnes-oracle) runs the gated ROM from
power-on; for every frame f in 1..N it captures the frame (inline base64
512x480 RGB555), decimates it to the 256x224 source image (row 2*(r+8),
even columns), checks the doubling law forward(decimate(x)) == x on all
245760 words (forward = pixel double into rows 2*(v+8) + the bsnes
horizontal blur, the same steps as native/checks/native_check.py
bsnes_output_steps), and records one rows.jsonl line (f, md5 of the
224-image, nonzero pixel count, law_ok). Distinct images are kept
zlib-compressed as img/<md5>.z.

Store (default ~/.local/share/evermore/port-ref/<oracle md5[:8]>-<rom
md5[:8]>/, override with --store or env PORT_REF_ROOT) holds rows.jsonl,
img/, meta.json and session.log. The store path is refused by name when
it lies inside a git work tree. Nothing derived from the cartridge ever
enters a repository (C1): this tool writes only into the store.

ROM access goes through the shared banked gate (tools/rom_gate.py of the
soe-re pin export given by --re-pin), bound to revision G. If ANY frame
fails the doubling law the build refuses to finish: exit 1, no rows.jsonl.

usage: reference.py --re-pin PIN [--rom ROM] [--frames N] [--store DIR]
                    [--seconds S]
"""
import argparse
import base64
import hashlib
import json
import os
import subprocess
import sys
import time
import zlib

sys.dont_write_bytecode = True

import numpy as np  # noqa: E402

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
REF_ROOT_DEFAULT = os.path.expanduser("~/.local/share/evermore/port-ref")
ORACLE_DEFAULT = os.path.expanduser("~/tools/bsnes-oracle")
ROM_DEFAULT = os.path.expanduser("~/roms/soe/soe-G.sfc")
EXPECT_REVISION = "G"
DEFAULT_FRAMES = 2600


class Refusal(Exception):
    """named refusal (store placement, gate, protocol)"""


# ------------------------------------------------------------- image law
def decimate(words512):
    """(480, 512) uint16 frame -> the (224, 256) source image: row
    2*(r+8), even columns."""
    return words512[16:464:2, 0::2].copy()


def forward(img224):
    """bsnes output steps from the 224-line source image: pixel double
    into the 512x480 frame at rows 2*(v+8), then the PPU::refresh
    horizontal blur (native/checks/native_check.py bsnes_output_steps)."""
    width, height = 512, 480
    frame = np.zeros((height, width), dtype=np.uint32)
    doubled = np.repeat(np.repeat(img224.astype(np.uint32), 2, axis=0), 2, axis=1)
    frame[16:464, :] = doubled
    a = frame[:, :-1]
    b = frame[:, 1:]
    out = frame.copy()
    out[:, :-1] = (a + b - ((a ^ b) & 0x0421)) >> 1
    return out.astype(np.uint16)


def law_ok(words512):
    """the doubling law: forward(decimate(x)) == x on all 245760 words."""
    return bool(np.array_equal(forward(decimate(words512)), words512))


def md5_bytes(data):
    return hashlib.md5(data).hexdigest()


def inside_git_tree(path):
    """True when path lies inside a git work tree (any ancestor has .git)."""
    probe = os.path.realpath(os.path.expanduser(path))
    while True:
        if os.path.exists(os.path.join(probe, ".git")):
            return True
        parent = os.path.dirname(probe)
        if parent == probe:
            return False
        probe = parent


# ------------------------------------------------------------ oracle io
class OracleSession:
    """one interactive --accurate session of the shared oracle"""

    def __init__(self, oracle, rom, frames, seconds, log_path):
        argv = [oracle, rom, "--interactive", "--frames", str(frames),
                "--seconds", str(seconds), "--accurate"]
        self.argv = argv
        self.log = open(log_path, "w")
        self.log.write(json.dumps({"argv": argv}) + "\n")
        self.proc = subprocess.Popen(argv, stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE,
                                     stderr=subprocess.DEVNULL, text=True,
                                     bufsize=1)
        hello = self.proc.stdout.readline()
        try:
            ok = json.loads(hello).get("ok")
        except ValueError:
            ok = None
        self.log.write("HELLO %r\n" % (ok,))
        if ok is not True:
            self.close()
            raise Refusal("oracle session refused to start: %r" % hello[:120])

    def cmd(self, **kw):
        self.proc.stdin.write(json.dumps(kw) + "\n")
        self.proc.stdin.flush()
        resp = self.proc.stdout.readline()
        if not resp:
            raise Refusal("oracle closed the channel after %r" % (kw,))
        parsed = json.loads(resp)
        brief = {k: (("len:%d" % len(v)) if isinstance(v, str) and len(v) > 64
                     else v) for k, v in parsed.items()}
        self.log.write(json.dumps({"cmd": kw, "resp": brief})[:400] + "\n")
        return parsed

    def frame_words(self, frame):
        self.cmd(cmd="run_to", frame=frame)
        resp = self.cmd(cmd="frame")
        data = base64.b64decode(resp["data"])
        w, h = int(resp["w"]), int(resp["h"])
        if (w, h) != (512, 480) or len(data) != w * h * 2:
            raise Refusal("oracle frame shape %dx%d len %d" % (w, h, len(data)))
        return np.frombuffer(data, dtype="<u2").reshape(h, w)

    def close(self):
        try:
            self.proc.stdin.write(json.dumps({"cmd": "quit"}) + "\n")
            self.proc.stdin.flush()
        except (BrokenPipeError, OSError, ValueError):
            pass
        try:
            self.proc.wait(timeout=30)
        except subprocess.TimeoutExpired:
            self.proc.kill()
        self.log.close()


# ----------------------------------------------------------------- gate
def import_rom_gate(re_pin):
    if not re_pin:
        raise Refusal("--re-pin is required: the ROM is only read through "
                      "tools/rom_gate.py of a soe-re pin export")
    path = os.path.join(re_pin, "tools", "rom_gate.py")
    if not os.path.isfile(path):
        raise Refusal("tools/rom_gate.py not found at %s" % path)
    sys.path.insert(0, os.path.dirname(path))
    import rom_gate  # noqa: E402  the shared banked gate, imported unmodified
    return rom_gate, path


# ------------------------------------------------------------------ main
def resolve_store(args, oracle_md5, rom_md5):
    root = os.environ.get("PORT_REF_ROOT") or REF_ROOT_DEFAULT
    if args.store:
        store = os.path.abspath(os.path.expanduser(args.store))
    else:
        store = os.path.join(os.path.expanduser(root),
                             "%s-%s" % (oracle_md5[:8], rom_md5[:8]))
    if inside_git_tree(store):
        raise Refusal("reference store %s lies inside a git work tree" % store)
    return store


def build(args):
    rom_gate, gate_path = import_rom_gate(args.re_pin)
    oracle = os.path.expanduser(os.environ.get("BSNES_ORACLE") or ORACLE_DEFAULT)
    if not os.path.isfile(oracle):
        raise Refusal("oracle not present: %s" % oracle)
    oracle_md5 = md5_bytes(open(oracle, "rb").read())

    try:
        rom_bytes, revision, rom_md5 = rom_gate.gate_file(args.rom, EXPECT_REVISION)
    except rom_gate.RomGateRefusal as exc:
        raise Refusal("rom gate: %s" % exc)
    del rom_bytes  # gated read provenance only; the oracle re-reads the ROM

    store = resolve_store(args, oracle_md5, rom_md5)
    if os.path.exists(os.path.join(store, "rows.jsonl")):
        raise Refusal("store already built (rows.jsonl present): %s" % store)
    os.makedirs(os.path.join(store, "img"), exist_ok=True)

    started = time.time()
    session = OracleSession(oracle, args.rom, args.frames + 50, args.seconds,
                            os.path.join(store, "session.log"))
    rows = []
    seen = set()
    law_failures = []
    try:
        for frame in range(1, args.frames + 1):
            words = session.frame_words(frame)
            image = decimate(words)
            if not np.array_equal(forward(image), words):
                law_failures.append(frame)
                break
            data = image.astype("<u2").tobytes()
            digest = md5_bytes(data)
            if digest not in seen:
                seen.add(digest)
                with open(os.path.join(store, "img", digest + ".z"), "wb") as fh:
                    fh.write(zlib.compress(data, 6))
            rows.append({"f": frame, "md5": digest,
                         "nonzero": int(np.count_nonzero(image)),
                         "law_ok": True})
    finally:
        session.close()

    if law_failures:
        sys.stderr.write("reference: doubling law failed at frame %d; "
                         "refusing to finish (no rows.jsonl)\n" % law_failures[0])
        return 1

    rows_path = os.path.join(store, "rows.jsonl")
    tmp_path = rows_path + ".tmp"
    with open(tmp_path, "w") as fh:
        for row in rows:
            fh.write(json.dumps(row) + "\n")
    os.replace(tmp_path, rows_path)
    meta = {"oracle_md5": oracle_md5, "rom_md5": rom_md5,
            "rom_revision": revision, "n": args.frames,
            "wall_s": round(time.time() - started, 1),
            "tool": "native/poweron/reference.py",
            "rom_gate": {"path": gate_path, "md5": md5_bytes(open(gate_path, "rb").read())},
            "law": "forward(decimate(x)) == x checked on all 245760 words "
                   "of every frame; a failure refuses the build"}
    with open(os.path.join(store, "meta.json"), "w") as fh:
        json.dump(meta, fh, indent=1, sort_keys=True)
    print(json.dumps({"store": store, "n": args.frames, "distinct": len(seen),
                      "law_failures": 0,
                      "wall_s": round(time.time() - started, 1)}))
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--re-pin", default=None,
                    help="soe-re pin export root (banked tools/rom_gate.py)")
    ap.add_argument("--rom", default=ROM_DEFAULT,
                    help="ROM file gated through rom_gate (default %(default)s)")
    ap.add_argument("--frames", type=int, default=DEFAULT_FRAMES,
                    help="frames from power-on (default %(default)s)")
    ap.add_argument("--seconds", type=int, default=3600,
                    help="oracle wall-clock budget (default %(default)s)")
    ap.add_argument("--store", default=None,
                    help="store directory (default "
                         "$PORT_REF_ROOT/<oracle8>-<rom8>)")
    args = ap.parse_args(argv)
    try:
        return build(args)
    except Refusal as exc:
        sys.stderr.write("reference: REFUSED %s\n" % exc)
        return 2


if __name__ == "__main__":
    sys.exit(main())
