shader_type canvas_item;

// M372 native palette shader: the texture holds one palette INDEX per pixel
// (the indexed tile image); the colour comes from a 16x16 palette LUT
// texture at (index, row_base). row_base is the palette row this node's
// cells/sprites carry (BG palette group, or 8 + OBJ palette for sprites).
// Index 0 is transparent, so the layer below (or the backdrop) shows —
// plain canvas mixing, no output steps of any kind here.

uniform sampler2D pal_lut : filter_nearest, repeat_disable;
uniform int row_base = 0;

void fragment() {
	int idx = int(round(texture(TEXTURE, UV).r * 255.0));
	vec3 c = texelFetch(pal_lut, ivec2(idx & 15, row_base), 0).rgb;
	COLOR = vec4(c, idx == 0 ? 0.0 : 1.0);
}
