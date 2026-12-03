"""port-100: the composer's mode-4 branch (demo.gdshader via composer.gd) against an independent numpy statement of the
law on SYNTHETIC stores (seeded random VRAM / CGRAM; no ROM, no recording): BG1 8bpp, BG2 2bpp, the mode-4 priorities,
the colour math (add, halve, sub screen = BG2, the fixed colour without halving where BG2 is transparent), brightness
and the mosaic (blocks anchored at the picture's top-left, per-BG enable). Also: the mode-1 path ignores the mosaic
register (mode 1 stays as landed). The Godot job is written to the test's tmp dir and run headless (xvfb, opengl3)."""
import json
import os
import shutil
import subprocess

import numpy as np
import pytest

HERE = os.path.dirname(os.path.abspath(__file__))
NATIVE = os.path.dirname(HERE)
GODOT = os.path.expanduser("~/.local/bin/godot")
W, H = 256, 224

JOB = r'''extends SceneTree
# test_mode4.py's job: per case apply the stores and registers through composer.gd, write the drawn RGB8 picture
var comp
func _init() -> void:
	call_deferred("_run")
func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var d: String = a[0]
	var cases = JSON.parse_string(FileAccess.get_file_as_string(d.path_join("cases.json")))
	comp = load("res://poweron/demo/composer.gd").new()
	comp.setup(root)
	var vram := FileAccess.get_file_as_bytes(d.path_join("vram.bin"))
	var cg := FileAccess.get_file_as_bytes(d.path_join("cg.bin"))
	var oam := FileAccess.get_file_as_bytes(d.path_join("oam.bin"))
	var cd := []
	for c in 256:
		cd.append(c)
	var first := true
	for i in cases.size():
		var regs: Dictionary = cases[i]
		var ofs := []
		for v in regs["ofs"]:
			ofs.append(int(v))
		regs["ofs"] = ofs
		for k in regs.keys():
			if k != "ofs":
				regs[k] = int(regs[k])
		comp.apply(i, regs, vram, [0] if first else [], cg, cd if first else [], oam if first else PackedByteArray())
		first = false
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var f := FileAccess.open(d.path_join("out%d.bin" % i), FileAccess.WRITE)
		f.store_buffer(comp.image())
		f.close()
	quit(0)
'''


