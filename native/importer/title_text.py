#!/usr/bin/env python3
"""title_text.py — importer: the title text-sprite path's ROM data (mission port-011).

Reads, from the owner ROM (revision G) behind the shared gate:
  * the sprite-tile cache tables the multi-entry builder stores from: the 16x16 slot VRAM words at
    80:9538 (0x60 words), the slot name-table bits at 80:9478 (0x60 bytes) and the slot tile numbers
    at 80:94D8 (0x60 bytes);
  * the multi-entry emit constants: the attribute-mask cell setter (80:9034/80:9041), the on-screen
    bounds of the two entry loops and of the whole-frame precheck (80:906C..80EE, 80:912E..90EE);
  * the request-writer constants: the first form's priority subtraction (8F:C68F SBC #$000A) and the
    depth adjustment (8F:C6CD..C6D5);
  * the allocator constants: the three attribute bases (8F:C739/C74C/C751/C756) and the two priority
    additions (8F:C79E ADC #$0040, 8F:C7A9 ADC #$0080);
  * the shadow constants: the hiding fill byte (80:8FFD LDA #$E0), the cursor resets (80:901F
    LDA #$01FF, 80:9024 LDX #$0040);
  * the per-pass load budget refill (the pass init 80:8F84: 80:8FE5 LDA #imm8, STA $D8);
  * the object's frame chain: its root is read off the ROM pointer record the object's gate selects
    (the gate directory C4:42D2 + gate, a word per gate, naming a C4 pointer record whose first three
    bytes are the script target the pointer writer 90:811B installs), past the gate prologue (op 52,
    op 4B with its two operand bytes); then the script units [28 w 01 C1] (each sets the object's
    sprite frame pointer to the ROM address D1:w; the object script op 0x28 at 90:841D adds the
    bank 0xA9 to the op index), and, for every chained frame address, the frame record
    (count, start, the four precheck bytes, the 5-byte entries).
Code ranges are pinned by md5. A mismatch refuses by name (exit 2, no output). Output: one JSON
resource in the gen root (private; never in the repository):
  <gen root>/12-text/title_text/title_text.json   gen root = $PORT_GEN_ROOT or ~/.local/share/evermore/port-gen/<md5[:8]>/

The emit's mask cell dp $07 is not an anchor: the one-entry emit stores it (80:9034 LDA #imm8, STA $07)
and the multi-entry emit clears its low bit (80:9041 LDA #imm8, TRB $07); the engines derive the mask
from these two imported sites (emit_attr_mask_bolt, emit_alt_flag).

usage: title_text.py [--rom ROM] [--re-pin PIN] [--out DIR]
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
SCHEMA = "title-text/1"

# code ranges pinned by md5: (label, bank, start, end exclusive, md5 of the range bytes)
PINS = [
    ("emit", 0x80, 0x9032, 0x9478, "497e3983f3035a826a9a65a282c8fdc8"),       # both entry loops + precheck + stores
    ("builder", 0x80, 0x96BA, 0x96FC, "dd862d4ab5f8e68cf487875f50af18ab"),    # the per-frame request consumer
    ("queue_clear", 0x80, 0x9684, 0x96BA, "90e36dde40346c0ac86ff5e3ce1aae28"),  # the record-pool free list rebuild
    ("request_writer", 0x8F, 0xC65A, 0xC6F0, "5c7a398fa365d046bf9dcd81c826db4b"),  # the per-object sprite request
    ("allocator", 0x8F, 0xC708, 0xC7C0, "325a8a99deac64ba304c1e2bdba8f71e"),  # the request gate + position/attr/prio
    ("position_call", 0x8F, 0xC266, 0xC2E0, "168057fef41bd18bf7b84474975755e9"),  # the op-43 engine call
    ("object_walk", 0x8F, 0xC5B3, 0xC660, "33784c761e6f25411a197a5286ca0fc5"),  # the per-frame object walk
    ("frame_set_op", 0x90, 0x841D, 0x8434, "796a1842e0899eed2652f6c12a8e9b95"),  # object script op 0x28: frame pointer
    ("loop_mark_op", 0x90, 0x8371, 0x8381, "70a268010e7cd7f3da902e4ecdb2925b"),  # object script op 0x01: the loop point
    ("shadow_init", 0x80, 0x8FED, 0x9031, "6cc330c8e4d2ba2bb2d52483200082fd"),  # the tail hide + the cursor resets
    ("nmi_ship", 0x80, 0x8261, 0x82E9, "9015f8c11d16ae48e86d09115ec2ea75"),    # the NMI staging ship
]

# instruction sites whose operand is a constant the port uses: (label, bank, addr, opcode, operand bytes)
VALUE_SITES = [
    ("emit_attr_mask_bolt", 0x80, 0x9034, 0xA9, 1),   # LDA #imm8 : the one-entry path's mask cell $07
    ("emit_alt_flag", 0x80, 0x9041, 0xA9, 1),         # LDA #imm8 : the bit cleared for the multi-entry path
    ("clip_x_max_pre", 0x80, 0x906C, 0xC9, 2),        # CMP #imm16 : precheck x upper bound
    ("clip_y_max_pre", 0x80, 0x9093, 0xC9, 2),        # CMP #imm16 : precheck y upper bound
    ("clip_x_max_a", 0x80, 0x9133, 0xC9, 2),          # CMP #imm16 : loop A x upper bound
    ("clip_x_min_a", 0x80, 0x912E, 0xC9, 2),          # CMP #imm16 : loop A x lower bound (negative)
    ("clip_y_max_a", 0x80, 0x9150, 0xC9, 2),          # CMP #imm16 : loop A y upper bound
    ("clip_y_min_a", 0x80, 0x914B, 0xC9, 2),          # CMP #imm16 : loop A y lower bound (negative)
    ("attr_base_cc20a", 0x8F, 0xC739, 0xA9, 2),       # LDA #imm16 : allocator attribute base
    ("attr_base_fc20", 0x8F, 0xC751, 0xA9, 2),        # LDA #imm16 : allocator attribute base
    ("attr_base_cc30", 0x8F, 0xC756, 0xA9, 2),        # LDA #imm16 : allocator attribute base
    ("prio_add_head", 0x8F, 0xC79E, 0x69, 2),         # ADC #imm16 : priority + head room
    ("prio_add_self", 0x8F, 0xC7A9, 0x69, 2),         # ADC #imm16 : priority + self term
    ("req_prio_sub", 0x8F, 0xC68F, 0xE9, 2),          # SBC #imm16 : first form's priority subtraction
    ("depth_invert", 0x8F, 0xC6D2, 0x49, 2),          # EOR #imm16 : the depth adjust's inversion
    ("hide_fill", 0x80, 0x8FFD, 0xA9, 1),             # LDA #imm8 : the hiding y fill byte
    ("hi_cursor_init", 0x80, 0x901F, 0xA9, 2),        # LDA #imm16 : the high-table bit cursor reset
    ("hi_bits_init", 0x80, 0x9024, 0xA2, 2),          # LDX #imm16 : the high-table bit state reset
    ("frame_bank_add", 0x90, 0x841F, 0x69, 1),        # ADC #imm8 : op 0x28's frame bank addition
    ("budget_refill", 0x80, 0x8FE5, 0xA9, 1),         # LDA #imm8 : the pass init's load budget (STA $D8)
]

# ROM data tables: (label, bank, addr, bytes)
TABLES = [
    ("slot_vram_word", 0x80, 0x9538, 0xC0),   # the 16x16 slot's VRAM word (0x60 words)
    ("slot_nbit", 0x80, 0x9478, 0x60),        # the slot's OAM name bit
    ("slot_tile_no", 0x80, 0x94D8, 0x60),     # the slot's OAM tile byte
]

GATE_DIRECTORY = (0xC4, 0x42D2)                # the object gates' word directory (op 78's pointer writer reads it)
TEXT_GATE = 390                                # the director's gate operand that opens the text object's chain
PROLOGUE_OPS = ((0x52, 1), (0x4B, 3))          # the gate prologue before the units: reset op, palette op + operand
SCRIPT_PREFIX = [0x52, 0x4B, 0xF0, 0xBE]       # witnessed: the gate prologue ops that reset and re-arm the object
GATE_W = 10                                    # witnessed: the gate ops set obj+$0C (the request's attribute low
#                                             # bits) to 0x0A at both gates (f1799, f2035; both draws)
FRAME_BANK = 0xD1                              # the bank op 0x28 computes: 0x28 + 0xA9
UNIT = [0x28, 0x01, 0xC1]                      # set frame, mark loop, final yield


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


def read_frame(data, addr):
    """one sprite frame at FRAME_BANK:addr: [count, start, precheck[4], entries of 5 at +start]."""
    off = file_offset(FRAME_BANK, addr)
    count = data[off]
    start = data[off + 1]
    if count < 1 or start < 6:
        raise Refusal("frame D1:%04X: count %d start %d outside the multi-entry form" % (addr, count, start))
    pre = list(data[off + 2:off + 6])
    ents = []
    for i in range(count):
        e = data[off + start + 5 * i: off + start + 5 * i + 5]
        if len(e) != 5:
            raise Refusal("frame D1:%04X: entry %d truncated" % (addr, i))
        ents.append({"flags": e[0], "dx": e[1], "dy": e[2], "tile": e[3] | e[4] << 8})
    return {"addr": "%04X" % addr, "count": count, "start": start, "precheck": pre, "entries": ents}


def gate_target(data, gate, record_shift=0):
    """the script target of an object gate: the directory word at C4:42D2 + gate names a C4 pointer record;
    its bytes 0..2 are the target (bank in byte 2), byte 3 the selection flags (0 here: no indexed form).
    record_shift moves the record read by that many records of four bytes (negative controls only)."""
    bank, at = GATE_DIRECTORY
    off = file_offset(bank, at + gate)
    record = (data[off] | data[off + 1] << 8) + 4 * record_shift
    roff = file_offset(0xC4, record)
    target = data[roff] | data[roff + 1] << 8 | data[roff + 2] << 16
    if data[roff + 3] & 0xC0:
        raise Refusal("gate %d record C4:%04X requires indexed selection" % (gate, record))
    return record, target


def chain_root(data, gate, record_shift=0):
    """the first frame unit of a gate's chain: the gate target, past its prologue ops (checked by opcode)."""
    record, target = gate_target(data, gate, record_shift)
    bank, pc = target >> 16, target & 0xFFFF
    for op, width in PROLOGUE_OPS:
        got = data[file_offset(bank, pc)]
        if got != op:
            raise Refusal("gate %d target %02X:%04X: prologue op %02X at %04X, expected %02X" % (
                gate, bank, target & 0xFFFF, got, pc, op))
        pc += width
    return {"gate": gate, "record": "C4:%04X" % record, "target": "%02X:%04X" % (bank, target & 0xFFFF),
            "bank": bank, "prefix_at": target & 0xFFFF, "root": pc}


