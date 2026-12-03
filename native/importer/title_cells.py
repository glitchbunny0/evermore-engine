#!/usr/bin/env python3
"""title_cells.py — importer: the title's cell-step chain resource (mission port-014).

Reads, from the owner ROM (revision G) behind the shared gate, every table the zone cell-step
chain consumes, decodes the two compressed blocks, and writes one JSON resource into the gen
root (private; never in the repository):

  <gen root>/14-title-cells/title_cells.json    gen root = $PORT_GEN_ROOT or
                                                ~/.local/share/evermore/port-gen/<md5[:8]>/

What it derives (laws: soe-re docs/title-cpu90-{index,payload,record}.md, M460/M462/M478/M514):
  * state0: the 4512-byte format-7 decoder output of the block at $A9:B636 (parameters base
    0x11A0, bound 96, y_init 6096, p0e_init 0; M460), as 2256 words — the initial state of every
    cell (the decoder call at f388 writes it to $7F:0000);
  * table: the 4572-byte format-3 decoder output of the block at $A9:BA0C, placed at bank-$7F
    offset 0x11A0 by the M394 cell rule (off = cell-0x11A0; j = off//8; pcol = (off%8)//2;
    lane = off%2; srcoff = 2*(pcol*762 + j) + lane; M462) — a step's new state indexes this
    table (byte offset = the state value) and the word there is the map word it writes;
  * records: per list, the record table at $A9:B630 + 2*list (word per list), records at
    $A9:C380 + table_word + 5*record (x1, y1, pointer word), width and height at $A9:C37E +
    pointer, and the mask/word stream that follows the height (M478). The walk stops at the
    first record whose rectangle leaves the 48x32 cell grid (list 0 holds 13 records, list 1
    holds 1; this count is also the limit clamp the engine applies);
  * constants: stride 48, list count 2, the setup return byte 1, the value bit that selects the
    +0x400 map block (bit 11 of the written word clear), the visible-frame delay 2.

Byte windows are pinned by md5 (digests only). A mismatch refuses by name (exit 2, no output).

usage: title_cells.py [--rom ROM] [--re-pin PIN] [--out DIR]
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
SCHEMA = "title-cells/1"

MASK16 = 0xFFFF
STATE_WORDS = 2256                     # 4512 bytes of format-7 output
STATE_DEST = 0x7F0000                  # the decoder call writes bank $7F from offset 0

# named ROM sites (bank:offset)
FMT7_SITE = 0xA9B636                   # format-7 block: fmt byte, dest word, stream
FMT7_BASE, FMT7_BOUND, FMT7_Y_INIT, FMT7_P0E = 0x11A0, 96, 6096, 0
FMT3_SITE = 0xA9BA0C                   # format-3 block: method byte, size word, stream
FMT3_SIZE_WORD = 4572                  # the upload size == the decode length (M462)
LAYOUT_PASSES, LAYOUT_PER_PASS_WORDS = 3, 762
TABLE_BASE = 0x11A0                    # bank-$7F offset the payload placement starts at
LIST_TABLE_SITE = 0xA9B630             # one word per list: the record-table offset
RECORD_BASE = 0xA9C380                 # record r of list l at RECORD_BASE + word[l] + 5r
STREAM_BASE = 0xA9C37E                 # width/height at STREAM_BASE + pointer word
STRIDE = 48                            # cell 0x08EE, the grid stride (M460 setup arm)
GRID_W, GRID_H = 48, 32                # the cell grid the destination law masks to

WIN2_OFFSET = 0x400                    # map-word offset added when the written word's bit 11 clear
WIN2_MASK = 0x0800
RETURN_BYTE = 1                        # the flag byte the setup routine returns (list 0 calls)
VISIBLE_DELAY = 2                      # edits of a pass at frame F are visible at F+2
LIST_COUNT = 2


class Refusal(Exception):
    pass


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


def w16(x):
    return x & MASK16


# ---- the format-7 decoder (ported from the banked $8C:9EFA transcription, soe-re M188/M460) ----
NIBBLE_CLASS = {}
for _n in (0, 1):
    NIBBLE_CLASS[(_n, 0)] = NIBBLE_CLASS[(_n, 1)] = "dp12+2"
NIBBLE_CLASS[(2, 0)] = "dp26+4"
NIBBLE_CLASS[(2, 1)] = "dp12+6"
NIBBLE_CLASS[(3, 0)] = NIBBLE_CLASS[(3, 1)] = "cursor"
for _n in (4, 5, 6, 7):
    NIBBLE_CLASS[(_n, 0)] = NIBBLE_CLASS[(_n, 1)] = "index"
for _n in range(8, 16):
    NIBBLE_CLASS[(_n, 0)] = NIBBLE_CLASS[(_n, 1)] = "dp26"


class Fmt7:
    """the identity-init, 5-bit-dispatch decoder machine (base/bound/y_init/p0e_init inputs)"""

    def __init__(self, stream, base, bound, y_init, p0e_init):
        mem = bytearray(0x10000)
        self.mem = mem
        self.s = stream
        self.dp06 = self.dp26 = self.dp12 = base
        self.dp0E = p0e_init
        self.dp0C = w16((p0e_init << 3) + base)
        self.dp10, self.dp14, v = 1, 0, p0e_init
        while v:
            self.dp10 = w16(self.dp10 << 1)
            self.dp14 += 1
            v >>= 1
        self.dp0A = 0
        self.Y = 0
        self.dp2E = bound
        A = X = base
        C = 0
        for _ in range(y_init + 1):          # the identity init writes y_init+1 groups
            for j in range(4):
                mem[w16(X + 2 * j)] = A & 0xFF
                mem[w16(X + 2 * j + 1)] = (A >> 8) & 0xFF
            t = A + 8 + C
            A = t & MASK16
            C = t >> 16
            X = A

    def _reader(self):
        if self.dp0A >= 8:
            self.dp0A &= 7
            self.pos += 1
        w = self.s[self.pos] | (self.s[self.pos + 1] << 8)
        w = w16((w << 8) | (w >> 8))
        return w16(w << self.dp0A)

    def run(self, max_steps=2_000_000):
        mem = self.mem
        self.pos = 0
        steps = 0
        while True:
            steps += 1
            if steps > max_steps:
                raise Refusal("format-7 decode exceeded the step limit")
            if self.Y == self.dp06:
                return
            s = self._reader()
            v = (s >> 11) & 0x1F
            cls = NIBBLE_CLASS[(v >> 1, v & 1)]
            A = 0
            if cls == "dp12+2":
                self.dp0A += 3
                X = self.dp12
                A = mem[w16(X + 2)] | (mem[w16(X + 3)] << 8)
            elif cls == "dp26+4":
                self.dp0A += 5
                X = self.dp26
                A = mem[w16(X + 4)] | (mem[w16(X + 5)] << 8)
            elif cls == "dp12+6":
                self.dp0A += 5
                X = self.dp12
                A = mem[w16(X + 6)] | (mem[w16(X + 7)] << 8)
            elif cls == "cursor":
                self.dp0A += 4
                A = self.dp0C
                self.dp0C = w16(self.dp0C + 8)
                self.dp0E = w16(self.dp0E + 1)
                if self.dp0E & self.dp10:
                    self.dp10 = w16(self.dp10 << 1)
                    self.dp14 += 1
            elif cls == "index":
                self.dp0A += 2
                if self.dp0A >= 8:
                    self.dp0A &= 7
                    self.pos += 1
                hi = (self._reader() >> 8) & 0xFF
                if self.dp14 < 9:
                    self.dp0A += self.dp14
                    idx = hi >> (8 - self.dp14)
                else:
                    self.dp0A = w16(self.dp0A + 8)
                    if self.dp0A >= 8:
                        self.dp0A &= 7
                        self.pos += 1
                    lo = (self._reader() >> 8) & 0xFF
                    win16 = w16((hi << 8) | lo)
                    self.dp0A = w16(self.dp0A + (self.dp14 - 8))
                    idx = win16 >> (16 - self.dp14)
                carry = (idx >> 13) & 1
                A = w16(w16(idx << 3) + self.dp06 + carry)
            else:
                self.dp0A += 1
                X = self.dp26
                A = mem[X] | (mem[w16(X + 1)] << 8)
            mem[self.Y] = A & 0xFF
            mem[w16(self.Y + 1)] = (A >> 8) & 0xFF
            if self.Y >= self.dp2E:
                X = self.dp26
                if A != (mem[w16(X + 4)] | (mem[w16(X + 5)] << 8)):
                    a2 = mem[X] | (mem[w16(X + 1)] << 8)
                    mem[w16(X + 4)] = a2 & 0xFF
                    mem[w16(X + 5)] = (a2 >> 8) & 0xFF
                    A = mem[self.Y] | (mem[w16(self.Y + 1)] << 8)
                mem[X] = A & 0xFF
                mem[w16(X + 1)] = (A >> 8) & 0xFF
            X = self.dp12
            if A != (mem[w16(X + 6)] | (mem[w16(X + 7)] << 8)):
                a2 = mem[w16(X + 2)] | (mem[w16(X + 3)] << 8)
                mem[w16(X + 6)] = a2 & 0xFF
                mem[w16(X + 7)] = (a2 >> 8) & 0xFF
                A = mem[self.Y] | (mem[w16(self.Y + 1)] << 8)
            mem[w16(X + 2)] = A & 0xFF
            mem[w16(X + 3)] = (A >> 8) & 0xFF
            self.dp12 = A
            self.Y = w16(self.Y + 2)
            if w16(self.Y - self.dp2E) & 0x8000:
                continue
            X = w16(self.Y - self.dp2E)
            self.dp26 = mem[X] | (mem[w16(X + 1)] << 8)


def _fmt3_window(w, k, zero_based):
    return w16(w << (k if zero_based else k + 1))


class Fmt3:
    """the LZ machine of the payload block (boot ring irrelevant: the literals fill it first)"""

    RING_LO, RING_HI = 0xA000, 0xB000

    def __init__(self, stream, dest, ring):
        self.mem = bytearray(0x10000)
        self.mem[self.RING_LO:self.RING_HI] = ring
        self.s = stream
        self.dp02 = dest
        self.dp08 = self.RING_LO
        self.dp0C = self.RING_HI
        self.dp0A = self.dp12 = self.Y = 0
        self.tokens = 0

    def _put(self, b):
        self.mem[self.dp02] = b
        self.mem[self.dp08] = b
        self.dp02 = w16(self.dp02 + 1)
        self.dp08 += 1
        if self.dp08 == self.dp0C:
            self.dp08 = self.RING_LO

    def _copy(self, tok):
        if tok < 0xFEE0 and (tok >> 4) == 0:
            return True
        cnt = (tok & 0xF) + 2
        X = 0x9FFF + (tok >> 4)
        wrap = tok >= 0xFEE0
        for _ in range(cnt):
            self._put(self.mem[X])
            X += 1
            if wrap and X == self.dp0C:
                X = self.RING_LO
        self.tokens += 1
        return False

    def run(self, max_steps=60_000_000):
        s = self.s
        steps = 0
        while True:
            steps += 1
            if steps > max_steps:
                raise Refusal("format-3 decode exceeded the step limit")
            w = s[self.Y] | (s[self.Y + 1] << 8)
            w = w16((w << 8) | (w >> 8))
            if w & (0x8000 >> self.dp0A):
                if self.dp0A >= 8:
                    self.dp0A &= 7
                    self.Y += 1
                    w = s[self.Y] | (s[self.Y + 1] << 8)
                    w = w16((w << 8) | (w >> 8))
                lit = (_fmt3_window(w, self.dp0A, False) >> 8) & 0xFF
                self._put(lit)
                self.dp0A += 1
                self.Y += 1
                continue
            if self.dp0A < 7:
                self.dp12 = _fmt3_window(w, self.dp0A, False) & 0xFF00
                self.dp0A += 1
                self.Y += 1
                if self.dp0A >= 9:
                    self.dp0A &= 7
                    self.Y += 1
                w2 = s[self.Y] | (s[self.Y + 1] << 8)
                w2 = w16((w2 << 8) | (w2 >> 8))
                w2 = _fmt3_window(w2, self.dp0A, True)
                self.Y += 1
                tok = self.dp12 | (w2 >> 8)
            elif self.dp0A == 7:
                wa = s[self.Y] | (s[self.Y + 1] << 8)
                wa = w16((wa << 8) | (wa >> 8))
                self.dp12 = (wa << 8) & 0xFF00
                self.dp0A += 1
                self.Y += 1
                w2 = s[self.Y] | (s[self.Y + 1] << 8)
                w2 = w16((w2 << 8) | (w2 >> 8))
                w2 = w16(w2 << 8)
                self.Y += 1
                self.dp0A = 0
                self.Y += 1
                tok = self.dp12 | (w2 >> 8)
                if self._copy(tok):
                    return
                continue
            else:
                self.dp0A = 0
                self.Y += 1
                wa = s[self.Y] | (s[self.Y + 1] << 8)
                wa = w16((wa << 8) | (wa >> 8))
                wa = w16(wa << 1)
                self.dp12 = wa & 0xFF00
                self.dp0A += 1
                self.Y += 1
                if self.dp0A >= 9:
                    self.dp0A &= 7
                    self.Y += 1
                w2 = s[self.Y] | (s[self.Y + 1] << 8)
                w2 = w16((w2 << 8) | (w2 >> 8))
                w2 = _fmt3_window(w2, self.dp0A, True)
                self.Y += 1
                tok = self.dp12 | (w2 >> 8)
            if self._copy(tok):
                return


def rom_read(rom, site, n):
    off = ((site >> 16) & 0x3F) << 16 | (site & 0xFFFF)   # HiROM window
    return rom[off:off + n]


def place_table(payload):
    """the M394/M462 cell rule: payload byte for bank-$7F table offset (0x11A0 + off).

    The table region spans one 8-byte group per payload word row (j = 0..761); a group's
    offsets with off%8 < 2*passes carry payload bytes, the rest are never read by a step
    (kept zero; the per-session check asserts no step's state lands on one).
    """
    n = 8 * LAYOUT_PER_PASS_WORDS
    out = bytearray(n)
    for off in range(n):
        pcol, lane = (off % 8) // 2, off % 2
        if off % 8 >= 2 * LAYOUT_PASSES:
            continue
        out[off] = payload[2 * (pcol * LAYOUT_PER_PASS_WORDS + off // 8) + lane]
    return bytes(out)


def import_records(rom):
    lists = []
    for list_ in range(LIST_COUNT):
        tw = rom_read(rom, LIST_TABLE_SITE + 2 * list_, 2)
        table_word = tw[0] | tw[1] << 8
        recs = []
        for r in range(256):
            o = RECORD_BASE + table_word + 5 * r
            x1, y1 = rom_read(rom, o, 2)
            p = rom_read(rom, o + 2, 2)
            ptr = p[0] | p[1] << 8
            if not (x1 < GRID_W and y1 < GRID_H):
                break
            so = STREAM_BASE + ptr
            w, h = rom_read(rom, so, 2)
            if not (0 < w <= GRID_W and 0 < h <= GRID_H):
                break
            pos, mask, visits, i = so + 2, 0, [], 0
            while i < w * h:
                if i % 8 == 0:
                    mask = rom_read(rom, pos, 1)[0]
                    pos += 1
                if (mask >> (i % 8)) & 1:
                    visits.append(x1 + i % w + (y1 + i // w) * STRIDE)
                    pos += 2
                i += 1
            recs.append({"x1": x1, "y1": y1, "w": w, "h": h,
                         "stream": rom_read(rom, so + 2, pos - (so + 2)).hex(),
                         "visits": visits})
        if not recs:
            raise Refusal("list %d holds no in-grid records" % list_)
        lists.append({"table_word": table_word, "nrecords": len(recs), "records": recs})
    return lists


def import_rom(rom_path, re_pin, out_dir):
    md5 = gate_rom(re_pin, rom_path)
    with open(rom_path, "rb") as f:
        rom = f.read()
    # format-7 block: header (fmt, dest word) + stream; generous span, the machine stops itself
    if rom_read(rom, FMT7_SITE, 1)[0] != 7:
        raise Refusal("block at %06X is not format 7" % FMT7_SITE)
    dest_word = rom_read(rom, FMT7_SITE + 1, 2)
    if (dest_word[0] | dest_word[1] << 8) != FMT7_BASE:
        raise Refusal("format-7 header word != base parameter")
    m7 = Fmt7(rom_read(rom, FMT7_SITE + 3, 0x800), FMT7_BASE, FMT7_BOUND, FMT7_Y_INIT, FMT7_P0E)
    m7.run()
    if m7.Y != FMT7_BASE:                    # Y is a byte cursor; the run ends at Y == base
        raise Refusal("format-7 decode stopped at %d bytes (expected %d)" % (m7.Y, FMT7_BASE))
    state0 = [m7.mem[2 * i] | m7.mem[2 * i + 1] << 8 for i in range(STATE_WORDS)]
    # format-3 block: header (method byte, size word) + stream
    hdr = rom_read(rom, FMT3_SITE, 3)
    size_word = hdr[1] | hdr[2] << 8
    if size_word != FMT3_SIZE_WORD:
        raise Refusal("format-3 header size word %d != pin %d" % (size_word, FMT3_SIZE_WORD))
    ring0 = bytes(0x1000)
    m3 = Fmt3(rom_read(rom, FMT3_SITE + 3, 0x1000), 0, ring0)
    m3.run()
    payload = bytes(m3.mem[0:size_word])
    # control: a different boot ring must give the same payload (no unwritten ring reads)
    m3b = Fmt3(rom_read(rom, FMT3_SITE + 3, 0x1000), 0, bytes((i * 131 + 7) & 0xFF for i in range(0x1000)))
    m3b.run()
    if bytes(m3b.mem[0:size_word]) != payload:
        raise Refusal("format-3 payload depends on the boot ring")
    table = place_table(payload)
    lists = import_records(rom)
    res = {
        "schema": SCHEMA,
        "rom_md5": md5,
        "pinned_md5": {
            "fmt7_block_head": hashlib.md5(rom_read(rom, FMT7_SITE, 3 + m7.pos + 2)).hexdigest(),
            "fmt3_block_head": hashlib.md5(rom_read(rom, FMT3_SITE, 3 + m3.Y + 2)).hexdigest(),
            "list_table": hashlib.md5(rom_read(rom, LIST_TABLE_SITE, 2 * LIST_COUNT)).hexdigest(),
            "record_region": hashlib.md5(
                rom_read(rom, RECORD_BASE, STREAM_BASE + 0x90 - RECORD_BASE)).hexdigest(),
        },
        "constants": {
            "stride": STRIDE, "grid_w": GRID_W, "grid_h": GRID_H, "list_count": LIST_COUNT,
            "table_base": TABLE_BASE, "state_words": STATE_WORDS,
            "win2_offset": WIN2_OFFSET, "win2_value_mask": WIN2_MASK,
            "setup_return_byte": RETURN_BYTE, "visible_delay": VISIBLE_DELAY,
            "fmt7": {"site": FMT7_SITE, "base": FMT7_BASE, "bound": FMT7_BOUND,
                     "y_init": FMT7_Y_INIT, "p0e_init": FMT7_P0E, "stream_consumed": m7.pos + 2},
            "fmt3": {"site": FMT3_SITE, "size_word": size_word, "tokens": m3.tokens,
                     "stream_consumed": m3.Y + 2,
                     "layout": {"passes": LAYOUT_PASSES, "per_pass_words": LAYOUT_PER_PASS_WORDS}},
            "sites": {"list_table": LIST_TABLE_SITE, "record_base": RECORD_BASE,
                      "stream_base": STREAM_BASE},
        },
        "state0_words": state0,
        "table_bytes": table.hex(),
        "lists": lists,
    }
    out = out_dir or os.path.join(
        os.environ.get("PORT_GEN_ROOT", os.path.join(GEN_ROOT_DEFAULT, md5[:8])), "14-title-cells")
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "title_cells.json")
    if os.path.exists(path):
        with open(path) as f:
            old = json.load(f)
        if old != res:
            raise Refusal("resource %s already exists with different content" % path)
    else:
        with open(path, "w") as f:
            json.dump(res, f, sort_keys=True)
    print("imported %s" % path)
    print("state0_words=%d table_bytes=%d lists=%s fmt7_consumed=%d fmt3_tokens=%d fmt3_consumed=%d" % (
        len(state0), len(table), [l["nrecords"] for l in lists],
        res["constants"]["fmt7"]["stream_consumed"], m3.tokens,
        res["constants"]["fmt3"]["stream_consumed"]))
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description="title cells importer (port-014)")
    ap.add_argument("--rom", default=ROM_DEFAULT)
    ap.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    ap.add_argument("--out", default=None)
    args = ap.parse_args(argv)
    rom = os.path.abspath(os.path.expanduser(args.rom))
    try:
        return import_rom(rom, args.re_pin, args.out)
    except Refusal as exc:
        sys.stderr.write("REFUSED %s\n" % exc)
        return 2


if __name__ == "__main__":
    sys.exit(main())
