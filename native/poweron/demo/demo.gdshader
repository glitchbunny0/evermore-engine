shader_type canvas_item;
render_mode unshaded;

// The attract demo's picture composer (port-042): a mode-1 PPU over a VRAM-shaped store.
// A copy-and-extend of the title's composer idea (poweron/intro/intro.gdshader is not edited):
// where the intro shader samples a pre-cut atlas, this one reads tiles and map words straight
// out of a 32768-word store the job fills from the provider's store stream, so one shader draws
// every demo frame class (zone scenes, the BG3 cards, the fades and the black runs).
//
// Stores (textures, one texel per unit, 8-bit channels):
//   vram   256x128 RG8   word i at (i % 256, i / 256): R = low byte, G = high byte
//   cgram  256x1   RGB8  colour i: R/G/B = the 5-bit channels (0..31)
//   oam    128x2   RGBA8 row 0: x low, y, tile low, attribute byte; row 1: R = x bit 8, G = size bit
// The law (receipts port-042 scripts/ppu_model.py, settled on the oracle's frames):
//   BG1/BG2: 4bpp, BG3: 2bpp, map size 32x32; the tile size per layer (tile16 bit n-1 = BGn 16x16, BGMODE bits
//   4..6), the map and character word addresses (map1..map3, chr1..chr3: BGnSC, BG12NBA/BG34NBA) are the
//   provider's register file (port-092: the splash's layout draws here too; the defaults are the attract demo's:
//   BG1/BG2 16x16, BG3 8x8); BGn picture row r samples
//   v = vofs + r + 1 (the frame image starts one scanline after the first rendered line),
//   h = hofs + x, both wrapping at 1024 (the 32x32 map then wraps at 512 / 256).
//   OBJ: OBSEL size/name/base, 9-bit x, row r draws sprite rows (r - y) & 255; per line the
//   first 32 in-range sprites in OAM order, the lowest index wins among them.
//   Priority values (higher wins, strictly; mode 1 with the BG3 priority bit):
//   BG1 8/11, BG2 7/10, BG3 3/13 (6 when bg3prio is clear), OBJ 4/6/9/12.
//   Colour math: CGADSUB bits 0..5 enable by main-screen source (BG1..BG4, OBJ palettes 4..7 only,
//   backdrop); CGWSEL bit 1 selects the sub screen (TS, its backdrop = COLDATA) over COLDATA;
//   bit 7 subtracts; bit 6 halves unless the sub screen pixel is its backdrop; channels clamp.
//   Brightness: force blank = black; b < 15 maps c -> (2*c*b + 15) / 30.

uniform sampler2D vram : filter_nearest, repeat_disable;
uniform sampler2D cgram : filter_nearest, repeat_disable;
uniform sampler2D oam : filter_nearest, repeat_disable;
uniform int inidisp = 128;
uniform int tm = 0;
uniform int ts = 0;
uniform int cgwsel = 0;
uniform int cgadsub = 0;
uniform int coldata = 0;
uniform int obsel = 3;
uniform int bg3prio = 1;
uniform ivec2 ofs1 = ivec2(0, 0);
uniform ivec2 ofs2 = ivec2(0, 0);
uniform ivec2 ofs3 = ivec2(0, 0);
uniform int map1 = 0;
uniform int map2 = 1024;
uniform int map3 = 2048;
uniform int chr1 = 8192;
uniform int chr2 = 8192;
uniform int chr3 = 0;
uniform int tile16 = 3;
uniform int row_off = 1;
// port-100: the picture's BGMODE (bits 0..2 select the branch: 4 = the name-entry screen's mode 4, any other value the
// mode-1 path above, unchanged) and MOSAIC ($2106: bits 4..7 = block size - 1, bits 0..3 = BG1..BG4 enable; drawn in
// the mode-4 branch only)
uniform int bgmode = 1;
uniform int mosaic = 0;

// Mode 7: matrix words are signed; centre and scroll are signed thirteen-bit values.
uniform int m7sel = 0;
uniform int m7a = 256;
uniform int m7b = 0;
uniform int m7c = 0;
uniform int m7d = 256;
uniform int m7x = 0;
uniform int m7y = 0;
uniform int m7hofs = 0;
uniform int m7vofs = 0;

