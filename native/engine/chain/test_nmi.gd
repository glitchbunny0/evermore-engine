## test_nmi.gd — the native NMI (chain/nmi.gd) against every recorded NMI, alone (mission port-043; checks/chain_check.py
## nmi-units drives it). Usage: godot --headless --path native --script res://engine/chain/test_nmi.gd -- JOB.json OUT.json
##
## Per recorded NMI: the cells the handler reads, with their recorded values at the interrupt (the capture's image in
## boundary order), and the cells the recording shows it changing (the stack page excluded). The native handler runs
## on those cells alone (a read outside them is an error by name); its changed cells (value against the value before)
## must equal the recorded ones.
extends SceneTree

const Nmi = preload("res://engine/chain/nmi.gd")


class Cells:
	var m: Dictionary = {}
	var own: Dictionary = {}
	var missing: Array = []
	func rd8(o: int) -> int:
		if own.has(o):
			return int(own[o])
		if m.has(o):
			return int(m[o])
		missing.append(o)
		return 0
	func wr8(o: int, v: int) -> void:
		own[o] = v & 0xFF


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if job == null:
		quit(3)
		return
	var out := {"nmis": 0, "equal": 0, "first_bad": [], "stops": 0}
	var fh := FileAccess.open(str(job.units), FileAccess.READ)
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		var u: Dictionary = JSON.parse_string(line)
		var c := Cells.new()
		for p in u.cells:
			c.m[int(p[0])] = int(p[1])
		var res := Nmi.run(c, 0)
		var got := {}
		for o in c.own:
			if int(c.own[o]) != int(c.m.get(o, -1)):
				got[o] = int(c.own[o])
		var want := {}
		for p in u.w:
			want[int(p[0])] = int(p[1])
		var diffs := []
		if not c.missing.is_empty():
			diffs.append("read outside the recorded cells %s" % str(c.missing.slice(0, 4)))
		if str(res.stop) != "":
			out.stops += 1
			diffs.append("stop %s" % str(res.stop))
		for o in want:
			if not got.has(o):
				diffs.append("missing %05X=%02X" % [o, want[o]])
			elif int(got[o]) != int(want[o]):
				diffs.append("wrong %05X=%02X/%02X" % [o, got[o], want[o]])
		for o in got:
			if not want.has(o):
				diffs.append("extra %05X=%02X" % [o, got[o]])
		out.nmis += 1
		if diffs.is_empty():
			out.equal += 1
		elif out.first_bad.size() < 10:
			out.first_bad.append({"f": int(u.f), "diffs": diffs.slice(0, 6)})
	var f := FileAccess.open(args[1], FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	quit(0)
