#!/usr/bin/env python3
"""compose.py — the check-side splash composer (port-002 second method).

Composes the splash frames 1..N from the SAME generated native resources the
Godot segment reads (the gen dir built by poweron/build.py: the M496 static
scene + the M502 timeline law) and writes them as

  --out-jsonl  one row per frame: {"f", "md5" (RGB555 words, the measure's
               image id), "nonzero", "blank"}
  --out-raw    the frames as one raw RGBA8 stream (256x224x4 per frame,
               bit-replicated 5->8 channels) — byte-compatible with the
               poweron runner's POWERON_OUT, so `measure.py score --raw`
               scores it against the oracle reference store.

Model (the P-003 s07.py composer law, restated for the native resources):

  per frame, from the timeline law: force blank (black frame) or display on
  with BG1/BG2 h/v scroll and CGRAM words 2/3; the static scene from the
  imported resources: BG1 and BG3 on the main screen, BG2 on the sub screen,
  mode 1 with bgPriority 1 (16x16 tiles, 32x32-entry maps = 512x512 layers),
  colour math add-half on BG1/BG2/backdrop pixels with the bsnes rule (no
  halve where the sub pixel is transparent: then the fixed colour is added
  without halving), BG3 opaque without math. All maths in 5-bit integer
  space; the RGB555 word is the measure's image id (r<<10 | g<<5 | b).

Controls (the same model with one rule broken):
  --no-nohalve      drop the transparent-sub-pixel no-halve rule (negative)
  --mutate W D      add D to palette word W's channels in a shifted 5-bit
                    sense (mutation control; the Godot run must agree)
  --shift-law S     use the law state of frame f+S for frame f (negative)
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
SEGMENT = "10-splash"
IMPORTER_SCENE = "import_splash"
IMPORTER_LAW = "splash_law"

IMG_W, IMG_H = 256, 224


class ComposeRefusal(Exception):
    pass


# ------------------------------------------------------------ PNG (gray 8)
def read_gray_png(path):
    """The importer's gray PNG format, read here without PIL (stdlib zlib)."""
    import struct
    import zlib
    data = open(path, "rb").read()
    pos, w, h, depth, idat = 8, None, None, None, b""
    while pos < len(data):
        ln = int.from_bytes(data[pos:pos + 4], "big")
        tag = data[pos + 4:pos + 8]
        if tag == b"IHDR":
            w = int.from_bytes(data[pos + 8:pos + 12], "big")
            h = int.from_bytes(data[pos + 12:pos + 16], "big")
            depth = data[pos + 16]
            if depth != 8:
                raise ComposeRefusal("atlas %s is not 8-bit gray" % path)
        elif tag == b"IDAT":
            idat += data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
    raw = zlib.decompress(idat)
    px = np.frombuffer(b"".join(raw[y * (w + 1) + 1:(y + 1) * (w + 1)]
                                for y in range(h)), dtype=np.uint8)
    return px.reshape(h, w)


# --------------------------------------------------------- static scene
def reg_value(regs_doc, reg):
    for r in regs_doc["regs"]:
        if r["reg"] == reg:
            return r["value"]
    raise ComposeRefusal("register %s not in splash_regs.json" % reg)