int vword(int i) {
	int a = i & 32767;
	vec2 t = texelFetch(vram, ivec2(a % 256, a / 256), 0).rg * 255.0;
	return int(round(t.r)) | (int(round(t.g)) << 8);
}

int vbyte(int byte_addr) {
	int w = vword(byte_addr >> 1);
	return (byte_addr & 1) == 0 ? (w & 255) : (w >> 8);
}

// one BG pixel: returns ivec3(colour index incl. palette offset, priority bit, opaque)
ivec3 bg_px(int px, int py, ivec2 ofs, int mapw, int chrw, bool t16, int bpp) {
	int y = (py + ofs.y + row_off) & 1023;
	int x = (px + ofs.x) & 1023;
	int ts_ = t16 ? 16 : 8;
	int cx = (x / ts_) & 31;
	int cy = (y / ts_) & 31;
	int ent = vword(mapw + cy * 32 + cx);
	int n = ent & 1023;
	int pal = (ent >> 10) & 7;
	int pri = (ent >> 13) & 1;
	int fx = x % ts_;
	int fy = y % ts_;
	if (((ent >> 14) & 1) == 1) { fx = ts_ - 1 - fx; }
	if (((ent >> 15) & 1) == 1) { fy = ts_ - 1 - fy; }
	if (t16) { n = (n + (fx >> 3) + 16 * (fy >> 3)) & 1023; }
	int bx = fx & 7;
	int by = fy & 7;
	int wpt = 4 * bpp;
	int base = (chrw + n * wpt) & 32767;
	int bit = 7 - bx;
	int ci = 0;
	for (int pp = 0; pp < bpp / 2; pp++) {
		int w = vword(base + pp * 8 + by);
		ci |= ((w >> bit) & 1) << (2 * pp);
		ci |= ((w >> (8 + bit)) & 1) << (2 * pp + 1);
	}
	return ivec3(pal * (1 << bpp) + ci, pri, ci != 0 ? 1 : 0);
}

// the OBJ pixel: ivec3(colour index 128.., priority 0..3, opaque)
ivec3 obj_px(int px, int line) {
	int size = (obsel >> 5) & 7;
	int nsel = (obsel >> 3) & 3;
	int base = (obsel & 7) << 13;
	int sw = 8; int sh = 8; int bw = 16; int bh = 16;
	if (size == 1) { bw = 32; bh = 32; }
	else if (size == 2) { bw = 64; bh = 64; }
	else if (size == 3) { sw = 16; sh = 16; bw = 32; bh = 32; }
	else if (size == 4) { sw = 16; sh = 16; bw = 64; bh = 64; }
	else if (size == 5) { sw = 32; sh = 32; bw = 64; bh = 64; }
	int cnt = 0;
	for (int i = 0; i < 128; i++) {
		vec4 a = texelFetch(oam, ivec2(i, 0), 0) * 255.0;
		vec4 b = texelFetch(oam, ivec2(i, 1), 0) * 255.0;
		int x = int(round(a.r)) | (int(round(b.r)) << 8);
		if (x >= 256) { x -= 512; }
		int y = int(round(a.g));
		int t = int(round(a.b));
		int at = int(round(a.a));
		t |= (at & 1) << 8;
		bool big = int(round(b.g)) != 0;
		int w = big ? bw : sw;
		int h = big ? bh : sh;
		int dy = (line - y) & 255;
		if (dy < h && x > -w) {
			cnt += 1;
			if (cnt > 32) { break; }
			int dx = px - x;
			if (dx >= 0 && dx < w) {
				int ry = ((at >> 7) & 1) == 1 ? h - 1 - dy : dy;
				int rx = ((at >> 6) & 1) == 1 ? w - 1 - dx : dx;
				int tl = ((t & 15) + (rx >> 3)) & 15;
				int th = (((t >> 4) & 15) + (ry >> 3)) & 15;
				int tn = (t & 256) | (th << 4) | tl;
				int addr = base + (tn & 255) * 16;
				if ((tn & 256) != 0) { addr += (nsel + 1) << 12; }
				addr &= 32767;
				int fy = ry & 7;
				int bit = 7 - (rx & 7);
				int w0 = vword(addr + fy);
				int w1 = vword(addr + 8 + fy);
				int ci = ((w0 >> bit) & 1) | (((w0 >> (8 + bit)) & 1) << 1)
						| (((w1 >> bit) & 1) << 2) | (((w1 >> (8 + bit)) & 1) << 3);
				if (ci != 0) {
					int pal = (at >> 1) & 7;
					return ivec3(128 + pal * 16 + ci, (at >> 4) & 3, 1);
				}
			}
		}
	}
	return ivec3(0, 0, 0);
}

