#!/usr/bin/env python3
"""vm_scripts.py — importer: the event scripts the attract demo runs, walked from the ROM's own entries (port-032).

Law (no captured bytes, no captured cursors):
  * entries: the root thread (directory entry 93:800C) and the zone thread of the start scene (the table at 93:801B,
    stride 5, entry for the scene index; the attract cycle starts in the title scene, 97); every scene-change
    instruction (opcode 22: x, y, word scene) the walk meets adds that scene's zone-thread entry;
  * the walk follows every instruction of the scripts statically: fall-through, the jumps (04: 16-bit little-endian
    offset from the operand end; 05: back by 256 - byte; 08/09: a fetch stream, then the 04 form), and every call
    target: 07/29 (word, byte; the allocator's pointer law 8C:D2FD), B3 (relative with arguments, the port-023 law),
    A3 (a byte index into the call directory at 93:8000: X = 3 x index + word 93:8008 + word 93:8000, the entry is
    the word at 93:8000 + X and the byte at 93:8002 + X), A5/A6 (relative to the opcode: byte | $FF00, or a word;
    8C:D745/D729 then 8C:D2FD);
  * the operand shapes are the handlers' (vm.gd/handlers.gd transcriptions; for the 32 demo opcodes the
    disassembly of 8C:ECBE's targets): f = a fetch stream (the evaluator 8C:EE44: 7-bit operators, top bit halts
    after the operator, operator 0 ends; operators 1/2 and 15..19 take a byte, 3/4 and 5..14 a word);
  * an opcode outside the shape table ends that path by name (listed in the resource as `unwalked`);
  * the ROM tables the demo handlers read: the object-definition words at 8E:B55A for every static index of opcodes
    3C/A2 (word) and C2 (2 x byte), the sub-mode table at 8C:EAE7 (bounded by the next handler entry of the dispatch
    table, 8C:EAEB), the call directory words (93:8000, 93:8008 and every entry the A3 indices reach), the bit-mask
    tables 80:A87E / 80:A886.

Writes one JSON resource (schema title-vm-program/1, the landed VM's loader) with `spans` (the walked instruction
bytes, merged), `instruction_starts`, `tables`, `scenes`, `entries`, `unwalked`. The ROM is read only through the
shared gate (revision G); a refusal prints "REFUSED rom-hash-gate: ..." and exits 2. Every structure site is
checked by md5 of its bytes before use; a mismatch refuses by name.

usage: vm_scripts.py [--rom ROM] [--re-pin PIN] [--out DIR] [--scene N]
  default out: <gen root>/32-demo-vm/ with gen root $PORT_GEN_ROOT or ~/.local/share/evermore/port-gen/<md5[:8]>/
"""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import title_program as TP  # noqa: E402  the landed program importer: gate, mapping, spawn law, site checks

ROM_DEFAULT = TP.ROM_DEFAULT
RE_PIN_DEFAULT = TP.RE_PIN_DEFAULT
GEN_ROOT_DEFAULT = TP.GEN_ROOT_DEFAULT
SCHEMA = TP.SCHEMA
START_SCENE = TP.TITLE_SCENE
CALL_DIR = 0x938000
# the directory header words the engine loads into the scene index $0ADB before its own zone loads:
# 80:B3DA LDA $93:8006 (the title scene) and 80:8C78 LDA $93:8002 (the scene the attract cycle starts with)
SCENE_WORD_TITLE = 0x938006
SCENE_WORD_ATTRACT = 0x938002
DEF_TABLE = 0x8EB55A
SUB_TABLE = 0x8CEAE7
SUB_TABLE_END_OP = 0xA9          # the dispatch entry whose handler starts where the sub-mode table ends
DEMO_OPS = [0x14, 0x17, 0x1C, 0x2E, 0x3C, 0x3D, 0x3F, 0x42, 0x47, 0x51, 0x55, 0x5D, 0x62, 0x6D, 0x6E, 0x6F, 0x74,
            0x75, 0x76, 0x77, 0x7A, 0x82, 0x91, 0x95, 0x9A, 0xA2, 0xA3, 0xA5, 0xA6, 0xAB, 0xBF, 0xC2]
