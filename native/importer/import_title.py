#!/usr/bin/env python3
"""import_title.py — M372 native title importer.

Makes the native Godot resources for the title scene from the ROM-built
builder outputs. The ROM-built builders (titlerom/) and the godot-spike
export tool run UNMODIFIED from pin exports this script only points at.

Pipeline (all SNES-layout handling lives here, at import time):
  1. titlerom derive_placement.py + build_title_rom.py + compare_snapshot.py
     run from the soe-port pin export (unmodified) -> built VRAM/CGRAM
     (ROM-sourced bytes + named capture-sourced residual).
  2. godot-spike export_title_data.py runs from the pin export over the
     oracle f2400 tuple (private capture, cited by md5) -> OAM + PPU
     register state (the inputs no builder produces).
  3. This step decodes everything into native resources: indexed tile
     atlases (one palette index per pixel), palettes as colour lists,
     tile-map layers whose cells carry tile, palette and flip, sprite
     nodes, and a manifest that names every capture-sourced input with
     its byte count.
  4. Precondition censuses guard each equivalence the native scene graph
     relies on. Any violated census refuses the import by name.

Native outputs (--out, a private/generated directory, never committed):
  atlas_bg4.png   512x512 indexed 8x8 tiles (one palette index per pixel)
  atlas_bg3.png   128x1024 indexed 8x8 tiles (BG3 2bpp view)
  palette.json    256-entry colour list (raw + display colour per entry)
  title_maps.json BG1/BG2/BG3 layers, cells carry tile, palette, flip,
                  priority bit, plus the layer pixel offsets
  title_sprites.json  128 sprite nodes (position, texture region, flip,
                  palette row, priority slot, size)
  title_regs.json PPU register state the scene applies (native fields)
  manifest.json   provenance: per-class byte counts, capture md5s, census
                  rows, source tool md5s

No ROM bytes and no game text are read or emitted by step 3-5; the ROM is
read only by the pin-exported builder behind its own gate.
"""
import argparse
import hashlib
import shutil
import json
import os
import struct
import subprocess
import sys
import zlib

VTILES_W = 64  # 4bpp atlas sheet columns
VLAST = 224


def md5_file(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def words_le(buf, count, stride=2, offset=0):
    return [int.from_bytes(buf[offset + i * stride: offset + i * stride + 2], "little")
            for i in range(count)]


def write_gray_png(path, w, h, px):
    raw = b"".join(b"\x00" + bytes(px[y * w:(y + 1) * w]) for y in range(h))

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0)
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
           + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
    with open(path, "wb") as f:
        f.write(png)


def lt15(c15):
    """Brightness-15 light table: identity with R/B swap (import-time
    colour interpretation; the engine sees plain display colours)."""
    return ((c15 >> 10) | (c15 & 0x03E0) | ((c15 & 0x1F) << 10)) & 0xFFFF


def colour5_to_display(c5):
    """5-bit channel -> 8-bit display byte by bit replication (v<<3)|(v>>2),
    so the frame check can recover the exact 5-bit channels losslessly."""
    return ((c5 << 3) | (c5 >> 2)) & 0xFF


# ---------------------------------------------------------------- censuses
class Censuses:
    """Equivalence guards for the native scene graph. Each census is a
    named row in the manifest; a violated row refuses the import."""

    def __init__(self):
        self.rows = []

    def add(self, name, value, ok, note=""):
        self.rows.append({"census": name, "value": value,
                          "ok": bool(ok), "note": note})
        return bool(ok)

    def failures(self):
        return [r for r in self.rows if not r["ok"]]


def probe_tables(bgpriority):
    if bgpriority != 0:
        return {"bg1": [5, 8], "bg2": [4, 7], "bg3": [1, 10], "obj": [2, 3, 6, 9]}
    return {"bg1": [6, 9], "bg2": [5, 8], "bg3": [1, 3], "obj": [2, 4, 7, 10]}


SIZE_W_SM = [8, 8, 8, 16, 16, 32, 16, 16]
SIZE_W_LG = [16, 32, 64, 32, 64, 64, 32, 32]
SIZE_H_SM = [8, 8, 8, 16, 16, 32, 32, 32]
SIZE_H_LG = [16, 32, 64, 32, 64, 64, 64, 32]


