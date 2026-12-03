#!/usr/bin/env python3
"""import_splash.py — M496 splash importer, rung 1: the static splash scene
built from the ROM alone.

Transcribes the splash build script of $80:B3E6-$80:B53B (site law from the
lead spike spikes/06-static-rebuild/s06.py) as an importer: every build
parameter is read at its named instruction site in the owner ROM behind the
shared ROM gate, opcode checked per site. The three format-3 streams decode
through the importer-owned romkit/tools/fmt3.py copied UNMODIFIED (zero ring;
stale ring reads refuse). The boot state completes the scene: VRAM power-on
zeros (the boot fixed-source VRAM fill sources the ROM zero pair), OAM
power-on zero (no OAM writer in the splash build window), and the static
PPU register fields read at their boot/f7 writer sites (writer census from
the lead spike spikes/08-ppu-static/s08.out; kind and value re-derived here
from the ROM instruction bytes).

Native outputs (--out, a private/generated directory, never committed):
  atlas_bg12.png    the 4bpp BG1/BG2 tile block (8x8 indexed tiles, one
                    palette index per pixel)
  atlas_bg3.png     the 2bpp BG3 tile block (8x8 indexed tiles)
  splash_maps.json  ONE BG1/BG2 tile-map layer resource (both layers read
                    this map and these tiles) plus the BG3 layer (the map
                    at word $0800: the fill word covers the map's first
                    entries, the 3 ROM rows overwrite block entries
                    $A0/$C0/$E0, the remaining entries stay zero)
  palette.json      256-entry colour list (raw 15-bit entry word after the
                    PPU's bit-15 drop + display colour per entry)
  splash_regs.json  the static PPU register fields (values and writer
                    kinds read at the named sites) + the OAM declaration
  manifest.json     provenance: site table, decode rows, tool md5s; no ROM
                    bytes and no tile bytes (numbers, addresses, md5s only)

SNES images (VRAM/CGRAM/OAM byte images) exist only inside this importer
and the splash check tool — never in the emitted resources.
"""
import argparse
import hashlib
import importlib.util
import json
import os
import struct
import sys
import zlib

sys.dont_write_bytecode = True

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# ---------------------------------------------------------------- sites
# The splash build script, every parameter at its named instruction site
# (address = PC of the opcode; the value is the instruction's immediate).
# Site list and opcode law: lead spike s06.py (28 opcode-checked sites).
LDA, LDX, LDY, STA, STZ = 0xA9, 0xA2, 0xA0, 0x8D, 0x9C
BUILD_SITES = [
    # (address, opcode, param) — the three fmt3 decode/upload rows
    (0x80B43C, LDA, "dec0.src_lo"), (0x80B441, LDA, "dec0.src_hi"),
    (0x80B45E, LDA, "dec0.vdst"), (0x80B468, LDX, "dec0.n"),
    (0x80B46F, LDA, "dec1.src_lo"), (0x80B474, LDA, "dec1.src_hi"),
    (0x80B491, LDA, "dec1.vdst"), (0x80B49B, LDX, "dec1.n"),
    (0x80B4A2, LDA, "dec2.src_lo"), (0x80B4A7, LDA, "dec2.src_hi"),
    (0x80B4C4, LDA, "dec2.vdst"), (0x80B4CE, LDX, "dec2.n"),
    # the BG3 map fill (word, count) and its map base
    (0x80B4D5, LDA, "fill.vaddr"), (0x80B4DB, LDA, "fill.word"),
    (0x80B4DE, LDX, "fill.count"),
    # the 3-row ROM copy (dest law vdst + 0x20*k)
    (0x80B4E7, LDA, "rows.src_lo"), (0x80B4EC, LDA, "rows.src_hi"),
    (0x80B4F1, LDA, "rows.vdst"), (0x80B4FB, LDX, "rows.xw"),
    (0x80B4FE, LDY, "rows.y"),
    # the two palette transfers
    (0x80B505, LDA, "pal0.src_lo"), (0x80B50A, LDA, "pal0.src_hi"),
    (0x80B50F, LDA, "pal0.cdst"), (0x80B519, LDX, "pal0.n"),
    (0x80B520, LDA, "pal1.src_lo"), (0x80B525, LDA, "pal1.src_hi"),
    (0x80B52A, LDA, "pal1.cdst"), (0x80B534, LDX, "pal1.n"),
]
PAL_ZERO_SITE = (0x80B656, LDA, "pal_zero.word")
# pal_zero width law (s06.py:32): the lead reads ONE operand byte here —
# lda #$02 ; sta $2121 ; 4 x stz $2122. The 16-bit site read would swallow
# the next opcode as the high byte (r1 defect, repaired this round).

