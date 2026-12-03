#!/usr/bin/env python3
"""title_palette.py — importer: the title's sprite-palette window, its load pieces and the fade's source
words, read from named ROM sites (mission port-012).

Reads, from the owner ROM (revision G) behind the shared gate:
  * the fill byte at $80:8000 the palette fill writes over CGRAM bytes 32..511 (the port-008 palette fill);
  * the four 30-byte palette pieces at $90:BEB2, $90:BED2, $90:AD72, $90:AE12 and their staging offsets
    (CGRAM bytes 386/418/450/482; the port-008 piece placement) — the fade blends from these words.
Byte ranges are pinned by md5 (the digest of the bytes, not the bytes). A mismatch refuses by name (exit 2,
no output). Output: one JSON resource in the gen root (private; never in the repository):
  <gen root>/13-title-palette/title_palette.json   gen root = $PORT_GEN_ROOT or ~/.local/share/evermore/port-gen/<md5[:8]>/

Flow laws the resource carries as named constants (the per-frame check proves them on both draws):
  * the thread loads: the thread_spawn arg0 selects the staging byte range the thread's copy refreshes and a
    DMA ships to CGRAM two frames later (window bytes 128..189 for arg0 25625, 160..189 for arg0 25685);
  * the title-start black set: the text-palette window words still black at the module start (word offsets
    64..77, 80..84 and 94 of the 127-word window); the loads write them at the title's text-palette loads.

usage: title_palette.py [--rom ROM] [--out DIR]
"""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True

ROM_DEFAULT = os.path.expanduser("~/roms/soe/soe-G.sfc")
RE_PIN_DEFAULT = os.path.expanduser(os.environ.get("SOERE_PATH", "~/repos/soe-re"))
GEN_ROOT_DEFAULT = os.path.expanduser("~/.local/share/evermore/port-gen")
EXPECT_REVISION = "G"
SCHEMA = "title-palette/1"

# the staging window: source cells $7E:6187 + offset 258, destination cells $7E:65F1 + offset 258 (the wE
# window), 127 words; the DMA maps window word k to CGRAM word 129 + k (bytes 258..511, sprite rows 8..15)
WINDOW = {"src_base": 0x7E6187, "dest_base": 0x7E65F1, "offset": 258, "words": 127, "cgram_first_word": 129}

# the palette fill: the byte at $80:8000, written over CGRAM bytes 32..511 (port-008 PAL_FILL)
FILL_SITE = 0x808000

# the four 30-byte pieces of the composed window: (label, rom site, byte count, CGRAM byte, md5 of the
# bytes) — the port-008 placement; the first two are the ones the title's text-palette loads write
PIECES = [
    ("piece_beb2", 0x90BEB2, 30, 386, "f68c2da8f8d39a2de803d9fc8dd37943"),
    ("piece_bed2", 0x90BED2, 30, 418, "b9ba1bc482a53ca1beec84ef6f407184"),
    ("piece_ad72", 0x90AD72, 30, 450, "7bcbd7822031410c642338e2407751c5"),
    ("piece_ae12", 0x90AE12, 30, 482, "2af569023cef77c3a8f1fb65bc77cd8f"),
]

# the fifth piece: the press-start thread's refresh image (the M388 law's interval d and its zero tail),
# placed over the same staging bytes as piece_bed2 by the second thread load
PIECE_BEF2 = ("piece_bef2", 0x90BEF2, 30, 418, "f6635c68f1065e50e734e3213ecbc973")

# the thread loads: thread_spawn arg0 -> the staging window byte range (half-open) the thread's copy
# refreshes and a DMA ships to CGRAM two frames later; the image is composed from the named pieces with
# the fill word over the piece gap (window bytes 158..159)
LOAD_DEFS = [
    {"spawn_arg": 25625, "from_byte": 128, "to_byte": 190,
     "pieces": ["piece_beb2", "piece_bed2"]},
    {"spawn_arg": 25685, "from_byte": 160, "to_byte": 190,
     "pieces": ["piece_bef2"]},
]

# the title-start black set: window word offsets still black when the module's window opens (the words the
# two loads write); the per-frame equality at the window start is the proof
BLACK_OFFSETS = list(range(64, 78)) + list(range(80, 85)) + [94]


def fo(addr):
    """file offset of a bus address (HiROM)"""
    return ((addr >> 16) & 0x3F) << 16 | (addr & 0xFFFF)


def md5_bytes(b):
    return hashlib.md5(b).hexdigest()


def piece_cgram_byte(label):
    for l2, _s2, _n2, c2, _m2 in list(PIECES) + [PIECE_BEF2]:
        if l2 == label:
            return c2
    raise Refusal("no piece named %s" % label)


