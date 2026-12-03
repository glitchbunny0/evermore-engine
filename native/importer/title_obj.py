#!/usr/bin/env python3
"""title_obj.py — port-008 title OBJ importer: the sprite tiles and starting OBJ palettes of the title, from the ROM.

Reads the owner ROM behind the shared ROM gate and emits native resources: one indexed OBJ atlas per title state
(512 8x8 tiles, one palette index per pixel, two 256-tile pages, 16 tiles per atlas row) and the starting OBJ palette
rows. SNES layouts (4bpp planes, CGRAM bytes, VRAM word addresses) exist only inside this importer and in the check
(native/checks/obj_check.py); the resources hold native fields only.

The law (engine sites are opcode-checked by md5; run-time facts are named anchors with the spike that carried them):

  The title's OBJ tiles do not come from the BG tile loader ($8C:CC4F: 232 calls f405..419, none after) and not from a
  ROM-sourced VRAM DMA: they are the sprite-tile cache. A request (tile id $DD, cache slot Y) runs one of two
  unpackers in bank $80 and the NMI handler ($80:8268..$80:82E8) DMAs the staged records into VRAM:

    16x16 request  slot dest   word $80:9538 + 2*Y            ($80:9723..9733, STA $163E,Y)
                   table       $EE:0000 + 3*id: word offset (bytes 0..1), bank byte b (byte 2)  ($80:9741..9754)
                   b bit 7 set   bank = b + $5A, MASKED stream: 8 groups ($80:9758..$80:A2DE)
                   b bit 7 clear bank = b + $DA, RAW 128 bytes                                  ($80:A2DF..$80:A4B3)
                   NMI: 64 bytes (tiles n, n+1) to dest, then 64 bytes (tiles n+16, n+17) to dest | $100
    8x8 request    slot dest   word $6000 + 16*Y            ($80:A4D2..A4ED, ASL x3, ADC #$6000, STA $15D8,Y)
                   table       $D9:0000 + 3*id; bank = b + $52 masked (2 groups, $80:A517..) / b + $D2 raw ($80:A7F9..)
                   NMI: 32 bytes to dest
    MASKED group   one mask byte, then for mask bits 0..7 in order: bit set = a zero word, bit clear = the next
                   literal word of the stream (2 bytes); a group is 8 words (16 bytes).

  Anchors (what the title requested, in order): the 51 requests of f0..2075 (frame, size, slot, tile id) from the
  lead's census (receipt census5 of port-008, one interactive oracle run, exec arms after the table-pointer load of
  the four unpack paths); the OBJ palette rows: fill byte at $80:8000 over bytes 32..511, pieces
  $90:BEB2@386, $90:BED2@418, $90:AD72@450, $90:AE12@482 (placement: unique content match in the f1638 CGRAM).

Native output (--out, a private generated dir, never committed):
  obj_atlas_<state>.png   128x256 gray, 512 tiles of 8x8 (tile t at column t%16, row t//16; tile 0..255 = name page
                          0, 256..511 = name page 1), pixel = palette index 0..15
  obj_palette.json        8 OBJ palette rows x 16 colours (15-bit BGR words), the title's starting rows
  obj_states.json         states, the requests applied per state, OBJ register constants
  manifest.json           sites, anchors, counts, md5s
"""
import argparse
import hashlib
import json
import os
import struct
import sys
import zlib

sys.dont_write_bytecode = True

# ------- opcode-checked law sites: name -> (address, length, md5 of the exact bytes)
SITES = {
    "nmi_lists": (0x808268, 129, "fe819f2b07638d2741923458d851da36"),
    "slot_dest16": (0x809723, 53, "936c7892dff2311e18eb7628945a9fa7"),
    "unpack16_masked": (0x809758, 2951, "75b2c95866a7962ada44d23faddfd21a"),
    "unpack16_raw": (0x80A2DF, 469, "5f9dd43c7f0e0d97ebe07f60a2afc27f"),
    "slot_dest8": (0x80A4D2, 69, "60779dbc31e2dc65f9294df388d61dc8"),
    "unpack8_masked": (0x80A517, 736, "5215ba33ee69c590b6d68be3479b80e3"),
    "unpack8_raw": (0x80A7F9, 135, "bf83ea284a364bbae0328b0462d97082"),
}

