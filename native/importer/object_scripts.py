#!/usr/bin/env python3
"""Import original object-slot scripts and resolve gate records from a gated ROM.

No resource is shipped: title_objects.build embeds this output in its private
resource. Frame payloads remain the landed importer's responsibility.
"""
import hashlib

GATE_TABLE = 0xC442D2
GATES = (388, 390)
WIDTHS = {**{i: 1 for i in range(0, 0x1F)}, 0x21: 1, 0x28: 3, 0x2D: 1,
          0x41: 1, 0x53: 1, 0x52: 1, 0x4B: 3}


PINS = [
    ('dispatch', 0x908000, 0x9080CE, '178a4d2f9398e3c38c3ea98666d005b6'),
    ('runner', 0x9080D2, 0x90811B, '5ac449b6891b58e4b3ecd0b2462ee36f'),
    ('pointer_writer', 0x90811B, 0x90819A, '0f244a5e3d02a87707e482fd763def8b'),
    ('entity_walk', 0x8FAFD0, 0x8FB01A, '6b2656c177c5640e67ac47a5adcd220c'),
    ('gate_ops', 0x8CE4B1, 0x8CE557, '1d6045aecb374cb0122089bc9a25879b'),
    ('restart_stop', 0x9083B1, 0x90841D, 'b41584abf2a69389ac685a2fecac05c1'),
    ('reset', 0x908458, 0x90848A, '13e392850f58e7c9ba5ccdd10e39623d'),
    ('loop_effect', 0x9086AE, 0x9086C8, '1c170b67d70e125b6dae497d83ea6e48'),
    ('restart_noops', 0x908782, 0x908791, 'eb5a169f85f2c4db92dbada42b96543d'),
    ('palette_op', 0x90885F, 0x908870, '3b076e1b1efec1c44cb366b950355aaf'),
    ('idle_script', 0xC80080, 0xC80085, '8bffc17c7e680797bc59bd033ac675f2'),
    ('flip_prologue', 0xCA5D9B, 0xCA5D9F, 'eb61071cafb5db51c4e281136b25f2b0'),
    ('gate_records', 0xC45D2E, 0xC45D36, '846c8d9606191fd11c4ecc4596ba0585'),
]


class Refusal(Exception):
    pass


def offset(ptr):
    return ptr & 0x3FFFFF


def word(data, ptr):
    a = offset(ptr)
    return int.from_bytes(data[a:a + 2], 'little')


def build(data):
    pins = {}
    for name, start, end, want in PINS:
        got = hashlib.md5(data[offset(start):offset(end)]).hexdigest()
        if got != want:
            raise Refusal('object-script code pin %s md5 %s expected %s' % (name, got, want))
        pins[name] = {'start': start, 'end': end, 'md5': got}
    gates, image, dispatch, roots = {}, {}, {}, []
    for gate in GATES:
        record = word(data, GATE_TABLE + gate)
        at = offset(0xC40000 | record)
        target = int.from_bytes(data[at:at + 3], 'little')
        if data[at + 3] & 0xC0:
            raise Refusal('gate %d requires indexed record selection' % gate)
        gates[str(gate)] = {'record': 0xC40000 | record, 'target': target}
        roots.append(target)
    # Common idle root used before a title gate opens an object's own chain.
    idle = 0xC80080
    roots.append(idle)
    for root in roots:
        ptr = root
        seen = set()
        for _ in range(512):
            if ptr in seen:
                break
            seen.add(ptr)
            a = offset(ptr)
            raw = data[a]
            op = raw & 0x7F
            if op not in WIDTHS:
                raise Refusal('object-script opcode %02X at %06X outside this rung' % (raw, ptr))
            n = WIDTHS[op]
            for i in range(n):
                image[str((ptr & 0xFF0000) | ((ptr + i) & 0xFFFF))] = data[a + i]
            dispatch[str(op)] = 0x900000 | word(data, 0x908000 + 2 * op)
            if op == 0x2D:
                break
            ptr = (ptr & 0xFF0000) | ((ptr + n) & 0xFFFF)
        else:
            raise Refusal('object-script traversal exhausted at %06X' % ptr)
    return {'schema': 'object-scripts/1', 'gates': gates, 'idle_target': idle, 'pins': pins,
            'bytes': image, 'dispatch': dispatch,
            'source_md5': hashlib.md5(bytes(image[k] for k in sorted(image, key=int))).hexdigest()}


