#!/usr/bin/env python3
"""demo_sprites.py — importer: the attract demo's sprite graphics and card glyphs, native (mission port-042).

Reads, from the owner ROM (revision G) behind the shared gate (tools/rom_gate.py of a soe-re pin export):

  * the sprite tile records the cache-miss loaders expand (port-039's engine/sprites/loaders.gd transcribes the
    loaders; this module is their graphics side as a data importer):
      16x16 pieces  80:96FD  record table EE:(3*id); the expansion is 128 bytes = four 4bpp characters; the first
                             64 bytes go to the cache slot's VRAM word, the next 64 to that word | $100
      8x8 pieces    80:A4B4  record table D9:(3*id); the expansion is 32 bytes = one 4bpp character
    A record is three bytes: a 16-bit pointer and a bank byte. Bank = (third byte + $5A) (16x16) / + $52 (8x8)
    when its bit 7 is set (a compressed record: N halves of 8 words, half k's header word at pointer+k; zero = 8
    raw words, else 4 groups of 2 header bits: both words zero / the first zero / the second zero / both from
    the stream), else (third byte + $DA) / (+ $D2) and the record is raw (64 / 16 words).
    The cache slot table 80:9538 (a VRAM word per 16x16 slot) maps a load queue entry back to its slot; an 8x8
    slot's VRAM word is $6000 + 16*slot (80:A4F6..A4FD).
  * the text path's glyph composition (the card images):
      window fill   8C:B2F2  rec1C*rec1E characters of 16 bytes, each a copy of the C4 pattern at rec26, into the
                             composition buffer (bank $7F) at rec18 (a DMA through the WRAM port)
      glyph draw    8C:A960  width = C4:[code-$20+wtab]; rows C4:[font+(code-$20)*gsize], one byte per row,
                             column-major in 8-pixel columns; per row the pen shift s = pen_x & 7 gives
                             v = (row << 8) >> s; the main bits v go to the 2bpp row at the pen, the shadow bits
                             v >> 1 to the row below; colour flags rec12 bits 0 (no shadow), 2 (alternate colours),
                             3 (main colour 3)
    The composition buffer is native: the provider hands the text path's calls (their registers, pen cells and
    window record) and this module composes the pixels from the ROM's font rows.

Code ranges are pinned by md5; a mismatch refuses by name (exit 2). The CLI writes a native atlas for the id
ranges given (16x16 and 8x8 records, 4bpp characters, id-indexed) into the gen root (private, never the repo):
  <gen root>/42-demo/demo_sprites/atlas16.bin, atlas8.bin, demo_sprites.json

usage: demo_sprites.py [--rom ROM] [--re-pin PIN] [--out DIR] [--ids16 A-B] [--ids8 A-B]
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
SCHEMA = "demo-sprites/1"

# code ranges pinned by md5: (label, bank, start, end exclusive, md5 of the range bytes)
PINS = [
    ("loader16_head", 0x80, 0x96FD, 0x975D, "92a43026df40e949a69483894dc0f76e"),
    ("loader16_halves", 0x80, 0x975D, 0xA2DF, "96b4a5764b185b7c67721120f1f75353"),
    ("loader8_head", 0x80, 0xA4B4, 0xA517, "a6ec4827a31ad4f62089586418fad7a8"),
    ("loader8_halves", 0x80, 0xA517, 0xA7F9, "bbf6759ec3b41f49a268332101676284"),
    ("slot_vram16", 0x80, 0x9538, 0x95F8, "42b415cf512093d6cd86404790700a96"),
    ("glyph_draw", 0x8C, 0xA960, 0xAB84, "919488c999a17273fccf88e3502beafd"),
    ("window_fill", 0x8C, 0xB2F2, 0xB353, "69b283df4b2d9a1756f99bfd99f9839c"),
]
REC16 = (0xEE, 0x5A00, 0xDA00, 8, 64)     # table bank, compressed bank add, raw bank add, halves, raw words
REC8 = (0xD9, 0x5200, 0xD200, 2, 16)
SLOT16_TABLE = (0x80, 0x9538, 0x60)       # the 16x16 slots' VRAM words
SLOT8_BASE = 0x6000                       # 80:A4F6 ADC #$6000 (8x8 slot VRAM word = base + 16*slot)
FONT_BANK = 0xC4


class Refusal(Exception):
    pass


def md5_of(b):
    return hashlib.md5(bytes(b)).hexdigest()


def import_gate(re_pin):
    path = os.path.join(re_pin, "tools", "rom_gate.py")
    if not os.path.exists(path):
        raise Refusal("tools/rom_gate.py not found at %s" % path)
    sys.path.insert(0, os.path.join(re_pin, "tools"))
    import rom_gate  # noqa: E402  shared banked gate, unmodified
    return rom_gate


def gate_image(rom, re_pin):
    """the gated image (refusal by name: rom-hash-gate)"""
    RG = import_gate(re_pin)
    try:
        image = RG.gate_file(rom, EXPECT_REVISION)[0]
    except RG.RomGateRefusal as exc:
        raise Refusal("%s: %s" % (RG.REFUSAL_PREFIX, exc))
    return image


class Rom:
    """the gated image as the HiROM bus sees it (24-bit address & $3FFFFF)"""

    def __init__(self, image):
        self.d = bytes(image)

    def b(self, a):
        off = a & 0x3FFFFF
        if off >= len(self.d):
            raise Refusal('ROM address %06X outside the image (%d bytes)' % (a & 0xFFFFFF, len(self.d)))
        return self.d[off]

    def w(self, a):
        return self.b(a) | self.b(a + 1) << 8

    def range(self, bank, a0, a1):
        return bytes(self.b((bank << 16) + a) for a in range(a0, a1))


def check_pins(rom, pins=None):
    for label, bank, a0, a1, want in (PINS if pins is None else pins):
        got = md5_of(rom.range(bank, a0, a1))
        if got != want:
            raise Refusal("code pin %s %02X:%04X..%04X md5 %s, expected %s" % (label, bank, a0, a1 - 1, got, want))


class DemoGraphics:
    """the demo's sprite graphics (by record id) and the card glyph composition, from the gated image"""

    def __init__(self, image, pins=None):
        self.rom = Rom(image)
        check_pins(self.rom, pins)
        bank, a, n = SLOT16_TABLE
        self.slot16_vram = [self.rom.w((bank << 16) + a + 2 * i) for i in range(n)]
        self.slot16_of = {}
        for i, v in enumerate(self.slot16_vram):
            self.slot16_of.setdefault(v, i)
        self.cache = {}

    # ---------------------------------------------------------------- sprite records
    def expand(self, kind, rid):
        """one record's expansion (16x16: 128 bytes, 8x8: 32 bytes)"""
        key = (kind, rid)
        if key in self.cache:
            return self.cache[key]
        table, cadd, radd, halves, raw_words = REC16 if kind == 16 else REC8
        rom = self.rom
        x = (3 * rid) & 0xFFFF
        w1 = rom.w((table << 16) + x + 1)
        y = rom.w((table << 16) + x)
        out = bytearray(2 * halves * 8)
        if not w1 & 0x8000:
            db = ((w1 + radd) & 0xFFFF) >> 8
            base = db << 16
            for k in range(raw_words):
                v = rom.w(base + y + 2 * k)
                out[2 * k:2 * k + 2] = v.to_bytes(2, 'little')
            self.cache[key] = bytes(out)
            return self.cache[key]
        db = ((w1 + cadd) & 0xFFFF) >> 8
        base = db << 16

        def rd(off):
            return rom.w(base + y + off)

        def put(at, v):
            out[at:at + 2] = (v & 0xFFFF).to_bytes(2, 'little')

        for k in range(halves):
            hdr = rd(k)
            dst = 16 * k
            if hdr == 0:
                for j in range(8):
                    put(dst + 2 * j, rd(k + 1 + 2 * j))
                y = (y + 0x10) & 0xFFFF
                continue
            d = k + 1
            bits = hdr
            for g in range(4):
                w0 = dst + 4 * g
                c1 = bits & 1
                bits >>= 1
                c2 = bits & 1
                bits >>= 1
                if c1 and c2:
                    put(w0, 0)
                    put(w0 + 2, 0)
                elif c1:
                    put(w0, 0)
                    put(w0 + 2, rd(d))
                    y = (y + 2) & 0xFFFF
                elif c2:
                    put(w0, rd(d))
                    put(w0 + 2, 0)
                    y = (y + 2) & 0xFFFF
                else:
                    put(w0, rd(d))
                    put(w0 + 2, rd(d + 2))
                    y = (y + 4) & 0xFFFF
        self.cache[key] = bytes(out)
        return self.cache[key]

    def tile16_loads(self, vram_word, rid):
        """a 16x16 load: [(VRAM word, 64 bytes), (VRAM word | $100, 64 bytes)]"""
        data = self.expand(16, rid)
        return [(vram_word, data[:64]), (vram_word | 0x100, data[64:])]

    def tile8_load(self, vram_word, rid):
        return [(vram_word, self.expand(8, rid))]

    def slot16(self, vram_word):
        if vram_word not in self.slot16_of:
            raise Refusal('16x16 load to VRAM %04X: no cache slot has that word' % vram_word)
        return self.slot16_of[vram_word]

    @staticmethod
    def slot8(vram_word):
        if vram_word < SLOT8_BASE or (vram_word - SLOT8_BASE) % 16:
            raise Refusal('8x8 load to VRAM %04X: not a cache slot word' % vram_word)
        return (vram_word - SLOT8_BASE) // 16