// one screen (main or sub): ivec3(colour index, source 0..5 (5 = backdrop), opaque)
ivec3 screen(int mask, ivec3 l1, ivec3 l2, ivec3 l3, ivec3 lo) {
	int best = 0;
	int col = 0;
	int src = 5;
	if ((mask & 1) != 0 && l1.z == 1) {
		int v = l1.y == 1 ? 11 : 8;
		if (v > best) { best = v; col = l1.x; src = 0; }
	}
	if ((mask & 2) != 0 && l2.z == 1) {
		int v = l2.y == 1 ? 10 : 7;
		if (v > best) { best = v; col = l2.x; src = 1; }
	}
	if ((mask & 4) != 0 && l3.z == 1) {
		int v = l3.y == 1 ? (bg3prio != 0 ? 13 : 6) : 3;
		if (v > best) { best = v; col = l3.x; src = 2; }
	}
	if ((mask & 16) != 0 && lo.z == 1) {
		int v = lo.y == 0 ? 4 : (lo.y == 1 ? 6 : (lo.y == 2 ? 9 : 12));
		if (v > best) { best = v; col = lo.x; src = 4; }
	}
	return ivec3(col, src, best > 0 ? 1 : 0);
}

ivec3 cg(int i) {
	vec3 c = texelFetch(cgram, ivec2(i & 255, 0), 0).rgb * 255.0;
	return ivec3(int(round(c.r)) & 31, int(round(c.g)) & 31, int(round(c.b)) & 31);
}

// ---------------------------------------------------------------- mode 4 (port-100, the name-entry screen)
// The law (receipts port-100; settled by the lead's S260 on the provider's state against the recorded pictures):
//   BG1 8bpp (bit-plane pairs 0/1, 2/3, 4/5, 6/7 at word offsets 0, 8, 16, 24 of a 32-word tile; the colour index is
//   the 8-bit value, palette bits unused: direct colour is not drawn), BG2 2bpp (palette * 4 + colour), no BG3/BG4.
//   Priority (higher wins): OBJ3 8 > BG1 high 7 > OBJ2 6 > BG2 high 5 > OBJ1 4 > BG1 low 3 > OBJ0 2 > BG2 low 1.
//   Mosaic on the enabled BGs: block size s = (mosaic >> 4) + 1, blocks anchored at the picture's top-left: a BG
//   pixel (x, y) samples the BG at (x - x mod s, y - y mod s). Colour math and brightness as the mode-1 path.

// one BG1 pixel of mode 4: ivec3(colour index 0..255, priority bit, opaque)
ivec3 bg8_px(int px, int py, ivec2 ofs, int mapw, int chrw) {
	int y = (py + ofs.y + row_off) & 1023;
	int x = (px + ofs.x) & 1023;
	int ent = vword(mapw + ((y >> 3) & 31) * 32 + ((x >> 3) & 31));
	int n = ent & 1023;
	int pri = (ent >> 13) & 1;
	int fx = x & 7;
	int fy = y & 7;
	if (((ent >> 14) & 1) == 1) { fx = 7 - fx; }
	if (((ent >> 15) & 1) == 1) { fy = 7 - fy; }
	int base = (chrw + n * 32) & 32767;
	int bit = 7 - fx;
	int ci = 0;
	for (int pp = 0; pp < 4; pp++) {
		int w = vword(base + pp * 8 + fy);
		ci |= ((w >> bit) & 1) << (2 * pp);
		ci |= ((w >> (8 + bit)) & 1) << (2 * pp + 1);
	}
	return ivec3(ci, pri, ci != 0 ? 1 : 0);
}