# ===================================================================================================== demo scripts
# Mission port-031: the scripts the attract demo runs, imported by the comprehension-014 instruction law (the law
# module of the soe-re pin, unmodified) from the roots comprehension-016 booked (its frozen first-fetch and C4
# records; addresses only, targets resolved from this ROM) plus the title's gate records and the idle root.
DEMO_PINS = [
    ('h1F_random_wait', 0x908381, 0x9083B1, 'c759647522aa8449ebb06aa9f27e3168'),
    ('h2C_word_byte', 0x908434, 0x90844C, '4e3425edb7e6ff9ad441ba87fc65b263'),
    ('h4D4E4F_fields', 0x90848A, 0x9084C4, 'eb4b5214601beb0c41435b4d1e9139db'),
    ('h50_pair', 0x9085AD, 0x9085C6, '37a012e46febc547104d1a550b468ec8'),
    ('h42_step', 0x908671, 0x9086AE, '47b17e0030a9cd5e5a47554bf417a67c'),
    ('h4445_compare', 0x9086D9, 0x908703, '647b3b2b47be25e090614f415c13754f'),
    ('h47_spawn', 0x9087BF, 0x908815, '302b203913e7bba82ad6db02de837f59'),
    ('h48_reselect', 0x908815, 0x908832, '6dd9e20985b49b81bfed616e358ff2aa'),
    ('h4B_palette', 0x90885F, 0x908872, '7a9e8c900d20782182d7873920a643c6'),
    ('h3F402E2F_sound', 0x9088C1, 0x908989, '3e832e6b7077d31eed9a1f6377dc7992'),
]
# The sound-id table the 2E/2F handlers index ($8C:8700,x with x = operand * 2; word entries).
SOUND_TABLE = (0x8C8700, 0x200)
# 53's stay arm (9083D3 +$2A nonzero -> 9083FA: flags &= ~$40, RTS with the cursor untouched): the cursor falls
# through to the next instruction. The comprehension-014 walk stops at 53 (object-state); this walk follows the
# arm, named. Evidence: the handler bytes are inside the landed restart_stop pin.
FALL_THROUGH_53 = 0x9083FA


