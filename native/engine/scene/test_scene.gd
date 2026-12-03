## test_scene.gd — headless job runner for native/engine/scene (mission port-035).
##
## usage: godot --headless --path native --script res://engine/scene/test_scene.gd -- JOB.json OUT.json
##
## JOB.json keys (mode "scenes"): gen (the scene_import.py output dir), program (demo_vm_scripts.json, port-032's
## importer), images (a file of 131072-byte WRAM images, one per scene change: the entry image), out_images (the
## file the end images are written to, same layout), scenes [{i, f}], patch [[addr24, byte]] (private program copy).
## OUT.json keys: selftests, scenes [{i, stopped, todo, events, zone}].
extends SceneTree

const SceneChangeScript = preload("res://engine/scene/scene_change.gd")
const VmScript = preload("res://engine/vm/vm.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: -- JOB.json OUT.json")
		quit(2)
		return
	var out := {"selftests": _selftests()}
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if typeof(job) != TYPE_DICTIONARY:
		out["error"] = "job unreadable"
		_write(args[1], out)
		quit(3)
		return
	if str(job.get("mode", "")) == "scenes":
		_run_scenes(job, out)
	if str(job.get("mode", "")) == "tile_calls":
		_run_tile_calls(job, out)
		_write(args[1], out)
		quit(0 if int(out.get("unequal", -1)) == 0 and out.get("error", "") == "" else 1)
		return
	_write(args[1], out)
	quit(0)


## port-177: the original's recorded calls of its walk class 90:9DED. JOB.json keys (mode "tile_calls"): gen (the
## scene_import.py output dir: scene_rom.bin holds bank $90's class table), calls (a JSON file
## {calls: [{index, w44, w4C, w50, class}]}: the direct-page words at the call and the A it returned). Each call
## runs `tile_class` on fresh memory holding just these words. OUT.json: calls, equal, unequal, rows [{index, got,
## want, stopped}], a row per unequal call.
func _run_tile_calls(job: Dictionary, out: Dictionary) -> void:
	var gen: String = str(job.gen)
	var man = JSON.parse_string(FileAccess.get_file_as_string(gen + "/scene_import.json"))
	var rec = JSON.parse_string(FileAccess.get_file_as_string(str(job.calls)))
	if typeof(man) != TYPE_DICTIONARY or typeof(rec) != TYPE_DICTIONARY:
		out["error"] = "scene_import.json or calls unreadable"
		return
	var blob := FileAccess.get_file_as_bytes(gen + "/scene_rom.bin")
	var banks := []
	for b in man.banks:
		banks.append(str(b).hex_to_int())
	var equal := 0
	var rows := []
	for c in rec.calls:
		var sc = SceneChangeScript.new()
		sc.setup(PackedByteArray(), blob, banks)
		sc.w16(0x44, int(c.w44))
		sc.w16(0x4C, int(c.w4C))
		sc.w16(0x50, int(c.w50))
		var got: int = sc.tile_class()
		if got == int(c["class"]) and sc.stopped == "":
			equal += 1
		else:
			rows.append({"index": int(c.index), "got": got, "want": int(c["class"]), "stopped": sc.stopped})
	out["calls"] = rec.calls.size()
	out["equal"] = equal
	out["unequal"] = rows.size()
	out["rows"] = rows


