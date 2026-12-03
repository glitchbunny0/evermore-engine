shader_type canvas_item;
render_mode unshaded;

// The splash frame composer (port-002): one full-screen pass, every scene
// parameter a uniform (the segment derives them from the generated native
// resources; nothing scene-specific lives in this file).
//
// Per screen pixel (x, y): layer rows are sampled at ((x + hoff) & 511,
// (y + 1 + voff) & 511) — screen row 0 shows layer line 1 (line 0 is the
// SNES cut-off line). Layer textures are 512x512 RG8: R = CGRAM word index
// (0 = transparent), G = the map entry priority bit. The palette texture is
// 256x1 RGB8 holding raw 5-bit channels (word layout r<<0 | g<<5 | b<<10).
//
// The colour pipeline is the bsnes screen.cpp law, in 5-bit integer space:
// below() fight on the sub screen, above() fight on the main screen (higher
// priority value wins, ties to the earlier layer in bsnes evaluation order
// bg1, bg2, bg3), then addition colour math with the bsnes rule — a
// transparent sub pixel under addition adds the fixed colour WITHOUT
// halving; anything else blends with halve per $2131 D6. The blended word's
// 5-bit channels are bit-replicated to 8 bits, so the runner's RGBA8
// readback >> 3 recovers them exactly.

uniform sampler2D layer12 : filter_nearest, repeat_disable;
uniform sampler2D layer3 : filter_nearest, repeat_disable;
uniform sampler2D pal : filter_nearest, repeat_disable;

uniform int h1 = 0;
uniform int v1 = 0;
uniform int h2 = 0;
uniform int v2 = 0;
uniform int scroll3h = 0;
uniform int scroll3v = 0;
uniform int word2 = 0;
uniform int word3 = 0;
uniform int fixed_col = 0;
uniform bool blank = true;
uniform bool blend_mode = true;
uniform bool halve = true;
uniform bool math_bg1 = true;
uniform bool math_bg2 = true;
uniform bool math_bg3 = false;
uniform bool math_back = true;
uniform bool main_bg1 = true;
uniform bool main_bg2 = false;
uniform bool main_bg3 = true;
uniform bool sub_bg1 = false;
uniform bool sub_bg2 = true;
uniform bool sub_bg3 = false;
uniform int pr1_0 = 5;
uniform int pr1_1 = 8;
uniform int pr2_0 = 4;
uniform int pr2_1 = 7;
uniform int pr3_0 = 1;
uniform int pr3_1 = 10;

uint blend_add(uint x, uint y, bool hlv) {
	if (!hlv) {
		uint s = x + y;
		uint carry = (s - ((x ^ y) & 0x0421u)) & 0x8420u;
		return (s - carry) | (carry - (carry >> 5u));
	}
	return (x + y - ((x ^ y) & 0x0421u)) >> 1u;
}

uint pal_word(uint idx) {
	if (idx == 2u) {
		return uint(word2) & 0x7FFFu;
	}
	if (idx == 3u) {
		return uint(word3) & 0x7FFFu;
	}
	vec3 c = texelFetch(pal, ivec2(int(idx), 0), 0).rgb * 255.0;
	uint r = uint(int(round(c.r)));
	uint g = uint(int(round(c.g)));
	uint b = uint(int(round(c.b)));
	return r | (g << 5u) | (b << 10u);
}

void fragment() {
	int px = int(UV.x * 256.0);
	int py = int(UV.y * 224.0);
	int line = py + 1;
	uint outw = 0u;
	if (!blank) {

	vec2 a1 = texelFetch(layer12, ivec2((px + h1) & 511, (line + v1) & 511), 0).rg * 255.0;
	vec2 a2 = texelFetch(layer12, ivec2((px + h2) & 511, (line + v2) & 511), 0).rg * 255.0;
	vec2 a3 = texelFetch(layer3, ivec2((px + scroll3h) & 511, (line + scroll3v) & 511), 0).rg * 255.0;
	int idx1 = int(round(a1.r));
	int pb1 = int(round(a1.g));
	int idx2 = int(round(a2.r));
	int pb2 = int(round(a2.g));
	int idx3 = int(round(a3.r));
	int pb3 = int(round(a3.g));

	// below(): the sub screen fight (any sub-enabled layer, highest prio wins)
	uint below_prio = 0u;
	uint below_word = 0u;
	if (sub_bg1 && idx1 != 0) {
		uint p = uint(pb1 == 1 ? pr1_1 : pr1_0);
		if (p > below_prio) {
			below_prio = p;
			below_word = pal_word(uint(idx1));
		}
	}
	if (sub_bg2 && idx2 != 0) {
		uint p = uint(pb2 == 1 ? pr2_1 : pr2_0);
		if (p > below_prio) {
			below_prio = p;
			below_word = pal_word(uint(idx2));
		}
	}
	if (sub_bg3 && idx3 != 0) {
		uint p = uint(pb3 == 1 ? pr3_1 : pr3_0);
		if (p > below_prio) {
			below_prio = p;
			below_word = pal_word(uint(idx3));
		}
	}
	bool sub_transparent = below_prio == 0u;

	// above(): the main screen fight (bg1, bg2, bg3 order, strict >)
	uint above_prio = 0u;
	uint above_word = 0u;
	bool above_math = false;
	if (main_bg1 && idx1 != 0) {
		above_prio = uint(pb1 == 1 ? pr1_1 : pr1_0);
		above_word = pal_word(uint(idx1));
		above_math = math_bg1;
	}
	if (main_bg2 && idx2 != 0) {
		uint p = uint(pb2 == 1 ? pr2_1 : pr2_0);
		if (p > above_prio) {
			above_prio = p;
			above_word = pal_word(uint(idx2));
			above_math = math_bg2;
		}
	}
	if (main_bg3 && idx3 != 0) {
		uint p = uint(pb3 == 1 ? pr3_1 : pr3_0);
		if (p > above_prio) {
			above_prio = p;
			above_word = pal_word(uint(idx3));
			above_math = math_bg3;
		}
	}
	if (above_prio == 0u) {
		// nothing on the main screen: the backdrop, with its own math enable
		above_word = pal_word(0u);
		above_math = math_back;
	}

	uint outw_inner = above_word;
	if (above_math) {
		if (blend_mode && sub_transparent) {
			outw_inner = blend_add(above_word, uint(fixed_col) & 0x7FFFu, false);
		} else if (blend_mode) {
			outw_inner = blend_add(above_word, below_word, halve);
		} else {
			outw_inner = blend_add(above_word, uint(fixed_col) & 0x7FFFu, halve);
		}
	}
	outw = outw_inner;
	}

	uint r5 = outw & 31u;
	uint g5 = (outw >> 5u) & 31u;
	uint b5 = (outw >> 10u) & 31u;
	vec3 c = vec3(float((r5 << 3u) | (r5 >> 2u)),
			float((g5 << 3u) | (g5 >> 2u)),
			float((b5 << 3u) | (b5 >> 2u))) / 255.0;
	COLOR = vec4(c, 1.0);
}