// one mode-4 screen (main or sub): ivec3(colour index, source 0 BG1 / 1 BG2 / 4 OBJ / 5 backdrop, opaque)
ivec3 screen4(int mask, ivec3 l1, ivec3 l2, ivec3 lo) {
	int best = 0;
	int col = 0;
	int src = 5;
	if ((mask & 1) != 0 && l1.z == 1) {
		int v = l1.y == 1 ? 7 : 3;
		if (v > best) { best = v; col = l1.x; src = 0; }
	}
	if ((mask & 2) != 0 && l2.z == 1) {
		int v = l2.y == 1 ? 5 : 1;
		if (v > best) { best = v; col = l2.x; src = 1; }
	}
	if ((mask & 16) != 0 && lo.z == 1) {
		int v = 2 + 2 * lo.y;
		if (v > best) { best = v; col = lo.x; src = 4; }
	}
	return ivec3(col, src, best > 0 ? 1 : 0);
}

ivec3 mode4(int px, int py) {
	int s = ((mosaic >> 4) & 15) + 1;
	int qx = px - px % s;
	int qy = py - py % s;
	bool m1 = (mosaic & 1) != 0;
	bool m2 = (mosaic & 2) != 0;
	ivec3 l1 = bg8_px(m1 ? qx : px, m1 ? qy : py, ofs1, map1, chr1);
	ivec3 l2 = bg_px(m2 ? qx : px, m2 ? qy : py, ofs2, map2, chr2, false, 2);
	ivec3 lo = obj_px(px, py);
	ivec3 m = screen4(tm, l1, l2, lo);
	ivec3 mc = m.z == 1 ? cg(m.x) : cg(0);
	int msrc = m.z == 1 ? m.y : 5;
	ivec3 outc = mc;
	if ((cgadsub & 63) != 0) {
		ivec3 fixc = ivec3(coldata & 31, (coldata >> 5) & 31, (coldata >> 10) & 31);
		ivec3 sc = fixc;
		bool sub_op = false;
		if ((cgwsel & 2) != 0) {
			ivec3 sb = screen4(ts, l1, l2, lo);
			if (sb.z == 1) { sc = cg(sb.x); sub_op = true; }
		}
		bool en = (cgadsub & (1 << msrc)) != 0;
		if (msrc == 4 && m.x < 128 + 64) { en = false; }
		if (en) {
			bool half = (cgadsub & 64) != 0;
			if ((cgwsel & 2) != 0 && !sub_op) { half = false; }
			ivec3 r;
			if ((cgadsub & 128) != 0) { r = mc - sc; } else { r = mc + sc; }
			if (half) { r = r >> 1; }
			outc = clamp(r, ivec3(0), ivec3(31));
		}
	}
	int b = inidisp & 15;
	if (b < 15) {
		outc = (2 * outc * b + 15) / 30;
	}
	return outc;
}

