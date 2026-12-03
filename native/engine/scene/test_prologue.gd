## test_prologue.gd — the zone decoders of scene_zone.gd (port-104) against the scene importer's outputs.
##
## usage: godot --headless --path native --script res://engine/scene/test_prologue.gd -- GEN ROM [ZONE,ZONE,...]
## GEN = a scene_import.py output dir (scene_import.json + zones/<z>.<part>.bin), ROM = the gated image (its md5 must
## equal the manifest's). For every zone the manifest lists, the four images decoded from the ROM at run time
## (format 3 ALPHA and GAMMA, format 7 grid, the table rows) are compared with the importer's files; the extra ZONEs
## (not imported) are decoded and only their sizes and md5s printed. One line per zone and image; the last line is
## "RESULT PASS|FAIL compared=N equal=M". Nothing here holds cartridge data: every byte comes from the two inputs.
extends SceneTree

const ZoneLoader = preload("res://engine/scene/scene_zone.gd")

var rom := PackedByteArray()


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: -- GEN ROM [ZONES]")
		quit(2)
		return
	var gen: String = args[0]
	var man = JSON.parse_string(FileAccess.get_file_as_string(gen + "/scene_import.json"))
	rom = FileAccess.get_file_as_bytes(args[1])
	if typeof(man) != TYPE_DICTIONARY or rom.size() < 0x300000:
		print("RESULT FAIL compared=0 equal=0 (manifest or ROM unreadable)")
		quit(3)
		return
	if FileAccess.get_md5(args[1]) != str(man.rom.md5):
		print("RESULT FAIL compared=0 equal=0 (ROM md5 is not the manifest's)")
		quit(3)
		return
	var compared := 0
	var equal := 0
	var zones: Array = []
	for z in man.zones.keys():
		zones.append(int(z))
	zones.sort()
	for z in zones:
		var im: Dictionary = decode(z)
		for part in ["grid", "table", "alpha", "gamma"]:
			var want := FileAccess.get_file_as_bytes(gen + "/zones/%d.%s.bin" % [z, part])
			var got: PackedByteArray = im[part]
			var same: bool = got == want and want.size() > 0
			compared += 1
			equal += 1 if same else 0
			print("zone=%d part=%s equal=%s bytes=%d importer_bytes=%d md5=%s" % [z, part, str(same), got.size(),
					want.size(), _md5(got)])
	if args.size() > 2:
		for zs in args[2].split(","):
			var z := int(zs)
			var im: Dictionary = decode(z)
			for part in ["grid", "table", "alpha", "gamma"]:
				var got: PackedByteArray = im[part]
				print("zone=%d part=%s imported=False bytes=%d md5=%s" % [z, part, got.size(), _md5(got)])
	print("RESULT %s compared=%d equal=%d" % ["PASS" if compared > 0 and equal == compared else "FAIL", compared, equal])
	quit(0)


func _md5(b: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(b)
	return ctx.finish().hex_encode()


func rd(a24: int) -> int:
	return rom[a24 & 0x3FFFFF]


## the zone block's stream offsets as the loader 90:8E95 walks them (scene_zone.gd zone_load), then the decoders
func decode(zone: int) -> Dictionary:
	var e: int = 0x20FDE5 + 4 * zone                 # the directory $A0:FDE5 (file offset)
	var block: int = rom[e] | (rom[e + 1] << 8) | (rom[e + 2] << 16)
	var bo: int = block & 0x3FFFFF
	var B := func(o: int) -> int: return rom[bo + o]
	var W := func(o: int) -> int: return rom[bo + o] | (rom[bo + o + 1] << 8)
	var f48: int = 2 * int(B.call(2))
	var y15: int = 15 + int(W.call(13))
	var f9e: int = y15 + 2 + int(W.call(y15))
	var fa0: int = f9e + 2 * int(B.call(f9e)) + 1
	var fa2: int = fa0 + 1 + 3 * int(B.call(fa0)) + 2
	var p1: int = fa2 + int(W.call(fa2 - 2))
	var y: int = p1 + 3 + int(W.call(p1 + 1))
	var b3: int = int(B.call(y))
	var fa4: int = y + 1
	var y3: int = 2 * b3 + fa4 + (b3 >> 7)
	var fa6: int = y3 + 2
	var y4: int = fa6 + int(W.call(y3))
	var fc8: int = y4 + 2
	var fa8: int = y4 + int(W.call(y4)) + 4
	var fc6: int = int(B.call(fc8))
	var fac: int = (int(W.call(fa8 + 1)) / 3) << 2
	var faa: int = int(W.call(fa6 + 1))
	var bank: int = block & 0xFF0000
	var alpha_at: int = bank | ((block + fa2) & 0xFFFF)
	var gamma_at: int = bank | ((block + fa8) & 0xFFFF)
	var beta_at: int = (block + fa6 + 3) & 0xFFFF
	var alpha: PackedByteArray = ZoneLoader.fmt3_decode(func(k: int) -> int: return rd(alpha_at + k))
	var gamma: PackedByteArray = ZoneLoader.fmt3_decode(func(k: int) -> int: return rd(gamma_at + k))
	var grid: PackedByteArray = ZoneLoader.fmt7_decode(func(k: int) -> int: return rd(bank | ((beta_at + k) & 0xFFFF)),
			faa, f48, fac >> 3, fc6)
	return {"grid": grid, "table": ZoneLoader.table_rows(gamma), "alpha": alpha, "gamma": gamma}
