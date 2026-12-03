"""tests for demo_sprites.py (port-042): the record expansion (compressed and raw), the slot maps, the glyph
composition and the window fill on synthetic images, and the code pins over the gated image (skipped when the
owner ROM is absent)."""
import os
import sys

import pytest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import demo_sprites as DS  # noqa: E402

SIZE = 0x400000


def blank():
    return bytearray(SIZE)


def put(img, bus, data):
    off = bus & 0x3FFFFF
    img[off:off + len(data)] = bytes(data)


def w(v):
    return [v & 0xFF, v >> 8]


def synth_gfx(img):
    return DS.DemoGraphics(bytes(img), pins=[])


def test_compressed_16x16_record_groups_and_raw_half():
    img = blank()
    put(img, 0xEE0003, [0x00, 0x10, 0x80])            # id 1 -> pointer $1000, bank $80+$5A = $DA (compressed)
    base = 0xDA1000
    put(img, base + 0x00, [0x6C])                      # half 0 header: both / both-zero / first / second
    put(img, base + 0x01, w(0x1111) + w(0x2222) + w(0x3333) + w(0x4444))
    put(img, base + 0x09, [0x00, 0x00])                # half 1 header word zero: 8 raw words from Y+2
    put(img, base + 0x0A, w(0x5500) + [k for j in range(1, 8) for k in w(0x5500 + j)])
    put(img, base + 0x1A, [0xFF] * 6)                  # halves 2..7: every group both zero
    out = synth_gfx(img).expand(16, 1)
    words = [out[i] | out[i + 1] << 8 for i in range(0, 128, 2)]
    assert words[:8] == [0x1111, 0x2222, 0, 0, 0x3333, 0, 0, 0x4444]
    assert words[8:16] == [0x5500 + j for j in range(8)]
    assert words[16:] == [0] * 48


def test_raw_16x16_and_8x8_records():
    img = blank()
    put(img, 0xEE0006, [0x00, 0x20, 0x00])             # id 2 -> raw, bank $00+$DA
    put(img, 0xDA2000, list(range(128)))
    put(img, 0xD90003, [0x00, 0x30, 0x80])             # 8x8 id 1 -> compressed, bank $80+$52 = $D2
    put(img, 0xD23000, [0x00, 0x00] + [7] * 15 + [0xFF])
    g = synth_gfx(img)
    assert g.expand(16, 2) == bytes(range(128))
    out8 = g.expand(8, 1)
    assert out8[:16] == bytes([0] + [7] * 15)
    assert out8[16:] == bytes(16)


def test_tile16_loads_split_at_the_row_below():
    img = blank()
    put(img, 0xEE0006, [0x00, 0x20, 0x00])
    put(img, 0xDA2000, list(range(128)))
    loads = synth_gfx(img).tile16_loads(0x6C40, 2)
    assert [(a, len(d)) for a, d in loads] == [(0x6C40, 64), (0x6D40, 64)]
    assert loads[1][1] == bytes(range(64, 128))


def test_slot_maps():
    img = blank()
    put(img, 0x809538, [k for i in range(0x60) for k in w(0x6000 + 0x20 * i)])
    g = synth_gfx(img)
    assert g.slot16(0x6000 + 0x20 * 5) == 5
    with pytest.raises(DS.Refusal):
        g.slot16(0x1234)
    assert DS.DemoGraphics.slot8(0x6000 + 16 * 9) == 9
    with pytest.raises(DS.Refusal):
        DS.DemoGraphics.slot8(0x6008)


def rec(**kw):
    r = bytearray(DS_REC)
    for k, v in kw.items():
        off = int(k[1:], 16)
        r[off:off + 2] = bytes(w(v))
    return bytes(r)


DS_REC = 0x30


def test_glyph_draw_shift_shadow_and_columns():
    img = blank()
    put(img, 0xC40101, [6])                            # width of code $21 (table base $100)
    put(img, 0xC40202, [0xFF, 0x81])                   # its two rows (glyph size 2, font base $200)
    g = synth_gfx(img)
    gb = DS.GlyphBuffer(g)
    r = rec(r12=0, r18=0x100, r1A=0, r1E=1, r20=8)
    width = gb.glyph(0x21, r, pen_x=3, pen_row=0, wtab=0x100, rows=2, gsize=2, font=0x200)
    assert width == 6
    got = {a: gb.buf[a] for a in range(0x100, 0x118) if gb.written[a]}
    assert got == {0x100: 0x1F, 0x101: 0x00, 0x102: 0x10, 0x103: 0x0F, 0x104: 0x00, 0x105: 0x08,
                   0x110: 0xE0, 0x111: 0x00, 0x112: 0x20, 0x113: 0xD0, 0x114: 0x00, 0x115: 0x10}


def test_glyph_wide_draws_a_second_column_and_colour_flags():
    img = blank()
    put(img, 0xC40101, [12])
    put(img, 0xC40202, [0x80, 0x01])                   # column 0 row, column 1 row (glyph size 2, rows 1)
    g = synth_gfx(img)
    gb = DS.GlyphBuffer(g)
    r = rec(r12=0x09, r18=0x000, r1A=0, r1E=1, r20=8)  # no shadow, main colour 3
    gb.glyph(0x21, r, pen_x=0, pen_row=0, wtab=0x100, rows=1, gsize=2, font=0x200)
    assert (gb.buf[0x00], gb.buf[0x01]) == (0x80, 0x80)
    assert (gb.buf[0x10], gb.buf[0x11]) == (0x01, 0x01)
    assert not gb.written[0x02]


def test_window_fill_copies_the_pattern():
    img = blank()
    put(img, 0xC41F64, list(range(16)))
    gb = DS.GlyphBuffer(synth_gfx(img))
    n = gb.fill(rec(r18=0xA000, r1C=3, r1E=2, r26=0x1F64))
    assert n == 6
    assert gb.read(0xA000, 96) == bytes(range(16)) * 6
    assert gb.read(0xA000, 97) is None


ROM = os.path.expanduser(DS.ROM_DEFAULT)
PIN = DS.RE_PIN_DEFAULT


@pytest.mark.skipif(not os.path.exists(ROM), reason='owner ROM absent')
def test_pins_hold_on_the_gated_image_and_refuse_a_flip():
    image = DS.gate_image(ROM, PIN)
    g = DS.DemoGraphics(image)
    assert len(g.slot16_vram) == 0x60 and len(set(g.slot16_vram)) == 0x60
    flipped = bytearray(image)
    flipped[0x0CA960 + 5] ^= 0xFF                      # inside the glyph draw's pinned range
    with pytest.raises(DS.Refusal, match='code pin glyph_draw'):
        DS.DemoGraphics(bytes(flipped))
