#!/usr/bin/env python3
"""title_objects.py — importer: the title objects' sprite data (mission port-018).

Reads, from the owner ROM (revision G) behind the shared gate (tools/rom_gate.py of a soe-re pin export):
  * everything the landed text importer reads (native/importer/title_text.py, by import: the code pins of the
    request writer, the allocator, the insert, the consumer, the multi-entry emit, the shadow init and the NMI
    ship; the emit/allocator constants; the 16x16 slot tables at 80:9538/9478/94D8);
  * the object scripts: the flipbook chain (gate 388) and the text chain (gate 390), each rooted at its gate's
    pointer record target past the gate prologue (title_text.chain_root): units [28 w n C1] then the loop op 41
    for the flipbook, units [28 w 01 C1] with the last unit followed by 41 for the text; each unit's frame address
    (bank D1, op 0x28's bank addition) and pass count n;
  * the creation path of the title's objects (op BA): CREATE_SITES, the store runs, the type's definition
    record and its script pointer record (read_creation);
  * every chained frame record (count, start, precheck, the 5-byte entries) of both chains;
  * the OBJ characters of every tile id the title's emitters place: the 16x16 ids of the flipbook, text and bolt
    frames through the table at EE:0000 and the 8x8 ids through D9:0000, unpacked with title_obj.py's
    unpackers (by import; its law sites are checked by md5) into palette indices, 4 characters per 16x16 id
    (in the order n, n+1, n+16, n+17) and 1 per 8x8 id;
  * the 8x8 cache constants: the slot VRAM base (title_obj.OBJ_BASE_WORD, 16 words per slot).
Code ranges are pinned by md5; a mismatch refuses by name (exit 2, no output).

Output: <gen root>/18-objects/title_objects/title_objects.json (private; never in the repository)
  gen root = $PORT_GEN_ROOT or ~/.local/share/evermore/port-gen/<md5[:8]>/

usage: title_objects.py [--rom ROM] [--re-pin PIN] [--out DIR]
"""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import title_text as TT  # noqa: E402  landed importer (constants, pins, frame reader)
import title_obj as TO   # noqa: E402  landed importer (the tile-stream unpackers)
import title_bolt as TB  # noqa: E402  landed importer (the bolt's frames: their tile ids)
import object_scripts as OScripts  # noqa: E402 original slot bytecode, private output only

SCRIPT_BANK = 0xCA       # the bank of the object scripts the gates open (checked against each gate target)

SCHEMA = "title-objects/1"
EXPECT_REVISION = "G"
ROM_DEFAULT = TT.ROM_DEFAULT
RE_PIN_DEFAULT = TT.RE_PIN_DEFAULT
GEN_ROOT_DEFAULT = TT.GEN_ROOT_DEFAULT

FLIPBOOK_GATE = 388      # the director's gate operand that opens the flipbook object's chain
OP_FRAME, OP_YIELD, OP_LOOP = 0x28, 0xC1, 0x41
TITLE_TYPE = 32          # the op-BA object type of the title's objects (the director's operand byte)

