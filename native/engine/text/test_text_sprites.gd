## test_text_sprites.gd — headless job runner and self-tests for native/engine/text/text_sprites.gd
## (mission port-011).
##
## usage: godot --headless --path native --script res://engine/text/test_text_sprites.gd -- JOB.json OUT.json
##
## JOB.json keys (all optional except resource):
##   resource   path of title_text.json (the importer output, or a private copy of it)
##   seed       the window-start state: {obj: {frame, x, y, T, w, f18, depth, f10, f12, alt}, cam: [cx, cy],
##              cell_241f, cell_23c1, cell_23c5, budget,
##              cache16: {loaded: [id...], next: [...], prev: [...], head, cursor},
##              cache8:  {loaded: [id...], next: [...], prev: [...], head, cursor}}
##   frames     [{f, pass: 0/1, events: [[name, args], ...]}, ...]: the window's frames in order; the events
##              of a frame are delivered before its pass
##   emit       a direct emit probe: {frame: "PPPP", x, y, attr} -> the entries stored after it
## OUT.json keys: selftests [[name, pass]], errors, frames [{f, pass, entries, loads, shadow}], emit.
## Entry rows are dictionaries in obj_layer.md's shape: x, y, tile, pal, prio, hflip, vflip, large.
extends SceneTree

const NativeTextSprites = preload("res://engine/text/text_sprites.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		print("usage: test_text_sprites.gd -- JOB.json OUT.json")
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(String(args[0])))
	var out := run(job)
	var f := FileAccess.open(String(args[1]), FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "\t", false) + "\n")
	f.close()
	var bad := 0
	for t in out["selftests"]:
		if not t[1]:
			bad += 1
	quit(1 if bad or not out["errors"].is_empty() else 0)


func run(job) -> Dictionary:
	var eng := NativeTextSprites.new()
	var res_path := String(job.get("resource", ""))
	if res_path != "":
		eng.load_resource(res_path)
	if job.has("seed"):
		eng.load_seed(job["seed"])
	var out := {"selftests": [], "errors": eng.errors.duplicate(), "frames": []}
	for fr in job.get("frames", []):
		for ev in fr.get("events", []):
			eng.on_event(String(ev[0]), ev[1])
		var row := {"f": int(fr.get("f", 0)), "pass": int(fr.get("pass", 0))}
		if fr.get("pass", 0):
			eng.run_pass()
		row["entries"] = _rows(eng.sprite_entries())
		row["loads"] = eng.tile_loads().duplicate()
		row["shadow"] = eng.shadow_hex()
		row["d3"] = eng.d3
		row["prev_end"] = eng.prev_end
		row["frame"] = String(eng.obj.frame)
		row["objy"] = int(eng.obj.y)
		out["frames"].append(row)
	if job.has("emit"):
		var e0 = job["emit"]
		var before := eng.errors.size()
		eng._emit_frame({"x": int(e0["x"]), "y": int(e0["y"]), "attr": int(e0["attr"]),
						"frame": String(e0["frame"])})
		out["emit"] = _rows(eng.sprite_entries())
		if eng.errors.size() > before:
			out["errors"].append_array(eng.errors.slice(before, eng.errors.size()))
	out["selftests"] = selftests(eng, job)
	return out


static func _rows(entries: Array) -> Array:
	var out := []
	for e in entries:
		out.append({"x": e.x, "y": e.y, "tile": e.tile, "pal": e.pal, "prio": e.prio,
					"hflip": e.hflip, "vflip": e.vflip, "large": e.large})
	return out


# ----------------------------------------------------------------------- self-tests (hand cases)

