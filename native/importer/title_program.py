#!/usr/bin/env python3
"""title_program.py — importer: the title's two event-VM threads, read from named ROM sites (mission port-009).

Reads, from the owner ROM behind the shared banked gate (revision G):
  * the root-thread directory entry (93:800C: word, byte) and the zone-thread directory entry (the table at
    93:801B, stride 5, entry for the scene index; the title scene is index 97), and the spawn law that turns a
    (word, byte) pair into a program pointer (the allocator at 8C:D2FD, checked as bytes);
  * the program spans of both threads and of the thread the director calls first (bank 93), as hex in the
    resource (private: the gen root only, never the repository);
  * the VM handler table (8C:ECBE) entries of every opcode the title uses, and a byte signature of each handler
    entry, so a changed handler refuses by name;
  * the two bit-mask tables the bit-set opcode uses (80:A87E set masks, 80:A886 clear masks).

Writes one JSON resource, schema title-vm-program/1. Every site is checked (md5 of its bytes) before its value is
used; a mismatch refuses by name (exit 2, no output). The ROM is read only through the shared gate.

usage: title_program.py [--rom ROM] [--re-pin PIN] [--out DIR] [--scene N]
  default out: <gen root>/09-title-vm/ with gen root $PORT_GEN_ROOT or ~/.local/share/evermore/port-gen/<rom md5[:8]>/ ;
  a path inside a git work tree is refused.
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
SCHEMA = "title-vm-program/1"
TITLE_SCENE = 97            # $0ADB at the first VM pass of the title run (checked by title_vm_check.py)

# Program spans copied into the resource (bank 93, file order). Inclusive start, exclusive end.
SPANS = [
    ("root_thread", 0x93E1D0, 0x93E1F0),     # the first thread (directory entry 93:800C)
    ("call_child", 0x93A3E0, 0x93A400),      # the thread the director calls at its first pass
    ("title_threads", 0x93E410, 0x93E760),   # flicker (E41A..E46C), director (E46C..), second flicker (E456)
]
ROOT_DIR_SITE = (0x93, 0x800C)            # 3-byte entries: word, byte
ZONE_DIR_SITE = (0x93, 0x801B)            # 5-byte entries: word, byte, 2 more
ZONE_DIR_STRIDE = 5
HANDLER_TABLE = (0x8C, 0xECBE)            # word per opcode, index = opcode
USED_OPS = [0x00, 0x04, 0x05, 0x07, 0x08, 0x09, 0x0C, 0x18, 0x19, 0x1A, 0x1B, 0x26, 0x29, 0x2A, 0x30, 0x33, 0x3A, 0x43,
            0x5C, 0x78, 0x83, 0x86, 0x97, 0x9B, 0xA7, 0xA8, 0xAE, 0xB3, 0xB5, 0xBA, 0xC0]
SIG_LEN = 6
MASK_SET = (0x80, 0xA87E)
MASK_CLEAR = (0x80, 0xA886)
# Structure sites checked by md5 of their bytes: (label, bank, addr, length, md5). Each pins a law the engine code
# relies on; the ROM bytes themselves are not kept in this file.
SITES = [
    ("scheduler_guard", 0x8C, 0xD3E2, 9, "e87d38d6b19233da2c85c16064e20977"),
    ("state_table", 0x8C, 0xD40E, 10, "247ae8d6edfb7158863de21f70f915eb"),
    ("state4_time_wait", 0x8C, 0xD41C, 16, "dcd792efa0dba130f211c0699791d1d6"),
    ("run_entry", 0x8C, 0xD47B, 16, "20120acba8d56aecc0e34e6df63fc556"),
    ("vm_loop", 0x8C, 0xD48B, 14, "848c3b246b9eaf569d34c463bb8ace8b"),
    ("alloc_slot", 0x8C, 0xD2FD, 12, "50e01b38a65fc12634d17ecdcda637c7"),
    ("alloc_pointer", 0x8C, 0xD313, 14, "61af73f92cb1156ab08873ad0dd3f4fd"),
    ("queue_append", 0x8C, 0xD26B, 19, "f6a734f275f78388d91e4229e5172a4b"),
    ("root_spawn", 0x8C, 0xD20F, 10, "7010cdf2c5778c809477bb71a0344adc"),
    ("zone_spawn", 0x8C, 0xD2B1, 12, "b72e1a6568d4ac38e09dcbd56eb64ec2"),
    ("pass_clock", 0x8E, 0xE417, 8, "417f6b5c1196603525dce4ac0261d9aa"),
    ("jump_tail", 0x8C, 0xD81D, 16, "9f17af75bd28917ef060725d8b896be4"),
    ("fetch_loop", 0x8C, 0xEE44, 6, "2918b40de67cee3da8a90ca8d59d1e1d"),
    ("fetch_rng", 0x8C, 0xF057, 11, "f88805c99f5ac2cf30c2721683a31881"),
]


class Refusal(Exception):
    pass


def file_offset(bank, addr):
    """HiROM: banks 00-3F/80-BF map addr 8000-FFFF to (bank & 3F) << 16 | addr; banks 40-7D/C0-FF are linear."""
    if (bank & 0x7F) >= 0x40:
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


def rd(data, bank, addr, n=1):
    off = file_offset(bank, addr)
    return list(data[off:off + n])


def spawn_pointer(word, byte):
    """The allocator's pointer law (8C:D2FD): offset = byte << 16 | word; bank = 0x93 + (offset >> 15); the low 16
    bits are 0x8000 | (offset & 0x7FFF)."""
    off = (byte << 16) | word
    return ((0x93 + (off >> 15)) << 16) | 0x8000 | (off & 0x7FFF)


def build(data, rom_md5, scene):
    for label, bank, addr, n, digest in SITES:
        if hashlib.md5(bytes(rd(data, bank, addr, n))).hexdigest() != digest:
            raise Refusal("site %s %02X:%04X differs from the expected bytes (md5)" % (label, bank, addr))
    root = rd(data, ROOT_DIR_SITE[0], ROOT_DIR_SITE[1], 3)
    zbase = ZONE_DIR_SITE[1] + ZONE_DIR_STRIDE * scene
    zone = rd(data, ZONE_DIR_SITE[0], zbase, 3)
    root_w, root_b = root[0] | root[1] << 8, root[2]
    zone_w, zone_b = zone[0] | zone[1] << 8, zone[2]
    root_pc, zone_pc = spawn_pointer(root_w, root_b), spawn_pointer(zone_w, zone_b)
    spans = []
    for label, lo, hi in SPANS:
        bank, a = lo >> 16, lo & 0xFFFF
        spans.append({"label": label, "start": lo, "end": hi, "hex": bytes(rd(data, bank, a, hi - lo)).hex()})
    if not (spans[0]["start"] <= root_pc < spans[0]["end"]):
        raise Refusal("root thread pointer %06X lies outside its span" % root_pc)
    if not (spans[2]["start"] <= zone_pc < spans[2]["end"]):
        raise Refusal("zone thread pointer %06X lies outside its span" % zone_pc)
    handlers = {}
    sigs = {}
    for op in USED_OPS:
        a = rd(data, HANDLER_TABLE[0], HANDLER_TABLE[1] + 2 * op, 2)
        h = a[0] | a[1] << 8
        handlers["%02X" % op] = h
        sigs["%02X" % op] = bytes(rd(data, HANDLER_TABLE[0], h, SIG_LEN)).hex()
    return {
        "schema": SCHEMA,
        "rom": {"revision": EXPECT_REVISION, "md5": rom_md5},
        "mapping": "HiROM: file = (bank & 3F) << 16 | addr",
        "spawn_law": "pointer = ((0x93 + (offset >> 15)) << 16) | 0x8000 | (offset & 0x7FFF), offset = byte << 16 | word "
                     "(8C:D2FD)",
        "scene_index": scene,
        "root": {"site": "%02X:%04X" % ROOT_DIR_SITE, "word": root_w, "byte": root_b, "pc": root_pc},
        "zone": {"site": "%02X:%04X" % (ZONE_DIR_SITE[0], zbase), "index": scene, "word": zone_w, "byte": zone_b,
                 "pc": zone_pc},
        "slot_table": {"base": 0x28FC, "stride": 0x4F, "end": 0x2F28, "queue": 0x2F28},
        "spans": spans,
        "handler_table": {"site": "%02X:%04X" % HANDLER_TABLE, "entries": handlers, "signatures": sigs},
        "bit_masks": {"set_site": "%02X:%04X" % MASK_SET, "set": rd(data, MASK_SET[0], MASK_SET[1], 8),
                      "clear_site": "%02X:%04X" % MASK_CLEAR, "clear": rd(data, MASK_CLEAR[0], MASK_CLEAR[1], 8)},
        "sites_checked": ["%s %02X:%04X" % (l, b, a) for l, b, a, _, _ in SITES],
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description="title VM program importer (refuses by name)")
    ap.add_argument("--rom", default=ROM_DEFAULT)
    ap.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    ap.add_argument("--out", default=None)
    ap.add_argument("--scene", type=int, default=TITLE_SCENE)
    args = ap.parse_args(argv)
    try:
        rom_gate = import_gate(args.re_pin)
        try:
            data, rev, md5 = rom_gate.gate_file(args.rom, EXPECT_REVISION)
        except rom_gate.RomGateRefusal as exc:
            sys.stderr.write("REFUSED rom-hash-gate: %s\n" % exc)
            return 2
        out = args.out or os.path.join(os.environ.get("PORT_GEN_ROOT", os.path.join(GEN_ROOT_DEFAULT, md5[:8])),
                                       "09-title-vm")
        out = os.path.abspath(os.path.expanduser(out))
        if inside_git_tree(out):
            raise Refusal("output %s lies inside a git work tree" % out)
        res = build(data, md5, args.scene)
    except Refusal as exc:
        sys.stderr.write("REFUSED %s\n" % exc)
        return 2
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "title_vm_program.json")
    with open(path, "w") as f:
        json.dump(res, f, indent=1, sort_keys=True)
    print("title_program rom_md5=%s out=%s" % (md5, path))
    print("root_site=%s root_pc=%06X zone_site=%s zone_pc=%06X" % (
        res["root"]["site"], res["root"]["pc"], res["zone"]["site"], res["zone"]["pc"]))
    print("spans=%d program_bytes=%d handlers=%d sites_checked=%d" % (
        len(res["spans"]), sum(s["end"] - s["start"] for s in res["spans"]), len(res["handler_table"]["entries"]),
        len(res["sites_checked"])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
