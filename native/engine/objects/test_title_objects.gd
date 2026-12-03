## test_title_objects.gd — headless job runner for native/engine/objects/title_objects.gd (mission port-018).
##
## usage: godot --headless --path native --script res://engine/objects/test_title_objects.gd -- JOB.json OUT.json
##
## JOB.json keys:
##   gen_dir    the gen root (18-objects, 10-bolt, 15-title-state, 20-intro resources)
##   tape       path of the session's tape (poweron-tape/1: schedule and draws)
##   title_log  path of the runner's title log (poweron-title-events/1, written from that tape)
##   f_lo, f_hi the frames whose outputs are written
##   watch      optional [frame, ...]: snapshot_state() after on_frame(frame) (diagnostics)
## The frames 1..f_hi run in order: the log's events of frame f (in log order), then on_frame(f, vm, obj, draw).
## draw(site, carry) returns the tape's next draw of `site` (the tape's draws in play order, per site).
## OUT.json keys: errors, frames [{f, e: [[x, y, tile, pal, prio, hflip, vflip, large] x128], c: [[tile, hex]]}],
##   diag (passes, per_pass), states {frame: snapshot}, selftests.
extends SceneTree

const TitleObjectsScript = preload("res://engine/objects/title_objects.gd")

var _draws: Array = []
var _cur := {}


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: -- JOB.json OUT.json")
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(String(args[0])))
	var out := {"errors": [], "frames": [], "selftests": _selftests()}
	if typeof(job) != TYPE_DICTIONARY:
		out.errors.append("job unreadable")
	else:
		_run(job, out)
	var f := FileAccess.open(String(args[1]), FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	quit(0 if out.errors.is_empty() else 1)


func _draw(site: int, carry: int) -> int:
	var i: int = _cur.get(site, 0)
	while i < _draws.size() and int(_draws[i][0]) != site:
		i += 1
	if i >= _draws.size():
		_cur[site] = i
		return 0
	_cur[site] = i + 1
	return int(_draws[i][1])


func _run(job: Dictionary, out: Dictionary) -> void:
	var t = JSON.parse_string(FileAccess.get_file_as_string(str(job.tape)))
	if typeof(t) != TYPE_DICTIONARY:
		out.errors.append("tape unreadable")
		return
	_draws = t.draws
	var sched: Array = t.schedule
	var evs := {}
	var fh := FileAccess.open(str(job.title_log), FileAccess.READ)
	if fh == null:
		out.errors.append("title log unreadable")
		return
	while not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		var r = JSON.parse_string(line)
		if typeof(r) == TYPE_ARRAY and r.size() >= 4 and str(r[0]) == "ev":
			var fr := int(r[1])
			if not evs.has(fr):
				evs[fr] = []
			evs[fr].append([str(r[2]), r[3]])
	var to = TitleObjectsScript.new()
	if not to.load_resources(str(job.gen_dir)):
		out.errors.append_array(to.errors)
		return
	to.runner.ignore_tick_end = bool(job.get("ignore_tick_end", false))
	var f_lo := int(job.f_lo)
	var f_hi := int(job.f_hi)
	var dcall := Callable(self, "_draw")
	var watch := {}
	for w in job.get("watch", []):
		watch[int(w)] = true
	var states := {}
	for f in range(1, f_hi + 1):
		for e in evs.get(f, []):
			var a: Array = []
			for v in e[1]:
				a.append(int(v) if typeof(v) == TYPE_FLOAT else v)
			to.on_event(f, e[0], a)
		var row: Array = sched[f - 1] if f - 1 < sched.size() else [0, 0]
		to.on_frame(f, int(row[0]) == 1, int(row[1]) == 1, dcall)
		if watch.has(f):
			states[str(f)] = to.snapshot_state()
	for f in range(f_lo, f_hi + 1):
		var ents := []
		for e in to.oam_entries(f):
			ents.append([e.x, e.y, e.tile, e.pal, e.prio, e.hflip, e.vflip, e.large])
		var cw := []
		for c in to.char_writes(f):
			cw.append([c[0], (c[1] as PackedByteArray).hex_encode()])
		out.frames.append({"f": f, "e": ents, "c": cw})
	out["diag"] = to.diag
	out["states"] = states
	out.errors.append_array(to.errors)
	out.errors.append_array(to.bolt.errors)


func _selftests() -> Array:
	var r := []
	var to = TitleObjectsScript.new()
	# the cache init: the free list in slot order, empty maps
	r.append(["c16_free_list_in_slot_order", to.c16_next[0] == 1 and to.c16_next[0x5F] == 0x60 and to.c16_prev[0] == 0x60])
	r.append(["c8_free_list_in_slot_order", to.c8_next[0] == 1 and to.c8_next[0x7F] == 0x80 and to.c8_prev[0] == 0x80])
	r.append(["shadow_starts_all_hidden", to.shadow.count(0xE0) == 0x220])
	return r