# structure sites of the demo handlers (label, bank, addr, length, md5): a changed handler refuses by name
SITES = [
    ("op3C_def_tail", 0x8C, 0xE0ED, 0x47, "6f475a44664438bacdb5c0b11b2ea3b3"),
    ("opA3_directory", 0x8C, 0xD789, 0x26, "ba929ce0cef00aded463e01161169b89"),
    ("opA5_A6_relative", 0x8C, 0xD729, 0x53, "f3a5d0abf8fc4609a9eec3ace328c990"),
    ("op9A_sub_table", 0x8C, 0xEAD0, 0x17, "29477b713c0bc7b904b05f4cd9aec1ae"),
    ("op47_record", 0x8C, 0xDC79, 0x6C, "5eaf25940b6365ebe3951b4c296d5edd"),
    ("attract_scene_load", 0x80, 0x8C78, 7, "7f8090ebc339c0b86fd539dfd93960b3"),
    ("title_scene_load", 0x80, 0xB3DA, 7, "594c190d1067111c5d050bb578f025f5"),
]
# operand shapes: f = fetch stream, w = word, b = byte, J = 16-bit LE jump offset
SHAPES = {
    0x00: "", 0x04: "J", 0x05: "b", 0x07: "wb", 0x08: "fJ", 0x09: "fJ", 0x0C: "wf", 0x18: "wf", 0x19: "wf",
    0x1A: "bf", 0x1B: "wwbb", 0xAE: "bbbb", 0x3A: "", 0xA7: "b", 0xA8: "w", 0x29: "wb", 0x5C: "ff", 0x43: "fff",
    0x78: "fwf", 0x86: "f", 0x33: "b", 0x30: "b", 0x83: "", 0x26: "", 0x27: "", 0x59: "", 0xA9: "ff", 0x22: "bbw",
    0x2A: "f", 0xC0: "", 0x97: "fffffff", 0x9B: "f", 0xB5: "ffffffff", 0xBA: "bbb",
    # the 32 demo opcodes (disassembly of the 8C:ECBE targets)
    0x14: "wf", 0x17: "ww", 0x1C: "wf", 0x2E: "f", 0x3C: "wwbb", 0xA2: "wwff", 0xC2: "bbb", 0x3D: "fw", 0x3F: "fww",
    0x42: "fw", 0x47: "bbbbb", 0x51: "w", 0x55: "", 0x5D: "fw", 0x62: "bww", 0x6D: "fff", 0x6F: "fff", 0x6E: "fbb",
    0x74: "f", 0x75: "f", 0x76: "f", 0x77: "f", 0x7A: "ff", 0x82: "", 0x91: "f", 0x95: "ff", 0x9A: "f", 0xA3: "b",
    0xA5: "b", 0xA6: "w", 0xAB: "", 0xBF: "",
}
ENDS = {0x00, 0x04, 0x05, 0x22, 0xAB}     # no fall-through


class Refusal(Exception):
    pass


class Rom:
    def __init__(self, data):
        self.d = data

    def b(self, a):
        return self.d[TP.file_offset(a >> 16, a & 0xFFFF)]

    def w(self, a):
        return self.b(a) | self.b((a & 0xFF0000) | ((a + 1) & 0xFFFF)) << 8


def fetch_len(rom, a):
    """bytes of the fetch stream at a (the evaluator 8C:EE44)"""
    n = 0
    halt = 0
    while True:
        if halt:
            return n
        b = rom.b(a + n)
        n += 1
        halt = (halt << 1 | b >> 7) & 0xFF
        op = b & 0x7F
        if op == 0:
            return n
        if op in (1, 2) or 15 <= op <= 19:
            n += 1
        elif op in (3, 4) or 5 <= op <= 14:
            n += 2
        if n > 256:
            raise Refusal("fetch stream at %06X longer than 256 bytes" % a)