# The object creation path the title uses (op BA, 8C:E0DA): the type's definition record from the word table
# the handler indexes, the allocator 8F:B26F, the init 8F:B055, the activation 8F:C3A4/C443 with the list move
# 8F:B24C and the pointer writer 90:817B, the position set 8F:C279 with the map lookup 90:981A/8F:A8EC, the
# palette init 90:CD19; the pool boot of the title scene 8F:B1DA. Every value the native creation uses is read
# at one of these instruction sites, opcode-checked: (label, address, opcode, operand bytes).
CREATE_SITES = [
    ("ba_def_table", 0x8CE0E3, 0xBF, 3),      # LDA long,X : the type -> definition record word table
    ("ba_create_call", 0x8CE125, 0x22, 3),    # JSL : the creation routine
    ("ba_handle_cell", 0x8CE129, 0x8E, 2),    # STX abs : the created handle's cell
    ("boot_counters", 0x8FB1E0, 0xA9, 2),     # LDA #imm16 : the object counters $1076/$1072 at the scene boot
    ("boot_count_cell_a", 0x8FB1E3, 0x8D, 2), # STA abs : the counters' cells
    ("boot_count_cell_b", 0x8FB1E6, 0x8D, 2),
    ("boot_count_zero", 0x8FB1E9, 0x9C, 2),   # STZ abs : the third counter
    ("boot_new_clear", 0x8FB1FB, 0x9C, 2),    # STZ abs : the new-objects list's head
    ("boot_used_head", 0x8FB1EC, 0xA9, 2),    # LDA #imm16 : the active list's head at the scene boot
    ("boot_used_cell", 0x8FB1EF, 0x8D, 2),    # STA abs : the active list's head cell
    ("boot_free_head", 0x8FB204, 0xA9, 2),    # LDA #imm16 : the first pool record
    ("boot_free_cell", 0x8FB207, 0x8D, 2),    # STA abs : the free list's head cell
    ("boot_count", 0x8FB20A, 0xA0, 2),        # LDY #imm16 : the pool's linked record count
    ("boot_stride", 0x8FB20F, 0x69, 2),       # ADC #imm16 : the record size
    ("boot_link", 0x8FB212, 0x9D, 2),         # STA abs,X : the record's list link offset
    ("alloc_new_cell", 0x8FB27C, 0xAD, 2),    # LDA abs : the new-objects list's head cell
    ("alloc_flags", 0x8FB285, 0xA9, 2),       # LDA #imm16 : the new record's flags (STA $0010,X)
    ("count_a", 0x8FB055, 0xEE, 2),           # INC abs : the creation's counters
    ("count_b", 0x8FB058, 0xEE, 2),
    ("def_ptr_field", 0x8FB06C, 0x99, 2),     # STA abs,Y : the definition record pointer's slot field
    ("def_flags", 0x8FB074, 0x1F, 3),         # ORA long,X : the definition record's flags word
    ("init_f22", 0x8FB07B, 0xA9, 2),          # LDA #imm16 : slot +$22
    ("init_ffff", 0x8FB081, 0xA9, 2),         # LDA #imm16 : the empty-link fill
    ("init_f2e", 0x8FB0FA, 0xA9, 2),          # LDA #imm16 : slot +$2E
    ("zero_cell_a", 0x8FB0F4, 0x8D, 2),       # STA abs : engine cells the init clears
    ("zero_cell_b", 0x8FB0F7, 0x8D, 2),
    ("init_f24_cell", 0x8FB100, 0xAD, 2),     # LDA abs : the cell copied into slot +$24, then cleared
    ("def_f2a", 0x8FB10C, 0xBF, 3),           # LDA long,X : definition record -> slot +$2A
    ("def_f2c", 0x8FB113, 0xBF, 3),           # LDA long,X : definition record -> slot +$2C
    ("def_f40", 0x8FB11A, 0xBF, 3),           # LDA long,X : definition record -> slot +$40
    ("pos_cell_x", 0x8FB129, 0xAD, 2),        # LDA abs : the position override cells
    ("pos_cell_y", 0x8FB134, 0xAD, 2),
    ("pos_none", 0x8FB12C, 0xC9, 2),          # CMP #imm16 : the override's empty value
    ("activate_count_a", 0x8FC446, 0xEE, 2),  # INC abs : the activation's counters
    ("activate_count_b", 0x8FC449, 0xCE, 2),  # DEC abs
    ("def_f07", 0x8FC44F, 0xBF, 3),           # LDA long,X : the definition record's activation word
    ("activate_eor", 0x8FC47B, 0x49, 2),      # EOR #imm16 : the activation's flag toggle
    ("activate_from", 0x8FC481, 0xA2, 2),     # LDX #imm16 : the list the record leaves
    ("activate_to", 0x8FC484, 0xA0, 2),       # LDY #imm16 : the list the record joins
    ("def_root", 0x8FC49F, 0xBF, 3),          # LDA long,X : the definition record's script pointer record
    ("pointer_record", 0x90817B, 0xBF, 3),    # LDA long,X : the pointer records' bank
    ("pointer_duration", 0x908192, 0xA9, 1),  # LDA #imm8 : the installed duration
    ("def_f0b", 0x90CD24, 0xBF, 3),           # LDA long,X : the palette init's first word
    ("def_f09", 0x90CD67, 0xBF, 3),           # LDA long,X : the palette init's second word
    ("pal_f0c", 0x90CD6D, 0xA9, 2),           # LDA #imm16 : slot +$0C
    ("pal_f74", 0x90CD73, 0xA9, 2),           # LDA #imm16 : slot +$74
    ("layer_alt_bit", 0x8FA8EC, 0x89, 2),     # BIT #imm16 : the map word's alternate-layer bit
    ("layer_mask", 0x8FA8F1, 0x29, 2),        # AND #imm16 : the map word's layer bits (dp $44 -> slot +$18)
    ("map_row_shift", 0x8FC29C, 0x29, 2),     # AND #imm16 : the row byte of the position index
    ("map_attr", 0x8FC2D8, 0xBF, 3),          # LDA long,X : the map word (bank $7F, +4 into the cell record)
]
# the store runs whose operands the importer reads off the code (STA abs,Y with operand offsets)
STORE_RUNS = [("ffff_fields", 0x8FB084, 0x8FB099), ("zero_fields", 0x8FB09A, 0x8FB0F4),
              ("activate_zero", 0x8FC48D, 0x8FC49C)]