# Static PPU register fields: (reg, post_pc of the last writer). Writer
# census: lead spike s08.out (frames 0..60 batch watch; boot/f7 writers).
# Kind and value are re-derived from the ROM bytes at the site below.
REG_SITES = [
    (0x2101, 0x80B3ED), (0x2105, 0x80B40B), (0x2106, 0x808045),
    (0x2107, 0x80B3F2), (0x2108, 0x80B3F7), (0x2109, 0x80B3FC),
    (0x210A, 0x808051), (0x210B, 0x80B401), (0x210C, 0x80B406),
    (0x2123, 0x808382), (0x2124, 0x808388), (0x2125, 0x80838E),
    (0x2126, 0x8080C5), (0x2127, 0x8080C8), (0x2128, 0x8080CB),
    (0x2129, 0x8080CE), (0x212A, 0x8080D1), (0x212B, 0x8080D4),
    (0x212C, 0x80B415), (0x212D, 0x80B41A), (0x212E, 0x80B41D),
    (0x212F, 0x80B420), (0x2130, 0x80B439), (0x2131, 0x80B434),
    (0x2132, 0x8080ED), (0x2133, 0x8080F0),
]


class ImportRefusal(Exception):
    """Named refusal of the importer (before any output is written)."""


def md5b(b):
    return hashlib.md5(b).hexdigest()


def md5_file(p):
    return md5b(open(p, "rb").read())


def fo(a):
    return a & 0x3FFFFF


# ------------------------------------------------------------ SNES reads
def read_sites(rom):
    """Read every build parameter at its named site, opcode checked."""
    vals = {}
    rows = []
    for addr, op, name in BUILD_SITES + [PAL_ZERO_SITE]:
        if rom[fo(addr)] != op:
            raise ImportRefusal(
                "site %06X (%s): opcode %02X is not %02X"
                % (addr, name, rom[fo(addr)], op))
        if name == "pal_zero.word":
            v = rom[fo(addr) + 1]          # 8-bit read: the s06.py:32 law
        else:
            v = rom[fo(addr) + 1] | rom[fo(addr) + 2] << 8
        vals[name] = v
        rows.append({"site": "%06X" % addr, "opcode": "%02X" % op,
                     "param": name, "immediate": "%04X" % v})
    script = {
        "dec": [
            {"src": vals["dec%d.src_lo" % i] | vals["dec%d.src_hi" % i] << 16,
             "vdst": vals["dec%d.vdst" % i], "n": vals["dec%d.n" % i]}
            for i in range(3)],
        "fill": {"vaddr": vals["fill.vaddr"], "word": vals["fill.word"],
                 "count": vals["fill.count"]},
        "rows": {"src": vals["rows.src_lo"] | vals["rows.src_hi"] << 16,
                 "vdst": vals["rows.vdst"], "xw": vals["rows.xw"],
                 "y": vals["rows.y"]},
        "pal": [
            {"src": vals["pal%d.src_lo" % i] | vals["pal%d.src_hi" % i] << 16,
             "cdst": vals["pal%d.cdst" % i], "n": vals["pal%d.n" % i]}
            for i in range(2)],
        "pal_zero": {"word": vals["pal_zero.word"], "nbytes": 4},
    }
    return script, rows