# ------- law constants read from opcode operands at the sites (checked below against the site bytes)
SLOT_TABLE16 = 0x809538      # word table of the 16x16 slot destinations (LDA $809538,X at $80:972D)
TILE_TABLE16 = 0xEE0000      # LDA $EE0000,X / $EE0001,X at $80:9741 / $80:9750
TILE_TABLE8 = 0xD90000       # LDA $D90000,X / $D90001,X at $80:A4FB / $80:A50A
BANK_ADD = {(16, True): 0x5A, (16, False): 0xDA, (8, True): 0x52, (8, False): 0xD2}   # ADC #$xx00 immediates
OBJ_BASE_WORD = 0x6000       # LDA #$6000 at $80:A4E8 (8x8 slot dest = base + 16*slot) / OBJ name base of the title
GROUPS = {16: 8, 8: 2}       # mask groups per request: 64 words / 16 words

# ------- capture-sourced anchors (value + spike): run-time facts not read from a ROM site
LOADS = [  # [frame, size, slot, tile id]: the 51 sprite-tile requests of f0..2075 (census5)
    [1635, 16, 0, 2275], [1635, 16, 1, 2277], [1635, 16, 2, 2279], [1635, 16, 3, 2278], [1635, 16, 4, 2274],
    [1635, 16, 5, 2276], [1635, 16, 6, 2280], [1635, 16, 7, 2281], [1636, 16, 8, 4788], [1636, 8, 0, 6273],
    [1636, 8, 1, 6274], [1636, 8, 2, 6275], [1636, 8, 3, 6276], [1636, 8, 4, 6277], [1636, 8, 5, 6278],
    [1638, 16, 9, 2282], [1643, 8, 6, 6279], [1658, 8, 7, 6280], [1660, 8, 8, 6281], [1801, 16, 10, 4807],
    [1801, 16, 11, 4789], [1801, 16, 12, 4791], [1801, 16, 13, 4792], [1801, 16, 14, 4793], [1801, 16, 15, 4794],
    [1801, 16, 16, 4795], [1801, 16, 17, 4796], [1801, 16, 18, 4797], [1801, 16, 19, 4798], [1801, 16, 20, 4799],
    [1801, 16, 21, 4800], [1801, 16, 22, 4801], [1802, 16, 23, 4802], [1802, 16, 24, 4803], [1802, 16, 25, 4804],
    [1802, 16, 26, 4805], [1802, 16, 27, 4806], [2035, 16, 28, 4790], [2037, 16, 29, 4808], [2039, 16, 30, 4809],
    [2039, 16, 31, 4810], [2039, 16, 32, 4811], [2039, 16, 33, 4812], [2040, 16, 34, 4813], [2040, 16, 35, 4814],
    [2040, 16, 36, 4815], [2040, 16, 37, 4816], [2041, 16, 38, 4817], [2041, 16, 39, 4818], [2042, 16, 40, 4819],
    [2042, 16, 41, 4820],
]
# state name -> last request frame applied (the oracle OBJ area changes only at these boundaries; the sprite-tile
# cache DMA lands in the vblank after the request, so a snapshot at frame F holds the requests of frames <= F-1)
STATES = [("partial", 1637), ("bolt", 1660), ("text", 1802), ("press", 2042)]
OBJ_REGS = {"base_size": 0, "name_select": 0, "tile_base_word": 0x6000, "page_gap_words": 0x1000,
            "priority": [2, 3, 6, 9]}
PAL_FILL = {"src": 0x808000, "from": 32, "to": 512}
PAL_PIECES = [[0x90BEB2, 30, 386], [0x90BED2, 30, 418], [0x90AD72, 30, 450], [0x90AE12, 30, 482]]

ATLAS_W, ATLAS_H = 128, 256   # 16 x 32 tiles


class ImportRefusal(Exception):
    """Named refusal of the importer (before any output is written)."""


def md5b(b):
    return hashlib.md5(b).hexdigest()


def md5_file(p):
    with open(p, "rb") as f:
        return md5b(f.read())


def fo(a):
    return a & 0x3FFFFF


def check_sites(rom):
    rows = []
    for name, (addr, n, want) in sorted(SITES.items()):
        got = bytes(rom[fo(addr):fo(addr) + n])
        if md5b(got) != want:
            raise ImportRefusal("site %s (%06X): bytes differ from the law" % (name, addr))
        rows.append({"site": "%06X" % addr, "name": name, "bytes": n})
    # the operands the constants above are read from
    def at(addr, want, what):
        if bytes(rom[fo(addr):fo(addr) + len(want)]) != bytes(want):
            raise ImportRefusal("operand %s at %06X differs" % (what, addr))
    at(0x80972D, [0xBF, 0x38, 0x95, 0x80], "slot table 16 (LDA long,X)")
    at(0x809741, [0xBF, 0x01, 0x00, 0xEE], "tile table 16 high read")
    at(0x80974A, [0x69, 0x00, 0x5A], "bank add 16 masked (ADC #$5A00)")
    at(0x80A2DF, [0x69, 0x00, 0xDA], "bank add 16 raw (ADC #$DA00)")
    at(0x80A4E8, [0x69, 0x00, 0x60], "8x8 slot dest base (ADC #$6000)")
    at(0x80A4FB, [0xBF, 0x01, 0x00, 0xD9], "tile table 8 high read")
    at(0x80A504, [0x69, 0x00, 0x52], "bank add 8 masked (ADC #$5200)")
    at(0x80A7F9, [0x69, 0x00, 0xD2], "bank add 8 raw (ADC #$D200)")
    return rows


