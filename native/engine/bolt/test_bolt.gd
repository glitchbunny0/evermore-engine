## test_bolt.gd — headless job runner and self-tests for native/engine/bolt/bolt.gd (mission port-010).
##
## usage: godot --headless --path native --script res://engine/bolt/test_bolt.gd -- JOB.json OUT.json
##
## JOB.json keys (all optional except resource):
##   resource      path of title_bolt.json (importer output, or a private copy of it)
##   first_slot    pool cursor before the first spawn (default 0)
##   passes        [{spawns: [{x, y, tx, ty, life, pal}], cam: [cx, cy]}, ...]: logic passes run in order
##   draws         [{state: [w0, w1, w2, w3], carry: c}, ...]: the logged draws in call order; each value is
##                 rng.gd step_words(state, carry)[0]. Consumed across passes by the walks.
##   grid          [[dx, dy], ...]: direction(dx, dy) -> [angle, d12, d14]
##   step_cases    [[x, y, tx, ty, draw], ...]: one walk step each with the fixed draw value
##   play          {seed: [w0..w3], passes: [...same as passes...]}: the same passes drawing from the port's RNG
## OUT.json keys: selftests [[name, pass]], errors, passes [{entries, draws, bolts, steps}], draws_consumed,
##   carry_mismatches, starved, grid, step_cases, play.
## Entry rows are [x, y, tile, palette, priority, hflip, vflip, size]; step rows are [x, y, angle, d12, d14, k, draw].
extends SceneTree

const NativeRng = preload("res://engine/rng.gd")
const NativeBolt = preload("res://engine/bolt/bolt.gd")


class LoggedDraws extends RefCounted:
	var recs: Array = []
	var pos := 0
	var carry_mismatches := 0
	var starved := 0

	func draw(carry: int) -> int:
		if pos >= recs.size():
			starved += 1
			return 0
		var r = recs[pos]
		pos += 1
		if int(r.carry) != carry:
			carry_mismatches += 1
		var words := PackedInt32Array()
		for w in r.state:
			words.append(int(w))
		return NativeRng.step_words(words, int(r.carry))[0]


class FixedDraw extends RefCounted:
	var value := 0

	func draw(_carry: int) -> int:
		return value


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: -- JOB.json OUT.json")
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if typeof(job) != TYPE_DICTIONARY:
		printerr("job unreadable: " + args[0])
		quit(2)
		return
	var out := {}
	var bolt := NativeBolt.new()
	var why := bolt.load_resource(str(job.get("resource", "")))
	if why != "":
		out["error"] = "resource refused: " + why
		_write(args[1], out)
		quit(3)
		return
	out["selftests"] = _selftests(bolt)
	if job.has("passes"):
		var src := LoggedDraws.new()
		src.recs = job.get("draws", [])
		bolt.reset_pool(int(job.get("first_slot", 0)))
		out["passes"] = _run(bolt, job.passes, src)
		out["draws_consumed"] = src.pos
		out["carry_mismatches"] = src.carry_mismatches
		out["starved"] = src.starved
	if job.has("grid"):
		var g := []
		for p in job.grid:
			var r := bolt.direction(int(p[0]), int(p[1]))
			g.append(r)
		out["grid"] = g
	if job.has("step_cases"):
		var rows := []
		var fx := FixedDraw.new()
		for c in job.step_cases:
			fx.value = int(c[4])
			var st := bolt.walk_step(int(c[0]), int(c[1]), int(c[2]), int(c[3]), fx)
			if st.go:
				rows.append([1, int(st.k), int(st.angle), int(st.d12), int(st.d14), int(st.dx), int(st.dy)])
			else:
				rows.append([0, -1, int(st.angle), int(st.d12), int(st.d14), 0, 0])
		out["step_cases"] = rows
	if job.has("play"):
		var pb := NativeBolt.new()
		pb.load_resource(str(job.resource))
		var pl := RngPlay.new()
		var words := PackedInt32Array()
		for w in job.play.seed:
			words.append(int(w))
		pl.rng.set_words(words)
		pb.reset_pool(int(job.get("first_slot", 0)))
		out["play"] = {"passes": _run(pb, job.play.passes, pl), "draws": pl.taken}
	out["errors"] = bolt.errors
	_write(args[1], out)
	quit(0)


class RngPlay extends RefCounted:
	var rng = NativeRng.new()
	var taken := 0

	func draw(carry: int) -> int:
		taken += 1
		return rng.step(carry)


func _run(bolt, passes: Array, src) -> Array:
	var res := []
	for p in passes:
		var cam = p.get("cam", [0, 0])
		bolt.cam_x = int(cam[0])
		bolt.cam_y = int(cam[1])
		var r: Dictionary = bolt.run_pass(p.get("spawns", []), src)
		var ents := []
		for e in r.entries:
			ents.append([e.x, e.y, e.tile, e.palette, e.priority, e.hflip, e.vflip, e.size])
		var steps := []
		for s in r.steps:
			steps.append([s.x, s.y, s.angle, s.d12, s.d14, s.k, s.draw])
		res.append({"entries": ents, "draws": r.draws, "bolts": r.bolts, "steps": steps, "slots": r.slots})
	return res


func _selftests(bolt) -> Array:
	var t := []
	t.append(["direction east", bolt.direction(10, 0)[0] == bolt.tangent(0)])
	t.append(["direction south is 0x40", bolt.direction(0, 10)[0] == 0x40])
	t.append(["direction west is 0x80", bolt.direction(0xFFF6, 0)[0] == 0x80])
	t.append(["direction north is 0xFFC0", bolt.direction(0, 0xFFF6)[0] == 0xFFC0])
	t.append(["abs offsets", bolt.direction(0xFFF6, 0xFFEC).slice(1) == [10, 20]])
	t.append(["divisor zero index", NativeBolt.quotient(5, 0x100) == 0xFFFF])
	t.append(["stop below distance", not bolt.walk_step(0, 0, 11, 0, FixedDraw.new()).go])
	var fx := FixedDraw.new()
	t.append(["step at distance", bolt.walk_step(0, 0, 12, 0, fx).go])
	# play determinism: same seed, same entries
	var seed := PackedInt32Array([0x1234, 0x5678, 0x9ABC, 0xDEF0])
	var a := _play_once(bolt, seed)
	var b := _play_once(bolt, seed)
	t.append(["play deterministic", a == b and a.size() > 0])
	return t


func _play_once(bolt, seed: PackedInt32Array) -> Array:
	var pb := NativeBolt.new()
	pb.dir_table = bolt.dir_table
	pb.div0_byte = bolt.div0_byte
	pb.records = bolt.records
	pb.frames = bolt.frames
	pb.stop_distance = bolt.stop_distance
	pb.draw_mask = bolt.draw_mask
	pb.jitter_offset = bolt.jitter_offset
	pb.direction_mask = bolt.direction_mask
	pb.attr_mask = bolt.attr_mask
	pb.clip_x_min = bolt.clip_x_min
	pb.clip_x_max = bolt.clip_x_max
	pb.clip_y_min = bolt.clip_y_min
	pb.clip_y_max = bolt.clip_y_max
	var pl := RngPlay.new()
	pl.rng.set_words(seed)
	pb.cam_x = 0x200
	var r := pb.run_pass([{"x": 0x27C, "y": 0x78, "tx": 0x2C2, "ty": 0xA0, "life": 1, "pal": 8}], pl)
	return r.entries


func _write(path: String, obj: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(obj))
	f.close()
