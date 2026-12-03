#!/usr/bin/env python3
"""compose.py — the check-side intro composer (port-006 second method).

Composes the intro frames from the SAME generated native resources the
Godot segment reads (the gen dir built by poweron/build.py for 20-intro:
the port-005 zone world + palette + atlas, the port-003 timeline resource,
the port-004 animation law + atlas strip) and writes them as

  --out-jsonl  one row per frame: {"f", "md5" (RGB555 words, the measure's
               image id), "nonzero", "blank"}
  --out-raw    the frames as one raw RGBA8 stream (256x224x4 per frame,
               bit-replicated 5->8 channels) — byte-compatible with the
               poweron runner's POWERON_OUT, so `measure.py score --raw`
               scores it and a byte compare against the runner's stream is
               the second-method acceptance.

Model (the port-006 mission law, lead S23/S28):

  per frame f: the port-003 law row of f decides force blank (black) or
  the fade brightness; the camera is the law row of f-1; screen pixel
  (x, y) shows world pixel (cx + x, cy + y), the world wrapping at
  (nx*16, ny*16); a 16x16 cell is atlas tiles n, n+1, n+16, n+17 with the
  cell flips mirrored inside each 8x8 tile; colour index 0 is transparent;
  the priority fight is bsnes's mode-1 one (BG1 lo/hi 5/8, BG2 4/7, higher
  wins, ties to BG1); nothing visible wins the backdrop (palette word 0).
  The zone animation (port-029, the check's Python transcription of the
  engine, zone_anim_check.scene_rows): the world's zone is set up at the
  zone load, the driver runs on every object-runner pass frame of the
  input tape (--tape; without one no pass runs and no row exists, like the
  runner), and a transfer of the pass at F is visible from F + the shared
  upload delay; frame f shows every row with visible_frame <= f applied as
  native atlas-tile swaps (entry tiles -> (dest-base)/16, +1). Brightness b < 15 scales each 5-bit channel c -> (2*c*b + 15) // 30.

Controls (one rule broken each — the negatives/mutations; compose predicts
the value first, the Godot run must print exactly it):
  --no-anim       apply no animation row
  --mut-pal N     flip the lowest red bit of palette word N
  --bg2-as-bg1    read the BG2 layer's entries at the BG1 offset (the
                  layer content of BG1 used for BG2)
"""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True

import numpy as np  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
POWERON = os.path.dirname(HERE)
NATIVE = os.path.dirname(POWERON)
REPO = os.path.dirname(NATIVE)
SEGMENT = "20-intro"
ZONE_DIR = "import_zone"
TIMELINE_DIR = "intro_timeline"
ANIM_DIR = "zone_anim"

IMG_W, IMG_H = 256, 224

# bsnes mode-1 priority tables of the intro window (BG1 lo/hi, BG2 lo/hi)
PRIO_BG1 = (5, 8)
PRIO_BG2 = (4, 7)


class ComposeRefusal(Exception):
    pass


# ------------------------------------------------------------ PNG (gray 8)
def read_gray_png(path):
    """The importers' gray PNG format, read without PIL (stdlib zlib)."""
    import struct
    import zlib
    data = open(path, "rb").read()
    pos, w, h, idat = 8, 0, 0, b""
    while pos < len(data):
        ln = int.from_bytes(data[pos:pos + 4], "big")
        tag = data[pos + 4:pos + 8]
        if tag == b"IHDR":
            w = int.from_bytes(data[pos + 8:pos + 12], "big")
            h = int.from_bytes(data[pos + 12:pos + 16], "big")
            if data[pos + 16] != 8:
                raise ComposeRefusal("atlas %s is not 8-bit gray" % path)
        elif tag == b"IDAT":
            idat += data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
    raw = zlib.decompress(idat)
    px = np.frombuffer(b"".join(raw[y * (w + 1) + 1:(y + 1) * (w + 1)]
                                for y in range(h)), dtype=np.uint8)
    return px.reshape(h, w)