CREATE_PINS = [
    ("op_ba", 0x8CE0DA, 0x8CE12E, "dc6d67e44e8f868916e5bcedea1eca2f"),
    ("create", 0x8FB045, 0x8FB15D, "f3b5d690a3b346c7cc165e513804490f"),
    ("alloc_list", 0x8FB24C, 0x8FB28E, "422d994f5505b53ee97bb3b152cbfcd6"),
    ("pool_boot", 0x8FB1DA, 0x8FB21F, "66ccf05e06041454c6f5adba0a6a63f8"),
    ("activate", 0x8FC3A4, 0x8FC4E9, "bae1ff3c2e638ea3b7e8453a82bbce91"),
    ("position_set", 0x8FC279, 0x8FC30C, "5e68223f3829dc12b884bc441b3d944a"),
    ("layer_bits", 0x8FA8E4, 0x8FA8F7, "09bec058650311f79e9904054edd30a7"),
    ("map_lookup", 0x90981A, 0x90983E, "9f72eaa5a26963e6230ea16532e8cca5"),
    ("palette_init", 0x90CD19, 0x90CD7F, "cce1d9cf91091e1237bbe58fb0b07bf0"),
    ("pointer_init", 0x90817B, 0x90819A, "23bbaf6c7d987a6db99897ab5cf2c910"),
    ("pass_budget", 0x808F84, 0x808FED, "913eb4a99ddf856b98d22c31395ad72d"),
]
# extra pins of this mission: (label, bank, start, end exclusive, md5)
PINS = [
    ("script_flipbook", 0xCA, 0x5D9F, 0x5DF0, "2f0c2bd115b456c78e9ce53eb1120aa6"),
    ("script_text", 0xCA, 0x5DF3, 0x5E20, "75937d18477f29ec065aed3ffa16817e"),
    ("oam_ship", 0x80, 0x82E9, 0x830C, "9f9f844305bd2e5f88becee46d09cbf3"),
]


class Refusal(Exception):
    pass


def md5_of(b):
    return hashlib.md5(bytes(b)).hexdigest()


def read_units(data, at, allow_count):
    """[28 w n C1] units from CA:at up to the loop op 0x41 (the text chain's last unit is [28 w 41])."""
    units = []
    pc = at
    for _ in range(64):
        off = TT.file_offset(SCRIPT_BANK, pc)
        if data[off] != OP_FRAME:
            if data[off] == OP_LOOP:
                return units, pc
            raise Refusal("chain CA:%04X: op %02X at CA:%04X is neither the frame op nor the loop op" % (
                at, data[off], pc))
        w = data[off + 1] | data[off + 2] << 8
        if data[off + 3] == OP_LOOP:
            units.append({"at": "%04X" % pc, "frame_addr": "%04X" % w, "n": 1, "last": True})
            return units, pc + 3
        n, y = data[off + 3], data[off + 4]
        if y != OP_YIELD or not (1 <= n <= allow_count):
            raise Refusal("chain CA:%04X: unit at CA:%04X ends %02X %02X, not [n C1] with n in 1..%d" % (
                at, pc, n, y, allow_count))
        units.append({"at": "%04X" % pc, "frame_addr": "%04X" % w, "n": n})
        pc += 5
    raise Refusal("chain CA:%04X: no loop op within 64 units" % at)


def rom_off(addr):
    return addr & 0x3FFFFF


