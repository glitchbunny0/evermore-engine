"""Mode-seven affine sampling on synthetic interleaved stores; no cartridge data."""
import json
import os
import subprocess

import numpy as np
import pytest

from test_mode4 import JOB, GODOT, NATIVE


def reference(vram, colours, regs):
    """Vector statement of the affine dot products and PPU truncation law."""
    y, x = np.mgrid[:224, :256]
    signed = lambda v, bits: (v & ((1 << bits) - 1)) - ((1 << bits) if v & (1 << (bits - 1)) else 0)
    a, b, c, d = (signed(regs['m7' + k], 16) for k in 'abcd')
    cx, cy, h, v = (signed(regs['m7' + k], 13) for k in ('x', 'y', 'hofs', 'vofs'))
    clip = lambda n: n | ~1023 if n & 8192 else n & 1023
    dx, dy = clip(h - cx), clip(v - cy)
    sx = 255 - x if regs['m7sel'] & 1 else x
    sy = 254 - y if regs['m7sel'] & 2 else y + 1
    u = (((a * dx) & ~63) + ((b * dy) & ~63) + ((b * sy) & ~63) + cx * 256 + a * sx) >> 8
    w = (((c * dx) & ~63) + ((d * dy) & ~63) + ((d * sy) & ~63) + cy * 256 + c * sx) >> 8
    outside = (u < 0) | (w < 0) | (u > 1023) | (w > 1023)
    tile = vram[((w & 1023) // 8) * 128 + ((u & 1023) // 8)] & 255
    over = regs['m7sel'] >> 6
    if over == 3:
        tile = np.where(outside, 0, tile)
    index = vram[tile * 64 + (w & 7) * 8 + (u & 7)] >> 8
    if over == 2:
        index = np.where(outside, 0, index)
    if not regs['tm'] & 1:
        index = np.zeros_like(index)
    rgb = lambda idx: np.stack([colours[idx] & 31, (colours[idx] >> 5) & 31, (colours[idx] >> 10) & 31], -1)
    main = rgb(index).astype(np.int64)
    source = np.where(index != 0, 0, 5)
    mask = ((regs['cgadsub'] >> source) & 1).astype(bool)
    fixed = np.array([(regs['coldata'] >> (5 * i)) & 31 for i in range(3)])
    sub_opaque = (index != 0) & bool(regs['ts'] & 1)
    sub = np.where(sub_opaque[..., None], main, fixed) if regs['cgwsel'] & 2 else fixed
    result = main - sub if regs['cgadsub'] & 128 else main + sub
    if regs['cgadsub'] & 64:
        half = sub_opaque if regs['cgwsel'] & 2 else np.ones_like(index, bool)
        result = np.where(half[..., None], result >> 1, result)
    result = np.clip(np.where(mask[..., None], result, main), 0, 31)
    result = (2 * result * (regs['inidisp'] & 15) + 15) // 30 if regs['inidisp'] & 15 != 15 else result
    if regs['inidisp'] & 128:
        result[:] = 0
    return ((result << 3) | (result >> 2)).astype(np.uint8)


def test_affine_composer(tmp_path):
    rng = np.random.default_rng(112)
    vram = rng.integers(0, 65536, 32768, dtype=np.uint16)
    colours = rng.integers(0, 32768, 256, dtype=np.uint16)
    oam = np.zeros(544, np.uint8)
    oam[1:512:4] = 240
    (tmp_path / 'vram.bin').write_bytes(vram.astype('<u2').tobytes())
    (tmp_path / 'cg.bin').write_bytes(colours.astype('<u2').tobytes())
    (tmp_path / 'oam.bin').write_bytes(oam.tobytes())
    base = dict(inidisp=15, tm=1, ts=1, cgwsel=0, cgadsub=0, coldata=12345, obsel=3, bg3prio=0,
                ofs=[0] * 6, bgmode=7, mosaic=0, m7sel=0, m7a=256, m7b=0, m7c=0, m7d=256,
                m7x=128, m7y=112, m7hofs=256, m7vofs=256)
    cases = []
    for over in range(4):
        for flips in range(4):
            for matrix in [(256, 0, 0, 256), (0, -256, 256, 0), (511, -123, 77, 160), (-311, 375, -61, -502)]:
                r = dict(base, m7sel=(over << 6) | flips)
                r.update(zip(('m7a', 'm7b', 'm7c', 'm7d'), matrix))
                r['m7hofs'], r['m7vofs'] = -400, 1200
                cases.append(r)
    for math in [1, 33, 65, 97, 129, 193]:
        for sub in [0, 2]:
            cases.append(dict(base, cgadsub=math, cgwsel=sub, inidisp=9))
    cases.append(dict(base, inidisp=128))
    (tmp_path / 'cases.json').write_text(json.dumps(cases))
    job = tmp_path / 'job.gd'
    job.write_text(JOB)
    p = subprocess.run(['xvfb-run', '-d', GODOT, '--path', NATIVE, '--rendering-driver', 'opengl3',
                        '--script', str(job), '--', str(tmp_path)], capture_output=True, text=True,
                       timeout=180, env=dict(os.environ, GODOT_SILENCE_ROOT_WARNING='1'))
    assert p.returncode == 0, p.stdout + p.stderr
    assert 'ERROR' not in p.stdout + p.stderr, p.stdout + p.stderr
    for i, r in enumerate(cases):
        actual = np.frombuffer((tmp_path / f'out{i}.bin').read_bytes(), np.uint8).reshape(224, 256, 3)
        expected = reference(vram.astype(np.int64), colours.astype(np.int64), r)
        assert np.array_equal(actual, expected), (i, r, np.count_nonzero(actual != expected))