def read_reg_fields(rom):
    """Derive kind and value of every static PPU register field from the ROM
    instruction bytes at its writer site (post_pc from the S08 census)."""
    out = []
    for reg, post in REG_SITES:
        p = fo(post)
        op = rom[p - 3]
        wrote = rom[p - 2] | rom[p - 1] << 8
        if op not in (STA, STZ):
            raise ImportRefusal(
                "reg $%04X writer at %06X: store opcode %02X is not "
                "STA/STZ" % (reg, post, op))
        if wrote != reg:
            raise ImportRefusal(
                "reg $%04X writer at %06X stores to $%04X" % (reg, post, wrote))
        if op == STZ:
            out.append({"reg": "$%04X" % reg, "value": 0, "kind": "stz",
                        "post_pc": "%06X" % post, "store_site": "%06X" % fo(post - 3)})
            continue
        if rom[p - 5] == LDA:            # lda #imm (8-bit A), 2 bytes before the store
            out.append({"reg": "$%04X" % reg, "value": rom[p - 4], "kind": "imm",
                        "post_pc": "%06X" % post, "imm_site": "%06X" % fo(post - 5),
                        "store_site": "%06X" % fo(post - 3)})
        elif rom[p - 6] == LDA:          # lda #imm16 (16-bit A), 3 bytes
            out.append({"reg": "$%04X" % reg, "value": rom[p - 5], "kind": "imm",
                        "post_pc": "%06X" % post, "imm_site": "%06X" % fo(post - 6),
                        "store_site": "%06X" % fo(post - 3)})
        elif rom[p - 6] == 0xAD:         # lda abs; sta reg — boot shadow copy
            src = rom[p - 5] | rom[p - 4] << 8
            out.append({"reg": "$%04X" % reg, "value": 0, "kind": "sta-abs",
                        "post_pc": "%06X" % post, "lda_abs": "$%04X" % src,
                        "store_site": "%06X" % fo(post - 3),
                        "note": "copies the WRAM shadow; the boot WRAM fill "
                                "sources the ROM zero pair, so the shadow is "
                                "zero at this write"})
        else:
            raise ImportRefusal(
                "reg $%04X writer at %06X: no LDA #imm / LDA abs before the "
                "store" % (reg, post))
    return out


# ------------------------------------------------------- SNES image build
def build_vram(rom, script):
    """The splash VRAM byte image (65536 bytes) from the ROM alone:
    power-on zeros, the three fmt3 placements, the 576-word BG3 map fill,
    the 3 ROM rows by the vdst+0x20*k dest law."""
    vram = bytearray(65536)
    dec_rows = []
    for d in script["dec"]:
        r = FMT3.decode_stream(rom[fo(d["src"]):fo(d["src"]) + 0x10000], None)
        if r.stale_reads != 0:
            raise ImportRefusal(
                "decode at %06X: ring has %d stale reads (zero-ring "
                "independence refused)" % (d["src"], r.stale_reads))
        if len(r.out) != d["n"]:
            raise ImportRefusal(
                "decode at %06X: decoded %d bytes, site says %d"
                % (d["src"], len(r.out), d["n"]))
        vram[2 * d["vdst"]:2 * d["vdst"] + d["n"]] = r.out
        dec_rows.append({"src": "%06X" % d["src"], "vdst_word": "%04X" % d["vdst"],
                         "bytes": d["n"], "out_md5": md5b(r.out),
                         "body_bytes": r.body_bytes, "literals": r.literals,
                         "copies": r.copies, "stale_reads": r.stale_reads})
    f = script["fill"]
    for i in range(f["count"]):
        a = 2 * ((f["vaddr"] + i) & 0x7FFF)
        vram[a] = f["word"] & 0xFF
        vram[a + 1] = (f["word"] >> 8) & 0xFF
    rows = script["rows"]
    row_law = [rows["vdst"] + 0x20 * k for k in range(rows["y"])]
    for k in range(rows["y"]):
        s = fo(rows["src"]) + k * 2 * rows["xw"]
        a = 2 * row_law[k]
        vram[a:a + 2 * rows["xw"]] = rom[s:s + 2 * rows["xw"]]
    return vram, dec_rows, row_law


