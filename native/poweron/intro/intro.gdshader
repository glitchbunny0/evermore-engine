shader_type canvas_item;
render_mode unshaded;

// The intro frame composer (port-006): one full-screen pass over the zone
// 97 world imported by port-005, driven by the port-003 timeline law and
// the port-004 tile animation (applied on the CPU side as atlas-tile
// swaps; the shader only samples the CURRENT atlas).
//
// Picture law (lead S23/S28): mode 1, BG1 and BG2 of 16x16 tiles on the
// main screen; screen pixel (x, y) of a frame shows world pixel
// (cam + (x, y)), the world wrapping at (world_w, world_h); a 16x16 cell
// is atlas tiles n, n+1, n+16, n+17 with the cell flips mirrored inside
// each 8x8 tile (the cell texture carries the unrolled per-subcell tile
// id, palette, priority bit and flips). Colour index 0 is transparent;
// the priority fight is bsnes's (higher table value wins, ties to BG1:
// BG1 is written first and BG2 must be strictly higher); nothing visible
// wins the backdrop = palette word 0. No colour math, no BG3 before f1638.
//
// The OBJ plane (port-019): with obj_on the RG8 `obj` plane of
// engine/obj_layer.gd (R = palette index 0..127, 0 transparent, else
// palette_row*16 + colour 1..15; G = the mode-1 priority VALUE, the
// title's table 2/3/6/9) fights the background the same way — strictly
// higher than the winning BG priority value wins the pixel, ties and
// transparent lose — and the winner's colour is palette word 128 + index
// (the OBJ half of the merged 256-word CGRAM). The plane is empty (all
// zero) with no provider in the slot, so obj_on false and a zero plane
// render identically; the sprite frames themselves are the next wiring
// card's proof.

// Brightness law (port-003): force blank paints black; b < 15 scales each
// 5-bit channel c -> (2*c*b + 15) / 30 in 5-bit integer space; the words
// are bit-replicated to 8 bits so the runner's RGBA8 readback >> 3 is
// exact (the splash shader's trick).

uniform sampler2D cells1 : filter_nearest, repeat_disable;
uniform sampler2D cells2 : filter_nearest, repeat_disable;
uniform sampler2D atlas : filter_nearest, repeat_disable;
uniform sampler2D pal : filter_nearest, repeat_disable;
uniform sampler2D obj : filter_nearest, repeat_disable;

uniform int cam_x = 0;
uniform int cam_y = 0;
uniform int world_w = 768;
uniform int world_h = 752;
uniform int atlas_cols = 16;
uniform int bright = 15;
uniform bool blank = true;
uniform bool obj_on = false;
// bsnes mode-1 priority tables (BG1 lo/hi 5/8, BG2 4/7; the intro window
// has the bgPriority bit clear)
uniform int pr1_0 = 5;
uniform int pr1_1 = 8;
uniform int pr2_0 = 4;
uniform int pr2_1 = 7;

void fragment() {
	int px = int(UV.x * 256.0);
	int py = int(UV.y * 224.0);
	int wx = (cam_x + px) % world_w;
	int wy = (cam_y + py) % world_h;
	int sx = wx / 8;
	int sy = wy / 8;
	int fx = wx % 8;
	int fy = wy % 8;
	uint r5 = 0u;
	uint g5 = 0u;
	uint b5 = 0u;
	if (!blank) {
		// --- BG1 subcell: R = tile low byte, G = tile>>8 | pal<<2 |
		//     prio<<5 | hflip<<6 | vflip<<7
		vec2 c1 = texelFetch(cells1, ivec2(sx, sy), 0).rg * 255.0;
		int lo1 = int(round(c1.r));
		int hi1 = int(round(c1.g));
		int t1 = lo1 | ((hi1 & 3) << 8);
		int pal1 = (hi1 >> 2) & 7;
		int pv1 = (hi1 & 32) != 0 ? pr1_1 : pr1_0;
		int ax1 = (hi1 & 64) != 0 ? 7 - fx : fx;
		int ay1 = (hi1 & 128) != 0 ? 7 - fy : fy;
		int cx1 = ((t1 % atlas_cols) << 3) + ax1;
		int cy1 = (t1 / atlas_cols) * 8 + ay1;
		int ci1 = int(round(texelFetch(atlas, ivec2(cx1, cy1), 0).r * 255.0));

		// --- BG2 subcell (same shape)
		vec2 c2 = texelFetch(cells2, ivec2(sx, sy), 0).rg * 255.0;
		int lo2 = int(round(c2.r));
		int hi2 = int(round(c2.g));
		int t2 = lo2 | ((hi2 & 3) << 8);
		int pal2 = (hi2 >> 2) & 7;
		int pv2 = (hi2 & 32) != 0 ? pr2_1 : pr2_0;
		int ax2 = (hi2 & 64) != 0 ? 7 - fx : fx;
		int ay2 = (hi2 & 128) != 0 ? 7 - fy : fy;
		int cx2 = ((t2 % atlas_cols) << 3) + ax2;
		int cy2 = (t2 / atlas_cols) * 8 + ay2;
		int ci2 = int(round(texelFetch(atlas, ivec2(cx2, cy2), 0).r * 255.0));

		// --- the priority fight: BG1 first, BG2 must be strictly higher,
		//     index 0 transparent, backdrop = palette word 0; the OBJ plane
		//     (when on) joins the same fight: strictly higher than the
		//     winning BG value wins, its colour = palette word 128 + index
		int col = 0;
		int best = 0;
		if (ci1 != 0) {
			best = pv1;
			col = ci1 + 16 * pal1;
		}
		if (ci2 != 0 && pv2 > best) {
			best = pv2;
			col = ci2 + 16 * pal2;
		}
		if (obj_on) {
			vec2 opx = texelFetch(obj, ivec2(px, py), 0).rg * 255.0;
			int oi = int(round(opx.r));
			int ov = int(round(opx.g));
			if (oi != 0 && ov > best) {
				col = 128 + oi;
			}
		}

		vec3 pc = texelFetch(pal, ivec2(col, 0), 0).rgb * 255.0;
		r5 = uint(int(round(pc.r))) & 31u;
		g5 = uint(int(round(pc.g))) & 31u;
		b5 = uint(int(round(pc.b))) & 31u;
		if (bright < 15) {
			uint bb = uint(bright);
			r5 = (2u * r5 * bb + 15u) / 30u;
			g5 = (2u * g5 * bb + 15u) / 30u;
			b5 = (2u * b5 * bb + 15u) / 30u;
		}
	}
	vec3 c = vec3(float((r5 << 3u) | (r5 >> 2u)),
			float((g5 << 3u) | (g5 >> 2u)),
			float((b5 << 3u) | (b5 >> 2u))) / 255.0;
	COLOR = vec4(c, 1.0);
}
