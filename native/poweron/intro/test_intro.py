#!/usr/bin/env python3
"""test_intro.py — port-006 law-level tests for the intro segment package.

Synthetic data only: every test builds its own tiny gen dir (a small world,
a synthetic timeline resource, a synthetic animation law) under tmp_path
and drives the check-side composer (native/poweron/intro/compose.py — the
SAME model the Godot segment draws, whose raw stream the acceptance byte-
compares against the runner on the real resources). No ROM, no store, no
Godot here; the Godot-side equality and the real-resource boundary numbers
are the port-006 receipts (r-compose.txt, r-measure.json, r-second.txt).
"""
import json
import os
import struct
import sys
import zlib

import numpy as np
import pytest

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))

# load the composer under a UNIQUE module name: the splash package has its
# own compose.py and a bare `import compose` would collide with it (or
# with this one) in a shared pytest process
import importlib.util  # noqa: E402

_spec = importlib.util.spec_from_file_location(
    "intro_compose", os.path.join(HERE, "compose.py"))
assert _spec is not None and _spec.loader is not None
compose = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(compose)

NX, NY = 8, 16                       # a 128x256 world (wraps twice on-screen)


def write_png_gray(path, w, h, pix):
    raw = b"".join(b"\x00" + bytes(pix[y * w:(y + 1) * w]) for y in range(h))

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))
    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
    with open(path, "wb") as f:
        f.write(png)