def add16(a, n):
    return (a & 0xFF0000) | ((a + n) & 0xFFFF)


def jump_target(ptr_after, off, forward):
    """handlers.gd _jump_apply: the pointer arithmetic with the bank carry"""
    s = off + (ptr_after & 0xFFFF)
    r = s & 0xFFFF
    bank = ptr_after >> 16
    if (r & 0x8000) == 0:
        r |= 0x8000
        bank = (bank + (1 if forward else -1)) & 0xFF
    return bank << 16 | r


def alloc_pointer(w26, b28):
    """8C:D2FD: bank = ROL($28 low byte, carry = $26 bit 15) + $93 + the ROL's carry; low = $26 | $8000"""
    c1 = (w26 >> 15) & 1
    b8 = b28 & 0xFF
    rol = ((b8 << 1) | c1) & 0xFF
    bank = (rol + 0x93 + ((b8 >> 7) & 1)) & 0xFF
    return bank << 16 | (w26 & 0x7FFF) | 0x8000


def relative_target(op_addr, off):
    """8C:D745/D729 ($26/$28 from the opcode address and the offset) then 8C:D2FD"""
    here = op_addr & 0xFFFF
    bk = ((op_addr >> 16) - 0x93) & 0xFFFF
    base = (here | 0x8000) if (bk & 1) else (here & 0x7FFF)
    sm = base + off
    w28 = ((bk >> 1) + 0xFFFF + (1 if sm > 0xFFFF else 0)) & 0xFFFF
    return alloc_pointer(sm & 0xFFFF, w28)


def b3_target(op_addr, off):
    """handlers.gd opcode B3 (the port-023 law)"""
    d = ((op_addr >> 16) - 0x93) & 0xFFFF
    base = (op_addr & 0xFFFF) | 0x8000 if (d & 1) else (op_addr & 0x7FFF)
    sm = base + off
    hi = ((d >> 1) + 0xFFFF + (1 if sm > 0xFFFF else 0)) & 0xFF
    return TP.spawn_pointer(sm & 0xFFFF, hi)


def directory_entry(rom, idx):
    s = 3 * idx + rom.w(CALL_DIR + 8)
    c = 1 if s > 0xFFFF else 0
    x = ((s & 0xFFFF) + rom.w(CALL_DIR) + c) & 0xFFFF
    return x, rom.w(CALL_DIR + x), rom.w(CALL_DIR + 2 + x) & 0xFF


