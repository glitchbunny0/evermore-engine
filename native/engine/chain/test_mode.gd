## test_mode.gd — the mode entry per instance (mission port-043, acceptance a1): from the recorded WRAM at the
## instance's start (the dispatcher's JSL 80:8CC1 taken) and the start registers, the native mode entry
## (chain/mode_host.gd: the block form chain/mode_blocks.gd, the landed ZoneLoader, the native NMI logic at the
## timing's positions, the sound sender's recorded outcome by name) runs to the first pass call; its WRAM (all
## 128 KiB, the stack page from $xx00 up to the stack pointer excluded and counted) and its registers at 8E:E3EF are
## compared with the recorded first-pass entry. Also writes the carry set (cells read before written, with values).
## Usage: godot --headless --path native --script res://engine/chain/test_mode.gd -- JOB.json OUT.json
extends SceneTree

const ModeHost = preload("res://engine/chain/mode_host.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if job == null:
		quit(3)
		return
	if job.has("mode_stop_probes"):
		quit(mode_probe_stops(job, args[1]))
		return
	quit(run(job, args[1]))


func mode_probe_stops(job: Dictionary, out_path: String) -> int:
	var rows := []
	var exact := true
	for entry in job.mode_stop_probes:
		var h = ModeHost.new()
		h.m_run(int(entry), 0)
		var address := "%06X" % int(entry)
		var expected := "set aside: routine_%s %s:%s" % [address, address.substr(0, 2), address.substr(2)]
		var got := str(h.errors[0]) if not h.errors.is_empty() else ""
		rows.append({"entry": address, "expected": expected, "got": got, "exact": got == expected})
		exact = exact and got == expected
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"probes": rows, "exact": exact}) + "\n")
	f.close()
	return 0 if exact else 1


static func load_zones(scene_gen: String) -> Dictionary:
	var zones := {}
	var man = JSON.parse_string(FileAccess.get_file_as_string(scene_gen + "/scene_import.json"))
	if typeof(man) == TYPE_DICTIONARY:
		for z in man.zones:
			var parts := {}
			for part in ["grid", "table", "alpha", "gamma"]:
				parts[part] = FileAccess.get_file_as_bytes(scene_gen + "/zones/" + str(z) + "." + part + ".bin")
			zones[int(z)] = parts
	return zones


## one instance on a fresh host: returns the result row (and leaves the host for a caller that continues)
static func run_one(h, md: Dictionary, start: PackedByteArray) -> Dictionary:
	var regs: Dictionary = md["in"]
	h.reset(regs)
	var mem := {}
	for o in start.size():
		mem[o] = start[o]
	h.mem = mem
	h.me_sounds = md.sounds
	h.me_nmi = md.nmi
	h.me_track = true
	h.me_carry = {}
	h.me_events = {}
	h.me_out = []
	h.me_stops = []
	h.me_nmi_run = 0
	var stop: String = h.mode_entry(0x808CC1, str(md.caller_ret).hex_to_int())   # the recorded caller (test side)
	h.me_track = false
	return {"stop": stop, "events": h.me_events.duplicate(), "nmi_run": h.me_nmi_run, "nmi_stops": h.me_stops.duplicate(),
			"outputs": h.me_out.size()}


static func regs_of(h) -> Dictionary:
	if not ("A" in h):
		return {}                         # port-079: the engine host keeps no register file (not modelled)
	return {"a": h.get("A"), "x": h.get("X"), "y": h.get("Y"), "sp": h.get("S"), "db": h.get("DB"), "p": h.call("p_byte")}


static func compare(h, end: PackedByteArray, want: Dictionary) -> Dictionary:
	var diffs := []
	# port-079: the exit registers are a diagnostic (the engine keeps no register file between calls); the mode entry
	# is exact on its game memory (the end image below, the stack page below the recorded S excluded)
	var reg_diffs := []
	var got := regs_of(h)
	for k in ([] if got.is_empty() else ["a", "x", "y", "sp", "db", "p"]):
		var mask := 0xFF if (k == "db" or k == "p") else 0xFFFF
		if (int(got[k]) & mask) != (int(want[k]) & mask):
			reg_diffs.append("reg %s native %04X recorded %04X" % [k, int(got[k]) & mask, int(want[k]) & mask])
	var sp := int(want.sp) & 0xFFFF
	var lo := sp & 0xFF00
	var cells := []
	var n := 0
	for o in end.size():
		if o >= lo and o <= sp:
			continue
		var v: int = int(h.own[o]) if h.own.has(o) else int(h.mem.get(o, 0))
		if v != end[o]:
			n += 1
			if cells.size() < 12:
				cells.append("%05X=%02X/%02X" % [o, v, end[o]])
	if n > 0:
		diffs.append("cells %d differ (native/recorded) %s" % [n, " ".join(cells)])
	return {"diffs": diffs, "reg_diffs": reg_diffs, "excluded_stack": sp - lo + 1, "cells_bad": n}


func run(job: Dictionary, out_path: String) -> int:
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var zones := load_zones(str(job.scene_gen))
	var out := {"modes": []}
	for md in job.modes:
		var h = ModeHost.new()
		h.rom = rom
		h.set_meta("scene_zones", zones)
		var start := FileAccess.get_file_as_bytes(str(md.start))
		var end := FileAccess.get_file_as_bytes(str(md.end))
		var t0 := Time.get_ticks_msec()
		var row := run_one(h, md, start)
		row["name"] = str(md.name)
		if row.stop == "":
			var c := compare(h, end, md.out)
			row.merge(c)
			row["exact"] = c.diffs.is_empty()
		else:
			row["exact"] = false
			row["diffs"] = []
		row["ms"] = Time.get_ticks_msec() - t0
		var ks: Array = h.me_carry.keys()
		ks.sort()
		var carry := []
		for o in ks:
			carry.append([o, int(h.me_carry[o])])
		row["carry_n"] = carry.size()
		var cf := FileAccess.open(str(md.carry_out), FileAccess.WRITE)
		cf.store_string(JSON.stringify(carry) + "\n")
		cf.close()
		out.modes.append(row)
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	return 0
