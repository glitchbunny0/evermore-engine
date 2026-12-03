## Replay of the sprite pipeline (mission port-039) on the original's recorded calls (sprite_pass_check.py capture).
## Usage: -- JOB.json OUT.json. JOB: records (calls.jsonl), passes (passes.jsonl), rom (the gated ROM path), mode
## ("composed": per pass the pass's top calls in their recorded order through system.gd with their subtrees native,
## memory chained across the calls; "unit": every record of every routine alone from its own entry state).
## Compared per call in readable mode: the declared live exit registers (empty for this fence), written cells
## (set and values; stack scratch below the entry stack pointer excluded), I/O stores and RNG draw sites. Undeclared
## register differences are diagnostic only. Per composed pass the OAM shadow and tile-load queue are exact.
extends SceneTree

const Host = preload("res://checks/cpu/memory_cpu.gd")   # port-079: the harness register file
const SpriteSystem = preload("res://engine/sprites/system.gd")

const OAM := 0xAC42
const OAM_SIZE := 0x220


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


func is_queue(o: int) -> bool:
	return (o >= 0x15D8 and o < 0x16A4) or (o >= 0x00CB and o < 0x00CF)


func replay(job: Dictionary, out_path: String) -> int:
	var out := {"calls": 0, "equal": 0, "first_diffs": [], "errors": [], "by_routine": {}, "unrecorded_reads": 0,
			"fed": [], "mode": str(job.mode), "untranscribed": {}, "passes": 0, "passes_equal": 0,
			"first_bad_pass": {}, "oam_bytes": 0, "oam_mismatched": 0, "queue_cells": 0, "queue_mismatched": 0,
			"pass_written_cells": 0, "pass_written_mismatched": 0, "between_cells": 0, "sprites": [],
			"register_mode": "declared", "live_outputs": SpriteSystem.LIVE_OUTPUTS.size(),
			"undeclared_exit_differences": 0, "undeclared_by_routine": {}}
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	if rom.size() < 0x300000:
		out.errors.append("rom image not readable")
	var composed := str(job.mode) == "composed"
	var tops := {}
	var fh := FileAccess.open(str(job.records), FileAccess.READ)
	if fh == null:
		out.errors.append("records not readable")
	var first := true
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		if first:
			first = false
			continue
		var rec = JSON.parse_string(line)
		if composed:
			if int(rec.depth) == 0:
				tops[int(rec.i)] = rec
			continue
		var h = Host.new()
		h.rom = rom
		h.mem = {}
		for p in rec.reads:
			h.mem[int(p[0])] = int(p[1])
		var diffs := run_call(h, rec, out)
		tally(out, rec, diffs, h)
	if composed:
		replay_passes(job, rom, tops, out)
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	var ok: bool = out.calls > 0 and out.calls == out.equal and out.errors.is_empty()
	if composed:
		ok = ok and out.passes > 0 and out.passes == out.passes_equal
	return 0 if ok else 1


func tally(out: Dictionary, rec: Dictionary, diffs: Array, h) -> void:
	var r := str(rec.r)
	out.calls += 1
	if not out.by_routine.has(r):
		out.by_routine[r] = [0, 0]
	out.by_routine[r][0] += 1
	out.unrecorded_reads += h.unrecorded.size()
	if diffs.is_empty():
		out.equal += 1
		out.by_routine[r][1] += 1
	elif out.first_diffs.size() < 40:
		out.first_diffs.append({"r": r, "f": rec.f, "i": rec.i, "diffs": diffs})


func replay_passes(job: Dictionary, rom: PackedByteArray, tops: Dictionary, out: Dictionary) -> void:
	var ph := FileAccess.open(str(job.passes), FileAccess.READ)
	if ph == null:
		out.errors.append("passes not readable")
		return
	var first := true
	while not ph.eof_reached():
		var line := ph.get_line()
		if line == "":
			continue
		if first:
			first = false
			continue
		var ps = JSON.parse_string(line)
		var chain := {}                   # WRAM offset -> the pass's native value so far
		var want_pass := {}               # WRAM offset -> the recorded value at the pass end
		var between := {}
		for b in ps.between:
			if not between.has(int(b[0])):
				between[int(b[0])] = []
			between[int(b[0])].append([int(b[1]), int(b[2])])
		var bad := []
		for k in ps.tops.size():
			var idx := int(ps.tops[k][0])
			if not tops.has(idx):
				out.errors.append("pass %d: top record %d missing" % [int(ps.p), idx])
				bad.append("record missing")
				break
			var rec: Dictionary = tops[idx]
			for b in between.get(k, []):
				chain[int(b[0])] = int(b[1])
				out.between_cells += 1
			var h = Host.new()
			h.rom = rom
			h.mem = {}
			for p in rec.reads:
				h.mem[int(p[0])] = int(p[1])
			for o in chain:
				h.mem[o] = chain[o]
			var diffs := run_call(h, rec, out)
			tally(out, rec, diffs, h)
			if not diffs.is_empty() and bad.is_empty():
				bad.append("call %s %s" % [str(rec.r), str(diffs.slice(0, 3))])
			var sp0 := int(rec.regs.sp)
			for o in h.own:
				if o <= sp0 and sp0 - o < 0x200:
					continue
				chain[o] = int(h.own[o])
			for p in rec.writes:
				want_pass[int(p[0])] = int(p[1])
		# the pass end: every written cell, the tile-load queue cells, the 544-byte OAM shadow
		var wrong_cells := 0
		for o in want_pass:
			out.pass_written_cells += 1
			var q := is_queue(o)
			if q:
				out.queue_cells += 1
			if not chain.has(o) or int(chain[o]) != int(want_pass[o]):
				wrong_cells += 1
				out.pass_written_mismatched += 1
				if q:
					out.queue_mismatched += 1
		if wrong_cells > 0:
			bad.append("pass-end written cells wrong %d" % wrong_cells)
		var oam0: PackedByteArray = str(ps.oam0).hex_decode()
		var oam1: PackedByteArray = str(ps.oam1).hex_decode() if ps.oam1 != null else PackedByteArray()
		var oam_bad := 0
		if oam1.size() != OAM_SIZE:
			bad.append("pass-end shadow not recorded")
		else:
			for j in OAM_SIZE:
				var v := int(chain.get(OAM + j, oam0[j]))
				out.oam_bytes += 1
				if v != oam1[j]:
					oam_bad += 1
			out.oam_mismatched += oam_bad
			if oam_bad > 0:
				var fj := -1
				for j in OAM_SIZE:
					if int(chain.get(OAM + j, oam0[j])) != oam1[j]:
						fj = j
						break
				bad.append("OAM shadow %d bytes wrong, first +%03X" % [oam_bad, fj])
			# diagnostic: sprites on screen (low-table entries with y below the hidden line $E0)
			var n := 0
			for e in 128:
				var y := int(chain.get(OAM + 4 * e + 1, oam0[4 * e + 1]))
				if y < 0xE0:
					n += 1
			out.sprites.append(n)
		out.passes += 1
		if bad.is_empty():
			out.passes_equal += 1
		elif out.first_bad_pass.is_empty():
			out.first_bad_pass = {"p": int(ps.p), "f": int(ps.f), "why": bad}