func _run_scenes(job: Dictionary, out: Dictionary) -> void:
	var gen: String = str(job.gen)
	var man = JSON.parse_string(FileAccess.get_file_as_string(gen + "/scene_import.json"))
	if typeof(man) != TYPE_DICTIONARY:
		out["error"] = "scene_import.json unreadable"
		return
	var blob := FileAccess.get_file_as_bytes(gen + "/scene_rom.bin")
	var banks := []
	for b in man.banks:
		banks.append(str(b).hex_to_int())
	var prog := {}
	var res = JSON.parse_string(FileAccess.get_file_as_string(str(job.program)))
	if typeof(res) == TYPE_DICTIONARY:
		for sp in res.get("spans", []):
			var hb: PackedByteArray = str(sp.hex).hex_decode()
			for k in range(hb.size()):
				prog[int(sp.start) + k] = hb[k]
	for p in job.get("patch", []):
		prog[int(p[0])] = int(p[1])
	var zones := {}
	for z in man.zones:
		var zi := {}
		for part in ["grid", "table", "alpha", "gamma"]:
			zi[part] = FileAccess.get_file_as_bytes(gen + "/zones/" + str(z) + "." + part + ".bin")
		zones[int(z)] = zi
	var f := FileAccess.open(str(job.images), FileAccess.READ)
	var fo := FileAccess.open(str(job.out_images), FileAccess.WRITE)
	if f == null or fo == null:
		out["error"] = "images unreadable"
		return
	var rows := []
	var i := 0
	for s in job.scenes:
		f.seek(i * 131072)
		i += 1
		var sc = SceneChangeScript.new()
		sc.setup(f.get_buffer(131072), blob, banks)
		sc.zone_images = zones
		sc.prog = prog
		sc.op22()
		fo.store_buffer(sc.ram)
		rows.append({"i": int(s.i), "stopped": sc.stopped, "todo": sc.todo_hits, "events": sc.events.size(),
			"zone": sc.r16(0x0ADB)})
	f.close()
	fo.close()
	out["scenes"] = rows