def walk(rom, scene):
    starts, insns, unwalked, scenes, entries = {}, [], {}, [scene], []
    def_idx, dir_idx = set(), set()
    root = rom.b(0x93800C) | rom.b(0x93800D) << 8, rom.b(0x93800E)
    work = [("root", TP.spawn_pointer(*root))]
    seen_scene = set()

    def zone_entry(sc):
        a = 0x93801B + 5 * sc
        return TP.spawn_pointer(rom.b(a) | rom.b(a + 1) << 8, rom.b(a + 2))

    for sc in [scene] + [w for w in (rom.w(SCENE_WORD_ATTRACT),) if w != scene]:
        work.append(("zone%d" % sc, zone_entry(sc)))
        seen_scene.add(sc)
        if sc != scene:
            scenes.append(sc)
    entries.extend(work)
    while work:
        label, pc = work.pop()
        while pc not in starts:
            op = rom.b(pc)
            if op == 0xB3:          # n, n fetch streams, word offset (handlers.gd opcode B3)
                n_args = rom.b(pc + 1)
                a = pc + 2
                for _ in range(n_args):
                    a += fetch_len(rom, a)
                off = rom.w(a)
                a += 2
                starts[pc] = a - pc
                insns.append((pc, a))
                work.append(("relcall", b3_target(pc, off)))
                pc = a
                continue
            if op not in SHAPES:
                unwalked.setdefault("%02X" % op, []).append(pc)
                break
            a = pc + 1
            ops = []
            for k in SHAPES[op]:
                if k == "f":
                    n = fetch_len(rom, a)
                elif k in "wJ":
                    n = 2
                else:
                    n = 1
                ops.append((k, a, n))
                a += n
            starts[pc] = a - pc
            insns.append((pc, a))
            nxt = a
            if op in (0x04, 0x08, 0x09):
                ja = ops[-1][1]
                off = rom.b(ja) | rom.b(ja + 1) << 8
                work.append((label, jump_target(nxt, off, (off & 0x8000) == 0)))
            elif op == 0x05:
                b = rom.b(ops[0][1])
                work.append((label, jump_target(nxt, ((0xFF00 | b) - 2) & 0xFFFF, False)))
            elif op in (0x07, 0x29):
                w = rom.w(ops[0][1])
                work.append(("call", TP.spawn_pointer(w, rom.b(ops[1][1]))))
            elif op == 0xA3:
                idx = rom.b(ops[0][1])
                dir_idx.add(idx)
                _, w, b = directory_entry(rom, idx)
                work.append(("dircall", TP.spawn_pointer(w, b)))
            elif op in (0xA5, 0xA6):
                off = (rom.b(ops[0][1]) | 0xFF00) if op == 0xA5 else rom.w(ops[0][1])
                work.append(("relcall", relative_target(pc, off)))
            elif op == 0x22:
                sc = rom.w(ops[2][1])
                if sc not in seen_scene:
                    seen_scene.add(sc)
                    scenes.append(sc)
                    e = ("zone%d" % sc, zone_entry(sc))
                    entries.append(e)
                    work.append(e)
            elif op in (0x3C, 0xA2):
                def_idx.add(rom.w(ops[0][1]))
            elif op == 0xC2:
                def_idx.add(rom.b(ops[0][1]) << 1)
            if op in ENDS:
                break
            pc = nxt
    return starts, insns, unwalked, scenes, entries, def_idx, dir_idx


def merge(insns):
    rs = sorted(insns)
    out = []
    for lo, hi in rs:
        if out and lo <= out[-1][1] and (lo >> 16) == (out[-1][0] >> 16):
            out[-1][1] = max(out[-1][1], hi)
        else:
            out.append([lo, hi])
    return out


