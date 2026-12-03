## Unit replay of the entity host routines (mission port-033) on the original's recorded calls.
## Usage: -- JOB.json OUT.json. JOB: records (entity.jsonl from entity_host_check capture), rom (the gated ROM path),
## routines (comma list, empty = all), mode (readable or full). The engine runs each routine by value
## (entity.gd entity_routine: the entity in dp $4C, 90:CD7F's request word from the call's A) and hands back its
## named outputs; each is compared with the recorded exit register it stands for (NAMED_OUTPUTS). Written cells,
## I/O, named events and read-set errors always count. The other exit registers are not modeled by the engine
## (port-079): they are counted per routine as a diagnostic (undeclared_exit_diffs), in both modes.
extends SceneTree
const Entity = preload("res://checks/cpu/entity_cpu.gd")   # port-079: entity.gd + the harness register file
## named output -> the recorded exit register it stands for
const NAMED_OUTPUTS := {
	"8FAD02": {"slot": "y"},
	"8FB597": {},
	"8FB885": {"blocked": "c"},
	"90CD7F": {},
}
const EXIT_REGISTERS := ["a", "x", "y", "sp", "c", "z", "n", "v", "m8", "x8"]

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


func replay(job: Dictionary, out_path: String) -> int:
	var out := {"calls": 0, "equal": 0, "first_diffs": [], "errors": [], "by_routine": {}, "by_mode": {},
			"unrecorded_reads": 0, "kinds": {}, "mode": str(job.get("mode", "readable")),
			"undeclared_exit_diffs": {}}
	var e = Entity.new()
	e.rom = FileAccess.get_file_as_bytes(str(job.rom))
	if e.rom.size() < 0x300000:
		out.errors.append("rom image not readable")
	var only := str(job.get("routines", ""))
	var fh := FileAccess.open(str(job.records), FileAccess.READ)
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		var rec = JSON.parse_string(line)
		var r := str(rec.r)
		if only != "" and not only.contains(r):
			continue
		var diffs := run_call(e, rec, out)
		out.calls += 1
		if not out.by_routine.has(r):
			out.by_routine[r] = [0, 0]
		out.by_routine[r][0] += 1
		var mk := "%s:%d" % [r, e.mode]
		if not out.by_mode.has(mk):
			out.by_mode[mk] = [0, 0]
		out.by_mode[mk][0] += 1
		out.unrecorded_reads += e.unrecorded.size()
		if diffs.is_empty():
			out.equal += 1
			out.by_routine[r][1] += 1
			out.by_mode[mk][1] += 1
		else:
			for d in diffs:
				var kind: String = r + " " + str(d).split(" ")[0]
				out.kinds[kind] = int(out.kinds.get(kind, 0)) + 1
			if out.first_diffs.size() < 40:
				var slot := int(rec.regs.y) if r != "8FAD02" else read_word(rec, 0x4C)
				out.first_diffs.append({"r": r, "mode": e.mode, "f": rec.f, "slot": read_word(rec, 0x4C), "i": rec.i,
						"diffs": diffs})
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


func note_undeclared(out: Dictionary, routine: String, output: String) -> void:
	if not out.undeclared_exit_diffs.has(routine):
		out.undeclared_exit_diffs[routine] = {}
	out.undeclared_exit_diffs[routine][output] = int(out.undeclared_exit_diffs[routine].get(output, 0)) + 1


func run_call(e, rec: Dictionary, out: Dictionary) -> Array:
	var diffs := []
	e.mem = {}
	for p in rec.reads:
		e.mem[int(p[0])] = int(p[1])
	e.reset(rec.regs)
	var sp0 := int(rec.regs.sp)
	var draws := []
	for ev in rec.get("events", []):
		if str(ev.name) == "rng_step":
			draws.append(int(ev.ret_a))
	var di := [0]
	e.draw = func(_site):
		if di[0] >= draws.size():
			return -1
		di[0] += 1
		return draws[di[0] - 1]
	var record := int(rec.regs.a) & 0xFFFF            # 90:CD7F's request word: its call's A
	var outputs: Dictionary = e.entity_routine(int(str(rec.r).hex_to_int()), record)
	if di[0] != draws.size():
		diffs.append("draw count %d recorded %d" % [di[0], draws.size()])
	if not e.errors.is_empty():
		diffs.append("errors %s" % str(e.errors))
	if not e.unrecorded.is_empty():
		var ks: Array = e.unrecorded.keys()
		ks.sort()
		diffs.append("unrecorded read %s" % str(ks.slice(0, 6).map(func(k): return "%05X" % k)))
	var ex: Dictionary = rec.exit
	var routine := str(rec.r)
	var named: Dictionary = NAMED_OUTPUTS[routine]
	for name in named:
		var reg: String = named[name]
		var want: int = (int(ex.p) & 1) if reg == "c" else (int(ex[reg]) & 0xFFFF)
		var got := int(outputs.get(name, -1))
		if typeof(outputs.get(name)) == TYPE_BOOL:
			got = 1 if outputs[name] else 0
		if got != want:
			diffs.append("named %s %04X recorded exit %s %04X" % [name, got, reg, want])
	for k in EXIT_REGISTERS:
		if not named.values().has(k):
			note_undeclared(out, routine, k)
	# written cells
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
	if not missing.is_empty():
		missing.sort()
		diffs.append("writes missing %s" % str(missing.slice(0, 8)))
	if not extra.is_empty():
		extra.sort()
		diffs.append("writes extra %s" % str(extra.slice(0, 8)))
	if not wrong.is_empty():
		wrong.sort()
		diffs.append("writes wrong %s" % str(wrong.slice(0, 8)))
	# I/O stores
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
	# named events (sound senders, RNG draws): sites and the registers handed to them
	var rev := []
	for ev in rec.get("events", []):
		rev.append([str(ev.name), str(ev.site), int(ev.a) & 0xFFFF])
	var nev := []
	for ev in e.events:
		nev.append([str(ev[0]), str(ev[2]) if str(ev[0]) == "sound" else str(ev[1]),
				(int(ev[3]) & 0xFFFF) if str(ev[0]) == "sound" else -1])
	if rev.size() != nev.size():
		diffs.append("events %s recorded %s" % [str(nev), str(rev)])
	else:
		for i in rev.size():
			if rev[i][0] != nev[i][0] or rev[i][1] != nev[i][1] or (nev[i][2] >= 0 and nev[i][2] != rev[i][2]):
				diffs.append("event %d %s recorded %s" % [i, str(nev[i]), str(rev[i])])
				break
	return diffs
