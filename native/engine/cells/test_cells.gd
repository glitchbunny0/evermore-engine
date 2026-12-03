## test_cells.gd — headless job runner and self-tests for native/engine/cells (mission port-014).
##
## usage: godot --headless --path native --script res://engine/cells/test_cells.gd -- JOB.json OUT.json
##
## JOB.json keys:
##   resource     path of the cells resource (title_cells.json, written by native/importer/title_cells.py)
##   events       [[frame, list, raw_limit], ...] the director's cell-list limit events in frame order
##   scan_frames  [frame, ...] the frames a scan pass runs on (ascending)
##   run_to       optional: stop after the pass of this frame (default: the last scan frame)
##   state_words  optional: [2256 ints] to seed the state cells with (the second-method control)
## OUT.json keys: selftests, edits (every edit {"vram_word","value","visible_frame","frame","list"}),
##   calls [[frame, list, record], ...], totals, counts.
extends SceneTree

const CellsScript = preload("res://engine/cells/cells.gd")
const EMPTY_WORD: int = 0xE800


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
		quit(2)
		return
	_run_job(job, out)
	_write(args[1], out)
	quit(0)


func _run_job(job, out: Dictionary) -> void:
	var cells = CellsScript.new()
	if not cells.load(job["resource"]):
		out["error"] = "resource load failed"
		return
	if job.has("state_words"):
		var sw: PackedInt32Array = PackedInt32Array(job["state_words"])
		if sw.size() == cells.state.size():
			cells.state = sw
	var events: Array = job.get("events", [])
	var scans: Array = job.get("scan_frames", [])
	var run_to: int = int(job.get("run_to", scans[scans.size() - 1] if scans.size() else 0))
	var edits: Array = []
	var calls: Array = []
	var ei := 0
	for frame in scans:
		if int(frame) > run_to:
			break
		while ei < events.size() and int(events[ei][0]) <= int(frame):
			cells.on_limit(int(events[ei][1]), int(events[ei][2]))
			ei += 1
		cells.last_call = [-1, -1]
		var got: Array = cells.scan_pass(int(frame))
		if cells.last_call[0] >= 0:
			calls.push_back([int(frame), cells.last_call[0], cells.last_call[1]])
			for e in got:
				edits.push_back({"vram_word": e["vram_word"], "value": e["value"],
					"visible_frame": e["visible_frame"], "frame": int(frame),
					"list": cells.last_call[0]})
	var step_frames := {}
	var change_frames := {}
	var last_change := -1
	for e in edits:
		step_frames[int(e["frame"])] = true
		if not change_frames.has(int(e["visible_frame"])):
			change_frames[int(e["visible_frame"])] = true
			if int(e["visible_frame"]) > last_change:
				last_change = int(e["visible_frame"])
	var list_setups := {}
	var list_steps := {}
	for c in calls:
		list_setups[int(c[1])] = int(list_setups.get(int(c[1]), 0)) + 1
	for e in edits:
		list_steps[int(e["list"])] = int(list_steps.get(int(e["list"]), 0)) + 1
	out["edits"] = edits
	out["trace"] = cells.trace
	out["calls"] = calls
	out["totals"] = {
		"setups": calls.size(),
		"steps": edits.size(),
		"step_frames": step_frames.keys().size(),
		"map_change_frames": change_frames.keys().size(),
		"last_map_change": last_change,
		"list_setups": list_setups,
		"list_steps": list_steps,
	}
	out["counts"] = {"steps_run": cells.steps_run, "calls_run": cells.calls_run}
	out["map"] = {}
	var keys: Array = cells.overlay.keys()
	keys.sort()
	for k in keys:
		out["map"][str(k)] = int(cells.overlay[k])


func _write(path: String, out: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "\t", false))


# ---- self-tests (synthetic; no ROM bytes anywhere) -------------------------------------------