def build_cgram(rom, script):
    """The splash CGRAM byte image (512 bytes): the two palette transfers
    with the PPU's 15-bit store (bit 15 of the high byte dropped), then the
    ramp words zeroed by the 4x stz $2122 tail."""
    cg = bytearray(512)
    pal_rows = []
    for p in script["pal"]:
        cg[2 * p["cdst"]:2 * p["cdst"] + p["n"]] = rom[fo(p["src"]):fo(p["src"]) + p["n"]]
        pal_rows.append({"src": "%06X" % p["src"], "cdst": p["cdst"],
                         "bytes": p["n"]})
    pz = script["pal_zero"]
    cg[2 * pz["word"]:2 * pz["word"] + pz["nbytes"]] = bytes(pz["nbytes"])
    for i in range(1, 512, 2):        # the PPU stores 15 bits: bit 15 dropped
        cg[i] &= 0x7F
    return cg, pal_rows


# ------------------------------------------------------- native resources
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


def read_gray_png(path):
    data = open(path, "rb").read()
    pos, w, h, idat = 8, None, None, b""
    while pos < len(data):
        ln = int.from_bytes(data[pos:pos + 4], "big")
        tag = data[pos + 4:pos + 8]
        if tag == b"IHDR":
            w = int.from_bytes(data[pos + 8:pos + 12], "big")
            h = int.from_bytes(data[pos + 12:pos + 16], "big")
        elif tag == b"IDAT":
            idat += data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
    raw = zlib.decompress(idat)
    px = bytearray()
    for y in range(h):
        px += raw[y * (w + 1) + 1:(y + 1) * (w + 1)]
    return w, h, px


