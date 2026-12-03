#!/usr/bin/env python3
"""demo_provider.py — importer: the build-time inputs of the Godot demo picture provider (mission port-047).

native/poweron/demo/provider.gd (the provider law of native/checks/demo_picture_check.py build_stream, in GDScript)
reads, besides the frame-boundary records and the gated ROM, only what this importer writes into the gen root:

  <gen root>/42-demo/demo_provider/
    demo_provider.json   schema, the gated ROM's md5 (the Godot side refuses any other ROM file by that md5: the
                         rom-hash-gate), the zones imported, the 16x16 cache slots' VRAM words (80:9538), the 8x8
                         slot base, the OAM clear byte (the forced-blank clear's fixed DMA source, opcode-checked at
                         80:8EE3 / 80:8EE9), the record ids outside the image per atlas, file md5s
    atlas16.bin          the 16x16 sprite records by id (128 bytes each; demo_sprites.DemoGraphics.expand)
    atlas8.bin           the 8x8 sprite records by id (32 bytes each)
    zone_<z>.bin         per zone: import_zone's tile loader words as the provider replaces the zone's character
                         area at a load completion: runs of (u16 VRAM word address, u16 word count, 2n bytes), in
                         the order demo_picture_check.ZoneLib lists them

The ROM goes through the shared gate (tools/rom_gate.py of a soe-re pin export, revision G); demo_sprites' code pins
are checked. Refusals print "REFUSED ..." and exit 2.

usage: demo_provider.py [--rom ROM] [--re-pin PIN] [--out DIR] [--zones 0,97,...] [--ids16 A-B] [--ids8 A-B]
"""
import argparse
import hashlib
import json
import os
import struct
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import demo_sprites as DS          # noqa: E402

SCHEMA = "demo-provider/1"
# the attract demo's zone words (power-on/splash 0, intro/title 97, the demo's scenes); any zone the loader's
# directory holds may be added; the provider refuses a zone the gen root does not hold, by name
ZONES_DEFAULT = "0,97,49,24,10,25,26,16,84"
OAM_CLEAR_SRC = ((0x808EE3, 0xA9, 2), (0x808EE9, 0xA2, 1))


def oam_clear_byte(rom):
    ops = []
    for site, opcode, n in OAM_CLEAR_SRC:
        b = bytes(rom.b(site + i) for i in range(1 + n))
        if b[0] != opcode:
            raise DS.Refusal('OAM clear site %06X: opcode %02X, expected %02X' % (site, b[0], opcode))
        ops.append(int.from_bytes(b[1:], 'little'))
    return rom.b((ops[1] << 16) | ops[0])


def zone_runs(image, mods, z):
    """import_zone's tile loader words per zone, as demo_picture_check.ZoneLib.get's chr_runs"""
    import import_zone as IZ
    walk = IZ.block_walk(image, z)
    slots, anim = IZ.loader_list(image, walk, mods)
    law = IZ.tile_law(image)
    vram, calls = IZ.tile_vram(image, mods, slots + anim, law)
    runs = []
    for r in calls:
        for d in (r['dest'], r['dest'] | law['half']):
            runs.append((d, b''.join(int(vram[d + k]).to_bytes(2, 'little') for k in range(law['half_words']))))
    return runs


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--rom', default=DS.ROM_DEFAULT)
    ap.add_argument('--re-pin', default=DS.RE_PIN_DEFAULT)
    ap.add_argument('--out', default=None)
    ap.add_argument('--zones', default=ZONES_DEFAULT)
    ap.add_argument('--ids16', default='0-8191')
    ap.add_argument('--ids8', default='0-8191')
    args = ap.parse_args(argv)
    try:
        rom = os.path.expanduser(args.rom)
        re_pin = os.path.expanduser(args.re_pin)
        image = DS.gate_image(rom, re_pin)
        md5 = DS.md5_of(image)
        gfx = DS.DemoGraphics(image)
        import import_zone as IZ
        mods, _ = IZ.import_banked(re_pin)
        out = args.out or os.path.join(os.environ.get('PORT_GEN_ROOT') or
                                       os.path.join(DS.GEN_ROOT_DEFAULT, md5[:8]), '42-demo', 'demo_provider')
        os.makedirs(out, exist_ok=True)
        meta = {'schema': SCHEMA, 'rom_md5': md5, 'rom_size': len(image), 'atlas': {}, 'zones': {},
                'slot16_vram': gfx.slot16_vram, 'slot8_base': DS.SLOT8_BASE,
                'oam_clear_byte': oam_clear_byte(gfx.rom)}
        for kind, ids in ((16, DS.parse_range(args.ids16)), (8, DS.parse_range(args.ids8))):
            name = 'atlas%d.bin' % kind
            outside = []
            with open(os.path.join(out, name), 'wb') as f:
                for rid in ids:
                    try:
                        f.write(gfx.expand(kind, rid))
                    except DS.Refusal:
                        outside.append(rid)
                        f.write(bytes(128 if kind == 16 else 32))
            meta['atlas'][name] = {'first': ids[0], 'count': len(ids), 'bytes_each': 128 if kind == 16 else 32,
                                   'ids_outside_image': outside,
                                   'md5': DS.md5_of(open(os.path.join(out, name), 'rb').read())}
        for z in [int(v) for v in args.zones.split(',') if v.strip()]:
            try:
                runs = zone_runs(image, mods, z)
            except IZ.ImportRefusal as exc:
                raise DS.Refusal('zone %d: %s' % (z, exc))
            name = 'zone_%d.bin' % z
            with open(os.path.join(out, name), 'wb') as f:
                for a, data in runs:
                    f.write(struct.pack('<HH', a & 0xFFFF, len(data) // 2) + data)
            meta['zones'][str(z)] = {'file': name, 'runs': len(runs),
                                     'md5': DS.md5_of(open(os.path.join(out, name), 'rb').read())}
        with open(os.path.join(out, 'demo_provider.json'), 'w') as f:
            json.dump(meta, f, indent=1, sort_keys=True)
        print('demo_provider', out, 'zones', ','.join(sorted(meta['zones'], key=int)), 'rom_md5', md5)
    except DS.Refusal as exc:
        msg = str(exc) if str(exc).startswith('REFUSED') else 'REFUSED %s' % exc
        sys.stderr.write(msg + '\n')
        print(msg)
        return 2
    return 0


if __name__ == '__main__':
    sys.exit(main())