func _selftests() -> Dictionary:
	var res := {}
	res["walk_law"] = _test_walk()
	res["xor_step_and_sentinel"] = _test_sentinel()
	res["dest_law"] = _test_dest()
	res["machine"] = _test_machine()
	res["limit_clamp_and_flag"] = _test_limit()
	res["visible_delay"] = _test_delay()
	return res


func _synth_resource() -> Dictionary:
	# one list, two records; table words 0x1110 + offset, EMPTY_WORD at offsets 8 and 9 (0x11A8, 0x11AA)
	var state0 := []
	state0.resize(48 * 8)
	for i in range(state0.size()):
		state0[i] = 0x11A0
	var table := PackedByteArray()
	table.resize(0x800)
	for k in range(0, 0x800, 2):
		var w := 0x1110 + k
		table[k] = w & 0xFF
		table[k + 1] = w >> 8
	var e := EMPTY_WORD
	table[8] = e & 0xFF
	table[9] = e >> 8
	table[10] = 0x22
	table[11] = 0x04
	# record 0: 2x2 rectangle at (2,1), mask 0x0F, four words 0x0200 (state 0x11A0 -> 0x13A0, in table)
	# record 1: 1x1 at (5,2), word 0x0008 (state 0x11A0 -> 0x11A8 = the EMPTY cell)
	return {
		"schema": "title-cells/1", "state0_words": state0,
		"table_bytes": _hex(table), "lists": [
			{"nrecords": 2, "records": [
				{"x1": 2, "y1": 1, "w": 2, "h": 2,
					"stream": _hex(PackedByteArray([0x0F, 0x00, 0x02, 0x00, 0x02, 0x00, 0x02, 0x00, 0x02]))},
				{"x1": 5, "y1": 2, "w": 1, "h": 1, "stream": _hex(PackedByteArray([0x01, 0x08, 0x00]))},
			]},
		], "constants": {"stride": 48, "grid_w": 48, "grid_h": 32, "list_count": 1,
			"table_base": 0x11A0, "win2_offset": 0x400, "win2_value_mask": 0x0800,
			"setup_return_byte": 1, "visible_delay": 2},
	}


func _hex(b: PackedByteArray) -> String:
	var s := ""
	for i in range(b.size()):
		s += "%02x" % b[i]
	return s


func _synth_cells() -> Array:
	var path := OS.get_user_data_dir() + "/synth-cells-title-cells.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(_synth_resource()))
	f.close()
	var c = CellsScript.new()
	c.load(path)
	return [c, path]


func _test_walk() -> Dictionary:
	var cx = _synth_cells()
	var c = cx[0]
	var edits: Array = c.scan_pass(100)             # flags start 0xFF: no call
	var ok1 := edits.is_empty()
	c.on_limit(0, 2)                                 # clamp to 2 records; counter 0 != 2 -> flag 0
	var got: Array = c.scan_pass(101)
	var dests := []
	for e in got:
		dests.push_back(e["vram_word"])
	var vals := []
	for e in got:
		vals.push_back(e["value"])
	# cells sit on rows 1..2 (dest < 0xA0): block $0400, dest + 0x400, word from column 1
	# (new state 0x13A0 | 2 -> table offset 0x202 -> word 0x1110 + 0x202 = 0x1312)
	return {"no_call_without_limit": ok1, "four_steps": got.size() == 4,
		"row_major_dests": dests == [0x422, 0x423, 0x442, 0x443],
		"column1_word_value": vals.size() == 4 and vals[0] == 0x1312}


