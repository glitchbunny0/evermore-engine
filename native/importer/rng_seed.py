#!/usr/bin/env python3
"""rng_seed.py — importer: the game's RNG power-on seed loop, read from named ROM sites.

Reads the seed routine at 80:8190..81EC (the code after the boot DMA blocks, reached from the reset path at
00:8020) and writes one small JSON resource: the four EOR constants and the four store points, the boot-loop
structure (which reads it performs, where its open-bus operand bytes come from), and the power-on inputs of the
loop. Nothing else of the cartridge is copied.

Every site is checked byte-for-byte before its value is used. A mismatch refuses by name (exit 2, no output).
The ROM is read only through the shared banked gate (tools/rom_gate.py of a soe-re pin export, revision G).

Power-on inputs (the convention, see native/engine/README.md):
  * entry_carry: P.C at 80:819F. Derived: the reset path clears C then XCE, and XCE leaves C = E at reset = 1;
    no carry-setting instruction lies between (checked by the oracle step trace, see rng_log_check.py boot).
  * mdr_2137: the CPU open-bus value at the $2137 read = the operand high byte of that instruction (ROM byte).
  * oam_2138, cgram_213b, vram_2139, wram_2180: zero (convention; the oracle dump at the loop shows zeros).
  * h_low_213c, v_low_213d: the low bytes of the PPU H/V counter latched by the $2137 read. These depend on the
    boot's master-clock count from power-on to the latch (it includes three boot DMA blocks) and are not derivable
    from the ROM without a cycle model. They are DECLARED here and verified against the oracle by
    rng_log_check.py boot.

usage: rng_seed.py [--rom ROM] [--re-pin PIN] [--out DIR]
  default out: <gen root>/07-rng/rng_seed/ with gen root $PORT_GEN_ROOT or
  ~/.local/share/evermore/port-gen/<rom md5[:8]>/ ; a path inside a git work tree is refused.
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
SCHEMA = "rng-seed/1"

# Declared power-on timing (oracle-measured at the boot latch; verified by rng_log_check.py boot).
DECLARED_TIMING = {"h_low_213c": 0x24, "v_low_213d": 0xFF}

# Named sites: (label, bank, address, expected opcode bytes with None = operand byte taken as a value)
# The seed routine (bank 80) in file order. Operands the importer uses as values are recorded below.
SITES = [
    ("boot_load_c", 0x80, 0x819A, [0xA9, None, None]),          # LDA #imm16 : the value is read, not stored
    ("sep_m8", 0x80, 0x819D, [0xE2, 0x20]),                      # SEP #$20   : 8-bit A
    ("adc_one_c0", 0x80, 0x819F, [0x69, 0x01]),                  # ADC #$01
    ("lda_2137_a", 0x80, 0x81A1, [0xAD, 0x37, 0x21]),            # LDA $2137  (SLHV: open bus)
    ("eor_2138", 0x80, 0x81A4, [0x4D, 0x38, 0x21]),              # EOR $2138  (OAM data read)
    ("adc_2137", 0x80, 0x81A7, [0x6D, 0x37, 0x21]),              # ADC $2137
    ("bcs_b2", 0x80, 0x81AA, [0xB0, 0x06]),                      # BCS -> 81B2
    ("eor_213c", 0x80, 0x81AC, [0x4D, 0x3C, 0x21]),              # EOR $213C  (OPHCT low)
    ("adc_one_b", 0x80, 0x81AF, [0x69, 0x01]),                   # ADC #$01
    ("xba", 0x80, 0x81B1, [0xEB]),                               # XBA
    ("adc_213d", 0x80, 0x81B2, [0x6D, 0x3D, 0x21]),              # ADC $213D  (OPVCT low)
    ("bcs_bd", 0x80, 0x81B5, [0xB0, 0x06]),                      # BCS -> 81BD
    ("eor_2180", 0x80, 0x81B7, [0x4D, 0x80, 0x21]),              # EOR $2180  (WMDATA read)
    ("adc_2139", 0x80, 0x81BA, [0x6D, 0x39, 0x21]),              # ADC $2139  (VMDATAL read)
    ("adc_213b", 0x80, 0x81BD, [0x6D, 0x3B, 0x21]),              # ADC $213B  (CGDATA read)
    ("rep_30", 0x80, 0x81C0, [0xC2, 0x30]),                      # REP #$30   : 16-bit A
    ("eor_k0", 0x80, 0x81C2, [0x49, None, None]),                # EOR #imm16
    ("eor_k1", 0x80, 0x81C5, [0x49, None, None]),
    ("sta_w0", 0x80, 0x81C8, [0x8D, 0x33, 0x01]),                # STA $0133  (word 0)
    ("eor_k2", 0x80, 0x81CB, [0x49, None, None]),
    ("eor_k3", 0x80, 0x81CE, [0x49, None, None]),
    ("sta_w1", 0x80, 0x81D1, [0x8D, 0x35, 0x01]),                # STA $0135  (word 1)
    ("eor_k4", 0x80, 0x81D4, [0x49, None, None]),
    ("eor_k5", 0x80, 0x81D7, [0x49, None, None]),
    ("sta_w2", 0x80, 0x81DA, [0x8D, 0x37, 0x01]),                # STA $0137  (word 2)
    ("eor_k6", 0x80, 0x81DD, [0x49, None, None]),
    ("eor_k7", 0x80, 0x81E0, [0x49, None, None]),
    ("sta_w3", 0x80, 0x81E3, [0x8D, 0x39, 0x01]),                # STA $0139  (word 3)
]
# Reset path: CLC then XCE at 00:8025..8026 (C = E at reset). Checked as bytes.
RESET_SITES = [("clc", 0x80, 0x8025, [0x18]), ("xce", 0x80, 0x8026, [0xFB])]
RESET_VECTOR_SITE = (0x00, 0xFFFC, 0x20, 0x80)   # bank 00 $FFFC holds $8020 (HiROM vector)
MDR_SITE = ("lda_2137_operand_hi", 0x80, 0x81A3)  # high operand byte of LDA $2137 = open-bus value
# The eight EOR immediates in the order they are applied, and which store follows them.
EOR_ORDER = ["eor_k0", "eor_k1", "eor_k2", "eor_k3", "eor_k4", "eor_k5", "eor_k6", "eor_k7"]
STORE_AFTER = {"sta_w0": 0, "sta_w1": 1, "sta_w2": 2, "sta_w3": 3}
STORE_RAM = {0: 0x0133, 1: 0x0135, 2: 0x0137, 3: 0x0139}


class Refusal(Exception):
    pass


def file_offset(bank, addr):
    """HiROM: banks 00-3F/80-BF map addr 8000-FFFF to (bank & 3F) << 16 | addr (the header is checked by the reset vector)."""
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


def read_site(data, bank, addr, pattern, label):
    off = file_offset(bank, addr)
    n = len(pattern)
    got = list(data[off:off + n])
    for i, want in enumerate(pattern):
        if want is not None and got[i] != want:
            raise Refusal("site %s %02X:%04X byte %d is %02X, expected %02X" % (label, bank, addr + i, i, got[i], want))
    return got


def build(data, rom_md5):
    sites = {}
    for label, bank, addr, pat in SITES:
        sites[label] = (bank, addr, read_site(data, bank, addr, pat, label))
    for label, bank, addr, pat in RESET_SITES:
        read_site(data, bank, addr, pat, label)
    # reset vector: HiROM bank 00 $FFFC
    vec = data[file_offset(0x00, 0xFFFC)] | data[file_offset(0x00, 0xFFFD)] << 8
    if vec != 0x8020:
        raise Refusal("reset vector is %04X, expected 8020" % vec)
    # boot load immediate (16-bit, read from the site): A9 lo hi
    a = sites["boot_load_c"][2]
    c16 = a[1] | a[2] << 8
    a_init, b_init = c16 & 0xFF, c16 >> 8
    # EOR immediates, in application order
    consts = []
    for lab in EOR_ORDER:
        b, ad, pb = sites[lab]
        consts.append(pb[1] | pb[2] << 8)
    # store points: the store for word i follows the (2 * (i + 1))-th EOR
    stores = []
    order = [("sta_w0", 2), ("sta_w1", 4), ("sta_w2", 6), ("sta_w3", 8)]
    for lab, n_eor in order:
        b, ad, pb = sites[lab]
        stores.append({"word": STORE_AFTER[lab], "ram": "$%04X" % STORE_RAM[STORE_AFTER[lab]],
                       "after_eor_count": n_eor})
    # store-to-word order check: each store's word index must be its position
    for i, s in enumerate(stores):
        if s["word"] != i:
            raise Refusal("store order mismatch at %d" % i)
    # open-bus source for $2137 reads: operand high byte of LDA $2137 (and of ADC $2137)
    mdr = data[file_offset(0x80, 0x81A3)]
    mdr2 = data[file_offset(0x80, 0x81A9)]
    if mdr != 0x21 or mdr2 != 0x21:
        raise Refusal("open-bus operand bytes %02X %02X" % (mdr, mdr2))
    res = {
        "schema": SCHEMA,
        "rom": {"revision": EXPECT_REVISION, "md5": rom_md5},
        "mapping": "HiROM: file = (bank & 3F) << 16 | addr",
        "sites": {lab: "%02X:%04X" % (bank, addr) for lab, bank, addr, _ in SITES},
        "boot": {
            "a_init": a_init,
            "b_init": b_init,
            "entry_carry": 1,
            "entry_carry_source": "reset path CLC; XCE with E=1 at reset (no carry-setting op before 80:819F)",
            "mdr_2137": mdr,
            "mdr_2137_source": "operand high byte of LDA $2137 at 80:81A3 (ROM); ADC $2137 operand equal",
            "oam_2138": 0,
            "cgram_213b_first": 0,
            "vram_2139": 0,
            "wram_2180": 0,
            "h_low_213c": DECLARED_TIMING["h_low_213c"],
            "v_low_213d": DECLARED_TIMING["v_low_213d"],
            "timing_source": "declared; oracle-measured at the boot latch (rng_log_check.py boot)",
        },
        "eor_constants": consts,
        "stores": stores,
        "store_order": ["word 0 after 2 EORs", "word 1 after 4", "word 2 after 6", "word 3 after 8"],
    }
    return res


def main(argv=None):
    ap = argparse.ArgumentParser(description="rng seed importer (refuses by name)")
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
            out = os.path.join(root, "07-rng", "rng_seed")
        out = os.path.abspath(os.path.expanduser(out))
        if inside_git_tree(out):
            raise Refusal("output %s lies inside a git work tree" % out)
        res = build(data, md5)
    except Refusal as exc:
        sys.stderr.write("REFUSED rng-seed: %s\n" % exc)
        return 2
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, "rng_seed.json")
    text = json.dumps(res, indent=1, sort_keys=True) + "\n"
    with open(path, "w") as f:
        f.write(text)
    sys.stdout.write("rng_seed %s\n" % path)
    sys.stdout.write("md5 %s\n" % hashlib.md5(text.encode()).hexdigest())
    sys.stdout.write("a_init %04X b_init %02X entry_carry %d mdr %02X\n" % (
        res["boot"]["a_init"], res["boot"]["b_init"], res["boot"]["entry_carry"], res["boot"]["mdr_2137"]))
    sys.stdout.write("eor_constants %s\n" % " ".join("%04X" % c for c in res["eor_constants"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
