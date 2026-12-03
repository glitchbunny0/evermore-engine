## Replay of the entity update loop 8F:97C8 (mission port-036) on the original's recorded calls.
## Usage: -- JOB.json OUT.json. JOB: records (loop.jsonl or units.jsonl from entity_loop_check capture), kind
## ("composed": every call of 8F:97C8 through system.gd with its whole subtree native; "unit": each recorded call of
## a transcribed routine from its own entry state), rom (the gated ROM path). Each call runs from its recorded entry
## registers and read set (a read outside it is an error by name); compared: the registers handed back (A X Y, carry,
## S), the written WRAM cells (set and values, stack scratch below the entry S excluded), the I/O stores, the named
## events (RNG draw sites, sound senders) and the frame polls consumed. All recorded content stays private.
extends SceneTree
const Loop = preload("res://checks/cpu/loop_cpu.gd")   # port-079: loop.gd + the harness register file
const System = preload("res://engine/entity_loop/system.gd")

# Outputs consumed outside this fence. All other exit-register differences are diagnostic only.
const LIVE_OUTPUTS := {
	"8F9E54": ["c"], "8F9EB6": ["c"], "8F9E74": ["c"],
	"8FA914": ["a"], "8FA92E": ["a"], "8FA94A": ["a"], "8FA962": ["a"],
	"8F98C7": ["a"], "8FAA02": ["a"], "8FA784": [], "8F97C8": ["c", "v"], "808F84": ["c"], "8FA47B": ["v"], "8FA725": ["v"],
}

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if job == null:
		quit(3)
		return
	quit(replay(job, args[1]))


# port-077: the test-side adapter of the unit replay. The routine-table entries only the unit replay enters run
# here on the recorded registers (moved unchanged from engine/entity_loop/loop.gd and engine/entity/path.gd):
# each maps the recorded entry registers to the readable routine's arguments and its results onto the recorded
# exit registers.
class ObjLoopUnitHost extends Loop:
	const UNIT_ENTRIES := {
		0x8F97C8: "f_8F97C8",
		0x808F84: "f_808F84",
		0x8F9A77: "f_8F9A77",
		0x8FA47B: "f_8FA47B",
		0x8F9E54: "f_8F9E54",
		0x8F9EB6: "f_8F9EB6",
		0x8FA409: "f_8FA409",
		0x8FA725: "f_8FA725",
		0x8FA914: "f_8FA914",
		0x8FA92E: "f_8FA92E",
		0x8FA94A: "f_8FA94A",
		0x8FA962: "f_8FA962",
		0x8F9E74: "f_8F9E74",
	}

	func run_loop_routine(addr: int) -> void:
		if UNIT_ENTRIES.has(addr):
			call(UNIT_ENTRIES[addr])
		else:
			super.run_loop_routine(addr)

	# seam (adapted from loop.gd f_8F97C8, port-079): the system entry from the recorded registers: the overflow in
	# from V, the named outcome back into C and V, then the RTL.
	func f_8F97C8() -> void:
		var outcome: Dictionary = update_entities(V)
		C = bool(outcome.last_test)
		V = bool(outcome.overflow)
		rtl()

	# seam: the loop tail as a replay entry: the carry in is the comparison before it; the carry out is live as above.
	func f_808F84() -> void:
		C = reset_free_lists(C)
		rtl()

	# seam: phase-handler replay entry; no exit value is live.
	func f_8F9A77() -> void:
		run_turn_phase()
		rtl()

	# seam: phase-handler replay entry; no exit value is live.
	func f_8FA47B() -> void:
		V = run_planner(V)
		rtl()

	# seam: unit replay observes only the successful-segment result.
	func f_8F9E54() -> void:
		C = segment_walkable()
		rtl()

	# seam: unit replay supplies count and direction in the legacy packed word.
	func f_8F9EB6() -> void:
		C = walk_steps(A & 0xFF, (A >> 8) & 0xFF)
		rts()

	# seam: unit replay supplies a neighbour direction; no other output is live.
	func f_8FA409() -> void:
		move_to_neighbour(A & 0xFF)
		rtl()

	# seam: unit replay supplies the old route end in Y.
	func f_8FA725() -> void:
		V = rebuild_from_old_end(rd16(DP_TRACK), Y)
		rtl()

	# seam: legacy run-length entries used only by the replay table.
	func f_8FA914() -> void:
		A = (A & 0xFF00) | diagonal_leg_length(rd8(DELTA_COLUMN), rd8(DELTA_ROW))
		rts()

	# seam: legacy diagonal run-length entry used only by the replay table.
	func f_8FA92E() -> void:
		A = (A & 0xFF00) | orthogonal_leg_length(rd8(DELTA_COLUMN), rd8(DELTA_ROW))
		rts()

	# seam: legacy diagonal-direction entry used only by the replay table.
	func f_8FA94A() -> void:
		A = (A & 0xFF00) | diagonal_direction(rd8(DELTA_COLUMN), rd8(DELTA_ROW))
		rts()

	# seam: legacy orthogonal-direction entry used only by the replay table.
	func f_8FA962() -> void:
		A = (A & 0xFF00) | orthogonal_direction(rd8(DELTA_COLUMN), rd8(DELTA_ROW))
		rtl()

	# seam: anim.gd branches on whether the step succeeded.
	func f_8F9E74() -> void:
		C = try_step(A & 0xFF)
		rts()


