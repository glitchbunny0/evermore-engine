extends RefCounted
## The demo picture composer, fed in-process (port-047): the same mode-1 PPU draw as the DPS1 job
## (compose_job.gd + demo.gdshader), taking the provider's stores directly - no store stream file on
## the play path. setup(root) adds a 256x224 SubViewport under root; apply() is the provider's sink
## (provider.gd: sink.call(picture, regs, vram, vdirty, cg, cdirty, oam)); after apply() the caller
## awaits RenderingServer.frame_post_draw and reads image().

const SHADER := preload("res://poweron/demo/demo.gdshader")

var vp: SubViewport
var rect: ColorRect
var mat: ShaderMaterial
var vimg: Image
var cimg: Image
var oimg: Image
var vtex: ImageTexture
var ctex: ImageTexture
var otex: ImageTexture
var cbytes := PackedByteArray()
var obytes := PackedByteArray()
var last_picture := -1


func setup(root: Node) -> void:
	var vb := PackedByteArray()
	vb.resize(65536)
	vb.fill(0)
	cbytes.resize(256 * 3)
	cbytes.fill(0)
	obytes.resize(128 * 2 * 4)
	obytes.fill(0)
	vimg = Image.create_from_data(256, 128, false, Image.FORMAT_RG8, vb)
	cimg = Image.create_from_data(256, 1, false, Image.FORMAT_RGB8, cbytes)
	oimg = Image.create_from_data(128, 2, false, Image.FORMAT_RGBA8, obytes)
	vtex = ImageTexture.create_from_image(vimg)
	ctex = ImageTexture.create_from_image(cimg)
	otex = ImageTexture.create_from_image(oimg)
	vp = SubViewport.new()
	vp.size = Vector2i(256, 224)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.transparent_bg = false
	root.add_child(vp)
	rect = ColorRect.new()
	rect.size = Vector2(256, 224)
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	mat = ShaderMaterial.new()
	mat.shader = SHADER
	rect.material = mat
	vp.add_child(rect)
	mat.set_shader_parameter("vram", vtex)
	mat.set_shader_parameter("cgram", ctex)
	mat.set_shader_parameter("oam", otex)


## the provider's sink: the stores written since the previous picture, then the picture's registers
func apply(picture: int, regs: Dictionary, vram: PackedByteArray, vdirty: Array, cg: PackedByteArray,
		cdirty: Array, oam: PackedByteArray) -> void:
	if vdirty.size() > 0:
		vimg.set_data(256, 128, false, Image.FORMAT_RG8, vram)
		vtex.update(vimg)
	if cdirty.size() > 0:
		for c in cdirty:
			var w: int = cg[2 * c] | (cg[2 * c + 1] << 8)
			cbytes[3 * c] = w & 31
			cbytes[3 * c + 1] = (w >> 5) & 31
			cbytes[3 * c + 2] = (w >> 10) & 31
		cimg.set_data(256, 1, false, Image.FORMAT_RGB8, cbytes)
		ctex.update(cimg)
	if oam.size() == 544:
		for i in range(128):
			var hi := (oam[512 + (i >> 2)] >> (2 * (i & 3))) & 3
			obytes[4 * i] = oam[4 * i]
			obytes[4 * i + 1] = oam[4 * i + 1]
			obytes[4 * i + 2] = oam[4 * i + 2]
			obytes[4 * i + 3] = oam[4 * i + 3]
			obytes[512 + 4 * i] = hi & 1
			obytes[512 + 4 * i + 1] = (hi >> 1) & 1
			obytes[512 + 4 * i + 2] = 0
			obytes[512 + 4 * i + 3] = 0
		oimg.set_data(128, 2, false, Image.FORMAT_RGBA8, obytes)
		otex.update(oimg)
	var ofs: Array = regs["ofs"]
	mat.set_shader_parameter("inidisp", regs["inidisp"])
	mat.set_shader_parameter("tm", regs["tm"])
	mat.set_shader_parameter("ts", regs["ts"])
	mat.set_shader_parameter("cgwsel", regs["cgwsel"])
	mat.set_shader_parameter("cgadsub", regs["cgadsub"])
	mat.set_shader_parameter("coldata", regs["coldata"])
	mat.set_shader_parameter("obsel", regs["obsel"])
	mat.set_shader_parameter("bg3prio", regs["bg3prio"])
	mat.set_shader_parameter("ofs1", Vector2i(ofs[0] & 0xFFFF, ofs[1] & 0xFFFF))
	mat.set_shader_parameter("ofs2", Vector2i(ofs[2] & 0xFFFF, ofs[3] & 0xFFFF))
	mat.set_shader_parameter("ofs3", Vector2i(ofs[4] & 0xFFFF, ofs[5] & 0xFFFF))
	# port-092: the layout from the provider's register file (absent from an older regs dictionary: the shader's
	# defaults, the attract demo's layout)
	# port-100: the picture's BGMODE (mode 4 = the name-entry screen's branch) and MOSAIC ($2106) as well
	for k in ["t16", "map1", "map2", "map3", "chr1", "chr2", "chr3", "bgmode", "mosaic", "m7sel", "m7a", "m7b", "m7c", "m7d", "m7x", "m7y", "m7hofs", "m7vofs"]:
		if regs.has(k):
			mat.set_shader_parameter("tile16" if k == "t16" else k, int(regs[k]))
	last_picture = picture


## the drawn picture as RGB8 bytes (call after RenderingServer.frame_post_draw)
func image() -> PackedByteArray:
	var got := vp.get_texture().get_image()
	got.convert(Image.FORMAT_RGB8)
	return got.get_data()