def build(data, md5, scene):
    rom = Rom(data)
    for label, bank, addr, n, digest in TP.SITES:
        if hashlib.md5(bytes(TP.rd(data, bank, addr, n))).hexdigest() != digest:
            raise Refusal("site %s %02X:%04X differs from the expected bytes (md5)" % (label, bank, addr))
    for label, bank, addr, n, digest in SITES:
        if hashlib.md5(bytes(TP.rd(data, bank, addr, n))).hexdigest() != digest:
            raise Refusal("site %s %02X:%04X differs from the expected bytes (md5)" % (label, bank, addr))
    starts, insns, unwalked, scenes, entries, def_idx, dir_idx = walk(rom, scene)
    spans = []
    for lo, hi in merge(insns):
        spans.append({"label": "script_%06X" % lo, "start": lo, "end": hi,
                      "hex": bytes(rom.b(lo + i) for i in range(hi - lo)).hex()})
    tables = []

    def tab(label, lo, n):
        tables.append({"label": label, "start": lo, "end": lo + n, "hex": bytes(rom.b(lo + i) for i in range(n)).hex()})
    for x in sorted(def_idx):
        tab("object_def_%04X" % x, DEF_TABLE + x, 2)
    sub_end = 0x8C0000 | rom.w(0x8CECBE + 2 * SUB_TABLE_END_OP)
    tab("sub_mode_table", SUB_TABLE, sub_end - SUB_TABLE)
    tab("call_directory_base", CALL_DIR, 2)
    tab("call_directory_stride", CALL_DIR + 8, 2)
    for idx in sorted(dir_idx):
        x, _, _ = directory_entry(rom, idx)
        tab("call_directory_%02X" % idx, CALL_DIR + x, 4)
    handlers, sigs = {}, {}
    for op in sorted(set(TP.USED_OPS) | set(DEMO_OPS)):
        h = rom.w(0x8CECBE + 2 * op)
        handlers["%02X" % op] = h
        sigs["%02X" % op] = bytes(rom.b(0x8C0000 | (h + i) & 0xFFFF) for i in range(TP.SIG_LEN)).hex()
    root = entries[0][1]
    zone = entries[1][1]
    return {
        "schema": SCHEMA, "rom": {"revision": TP.EXPECT_REVISION, "md5": md5},
        "mapping": "HiROM: file = (bank & 3F) << 16 | addr", "importer": "vm_scripts.py (port-032)",
        "root": {"site": "93:800C", "word": rom.w(0x93800C), "byte": rom.b(0x93800E), "pc": root},
        "zone": {"site": "93:%04X" % (0x801B + 5 * scene), "index": scene, "pc": zone,
                 "word": rom.w(0x93801B + 5 * scene), "byte": rom.b(0x93801D + 5 * scene)},
        "slot_table": {"base": 0x28FC, "stride": 0x4F, "end": 0x2F28, "queue": 0x2F28},
        "spans": spans, "instruction_starts": sorted(starts), "tables": tables,
        "scenes": scenes, "entries": [[l, p] for l, p in entries],
        "unwalked": {k: sorted(set(v)) for k, v in sorted(unwalked.items())},
        "handler_table": {"site": "8C:ECBE", "entries": handlers, "signatures": sigs},
        "bit_masks": {"set_site": "80:A87E", "set": TP.rd(data, 0x80, 0xA87E, 8),
                      "clear_site": "80:A886", "clear": TP.rd(data, 0x80, 0xA886, 8)},
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description="demo VM script importer (refuses by name)")
    ap.add_argument("--rom", default=ROM_DEFAULT)
    ap.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    ap.add_argument("--out", default=None)
    ap.add_argument("--scene", type=int, default=None, help="start scene (default: the title scene word 93:8006)")
    args = ap.parse_args(argv)
    try:
        rom_gate = TP.import_gate(args.re_pin)
        try:
            data, rev, md5 = rom_gate.gate_file(args.rom, TP.EXPECT_REVISION)
        except rom_gate.RomGateRefusal as exc:
            sys.stderr.write("REFUSED rom-hash-gate: %s\n" % exc)
            return 2
        out = args.out or os.path.join(os.environ.get("PORT_GEN_ROOT", os.path.join(GEN_ROOT_DEFAULT, md5[:8])),
                                       "32-demo-vm")
        out = os.path.abspath(os.path.expanduser(out))
        if TP.inside_git_tree(out):
            raise Refusal("output %s lies inside a git work tree" % out)
        scene = args.scene if args.scene is not None else Rom(data).w(SCENE_WORD_TITLE)
        res = build(data, md5, scene)
    except (Refusal, TP.Refusal) as exc:
        sys.stderr.write("REFUSED %s\n" % exc)
        return 2
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "demo_vm_scripts.json")
    with open(path, "w") as f:
        json.dump(res, f, indent=1, sort_keys=True)
    print("vm_scripts rom_md5=%s out=%s" % (md5, path))
    print("scenes=%s entries=%d instructions=%d spans=%d script_bytes=%d tables=%d table_bytes=%d" % (
        " ".join(str(s) for s in res["scenes"]), len(res["entries"]), len(res["instruction_starts"]),
        len(res["spans"]), sum(s["end"] - s["start"] for s in res["spans"]), len(res["tables"]),
        sum(t["end"] - t["start"] for t in res["tables"])))
    print("unwalked_ops=%d %s" % (len(res["unwalked"]), " ".join("%s:%d" % (k, len(v)) for k, v in
                                                                 res["unwalked"].items())))
    return 0


if __name__ == "__main__":
    sys.exit(main())