func replay(job: Dictionary, out_path: String) -> int:
	var out := {"calls": 0, "equal": 0, "records": 0, "records_equal": 0, "first_diffs": [], "errors": [],
			"by_routine": {}, "unrecorded_reads": 0, "kinds": {}, "kind": str(job.kind), "fed": [],
			"undeclared_exit_diffs": {}, "draws_checked": 0, "register_mode": str(job.get("register_mode", "declared"))}
	var e = ObjLoopUnitHost.new()
	if bool(job.get("reference", false)):
		var ref = reference_loop(out_path.get_base_dir())
		if ref == null:
			out.errors.append("reference engine not loadable")
			_write(out, out_path)
			return 1
		e = ref.new()
	e.rom = FileAccess.get_file_as_bytes(str(job.rom))
	if e.rom.size() < 0x300000:
		out.errors.append("rom image not readable")
	var composed := str(job.kind) == "composed"
	var fh := FileAccess.open(str(job.records), FileAccess.READ)
	if fh == null:
		out.errors.append("records not readable")
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		var rec = JSON.parse_string(line)
		var r := str(rec.r)
		var n := int(rec.get("count", 1))
		var diffs := run_call(e, rec, composed, out)
		out.calls += n
		out.records += 1
		if not out.by_routine.has(r):
			out.by_routine[r] = [0, 0, 0, 0]
		out.by_routine[r][0] += n
		out.by_routine[r][2] += 1
		out.unrecorded_reads += e.unrecorded.size()
		out.draws_checked += int(e.get("draws_checked")) if e.get("draws_checked") != null else 0
		if diffs.is_empty():
			out.equal += n
			out.records_equal += 1
			out.by_routine[r][1] += n
			out.by_routine[r][3] += 1
		else:
			for d in diffs:
				var kind: String = r + " " + str(d).split(" ")[0]
				out.kinds[kind] = int(out.kinds.get(kind, 0)) + 1
			if out.first_diffs.size() < 40:
				out.first_diffs.append({"r": r, "f": int(rec.f), "i": int(rec.get("i", rec.get("call", -1))),
						"track": e.cur_track, "slot": e.cur_slot, "first_cell": first_cell(diffs, rec),
						"diffs": diffs})
	_write(out, out_path)
	return 0 if out.calls > 0 and out.calls == out.equal and out.errors.is_empty() else 1


func _write(out: Dictionary, out_path: String) -> void:
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()