func _test_sentinel() -> Dictionary:
	# the block split: a cell on rows 0..4 (dest < 0xA0) writes block $0400 with the column-1
	# word; a cell on row 5+ (dest >= 0xA0) writes block $0000 with the column-0 word even when
	# that word is the empty word 0xE800
	var cx = _synth_cells()
	var c = cx[0]
	c.counters[0] = 2
	c.limits[0] = 0                                  # c > l: decrement first -> record 1 runs
	c.flags[0] = 0
	var rec1 = c.records[0][1]
	rec1["stream"] = PackedByteArray([0x01, 0x08, 0x00])   # word 0x0008 -> new state 0x11A8
	rec1["x1"] = 5
	rec1["y1"] = 2                                   # dest 0x45 < 0xA0: block $0400 path
	var got: Array = c.scan_pass(200)
	var ok := got.size() == 1
	var val: int = int(got[0]["value"]) if ok else -1
	var vw: int = int(got[0]["vram_word"]) if ok else -1
	# column-1 word at (0x11A8 | 2) - 0x11A0 = 10 -> 0x0422; dest 0x45 + 0x400 = 0x445
	var split_ok := ok and val == 0x0422 and vw == 0x445
	# now the same state on row 5 (dest 0xA5 >= 0xA0): the column-0 word 0xE800 is stored as-is
	var c2 = CellsScript.new()
	c2.load(cx[1])
	c2.counters[0] = 2
	c2.limits[0] = 0
	c2.flags[0] = 0
	var r1 = c2.records[0][1]
	r1["stream"] = PackedByteArray([0x01, 0x08, 0x00])
	r1["x1"] = 5
	r1["y1"] = 5
	var got2: Array = c2.scan_pass(201)
	var val2: int = int(got2[0]["value"]) if got2.size() == 1 else -1
	var vw2: int = int(got2[0]["vram_word"]) if got2.size() == 1 else -1
	return {"steps": ok, "block0404_column1": split_ok,
		"block0000_column0": got2.size() == 1 and val2 == EMPTY_WORD and vw2 == 0xA5,
		"value": val, "vram_word": vw}


func _test_dest() -> Dictionary:
	var cx = _synth_cells()
	var c = cx[0]
	var ok := true
	for pair in [[0, 0x00], [47, 0x0F], [48, 0x20], [47 + 48, 0x2F], [47 + 48 * 31, 0x3EF], [48 * 32 + 1, 0x01]]:
		if c._dest(int(pair[0])) != int(pair[1]):
			ok = false
	return {"mask_law": ok}


func _test_machine() -> Dictionary:
	var cx = _synth_cells()
	var c = cx[0]
	c.on_limit(0, 2)                                 # flag 0 (counter 0 != 2)
	var a: Array = c.scan_pass(1)                    # flag 0 -> call, c<2: rec 0, counter -> 1
	var flag_after: int = c.flags[0]                 # counter 1 != 2 -> return byte 1
	var b2: Array = c.scan_pass(2)                   # flag 1 -> decrement to 0 -> call rec 1, counter -> 2
	var counter_now: int = c.counters[0]
	var d3: Array = c.scan_pass(3)                   # flag 0xFF (2 == 2) -> no call
	return {"first_call_rec0": a.size() == 4, "flag_return_byte": flag_after == 1,
		"countdown_calls_next_pass": b2.size() == 1, "counter_reached_limit": counter_now == 2,
		"stop_at_limit": d3.is_empty() and c.flags[0] == 0xFF}


func _test_limit() -> Dictionary:
	var cx = _synth_cells()
	var c = cx[0]
	c.on_limit(0, 99)                                # clamps to 2 records; counter 0 != 2 -> flag 0
	var f1: int = c.flags[0]
	var lim: int = c.limits[0]
	c.counters[0] = 2
	c.on_limit(0, 99)                                # counter == clamped limit -> flag 0xFF
	var f2: int = c.flags[0]
	return {"clamp": lim == 2, "flag_zero": f1 == 0, "flag_ff_at_counter": f2 == 0xFF}


func _test_delay() -> Dictionary:
	var cx = _synth_cells()
	var c = cx[0]
	c.on_limit(0, 1)
	var got: Array = c.scan_pass(1000)
	var ok := got.size() > 0 and int(got[0]["visible_frame"]) == 1002
	return {"delay_two": ok}
