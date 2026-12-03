#!/usr/bin/env python3
"""Import screen-system initialization and the director's continuation resources.

Only the shared owner-ROM gate may open the cartridge. Outputs are private generated resources,
never source-tree files. No frame number or measured phase is an input or output of this importer.
--program extends the existing title-program importer without changing that tool's public contract.
"""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import title_program as TP

SITES = [
    ('screen_initialization', 0x908E95, 0x908F38, 'd4d22d95eba3ba87036432d841e083e9'),
    ('camera_update_publish', 0x909E98, 0x90A006, '444db36678c2485a3276cd7308a08e67'),
    ('brightness_step', 0x8EE5AE, 0x8EE5F3, 'deec683cd2adad607f67f3d5eceb8533'),
    ('fade_handlers', 0x8CDFF9, 0x8CE02A, '0de8927c1b95b345092cfaac9d5dfb3f'),
]


def word(data, addr):
    return int.from_bytes(data[addr & 0x3FFFFF:(addr & 0x3FFFFF) + 2], 'little')


def build(data, md5):
    for name, lo, hi, expected in SITES:
        got = hashlib.md5(data[lo & 0x3FFFFF:hi & 0x3FFFFF]).hexdigest()
        if got != expected:
            raise TP.Refusal('site %s %06X differs from expected bytes (md5)' % (name, lo))
    table = (0xA0FDE5 & 0x3FFFFF) + TP.TITLE_SCENE * 4
    header = int.from_bytes(data[table:table + 3], 'little') & 0x3FFFFF
    return {'schema': 'intro-screen/1', 'rom_md5': md5,
            'defaults': {'speed': word(data, 0x908EE1), 'target': word(data, 0x908F1A),
                         'world_width': data[header + 2], 'world_height': data[header + 3],
                         'deadzone': [word(data, a) for a in (0x908EC5, 0x908ECC, 0x908ED3, 0x908EDA)]},
            'sites_checked': [name for name, *_ in SITES]}


def program(data, md5):
    # The directory's post-scene entry, and the title exit's synchronous child.
    TP.SPANS = [('root_thread', 0x93E1D0, 0x93E200), ('call_child', 0x93A3E0, 0x93A400),
                ('title_threads', 0x93E410, 0x93E850), ('demo_handoff', 0x93D350, 0x93D400)]
    TP.USED_OPS = sorted(set(TP.USED_OPS) | {0x27, 0x59, 0xA9, 0x22})
    res = TP.build(data, md5, TP.TITLE_SCENE)
    post_scene = word(data, 0x938002)
    entries = {}
    for scene in {TP.TITLE_SCENE, post_scene}:
        site = 0x93801B + 5 * scene
        off = site & 0x3FFFFF
        entries[str(scene)] = {'word': word(data, site), 'byte': data[off + 2]}
        tab = (0xA0FDE5 & 0x3FFFFF) + scene * 4
        header = int.from_bytes(data[tab:tab + 3], 'little') & 0x3FFFFF
        entries[str(scene)]['world_width'] = data[header + 2] * 16
        entries[str(scene)]['world_height'] = data[header + 3] * 16
    res['post_scene'] = post_scene
    res['scene_entries'] = entries
    return res


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--rom', default=TP.ROM_DEFAULT)
    ap.add_argument('--re-pin', default=TP.RE_PIN_DEFAULT)
    ap.add_argument('--out', required=True)
    ap.add_argument('--program', action='store_true')
    a = ap.parse_args(argv)
    try:
        gate = TP.import_gate(a.re_pin)
        try:
            data, _, md5 = gate.gate_file(a.rom, TP.EXPECT_REVISION)
        except gate.RomGateRefusal as exc:
            raise TP.Refusal('rom-hash-gate: %s' % exc)
        out = os.path.abspath(os.path.expanduser(a.out))
        if TP.inside_git_tree(out):
            raise TP.Refusal('output %s lies inside a git work tree' % out)
        resource = program(data, md5) if a.program else build(data, md5)
        os.makedirs(out, exist_ok=True)
        path = os.path.join(out, 'title_vm_program.json' if a.program else 'intro_screen.json')
        with open(path, 'w') as f:
            json.dump(resource, f, sort_keys=True, indent=1)
        print('intro_screen rom_md5=%s program=%s out=%s' % (md5, a.program, path))
        return 0
    except TP.Refusal as exc:
        print('REFUSED %s' % exc, file=sys.stderr)
        return 2


if __name__ == '__main__':
    sys.exit(main())