def rd16(rom, a):
    return rom[fo(a)] | rom[fo(a) + 1] << 8


def table_entry(rom, size, tile_id):
    tab = TILE_TABLE16 if size == 16 else TILE_TABLE8
    o = fo(tab) + 3 * tile_id
    if o + 3 > len(rom):
        raise ImportRefusal("tile id %d outside the ROM table" % tile_id)
    off = rom[o] | rom[o + 1] << 8
    b = rom[o + 2]
    masked = bool(b & 0x80)
    bank = (b + BANK_ADD[(size, masked)]) & 0xFF
    if bank < 0xC0:
        raise ImportRefusal("tile id %d size %d: stream bank %02X is not a ROM bank" % (tile_id, size, bank))
    return off, bank, masked


def decode_request(rom, size, tile_id):
    """the request's tile words as bytes: 128 (16x16) or 32 (8x8); returns (data, stream address, masked, consumed)"""
    off, bank, masked = table_entry(rom, size, tile_id)
    addr = bank << 16 | off
    p = fo(addr)
    nbytes = 128 if size == 16 else 32
    if not masked:
        if p + nbytes > len(rom):
            raise ImportRefusal("raw stream of tile id %d runs past the ROM" % tile_id)
        return bytes(rom[p:p + nbytes]), addr, False, nbytes
    out = bytearray()
    q = p
    for _ in range(GROUPS[size]):
        if q >= len(rom):
            raise ImportRefusal("masked stream of tile id %d runs past the ROM" % tile_id)
        m = rom[q]
        q += 1
        for k in range(8):
            if m >> k & 1:
                out += b"\0\0"
            else:
                if q + 2 > len(rom):
                    raise ImportRefusal("masked stream of tile id %d runs past the ROM" % tile_id)
                out += rom[q:q + 2]
                q += 2
    return bytes(out), addr, True, q - p


def slot_dest(rom, size, slot):
    if size == 16:
        return rd16(rom, SLOT_TABLE16 + 2 * slot)
    return OBJ_BASE_WORD + 16 * slot


def tile_pixels(tile32):
    """32 bytes of a SNES 4bpp tile -> 64 palette indices (importer-internal layout)"""
    px = []
    for r in range(8):
        p0, p1, p2, p3 = tile32[2 * r], tile32[2 * r + 1], tile32[16 + 2 * r], tile32[17 + 2 * r]
        for c in range(8):
            s = 7 - c
            px.append((p0 >> s & 1) | (p1 >> s & 1) << 1 | (p2 >> s & 1) << 2 | (p3 >> s & 1) << 3)
    return px


def apply_request(tiles, rom, size, slot, tile_id):
    """place one request into tiles (dict tile index -> 64 indices); returns the row"""
    data, addr, masked, used = decode_request(rom, size, tile_id)
    dest = slot_dest(rom, size, slot)
    rel = dest - OBJ_BASE_WORD
    if rel < 0 or rel >= 0x2000 or rel % 16:
        raise ImportRefusal("slot %d size %d: destination %04X outside the OBJ area" % (slot, size, dest))
    base = rel // 16
    if size == 16:
        # four 8x8 tiles: n, n+1 (first 64 bytes), n+16, n+17 (second 64 bytes)
        for i, d in enumerate((0, 1, 16, 17)):
            if base + d >= 512:
                raise ImportRefusal("slot %d: tile %d outside the 512-tile area" % (slot, base + d))
            tiles[base + d] = tile_pixels(data[32 * i:32 * i + 32])
    else:
        tiles[base] = tile_pixels(data)
    return {"size": size, "slot": slot, "id": tile_id, "dest": "%04X" % dest, "stream": "%06X" % addr,
            "masked": masked, "stream_bytes": used}


def write_png_gray(path, w, h, pix):
    raw = b"".join(b"\x00" + bytes(pix[y * w:(y + 1) * w]) for y in range(h))

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))
    png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
    with open(path, "wb") as f:
        f.write(png)


def atlas_pixels(tiles):
    pix = [0] * (ATLAS_W * ATLAS_H)
    for t, px in tiles.items():
        tx, ty = t % 16, t // 16
        for r in range(8):
            for c in range(8):
                pix[(8 * ty + r) * ATLAS_W + 8 * tx + c] = px[8 * r + c]
    return pix