def law_module(re_pin):
    import importlib.util
    import os
    path = os.path.join(re_pin, 'tools', 'object_scripts.py')
    if not os.path.isfile(path):
        raise Refusal('soe-re tools/object_scripts.py not found at %s' % path)
    import sys as _sys
    _sys.path.insert(0, os.path.dirname(path))
    spec = importlib.util.spec_from_file_location('soere_object_scripts', path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def demo_walk(L, data, seeds, fall53):
    """The comprehension-014 walk (L.walk's rules, transcribed) with 53's stay arm followed when fall53."""
    todo = [(r['file'], r.get('restart'), r['source']) for r in seeds]
    visited, ins, stops = set(), {}, []
    while todo:
        pos, restart, source = todo.pop()
        key = (pos, restart, source)
        if key in visited:
            continue
        visited.add(key)
        if not L.FAMILY[0] <= pos < min(L.FAMILY[1], len(data)):
            stops.append('outside-family')
            continue
        op = data[pos] & 0x7F
        if op not in L.WIDTH:
            stops.append('uncertified-dispatch')
            continue
        width = L.WIDTH[op]
        if (pos & 0xFFFF) + width > 0x10000 or pos + width > len(data):
            stops.append('bank-boundary')
            continue
        end = pos + width
        ins.setdefault(pos, width)
        if op == 0x30:
            restart = end
        succ = []
        writes = {0x31: 1, 0x32: 2, 0x33: 3, 0x35: 1, 0x36: 2, 0x37: 2, 0x38: 3}
        if op == 0x34 or (op in writes and data[pos + 1] < 5 and data[pos + 1] + writes[op] > 0):
            stops.append('unmodelled-memory-write')
        elif op in (0x2D, 0x53):
            if restart is not None:
                succ.append(restart)
            if op == 0x53 and fall53:
                succ.append(end)
            elif op == 0x53 or restart is None:
                stops.append('object-state' if op == 0x53 else 'unknown-restart')
        elif op in L.BRANCH or op == 0x3B:
            operand = pos + (1 if op in (0x3B, 0x54) else 2)
            succ.append((pos & 0xFF0000) | word(data, 0xC00000 | operand))
            if op != 0x3B:
                succ.append(end)
        else:
            succ.append(end)
            if op in L.BYPASS:
                succ.append(pos + 1)
            if op in L.DYNAMIC:
                stops.append('dynamic-reselect-arm')
        todo.extend((p, restart, source) for p in succ)
    return ins, stops


C4_WINDOW = (0x040000, 0x050000)


def c4_record(data, q):
    """A $C4 pointer record (the shape 90:8124/90:8139 read): a script-family target word + bank, a flag byte of
    the family bits only ($80 direction family, $40 table family)."""
    if not C4_WINDOW[0] <= q <= C4_WINDOW[1] - 4:
        return None
    bank, flag = data[q + 2], data[q + 3]
    if (bank & 0xC0) != 0xC0 or flag & 0x3F:
        return None
    target = ((bank & 0x3F) << 16) | data[q] | (data[q + 1] << 8)
    return target if 0x080000 <= target < 0x0B0000 else None


def c4_runs(data, roots):
    """Every record of the $C4 table contiguous (4-byte lattice) with a witnessed record: the table the
    reselect indexes by direction and state (90:8124: +2 * +$22, or the 90:815B offsets) holds them side by side."""
    found = {}
    for p in sorted(roots):
        for step in (-4, 4):
            q = p
            while c4_record(data, q) is not None:
                found.setdefault(q, c4_record(data, q))
                q += step
    return found


def build_demo(data, re_pin):
    import collections
    base = build(data)                      # the title's pins, gates and idle root (refuses on any pin)
    pins = dict(base['pins'])
    for name, start, end, want in DEMO_PINS:
        got = hashlib.md5(data[offset(start):offset(end)]).hexdigest()
        if got != want:
            raise Refusal('object-script code pin %s md5 %s expected %s' % (name, got, want))
        pins[name] = {'start': start, 'end': end, 'md5': got}
    L = law_module(re_pin)
    seeds = L.entries(data)
    kinds = collections.Counter(r['source'].split(':')[0] for r in seeds)
    for gate, rec in sorted(base['gates'].items()):
        seeds.append({'file': offset(rec['target']), 'restart': offset(rec['target']), 'source': 'gate:%s' % gate})
    seeds.append({'file': offset(base['idle_target']), 'restart': offset(base['idle_target']), 'source': 'idle'})
    kinds['gate'] = len(base['gates'])
    kinds['idle'] = 1
    n_banked = len(seeds) - len(base['gates']) - 1
    witnessed = {r['root_file'] for r in seeds if 'root_file' in r}
    runs = c4_runs(data, witnessed)
    for q, target in sorted(runs.items()):
        if q not in witnessed:
            seeds.append({'file': target, 'restart': target, 'source': 'C4-run', 'root_file': q})
            kinds['C4-run'] += 1
    plain, _ = demo_walk(L, data, seeds[:n_banked], False)
    banked = L.walk(data, seeds[:n_banked])
    if set(plain) != set(banked.instructions) or any(plain[p] != banked.instructions[p]['length'] for p in plain):
        raise Refusal('demo walk transcription differs from the comprehension-014 walk')
    ins, stops = demo_walk(L, data, seeds, True)
    image = {}
    for pos, width in ins.items():
        for i in range(width):
            image[str(0xC00000 | (pos + i))] = data[pos + i]
    dispatch = {str(op): 0x900000 | word(data, 0x908000 + 2 * op) for op in range(L.SLOTS)}
    table = data[offset(SOUND_TABLE[0]):offset(SOUND_TABLE[0]) + SOUND_TABLE[1]]
    return {'schema': 'object-scripts-demo/1', 'pins': pins, 'gates': base['gates'], 'idle_target': base['idle_target'],
            'bytes': image, 'starts': sorted(0xC00000 | p for p in ins), 'dispatch': dispatch,
            'tables': {'sound_8C8700': table.hex()},
            'walk': {'seeds': len(seeds), 'seed_kinds': dict(sorted(kinds.items())), 'instructions': len(ins),
                     'bytes': len(image), 'banked_instructions': len(banked.instructions),
                     'added_over_banked': len(set(ins) - set(banked.instructions)),
                     'c4_witnessed_records': len(witnessed), 'c4_run_records': len(runs),
                     'stops': dict(sorted(collections.Counter(stops).items()))},
            'source_md5': hashlib.md5(bytes(image[k] for k in sorted(image, key=int))).hexdigest()}


def main(argv=None):
    import argparse
    import json
    import os
    import sys as _sys
    _sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import title_text as TT
    ap = argparse.ArgumentParser(description='demo object scripts importer (refuses by name)')
    ap.add_argument('--rom', default=TT.ROM_DEFAULT)
    ap.add_argument('--re-pin', default=TT.RE_PIN_DEFAULT)
    ap.add_argument('--out', required=True)
    args = ap.parse_args(argv)
    try:
        rom_gate = TT.import_gate(args.re_pin)
        try:
            data, rev, md5 = rom_gate.gate_file(args.rom, 'G')
        except rom_gate.RomGateRefusal as exc:
            _sys.stderr.write('REFUSED rom-hash-gate: %s\n' % exc)
            return 2
        out = os.path.abspath(os.path.expanduser(args.out))
        if TT.inside_git_tree(out):
            raise Refusal('output %s lies inside a git work tree' % out)
        res = build_demo(data, args.re_pin)
    except (Refusal, TT.Refusal) as exc:
        _sys.stderr.write('REFUSED object-scripts-demo: %s\n' % exc)
        return 2
    res['rom_md5'] = md5
    os.makedirs(out, exist_ok=True)
    path = os.path.join(out, 'object_scripts_demo.json')
    text = json.dumps(res, sort_keys=True) + '\n'
    with open(path, 'w') as f:
        f.write(text)
    print('object_scripts_demo', path)
    print('md5', hashlib.md5(text.encode()).hexdigest())
    print('walk', json.dumps(res['walk'], sort_keys=True))
    print('source_md5', res['source_md5'])
    for k, v in sorted(res['pins'].items()):
        print('pin %s %06X %06X md5 %s' % (k, v['start'], v['end'], v['md5']))
    return 0


if __name__ == '__main__':
    import sys as _sys
    _sys.exit(main())
