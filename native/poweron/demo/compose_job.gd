extends SceneTree
## The demo composer's headless render job (port-042). Not on the measured power-on path.
##
## Usage (absolute paths; xvfb + opengl3 like the runner):
##   xvfb-run -a godot --path native --rendering-driver opengl3 \
##       --script res://poweron/demo/compose_job.gd -- <stream file> <out file>
##
## Reads a store stream (written by native/checks/demo_picture_check.py from a provider: the
## importers' tiles/maps/colours and the recorded producer-side cells, never a VRAM/CGRAM/OAM or
## frame image) and renders one 256x224 picture per record through demo.gdshader. The store
## stream, little endian:
##   "DPS1"
##   per record: u32 frame; u8 inidisp, tm, ts, cgwsel, cgadsub, obsel, bg3prio, oam_flag;
##               u16 bg1h, bg1v, bg2h, bg2v, bg3h, bg3v; u16 coldata; u16 nv; u16 nc;
##               nv x (u16 word address, u16 n, 2n bytes)  VRAM-shaped store writes
##               nc x (u16 colour, u16 n, 2n bytes)        colour store writes (BGR555 words)
##               oam_flag != 0: 544 bytes                  the sprite table the PPU holds from now on
## The writes of a record are applied before its picture is drawn. Output: per record 256*224
## RGB8 pixels (channels bit-replicated from 5 bits; >> 3 restores them).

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
var vbytes := PackedByteArray()
var cbytes := PackedByteArray()
var obytes := PackedByteArray()


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		printerr("compose_job: usage -- <stream> <out>")
		quit(3)
		return
	call_deferred("_run", String(args[0]), String(args[1]))


func _run(stream_path: String, out_path: String) -> void:
	var f := FileAccess.open(stream_path, FileAccess.READ)
	if f == null:
		printerr("compose_job: cannot open stream " + stream_path)
		quit(3)
		return
	if f.get_buffer(4).get_string_from_ascii() != "DPS1":
		printerr("compose_job: not a DPS1 stream")
		quit(3)
		return
	var out := FileAccess.open(out_path, FileAccess.WRITE)
	if out == null:
		printerr("compose_job: cannot open out " + out_path)
		quit(3)
		return
	vbytes.resize(65536)
	vbytes.fill(0)
	cbytes.resize(256 * 3)
	cbytes.fill(0)
	obytes.resize(128 * 2 * 4)
	obytes.fill(0)
	vimg = Image.create_from_data(256, 128, false, Image.FORMAT_RG8, vbytes)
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
	var n := 0
	var t0 := Time.get_ticks_msec()
	while f.get_position() < f.get_length():
		var frame := f.get_32()
		var inidisp := f.get_8()
		var tm := f.get_8()
		var ts := f.get_8()
		var cgwsel := f.get_8()
		var cgadsub := f.get_8()
		var obsel := f.get_8()
		var bg3prio := f.get_8()
		var oam_flag := f.get_8()
		var ofs := []
		for i in range(6):
			ofs.append(f.get_16())
		var coldata := f.get_16()
		var nv := f.get_16()
		var nc := f.get_16()
		var vdirty := nv > 0
		for i in range(nv):
			var a := f.get_16()
			var k := f.get_16()
			var data := f.get_buffer(2 * k)
			for j in range(k):
				var wa := ((a + j) & 0x7FFF) * 2
				vbytes[wa] = data[2 * j]
				vbytes[wa + 1] = data[2 * j + 1]
		var cdirty := nc > 0
		for i in range(nc):
			var c0 := f.get_16()
			var k := f.get_16()
			var data := f.get_buffer(2 * k)
			for j in range(k):
				var w := data[2 * j] | (data[2 * j + 1] << 8)
				var ci := ((c0 + j) & 255) * 3
				cbytes[ci] = w & 31
				cbytes[ci + 1] = (w >> 5) & 31
				cbytes[ci + 2] = (w >> 10) & 31
		if oam_flag != 0:
			var o := f.get_buffer(544)
			for i in range(128):
				var hi := (o[512 + (i >> 2)] >> (2 * (i & 3))) & 3
				obytes[4 * i] = o[4 * i]
				obytes[4 * i + 1] = o[4 * i + 1]
				obytes[4 * i + 2] = o[4 * i + 2]
				obytes[4 * i + 3] = o[4 * i + 3]
				obytes[512 + 4 * i] = hi & 1
				obytes[512 + 4 * i + 1] = (hi >> 1) & 1
				obytes[512 + 4 * i + 2] = 0
				obytes[512 + 4 * i + 3] = 0
			oimg.set_data(128, 2, false, Image.FORMAT_RGBA8, obytes)
			otex.update(oimg)
		if vdirty:
			vimg.set_data(256, 128, false, Image.FORMAT_RG8, vbytes)
			vtex.update(vimg)
		if cdirty:
			cimg.set_data(256, 1, false, Image.FORMAT_RGB8, cbytes)
			ctex.update(cimg)
		mat.set_shader_parameter("inidisp", inidisp)
		mat.set_shader_parameter("tm", tm)
		mat.set_shader_parameter("ts", ts)
		mat.set_shader_parameter("cgwsel", cgwsel)
		mat.set_shader_parameter("cgadsub", cgadsub)
		mat.set_shader_parameter("coldata", coldata)
		mat.set_shader_parameter("obsel", obsel)
		mat.set_shader_parameter("bg3prio", bg3prio)
		mat.set_shader_parameter("ofs1", Vector2i(ofs[0], ofs[1]))
		mat.set_shader_parameter("ofs2", Vector2i(ofs[2], ofs[3]))
		mat.set_shader_parameter("ofs3", Vector2i(ofs[4], ofs[5]))
		await RenderingServer.frame_post_draw
		var got := vp.get_texture().get_image()
		got.convert(Image.FORMAT_RGB8)
		out.store_buffer(got.get_data())
		n += 1
	out.close()
	print("compose_job: records %d ms %d" % [n, Time.get_ticks_msec() - t0])
	quit(0)