def rec_word(rec, off):
    return rec[off] | rec[off + 1] << 8


class GlyphBuffer:
    """the text path's composition buffer (bank $7F, 64 KiB), composed natively from the C4 font rows.
    written[] marks the bytes a fill or a glyph produced (the provider serves only those)."""

    def __init__(self, gfx):
        self.rom = gfx.rom
        self.buf = bytearray(0x10000)
        self.written = bytearray(0x10000)

    def _set(self, a, v):
        a &= 0xFFFF
        self.buf[a] = v & 0xFF
        self.written[a] = 1

    def fill(self, rec):
        """8C:B2F2: rec1C*rec1E characters of 16 bytes from C4:rec26 into the buffer at rec18 (8-bit multiplier
        operands as the 16-bit store to $4202 hands them)"""
        a1c, a1e = rec_word(rec, 0x1C), rec_word(rec, 0x1E)
        v = ((a1c & 0xFF) << 8 | a1c >> 8) | a1e
        n = (v & 0xFF) * (v >> 8)
        src = rec_word(rec, 0x26)
        pat = bytes(self.rom.b((FONT_BANK << 16) + ((src + i) & 0xFFFF)) for i in range(16))
        base = rec_word(rec, 0x18)
        for t in range(n):
            for i in range(16):
                self._set(base + 16 * t + i, pat[i])
        return n

    def glyph(self, code, rec, pen_x, pen_row, wtab, rows, gsize, font):
        """8C:A960: one glyph at the pen; returns its width"""
        rom = self.rom
        c12 = (code - 0x20) & 0xFFFF
        width = rom.b((FONT_BANK << 16) + ((c12 + wtab) & 0xFFFF))
        v = ((c12 & 0xFF) << 8 | c12 >> 8) | gsize
        x = (font + (v & 0xFF) * (v >> 8)) & 0xFFFF
        v = ((pen_x & 0xF8) << 8) | rec_word(rec, 0x1E)
        s = pen_row + (v & 0xFF) * (v >> 8)
        p12 = s & 0xFFFF
        c = s >> 16
        p0c = (p12 + rec_word(rec, 0x1A) + c) & 0xFFFF
        step = rec_word(rec, 0x20)
        flags = rec[0x12]
        y = (2 * p12 + rec_word(rec, 0x18)) & 0xFFFF
        p0a = y
        shift = pen_x & 7
        col = 8
        buf = self.buf
        while True:
            for _ in range(rows if rows else 0x10000):
                b = rom.b((FONT_BANK << 16) + x)
                v = ((b << 8) >> shift) & 0xFFFF
                sh = v >> 1
                e, f, g, h = v & 0xFF, v >> 8, sh & 0xFF, sh >> 8
                y2 = (y + 2 * step) & 0xFFFF
                if flags & 4:
                    if not flags & 1:
                        self._set(y + 3, buf[(y + 3) & 0xFFFF] & ~h)
                        self._set(y + 2, buf[(y + 2) & 0xFFFF] | h)
                    self._set(y, buf[y] & ~f)
                    self._set(y + 1, buf[(y + 1) & 0xFFFF] | f)
                    if not flags & 1:
                        self._set(y2 + 3, buf[(y2 + 3) & 0xFFFF] & ~g)
                        self._set(y2 + 2, buf[(y2 + 2) & 0xFFFF] | g)
                    self._set(y2, buf[y2] & ~e)
                    self._set(y2 + 1, buf[(y2 + 1) & 0xFFFF] | e)
                else:
                    if not flags & 1:
                        self._set(y + 2, buf[(y + 2) & 0xFFFF] & ~h)
                        self._set(y + 3, buf[(y + 3) & 0xFFFF] | h)
                    if not flags & 8:
                        self._set(y + 1, buf[(y + 1) & 0xFFFF] & ~f)
                    else:
                        self._set(y + 1, buf[(y + 1) & 0xFFFF] | f)
                    self._set(y, buf[y] | f)
                    if not flags & 1:
                        self._set(y2 + 2, buf[(y2 + 2) & 0xFFFF] & ~g)
                        self._set(y2 + 3, buf[(y2 + 3) & 0xFFFF] | g)
                    if not flags & 8:
                        self._set(y2 + 1, buf[(y2 + 1) & 0xFFFF] & ~e)
                    else:
                        self._set(y2 + 1, buf[(y2 + 1) & 0xFFFF] | e)
                    self._set(y2, buf[y2] | e)
                x = (x + 1) & 0xFFFF
                y = (y + 2) & 0xFFFF
            if ((col - width) & 0xFFFF) < 0x8000:       # 8C:AB30 LDA $42 / CMP $08 / BPL
                break
            col += 8
            p0c = (p0c + step) & 0xFFFF
            p0a = (p0a + 2 * step) & 0xFFFF
            y = p0a
        return width

    def event(self, e):
        rec = bytes.fromhex(e['rec'])
        if e['kind'] == 'win_fill':
            return self.fill(rec)
        return self.glyph(e['a'] & 0xFFFF, rec, e['pen_x'], e['pen_row'], e['wtab'], e['rows'], e['gsize'],
                          e['font'])

    def read(self, a, n):
        """bytes of the buffer at a bank-$7F address; None when any byte was never composed natively"""
        idx = [(a + i) & 0xFFFF for i in range(n)]
        if not all(self.written[i] for i in idx):
            return None
        return bytes(self.buf[i] for i in idx)