def emit_atlas(path, words_base, vram, tiles, bpp):
    """Indexed 8x8 tile atlas for a tile block: tile t = the 16 words
    (4bpp, planes 2/3 at +8) or 8 words (2bpp) at words_base + t*(4*bpp)."""
    cols = 16
    rows = (tiles + cols - 1) // cols
    step = 4 * bpp
    px = bytearray(cols * 8 * rows * 8)
    for t in range(tiles):
        tx, ty = (t % cols) * 8, (t // cols) * 8
        for r in range(8):
            w0 = vram[2 * (words_base + t * step + r)] \
                | vram[2 * (words_base + t * step + r) + 1] << 8
            if bpp == 4:
                w1 = vram[2 * (words_base + t * step + r + 8)] \
                    | vram[2 * (words_base + t * step + r + 8) + 1] << 8
            for c in range(8):
                p0 = (w0 >> (7 - c)) & 1
                p1 = (w0 >> (15 - c)) & 1
                v = p0 | p1 << 1
                if bpp == 4:
                    p2 = (w1 >> (7 - c)) & 1
                    p3 = (w1 >> (15 - c)) & 1
                    v |= p2 << 2 | p3 << 3
                px[(ty + r) * (cols * 8) + tx + c] = v
    write_gray_png(path, cols * 8, rows * 8, px)
    return {"tiles": tiles, "cols": cols, "rows": rows, "bpp": bpp,
            "words_base": "%04X" % words_base, "png": os.path.basename(path)}


def atlas_to_words(path, words_base, tiles, bpp):
    """Inverse of emit_atlas: the atlas PNG back to its VRAM words."""
    w, h, px = read_gray_png(path)
    cols = w // 8
    step = 4 * bpp
    words = {}
    for t in range(tiles):
        tx, ty = (t % cols) * 8, (t // cols) * 8
        for r in range(8):
            w0 = w1 = 0
            for c in range(8):
                p = px[(ty + r) * w + tx + c]
                w0 |= (p & 1) << (7 - c)
                w0 |= ((p >> 1) & 1) << (15 - c)
                if bpp == 4:
                    w1 |= ((p >> 2) & 1) << (7 - c)
                    w1 |= ((p >> 3) & 1) << (15 - c)
            words[words_base + t * step + r] = w0
            if bpp == 4:
                words[words_base + t * step + r + 8] = w1
    return words


def decode_entry(w):
    return {"char_i": w & 0x3FF, "palette": (w >> 10) & 7,
            "prio": (w >> 13) & 1, "flip_h": bool(w & 0x4000),
            "flip_v": bool(w & 0x8000)}


def encode_entry(e):
    w = e["char_i"] | e["palette"] << 10 | e["prio"] << 13
    if e["flip_h"]:
        w |= 0x4000
    if e["flip_v"]:
        w |= 0x8000
    return w


def entry_cells(w, hx, vx, entry_index):
    """One map entry as its 16x16-metatile expansion: four 8px cells, each
    carrying the entry's raw char_i (exact re-encode) and its own resolved
    block tile (the rendering coordinate), the entry flips travelling on
    the cell (same sub-tile selection law as the certified title import)."""
    d = decode_entry(w)
    cells = []
    for cy in range(2):
        for cx in range(2):
            bt = d["char_i"]
            if (cx != 0) != d["flip_h"]:
                bt += 1
            if (cy != 0) != d["flip_v"]:
                bt += 16
            cells.append({"x": hx * 2 + cx, "y": vx * 2 + cy,
                          "entry_index": entry_index, "entry_char_i": d["char_i"],
                          "palette": d["palette"], "prio": d["prio"],
                          "flip_h": d["flip_h"], "flip_v": d["flip_v"],
                          "block_tile": bt})
    return cells


def emit_maps(vram, path, fill_word, fill_count):
    """splash_maps.json — the ONE BG1/BG2 tile-map layer resource (both
    layers read this map at word 0 and these tiles at word $4000) and the
    BG3 layer (map at word $0800; the fill word covers the map's first
    `fill_count` entries, the 3 ROM rows overwrite block entries
    $A0/$C0/$E0, the remaining entries stay power-on zero)."""
    bg12_entries = [vram[2 * off] | vram[2 * off + 1] << 8
                    for off in range(1024)]
    bg12_cells = []
    for off, w in enumerate(bg12_entries):
        bg12_cells.extend(entry_cells(w, off & 31, off >> 5, off))
    bg3_cells = []
    for off in range(1024):
        w = vram[2 * (0x800 + off)] | vram[2 * (0x800 + off) + 1] << 8
        bg3_cells.extend(entry_cells(w, off & 31, off >> 5, off))
    maps = {
        "note": "native tile-map layers; cell = atlas tile + palette group "
                "+ flips + priority bit; entry_index + entry_char_i carry "
                "the exact map entry for the state check's re-encode",
        "layers": {
            "bg12": {
                "note": "ONE layer resource for BG1 and BG2: both regs "
                        "($2107/$2108 = 0) read this map at word 0 and both "
                        "tile bases ($210B = $44) read these tiles at word "
                        "$4000",
                "bpp": 4, "screen_base_word": "0000",
                "tiledata_base_word": "4000", "atlas": "atlas_bg12.png",
                "cell_px": 8, "meta_px": 16, "map_entries": 1024,
                "cells": bg12_cells,
            },
            "bg3": {
                "note": "BG3 layer: map at word $0800 ($2109 = $08), tiles "
                        "at word $2000 ($210C = $02), 16x16 metatiles; the "
                        "fill word covers the map's first entries (count in "
                        "fill_block), the 3 ROM rows sit at block entries "
                        "$A0/$C0/$E0 (dest law vdst+0x20*k), and the map's "
                        "remaining entries stay power-on zero",
                "bpp": 2, "screen_base_word": "0800",
                "tiledata_base_word": "2000", "atlas": "atlas_bg3.png",
                "cell_px": 8, "meta_px": 16, "map_entries": 1024,
                "fill_block": {"vaddr_word": "0800",
                               "word": "%04X" % fill_word,
                               "count": fill_count},
                "cells": bg3_cells,
            },
        },
    }
    with open(path, "w") as f:
        json.dump(maps, f, indent=1, sort_keys=True)
    return maps


def colour5_to_display(c5):
    return ((c5 << 3) | (c5 >> 2)) & 0xFF


def emit_palette(cg, pal_rows, path):
    entries = []
    for i in range(256):
        w = cg[2 * i] | cg[2 * i + 1] << 8
        entries.append({
            "index": i,
            "bgr555": w,
            "rgb": [colour5_to_display(w & 31),
                    colour5_to_display((w >> 5) & 31),
                    colour5_to_display((w >> 10) & 31)],
        })
    doc = {"note": "native colour list; bgr555 = the raw entry word after "
                   "the PPU's 15-bit store (bit 15 dropped); rgb = display "
                   "colour (bit-replicated 5->8); ramp words 2/3 zeroed by "
                   "the 4x stz $2122 tail",
           "transfers": pal_rows, "entries": entries}
    with open(path, "w") as f:
        json.dump(doc, f, indent=1, sort_keys=True)
    return doc


def emit_regs(regs, path):
    doc = {"note": "static PPU register fields of the splash scene, read at "
                   "the boot/f7 writer sites (writer census: lead spike "
                   "s08.out); OAM is the power-on zero (no OAM writer in "
                   "the splash build window)",
           "oam": {"bytes": 544, "state": "power-on-zero"},
           "regs": regs}
    with open(path, "w") as f:
        json.dump(doc, f, indent=1, sort_keys=True)
    return doc


# ------------------------------------------------------------------ main
def resolve_module(pin, rel_default, name):
    """Module path from the pin export when given, else repo-relative."""
    if pin:
        return os.path.join(pin, name)
    return os.path.join(REPO, rel_default)


def import_fmt3(port_pin):
    # port_pin is a retained compatibility argument; codecs always belong to
    # this importer, never to staging, PYTHONPATH, a re-pin or a cached module.
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                        "romkit", "tools", "fmt3.py")
    if not os.path.isfile(path):
        raise ImportRefusal("romkit/tools/fmt3.py not found at %s" % path)
    spec = importlib.util.spec_from_file_location("romkit_fmt3", path)
    assert spec and spec.loader, "romkit codec not loadable: " + path
    fmt3 = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(fmt3)
    return fmt3, path


def import_rom_gate(re_pin):
    path = resolve_module(re_pin, os.path.join("tools", "rom_gate.py"),
                          os.path.join("tools", "rom_gate.py"))
    if not os.path.isfile(path):
        raise ImportRefusal("tools/rom_gate.py not found at %s" % path)
    directory = os.path.dirname(path)
    if directory not in sys.path:
        sys.path.insert(0, directory)
    import rom_gate  # noqa: E402  the shared banked gate, imported unmodified
    return rom_gate, path


FMT3 = None
ROM_GATE = None


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom", required=True)
    ap.add_argument("--re-pin", default=None,
                    help="soe-re pin export root (banked rom_gate)")
    ap.add_argument("--port-pin", default=None,
                    help="compatibility option; fmt3 always comes from this importer's romkit")
    ap.add_argument("--out", required=True,
                    help="generated native resources dir (private)")
    args = ap.parse_args(argv)

    global FMT3, ROM_GATE
    FMT3, fmt3_path = import_fmt3(args.port_pin)
    ROM_GATE, gate_path = import_rom_gate(args.re_pin)

    # the shared ROM gate, before anything else (and before --out exists)
    try:
        rom, rev, rom_md5 = ROM_GATE.gate_file(args.rom)
    except ROM_GATE.RomGateRefusal as e:
        sys.stderr.write("%s: %s\n" % (ROM_GATE.REFUSAL_PREFIX, e))
        return 2

    script, site_rows = read_sites(rom)
    regs = read_reg_fields(rom)
    vram, dec_rows, row_law = build_vram(rom, script)
    cg, pal_rows = build_cgram(rom, script)

    tiles12 = script["dec"][0]["n"] // 32       # 4bpp: 32 bytes per tile
    tiles3 = script["dec"][2]["n"] // 16        # 2bpp: 16 bytes per tile
    os.makedirs(args.out, exist_ok=True)
    a12 = emit_atlas(os.path.join(args.out, "atlas_bg12.png"), 0x4000,
                     vram, tiles12, 4)
    a3 = emit_atlas(os.path.join(args.out, "atlas_bg3.png"), 0x2000,
                    vram, tiles3, 2)
    maps = emit_maps(vram, os.path.join(args.out, "splash_maps.json"),
                     script["fill"]["word"], script["fill"]["count"])
    pal = emit_palette(cg, pal_rows, os.path.join(args.out, "palette.json"))
    regdoc = emit_regs(regs, os.path.join(args.out, "splash_regs.json"))

    kinds = {}
    for r in regs:
        kinds[r["kind"]] = kinds.get(r["kind"], 0) + 1
    vram_rom_sourced = sum(
        1 for d in script["dec"] for _ in range(d["n"]))
    vram_rom_sourced += script["rows"]["y"] * 2 * script["rows"]["xw"]
    man = {
        "mission": "M496 splash import rung 1",
        "rom": {"md5": rom_md5, "revision": rev},
        "tools": {"fmt3.py": {"path_used": fmt3_path, "md5": md5_file(fmt3_path)},
                  "rom_gate.py": {"path_used": gate_path,
                                  "md5": md5_file(gate_path)}},
        "site_table": site_rows,
        "site_counts": {"opcode_checked_build_sites": len(site_rows),
                        "s06_opcode_checked_set": 28,
                        "register_writer_sites": len(regs),
                        "register_writer_kinds": kinds},
        "decodes": dec_rows,
        "row_copy": {"src": "%06X" % script["rows"]["src"],
                     "vdst_word": "%04X" % script["rows"]["vdst"],
                     "xw": script["rows"]["xw"], "y": script["rows"]["y"],
                     "dest_law": "vdst+0x20*k",
                     "dest_words": ["%04X" % w for w in row_law]},
        "fill": {"vaddr_word": "%04X" % script["fill"]["vaddr"],
                 "word": "%04X" % script["fill"]["word"],
                 "count": script["fill"]["count"]},
        "vram": {"bytes_total": 65536,
                 "init": "power-on zeros (the boot fixed-source VRAM fill "
                         "sources the ROM zero pair)",
                 "rom_sourced_bytes": vram_rom_sourced,
                 "fill_bytes": 2 * script["fill"]["count"]},
        "cgram": {"bytes_total": 512,
                  "masked_high_bytes": sum(1 for i in range(1, 512, 2)
                                           if (cg[i] & 0x80) == 0),
                  "zeroed_ramp_words": [2, 3]},
        "oam": {"bytes_total": 544, "state": "power-on-zero"},
        "atlases": {"bg12": a12, "bg3": a3},
        "native_resources": {
            n: md5_file(os.path.join(args.out, n))
            for n in ("atlas_bg12.png", "atlas_bg3.png", "splash_maps.json",
                      "palette.json", "splash_regs.json")},
    }
    with open(os.path.join(args.out, "manifest.json"), "w") as f:
        json.dump(man, f, indent=1, sort_keys=True)
    print("IMPORT OK:", args.out)
    print("sites", len(site_rows), "checked;",
          "register kinds", {k: kinds[k] for k in sorted(kinds)})
    print("decodes", [d["bytes"] for d in dec_rows],
          "row law", ["%04X" % w for w in row_law])
    return 0


if __name__ == "__main__":
    sys.exit(main())