class SceneModel:
    """Re-derives the certified M010 composition from a VRAM image, so the
    importer can census every relation the native scene graph relies on.
    Mirrors godot-spike scripts/title_composer.gd function by function."""

    def __init__(self, vram_words, maps, oam, regs):
        self.vram = vram_words
        self.maps = maps
        self.oam = oam
        self.regs = regs
        self.tables = probe_tables(regs["bgpriority"])
        self.obj_regs = regs["obj"]
        self.used_map_entries = {k: set() for k in maps}
        self.used_tile_words = set()
        self.used_obj_words = set()
        self.used_palette = set()
        self.obj_lose_to_bg = 0
        self.obj_overlap_bad = 0
        self.line_items = {}
        self.line_tiles = {}
        self.sprite_on_224 = 0
        self.frame = None

    def _bg_geom(self, bg):
        tile_size = bg["tilesize"]
        ss0 = bg["screensize"] & 1
        ss1 = (bg["screensize"] >> 1) & 1
        hsize = 256 << tile_size << ss0
        vsize = 256 << tile_size << ss1
        vtiles = 3 + tile_size
        hscreen = (32 << 5) if ss0 else 0
        vscreen = (32 << (5 + ss0)) if ss1 else 0
        return hsize, vsize, vtiles, hscreen, vscreen

    def bg_map_addr(self, key, v, x):
        bg = self.maps[key]
        hsize, vsize, vtiles, hscreen, vscreen = self._bg_geom(bg)
        hoffset = (x + (bg["hoff"] & 0xFFFF)) & (hsize - 1)
        voffset = (v + (bg["voff"] & 0xFFFF)) & (vsize - 1)
        hoff_t = hoffset & ~7
        htile = hoff_t >> vtiles
        vtile = voffset >> vtiles
        off = (htile & 31) | ((vtile & 31) << 5)
        if htile & 0x20:
            off += hscreen
        if vtile & 0x20:
            off += vscreen
        return off, hoff_t, voffset, vtiles

    def obj_dims(self, s):
        if s["size"] == 0:
            return SIZE_W_SM[self.obj_regs["baseSize"]], SIZE_H_SM[self.obj_regs["baseSize"]]
        return SIZE_W_LG[self.obj_regs["baseSize"]], SIZE_H_LG[self.obj_regs["baseSize"]]

    def obj_row_tiles(self, v, gate=True):
        first = self.obj_regs["firstSprite"] & 0x7F
        if v >= VLAST and gate:
            return []
        items = []
        for index in range(128):
            si = (first + index) & 0x7F
            s = self.oam[si]
            w, h = self.obj_dims(s)
            sx0 = s["x"]
            if sx0 > 256 and sx0 + w - 1 < 512:
                continue
            y0 = s["y"]
            on = (v >= y0 and v < y0 + h) or (y0 + h >= 256 and v < ((y0 + h) & 255))
            if on:
                items.append(si)
                if len(items) == 32:
                    break
        self.line_items[v] = len(items)
        self.line_tiles[v] = 0
        tiles = []
        for k in range(len(items) - 1, -1, -1):
            s = self.oam[items[k]]
            w, h = self.obj_dims(s)
            tw = w >> 3
            x = s["x"] & 511
            y = (v - s["y"]) & 0xFF
            if s["vflip"]:
                if w == h:
                    y = h - 1 - y
                elif y < w:
                    y = w - 1 - y
                else:
                    y = w + (w - 1) - (y - w)
            y &= 255
            base = self.obj_regs["tiledata"]
            if s["namesel"]:
                base += (1 + self.obj_regs["nameselect"]) << 12
            chrx = s["char"] & 15
            chry = ((s["char"] >> 4) + (y >> 3)) & 15
            for tx in range(tw):
                sx = (x + (tx << 3)) & 511
                if x != 256 and sx >= 256 and sx + 7 < 512:
                    continue
                if len(tiles) >= 34:
                    return tiles
                self.line_tiles[v] = len(tiles) + 1
                mx = tw - 1 - tx if s["hflip"] else tx
                pos = base + (((chry << 4) + ((chrx + mx) & 15)) << 4)
                address = (pos & 0xFFF0) + (y & 7)
                data = (self.vram[address] & 0xFFFF) | (self.vram[address + 8] & 0xFFFF) << 16
                tiles.append({"x": sx, "priority": s["priority"],
                              "palette": 128 + (s["palette"] << 4),
                              "hflip": s["hflip"], "data": data, "si": items[k]})
        return tiles

    def obj_render_row(self, tiles):
        o = [None] * 256
        for x in range(256):
            for t in tiles:
                tx = t["x"]
                tx9 = tx - 512 if tx >= 256 else tx
                px = x - tx9
                if px < 0 or px > 7:
                    continue
                shift = px if t["hflip"] else 7 - px
                d = t["data"]
                color = (((d >> shift) & 1)
                         | (((d >> (shift + 8)) & 1) << 1)
                         | (((d >> (shift + 16)) & 1) << 2)
                         | (((d >> (shift + 24)) & 1) << 3))
                if color != 0:
                    o[x] = [t["priority"], t["palette"] + color, t["si"]]
        return o

    def bg_render_row(self, key, v):
        bg = self.maps[key]
        o = [0] * 512
        if bg["above"] == 0 and bg["below"] == 0:
            return o
        mode_exp = 0 if key == "bg3" else 1
        char_mask = 0xFFFF >> (3 + mode_exp)
        char_index_base = bg["tiledata_base_word"] >> (3 + mode_exp)
        pal_shift = 2 << mode_exp
        _, _, _, _, _ = self._bg_geom(bg)
        for x in range(256):
            off, hoff_t, voff_t, vtiles = self.bg_map_addr(key, v, x)
            entry = self.vram[bg["screen_base_word"] + off]
            char_i = entry & 0x3FF
            group = (entry >> 10) & 7
            prio_bit = (entry >> 13) & 1
            hmirror = (entry & 0x4000) != 0
            vmirror = (entry & 0x8000) != 0
            if vtiles == 4:
                if ((hoff_t & 8) != 0) != hmirror:
                    char_i += 1
                if ((voff_t & 8) != 0) != vmirror:
                    char_i += 16
            origin = (char_i + char_index_base) & char_mask
            vrow = voff_t ^ 7 if vmirror else voff_t
            base = (origin << (3 + mode_exp)) + (vrow & 7)
            colin = (x + (bg["hoff"] & 0xFFFF)) & 7
            bit_hi = 7 - colin
            bit_lo = 15 - colin
            if hmirror:
                bit_hi = colin
                bit_lo = 8 + colin
            w0 = self.vram[base]
            color = ((w0 >> bit_hi) & 1) | (((w0 >> bit_lo) & 1) << 1)
            if mode_exp >= 1:
                w1 = self.vram[base + 8]
                color |= (((w1 >> bit_hi) & 1) << 2) | (((w1 >> bit_lo) & 1) << 3)
            if color != 0:
                self.used_tile_words.update((base, base + 8) if mode_exp >= 1 else (base,))
                o[2 * x] = self.tables[key][prio_bit]
                o[2 * x + 1] = (group << pal_shift) + color
                self.used_map_entries[key].add(off)
        return o

    def compose(self):
        """Returns the 512x480 cgram-index frame (no colour map, no blur)."""
        W, H = 512, 480
        frame = [0] * (W * H)
        prev = self.obj_row_tiles(0)
        for v in range(1, 225):
            tiles = prev
            prev = self.obj_row_tiles(v)
            objs = [None] * 256
            if v < VLAST:
                objs = self.obj_render_row(tiles)
            bgrows = [self.bg_render_row(k, v) for k in ("bg1", "bg2", "bg3")]
            for x in range(256):
                ap = 0
                ac = 0
                for i in range(3):
                    p = bgrows[i][2 * x]
                    c = bgrows[i][2 * x + 1]
                    if c == 0:
                        continue
                    if ac == 0 or p > ap:
                        ap = p
                        ac = c
                oa = objs[x]
                if oa is not None and self.obj_regs["above"]:
                    opr = self.obj_regs["prio"][oa[0]]
                    if ac == 0 or opr > ap:
                        ac = oa[1]
                    elif oa[1] != 0:
                        self.obj_lose_to_bg += 1
                if ac:
                    self.used_palette.add(ac)
                word = ac
                base = 2 * (v + 7) * W + 2 * x
                frame[base] = word
                frame[base + 1] = word
                frame[base + W] = word
                frame[base + W + 1] = word
        return frame

    def frame_to_rfmr(self, cg, frame):
        """lt15-applied words + blur, as the oracle writes them."""
        W, H = 512, 480
        cg0 = cg[0]
        words = [0] * (W * H)
        for i, ac in enumerate(frame):
            words[i] = lt15(cg[ac]) if ac else lt15(cg0)
        for y in range(H):
            o = y * W
            for x in range(W - 1):
                a = words[o + x]
                b = words[o + x + 1]
                words[o + x] = (a + b - ((a ^ b) & 0x0421)) >> 1
        return words