def build(data, md5):
    fb = data[fo(FILL_SITE)]
    win = bytearray(254)
    for i in range(len(win)):
        win[i] = fb
    pins = {}
    by_label = {}
    for label, site, n, cg, expect in list(PIECES) + [PIECE_BEF2]:
        a = fo(site)
        piece = data[a:a + n]
        got = md5_bytes(piece)
        if got != expect:
            raise Refusal("piece %s at %02X:%04X md5 %s does not match the pin %s" % (
                label, site >> 16, site & 0xFFFF, got, expect))
        pins[label] = {"range": "%02X:%04X..%04X" % (site >> 16, site & 0xFFFF, (site & 0xFFFF) + n),
                       "md5": got}
        off = cg - WINDOW["offset"]
        if off < 0 or off + n > len(win):
            raise Refusal("piece %s lands outside the staging window" % label)
        by_label[label] = piece
        if label != "piece_bef2":
            win[off:off + n] = piece     # the composed window holds the four port-008 pieces
    loads = []
    for ld in LOAD_DEFS:
        img = bytearray()
        cur = ld["from_byte"]
        for lb in ld["pieces"]:
            if lb not in by_label:
                raise Refusal("load piece %s is not a named piece" % lb)
            off = piece_cgram_byte(lb) - WINDOW["offset"]
            if off < cur:
                raise Refusal("load pieces overlap out of order")
            img += bytes([fb]) * (off - cur)         # the fill word over the piece gap
            img += by_label[lb]
            cur = off + len(by_label[lb])
        if cur > ld["to_byte"]:
            raise Refusal("load image overruns its range")
        img += bytes([fb]) * (ld["to_byte"] - cur)
        loads.append({"spawn_arg": ld["spawn_arg"], "from_byte": ld["from_byte"],
                      "to_byte": ld["to_byte"], "words": [img[2 * i] | img[2 * i + 1] << 8
                                                          for i in range(len(img) // 2)]})
    words = [win[2 * i] | win[2 * i + 1] << 8 for i in range(WINDOW["words"])]
    if len(BLACK_OFFSETS) != len(set(BLACK_OFFSETS)):
        raise Refusal("black offsets repeat")
    for o in BLACK_OFFSETS:
        if not 0 <= o < WINDOW["words"]:
            raise Refusal("black offset %d outside the window" % o)
    for ld in loads:
        if not 0 <= ld["from_byte"] < ld["to_byte"] <= len(win):
            raise Refusal("load range %d..%d outside the window" % (ld["from_byte"], ld["to_byte"]))
    return {
        "schema": SCHEMA,
        "rom": {"revision": EXPECT_REVISION, "md5": md5},
        "window": WINDOW,
        "fill": {"site": FILL_SITE, "byte": fb},
        "pieces": [{"label": lb, "site": st, "bytes": n, "cgram_byte": cg}
                   for lb, st, n, cg, _m in list(PIECES) + [PIECE_BEF2]],
        "window_words": words,
        "loads": loads,
        "init": {"black_offsets": BLACK_OFFSETS},
        "pins": pins,
        "counts": {"window_words": len(words), "pieces": len(PIECES) + 1, "loads": len(loads),
                   "black_words": len(BLACK_OFFSETS)},
    }


class Refusal(Exception):
    pass


def inside_git_tree(path):
    probe = os.path.realpath(os.path.expanduser(path))
    while True:
        if os.path.exists(os.path.join(probe, ".git")):
            return True
        parent = os.path.dirname(probe)
        if parent == probe:
            return False
        probe = parent


def gate_rom(re_pin, rom):
    path = os.path.join(re_pin, "tools", "rom_gate.py")
    if not os.path.isfile(path):
        raise Refusal("tools/rom_gate.py not found at %s" % path)
    sys.path.insert(0, os.path.dirname(path))
    import rom_gate  # noqa: E402  shared banked gate, unmodified
    try:
        _, rev, md5 = rom_gate.gate_file(rom, EXPECT_REVISION)
    except rom_gate.RomGateRefusal as exc:
        raise Refusal("rom-hash-gate: %s" % exc)
    return md5


def main(argv=None):
    ap = argparse.ArgumentParser(description="title palette importer (port-012)")
    ap.add_argument("--rom", default=ROM_DEFAULT)
    ap.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    ap.add_argument("--out", default=None)
    args = ap.parse_args(argv)
    rom = os.path.abspath(os.path.expanduser(args.rom))
    try:
        md5 = gate_rom(args.re_pin, rom)
        with open(rom, "rb") as f:
            data = f.read()
        res = build(data, md5)
        out = args.out
        if out is None:
            root = os.environ.get("PORT_GEN_ROOT") or os.path.join(GEN_ROOT_DEFAULT, md5[:8])
            out = os.path.join(root, "13-title-palette", "title_palette")
        out = os.path.abspath(os.path.expanduser(out))
        if inside_git_tree(out):
            raise Refusal("output %s lies inside a git work tree" % out)
    except Refusal as exc:
        sys.stderr.write("REFUSED title-palette: %s\n" % exc)
        return 2
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "title_palette.json")
    text = json.dumps(res, indent=1, sort_keys=True) + "\n"
    with open(path, "w") as f:
        f.write(text)
    sys.stdout.write("title_palette %s\n" % path)
    sys.stdout.write("md5 %s\n" % hashlib.md5(text.encode()).hexdigest())
    sys.stdout.write("window_words %d pieces %d loads %d black_words %d fill_byte %02X\n" % (
        res["counts"]["window_words"], res["counts"]["pieces"], res["counts"]["loads"],
        res["counts"]["black_words"], res["fill"]["byte"]))
    for k, v in sorted(res["pins"].items()):
        sys.stdout.write("pin %s %s md5 %s\n" % (k, v["range"], v["md5"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