def read_creation(data, record_shift=0):
    """the creation path's constants (CREATE_SITES), the store runs, and the title type's definition record,
    its script pointer record and target. record_shift moves the definition record read (negative controls)."""
    pins = {}
    for label, a0, a1, want in CREATE_PINS:
        got = md5_of(data[rom_off(a0):rom_off(a1)])
        if got != want:
            raise Refusal("creation pin %s %06X..%06X md5 %s, expected %s" % (label, a0, a1 - 1, got, want))
        pins[label] = {"range": "%06X..%06X" % (a0, a1 - 1), "md5": got}
    sites = {}
    for label, addr, op, n in CREATE_SITES:
        off = rom_off(addr)
        if data[off] != op:
            raise Refusal("creation site %s %06X opcode %02X, expected %02X" % (label, addr, data[off], op))
        sites[label] = int.from_bytes(data[off + 1:off + 1 + n], "little")
    runs = {}
    for label, a0, a1 in STORE_RUNS:
        pc, offs = rom_off(a0), []
        if data[pc] == 0x7B:                       # TDC: the zero runs start with A := 0
            pc += 1
        while pc < rom_off(a1):
            if data[pc] != 0x99:
                raise Refusal("store run %s: opcode %02X at %06X is not STA abs,Y" % (label, data[pc], pc))
            offs.append(data[pc + 1] | data[pc + 2] << 8)
            pc += 3
        runs[label] = offs
    if sites["ba_create_call"] != 0x8FB045 & 0xFFFFFF:
        raise Refusal("op BA calls %06X, not the transcribed creation routine" % sites["ba_create_call"])
    table = sites["ba_def_table"]
    toff = rom_off(table) + 2 * TITLE_TYPE
    rec = (data[toff] | data[toff + 1] << 8) + record_shift
    dbank = table >> 16
    fields = {}
    for label in ("def_flags", "def_f2a", "def_f2c", "def_f40", "def_f07", "def_root", "def_f0b", "def_f09"):
        site = sites[label]
        if site >> 16 != dbank or site & 0xFFFF >= 0x40:
            raise Refusal("creation site %s reads %06X outside the definition record bank %02X" % (label, site, dbank))
        a = rom_off((dbank << 16) | ((site & 0xFFFF) + rec))
        fields[label] = data[a] | data[a + 1] << 8
    pbank = sites["pointer_record"] >> 16
    pa = rom_off((pbank << 16) | fields["def_root"])
    target = data[pa] | data[pa + 1] << 8 | data[pa + 2] << 16
    return {"sites": sites, "runs": runs, "pins": pins, "type": TITLE_TYPE,
            "def": {"record": "%02X:%04X" % (dbank, rec), "record_word": rec, "fields": fields},
            "root": {"record": "%02X:%04X" % (pbank, fields["def_root"]), "target": target}}


def chars_of(rom, size, tile_id):
    data, addr, masked, used = TO.decode_request(rom, size, tile_id)
    n = 4 if size == 16 else 1
    return [TO.tile_pixels(data[32 * i:32 * i + 32]) for i in range(n)], "%06X" % addr


def build(data, rom_md5, record_shift=0, def_shift=0):
    pinned = {}
    for label, bank, a0, a1, want in PINS:          # this mission's pins first: a refusal names them
        got = md5_of(data[TT.file_offset(bank, a0):TT.file_offset(bank, a1)])
        if want and got != want:
            raise Refusal("code pin %s %02X:%04X..%04X md5 %s, expected %s" % (label, bank, a0, a1 - 1, got, want))
        pinned[label] = {"range": "%02X:%04X..%04X" % (bank, a0, a1 - 1), "md5": got}
    try:
        text = TT.build(data, rom_md5, record_shift=record_shift)   # refuses by name on any landed pin
        bolt = TB.build(data, rom_md5)
        TO.check_sites(data)
    except (TT.Refusal, TB.Refusal, TO.ImportRefusal) as exc:
        raise Refusal("landed importer: %s" % exc)
    pinned.update(text["pins"])
    chains = {}
    frames = {}
    roots = {"flipbook": TT.chain_root(data, FLIPBOOK_GATE),
             "text": TT.chain_root(data, TT.TEXT_GATE, record_shift)}
    for name, cap in (("flipbook", 8), ("text", 1)):
        at = roots[name]["root"]
        if roots[name]["bank"] != SCRIPT_BANK:
            raise Refusal("chain %s: root bank %02X, not the script bank %02X" % (name, roots[name]["bank"], SCRIPT_BANK))
        units, loop_at = read_units(data, at, cap)
        if len(units) < 2:
            raise Refusal("chain %s: %d units" % (name, len(units)))
        chains[name] = {"at": "%04X" % at, "loop_at": "%04X" % loop_at, "units": units,
                        "gate": roots[name]["gate"], "gate_record": roots[name]["record"],
                        "gate_target": roots[name]["target"]}
        for u in units:
            if u["frame_addr"] not in frames:
                try:
                    frames[u["frame_addr"]] = TT.read_frame(data, int(u["frame_addr"], 16))
                except TT.Refusal as exc:
                    raise Refusal(str(exc))
    ids16, ids8 = set(), set()
    for fr in frames.values():
        for e in fr["entries"]:
            (ids16 if e["flags"] & 1 else ids8).add(e["tile"])
    for fr in bolt["frames"].values():
        for e in fr["entries"]:
            ids16.add(e["tile"])
    chars16, chars8, streams = {}, {}, {}
    try:
        for t in sorted(ids16):
            chars16[str(t)], streams["16:%d" % t] = chars_of(data, 16, t)
        for t in sorted(ids8):
            chars8[str(t)], streams["8:%d" % t] = chars_of(data, 8, t)
    except TO.ImportRefusal as exc:
        raise Refusal("tile stream: %s" % exc)
    res = {"schema": SCHEMA, "rom": {"revision": EXPECT_REVISION, "md5": rom_md5},
           "pins": pinned, "consts": text["consts"], "tables": text["tables"],
           "c8": {"vram_base": TO.OBJ_BASE_WORD, "slot_words": 16, "slots": 0x80},
           "chains": chains, "frames": frames, "chars16": chars16, "chars8": chars8, "streams": streams,
           "obj_base_word": TO.OBJ_BASE_WORD, "object_scripts": OScripts.build(data)}
    creation = read_creation(data, def_shift)
    if creation["root"]["target"] != res["object_scripts"]["idle_target"] and def_shift == 0:
        raise Refusal("creation root %06X is not the imported idle script %06X" % (
            creation["root"]["target"], res["object_scripts"]["idle_target"]))
    res["creation"] = creation
    return res