def ref_mode4(V, C, r):
    """the law in numpy: V 32768 words, C 256 BGR555 words, r the registers; returns (224, 256, 3) 5-bit channels"""
    ys, xs = np.mgrid[0:H, 0:W]
    s = ((r["mosaic"] >> 4) & 15) + 1

    def coords(bit):
        if r["mosaic"] & bit:
            return xs - xs % s, ys - ys % s
        return xs, ys

    def layer(px, py, hofs, vofs, mapw, chrw, bpp):
        y = (py + vofs + 1) & 1023
        x = (px + hofs) & 1023
        ent = V[(mapw + ((y >> 3) & 31) * 32 + ((x >> 3) & 31)) & 32767]
        n = ent & 1023
        pal = (ent >> 10) & 7
        pri = (ent >> 13) & 1
        fx = np.where((ent >> 14) & 1, 7 - (x & 7), x & 7)
        fy = np.where((ent >> 15) & 1, 7 - (y & 7), y & 7)
        base = (chrw + n * 4 * bpp) & 32767
        bit = 7 - fx
        ci = np.zeros_like(n)
        for pp in range(bpp // 2):
            w = V[(base + pp * 8 + fy) & 32767]
            ci |= ((w >> bit) & 1) << (2 * pp)
            ci |= ((w >> (8 + bit)) & 1) << (2 * pp + 1)
        col = ci if bpp == 8 else pal * 4 + ci
        return col, pri, ci != 0

    o = r["ofs"]
    c1, p1, z1 = layer(*coords(1), o[0], o[1], r["map1"], r["chr1"], 8)
    c2, p2, z2 = layer(*coords(2), o[2], o[3], r["map2"], r["chr2"], 2)

    def scr(mask):
        best = np.zeros((H, W), int)
        col = np.zeros((H, W), int)
        src = np.full((H, W), 5)
        for bit, cc, pp, zz, hi, lo, sid in ((1, c1, p1, z1, 7, 3, 0), (2, c2, p2, z2, 5, 1, 1)):
            if mask & bit:
                v = np.where(zz, np.where(pp == 1, hi, lo), 0)
                take = v > best
                best = np.where(take, v, best)
                col = np.where(take, cc, col)
                src = np.where(take, sid, src)
        return col, src, best > 0

    def rgb(idx):
        w = C[idx & 255]
        return np.stack([w & 31, (w >> 5) & 31, (w >> 10) & 31], axis=-1).astype(int)

    mcol, msrc, mop = scr(r["tm"])
    mc = rgb(np.where(mop, mcol, 0))
    msrc = np.where(mop, msrc, 5)
    out = mc.copy()
    if r["cgadsub"] & 63:
        fixc = np.array([r["coldata"] & 31, (r["coldata"] >> 5) & 31, (r["coldata"] >> 10) & 31])
        sc = np.broadcast_to(fixc, (H, W, 3)).copy()
        sub_op = np.zeros((H, W), bool)
        if r["cgwsel"] & 2:
            scol, _ssrc, sop = scr(r["ts"])
            sc = np.where(sop[..., None], rgb(scol), sc)
            sub_op = sop
        en = (r["cgadsub"] >> msrc) & 1 == 1
        half = np.full((H, W), bool(r["cgadsub"] & 64))
        if r["cgwsel"] & 2:
            half &= sub_op
        res = mc - sc if r["cgadsub"] & 128 else mc + sc
        res = np.where(half[..., None], res >> 1, res)
        out = np.where(en[..., None], np.clip(res, 0, 31), mc)
    b = r["inidisp"] & 15
    if r["inidisp"] & 128:
        return np.zeros_like(out)
    if b < 15:
        out = (2 * out * b + 15) // 30
    return out


def regs(**kw):
    r = {"inidisp": 15, "tm": 0x03, "ts": 0x02, "cgwsel": 0x02, "cgadsub": 0x41, "coldata": 0, "obsel": 0x03,
         "bg3prio": 0, "ofs": [0, 0xFFFF, 0, 0xFFFF, 0, 0], "t16": 0, "map1": 0x0000, "map2": 0x0800, "map3": 0x0C00,
         "chr1": 0x2000, "chr2": 0x0000, "chr3": 0x0000, "bgmode": 4, "mosaic": 0}
    r.update(kw)
    return r


CASES = [
    ("plain", regs()),
    ("scrolled", regs(ofs=[37, 1000, 5, 77, 0, 0])),
    ("fade b3", regs(inidisp=3)),
    ("fade b10 fixed", regs(inidisp=10, coldata=(7 | (12 << 5) | (30 << 10)))),
    ("mosaic size6 both", regs(mosaic=0x53)),
    ("mosaic size3 bg1", regs(mosaic=0x21)),
    ("mosaic size16 bg2", regs(mosaic=0xF2)),
    ("subtract", regs(cgadsub=0x83)),
    ("forced blank", regs(inidisp=0x8F)),
]
MODE1 = [regs(bgmode=1, map2=0x0400, chr2=0x2000), regs(bgmode=1, map2=0x0400, chr2=0x2000, mosaic=0x53)]


@pytest.fixture(scope="module")
def drawn(tmp_path_factory):
    if not os.path.exists(GODOT) or not shutil.which("xvfb-run"):
        pytest.skip("godot / xvfb-run not available")
    d = str(tmp_path_factory.mktemp("mode4"))
    rng = np.random.default_rng(100)
    V = rng.integers(0, 0x10000, size=32768, dtype=np.uint32)
    C = rng.integers(0, 0x8000, size=256, dtype=np.uint32)
    V.astype("<u2").tofile(os.path.join(d, "vram.bin"))
    C.astype("<u2").tofile(os.path.join(d, "cg.bin"))
    oam = bytearray(544)
    for i in range(128):
        oam[4 * i + 1] = 0xF0          # every sprite below the picture
    open(os.path.join(d, "oam.bin"), "wb").write(bytes(oam))
    allc = [c for _, c in CASES] + MODE1
    json.dump(allc, open(os.path.join(d, "cases.json"), "w"))
    job = os.path.join(d, "job.gd")
    open(job, "w").write(JOB)
    p = subprocess.run(["xvfb-run", "-d", GODOT, "--path", NATIVE, "--rendering-driver", "opengl3", "--script", job,
                        "--", d], capture_output=True, text=True, timeout=300, stdin=subprocess.DEVNULL)
    assert p.returncode == 0, p.stdout[-2000:] + p.stderr[-2000:]
    assert "SCRIPT ERROR" not in p.stdout + p.stderr
    outs = []
    for i in range(len(allc)):
        a = np.frombuffer(open(os.path.join(d, "out%d.bin" % i), "rb").read(), dtype=np.uint8).reshape(H, W, 3)
        outs.append(a.astype(int) >> 3)
    return V.astype(int), C.astype(int), outs


@pytest.mark.parametrize("i", range(len(CASES)), ids=[n for n, _ in CASES])
def test_mode4_equals_the_law(drawn, i):
    V, C, outs = drawn
    want = ref_mode4(V, C, CASES[i][1])
    diff = int(np.count_nonzero((want != outs[i]).any(axis=-1)))
    assert diff == 0, "%s: %d of %d pixels differ" % (CASES[i][0], diff, W * H)


def test_controls_lose_pixels(drawn):
    """the law's controls on the same stores: a plane-pair swap of BG1 or a dropped brightness differ from the draw"""
    V, C, outs = drawn
    Vs = V.copy()
    r = CASES[0][1]
    want = ref_mode4(V, C, r)
    assert int(np.count_nonzero((ref_mode4(V, C, regs(inidisp=15)) != outs[2]).any(axis=-1))) > W * H // 2
    # plane pairs swapped in the BG1 character area (0x2000.. in 32-word tiles): words +0..7 <-> +8..15
    blk = Vs[0x2000:0x6000].reshape(-1, 32).copy()
    blk[:, 0:8], blk[:, 8:16] = blk[:, 8:16].copy(), blk[:, 0:8].copy()
    Vs[0x2000:0x6000] = blk.reshape(-1)
    swapped = ref_mode4(Vs, C, r)
    assert int(np.count_nonzero((swapped != outs[0]).any(axis=-1))) > W * H // 4
    assert int(np.count_nonzero((want != outs[0]).any(axis=-1))) == 0


def test_mode1_ignores_the_mosaic(drawn):
    _V, _C, outs = drawn
    a, b = outs[len(CASES)], outs[len(CASES) + 1]
    assert np.array_equal(a, b)