def palette_rows(rom):
    cg = bytearray(512)
    fb = rom[fo(PAL_FILL["src"])]
    for i in range(PAL_FILL["from"], PAL_FILL["to"]):
        cg[i] = fb
    for src, n, off in PAL_PIECES:
        a = fo(src)
        cg[off:off + n] = rom[a:a + n]
    return [[cg[256 + 32 * r + 2 * i] | cg[256 + 32 * r + 2 * i + 1] << 8 for i in range(16)] for r in range(8)]


def build(rom):
    site_rows = check_sites(rom)
    states = []
    tiles = {}
    applied = []
    rows_by_state = {}
    for name, last in STATES:
        for rq in LOADS:
            if rq[0] <= last and rq not in applied:
                row = apply_request(tiles, rom, rq[1], rq[2], rq[3])
                row["frame"] = rq[0]
                applied.append(rq)
                rows_by_state.setdefault(name, []).append(row)
        states.append((name, last, dict((k, list(v)) for k, v in tiles.items())))
    if len(applied) != len(LOADS):
        raise ImportRefusal("requests after the last state boundary")
    return site_rows, states, rows_by_state, palette_rows(rom)


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom", required=True)
    ap.add_argument("--re-pin", default=os.path.expanduser("~/repos/soe-re"), help="soe-re pin export root (rom_gate)")
    ap.add_argument("--out", required=True, help="generated native resources dir (private)")
    args = ap.parse_args(argv)
    tools = os.path.join(args.re_pin, "tools")
    if not os.path.isfile(os.path.join(tools, "rom_gate.py")):
        sys.stderr.write("REFUSED: tools/rom_gate.py not found under pin %s\n" % args.re_pin)
        return 2
    sys.path.insert(0, tools)
    import rom_gate as RG  # noqa: E402
    try:
        rom, rev, rom_md5 = RG.gate_file(args.rom)[:3]
    except RG.RomGateRefusal as e:
        sys.stderr.write("%s: %s\n" % (RG.REFUSAL_PREFIX, e))
        return 2
    try:
        site_rows, states, rows_by_state, pal = build(rom)
    except ImportRefusal as e:
        sys.stderr.write("%s: %s\n" % (RG.REFUSAL_PREFIX, e))
        return 2
    os.makedirs(args.out, exist_ok=True)
    files = {}
    for name, last, tiles in states:
        p = os.path.join(args.out, "obj_atlas_%s.png" % name)
        write_png_gray(p, ATLAS_W, ATLAS_H, atlas_pixels(tiles))
        files["obj_atlas_%s.png" % name] = md5_file(p)
    pp = os.path.join(args.out, "obj_palette.json")
    with open(pp, "w") as f:
        json.dump({"format": "8 OBJ palette rows x 16 colours, 15-bit BGR words (bits 0-4 red, 5-9 green, 10-14 blue)",
                   "rows": pal}, f, sort_keys=True)
    files["obj_palette.json"] = md5_file(pp)
    ps = os.path.join(args.out, "obj_states.json")
    with open(ps, "w") as f:
        json.dump({"atlas": {"width": ATLAS_W, "height": ATLAS_H, "tile_px": 8, "per_row": 16, "pages": 2,
                             "pixel": "palette index 0..15"},
                   "obj": OBJ_REGS,
                   "states": [{"name": n, "last_request_frame": last, "atlas": "obj_atlas_%s.png" % n,
                               "tiles": len(t), "requests": rows_by_state.get(n, [])} for n, last, t in states]},
                  f, sort_keys=True, indent=1)
    files["obj_states.json"] = md5_file(ps)
    man = {"mission": "port-008 title OBJ", "rom": {"md5": rom_md5, "revision": rev},
           "importer_md5": md5_file(os.path.abspath(__file__)), "sites": site_rows,
           "anchors": {"loads": LOADS, "states": STATES, "palette_fill": PAL_FILL, "palette_pieces": PAL_PIECES,
                       "obj_regs": OBJ_REGS},
           "counts": {"sites": len(SITES), "requests": len(LOADS), "states": len(states),
                      "tiles_by_state": dict((n, len(t)) for n, last, t in states)},
           "native_resources": files}
    with open(os.path.join(args.out, "manifest.json"), "w") as f:
        json.dump(man, f, indent=1, sort_keys=True)
    print("IMPORT OK:", args.out)
    print("sites", len(SITES), "checked; requests", len(LOADS), "; states", len(states),
          "; tiles by state", dict((n, len(t)) for n, last, t in states))
    return 0


if __name__ == "__main__":
    sys.exit(main())
