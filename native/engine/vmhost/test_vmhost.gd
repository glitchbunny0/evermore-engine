## Unit replay of the engine hosts of the event VM's demo opcodes (missions port-040, port-060) on the original's
## recorded calls. Usage: -- JOB.json OUT.json. JOB: records (units.jsonl from checks/vm_demo_check.py capture), rom
## (the gated ROM path), routines (comma list, empty = all), patch [[addr24, byte], ...] (a private ROM-image change,
## negatives), readable (default true).
## Each call runs from its recorded entry registers and read set (a read outside it is an error by name); the written
## WRAM cells (set and values, stack scratch below the entry S excluded), the I/O stores and the named events (RNG
## draw sites, sound senders) are compared exactly. Readable mode (port-060) compares the exit registers each seam
## declares live (host.gd LIVE_OUTPUTS) and counts every other differing exit register as a diagnostic
## (`undeclared`); readable = false compares A X Y, carry and S of every call (the landed rule). The first wrong call
## of every host is named. All recorded content stays private.
extends SceneTree
const Host = preload("res://engine/vmhost/test_vmhost_seams.gd")   # the engine hosts with the replay seams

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


func read_lines(path: String) -> Array:
	var out := []
	var fh := FileAccess.open(path, FileAccess.READ)
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line != "":
			out.append(JSON.parse_string(line))
	return out


func replay(job: Dictionary, out_path: String) -> int:
	var out := {"calls": 0, "equal": 0, "first_diffs": [], "errors": [], "by_routine": {}, "unrecorded_reads": 0,
			"kinds": {}, "first_wrong": {}, "undeclared": {}}
	var readable := bool(job.get("readable", true))
	var e = Host.new()
	e.rom = FileAccess.get_file_as_bytes(str(job.rom))
	if e.rom.size() < 0x300000:
		out.errors.append("rom image not readable")
	for p in job.get("patch", []):
		e.rom[int(p[0]) & 0x3FFFFF] = int(p[1]) & 0xFF
	var only := str(job.get("routines", ""))
	for rec in read_lines(str(job.records)):
		var r := str(rec.r)
		if only != "" and not only.contains(r):
			continue
		var diffs := run_call(e, rec, r, readable, out.undeclared)
		out.calls += 1
		if not out.by_routine.has(r):
			out.by_routine[r] = [0, 0]
		out.by_routine[r][0] += 1
		out.unrecorded_reads += e.unrecorded.size()
		if diffs.is_empty():
			out.equal += 1
			out.by_routine[r][1] += 1
		else:
			for d in diffs:
				var kind: String = r + " " + str(d).split(" ")[0]
				out.kinds[kind] = int(out.kinds.get(kind, 0)) + 1
			if not out.first_wrong.has(r):
				out.first_wrong[r] = {"i": rec.i, "f": rec.f, "diffs": diffs}
			if out.first_diffs.size() < 40:
				out.first_diffs.append({"r": r, "f": rec.f, "i": rec.i, "slot": read_word(rec, 0x4C), "diffs": diffs})
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	return 0 if out.calls > 0 and out.calls == out.equal and out.errors.is_empty() else 1


func read_word(rec: Dictionary, off: int) -> int:
	var lo := -1
	var hi := -1
	for p in rec.reads:
		if int(p[0]) == off: lo = int(p[1])
		if int(p[0]) == off + 1: hi = int(p[1])
	return (lo | (hi << 8)) if lo >= 0 and hi >= 0 else -1


func run_call(e, rec: Dictionary, r: String, readable: bool, undeclared: Dictionary) -> Array:
	var diffs := []
	e.mem = {}
	for p in rec.reads:
		e.mem[int(p[0])] = int(p[1])
	e.reset(rec.regs)
	var sp0 := int(rec.regs.sp)
	e.draws = []
	e.draw_i = 0
	for ev in rec.get("events", []):
		e.draws.append([int(ev.ret_a), int(ev.ret_p), int(ev.ret_x), int(ev.ret_y), str(ev.name), ev.get("state", [])])
	e.run_host(r.hex_to_int())
	var snap: Dictionary = {"a": e.A, "x": e.X, "y": e.Y, "c": e.C, "s": e.S}   # the exit registers (diagnostic)
	if r == "8084C9" and e.far_pc != int(rec.exit_pc):
		diffs.append("exit pc %06X recorded %06X" % [e.far_pc, int(rec.exit_pc)])
	if not e.errors.is_empty():
		diffs.append("errors %s" % str(e.errors.slice(0, 4)))
	if not e.unrecorded.is_empty():
		var ks: Array = e.unrecorded.keys()
		ks.sort()
		diffs.append("unrecorded read %s" % str(ks.slice(0, 6).map(func(k): return "%05X" % k)))
	var ex: Dictionary = rec.exit
	var live: Array = e.LIVE_OUTPUTS.get(r.hex_to_int(), []) if readable else ["a", "x", "y", "c", "s"]
	for k in ["a", "x", "y", "c"]:
		var expected: int = (int(ex.p) & 1) if k == "c" else (int(ex[k]) & 0xFFFF)
		var different := int(snap[k]) != expected
		if different and not live.has(k):
			undeclared[r + " " + k] = int(undeclared.get(r + " " + k, 0)) + 1
	for k in live:
		var expected: int = (int(ex.sp) & 0xFFFF) if k == "s" else ((int(ex.p) & 1) if k == "c" else (int(ex[k]) & 0xFFFF))
		if int(snap[k]) != expected:
			diffs.append("exit %s %04X recorded %04X" % [k, int(snap[k]), expected])
	var want := {}
	for p in rec.writes:
		want[int(p[0])] = int(p[1])
	var got := {}
	for o in e.own:
		if o <= sp0 and sp0 - o < 0x200:
			continue
		if r == "8084C9" and o > snap.s and o <= 0x1FFF:
			continue                     # the PEA after the TXS: pushed stack bytes (not in the Stepper's write set)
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
	if not missing.is_empty():
		missing.sort()
		diffs.append("writes missing %s" % str(missing.slice(0, 8)))
	if not extra.is_empty():
		extra.sort()
		diffs.append("writes extra %s" % str(extra.slice(0, 8)))
	if not wrong.is_empty():
		wrong.sort()
		diffs.append("writes wrong %s" % str(wrong.slice(0, 8)))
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
		diffs.append("events %s recorded %s" % [str(nev.slice(0, 6)), str(rev.slice(0, 6))])
	else:
		for i in rev.size():
			if rev[i][0] != nev[i][0] or rev[i][1] != nev[i][1] or (nev[i][2] >= 0 and nev[i][2] != rev[i][2]):
				diffs.append("event %d %s recorded %s" % [i, str(nev[i]), str(rev[i])])
				break
	return diffs