def read_chain(data, root=None):
    """the [28 w 01 C1] units from the text gate's chain root; stops at the first unit that does not match
    (the last frame unit is followed by op 0x41, not 0x01)."""
    root = chain_root(data, TEXT_GATE) if root is None else root
    SCRIPT_BANK, SCRIPT_CHAIN_AT = root["bank"], root["root"]
    units, frames, seen = [], {}, []
    pc = SCRIPT_CHAIN_AT
    for _ in range(64):
        off = file_offset(SCRIPT_BANK, pc)
        if data[off] != UNIT[0]:
            break
        w = data[off + 1] | data[off + 2] << 8
        tail = list(data[off + 3:off + 5])
        if tail != UNIT[1:]:
            if data[off + 3] in (0x41, 0xC1) or tail[0] in (0x41, 0xC1, 0xD3):
                units.append({"at": "%04X" % pc, "frame_addr": "%04X" % w, "last": True})
                seen.append(w)
                pc += 3
                break
            raise Refusal("script unit at CA:%04X: tail %s is not the loop mark/yield pair" % (pc, tail))
        units.append({"at": "%04X" % pc, "frame_addr": "%04X" % w})
        seen.append(w)
        pc += 5
    if len(seen) < 2:
        raise Refusal("script chain at CA:%04X: %d units, expected at least 2" % (SCRIPT_CHAIN_AT, len(seen)))
    for w in seen:
        key = "%04X" % w
        if key not in frames:
            frames[key] = read_frame(data, w)
    return units, frames


