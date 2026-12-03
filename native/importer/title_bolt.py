#!/usr/bin/env python3
"""title_bolt.py — importer: the title lightning bolt's ROM data, read from named ROM sites (mission port-010).

Reads, from the owner ROM (revision G) behind the shared gate:
  * the bolt routine at 91:CA79..CAF3 (the segment walk): the long pointer it sets (the segment table), the stop
    distance, the draw mask, the jitter offset, the direction mask, each decoded from its instruction operand;
  * the segment table (32 records of 7 bytes: frame pointer word, frame bank, step dx, step dy) and, for every
    record, the sprite frame it points at (count, start, entries of 5 bytes: flags, x, y, tile id word);
  * the direction function 80:AEAB..B01B: its tangent table (read through the operand of its table instruction);
  * the sprite emit constants at 80:9032..9430 the bolt path uses: attribute mask, clip window, count test.
Code ranges are pinned by md5 (the digest of the code bytes, not the bytes). A mismatch refuses by name (exit 2,
no output). Output: one JSON resource in the gen root (private; never in the repository):
  <gen root>/10-bolt/title_bolt/title_bolt.json   gen root = $PORT_GEN_ROOT or ~/.local/share/evermore/port-gen/<md5[:8]>/

usage: title_bolt.py [--rom ROM] [--re-pin PIN] [--out DIR]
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
SCHEMA = "title-bolt/1"
RECORD_BYTES = 7
DIR_TABLE_BYTES = 16321      # quotient bound: (255 * 64) / 1 + 1 entries

# code ranges pinned by md5: (label, bank, start, end exclusive, md5 of the range bytes)
PINS = [
    ("bolt_routine", 0x91, 0xCA79, 0xCAF4, "e4e72e5bf19d539f35e0765fc15f6e93"),
    ("direction_function", 0x80, 0xAEAB, 0xB01C, "3cfeba309b359b48b071e9b5c2345cc0"),
    ("sprite_emit", 0x80, 0x9032, 0x9430, "832c2725c154ebe6f7f11e888220f02e"),
]

# instruction sites whose operand is a value the port uses: (label, bank, addr, opcode, operand bytes)
VALUE_SITES = [
    ("table_ptr_lo", 0x91, 0xCA79, 0xA9, 2),     # LDA #imm16  : segment table address
    ("table_ptr_bank", 0x91, 0xCA7E, 0xA9, 2),   # LDA #imm16  : segment table bank
    ("stop_distance", 0x91, 0xCAAC, 0xC9, 2),    # CMP #imm16  : walk stops below this
    ("draw_mask", 0x91, 0xCAB7, 0x29, 2),        # AND #imm16  : draw bits kept
    ("jitter_offset", 0x91, 0xCABB, 0xE9, 2),    # SBC #imm16  : offset taken from the halved draw
    ("direction_mask", 0x91, 0xCAC0, 0x29, 2),   # AND #imm16  : record index quantiser
    ("emit_attr_mask", 0x80, 0x9034, 0xA9, 1),   # LDA #imm8   : frame flag bits kept in the attribute
    ("emit_count_limit", 0x80, 0x9050, 0xC9, 1), # CMP #imm8   : frames with fewer entries take the short path
    ("clip_x_min", 0x80, 0x920D, 0xC9, 2),
    ("clip_x_max", 0x80, 0x9212, 0xC9, 2),
    ("clip_y_min", 0x80, 0x922A, 0xC9, 2),
    ("clip_y_max", 0x80, 0x922F, 0xC9, 2),
]
# the direction function's eight table instructions: AND long,X with the same operand
DIR_TABLE_SITES = [0xAEDD, 0xAF01, 0xAF33, 0xAF5B, 0xAF90, 0xAFBA, 0xAFE9, 0xB010]
# opcode skeleton of the walk step (91:CA90..CAB3 and the table-step part), checked byte-for-byte on opcodes
OPCODE_SKELETON = [
    (0xCA83, 0x22), (0xCA87, 0x90), (0xCA89, 0x22), (0xCA8D, 0x80), (0xCA8F, 0x6B), (0xCA90, 0xA5), (0xCA92, 0x38),
    (0xCA93, 0xE5), (0xCA9E, 0x22), (0xCAB3, 0x22), (0xCABA, 0x4A), (0xCABE, 0x65), (0xCAC5, 0x4A), (0xCAD7, 0xB7),
    (0xCADD, 0xB7), (0xCAE2, 0xB7), (0xCAEB, 0xB7), (0xCAF3, 0x6B),
]
EMIT_ALT_FLAG_SITE = (0x80, 0x9117, 0x6A)   # ROR A : bit 0 of the flags selects the alt-form entry


class Refusal(Exception):
    pass


def file_offset(bank, addr):
    """HiROM: banks 00-3F/80-BF map addr 8000-FFFF to (bank & 3F) << 16 | addr; banks C0-FF map addr 0000-FFFF."""
    if bank >= 0xC0:
        return ((bank & 0x3F) << 16) | addr
    if addr < 0x8000:
        raise Refusal("site %02X:%04X is not ROM" % (bank, addr))
    return ((bank & 0x3F) << 16) | addr


def inside_git_tree(path):
    probe = os.path.realpath(os.path.expanduser(path))
    while True:
        if os.path.exists(os.path.join(probe, ".git")):
            return True
        parent = os.path.dirname(probe)
        if parent == probe:
            return False
        probe = parent


def import_gate(re_pin):
    path = os.path.join(re_pin, "tools", "rom_gate.py")
    if not os.path.isfile(path):
        raise Refusal("tools/rom_gate.py not found at %s" % path)
    sys.path.insert(0, os.path.dirname(path))
    import rom_gate  # noqa: E402  shared banked gate, unmodified
    return rom_gate


def md5_of(b):
    return hashlib.md5(bytes(b)).hexdigest()


def build(data, rom_md5, pins=None):
    pins = PINS if pins is None else pins
    res = {"schema": SCHEMA, "rom": {"revision": EXPECT_REVISION, "md5": rom_md5},
           "mapping": "HiROM: file = (bank & 3F) << 16 | addr (banks C0-FF: addr direct)"}
    # code pins
    pinned = {}
    for label, bank, a0, a1, want in pins:
        got = md5_of(data[file_offset(bank, a0):file_offset(bank, a1)])
        if want and got != want:
            raise Refusal("code pin %s %02X:%04X..%04X md5 %s, expected %s" % (label, bank, a0, a1 - 1, got, want))
        pinned[label] = {"range": "%02X:%04X..%04X" % (bank, a0, a1 - 1), "md5": got}
    res["pins"] = pinned
    # opcode skeleton
    for addr, op in OPCODE_SKELETON:
        got = data[file_offset(0x91, addr)]
        if got != op:
            raise Refusal("site 91:%04X opcode %02X, expected %02X" % (addr, got, op))
    bank, addr, op = EMIT_ALT_FLAG_SITE
    if data[file_offset(bank, addr)] != op:
        raise Refusal("site %02X:%04X opcode %02X, expected %02X" % (bank, addr, data[file_offset(bank, addr)], op))
    # operand values
    consts = {}
    for label, bank, addr, op, n in VALUE_SITES:
        off = file_offset(bank, addr)
        if data[off] != op:
            raise Refusal("site %s %02X:%04X opcode %02X, expected %02X" % (label, bank, addr, data[off], op))
        v = 0
        for i in range(n):
            v |= data[off + 1 + i] << (8 * i)
        consts[label] = v
    # the table pointer: low word at CA79, bank at CA7E (the LDA #imm16 of the bank word)
    tbl_addr = consts.pop("table_ptr_lo")
    tbl_bank = consts.pop("table_ptr_bank") & 0xFF
    consts["table_address"] = "%02X:%04X" % (tbl_bank, tbl_addr)
    # direction function table: all eight table instructions carry one operand
    ops = set()
    for a in DIR_TABLE_SITES:
        off = file_offset(0x80, a)
        if data[off] != 0x3F:
            raise Refusal("direction table site 80:%04X opcode %02X, expected 3F" % (a, data[off]))
        ops.add((data[off + 1] | data[off + 2] << 8, data[off + 3]))
    if len(ops) != 1:
        raise Refusal("direction table operands differ: %s" % sorted(ops))
    (daddr, dbank), = ops
    d_off = file_offset(dbank, daddr)
    dir_table = bytes(data[d_off:d_off + DIR_TABLE_BYTES])
    div0_off = d_off + 0xFFFF     # divisor zero: the divide unit returns 0xFFFF; the index wraps into the next bank
    res["direction"] = {"table_address": "%02X:%04X" % (dbank, daddr), "table_bytes": DIR_TABLE_BYTES,
                        "table_hex": dir_table.hex(), "div0_byte": data[div0_off]}
    # records and frames
    n_rec = (consts["direction_mask"] & 0xFF) // 8 + 1
    if n_rec != 32:
        raise Refusal("record count %d, expected 32" % n_rec)
    base = file_offset(tbl_bank, tbl_addr)
    records = []
    frames = {}
    for k in range(n_rec):
        b = data[base + RECORD_BYTES * k: base + RECORD_BYTES * (k + 1)]
        ptr = b[0] | b[1] << 8
        fbank = b[2]
        dx = b[3] | b[4] << 8
        dy = b[5] | b[6] << 8
        records.append({"k": k, "frame": "%02X:%04X" % (fbank, ptr), "dx": dx, "dy": dy})
        key = "%02X:%04X" % (fbank, ptr)
        if key in frames:
            continue
        f_off = file_offset(fbank, ptr)
        count = data[f_off]
        start = data[f_off + 1]
        if count < 1 or count >= consts["emit_count_limit"]:
            raise Refusal("frame %s entry count %d outside the short path" % (key, count))
        ents = []
        for i in range(count):
            e = data[f_off + start + 5 * i: f_off + start + 5 * i + 5]
            if len(e) != 5 or not e[0] & 1:
                raise Refusal("frame %s entry %d is not alt-form" % (key, i))
            ents.append({"flags": e[0], "x": e[1], "y": e[2], "tile": e[3] | e[4] << 8})
        frames[key] = {"count": count, "start": start, "entries": ents}
    res["consts"] = consts
    res["records"] = records
    res["frames"] = frames
    return res


def main(argv=None):
    ap = argparse.ArgumentParser(description="title bolt importer (refuses by name)")
    ap.add_argument("--rom", default=ROM_DEFAULT)
    ap.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    ap.add_argument("--out", default=None)
    args = ap.parse_args(argv)
    try:
        rom_gate = import_gate(args.re_pin)
        try:
            data, rev, md5 = rom_gate.gate_file(args.rom, EXPECT_REVISION)
        except rom_gate.RomGateRefusal as exc:
            sys.stderr.write("REFUSED rom-hash-gate: %s\n" % exc)
            return 2
        out = args.out
        if out is None:
            root = os.environ.get("PORT_GEN_ROOT") or os.path.join(GEN_ROOT_DEFAULT, md5[:8])
            out = os.path.join(root, "10-bolt", "title_bolt")
        out = os.path.abspath(os.path.expanduser(out))
        if inside_git_tree(out):
            raise Refusal("output %s lies inside a git work tree" % out)
        res = build(data, md5)
    except Refusal as exc:
        sys.stderr.write("REFUSED title-bolt: %s\n" % exc)
        return 2
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "title_bolt.json")
    text = json.dumps(res, indent=1, sort_keys=True) + "\n"
    with open(path, "w") as f:
        f.write(text)
    c = res["consts"]
    sys.stdout.write("title_bolt %s\n" % path)
    sys.stdout.write("md5 %s\n" % hashlib.md5(text.encode()).hexdigest())
    sys.stdout.write("records %d frames %d dir_table_bytes %d\n" % (len(res["records"]), len(res["frames"]),
                                                                    res["direction"]["table_bytes"]))
    sys.stdout.write("table_address %s stop_distance %d draw_mask %d jitter_offset %d direction_mask %d\n" % (
        c["table_address"], c["stop_distance"], c["draw_mask"], c["jitter_offset"], c["direction_mask"]))
    for k, v in sorted(res["pins"].items()):
        sys.stdout.write("pin %s %s md5 %s\n" % (k, v["range"], v["md5"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
