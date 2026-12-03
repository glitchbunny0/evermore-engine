#!/usr/bin/env python3
"""title_state_import.py — importer: the ROM sites behind the title's entry state (mission port-015).

Reads, from the owner ROM (revision G) behind the shared gate, what the bolt-state producer needs and nothing else:
  * the director's start-point code: the two slot-local stores that set the child start point once per pass
    (op 1A at 93:E5D5 and its sibling) and the three spawn ops (op B5) that follow, each as a decoded fetch stream;
  * the fetch evaluator's operator table entries for every operator those streams use (8C:F442), each pinned by the
    md5 of its handler bytes (add, subtract, shift right, and, push, RNG call), so a changed handler refuses by name;
  * the spawn routine 90:DCE3 -> 90:DC58 facts: the type record (word table 90:D9A9 -> record), the palette key
    (record +2), the palette allocator 90:CDA3 (its table cell and its slot search order, read from its operands),
    the child ring (init 90:DC44, stride and wrap at 90:DC58);
  * the text seed's three boot cells (7E:23C1, 7E:23C5, 7E:241F): written once by the boot init routine 90:8E95
    (`LDA #$2000 / STA.l $7E23C5`, `TDC / STA.l $7E23C1`, and the byte the table walk from 90:8F68 reads out of the scene
    record into `STA.l $7E241F`), with the scene index the boot stores at 80:B3DA (`LDA.l $938006 / STA $0ADB`). The
    importer runs those two straight-line segments on a tiny concrete 65816 evaluator over the ROM bytes and records
    what each store wrote (refuses on any opcode, address or store outside the pinned law).
Every pinned range is md5-checked before any value is used; a mismatch refuses by name (exit 2, no output).

Output: <gen root>/15-title-state/title_state.json   gen root = $PORT_GEN_ROOT or ~/.local/share/evermore/port-gen/<md5[:8]>/
usage: title_state_import.py [--rom ROM] [--re-pin PIN] [--out DIR]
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
SCHEMA = "title-state/1"

# pinned byte ranges: label -> (bank, start, end exclusive, md5 of the range)
PINS = {
    "director_spawn_block": (0x93, 0xE5D5, 0xE624, "PIN"),
    "op_add_sub": (0x8C, 0xEEF2, 0xEF06, "PIN"),
    "op_shr": (0x8C, 0xEF17, 0xEF3D, "PIN"),
    "op_and": (0x8C, 0xF004, 0xF00D, "PIN"),
    "op_push": (0x8C, 0xF127, 0xF130, "PIN"),
    "op_rng": (0x8C, 0xF057, 0xF062, "PIN"),
    "spawn_routine": (0x90, 0xDCE3, 0xDD0A, "PIN"),
    "child_init": (0x90, 0xDC58, 0xDCC7, "PIN"),
    "pool_init": (0x90, 0xDC44, 0xDC4A, "PIN"),
    "palette_alloc": (0x90, 0xCDA3, 0xCDFF, "PIN"),
    "b5_handler_prefix": (0x8C, 0xEC1C, 0xEC50, "PIN"),
    "boot_cells_seg1": (0x90, 0x8EEE, 0x8EFE, "PIN"),
    "boot_cells_seg2": (0x90, 0x8F64, 0x9049, "PIN"),
    "boot_scene_store": (0x80, 0xB3DA, 0xB3E1, "PIN"),
}
OP_TABLE = (0x8C, 0xF442)            # fetch operator table: word per operator
EXPECT_HANDLER = {26: 0xEEFC, 27: 0xEEF2, 29: 0xEF17, 36: 0xF004, 41: 0xF127, 42: 0xF057}
TYPE_TABLE = (0x90, 0xD9A9)          # word per type index -> record offset (record read through bank 90)
SPAWN_OP_B5 = 0xB5
SLOT_OP_1A = 0x1A


class Refusal(Exception):
    pass


def file_offset(bank, addr):
    return ((bank << 16) | addr) & 0x3FFFFF


def inside_git_tree(path):
    probe = os.path.realpath(os.path.expanduser(path))
    while True:
        if os.path.exists(os.path.join(probe, ".git")):
            return True
        parent = os.path.dirname(probe)
        if parent == probe:
            return False
        probe = parent


def w16(data, bank, addr):
    o = file_offset(bank, addr)
    return data[o] | data[o + 1] << 8


def pin_md5(data, bank, start, end):
    return hashlib.md5(bytes(data[file_offset(bank, start):file_offset(bank, end)])).hexdigest()


def decode_stream(data, bank, addr):
    """one fetch stream (8C:EE44): 7-bit operators, a set top bit ends the stream after that byte.
    Returns (ops, next address). Only the operators the title streams use are accepted."""
    ops = []
    a = addr
    while True:
        b = data[file_offset(bank, a)]
        a += 1
        op = b & 0x7F
        if op in (1, 2):
            ops.append(["const", data[file_offset(bank, a)] | (0xFF00 if op == 1 else 0)])
            a += 1
        elif op in (3, 4):
            ops.append(["const", w16(data, bank, a)])
            a += 2
        elif op == 18:
            ops.append(["loc", data[file_offset(bank, a)]])
            a += 1
        elif 48 <= op < 64:
            ops.append(["const", op - 48])
        elif 96 <= op < 112:
            ops.append(["const", op - 96 + 0x10])
        elif op == 26:
            ops.append(["add"])
        elif op == 27:
            ops.append(["sub"])
        elif op == 29:
            ops.append(["shr"])
        elif op == 36:
            ops.append(["and"])
        elif op == 41:
            ops.append(["push"])
        elif op == 42:
            ops.append(["rng"])
        elif op == 45:
            ops.append(["created"])
        else:
            raise Refusal("fetch operator %d at %02X:%04X is outside the title streams' set" % (op, bank, a - 1))
        if b & 0x80:
            return ops, a


# ---- the boot init routine's cell stores: a concrete 65816 evaluator for the two pinned straight-line segments --------
TEXT_CELLS = {0x7E23C1: "cell_23c1", 0x7E23C5: "cell_23c5", 0x7E241F: "cell_241f"}
SEG1 = (0x90, 0x8EEE, 0x8EFE)        # LDA #imm16 / STA.l 23C5 / TDC / STA.l 23C1
SEG2 = (0x90, 0x8F64, 0x9049)        # JSL / LDA $0ADB .. record walk .. STA.l 241F
SCENE_SITE = (0x80, 0xB3DA, 0xB3E1)  # LDA.l $938006 / STA $0ADB
SCENE_CELL = 0x0ADB
DP_BOOT = 0                          # D register at the TDC (oracle regs at 90:8EF5, default and High): measured, pinned by the check


class Cpu:
    """A, X, Y, D, the M/X width flags, a sparse WRAM map; the ROM is read through the revision-G image."""

    def __init__(self, data, d=DP_BOOT):
        self.data = data
        self.a = self.x = self.y = 0
        self.d = d
        self.m = self.xf = 0          # both 16-bit at the pinned segment starts (the immediates are three bytes long)
        self.ram = {}                 # absolute 24-bit WRAM address -> byte
        self.dp = {}                  # direct-page offset -> byte
        self.stores = []              # (address, width, value)
        self.low = {}                 # low-WRAM / I/O cells written by STA abs / STY abs in the segment
        self.carry = 0

    def run(self, bank, start, end, scene_word):
        pc = start
        while pc != end:
            if pc > end:
                raise Refusal("evaluator ran past the segment end %02X:%04X at %04X" % (bank, end, pc))
            o = file_offset(bank, pc)
            op = self.data[o]
            b1 = self.data[o + 1]
            w = b1 | self.data[o + 2] << 8
            mw = 2 if self.m == 0 else 1
            xw = 2 if self.xf == 0 else 1
            ln = None
            if op == 0xA9:                                    # LDA #imm
                self.a = (w if mw == 2 else b1); ln = 1 + mw
            elif op == 0xA0:                                  # LDY #imm
                self.y = (w if xw == 2 else b1); ln = 1 + xw
            elif op == 0xAD:                                  # LDA abs (only the scene cell)
                if w not in self.low:
                    raise Refusal("segment reads cell %04X before any store; only the scene cell %04X is preset" % (w, SCENE_CELL))
                self.a = self.low[w] & (0xFFFF if mw == 2 else 0xFF); ln = 3
            elif op == 0xBF:                                  # LDA long,X
                base = (self.data[o + 3] << 16) | w
                t = (base + self.x) & 0xFFFFFF
                if t >> 16 != 0xA0:
                    raise Refusal("indexed read leaves bank A0: %06X" % t)
                to = file_offset(t >> 16, t & 0xFFFF)
                self.a = (self.data[to] | self.data[to + 1] << 8) if mw == 2 else self.data[to]
                ln = 4
            elif op == 0xB7:                                  # LDA [dp],Y  (the scene record walk)
                ptr = self.dp.get(b1, 0) | self.dp.get(b1 + 1, 0) << 8 | self.dp.get(b1 + 2, 0) << 16
                t = (ptr + self.y) & 0xFFFFFF
                to = file_offset(t >> 16, t & 0xFFFF)
                self.a = (self.data[to] | self.data[to + 1] << 8) if mw == 2 else self.data[to]
                ln = 2
            elif op == 0x85:                                  # STA dp
                self.dp[b1] = self.a & 0xFF
                if mw == 2:
                    self.dp[b1 + 1] = (self.a >> 8) & 0xFF
                ln = 2
            elif op == 0x8D:                                  # STA abs (low WRAM / I/O: kept so later reads see it)
                self.low[w] = self.a & (0xFFFF if mw == 2 else 0xFF); ln = 3
            elif op == 0x8C:                                  # STY abs
                self.low[w] = self.y; ln = 3
            elif op == 0x8F:                                  # STA long
                addr = (self.data[o + 3] << 16) | w
                self.stores.append((addr, mw, self.a & (0xFFFF if mw == 2 else 0xFF)))
                ln = 4
            elif op == 0x7B:                                  # TDC
                self.a = self.d & 0xFFFF; ln = 1
            elif op == 0x0A:                                  # ASL A
                self.a = (self.a << 1) & (0xFFFF if mw == 2 else 0xFF); ln = 1
            elif op == 0xAA:                                  # TAX
                self.x = self.a & (0xFFFF if xw == 2 else 0xFF); ln = 1
            elif op == 0xC8:                                  # INY
                self.y = (self.y + 1) & (0xFFFF if xw == 2 else 0xFF); ln = 1
            elif op == 0x29:                                  # AND #imm
                self.a &= (w if mw == 2 else b1); ln = 1 + mw
            elif op == 0x38:                                  # SEC
                self.carry = 1; ln = 1
            elif op == 0xE9:                                  # SBC #imm (carry set by the SEC before it)
                if not self.carry:
                    raise Refusal("SBC without a preceding SEC at %02X:%04X" % (bank, pc))
                self.a = (self.a - (w if mw == 2 else b1)) & (0xFFFF if mw == 2 else 0xFF); ln = 1 + mw
            elif op == 0xE2:                                  # SEP
                if b1 & 0x20: self.m = 1
                if b1 & 0x10: self.xf = 1
                ln = 2
            elif op == 0xC2:                                  # REP
                if b1 & 0x20: self.m = 0
                if b1 & 0x10: self.xf = 0
                ln = 2
            elif op == 0x22 and (bank, pc) == (0x90, 0x8F64):  # JSL $90CBCD: clears DMA/palette cells, no text cell
                ln = 4
            else:
                raise Refusal("opcode %02X at %02X:%04X is outside the boot-cell law's set" % (op, bank, pc))
            pc += ln
        return pc


def boot_text_cells(data):
    """What the boot init stores into 7E:23C1 / 23C5 / 241F, from the pinned segments. Returns the resource part."""
    # 1. the scene index the boot stores into $0ADB (80:B3DA: LDA.l $938006 ; STA $0ADB)
    so = file_offset(SCENE_SITE[0], SCENE_SITE[1])
    site = bytes(data[so:so + 7])
    if site[0] != 0xAF or site[4] != 0x8D or (site[5] | site[6] << 8) != SCENE_CELL:
        raise Refusal("scene store at 80:B3DA is not LDA.l / STA $0ADB")
    src = site[1] | site[2] << 8 | site[3] << 16
    scene = data[file_offset(src >> 16, src & 0xFFFF)] | data[file_offset(src >> 16, src & 0xFFFF) + 1] << 8
    # 2. segment 1 and segment 2
    cpu = Cpu(data)
    cpu.run(SEG1[0], SEG1[1], SEG1[2], scene)
    cpu2 = Cpu(data)
    cpu2.low[SCENE_CELL] = scene              # the boot's store at 80:B3DE
    cpu2.run(SEG2[0], SEG2[1], SEG2[2], scene)
    stores = cpu.stores + cpu2.stores
    cells = {}
    for addr, width, val in stores:
        if addr in TEXT_CELLS:
            name = TEXT_CELLS[addr]
            if name in cells:
                raise Refusal("cell %s stored twice in the pinned segments" % name)
            cells[name] = {"addr": addr, "width": width, "value": val}
    if sorted(cells) != ["cell_23c1", "cell_23c5", "cell_241f"]:
        raise Refusal("pinned segments store %s, expected the three text cells" % sorted(cells))
    ptr = cpu2.dp.get(0x8B, 0) | cpu2.dp.get(0x8C, 0) << 8 | cpu2.dp.get(0x8D, 0) << 16
    return {
        "scene_source": src, "scene": scene, "scene_ptr_table": 0xA0FDE5, "record_ptr": ptr, "record_y_end": cpu2.y,
        "d_register": DP_BOOT,
        "cells": cells,
        # the cell words as the text seed reads them: 23C1 is one byte of the array, 23C5 a word, 241F a word whose high
        # byte (7E:2420) no store of the init writes (boot WRAM state, zero on the default and High draws: probe5)
        "high_byte_7e2420": 0,
    }


def build(data, rom_md5):
    res = {"schema": SCHEMA, "rom_md5": rom_md5, "pins": {}}
    for label, (bank, start, end, want) in sorted(PINS.items()):
        got = pin_md5(data, bank, start, end)
        if want != "PIN" and got != want:
            raise Refusal("range %s %02X:%04X..%04X md5 %s, expected %s" % (label, bank, start, end, got, want))
        res["pins"][label] = {"range": "%02X:%04X..%04X" % (bank, start, end), "md5": got}
    # pins are checked against the constants below (made once from the revision-G ROM); see PIN_VALUES
    for label, want in PIN_VALUES.items():
        if res["pins"][label]["md5"] != want:
            raise Refusal("range %s md5 %s, expected %s" % (label, res["pins"][label]["md5"], want))
    # fetch operator table entries
    tb, ta = OP_TABLE
    for op, addr in EXPECT_HANDLER.items():
        got = w16(data, tb, ta + 2 * op)
        if got != addr:
            raise Refusal("fetch operator %d handler %04X, expected %04X" % (op, got, addr))
    # the director block: 1A idx stream, 1A idx stream, then three B5 ops of eight streams
    bank, a = 0x93, 0xE5D5
    slots = {}
    for _ in range(2):
        if data[file_offset(bank, a)] != SLOT_OP_1A:
            raise Refusal("93:%04X is not op 1A" % a)
        idx = data[file_offset(bank, a + 1)]
        lo = a + 2
        ops, a2 = decode_stream(data, bank, lo)
        slots[idx] = {"ops": ops, "lo": (bank << 16) | lo, "hi": (bank << 16) | a2}
        a = a2
    sites = []
    for _ in range(3):
        if data[file_offset(bank, a)] != SPAWN_OP_B5:
            raise Refusal("93:%04X is not op B5" % a)
        a += 1
        streams = []
        for _i in range(8):
            ops, a = decode_stream(data, bank, a)
            streams.append(ops)
        sites.append(streams)
    if a != PINS["director_spawn_block"][2]:
        raise Refusal("director block ends at %04X, expected %04X" % (a, PINS["director_spawn_block"][2]))
    if sorted(slots) != [22, 24]:
        raise Refusal("start point slots %s, expected [22, 24]" % sorted(slots))
    type_ops = {json.dumps(s[0]) for s in sites}
    if len(type_ops) != 1 or sites[0][0][0][0] != "const":
        raise Refusal("spawn type streams differ or are not constants")
    type_index = sites[0][0][0][1]
    # the three sites read the start point from the two slot-locals and the target/life from fixed streams
    for s in sites:
        if s[2] != [["loc", 22]] or s[3] != [["loc", 24]]:
            raise Refusal("a spawn site does not take its start point from slot-locals 22/24")
    # the spawn type record (read through the type table) and the palette key
    rec = w16(data, TYPE_TABLE[0], TYPE_TABLE[1] + type_index)
    key = w16(data, 0x90, 0x0002 + rec)
    if key == 0:
        raise Refusal("spawn type %d has no palette key" % type_index)
    # the palette allocator: five LDX #imm16 / CMP abs,X pairs in the search order; operands read from the code
    alloc = 0xCDA3
    order = []
    cmp_cells = set()
    # fixed layout of the first search: LDX #imm, CMP $127A,x, BEQ -> 8 bytes per step
    pos = alloc
    for _i in range(5):
        if data[file_offset(0x90, pos)] != 0xA2 or data[file_offset(0x90, pos + 3)] != 0xDD:
            raise Refusal("palette allocator step at 90:%04X is not LDX #imm16 / CMP abs,X" % pos)
        order.append(w16(data, 0x90, pos + 1))
        cmp_cells.add(w16(data, 0x90, pos + 4))
        pos += 8
    if len(cmp_cells) != 1:
        raise Refusal("palette allocator compares more than one table")
    table = list(cmp_cells)[0]
    # the free search: four steps LDX #imm16 / LDA abs / BEQ, 8 bytes each from 90:CDD2; the cell read is table + the slot
    free_order = []
    pos = 0xCDD2
    for _i in range(4):
        if data[file_offset(0x90, pos)] != 0xA2 or data[file_offset(0x90, pos + 3)] != 0xAD:
            raise Refusal("palette allocator free step at 90:%04X is not LDX #imm16 / LDA abs" % pos)
        slot = w16(data, 0x90, pos + 1)
        if w16(data, 0x90, pos + 4) != table + slot:
            raise Refusal("palette allocator free step at 90:%04X reads a cell other than table + slot" % pos)
        free_order.append(slot)
        pos += 8
    # the child ring
    init = w16(data, 0x90, 0xDC44 + 1)
    if data[file_offset(0x90, 0xDC44)] != 0xA9 or data[file_offset(0x90, 0xDC47)] != 0x8D:
        raise Refusal("pool init is not LDA #imm16 / STA abs")
    cursor_cell = w16(data, 0x90, 0xDC48)
    stride = w16(data, 0x90, 0xDC5E)        # ADC #imm16 at DC5D
    wrap_at = w16(data, 0x90, 0xDC61)       # CMP #imm16 at DC60
    wrap_to = w16(data, 0x90, 0xDC66)       # LDA #imm16 at DC65
    if (data[file_offset(0x90, 0xDC5D)], data[file_offset(0x90, 0xDC60)], data[file_offset(0x90, 0xDC65)]) != (0x69, 0xC9, 0xA9):
        raise Refusal("child ring wrap code is not ADC/CMP/LDA #imm16")
    res["bolt"] = {
        "type_index": type_index,
        "start_x": slots[22], "start_y": slots[24],
        "sites": [{"target_x": s[5], "target_y": s[6], "life": s[7]} for s in sites],
        "palette": {"key": key, "table": table, "order": order, "free_order": free_order},
        "ring": {"init": init, "cursor_cell": cursor_cell, "stride": stride, "wrap_at": wrap_at, "wrap_to": wrap_to,
                 "slots": (wrap_at - wrap_to) // stride},
    }
    res["text_cells"] = boot_text_cells(data)
    return res


PIN_VALUES = {
    "b5_handler_prefix": "e5ac87b84c0fc04fc9649f2b087ddced",
    "boot_cells_seg1": "2b680efd4ae98d87ec293e358570c403",
    "boot_cells_seg2": "ce28077129013347d84cc7e855325853",
    "boot_scene_store": "594c190d1067111c5d050bb578f025f5",
    "child_init": "7d320aa2c0f448ee3ec11eb07f4711bc",
    "director_spawn_block": "3cd2f5d64a2d7020db28e17d0622b814",
    "op_add_sub": "5e2c291f09faed8c7e1de7c5c490629d",
    "op_and": "8779d9826131041a36669b5d924f84ab",
    "op_push": "aab4eecede391c9446d5859893f11c89",
    "op_rng": "f88805c99f5ac2cf30c2721683a31881",
    "op_shr": "515058f64f9959dbe4ba65790460ce58",
    "palette_alloc": "c052f934a6ff33135656241a9e8423d1",
    "pool_init": "4d0e5632d93827dbdfe64f8d9a52b049",
    "spawn_routine": "38d73543a0fef76b1674f22b8f8ebe56",
}


def main(argv=None):
    ap = argparse.ArgumentParser(description="title entry-state importer (refuses by name)")
    ap.add_argument("--rom", default=ROM_DEFAULT)
    ap.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    ap.add_argument("--out", default=None)
    ap.add_argument("--print-pins", action="store_true")
    args = ap.parse_args(argv)
    try:
        sys.path.insert(0, os.path.join(args.re_pin, "tools"))
        import rom_gate
        try:
            data, rev, md5 = rom_gate.gate_file(args.rom, EXPECT_REVISION)
        except rom_gate.RomGateRefusal as exc:
            sys.stderr.write("REFUSED rom-hash-gate: %s\n" % exc)
            return 2
        out = args.out
        if out is None:
            root = os.environ.get("PORT_GEN_ROOT") or os.path.join(GEN_ROOT_DEFAULT, md5[:8])
            out = os.path.join(root, "15-title-state")
        out = os.path.abspath(os.path.expanduser(out))
        if inside_git_tree(out):
            raise Refusal("output %s lies inside a git work tree" % out)
        if args.print_pins:
            for label, (bank, start, end, _w) in sorted(PINS.items()):
                print('    "%s": "%s",' % (label, pin_md5(data, bank, start, end)))
            return 0
        res = build(data, md5)
    except Refusal as exc:
        sys.stderr.write("REFUSED title-state: %s\n" % exc)
        return 2
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "title_state.json")
    text = json.dumps(res, indent=1, sort_keys=True) + "\n"
    with open(path, "w") as f:
        f.write(text)
    b = res["bolt"]
    sys.stdout.write("title_state %s\n" % path)
    sys.stdout.write("md5 %s\n" % hashlib.md5(text.encode()).hexdigest())
    sys.stdout.write("type_index %d palette_key %04X palette_order %s ring %s\n" % (
        b["type_index"], b["palette"]["key"], b["palette"]["order"], json.dumps(b["ring"], sort_keys=True)))
    for k, v in sorted(res["pins"].items()):
        sys.stdout.write("pin %s %s md5 %s\n" % (k, v["range"], v["md5"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