def build(data, rom_md5, pins=None, record_shift=0):
    pins = PINS if pins is None else pins
    res = {"schema": SCHEMA, "rom": {"revision": EXPECT_REVISION, "md5": rom_md5},
           "mapping": "HiROM: file = (bank & 3F) << 16 | addr (banks C0-FF: addr direct)"}
    pinned = {}
    for label, bank, a0, a1, want in pins:
        got = md5_of(data[file_offset(bank, a0):file_offset(bank, a1)])
        if want and got != want:
            raise Refusal("code pin %s %02X:%04X..%04X md5 %s, expected %s" % (label, bank, a0, a1 - 1, got, want))
        pinned[label] = {"range": "%02X:%04X..%04X" % (bank, a0, a1 - 1), "md5": got}
    res["pins"] = pinned
    consts = {}
    for label, bank, addr, op, n in VALUE_SITES:
        off = file_offset(bank, addr)
        if data[off] != op:
            raise Refusal("site %s %02X:%04X opcode %02X, expected %02X" % (label, bank, addr, data[off], op))
        v = 0
        for i in range(n):
            v |= data[off + 1 + i] << (8 * i)
        consts[label] = v
    res["consts"] = consts
    if consts["frame_bank_add"] + 0x28 != FRAME_BANK:
        raise Refusal("op 0x28 bank addition %02X does not reach the frame bank %02X" % (
            consts["frame_bank_add"], FRAME_BANK))
    tables = {}
    for label, bank, addr, n in TABLES:
        off = file_offset(bank, addr)
        raw = data[off:off + n]
        if label == "slot_vram_word":
            tables[label] = [raw[2 * i] | raw[2 * i + 1] << 8 for i in range(n // 2)]
        else:
            tables[label] = list(raw)
    res["tables"] = tables
    root = chain_root(data, TEXT_GATE, record_shift)
    units, frames = read_chain(data, root)
    prefix_off = file_offset(root["bank"], root["prefix_at"])
    prefix = list(data[prefix_off:prefix_off + 4])
    if prefix != SCRIPT_PREFIX:
        raise Refusal("gate script prefix at %02X:%04X is %s, expected %s (the witnessed gate ops)" % (
            root["bank"], root["prefix_at"], prefix, SCRIPT_PREFIX))
    consts["gate_w"] = GATE_W
    res["script"] = {"bank": "%02X" % root["bank"], "chain_at": "%04X" % root["root"],
                     "gate": root["gate"], "gate_record": root["record"], "gate_target": root["target"],
                     "gate_prefix_at": "%04X" % root["prefix_at"], "gate_prefix": ["%02X" % b for b in prefix],
                     "units": units}
    res["frames"] = frames
    for u in units:
        if u["frame_addr"] not in frames:
            raise Refusal("chain unit at %s: frame %s unread" % (u["at"], u["frame_addr"]))
    res["anchors"] = {
        "object_statics": "the check seeds the object's type fields at the window start (created at f1635, "
                          "before this mission's window; asserted equal in every draw)",
    }
    return res


def main(argv=None):
    ap = argparse.ArgumentParser(description="title text-sprite importer (refuses by name)")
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
            out = os.path.join(root, "12-text", "title_text")
        out = os.path.abspath(os.path.expanduser(out))
        if inside_git_tree(out):
            raise Refusal("output %s lies inside a git work tree" % out)
        res = build(data, md5)
    except Refusal as exc:
        sys.stderr.write("REFUSED title-text: %s\n" % exc)
        return 2
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "title_text.json")
    text = json.dumps(res, indent=1, sort_keys=True) + "\n"
    with open(path, "w") as f:
        f.write(text)
    c = res["consts"]
    sys.stdout.write("title_text %s\n" % path)
    sys.stdout.write("md5 %s\n" % hashlib.md5(text.encode()).hexdigest())
    sys.stdout.write("chain_units %d frames %d slot_words %d\n" % (
        len(res["script"]["units"]), len(res["frames"]), len(res["tables"]["slot_vram_word"])))
    sys.stdout.write("attr_bases %04X/%04X/%04X prio_adds %04X/%04X prio_sub %04X bounds %04X/%04X/%04X/%04X\n" % (
        c["attr_base_cc20a"], c["attr_base_fc20"], c["attr_base_cc30"], c["prio_add_head"],
        c["prio_add_self"], c["req_prio_sub"], c["clip_x_max_a"], c["clip_x_min_a"],
        c["clip_y_max_a"], c["clip_y_min_a"]))
    for k, v in sorted(res["pins"].items()):
        sys.stdout.write("pin %s %s md5 %s\n" % (k, v["range"], v["md5"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