def load_layers(scene_dir):
    """The two 512x512 layer images (word index, bsnes prio) from the
    M496 resources: one BG1/BG2 layer (both read the same map and tiles)
    and the BG3 layer. Cell law = the importer's entry_cells expansion =
    the SNES 16x16-tile fetch law of the banked tilemap_probe renderer."""
    maps = json.load(open(os.path.join(scene_dir, "splash_maps.json")))
    layers = {}
    for key, atlas_name, pal_shift in (
            ("bg12", "atlas_bg12.png", 4),
            ("bg3", "atlas_bg3.png", 2)):
        L = maps["layers"][key]
        atlas = read_gray_png(os.path.join(scene_dir, L["atlas"]))
        cols = atlas.shape[1] // 8
        # one layer image per BG: the CGRAM WORD INDEX per pixel
        # (group << palShift | color), 0 = transparent (the word-0 backdrop);
        # plus the entry priority bit per pixel for the above/below fight.
        idx = np.zeros((512, 512), dtype=np.uint16)
        prio = np.zeros((512, 512), dtype=np.uint8)
        for cell in L["cells"]:
            bt = cell["block_tile"]
            tx, ty = (bt % cols) * 8, (bt // cols) * 8
            x0, y0 = cell["x"] * 8, cell["y"] * 8
            tile = atlas[ty:ty + 8, tx:tx + 8]
            if cell["flip_h"]:
                tile = tile[:, ::-1]
            if cell["flip_v"]:
                tile = tile[::-1, :]
            word_idx = np.where(tile != 0,
                                (cell["palette"] << pal_shift) | tile, 0)
            idx[y0:y0 + 8, x0:x0 + 8] = word_idx
            prio[y0:y0 + 8, x0:x0 + 8] = cell["prio"]
        layers[key] = {"idx": idx, "prio_bit": prio}
    return layers, maps


def load_scene(gen_dir):
    scene_dir = os.path.join(gen_dir, SEGMENT, IMPORTER_SCENE)
    law_dir = os.path.join(gen_dir, SEGMENT, IMPORTER_LAW)
    for d in (scene_dir, law_dir):
        if not os.path.isdir(d):
            raise ComposeRefusal("generated segment dir missing: %s" % d)
    layers, maps = load_layers(scene_dir)
    pal = json.load(open(os.path.join(scene_dir, "palette.json")))
    words = np.array([e["bgr555"] for e in pal["entries"]], dtype=np.uint16)
    regs = json.load(open(os.path.join(scene_dir, "splash_regs.json")))

    r2105 = reg_value(regs, "$2105")
    mode = r2105 & 7
    if mode != 1:
        raise ComposeRefusal("BG mode %d, the splash composer is mode 1" % mode)
    bgprio = (r2105 >> 3) & 1
    tile16 = ((r2105 >> 4) & 1, (r2105 >> 5) & 1, (r2105 >> 6) & 1)
    if tile16 != (1, 1, 1):
        raise ComposeRefusal("unexpected tile sizes %r (16x16 expected)"
                             % (tile16,))
    main_en = reg_value(regs, "$212C")
    sub_en = reg_value(regs, "$212D")
    cgwsel = reg_value(regs, "$2130")
    cgadsub = reg_value(regs, "$2131")
    blend_mode = (cgwsel >> 1) & 1          # sub-screen (1) vs fixed colour (0)
    color_sub = ((cgadsub >> 7) & 1) == 0   # bsnes: bit7 clear = addition
    if not color_sub:
        raise ComposeRefusal("colour math direction is subtract, not add")
    halve = bool(cgadsub & 0x40)
    math_en = {"bg1": bool(cgadsub & 0x01), "bg2": bool(cgadsub & 0x02),
               "bg3": bool(cgadsub & 0x04), "back": bool(cgadsub & 0x10)}
    # screensize bits of the map-base regs ($2107/$2108/$2109 low 2 bits)
    ss = (reg_value(regs, "$2107") & 3, reg_value(regs, "$2108") & 3,
          reg_value(regs, "$2109") & 3)
    if ss != (0, 0, 0):
        raise ComposeRefusal("unexpected screen sizes %r (32x32 expected)"
                             % (ss,))
    scene = {
        "layers": layers,
        "words": words,
        "bgprio": bgprio,
        "main_en": main_en,
        "sub_en": sub_en,
        "blend_mode": blend_mode,
        "halve": halve,
        "math_en": math_en,
        "fixed": 0,
        # BG3 scroll: static (0, 15) through the display-on window (the S03
        # rows witness bg3h=0, bg3v=$000F for f31..387); BG3 is not part of
        # the timeline law.
        "bg3_scroll": (0, 15),
    }
    return scene, law_dir


# ------------------------------------------------------------ timeline law
def load_law(law_dir, hi):
    """The per-frame state from the M502 timeline resource, through the
    importer's own law module (imported unmodified): rows f -> (bg1h, bg1v,
    bg2h, bg2v, w2, w3), plus the on window [on_begin, blank_end)."""
    sys.path.insert(0, os.path.join(NATIVE, "importer"))
    import splash_law as sl  # noqa: E402  the M502 law, imported unmodified
    tl = json.load(open(os.path.join(law_dir, "splash_timeline.json")))
    prm = dict(tl["params"])
    prm["t1_words"] = tl["tables"]["t1"]["words"]
    prm["t2_words"] = tl["tables"]["t2"]["words"]
    anchors = {k: v["value"] for k, v in tl["anchors"].items()}
    pred, loop_end = sl.predict(prm, anchors["T_LOADS"], anchors["LAG"],
                                anchors["PLAG"])
    on_begin = anchors["T_LOADS"] + anchors["LAG"]
    blank_end = loop_end + anchors["BLANK_END_OFFSET"]
    rows = {f: pred[f] for f in pred if on_begin <= f < min(blank_end, hi + 1)}
    return rows, on_begin, blank_end


# ------------------------------------------------------------- the frame
def blend_add(x, y, halve):
    """bsnes screen.cpp blend() for addition, on uint16 SNES words."""
    x = x.astype(np.uint32)
    y = y.astype(np.uint32)
    if not halve:
        s = x + y
        carry = (s - ((x ^ y) & 0x0421)) & 0x8420
        out = (s - carry) | (carry - (carry >> 5))
        return out.astype(np.uint16)
    out = (x + y - ((x ^ y) & 0x0421)) >> 1
    return out.astype(np.uint16)


def layer_view(layer, hoff, voff):
    """(idx, prio_bit) for every screen pixel: screen row v (0..223) shows
    layer row (v + 1 + voff) & 511 (row 0 is the cut-off line), screen
    column x shows layer column (x + hoff) & 511."""
    rows = (np.arange(IMG_H) + 1 + (voff & 0xFFFF)) & 511
    cols = (np.arange(IMG_W) + (hoff & 0xFFFF)) & 511
    return layer["idx"][np.ix_(rows, cols)], layer["prio_bit"][np.ix_(rows, cols)]


def compose_frame(scene, state, no_nohalve=False):
    """One frame from the law state (bg1h, bg1v, bg2h, bg2v, w2, w3)."""
    bg1h, bg1v, bg2h, bg2v, w2, w3 = state
    words = scene["words"].copy()
    words[2] = w2 & 0x7FFF
    words[3] = w3 & 0x7FFF
    bgprio = scene["bgprio"]
    if bgprio:
        tables = {"bg1": (5, 8), "bg2": (4, 7), "bg3": (1, 10)}
    else:
        tables = {"bg1": (6, 9), "bg2": (5, 8), "bg3": (1, 3)}
    L = scene["layers"]

    # --- below(): the sub screen (BG2 only here)
    below_idx, below_pb = layer_view(L["bg12"], bg2h, bg2v)
    below_prio = np.where(below_idx != 0,
                          np.where(below_pb == 1, tables["bg2"][1],
                                   tables["bg2"][0]), 0)
    if scene["blend_mode"]:
        below_word = np.where(below_idx != 0,
                              words[below_idx.astype(np.int64)], 0)
    else:
        below_word = np.zeros_like(below_idx, dtype=np.uint16)
    transparent = below_prio == 0

    # --- above(): the main screen (BG1 and BG3), higher prio value wins,
    #     ties to the earlier layer in bsnes evaluation order (bg1, bg2, bg3)
    i1, p1b = layer_view(L["bg12"], bg1h, bg1v)
    i3, p3b = layer_view(L["bg3"], *scene["bg3_scroll"])
    ap = np.where(i1 != 0, np.where(p1b == 1, tables["bg1"][1],
                                    tables["bg1"][0]), 0)
    ac = i1.astype(np.int64)
    alayer = np.where(i1 != 0, 1, 0)
    p3 = np.where(i3 != 0, np.where(p3b == 1, tables["bg3"][1],
                                    tables["bg3"][0]), 0)
    take3 = (i3 != 0) & (p3 > ap)
    ap = np.where(take3, p3, ap)
    ac = np.where(take3, i3.astype(np.int64), ac)
    alayer = np.where(take3, 3, alayer)

    above_word = words[np.where(alayer != 0, ac, 0)]
    math_map = {1: scene["math_en"]["bg1"], 2: scene["math_en"]["bg2"],
                3: scene["math_en"]["bg3"], 0: scene["math_en"]["back"]}
    ce = np.where(alayer == 1, 1 if math_map[1] else 0,
                  np.where(alayer == 3, 1 if math_map[3] else 0,
                           1 if math_map[0] else 0)).astype(bool)

    fixed = np.uint16(scene["fixed"])
    out = above_word.copy()
    if scene["blend_mode"]:
        second = np.where(transparent, fixed, below_word)
    else:
        second = np.full_like(above_word, fixed)
    halve = scene["halve"]
    if no_nohalve:
        out = np.where(ce, blend_add(above_word, second, halve), above_word)
    else:
        # the bsnes rule: a transparent sub pixel under addition means the
        # fixed colour is added WITHOUT halving
        nohalve_word = blend_add(above_word, np.full_like(above_word, fixed),
                                 False)
        normal = blend_add(above_word, second, halve)
        blended = np.where(transparent, nohalve_word, normal)
        out = np.where(ce, blended, above_word)
    return out.astype(np.uint16)


def to_rgb555(word):
    """SNES word (r low) -> the measure's image word (r<<10 | g<<5 | b)."""
    w = word.astype(np.uint32)
    return (((w >> 10) & 31) | (w & 0x03E0) | ((w & 0x1F) << 10)) \
        .astype("<u2")


def to_rgba8(rgb555):
    """bit-replicated display bytes for the raw stream (>> 3 recovers 5-bit)."""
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
    scene, law_dir = load_scene(args.gen_dir)
    rows, on_begin, blank_end = load_law(law_dir, args.frames)
    if args.mutate:
        w, d = args.mutate
        base = int(scene["words"][w])
        scene["words"][w] = np.uint16((base + d) & 0x7FFF)

    out_rows = []
    raw = open(args.out_raw, "wb") if args.out_raw else None
    for f in range(1, args.frames + 1):
        state = rows.get(f + (args.shift_law or 0))
        if state is None:
            img = np.zeros((IMG_H, IMG_W), dtype="<u2")
            blank = True
        else:
            img = to_rgb555(compose_frame(scene, state,
                                          no_nohalve=args.no_nohalve))
            blank = False
        digest = hashlib.md5(img.tobytes()).hexdigest()
        out_rows.append({"f": f, "md5": digest,
                         "nonzero": int(np.count_nonzero(img)), "blank": blank})
        if raw:
            raw.write(to_rgba8(img).tobytes())
    if raw:
        raw.close()
    with open(args.out_jsonl, "w") as fh:
        for r in out_rows:
            fh.write(json.dumps(r, sort_keys=True) + "\n")
    n_on = sum(1 for r in out_rows if not r["blank"])
    print("COMPOSED frames=%d display_on=%d window=[%d,%d) "
          "jsonl=%s raw=%s" % (args.frames, n_on, on_begin, blank_end,
                               args.out_jsonl, args.out_raw))
    print("mutation=%s no_nohalve=%s shift_law=%s"
          % (args.mutate, args.no_nohalve, args.shift_law))
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--gen-dir", required=True,
                    help="the gen root build.py fills (contains 10-splash/)")
    ap.add_argument("--frames", type=int, default=508)
    ap.add_argument("--out-jsonl", required=True)
    ap.add_argument("--out-raw", default=None)
    ap.add_argument("--mutate", nargs=2, type=int, default=None,
                    metavar=("WORD", "DELTA"),
                    help="mutation control: add DELTA to palette word WORD")
    ap.add_argument("--no-nohalve", action="store_true",
                    help="negative: drop the transparent-sub no-halve rule")
    ap.add_argument("--shift-law", type=int, default=None,
                    help="negative: use the law state of frame f+SHIFT")
    args = ap.parse_args(argv)
    return run(args)


if __name__ == "__main__":
    sys.exit(main())