# The exit-register diagnostic (moved here from system.gd in port-072): registers no caller declares are not
# compared; the harness still counts and prints them. The packed p byte follows the original's flag layout.
func undeclared_exit_differences(host, recorded: Dictionary) -> Dictionary:
	var exit: Dictionary = recorded.exit
	var values := {"a": host.A, "x": host.X, "y": host.Y, "sp": host.S, "db": host.DB}
	var different := {}
	for key in values:
		var mask := 0xFF if key == "db" else 0xFFFF
		if (values[key] & mask) != (int(exit[key]) & mask):
			different[key] = true
	var packed := (1 if host.C else 0) | (2 if host.Z else 0) | (0x10 if host.x8 else 0) | (0x20 if host.m8 else 0) | (0x40 if host.V else 0) | (0x80 if host.N else 0)
	if (packed & 0xF3) != (int(exit.p) & 0xF3):
		different["p"] = true
	return different


func run_call(h, rec: Dictionary, out: Dictionary) -> Array:
	var diffs := []
	h.reset(rec.regs)
	var sp0 := int(rec.regs.sp)
	var draws := []
	for ev in rec.get("events", []):
		if str(ev.name) == "rng_step":
			draws.append(int(ev.ret_a))
	var di := [0]
	h.draw = func(_site):
		if di[0] >= draws.size():
			return -1
		di[0] += 1
		return draws[di[0] - 1]
	var routine := str(rec.r).hex_to_int()
	h.set_meta("untranscribed", {})
	SpriteSystem.run(h, routine, int(rec.regs.y) & 0xFFFF, int(rec.regs.x) & 0xFFFF)   # the recorded call's input
	if not h.errors.is_empty():
		diffs.append("errors %s" % str(h.errors.slice(0, 4)))
		for e in h.errors:
			var s := str(e)
			if s.begins_with("untranscribed"):
				out.untranscribed[s] = int(out.untranscribed.get(s, 0)) + 1
	if not h.unrecorded.is_empty():
		var ks: Array = h.unrecorded.keys()
		ks.sort()
		diffs.append("unrecorded read %s" % str(ks.slice(0, 6).map(func(k): return "%05X" % k)))
	var undeclared: Dictionary = undeclared_exit_differences(h, rec)
	if not undeclared.is_empty():
		out.undeclared_exit_differences += 1
		var per: Dictionary = out.undeclared_by_routine.get(str(rec.r), {})
		for key in undeclared:
			per[key] = int(per.get(key, 0)) + 1
		out.undeclared_by_routine[str(rec.r)] = per
	var want := {}
	for p in rec.writes:
		want[int(p[0])] = int(p[1])
	var got := {}
	for o in h.own:
		if o <= sp0 and sp0 - o < 0x200:
			continue
		got[o] = h.own[o]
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
	if rio.size() != h.io.size():
		diffs.append("io count %d recorded %d" % [h.io.size(), rio.size()])
	else:
		for i in rio.size():
			var a: Array = rio[i]
			var b: Array = h.io[i]
			if int(a[0]) != int(b[0]) or int(a[1]) != int(b[1]) or (int(a[2]) >= 0 and int(a[2]) != int(b[2])):
				diffs.append("io store %d %06X/%d/%04X recorded %06X/%d/%04X" % [i, int(b[0]), int(b[1]), int(b[2]),
						int(a[0]), int(a[1]), int(a[2])])
				break
	var rev := []
	for ev in rec.get("events", []):
		rev.append(str(ev.site))
	var nev := []
	for ev in h.events:
		if str(ev[0]) == "rng_step":
			nev.append(str(ev[1]))
	if rev != nev:
		diffs.append("rng draws %s recorded %s" % [str(nev), str(rev)])
	return diffs