func selftests(eng, job) -> Array:
	var t: Array = []
	_reset(eng, job)
	# the allocator: the observed object (T 0x1010, +18 0x10, w 0x0A, camera 0x200/0) at (0x280, 0x70)
	eng.obj.frame = "0000"
	var rec = eng._request()
	t.append(["allocator_empty_frame_drops", rec.is_empty()])
	eng.obj.frame = eng.chain[1]
	eng.obj.w = 0x0A
	rec = eng._request()
	t.append(["allocator_attr", int(rec.get("attr", -1)) == 0xCC3A])
	t.append(["allocator_xy", int(rec.get("x", -1)) == 0x80 and int(rec.get("y", -1)) == 0x70])
	t.append(["allocator_prio", int(rec.get("prio", -1)) == 0x0170])
	eng.obj.y = 0x200
	t.append(["allocator_range_drop", eng._request().is_empty()])
	eng.obj.y = 0x70
	eng.obj.f12 = 0x8000
	t.append(["writer_hidden_drop", eng._request().is_empty()])
	eng.obj.f12 = 0
	# the whole-frame precheck: the text frame below the screen emits nothing; on screen it stores all
	eng.d3 = 0
	eng.hi_byte = 0x1FF
	eng.hi_bits = 0x40
	eng._emit_frame({"x": 0x80, "y": 0x100, "attr": 0xCC3A, "frame": eng.chain[1]})
	t.append(["precheck_below_screen", eng.d3 == 0])
	eng._emit_frame({"x": 0x80, "y": 0x70, "attr": 0xCC3A, "frame": eng.chain[1]})
	var want = 4 * eng.frames[eng.chain[1]]["entries"].size()
	t.append(["emit_stores_all_entries", eng.d3 == want])
	var ents = eng.sprite_entries()
	t.append(["entries_count", ents.size() * 4 == want])
	var all_large := true
	var pal_ok := true
	for e in ents:
		if e.large != 1:
			all_large = false
		if e.pal != 5 or e.prio != 3:
			pal_ok = false
	t.append(["entries_all_16x16", ents.size() == 0 or all_large])
	t.append(["entries_pal5_prio3", ents.size() == 0 or pal_ok])
	# the hide fill: a smaller pass after a bigger one hides the dropped tail (the whole entry)
	eng._pass_end()
	eng.d3 = 0
	eng.hi_byte = 0x1FF
	eng.hi_bits = 0x40
	eng.budget = eng.budget_refill
	eng._emit_frame({"x": 0x80, "y": 0x70, "attr": 0xCC3A, "frame": eng.chain[7]})
	eng._pass_end()
	var n_small = eng.sprite_entries().size()
	t.append(["hide_fill_drops_tail", n_small < ents.size()])
	eng._pass_end()
	t.append(["hide_fill_stable", eng.sprite_entries().size() == n_small])
	# a dropped slot's whole entry goes to the fill (the oracle holds E0,E0,E0,E0 after the f2039 clear)
	t.append(["hide_fill_whole_entry", n_small == eng.frames[eng.chain[7]]["entries"].size()
	                                and eng.shadow[16] == 0xE0 and eng.shadow[19] == 0xE0])
	# the cache: a cold frame loads its tiles; the same frame again hits and loads nothing
	_reset(eng, job)
	eng.d3 = 0
	eng.hi_byte = 0x1FF
	eng.hi_bits = 0x40
	eng._emit_frame({"x": 0x80, "y": 0x70, "attr": 0xCC3A, "frame": eng.chain[1]})
	var l1 = eng.loads.size()
	eng._pass_end()
	eng.d3 = 0
	eng.hi_byte = 0x1FF
	eng.hi_bits = 0x40
	eng._emit_frame({"x": 0x80, "y": 0x70, "attr": 0xCC3A, "frame": eng.chain[1]})
	t.append(["cache_cold_loads", l1 > 0])
	t.append(["cache_warm_hits", eng.loads.size() == l1])
	# the gate machine: sel 0 restarts at chain[0] and consumes the pass's unit; the next pass advances;
	# sel 6 parks after one more unit; a parked object keeps requesting its last frame
	_reset(eng, job)
	eng.on_event("object_gate_pass", [0x3E73, 0, 390])
	t.append(["gate0_sets_chain0", eng.obj.frame == eng.chain[0]])
	eng.run_pass()
	t.append(["gate0_consumes_the_unit", eng.obj.frame == eng.chain[0]])
	eng.run_pass()
	t.append(["chain_advances", eng.obj.frame == eng.chain[1]])
	eng.on_event("object_gate_pass", [0x3E73, 6, 390])
	eng.run_pass()
	t.append(["gate6_parks_after_one_unit", eng.obj.frame == eng.chain[2]])
	var parked_frame = eng.obj.frame
	eng.run_pass()
	t.append(["parked_keeps_requesting", eng.obj.frame == parked_frame])
	eng.on_event("object_position_call", [0x3E73, 0x280, 0x90])
	t.append(["position_call_moves", eng.obj.x == 0x280 and eng.obj.y == 0x90])
	# sel 8 free-runs to the chain end
	_reset(eng, job)
	eng.on_event("object_gate_pass", [0x3E73, 0, 390])
	eng.on_event("object_gate_pass", [0x3E73, 8, 390])
	for i in range(9):
		eng.run_pass()
	t.append(["gate8_runs_the_chain", eng.obj.frame == eng.chain[7]])
	return t


func _reset(eng, job) -> void:
	eng.obj.frame = "0000"
	eng.obj.x = 0x280
	eng.obj.y = 0x70
	eng.obj.f12 = 0
	eng.running = false
	eng.park_pending = false
	eng.chain_idx = 0
	eng.d3 = 0
	eng.prev_end = 0
	eng.hi_byte = 0x1FF
	eng.hi_bits = 0x40
	eng.shadow.fill(0)
	if job != null and job.has("seed"):
		eng.load_seed(job["seed"])
	eng.obj.frame = "0000"
	eng.obj.x = 0x280
	eng.obj.y = 0x70