def png_tiles(atlas):
    """an 8x8-tile atlas strip (tiles_per_row = width/8) -> (nt, 8, 8)."""
    h, w = atlas.shape
    cols = w // 8
    return atlas.reshape(h // 8, 8, cols, 8).transpose(0, 2, 1, 3) \
        .reshape(-1, 8, 8).copy()


# ------------------------------------------------------------- the model
def subcell_arrays(layer, nx, ny):
    """the per-8x8-subcell arrays of one world layer: tile id, palette,
    priority bit, hflip, vflip (the 16x16-cell quadrant expansion n, n+1,
    n+16, n+17 with the cell flips carried per subcell)."""
    shape = (2 * ny, 2 * nx)
    C = np.zeros(shape, np.int32)
    PL = np.zeros(shape, np.int32)
    PR = np.zeros(shape, np.int32)
    HF = np.zeros(shape, np.int32)
    VF = np.zeros(shape, np.int32)
    for ty in range(ny):
        for tx in range(nx):
            c = layer["cells"][ty][tx]
            n, hf, vf = int(c["tile"]), int(c["hflip"]), int(c["vflip"])
            for qy in range(2):
                for qx in range(2):
                    sx = 1 - qx if hf else qx
                    sy = 1 - qy if vf else qy
                    C[2 * ty + qy, 2 * tx + qx] = (n + sx + 16 * sy) & 0x3FF
                    PL[2 * ty + qy, 2 * tx + qx] = int(c["palette"])
                    PR[2 * ty + qy, 2 * tx + qx] = int(c["priority"])
                    HF[2 * ty + qy, 2 * tx + qx] = hf
                    VF[2 * ty + qy, 2 * tx + qx] = vf
    return C, PL, PR, HF, VF


class Model:
    """the intro composer state: resources, the law rows and the anim walk."""

    def __init__(self, gen_dir, hi, no_anim=False, mut_pal=None,
                 bg2_as_bg1=False, schedule=None):
        sys.path.insert(0, os.path.join(NATIVE, "importer"))
        sys.path.insert(0, os.path.join(NATIVE, "checks"))
        import intro_timeline as itl   # noqa: E402  port-003, unmodified
        import zone_anim_check as zac  # noqa: E402  the engine's transcription
        seg = os.path.join(gen_dir, SEGMENT)
        world = json.load(open(os.path.join(seg, ZONE_DIR, "world.json")))
        tl = json.load(open(os.path.join(seg, TIMELINE_DIR,
                                         "intro_timeline.json")))
        res = json.load(open(os.path.join(seg, ANIM_DIR, "zone_anim.json")))
        self.nx, self.ny = int(world["width"]), int(world["height"])
        if int(world.get("tile_px", 0)) != 16:
            raise ComposeRefusal("world tile_px is not 16")
        self.tiles = png_tiles(read_gray_png(
            os.path.join(seg, ZONE_DIR, "atlas.png")))
        self.anim_tiles = png_tiles(read_gray_png(
            os.path.join(seg, ANIM_DIR, "atlas.png")))
        self.pal = np.array(json.load(open(os.path.join(
            seg, ZONE_DIR, "palette.json")))["colours"], np.int32) & 0x7FFF
        if mut_pal is not None:
            self.pal[mut_pal] ^= 1
        named = {l["name"]: l for l in world["layers"]}
        self.sub1 = subcell_arrays(named["bg1"], self.nx, self.ny)
        self.sub2 = subcell_arrays(named["bg1"], self.nx, self.ny) \
            if bg2_as_bg1 else subcell_arrays(named["bg2"], self.nx, self.ny)
        self.rows = {r["f"]: r for r in itl.timeline_table(tl, 1, hi)}
        self.base = int(res["chr"]["base_word"])
        self.entries = {int(r["src"], 16): [int(r["tiles"][0]),
                                            int(r["tiles"][1])]
                        for r in res["atlas"]["records"]}
        self.anim_rows = [] if no_anim or schedule is None else \
            sorted(zac.scene_rows(gen_dir, schedule, hi)[0])
        self.k = 0
        self.YY, self.XX = np.mgrid[0:IMG_H, 0:IMG_W]
        self.WW, self.WH = self.nx * 16, self.ny * 16

    def advance_anim(self, f):
        """apply every animation row visible by f (native atlas-tile swaps)."""
        while self.k < len(self.anim_rows) and self.anim_rows[self.k][0] <= f:
            _, src, dest = self.anim_rows[self.k]
            self.k += 1
            if src not in self.entries:
                continue                     # the port-004 defect negative
            n = (dest - self.base) // 16
            self.tiles[n] = self.anim_tiles[self.entries[src][0]]
            self.tiles[n + 1] = self.anim_tiles[self.entries[src][1]]

    def _layer_view(self, sub, cx, cy, prio):
        C, PL, PR, HF, VF = sub
        wy = (cy + self.YY) % self.WH
        wx = (cx + self.XX) % self.WW
        sy, sx = wy // 8, wx // 8
        py, px = wy % 8, wx % 8
        px = np.where(HF[sy, sx] == 1, 7 - px, px)
        py = np.where(VF[sy, sx] == 1, 7 - py, py)
        ci = self.tiles[C[sy, sx], py, px]
        idx = np.where(ci != 0, ci + 16 * PL[sy, sx], 0)
        pv = np.where(ci != 0, np.where(PR[sy, sx] == 1, prio[1], prio[0]), 0)
        return idx, pv

    def frame(self, f):
        """frame f -> the (224, 256) measure-word image (r<<10 | g<<5 | b)."""
        self.advance_anim(f)
        r = self.rows.get(f)
        if r is None or r["blank"]:
            return np.zeros((IMG_H, IMG_W), np.uint16)
        p = self.rows.get(f - 1, r)
        i1, pv1 = self._layer_view(self.sub1, p["x"], p["y"], PRIO_BG1)
        i2, pv2 = self._layer_view(self.sub2, p["x"], p["y"], PRIO_BG2)
        best = np.zeros((IMG_H, IMG_W), np.int32)
        col = np.zeros((IMG_H, IMG_W), np.int32)
        for idx, pv in ((i1, pv1), (i2, pv2)):
            take = (idx != 0) & (pv > best)          # ties to BG1 (first)
            best = np.where(take, pv, best)
            col = np.where(take, idx, col)
        w = self.pal[col].astype(np.int64)
        R, G, B = w & 31, w >> 5 & 31, w >> 10 & 31
        b = int(r["bright"])
        if b < 15:
            R, G, B = ((2 * R * b + 15) // 30, (2 * G * b + 15) // 30,
                       (2 * B * b + 15) // 30)
        return ((R << 10 | G << 5 | B).astype(np.uint16))


def to_rgba8(rgb555):
    """bit-replicated display bytes for the raw stream (>> 3 recovers 5)."""
    a = rgb555.astype(np.uint32)
    r, g, b = (a >> 10) & 31, (a >> 5) & 31, a & 31
    out = np.empty(a.shape + (4,), dtype=np.uint8)
    out[..., 0] = (r << 3) | (r >> 2)
    out[..., 1] = (g << 3) | (g >> 2)
    out[..., 2] = (b << 3) | (b >> 2)
    out[..., 3] = 255
    return out


# ------------------------------------------------------------------ main
def run(args):
    schedule = json.load(open(args.tape))["schedule"] if args.tape else None
    m = Model(args.gen_dir, args.to, no_anim=args.no_anim,
              mut_pal=args.mut_pal, bg2_as_bg1=args.bg2_as_bg1, schedule=schedule)
    out_rows = []
    raw = open(args.out_raw, "wb") if args.out_raw else None
    for f in range(args.frm, args.to + 1):
        img = m.frame(f)
        digest = hashlib.md5(img.astype("<u2").tobytes()).hexdigest()
        row = m.rows.get(f)
        out_rows.append({"f": f, "md5": digest,
                         "nonzero": int(np.count_nonzero(img)),
                         "blank": bool(row is None or row["blank"])})
        if raw:
            raw.write(to_rgba8(img).tobytes())
    if raw:
        raw.close()
    with open(args.out_jsonl, "w") as fh:
        for r in out_rows:
            fh.write(json.dumps(r, sort_keys=True) + "\n")
    n_black = sum(1 for r in out_rows if r["blank"])
    print("COMPOSED frames=%d..%d black=%d anim_rows=%d jsonl=%s raw=%s"
          % (args.frm, args.to, n_black, len(m.anim_rows),
             args.out_jsonl, args.out_raw))
    print("controls no_anim=%s mut_pal=%s bg2_as_bg1=%s"
          % (args.no_anim, args.mut_pal, args.bg2_as_bg1))
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--gen-dir", required=True,
                    help="the gen root build.py fills (contains 20-intro/)")
    ap.add_argument("--frm", type=int, default=461, dest="frm")
    ap.add_argument("--to", type=int, default=1700)
    ap.add_argument("--out-jsonl", required=True)
    ap.add_argument("--out-raw", default=None)
    ap.add_argument("--tape", default=None,
                    help="the input tape (poweron-tape/1 or /2): its object-runner pass "
                         "flags are the frame-logic passes the animation driver runs in")
    ap.add_argument("--no-anim", action="store_true",
                    help="negative: apply no animation row")
    ap.add_argument("--mut-pal", type=int, default=None,
                    help="mutation control: flip the lowest red bit of "
                         "palette word N")
    ap.add_argument("--bg2-as-bg1", action="store_true",
                    help="negative: BG2 entries read at the BG1 offset")
    args = ap.parse_args(argv)
    return run(args)


if __name__ == "__main__":
    sys.exit(main())