def build_gen(tmp, tl_constants, anim=False):
    """a synthetic 20-intro gen dir; returns its path.

    The world: BG1 cell (tx, ty) = tile 1+tx (a position-encoding column
    gradient of solid tiles, colour index = 1+tx), BG2 fully transparent
    (tile 0). The zone atlas: tile 0 all zero (transparent), tile t solid
    colour t. Palette word i = i (distinct for all 256).
    """
    seg = os.path.join(str(tmp), "20-intro")
    for d in ("import_zone", "intro_timeline", "zone_anim"):
        os.makedirs(os.path.join(seg, d), exist_ok=True)
    # 1024 tiles (64 rows of 16, like the real zone atlas): the 16x16-cell
    # expansion reaches tile n+16/n+17 and the animation writes tile 529
    atlas = bytearray(8 * 16 * 8 * 64)
    for t in range(1, 1024):
        col = ((t - 1) % 15) + 1        # never 0 (transparent)
        for r in range(8):
            for c in range(8):
                atlas[(8 * (t // 16) + r) * (8 * 16) + 8 * (t % 16) + c] = col
    write_png_gray(os.path.join(seg, "import_zone", "atlas.png"),
                   8 * 16, 8 * 64, atlas)
    with open(os.path.join(seg, "import_zone", "palette.json"), "w") as f:
        json.dump({"colours": list(range(256))}, f)
    cells1 = [[{"tile": 1 + tx, "hflip": 0, "vflip": 0,
                "palette": 0, "priority": 0} for tx in range(NX)]
              for ty in range(NY)]
    cells2 = [[{"tile": 0, "hflip": 0, "vflip": 0,
                "palette": 0, "priority": 0} for tx in range(NX)]
              for ty in range(NY)]
    if anim:
        # cell (0,0) of BG1 references exactly the four tiles the slot
        # writes ($4000 -> native 512/513, $4100 -> 528/529): the fire is
        # visible on screen
        cells1[0][0]["tile"] = 512
    with open(os.path.join(seg, "import_zone", "world.json"), "w") as f:
        json.dump({"zone": 97, "width": NX, "height": NY, "tile_px": 16,
                   "layers": [{"name": "bg1", "cells": cells1},
                              {"name": "bg2", "cells": cells2}]}, f)
    with open(os.path.join(seg, "intro_timeline", "intro_timeline.json"),
              "w") as f:
        json.dump({"constants": {k: {"value": v}
                                 for k, v in tl_constants.items()}}, f)
    # the zone-anim/2 resource: zone 97 with no slot (bound 0) unless anim
    zone = {"setup": {"bound": 0, "table_ptr": 0xC10000, "loader_exit": 0x4000},
            "headers": [{"id": 255, "count": 0, "group": 0}], "slots": []}
    anim_law = {"schema": "zone-anim/2",
                "law": {"budget_slot_fires_per_call": 10, "transfer_bytes": 0x40,
                        "second_half_source_step": 0x40,
                        "second_half_dest_bit": 0x100},
                "chr": {"base_word": 0x2000},
                "zones": {"97": zone}, "atlas": {"records": []}}
    aatlas = bytearray(8 * 16 * 8)
    if anim:
        # slot 0, one record of duration 1: the loader exit $4000 gives base
        # $100, t = $100 -> dest $4000 (the engine formula), second half
        # $4100; the slot fires in every pass (count 1 wraps to the same
        # record), the first pass at frame 200 (SCHED) -> visible 202
        zone["setup"]["bound"] = 1
        zone["headers"] = [{"id": 0, "count": 1, "group": 8},
                           {"id": 255, "count": 0, "group": 0}]
        zone["slots"] = [{"frames": [{"duration": 1, "src": "C20001"}]}]
        anim_law["atlas"]["records"] = [{"src": "C20001", "tiles": [0, 1]},
                                        {"src": "C20041", "tiles": [2, 3]}]
        for t, col in ((0, 15), (1, 9), (2, 15), (3, 9)):
            for r in range(8):
                for c in range(8):
                    aatlas[r * (8 * 16) + 8 * t + c] = col
    write_png_gray(os.path.join(seg, "zone_anim", "atlas.png"),
                   8 * 16, 8, aatlas)
    with open(os.path.join(seg, "zone_anim", "zone_anim.json"), "w") as f:
        json.dump(anim_law, f)
    cdir = os.path.join(str(tmp), "30-title", "title_cells")
    os.makedirs(cdir, exist_ok=True)
    with open(os.path.join(cdir, "title_cells.json"), "w") as f:
        json.dump({"constants": {"visible_delay": 2}}, f)
    return str(tmp)


# the frame-logic passes of the synthetic tape: an object-runner pass on
# every frame from 200 on (rows [vm, obj])
SCHED = [[1, 1 if f >= 200 else 0] for f in range(1, 401)]


# the real timeline constants' shape on a synthetic frame scale: blank
# until 107, first display 108 (bright 1), full bright from 122
TL = {"x_start": 0, "y_start": 0, "x_end": 0, "y_end": 0, "speed": 1,
      "set_frame": 5, "leg1_start": 6, "leg2_start": 18,
      "counter_start": 107, "fade_lag": 1, "fade_step": 1,
      "bright_clamp": 15,
      "blank_value": 0x8F, "window": [80, 200]}


# ------------------------------------------------------- the blank window
def test_first_frame_461_black_first_nonblack_508_bright1(tmp_path):
    # with the REAL constants the segment window opens at 461 black and
    # the first non-black frame is 508 with brightness 1 (port-003 law)
    real = dict(TL, set_frame=505, leg1_start=506, leg2_start=1018,
                counter_start=507)
    m = compose.Model(build_gen(tmp_path, real), 520)
    assert not m.frame(461).any()               # the segment's first frame
    first = None
    for f in range(461, 512):
        img = m.frame(f)
        blank = m.rows[f]["blank"]
        assert blank == bool(not img.any()), f
        if not blank and first is None:
            first = f
            assert m.rows[f]["bright"] == 1
    assert first == 508
    for f in range(462, 508):
        assert m.rows[f]["blank"]


def test_brightness_scales_5bit_channels(tmp_path):
    m = compose.Model(build_gen(tmp_path, TL), 400)
    assert not m.frame(100).any()                       # still force blank
    b1 = m.frame(108).astype(np.uint32)                 # bright 1
    full = m.frame(130).astype(np.uint32)               # bright 15
    assert m.rows[108]["bright"] == 1 and b1.any()

    def chans(a):
        return a >> 10 & 31, a >> 5 & 31, a & 31
    nz = full != 0
    for c1, cf in zip(chans(b1), chans(full)):
        assert np.all(c1[nz] == ((2 * cf[nz] * 1 + 15) // 30))
    # full brightness is the identity: word = tile colour << 10 (r-only
    # palette words, pal[i] = i)
    assert int(full[0, 0]) == 1 << 10 and int(full[0, 240]) == 8 << 10


# ------------------------------------------------------- the animation law
def test_first_anim_row_applies_at_its_visible_frame(tmp_path):
    # the first pass is frame 200; its transfers are visible from 200 + the
    # upload delay 2: frame 201 must NOT show them yet, frame 202 must
    m = compose.Model(build_gen(tmp_path, TL, anim=True), 400, schedule=SCHED)
    before = m.frame(201).copy()
    after = m.frame(202).copy()
    assert (before != after).any()
    assert (m.frame(203) == after).all()        # idempotent re-fire


def test_anim_row_writes_entry_tiles_at_dest(tmp_path):
    # dest $4000 -> native tile (0x4000-0x2000)/16 = 512; the entry's two
    # tiles land at 512 and 513; the second-half row ($4100) at 528 and 529
    m = compose.Model(build_gen(tmp_path, TL, anim=True), 400, schedule=SCHED)
    m.advance_anim(202)
    assert (m.tiles[512] == 15).all() and (m.tiles[513] == 9).all()
    assert (m.tiles[528] == 15).all() and (m.tiles[529] == 9).all()


# --------------------------------------------------------- the camera law
def test_camera_uses_the_law_row_of_frame_minus_1(tmp_path):
    # a y leg stopping mid-window: leg2 at 110, y_start 8 -> y = 0 at row
    # 118; frame 119 is the first frame drawn at the stopped camera. The
    # leg-change boundary 110/111 is the other f-1 hazard.
    tl = dict(TL, leg2_start=110, y_start=8, y_end=0, counter_start=107)
    m = compose.Model(build_gen(tmp_path, tl), 400)
    assert (m.rows[117]["y"], m.rows[118]["y"]) == (1, 0)
    assert not np.array_equal(m.frame(118), m.frame(119))
    assert (m.rows[110]["y"], m.rows[111]["y"]) == (8, 7)
    assert not np.array_equal(m.frame(111), m.frame(112))


def test_camera_wraps_the_world(tmp_path):
    # x_start 120: screen x 0..7 shows world 120..127 (cell 7), screen
    # x 8.. shows world (128+x) % 128 (cell 0 from x 8) — the wrap law of
    # the 128-wide world
    tl = dict(TL, x_start=120, x_end=120, leg1_start=6)
    m = compose.Model(build_gen(tmp_path, tl), 400)
    assert m.rows[129]["x"] == 120
    img = m.frame(130)
    assert int(img[0, 0]) == 9 << 10     # wx 120: cell 7 right half, tile 9
    assert int(img[0, 8]) == 1 << 10     # wx (120+8)%128=0: cell 0 left, tile 1
    assert int(img[0, 240]) == 8 << 10   # wx 104: cell 6 right half, tile 8


# --------------------------------------------------------- the fight law
def test_priority_fight_ties_to_bg1_and_bg2_wins_when_higher(tmp_path):
    seg = build_gen(tmp_path, TL)
    world_p = os.path.join(seg, "20-intro", "import_zone", "world.json")
    world = json.load(open(world_p))
    world["layers"][0]["cells"][0][0].update({"tile": 2, "priority": 0})
    world["layers"][1]["cells"][0][0].update({"tile": 3, "priority": 1})
    world["layers"][0]["cells"][0][1].update({"tile": 4, "priority": 0})
    world["layers"][1]["cells"][0][1].update({"tile": 5, "priority": 0})
    json.dump(world, open(world_p, "w"))
    m = compose.Model(seg, 400)
    img = m.frame(130)
    assert int(img[0, 0]) == 3 << 10   # cell (0,0): BG2 hi (7) beats BG1 5
    assert int(img[0, 16]) == 4 << 10  # cell (1,0): tie at 5 -> BG1


def test_backdrop_is_palette_word_0(tmp_path):
    # transparency is per PIXEL (colour index 0), not per tile id: an
    # all-zero atlas makes every layer transparent whatever the cells say
    seg = build_gen(tmp_path, TL)
    write_png_gray(os.path.join(seg, "20-intro", "import_zone", "atlas.png"),
                   8 * 16, 8 * 3, bytearray(8 * 16 * 8 * 3))
    m = compose.Model(seg, 400)
    assert (m.frame(130) == 0).all()


# ------------------------------------------------------------- negatives
def test_no_anim_control_differs(tmp_path):
    seg = build_gen(tmp_path, TL, anim=True)
    assert not np.array_equal(compose.Model(seg, 400, schedule=SCHED).frame(202),
                              compose.Model(seg, 400, no_anim=True, schedule=SCHED).frame(202))


def test_no_tape_no_pass_no_anim(tmp_path):
    # without a pass schedule the driver never runs (the runner's tape-less law)
    seg = build_gen(tmp_path, TL, anim=True)
    assert compose.Model(seg, 400).anim_rows == []


def test_mut_pal_flips_exactly_that_word(tmp_path):
    seg = build_gen(tmp_path, TL)
    m = compose.Model(seg, 400)
    m37 = compose.Model(seg, 400, mut_pal=37)
    assert m37.pal[37] == (m.pal[37] ^ 1)
    assert np.array_equal(np.delete(m37.pal, 37), np.delete(m.pal, 37))


def test_bg2_as_bg1_control_differs(tmp_path):
    # BG2 entries read at the BG1 offset: with BG1 transparent in one
    # cell, the copied BG1 content shows through that hole
    seg = build_gen(tmp_path, TL)
    world_p = os.path.join(seg, "20-intro", "import_zone", "world.json")
    world = json.load(open(world_p))
    world["layers"][0]["cells"][0][0]["tile"] = 0    # a BG1 hole
    world["layers"][1]["cells"][0][0]["tile"] = 2    # BG2 shows through it
    json.dump(world, open(world_p, "w"))
    a = compose.Model(seg, 400).frame(130)
    b = compose.Model(seg, 400, bg2_as_bg1=True).frame(130)
    assert int(a[0, 0]) == 2 << 10    # the hole shows BG2's own entry
    assert int(b[0, 0]) == 0          # read at the BG1 offset: transparent
    assert not np.array_equal(a, b)


# ------------------------------------------------------------ stream law
def test_to_rgba8_roundtrips_5bit():
    img = (np.arange(256 * 224, dtype=np.uint16).reshape(224, 256)
           * 131) & 0x7FFF
    out = compose.to_rgba8(img)
    back = ((out[..., 0].astype(np.uint16) >> 3) << 10) \
        | ((out[..., 1].astype(np.uint16) >> 3) << 5) \
        | (out[..., 2].astype(np.uint16) >> 3)
    assert np.array_equal(back, img)


def test_png_tiles_layout_matches_strip_ids(tmp_path):
    # a 3-tiles-per-row strip: tile t sits at (8*(t%cols), 8*(t//cols))
    pix = bytearray(24 * 16)
    for t in range(6):
        for r in range(8):
            for c in range(8):
                pix[(8 * (t // 3) + r) * 24 + 8 * (t % 3) + c] = \
                    (t * 11 + r * 3 + c) & 0xFF
    p = os.path.join(str(tmp_path), "a.png")
    write_png_gray(p, 24, 16, pix)
    tiles = compose.png_tiles(compose.read_gray_png(p))
    assert tiles.shape == (6, 8, 8)
    want = np.array([[[(t * 11 + r * 3 + c) & 0xFF for c in range(8)]
                      for r in range(8)] for t in range(6)], np.uint8)
    assert np.array_equal(tiles, want)


if __name__ == "__main__":
    sys.exit(pytest.main([__file__, "-q"]))