## The line-by-line reference (native/checks/reference, byte-identical to the pre-rewrite engine) as a loadable
## engine for the full-register diagnostic: the reference path.gd under the landed entity.gd, the reference loop.gd
## over that (both re-parented copies written beside the replay's output, outside every git tree), and a test-only subclass that serves each recorded RNG draw (its handed-back registers and the state it
## leaves) where the reference ran the step natively, so the recording's draw model applies to both engines.
func reference_loop(work: String):
	var ent_path := work.path_join("reference_entity.gd")
	var loop_path := work.path_join("reference_loop.gd")
	var f := FileAccess.open(ent_path, FileAccess.WRITE)
	f.store_string(FileAccess.get_file_as_string("res://engine/entity/entity.gd").replace(
			'extends "res://engine/entity/path.gd"', 'extends "res://checks/reference/entity/path.gd"'))
	f.close()
	f = FileAccess.open(loop_path, FileAccess.WRITE)
	f.store_string(FileAccess.get_file_as_string("res://checks/reference/entity_loop/loop.gd").replace(
			'extends "res://engine/entity/entity.gd"', 'extends "%s"' % ent_path))
	f.close()
	var sub := GDScript.new()
	sub.source_code = "\n".join([
		'extends "%s"' % loop_path,
		'var draw_rets: Array = []',
		'func rng_step(site: int) -> void:',
		'\tevents.append(["rng_step", "%06X" % site])',
		'\tdraw.call(site)',
		'\tif draw_i < draw_rets.size():',
		'\t\tvar r: Array = draw_rets[draw_i]',
		'\t\tA = int(r[0])',
		'\t\tC = (int(r[1]) & 1) != 0',
		'\t\tZ = (int(r[1]) & 2) != 0',
		'\t\tV = (int(r[1]) & 0x40) != 0',
		'\t\tN = (int(r[1]) & 0x80) != 0',
		'\t\tvar st: Array = draw_states[draw_i]',
		'\t\tfor k in st.size():',
		'\t\t\tview[0x0133 + k] = int(st[k])',
		'\tdraw_i += 1',
		''])
	if sub.reload() != OK:
		return null
	return sub


## The track record (and its slot word +$54 from the read set) a first wrong written cell belongs to.
func first_cell(diffs: Array, rec: Dictionary) -> Dictionary:
	for d in diffs:
		var s := str(d)
		if s.begins_with("writes wrong") or s.begins_with("writes missing") or s.begins_with("writes extra"):
			var tok := s.split("'")[1] if s.contains("'") else s.split("\"")[1] if s.contains("\"") else ""
			var off := tok.split("=")[0].hex_to_int()
			var res := {"cell": "%05X" % off}
			if off >= 0x3BC0 and off < 0x3BC0 + 6 * 0x59:
				var t := 0x3BC0 + ((off - 0x3BC0) / 0x59) * 0x59 - 0x3BC0
				res["track"] = t
				res["track_offset"] = off - 0x3BC0 - t
				res["slot"] = read_word(rec, 0x3C14 + t)
			return res
	return {}


func read_word(rec: Dictionary, off: int) -> int:
	var lo := -1
	var hi := -1
	for p in rec.reads:
		if int(p[0]) == off: lo = int(p[1])
		if int(p[0]) == off + 1: hi = int(p[1])
	return (lo | (hi << 8)) if lo >= 0 and hi >= 0 else -1