func _write(path: String, out: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()


func _selftests() -> Array:
	var r := []
	var sc = SceneChangeScript.new()
	sc.setup(PackedByteArray(), PackedByteArray(), [])
	sc.w16(0x1FFFF, 0x1234)
	r.append(["wrap16", sc.r8(0x1FFFF) == 0x34 and sc.r8(0) == 0x12])
	var sum: Array = sc.add16(0xFFFF, 0, 1)
	r.append(["adc16_carry", int(sum[0]) == 0 and int(sum[1]) == 1])
	# 8F:AA02 direction codes: (dx, dy) signed bytes -> 0 N .. E NW
	var dirs_ok: bool = sc.direction(0, 0xFF) == 0x00 and sc.direction(1, 0xFF) == 0x02 and sc.direction(1, 0) == 0x04 \
		and sc.direction(1, 1) == 0x06 and sc.direction(0, 1) == 0x08 and sc.direction(0xFF, 1) == 0x0A \
		and sc.direction(0xFF, 0) == 0x0C and sc.direction(0xFF, 0xFF) == 0x0E
	r.append(["direction_AA02", dirs_ok])
	r.append(["toward", sc._toward(3, 3) == 3 and sc._toward(3, 9) == 4 and sc._toward(9, 3) == 8])
	# 80:870C digits at dp $02.., $FF after them
	var n: int = sc.digits(407)
	r.append(["digits_870C", n == 3 and sc.r8(2) == 4 and sc.r8(3) == 0 and sc.r8(4) == 7 and sc.r8(5) == 0xFF])
	# 8C:D26B queue append: slot at $2F28+q, terminator after, q += 2
	sc.w16(0x86, 4)
	sc.queue_append(0x294B)
	r.append(["queue_append_D26B", sc.r16(0x2F2C) == 0x294B and sc.r16(0x2F2E) == 0 and sc.r16(0x86) == 6])
	# 8C:D2FD: first slot with state 0, pointer law: word ASL/LSR | $8000, bank = (b << 1 | word bit 15) + $93 + carry
	sc.w16(0x28FC + 3, 2)
	sc.w16(0x28FC + 0x4F + 3, 0)
	sc.w16(0x26, 0x8123)
	sc.w8(0x28, 0x01)
	var slot: int = sc.slot_alloc()
	r.append(["slot_alloc_D2FD", slot == 0x28FC + 0x4F and sc.r16(slot) == 0x8123 and sc.r8(slot + 2) == 0x96
		and sc.r16(slot + 3) == 2])
	# 8F:98C7: a sub-record back on the free list $3BC7
	sc.w16(0x3BC7, 0x00B2)
	var h: int = sc.sub_free(0x0059)
	r.append(["sub_free_98C7", h == 0xFFFF and sc.r16(0x3BC7) == 0x0059 and sc.r16(0x3BC9 + 0x0059) == 0x00B2])
	# 90:9E49 (class bit $40): the record word XOR the layer word dp $44 over bits $30; a match returns the
	# low nibble (no $2000 table read), a mismatch returns class 0
	sc.w16(0x50, 0x0045)
	sc.w16(0x44, 0x0000)
	r.append(["tile_class_40_match", sc.tile_class() == 0x0005])
	sc.w16(0x44, 0x0010)
	r.append(["tile_class_40_layer_mismatch_zero", sc.tile_class() == 0])
	sc.w16(0x50, 0x2041)
	sc.w16(0x44, 0x0000)
	r.append(["tile_class_40_no_2000_table", sc.tile_class() == 0x0001])
	# port-177: 90:9DFC's first rung (EOR $0300 clears bits $0F00): solid below the boy's slot, else the record word's
	# class; 90:9E58: a layer difference of $20 without $10 is solid
	sc.w16(0x50, 0x0305)
	sc.w16(0x44, 0x0000)
	sc.w16(0x4C, 0x3DE5)
	r.append(["tile_class_ladder_0300_solid", sc.tile_class() == 0x000F])
	sc.w16(0x4C, 0x4E89)
	r.append(["tile_class_ladder_0300_open", sc.tile_class() == 0x0005])
	sc.w16(0x50, 0x0021)
	r.append(["tile_class_9E58_20_solid", sc.tile_class() == 0x000F and sc.stopped == ""])
	# the VM hand-off: wram_image / wram_apply over the VM's bank-$7E view
	var vm = VmScript.new()
	vm.base_image = PackedByteArray([1, 2, 3])
	vm.wr8(1, 9)
	var img: PackedByteArray = vm.wram_image()
	img[2] = 7
	var changed: int = vm.wram_apply(img)
	r.append(["vm_wram_handoff", img.size() == 0x10000 and changed == 1 and vm.rd8(0) == 1 and vm.rd8(1) == 9
		and vm.rd8(2) == 7])
	# 8F:98E8 -> A6D4: the whole goal decision, including adjacent byte-wrap cells.
	for near in [false, true]:
		for cx in [0, 1, 2, 0xFF]:
			for cy in [0, 1, 2, 0xFF]:
				sc.setup(PackedByteArray(), PackedByteArray(), [])
				sc.w16(0x4E, 0)
				sc.w16(0x4C, 0x4000)
				sc.w16(0x4017, 0)
				sc.w16(0x4062, cx | (cy << 8))
				sc.w16(0x3BF9, 0)
				sc.w16(0x3BFA, 0)
				sc.w16(0x3C12, 0x1000 if near else 0)
				sc.track_restart()
				var reached: bool = ((cx + 1) & 0xFF) < 3 and ((cy + 1) & 0xFF) < 3 if near else cx == 0 and cy == 0
				r.append(["track_goal_%s_%02X_%02X" % [str(near), cx, cy],
					sc.stopped == "" and (sc.r16(0x3C12) & 0x30) == (0x30 if reached else 0)])
	for near in [false, true]:
		for same_class in [false, true]:
			sc.setup(PackedByteArray(), PackedByteArray(), [])
			sc.w16(0x4E, 0x24)
			sc.w16(0x4C, 0x4100)
			sc.w16(0x4117, (7 if same_class else 8) << 8)
			sc.w16(0x4162, 0x21FF)
			sc.w16(0x3BF9 + 0x24, 0x21FF)
			sc.w8(0x3BFB + 0x24, 7)
			sc.w16(0x3C12 + 0x24, 0x1000 if near else 0)
			sc.track_restart()
			r.append(["track_goal_class_%s_%s" % [str(near), str(same_class)],
				sc.stopped.is_empty() and (sc.r16(0x3C12 + 0x24) & 0x30) == (0x30 if near or same_class else 0)])
	return r