def parse_range(s):
    a, _, b = s.partition('-')
    return range(int(a, 0), int(b or a, 0) + 1)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--rom', default=ROM_DEFAULT)
    ap.add_argument('--re-pin', default=RE_PIN_DEFAULT)
    ap.add_argument('--out', default=None)
    ap.add_argument('--ids16', default='0-8191')
    ap.add_argument('--ids8', default='0-8191')
    args = ap.parse_args(argv)
    try:
        rom = os.path.expanduser(args.rom)
        image = gate_image(rom, os.path.expanduser(args.re_pin))
        md5 = md5_of(image)
        gfx = DemoGraphics(image)
        out = args.out or os.path.join(os.environ.get('PORT_GEN_ROOT') or os.path.join(GEN_ROOT_DEFAULT, md5[:8]),
                                       '42-demo', 'demo_sprites')
        os.makedirs(out, exist_ok=True)
        meta = {'schema': SCHEMA, 'rom_md5': md5, 'atlas': {}}
        for kind, ids in ((16, parse_range(args.ids16)), (8, parse_range(args.ids8))):
            name = 'atlas%d.bin' % kind
            outside = 0
            with open(os.path.join(out, name), 'wb') as f:
                for rid in ids:
                    try:
                        f.write(gfx.expand(kind, rid))
                    except Refusal:
                        outside += 1          # an id past the record table whose record names no image byte
                        f.write(bytes(128 if kind == 16 else 32))
            meta['atlas'][name] = {'first': ids[0], 'count': len(ids), 'bytes_each': 128 if kind == 16 else 32,
                                   'ids_outside_image': outside,
                                   'md5': md5_of(open(os.path.join(out, name), 'rb').read())}
        meta['slot16_vram'] = gfx.slot16_vram
        meta['slot8_base'] = SLOT8_BASE
        with open(os.path.join(out, 'demo_sprites.json'), 'w') as f:
            json.dump(meta, f, indent=1, sort_keys=True)
        print('demo_sprites', out, json.dumps(meta['atlas'], sort_keys=True))
    except Refusal as exc:
        msg = str(exc) if str(exc).startswith('REFUSED') else 'REFUSED %s' % exc
        sys.stderr.write(msg + '\n')
        print(msg)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main())