func run_call(e, rec: Dictionary, composed: bool, out: Dictionary) -> Array:
	var diffs := []
	e.mem = {}
	for p in rec.reads:
		e.mem[int(p[0])] = int(p[1])
	e.reset(rec.regs)
	e.cur_track = -1
	e.cur_slot = -1
	var sp0 := int(rec.regs.sp)
	var draws := []
	var states := []
	var rets := []
	for ev in rec.get("events", []):
		if str(ev.name) == "rng_step":
			draws.append(int(ev.ret_a))
			states.append(ev.get("state", []))
			rets.append([int(ev.ret_a), int(ev.get("ret_p", 0))])
	if e.get("draw_rets") != null:
		e.draw_rets = rets
	var di := [0]
	e.draw = func(_site):
		if di[0] >= draws.size():
			return -1
		di[0] += 1
		return draws[di[0] - 1]
	e.draw_states = states
	e.draw_i = 0
	if e.get("draws_checked") != null:
		e.draws_checked = 0
	e.polls = rec.get("polls", [])
	e.poll_i = 0
	var r := int(str(rec.r).hex_to_int())
	if composed:
		System.run(e, r)
	elif r == 0x8FA784:
		e.follow_path()                    # the path follower (path.jsonl)
	else:
		e.run_loop_routine(r)
	if not e.errors.is_empty():
		diffs.append("errors %s" % str(e.errors.slice(0, 4)))
	if not e.unrecorded.is_empty():
		var ks: Array = e.unrecorded.keys()
		ks.sort()
		diffs.append("unrecorded read %s" % str(ks.slice(0, 6).map(func(k): return "%05X" % k)))
	if e.poll_i != e.polls.size():
		diffs.append("polls consumed %d recorded %d" % [e.poll_i, e.polls.size()])
	var ex: Dictionary = rec.exit
	var routine := str(rec.r)
	var live: Array = LIVE_OUTPUTS.get(routine, [])
	var full := str(out.register_mode) == "all"
	var actual := {"a": e.A & 0xFFFF, "x": e.X & 0xFFFF, "y": e.Y & 0xFFFF,
		"c": 1 if e.C else 0, "v": 1 if e.V else 0, "sp": e.S & 0xFFFF, "db": e.DB & 0xFF,
		"mf": 1 if e.m8 else 0, "xf": 1 if e.x8 else 0}
	for k in actual:
		var expected := (int(ex.p) & 1) if k == "c" else ((int(ex.p) >> 6) & 1) if k == "v" else int(ex[k])
		if k == "db" or k == "mf" or k == "xf":
			expected &= 1 if k != "db" else 0xFF
		elif k == "c" or k == "v":
			expected &= 1
		else:
			expected &= 0xFFFF
		if int(actual[k]) == expected:
			continue
		if full or live.has(k):
			diffs.append("exit %s %04X recorded %04X" % [k, int(actual[k]), expected])
		else:
			var key: String = routine + " " + k
			out.undeclared_exit_diffs[key] = int(out.undeclared_exit_diffs.get(key, 0)) + 1
	var want := {}
	for p in rec.writes:
		want[int(p[0])] = int(p[1])
	var got := {}
	for o in e.own:
		if o <= sp0 and sp0 - o < 0x200:
			continue
		got[o] = e.own[o]
	var missing := []
	var extra := []
	var wrong := []
	for o in want:
		if not got.has(o):
			missing.append("%05X" % o)
		elif int(got[o]) != int(want[o]):
			wrong.append("%05X=%02X/%02X" % [o, int(got[o]), int(want[o])])
	for o in got:
		if not want.has(o):
			extra.append("%05X" % o)
	if not wrong.is_empty():
		wrong.sort()
		diffs.append("writes wrong %s" % str(wrong.slice(0, 8)))
	if not missing.is_empty():
		missing.sort()
		diffs.append("writes missing %s" % str(missing.slice(0, 8)))
	if not extra.is_empty():
		extra.sort()
		diffs.append("writes extra %s" % str(extra.slice(0, 8)))
	var rio: Array = rec.io
	if rio.size() != e.io.size():
		diffs.append("io count %d recorded %d" % [e.io.size(), rio.size()])
	else:
		for i in rio.size():
			var a: Array = rio[i]
			var b: Array = e.io[i]
			if int(a[0]) != int(b[0]) or int(a[1]) != int(b[1]) or (int(a[2]) >= 0 and int(a[2]) != int(b[2])):
				diffs.append("io store %d %06X/%d/%04X recorded %06X/%d/%04X" % [i, int(b[0]), int(b[1]), int(b[2]),
						int(a[0]), int(a[1]), int(a[2])])
				break
	var rev := []
	for ev in rec.get("events", []):
		rev.append([str(ev.name), str(ev.site), int(ev.a) & 0xFFFF])
	var nev := []
	for ev in e.events:
		nev.append([str(ev[0]), str(ev[2]) if str(ev[0]) == "sound" else str(ev[1]),
				(int(ev[3]) & 0xFFFF) if str(ev[0]) == "sound" else -1])
	if rev.size() != nev.size():
		diffs.append("events %d recorded %d" % [nev.size(), rev.size()])
	else:
		for i in rev.size():
			if rev[i][0] != nev[i][0] or rev[i][1] != nev[i][1] or (nev[i][2] >= 0 and nev[i][2] != rev[i][2]):
				diffs.append("event %d %s recorded %s" % [i, str(nev[i]), str(rev[i])])
				break
	return diffs