def main(argv=None):
    ap = argparse.ArgumentParser(description="title objects importer (refuses by name)")
    ap.add_argument("--rom", default=ROM_DEFAULT)
    ap.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    ap.add_argument("--out", default=None)
    args = ap.parse_args(argv)
    try:
        rom_gate = TT.import_gate(args.re_pin)
        try:
            data, rev, md5 = rom_gate.gate_file(args.rom, EXPECT_REVISION)
        except rom_gate.RomGateRefusal as exc:
            sys.stderr.write("REFUSED rom-hash-gate: %s\n" % exc)
            return 2
        out = args.out
        if out is None:
            root = os.environ.get("PORT_GEN_ROOT") or os.path.join(GEN_ROOT_DEFAULT, md5[:8])
            out = os.path.join(root, "18-objects", "title_objects")
        out = os.path.abspath(os.path.expanduser(out))
        if TT.inside_git_tree(out):
            raise Refusal("output %s lies inside a git work tree" % out)
        res = build(data, md5)
    except (Refusal, TT.Refusal, TB.Refusal, OScripts.Refusal) as exc:
        sys.stderr.write("REFUSED title-objects: %s\n" % exc)
        return 2
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "title_objects.json")
    text = json.dumps(res, sort_keys=True) + "\n"
    with open(path, "w") as f:
        f.write(text)
    sys.stdout.write("title_objects %s\n" % path)
    sys.stdout.write("md5 %s\n" % hashlib.md5(text.encode()).hexdigest())
    for name, c in sorted(res["chains"].items()):
        sys.stdout.write("chain %s at CA:%s units %d loop_at CA:%s passes_per_period %d\n" % (
            name, c["at"], len(c["units"]), c["loop_at"], sum(u["n"] for u in c["units"]) + 1))
    sys.stdout.write("frames %d chars16_ids %d chars8_ids %d\n" % (len(res["frames"]), len(res["chars16"]),
                                                                   len(res["chars8"])))
    for k, v in sorted(res["pins"].items()):
        sys.stdout.write("pin %s %s md5 %s\n" % (k, v["range"], v["md5"]))
    scripts = res["object_scripts"]
    for gate, record in sorted(scripts["gates"].items()):
        print("object_gate %s record %06X target %06X" % (gate, record["record"], record["target"]))
    cr = res["creation"]
    print("creation type %d def_record %s def_flags %04X root_record %s root_target %06X" % (
        cr["type"], cr["def"]["record"], cr["def"]["fields"]["def_flags"], cr["root"]["record"], cr["root"]["target"]))
    for k in sorted(cr["sites"]):
        print("creation_site %s value %X" % (k, cr["sites"][k]))
    for k in sorted(cr["runs"]):
        print("creation_run %s offsets %s" % (k, ",".join("%02X" % o for o in cr["runs"][k])))
    print("object_script_bytes %d dispatch_opcodes %s" % (
        len(scripts["bytes"]), ",".join("%02X" % int(op) for op in sorted(scripts["dispatch"], key=int))))
    for name, pin in sorted(scripts["pins"].items()):
        print("object_pin %s start %06X end %06X md5 %s" % (name, pin["start"], pin["end"], pin["md5"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
