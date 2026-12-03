"""tests for demo_provider.py (port-047): the OAM clear operands on a synthetic image, and over the gated owner ROM
(skipped when it is absent) the gen root's files against their manifest and the zone words against
demo_picture_check.ZoneLib."""
import hashlib
import json
import os
import struct
import sys

import pytest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import demo_provider as DP  # noqa: E402
import demo_sprites as DS  # noqa: E402

ROM = os.path.expanduser(DS.ROM_DEFAULT)
PIN = os.path.expanduser(DS.RE_PIN_DEFAULT)
HAVE_ROM = os.path.exists(ROM) and os.path.exists(os.path.join(PIN, 'tools', 'rom_gate.py'))


def test_oam_clear_byte_reads_checked_operands():
    img = bytearray(0x10000)
    with pytest.raises(DS.Refusal, match='OAM clear site'):
        DP.oam_clear_byte(DS.Rom(bytes(img)))
    img[0x8EE3:0x8EE6] = bytes([0xA9, 0x34, 0x12])
    img[0x8EE9:0x8EEB] = bytes([0xA2, 0x80])
    img[0x1234] = 0xE0
    assert DP.oam_clear_byte(DS.Rom(bytes(img))) == 0xE0


@pytest.mark.skipif(not HAVE_ROM, reason='owner ROM or soe-re pin absent')
def test_gen_root_matches_its_manifest_and_the_check_zone_words(tmp_path):
    out = tmp_path / 'demo_provider'
    assert DP.main(['--rom', ROM, '--re-pin', PIN, '--out', str(out), '--zones', '49,97']) == 0
    meta = json.load(open(out / 'demo_provider.json'))
    assert meta['schema'] == DP.SCHEMA and meta['rom_md5'] == hashlib.md5(open(ROM, 'rb').read()).hexdigest()
    for name, a in meta['atlas'].items():
        assert hashlib.md5((out / name).read_bytes()).hexdigest() == a['md5']
        assert os.path.getsize(out / name) == a['count'] * a['bytes_each']
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), 'checks'))
    import demo_picture_check as D
    import import_zone as IZ
    mods, _ = IZ.import_banked(PIN)
    image = mods['rom_gate'].gate_file(ROM)[0]
    assert meta['oam_clear_byte'] == D.oam_clear_byte(image)
    zl = D.ZoneLib(image, mods)
    for z in (49, 97):
        raw = (out / ('zone_%d.bin' % z)).read_bytes()
        runs, o = [], 0
        while o < len(raw):
            a, n = struct.unpack_from('<HH', raw, o)
            runs.append((a, raw[o + 4:o + 4 + 2 * n]))
            o += 4 + 2 * n
        assert runs == zl.get(z)['chr_runs']
    assert DP.main(['--rom', ROM, '--re-pin', PIN, '--out', str(tmp_path / 'x'), '--zones', '4000']) == 2
