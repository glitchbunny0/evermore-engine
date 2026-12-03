#!/usr/bin/env python3
"""scene_import.py — the scene change's ROM inputs as a private gen resource (port-035).

The scene change (event-VM opcode 22, native/engine/scene/scene_change.gd) reads ROM data while it switches zones:
the zone directory and the zone block, the thread directory, the engine's constant tables. This importer reads them
behind the shared ROM gate and writes them to a generated directory (never into the repository):

  scene_rom.bin    the ROM banks the transcribed code reads (BANKS), 64 KiB each, in BANKS order
  zones/<z>.grid.bin   per zone: the decoded grid ($7F:0000..$0FAA) and the record table rows
  zones/<z>.table.bin  ($7F:$0FAA..), in the original layout (port-027's importer decode:
                       import_zone.block_walk + import_zone.decode_world, called, not re-derived)
  zones/<z>.alpha.bin  the format-3 outputs of the zone block's ALPHA (tile list) and GAMMA (record payload)
  zones/<z>.gamma.bin  streams (the banked fmt3.decode_stream port-027's importer uses)
  scene_import.json  manifest: banks, zones, md5s, the importer's own md5, the ROM md5

usage: scene_import.py --out DIR [--rom ROM] [--re-pin PIN] [--program demo_vm_scripts.json] [--zones 24,10,...]
The zones default to the scenes the program resource lists (its opcode-22 operands, port-032's importer).
A refused ROM prints "rom-hash-gate: ..." and exits 2.
"""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
NATIVE = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(NATIVE, "importer"))
import import_zone as IZ  # noqa: E402  port-027's zone importer (block walk, grid + table decode)

ROM_DEFAULT = os.path.expanduser("~/roms/soe/soe-G.sfc")
RE_PIN_DEFAULT = os.path.expanduser(os.environ.get("SOERE_PATH", "~/repos/soe-re"))
# the banks the transcribed scene change reads (code-side tables, the zone directory and zone blocks, the thread
# directory, the object definitions): HiROM file banks, 64 KiB each
BANKS = [0x80, 0x8C, 0x8E, 0x8F, 0x90, 0x91, 0x93, 0x9A, 0x9C, 0x9D, 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5, 0xA6,
         0xA7, 0xA8, 0xA9, 0xAA, 0xAB, 0xAC, 0xAD, 0xAE, 0xAF, 0xC4, 0xC8]


def md5b(b):
    return hashlib.md5(b).hexdigest()


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--rom", default=ROM_DEFAULT)
    ap.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    ap.add_argument("--program", default=None)
    ap.add_argument("--zones", default=None)
    args = ap.parse_args(argv)
    try:
        mods, paths = IZ.import_banked(args.re_pin)
    except IZ.ImportRefusal as e:
        sys.stderr.write("REFUSED: %s\n" % e)
        return 2
    RG = mods["rom_gate"]
    try:
        rom, rev, rom_md5 = RG.gate_file(os.path.expanduser(args.rom))[:3]
    except RG.RomGateRefusal as e:
        sys.stderr.write("%s: %s\n" % (RG.REFUSAL_PREFIX, e))
        return 2
    if args.zones:
        zones = [int(z) for z in args.zones.split(",")]
    elif args.program:
        with open(args.program) as f:
            zones = list(json.load(f).get("scenes", []))
    else:
        sys.stderr.write("REFUSED: --zones or --program required\n")
        return 2
    out = os.path.abspath(args.out)
    os.makedirs(os.path.join(out, "zones"), exist_ok=True)
    # the tile loader 8C:CC4F reads each tile stream through the pointer table $EF:0000 (3 bytes per tile): the banks
    # of the tiles the zones' two loader lists name (port-027's import_zone.loader_list) join the resource
    banks = set(BANKS) | {0xEF}
    for z in sorted(set(zones)):
        try:
            slots, anim = IZ.loader_list(rom, IZ.block_walk(rom, z), mods)
        except IZ.ImportRefusal as e:
            sys.stderr.write("%s: zone %d: %s\n" % (RG.REFUSAL_PREFIX, z, e))
            return 2
        for t in list(slots) + list(anim):
            o = IZ.fo(0xEF0000 + 3 * t)
            banks.add(0xC0 | (rom[o + 2] & 0x3F))
    banks = sorted(set(0xC0 | (b & 0x3F) for b in banks))
    blob = bytearray()
    for b in banks:
        o = (b & 0x3F) << 16
        blob += rom[o:o + 0x10000]
    with open(os.path.join(out, "scene_rom.bin"), "wb") as f:
        f.write(blob)
    zrows = {}
    for z in sorted(set(zones)):
        try:
            walk = IZ.block_walk(rom, z)
            grid, tb, _world = IZ.decode_world(rom, mods, walk)
        except IZ.ImportRefusal as e:
            sys.stderr.write("%s: zone %d: %s\n" % (RG.REFUSAL_PREFIX, z, e))
            return 2
        c = walk["cells"]
        block = walk["block"]
        alpha_at = IZ.fo((block & 0xFF0000) | ((block + c["0FA2"]) & 0xFFFF))
        gamma_at = IZ.fo((block & 0xFF0000) | ((block + c["0FA8"]) & 0xFFFF))
        if rom[alpha_at] != 3 or rom[gamma_at] != 3:
            sys.stderr.write("%s: zone %d: ALPHA/GAMMA stream header is not format 3\n" % (RG.REFUSAL_PREFIX, z))
            return 2
        alpha = bytes(mods["fmt3"].decode_stream(rom[alpha_at:]).out)
        gamma = bytes(mods["fmt3"].decode_stream(rom[gamma_at:]).out)
        parts = {"grid": bytes(grid), "table": bytes(tb), "alpha": alpha, "gamma": gamma}
        row = {"base_0FAA": c["0FAA"]}
        for k, b in parts.items():
            with open(os.path.join(out, "zones", "%d.%s.bin" % (z, k)), "wb") as f:
                f.write(b)
            row[k] = {"bytes": len(b), "md5": md5b(b)}
        zrows[str(z)] = row
    man = {"schema": "scene-rom/1", "rom": {"md5": rom_md5, "revision": rev}, "banks": ["%02X" % b for b in banks],
           "scene_rom_md5": md5b(bytes(blob)), "zones": zrows,
           "importer_md5": hashlib.md5(open(os.path.abspath(__file__), "rb").read()).hexdigest()}
    with open(os.path.join(out, "scene_import.json"), "w") as f:
        json.dump(man, f, indent=1, sort_keys=True)
    print("IMPORT OK: %s banks=%d zones=%s" % (out, len(banks), ",".join(str(z) for z in sorted(zrows, key=int))))
    return 0


if __name__ == "__main__":
    sys.exit(main())