// Truncate the products separately: the PPU discards fractional low bits before summing.
int sign13(int n) { return (n & 4096) != 0 ? (n & 8191) - 8192 : n & 8191; }
int sign16(int n) { return (n & 32768) != 0 ? (n & 65535) - 65536 : n & 65535; }
int clip7(int n) { return (n & 8192) != 0 ? (n | ~1023) : (n & 1023); }
ivec3 bg7_px(int px, int py) {
	int a = sign16(m7a); int b = sign16(m7b);
	int c = sign16(m7c); int d = sign16(m7d);
	int cx = sign13(m7x); int cy = sign13(m7y);
	int hx = clip7(sign13(m7hofs) - cx);
	int vy = clip7(sign13(m7vofs) - cy);
	int sx = (m7sel & 1) != 0 ? 255 - px : px;
	int sy = (m7sel & 2) != 0 ? 255 - (py + row_off) : py + row_off;
	int ox = ((a * hx) & ~63) + ((b * vy) & ~63) + ((b * sy) & ~63) + (cx << 8);
	int oy = ((c * hx) & ~63) + ((d * vy) & ~63) + ((d * sy) & ~63) + (cy << 8);
	int x = (ox + a * sx) >> 8;
	int y = (oy + c * sx) >> 8;
	bool outside = x < 0 || y < 0 || x >= 1024 || y >= 1024;
	int over = (m7sel >> 6) & 3;
	if (outside && over == 2) { return ivec3(0); }
	int tile = outside && over == 3 ? 0 : vword(((y & 1023) >> 3) * 128 + ((x & 1023) >> 3)) & 255;
	int ci = vword(tile * 64 + (y & 7) * 8 + (x & 7)) >> 8;
	return ivec3(ci, 0, ci != 0 ? 1 : 0);
}
ivec3 screen7(int mask, ivec3 bg, ivec3 obj) {
	ivec3 outp = ivec3(0, 5, 0);
	if ((mask & 1) != 0 && bg.z != 0) { outp = ivec3(bg.x, 0, 1); }
	if ((mask & 16) != 0 && obj.z != 0 && (obj.y != 0 || outp.z == 0)) { outp = ivec3(obj.x, 4, 1); }
	return outp;
}
ivec3 mode7(int px, int py) {
	ivec3 bg = bg7_px(px, py);
	ivec3 obj = obj_px(px, py);
	ivec3 mainp = screen7(tm, bg, obj);
	ivec3 mc = cg(mainp.z != 0 ? mainp.x : 0);
	ivec3 outc = mc;
	if ((cgadsub & (1 << mainp.y)) != 0 && !(mainp.y == 4 && mainp.x < 192)) {
		ivec3 sc = ivec3(coldata & 31, (coldata >> 5) & 31, (coldata >> 10) & 31);
		bool opaque = false;
		if ((cgwsel & 2) != 0) {
			ivec3 subp = screen7(ts, bg, obj);
			if (subp.z != 0) { sc = cg(subp.x); opaque = true; }
		}
		ivec3 sum = (cgadsub & 128) != 0 ? mc - sc : mc + sc;
		if ((cgadsub & 64) != 0 && ((cgwsel & 2) == 0 || opaque)) { sum >>= 1; }
		outc = clamp(sum, ivec3(0), ivec3(31));
	}
	int brightness = inidisp & 15;
	if (brightness < 15) { outc = (2 * outc * brightness + 15) / 30; }
	return outc;
}

void fragment() {
	int px = int(UV.x * 256.0);
	int py = int(UV.y * 224.0);
	ivec3 outc = ivec3(0, 0, 0);
	if ((inidisp & 128) == 0 && (bgmode & 7) == 4) {
		outc = mode4(px, py);
	} else if ((inidisp & 128) == 0 && (bgmode & 7) == 7) {
		outc = mode7(px, py);
	} else if ((inidisp & 128) == 0) {
		ivec3 l1 = bg_px(px, py, ofs1, map1, chr1, (tile16 & 1) != 0, 4);
		ivec3 l2 = bg_px(px, py, ofs2, map2, chr2, (tile16 & 2) != 0, 4);
		ivec3 l3 = bg_px(px, py, ofs3, map3, chr3, (tile16 & 4) != 0, 2);
		ivec3 lo = obj_px(px, py);
		ivec3 m = screen(tm, l1, l2, l3, lo);
		ivec3 mc = m.z == 1 ? cg(m.x) : cg(0);
		int msrc = m.z == 1 ? m.y : 5;
		outc = mc;
		if ((cgadsub & 63) != 0) {
			ivec3 fixc = ivec3(coldata & 31, (coldata >> 5) & 31, (coldata >> 10) & 31);
			ivec3 sc = fixc;
			bool sub_op = false;
			if ((cgwsel & 2) != 0) {
				ivec3 s = screen(ts, l1, l2, l3, lo);
				if (s.z == 1) { sc = cg(s.x); sub_op = true; }
			}
			bool en = (cgadsub & (1 << msrc)) != 0;
			if (msrc == 4 && m.x < 128 + 64) { en = false; }
			if (en) {
				bool half = (cgadsub & 64) != 0;
				if ((cgwsel & 2) != 0 && !sub_op) { half = false; }
				ivec3 r;
				if ((cgadsub & 128) != 0) { r = mc - sc; } else { r = mc + sc; }
				if (half) { r = r >> 1; }
				outc = clamp(r, ivec3(0), ivec3(31));
			}
		}
		int b = inidisp & 15;
		if (b < 15) {
			outc = (2 * outc * b + 15) / 30;
		}
	}
	uvec3 u = uvec3(outc);
	vec3 c = vec3(float((u.r << 3u) | (u.r >> 2u)), float((u.g << 3u) | (u.g >> 2u)),
			float((u.b << 3u) | (u.b >> 2u))) / 255.0;
	COLOR = vec4(c, 1.0);
}