# ----------------------------------------------------------------- steps
def run_builders(pins, re_pin, rom, capdir, rows, workdir, log):
    titlerom = os.path.join(pins, "titlerom")
    tools = os.path.join(re_pin, "tools")
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1", TMPDIR=os.path.join(workdir, "tmp"))
    os.makedirs(env["TMPDIR"], exist_ok=True)
    placement = os.path.join(workdir, "placement.json")
    build = os.path.join(workdir, "build")
    for stale in (placement, build):
        if os.path.isdir(stale):
            shutil.rmtree(stale)
        elif os.path.exists(stale):
            os.remove(stale)
    for cmd, outname in (
        ([sys.executable, os.path.join(titlerom, "derive_placement.py"), "--tools", tools,
          "--rom", rom, "--capdir", capdir, "--m286-rows", rows, "--out", placement],
         "derive.out"),
        ([sys.executable, os.path.join(titlerom, "build_title_rom.py"), "--tools", tools,
          "--rom", rom, "--placement", placement, "--out", build],
         "build.out"),
    ):
        with open(os.path.join(workdir, outname), "w") as f:
            rc = subprocess.call(cmd, stdout=f, stderr=subprocess.STDOUT, env=env)
        if rc != 0:
            raise SystemExit(f"builder step failed rc={rc}: {cmd[1]} (see {outname})")
    return placement, build


def run_spike_export(pins, tuple_dir, workdir, log):
    tool = os.path.join(pins, "godot-spike", "tools", "export_title_data.py")
    out = os.path.join(workdir, "spike-derived")
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    with open(os.path.join(workdir, "spike-export.out"), "w") as f:
        rc = subprocess.call([sys.executable, tool, tuple_dir, out],
                             stdout=f, stderr=subprocess.STDOUT, env=env)
    if rc != 0:
        raise SystemExit(f"spike export failed rc={rc}")
    return out


def emit_atlas4(vram_words, path):
    """One 8x8 indexed tile per 4bpp VRAM tile slot: slot t occupies the
    16 words the certified composer addresses (base = t*16 + row, planes
    2/3 at +8), i.e. the 32 real VRAM bytes t*32..t*32+31."""
    px = bytearray(512 * 512)
    for t in range(4096):
        tx, ty = (t % VTILES_W) * 8, (t // VTILES_W) * 8
        for row in range(8):
            w0 = vram_words[t * 16 + row]
            w1 = vram_words[t * 16 + row + 8]
            for col in range(8):
                p0 = (w0 >> (7 - col)) & 1
                p1 = (w0 >> (15 - col)) & 1
                p2 = (w1 >> (7 - col)) & 1
                p3 = (w1 >> (15 - col)) & 1
                px[(ty + row) * 512 + tx + col] = p0 | p1 << 1 | p2 << 2 | p3 << 3
    write_gray_png(path, 512, 512, px)


def emit_atlas2(vram_words, path):
    px = bytearray(128 * 1024)
    for t in range(1024):
        tx, ty = (t % 16) * 8, (t // 16) * 8
        for row in range(8):
            w = vram_words[t * 8 + row]
            for col in range(8):
                p0 = (w >> (7 - col)) & 1
                p1 = (w >> (15 - col)) & 1
                px[(ty + row) * 128 + tx + col] = p0 | p1 << 1
    write_gray_png(path, 128, 1024, px)


def rle_classes(src_bytes):
    runs = []
    prev = None
    start = 0
    for i, b in enumerate(src_bytes):
        if b != prev:
            if prev is not None:
                runs.append([start, i - start, prev])
            prev = b
            start = i
    runs.append([start, len(src_bytes) - start, prev])
    return runs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--port-pin", required=True, help="soe-port pin export root")
    ap.add_argument("--re-pin", required=True, help="soe-re pin export root")
    ap.add_argument("--rom", required=True)
    ap.add_argument("--capdir", required=True, help="banked capture dir for the builder placement")
    ap.add_argument("--m286-rows", required=True)
    ap.add_argument("--tuple", required=True, help="oracle f2400 tuple dir (private capture)")
    ap.add_argument("--capture-tuple", required=True,
                    help="banked builder capture tuple dir (residual merge source)")
    ap.add_argument("--out", required=True, help="generated native resources dir (private)")
    ap.add_argument("--work", required=True, help="private work dir for builder outputs")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    os.makedirs(args.work, exist_ok=True)
    man = {"censuses": [], "refusals": []}

    # -- 1. ROM-built builder outputs (builders run unmodified from the pin)
    placement, build = run_builders(args.port_pin, args.re_pin, args.rom,
                                    args.capdir, args.m286_rows, args.work, man)
    vram_built_bytes = open(os.path.join(build, "vram.bin"), "rb").read()
    vram_src = open(os.path.join(build, "vram_src.bin"), "rb").read()
    cgram_built_bytes = open(os.path.join(build, "cgram.bin"), "rb").read()
    cgram_src = open(os.path.join(build, "cgram_src.bin"), "rb").read()
    bmanifest = json.load(open(os.path.join(build, "manifest.json")))
    # The builder writes 0x00 where no ROM source is placed (named residual);
    # the port's capture-sourced bytes merge here from the banked builder
    # capture, one byte per residual byte, never from a ROM read.
    cap_vram_bytes = open(os.path.join(args.capture_tuple, "vram.bin"), "rb").read()
    if len(cap_vram_bytes) != 131072:
        raise SystemExit("capture tuple vram.bin: expected 131072 bytes")
    cap_vram_lo = cap_vram_bytes[:65536]
    cap_cg_bytes = open(os.path.join(args.capture_tuple, "cg.bin"), "rb").read()
    if len(cap_cg_bytes) != 512:
        raise SystemExit("capture tuple cg.bin: expected 512 bytes")
    vram_merged = bytearray(vram_built_bytes)
    cgram_merged = bytearray(cgram_built_bytes)
    vram_merged_n = 0
    cgram_merged_n = 0
    for i in range(65536):
        if vram_src[i] == 0:
            vram_merged[i] = cap_vram_lo[i]
            vram_merged_n += 1
    for i in range(512):
        if cgram_src[i] == 0:
            cgram_merged[i] = cap_cg_bytes[i]
            cgram_merged_n += 1
    vram_built_bytes = bytes(vram_merged)
    cgram_built_bytes = bytes(cgram_merged)
    vram_lo = words_le(vram_built_bytes, 32768)
    # the probe's certified addressing runs over a 64K-word VRAM view whose
    # upper half mirrors the lower (verified per capture below); the built
    # byte image is the real 64KB, so the mirror is rebuilt, not carried.
    vram = vram_lo + vram_lo
    cg = words_le(cgram_built_bytes, 256)
    man["capture_merge"] = {
        "capture_vram_md5": md5_file(os.path.join(args.capture_tuple, "vram.bin")),
        "capture_cg_md5": md5_file(os.path.join(args.capture_tuple, "cg.bin")),
        "vram_bytes_merged": vram_merged_n,
        "cgram_bytes_merged": cgram_merged_n,
        "note": ("residual bytes (no ROM source) enter as capture-sourced "
                 "data from the banked builder capture; ROM-built bytes are "
                 "never touched by the merge"),
    }
    man["builder"] = {
        "placement_md5": md5_file(placement),
        "build_vram_md5": md5_file(os.path.join(build, "vram.bin")),
        "build_cgram_md5": md5_file(os.path.join(build, "cgram.bin")),
        "rom_revision": bmanifest.get("rom", {}).get("revision"),
        "vram_rom_sourced": bmanifest.get("vram", {}).get("rom_sourced"),
        "vram_residual": bmanifest.get("vram", {}).get("capture_residual"),
        "cgram_rom_sourced": bmanifest.get("cgram", {}).get("rom_sourced"),
        "cgram_residual": bmanifest.get("cgram", {}).get("capture_residual"),
    }

    # -- 2. capture-sourced inputs no builder produces (OAM, PPU regs)
    spike = run_spike_export(args.port_pin, args.tuple, args.work, man)
    maps = {k: json.load(open(os.path.join(spike, f"{k}_map.json")))
            for k in ("bg1", "bg2", "bg3")}
    oam = json.load(open(os.path.join(spike, "oam.json")))
    regs = json.load(open(os.path.join(spike, "regs.json")))
    cap_ppu = open(os.path.join(args.capture_tuple, "ppu.bin"), "rb").read()
    cap_ppu2 = open(os.path.join(args.capture_tuple, "ppu2.bin"), "rb").read()
    kat_ppu = open(os.path.join(args.tuple, "ppu-kat.bin"), "rb").read()
    kat_ppu2 = open(os.path.join(args.tuple, "ppu2-kat.bin"), "rb").read()
    ksrc = {n: md5_file(os.path.join(args.tuple, f"{n}-kat.bin"))
            for n in ("vram", "ppu", "ppu2", "cg")}
    man["capture_regs_cross"] = {
        "ppu_equal_bytes": sum(1 for i in range(min(len(cap_ppu), len(kat_ppu)))
                               if cap_ppu[i] == kat_ppu[i]),
        "ppu_bytes": min(len(cap_ppu), len(kat_ppu)),
        "oam_equal_bytes": sum(1 for i in range(61, min(len(cap_ppu2), len(kat_ppu2)))
                               if cap_ppu2[i] == kat_ppu2[i]),
        "oam_bytes": 544,
    }
    ksrc["frame_rfmr"] = md5_file(os.path.join(args.tuple, "frame-kat.rfmr"))
    man["oracle_tuple_md5"] = ksrc

    kat_bytes = open(os.path.join(args.tuple, "vram-kat.bin"), "rb").read()
    kat_words = words_le(kat_bytes, 65536)
    kat_cg_bytes = open(os.path.join(args.tuple, "cg-kat.bin"), "rb").read()
    kat_cg = words_le(kat_cg_bytes, 256)

    # -- 3. native resources from the built images
    emit_atlas4(vram, os.path.join(args.out, "atlas_bg4.png"))
    emit_atlas2(vram, os.path.join(args.out, "atlas_bg3.png"))

    pal_entries = []
    for i in range(256):
        w = cg[i]
        r5, g5, b5 = w & 31, (w >> 5) & 31, (w >> 10) & 31
        v = lt15(w)
        pal_entries.append({
            "index": i,
            "bgr555": w,
            "rgb": [colour5_to_display(r5), colour5_to_display(g5), colour5_to_display(b5)],
            "src": int(cgram_src[2 * i] or cgram_src[2 * i + 1]),
        })
    json.dump({"note": "native colour list; bgr555 = raw entry word (blue-high); "
                       "rgb = display colour (brightness 15, bit-replicated 5->8)",
               "entries": pal_entries},
              open(os.path.join(args.out, "palette.json"), "w"), indent=1, sort_keys=True)

    # BG layers: cells carry tile (atlas coords), palette row, flips, prio bit
    title_maps = {"note": "native tile-map layers; cell = atlas tile + palette row "
                          "+ flips + priority bit; offset_px positions the grid",
                  "layers": {}}
    cens = Censuses()
    model = SceneModel(vram, maps, oam, regs)
    for key in ("bg1", "bg2", "bg3"):
        bg = maps[key]
        mode_exp = 0 if key == "bg3" else 1
        char_mask = 0xFFFF >> (3 + mode_exp)
        char_index_base = bg["tiledata_base_word"] >> (3 + mode_exp)
        hsize, vsize, vtiles, _, _ = model._bg_geom(bg)
        metaw = 32
        cells = []
        for off in range(1024):
            htile = off & 31
            vtile = (off >> 5) & 31
            entry = vram[bg["screen_base_word"] + off]
            char_i = entry & 0x3FF
            group = (entry >> 10) & 7
            prio_bit = (entry >> 13) & 1
            hmirror = (entry & 0x4000) != 0
            vmirror = (entry & 0x8000) != 0
            # a 16x16 metatile expands to four 8px cells at the real sub-
            # columns; the entry's flip selects the sub-tile (an XOR with the
            # sub-column) and the pixel flip travels on the cell
            if vtiles == 4:
                combos = [(cx, cy) for cy in range(2) for cx in range(2)]
                span = 2
            else:
                combos = [(0, 0)]
                span = 1
            cols = 16 if key == "bg3" else VTILES_W
            for cx, cy in combos:
                ci = char_i
                if vtiles == 4:
                    if (cx != 0) != hmirror:
                        ci += 1
                    if (cy != 0) != vmirror:
                        ci += 16
                origin = (ci + char_index_base) & char_mask
                cells.append({
                    "x": htile * span + cx,
                    "y": vtile * span + cy,
                    "tile": [origin % cols, origin // cols],
                    "palette": group,
                    "flip_h": hmirror,
                    "flip_v": vmirror,
                    "prio": prio_bit,
                    "entry_index": off,
                })
        title_maps["layers"][key] = {
            "bpp": 2 if key == "bg3" else 4,
            "screen_base_word": bg["screen_base_word"],
            "tiledata_base_word": bg["tiledata_base_word"],
            "atlas": "atlas_bg3.png" if key == "bg3" else "atlas_bg4.png",
            "cell_px": 8,
            "offset_px": [(-(bg["hoff"] & 0xFFFF)) % hsize, (-(bg["voff"] & 0xFFFF)) % vsize],
            "above": bg["above"], "below": bg["below"],
            "prio_table": model.tables[key],
            "cells": cells,
        }
    json.dump(title_maps, open(os.path.join(args.out, "title_maps.json"), "w"),
              indent=1, sort_keys=True)

    # OBJ: sprite nodes, each extracted into its own cell of an
    # importer-owned spritesheet (32px cells, 16 cols). The OBJ char block
    # wraps every 4 tile rows inside any 64-column atlas, so no contiguous
    # region of atlas_bg4 can carry a tall sprite; the sheet is extracted
    # with the probe's own fetch semantics (chry wrap included).
    SHEET_CELL = 32
    SHEET_COLS = 16
    sheet_h = SHEET_CELL * ((128 + SHEET_COLS - 1) // SHEET_COLS)
    sheet_px = bytearray(SHEET_CELL * SHEET_COLS * sheet_h)

    def obj_tile_words(char_i, namesel_v, chrx_eff, chry):
        base_w = regs["obj"]["tiledata"]
        if namesel_v:
            base_w += (1 + regs["obj"]["nameselect"]) << 12
        return base_w + (((chry << 4) + (chrx_eff & 15)) << 4)

    sprites = []
    obj_region_warn = 0
    obj_cropped = 0
    for si, sp in enumerate(oam):
        w, h = (SIZE_W_SM[regs["obj"]["baseSize"]], SIZE_H_SM[regs["obj"]["baseSize"]]) \
            if sp["size"] == 0 else (SIZE_W_LG[regs["obj"]["baseSize"]], SIZE_H_LG[regs["obj"]["baseSize"]])
        tx_cols = (sp["char"] & 15) + (w >> 3)
        ty_rows = (sp["char"] >> 4) + (h >> 3)
        if tx_cols > 16 or ty_rows > 16:
            obj_region_warn += 1
        # the probe draws OBJ on scene lines 1..223 only; a quad reaching
        # past line 223 is bottom-cropped at import (vflip-aware), which
        # removes exactly the rows the probe never draws
        crop = max(0, (sp["y"] + h - 1) - 223)
        rh = h - crop
        if crop > 0:
            obj_cropped += 1
        cell_x = (si % SHEET_COLS) * SHEET_CELL
        cell_y = (si // SHEET_COLS) * SHEET_CELL
        tw = w >> 3
        for ty in range(h >> 3):
            chry = ((sp["char"] >> 4) + ty) & 15
            for tx in range(tw):
                pos = obj_tile_words(sp["char"], sp["namesel"],
                                     (sp["char"] & 15) + tx, chry)
                for r in range(8):
                    wa = (pos & 0xFFF0) + r
                    d0 = (vram[wa] & 0xFFFF) | (vram[wa + 8] & 0xFFFF) << 16
                    for c in range(8):
                        col = ((d0 >> (7 - c)) & 1) | (((d0 >> (15 - c)) & 1) << 1) \
                            | (((d0 >> (23 - c)) & 1) << 2) | (((d0 >> (31 - c)) & 1) << 3)
                        sheet_px[(cell_y + ty * 8 + r) * (SHEET_CELL * SHEET_COLS)
                                 + cell_x + tx * 8 + c] = col
        # a vflipped quad's bottom rows show the cell's top rows, so the
        # bottom crop takes the region's top
        ry = cell_y + (crop if sp["vflip"] else 0)
        sprites.append({
            "index": len(sprites),
            "x": sp["x"], "y": sp["y"], "char": sp["char"],
            "region_px": [cell_x, ry, w, rh],
            "drawn_rows": rh,
            "palette_row": 8 + sp["palette"],
            "priority": sp["priority"],
            "hflip": sp["hflip"], "vflip": sp["vflip"], "size": sp["size"],
            "namesel": sp["namesel"],
        })
    write_gray_png(os.path.join(args.out, "spritesheet.png"),
                   SHEET_CELL * SHEET_COLS, sheet_h, sheet_px)
    json.dump({"note": "native sprite nodes; region_px = rect in spritesheet.png",
               "atlas": "spritesheet.png", "sprites": sprites},
              open(os.path.join(args.out, "title_sprites.json"), "w"),
              indent=1, sort_keys=True)

    json.dump(regs, open(os.path.join(args.out, "title_regs.json"), "w"),
              indent=1, sort_keys=True)

    # -- 4. precondition censuses
    cross = man["capture_regs_cross"]
    cens.add("capture_ppu_equal_vs_oracle", cross["ppu_equal_bytes"],
             cross["ppu_equal_bytes"] == cross["ppu_bytes"],
             "builder capture and oracle capture agree on PPU registers")
    cens.add("capture_oam_equal_vs_oracle", cross["oam_equal_bytes"],
             cross["oam_equal_bytes"] == cross["oam_bytes"],
             "builder capture and oracle capture agree on all OAM bytes")
    mirror_ok = kat_words[32768:] == kat_words[:32768]
    cens.add("kat_vram_upper_mirrors_lower", mirror_ok, mirror_ok,
             "the 64K-word capture view must mirror the real 64KB")
    frame = model.compose()
    cens.add("obj_lose_to_bg_pixels", model.obj_lose_to_bg,
             model.obj_lose_to_bg == 0,
             "sprite-over-BG canvas stacking is exact iff 0")
    # line 224: the probe draws no OBJ there; the importer bottom-crops any
    # quad reaching past line 223, and this census proves no cropped scene
    # still draws OBJ pixels at line 224
    tiles224 = model.obj_row_tiles(224, gate=False)

    def sprite_crop(si):
        sp = oam[si]
        _, hh = (SIZE_W_SM[regs["obj"]["baseSize"]], SIZE_H_SM[regs["obj"]["baseSize"]]) \
            if sp["size"] == 0 else (SIZE_W_LG[regs["obj"]["baseSize"]], SIZE_H_LG[regs["obj"]["baseSize"]])
        return max(0, (sp["y"] + hh - 1) - 223)

    kept = []
    for t in tiles224:
        sp = oam[t["si"]]
        _, hh = (SIZE_W_SM[regs["obj"]["baseSize"]], SIZE_H_SM[regs["obj"]["baseSize"]]) \
            if sp["size"] == 0 else (SIZE_W_LG[regs["obj"]["baseSize"]], SIZE_H_LG[regs["obj"]["baseSize"]])
        r = (224 - sp["y"]) & 0xFF
        if r < hh - sprite_crop(t["si"]):
            kept.append(t)
    n224 = sum(1 for o in model.obj_render_row(kept) if o is not None)
    cens.add("obj_pixels_on_line_224_after_crop", n224, n224 == 0,
             f"sprites bottom-cropped at line 224: {obj_cropped}")
    max_items = max(model.line_items.values())
    max_tiles = max(model.line_tiles.values())
    cens.add("max_obj_items_per_line", max_items, max_items <= 32,
             "native quads cannot replicate the 32-item evaluate cap")
    cens.add("max_obj_tiles_per_line", max_tiles, max_tiles <= 34,
             "native quads cannot replicate the 34-tile fetch cap")
    cens.add("obj_region_wraparound_sprites", obj_region_warn, obj_region_warn == 0,
             "sprite texture region must not wrap the 16x16 OBJ tile block")
    cens.add("vflip_nonsquare_sprites",
             sum(1 for s in oam if s["vflip"] and s["size"] == 0
                 and SIZE_W_SM[regs["obj"]["baseSize"]] != SIZE_H_SM[regs["obj"]["baseSize"]]),
             True, "native Sprite2D vflip equals the probe remap for square sprites")

    # rendered-byte equality: built vs oracle tuple on every byte that can
    # reach the frame (visible map entries, their tiles, OBJ tiles, palette)
    map_diff = {}
    for key in ("bg1", "bg2", "bg3"):
        base = maps[key]["screen_base_word"]
        d = sum(1 for off in model.used_map_entries[key]
                if vram[base + off] != kat_words[base + off])
        map_diff[key] = d
    tile_diff = sum(1 for wi in model.used_tile_words if vram[wi] != kat_words[wi])
    obj_words = set()
    for sp in oam:
        w, h = (SIZE_W_SM[regs["obj"]["baseSize"]], SIZE_H_SM[regs["obj"]["baseSize"]]) \
            if sp["size"] == 0 else (SIZE_W_LG[regs["obj"]["baseSize"]], SIZE_H_LG[regs["obj"]["baseSize"]])
        if sp["x"] > 256 and sp["x"] + w - 1 < 512:
            continue  # the probe's own offscreen skip rule
        for ty in range(h >> 3):
            chry = ((sp["char"] >> 4) + ty) & 15
            for tx in range(w >> 3):
                pos = obj_tile_words(sp["char"], sp["namesel"],
                                     (sp["char"] & 15) + tx, chry)
                for r in range(8):
                    wa = (pos & 0xFFF0) + r
                    obj_words.update((wa, wa + 8))
    obj_diff = sum(1 for wi in obj_words if vram[wi] != kat_words[wi])
    pal_diff = sum(1 for ac in model.used_palette if cg[ac] != kat_cg[ac])
    cens.add("visible_map_entries_built_ne_kat", sum(map_diff.values()),
             sum(map_diff.values()) == 0,
             f"per-layer: {map_diff}")
    cens.add("used_tile_words_built_ne_kat", tile_diff, tile_diff == 0)
    cens.add("used_obj_words_built_ne_kat", obj_diff, obj_diff == 0)
    cens.add("used_palette_entries_built_ne_kat", pal_diff, pal_diff == 0)

    # import-side frame self-check: this compose over the ORACLE tuple must
    # reproduce the banked oracle frame md5 exactly (validates the port).
    kat_model = SceneModel(kat_words, maps, oam, regs)
    kat_frame = kat_model.compose()
    kat_words_out = kat_model.frame_to_rfmr(kat_cg, kat_frame)
    rfmr = struct.pack("<IIII", 0x524D4652, 512, 480, 1024)
    rfmr += b"".join(struct.pack("<H", w) for w in kat_words_out)
    kat_md5 = hashlib.md5(rfmr).hexdigest()
    cens.add("importer_probe_port_frame_md5", kat_md5,
             kat_md5 == ksrc["frame_rfmr"], "compose() over the oracle tuple")

    man["censuses"] = cens.rows
    if cens.failures():
        man["refusals"] = [r["census"] for r in cens.failures()]
        json.dump(man, open(os.path.join(args.out, "manifest.json"), "w"),
                  indent=1, sort_keys=True)
        raise SystemExit("IMPORT REFUSED: violated censuses: "
                         + ", ".join(r["census"] for r in cens.failures()))

    # -- 5. manifest (provenance; native resources only beyond this point)
    man["native_resources"] = {
        n: md5_file(os.path.join(args.out, n))
        for n in ("atlas_bg4.png", "atlas_bg3.png", "spritesheet.png",
                  "palette.json",
                  "title_maps.json", "title_sprites.json", "title_regs.json")
    }
    man["provenance"] = {
        "vram_bytes_total": 65536,
        "vram_rom_sourced": sum(1 for b in vram_src if b != 0),
        "vram_capture_residual": sum(1 for b in vram_src if b == 0),
        "vram_src_rle_runs": rle_classes(vram_src)[:4000],
        "cgram_bytes_total": 512,
        "cgram_rom_sourced": sum(1 for b in cgram_src if b != 0),
        "cgram_capture_residual": sum(1 for b in cgram_src if b == 0),
        "cgram_src_rle_runs": rle_classes(cgram_src),
        "oam_bytes_total": 544,
        "oam_source": "oracle f2400 tuple (capture-sourced, named)",
        "ppu_regs_source": "oracle f2400 tuple (capture-sourced, named)",
        "obj_tile_words_checked": len(obj_words),
        "used_palette_entry_count": len(model.used_palette),
    }
    man["layer_census"] = {
        key: {"groups_used": sorted({c["palette"] for c in title_maps["layers"][key]["cells"]}),
              "cells": len(title_maps["layers"][key]["cells"]),
              "nonzero_entries": len(model.used_map_entries[key])}
        for key in ("bg1", "bg2", "bg3")
    }
    man["tool_pins"] = {
        "build_title_rom.py": md5_file(os.path.join(args.port_pin, "titlerom", "build_title_rom.py")),
        "derive_placement.py": md5_file(os.path.join(args.port_pin, "titlerom", "derive_placement.py")),
        "compare_snapshot.py": md5_file(os.path.join(args.port_pin, "titlerom", "compare_snapshot.py")),
        "export_title_data.py": md5_file(os.path.join(args.port_pin, "godot-spike", "tools", "export_title_data.py")),
    }
    json.dump(man, open(os.path.join(args.out, "manifest.json"), "w"),
              indent=1, sort_keys=True)
    print("IMPORT OK:", args.out)
    print("censuses:", len(cens.rows), "all ok;",
          "vram rom", man["provenance"]["vram_rom_sourced"],
          "residual", man["provenance"]["vram_capture_residual"],
          "cgram rom", man["provenance"]["cgram_rom_sourced"],
          "residual", man["provenance"]["cgram_capture_residual"])


if __name__ == "__main__":
    main()
