## test_pass.gd — headless replay of the frame-logic pass 8E:E3EF per recorded pass (mission port-041;
## checks/pass_check.py drives it). Usage: godot --headless --path native --script res://engine/pass/test_pass.gd --
## JOB.json OUT.json
##
## Per pass: the host's memory is the recorded entry image (base.bin plus the recorded changes, chained); the skeleton
## runs the pass natively (small systems transcribed, big systems discovered by path, an absent one fed by name from
## the call's recorded outcome). Per top-level call the named events it consumes are seated from the recording (the
## RNG draws with the state they leave, the sound senders' returns, the frame polls); the cells interrupts and named
## events wrote inside the call are applied after it (inputs by name, outside the comparison). Compared per call: the
## entry registers, the exit registers and the changed cells (set and values); per pass: every changed cell of the
## pass (exit image against entry image, stack scratch excluded) and the exit registers. Recorded content stays
## private (the capture lives outside every git tree).
extends SceneTree

const PassHost = preload("res://checks/cpu/pass_cpu.gd")   # port-079: pass_host.gd + the harness register file
const Skeleton = preload("res://engine/pass/skeleton.gd")
const Small = preload("res://engine/pass/small.gd")
const Landed = preload("res://engine/pass/landed.gd")

const STACK := 0x200
const NativeHosts = preload("res://engine/pass/vm_hosts.gd")
const RngStep = preload("res://engine/objpass/rng_step.gd")
const Sound = preload("res://engine/objpass/sound.gd")
const TestSmall = preload("res://engine/pass/test_small.gd")
var mem: Dictionary = {}
var img := PackedByteArray()
var host
var skel
var recp: Dictionary = {}
var call_i := 0
var calls: Array = []           # the recorded call segments of the pass, in order, with their nested segments
var cur_diffs: Array = []
var sp0 := 0
var stack_extra_lo := 0x20000
var own_before: Dictionary = {}
var err_n := 0
var injected: Dictionary = {}
var fed_names: Array = []
var cur_draw: Array = []
var prev_how := ""
var reg_diag: Dictionary = {}     # per-call register differences of landed routines that model memory only
## port-067: the declared-outputs mode (job "registers": "declared"): a readable call's exit registers are compared
## only for its seam's declared live outputs (DECLARED); the undeclared ones that differ are counted by name and
## reseated from the recording, so every later call runs as landed. "landed" compares every exit register.
const DECLARED := {0x8F8979: ["sp", "db", "widths"]}
var declared_mode := false
var call_log: FileAccess = null   # port-067: one line per call (pass, index, name, its diffs)
var cur_pass := -1
var by_target: Dictionary = {}     # port-067: per call target [calls, equal]
var pass_entry: Dictionary = {}    # port-074: the running call's entry registers (the adapter's pass-through values)


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 1 and args[0] == "--choice-selftest":
		quit(choice_selftest())
		return
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if job == null:
		quit(3)
		return
	quit(replay(job, args[1]))


func replay(job: Dictionary, out_path: String) -> int:
	var out := {"passes": 0, "equal": 0, "first_bad": [], "errors": [], "fed_by_name": {}, "fed_passes": 0,
			"how": {}, "found": {}, "kinds": {}, "calls": 0, "calls_equal": 0, "reg_diag": {}}
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	if rom.size() < 0x300000:
		out.errors.append("rom image not readable")
	img = FileAccess.get_file_as_bytes(str(job.base))
	if img.size() != 0x20000:
		out.errors.append("base image not 128 KiB")
	for o in img.size():
		mem[o] = img[o]
	host = PassHost.new()
	host.rom = rom
	var scene_gen := str(job.get("scene_gen", ""))
	var scene_manifest = JSON.parse_string(FileAccess.get_file_as_string(scene_gen + "/scene_import.json"))
	var zones := {}
	if typeof(scene_manifest) == TYPE_DICTIONARY:
		for z in scene_manifest.zones:
			var parts := {}
			for part in ["grid", "table", "alpha", "gamma"]:
				parts[part] = FileAccess.get_file_as_bytes(scene_gen + "/zones/" + str(z) + "." + part + ".bin")
			zones[int(z)] = parts
	host.set_meta("scene_zones", zones)
	host.hooks = self
	host.feed = func(site, target): feed_call(site, target)
	skel = Skeleton.new()
	if bool(job.get("discover", true)):
		skel.discover()
	for t in skel.found:
		out.found["%06X" % int(t)] = skel.found[t]
	declared_mode = str(job.get("registers", "landed")) == "declared"
	if str(job.get("call_log", "")) != "":
		call_log = FileAccess.open(str(job.call_log), FileAccess.WRITE)
	var rows_fh := FileAccess.open(str(job.rows), FileAccess.WRITE)
	var fh := FileAccess.open(str(job.passes), FileAccess.READ)
	var limit := int(job.get("limit", -1))
	# diagnostic (port-044): the labels of the newly transcribed paths each pass executes (the host's lbl trace)
	var new_labels := {}
	for a in job.get("new_labels", []):
		new_labels[int(a)] = true
	var nl_out := {"passes": 0, "total": 0, "by_addr": {}}
	host.tracing = not new_labels.is_empty()
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		var rec: Dictionary = JSON.parse_string(line)
		if limit >= 0 and out.passes >= limit:
			break
		var res := run_pass(rec)
		var nl_n := 0
		if not new_labels.is_empty():
			for a in host.trace:
				if new_labels.has(int(a)):
					nl_n += 1
					nl_out.by_addr[int(a)] = int(nl_out.by_addr.get(int(a), 0)) + 1
			if nl_n > 0:
				nl_out.passes += 1
				nl_out.total += nl_n
		out.passes += 1
		out.calls += int(res.calls)
		out.calls_equal += int(res.calls_equal)
		if res.diffs.is_empty():
			out.equal += 1
		else:
			for d in res.diffs:
				var kind: String = str(d).split(" ")[0] + " " + str(d).split(" ")[1]
				out.kinds[kind] = int(out.kinds.get(kind, 0)) + 1
			if out.first_bad.size() < 30:
				out.first_bad.append({"p": int(rec.p), "f": int(rec.f), "diffs": res.diffs.slice(0, 12)})
		if not res.fed.is_empty():
			out.fed_passes += 1
		for n in res.fed:
			out.fed_by_name[n] = int(out.fed_by_name.get(n, 0)) + 1
		for o in res.how:
			out.how[o] = int(out.how.get(o, 0)) + 1
		rows_fh.store_line(JSON.stringify({"p": int(rec.p), "f": int(rec.f), "ok": res.diffs.is_empty(),
				"fed": res.fed, "n": res.diffs.size(), "first": res.diffs.slice(0, 3), "new_lbl": nl_n,
				"vm_ops": host.get_meta("vm_pass_ops", [])}))
		host.set_meta("vm_pass_ops", [])
	rows_fh.close()
	if call_log != null:
		call_log.close()
	out.reg_diag = reg_diag
	out["by_target"] = by_target
	if declared_mode and str(job.get("units", "")) != "":
		out["units"] = declared_units(str(job.units), rom)
	out["census"] = census
	if not new_labels.is_empty():
		out["new_labels"] = nl_out
	out["vm_ops"] = host.get_meta("vm_ops", {})
	out["vm_cell_diag"] = host.get_meta("vm_cell_diag", [])
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	return 0 if out.passes > 0 and out.passes == out.equal and out.errors.is_empty() else 1


func apply(w: Array) -> void:
	for p in w:
		var o := int(p[0])
		var v := int(p[1])
		img[o] = v
		mem[o] = v


func regs_str(r: Dictionary) -> String:
	return "A=%04X X=%04X Y=%04X S=%04X P=%02X DB=%02X" % [int(r.a) & 0xFFFF, int(r.x) & 0xFFFF, int(r.y) & 0xFFFF,
			int(r.sp) & 0xFFFF, int(r.p) & 0xFF, int(r.db) & 0xFF]


func host_regs() -> Dictionary:
	return {"a": host.A, "x": host.X, "y": host.Y, "sp": host.S, "p": host.p_byte(), "db": host.DB}


func run_pass(rec: Dictionary) -> Dictionary:
	cur_pass = int(rec.p)
	apply(rec.pre)
	var entry := img.duplicate()
	# the recorded calls with their nested segments (events, interrupts) in order
	calls = []
	var cur = null
	var only_inner: Dictionary = {}      # cells written by events / interrupts only (inputs by name)
	var by_seg: Dictionary = {}
	var native_at: Dictionary = {}
	pass_irq = {}
	var pending_irq: Array = []
	for s in rec.segs:
		var k := str(s.kind)
		var native := false
		if k == "irq" and cur == null:
			pending_irq.append(s)              # an interrupt between top-level calls: served at the next call point
		if k == "call":
			pass_irq[calls.size()] = pending_irq
			pending_irq = []
			cur = {"seg": s, "inner": []}
			calls.append(cur)
			native_at = {}
		elif k == "skel":
			cur = null
		elif cur != null:
			cur.inner.append(s)
			# a named event the replay runs natively: its segment (and every segment nested in it) holds the call's
			# own writes. Directly inside the call: the RNG step (objpass/rng_step.gd), the sound senders 8C:84F1 /
			# 8C:8662 (objpass/sound.gd), and inside the VM loop an engine call a handler makes into a host the pass
			# host runs natively (vm_hosts.gd). A segment nested in a native one runs inside it (native); one
			# nested in a recorded event or an interrupt stays recorded.
			if k == "event" or k == "event_n":
				var dep := int(s.get("depth", 1))
				var nm := str(s.name)
				var tg := str(s.get("target", ""))
				if dep <= 1:
					native = nm == "rng_step" or (nm == "sound" and (tg == "8C84F1" or tg == "8C8662" or tg == "8C85E7")) \
							or (nm == "vm_host" and str(cur.seg.name) == "8CD3E2" \
							and (NativeHosts.supports(tg.hex_to_int()) or tg == "9094B0" or tg == "8CA198" \
							or tg == "8CB051" or tg == "8CB1AC"))
				else:
					native = bool(native_at.get(dep - 1, false))
				native_at[dep] = native
			elif k == "irq":
				native_at[int(s.get("depth", 1))] = false
			s["native"] = native
		for p in s.w:
			if ((k == "event" or k == "event_n") and not native) or k == "irq" or k == "event_w":
				if not by_seg.has(int(p[0])):
					only_inner[int(p[0])] = true
			else:
				by_seg[int(p[0])] = true
				only_inner.erase(int(p[0]))
	sp0 = int(rec["in"].sp) & 0xFFFF
	stack_extra_lo = (int(rec.out.sp) + 1) if bool(rec.get("terminal", false)) else 0x20000
	# the input census (port-044): every recorded segment the replay applies, by kind and name, and the named
	# events that run natively, by name
	for s in rec.segs:
		var k2 := str(s.kind)
		if k2 == "call" or k2 == "skel":
			if s.has("polls") and not s.polls.is_empty():
				census_add("recorded.frame_poll." + str(s.name), s.polls.size())
			continue
		var nm := str(s.get("name", ""))
		if s.has("target"):
			nm += "." + str(s.target)
		if bool(s.get("native", false)):
			census_add("native." + nm, 1)
		elif k2 == "event_w":
			# a stepped small call's cells outside its own stores: the stack scratch of its JSL (no input) and,
			# when an interrupt pre-empted the call, the interrupt's cells (recorded interrupt writes)
			var n_stack := 0
			var n_cell := 0
			for p in s.w:
				if is_stack(int(p[0])):
					n_stack += 1
				else:
					n_cell += 1
			census_add("scratch.stack_cells", n_stack)
			if n_cell > 0:
				if str(s.get("source", "")) == "interrupt":
					census_add("recorded.interrupt.in_small_call_cells", n_cell)
				else:
					census_add("recorded.event_w_cells." + nm, n_cell)
		elif k2 == "irq":
			census_add("recorded.interrupt." + nm, 1)
		else:
			census_add("recorded." + k2 + "." + nm, 1)
	# per call: the cells it changed (last value against the value at the call's start)
	var overlay := {}
	for c in calls:
		for e in c.inner:
			if bool(e.get("before_call", false)):
				for p in e.w:
					overlay[int(p[0])] = int(p[1])
		var last := {}
		var cw: Array = []
		for p in c.seg.w:
			cw.append([int(p[2]) if p.size() > 2 else 0, cw.size(), int(p[0]), int(p[1])])
		for e in c.inner:
			if bool(e.get("native", false)):
				for p in e.w:
					cw.append([int(p[2]) if p.size() > 2 else 0, cw.size(), int(p[0]), int(p[1])])
		cw.sort()
		for q in cw:
			last[int(q[2])] = int(q[3])
		var want := {}
		var befores := {}
		for o in last:
			var before: int = int(overlay[o]) if overlay.has(o) else int(entry[o])
			befores[o] = before
			if int(last[o]) != before:
				want[o] = int(last[o])
		c["want"] = want
		c["last"] = last
		if str(c.seg.name) == "8CD3E2":
			# the VM loop: the capture logs changes only, so a store a named engine event's cells overwrote and the
			# call then restored unchanged is not logged; the call's cells are compared by their value at the
			# call's end (the call's, the native hosts' and the named engine events' stores in boundary order)
			var fw: Array = []
			for p in c.seg.w:
				fw.append([int(p[2]) if p.size() > 2 else 0, fw.size(), int(p[0]), int(p[1])])
			for e in c.inner:
				if (str(e.kind) == "event" or str(e.kind) == "event_n") \
						and (str(e.name) == "vm_host" or bool(e.get("native", false))) \
						and not bool(e.get("before_call", false)):
					for p in e.w:
						fw.append([int(p[2]) if p.size() > 2 else 0, fw.size(), int(p[0]), int(p[1])])
			fw.sort()
			var fin := {}
			for q in fw:
				fin[int(q[2])] = int(q[3])
			var want_end := {}
			for o in befores:
				if int(fin[o]) != int(befores[o]):
					want_end[o] = int(fin[o])
			c["want_end"] = want_end
			c["fin"] = fin
		var lw := last_writes(c)
		for o in lw:
			overlay[o] = int(lw[o][0])
	call_i = 0
	prev_how = ""
	cur_diffs = []
	injected = {}
	fed_names = []
	host.reset(rec["in"])
	host.set_meta("far_pc", -1)
	host.mem = mem
	sp0 = int(rec["in"].sp) & 0xFFFF
	stack_extra_lo = (int(rec.out.sp) + 1) if bool(rec.get("terminal", false)) else 0x20000
	err_n = 0
	var calls_equal := [0]
	recp = {"eq": calls_equal}
	Sound.apu.clear()
	skel.run_pass(host)
	# the APU port write sequence of the pass (port-044): the native senders' stores against the recording's
	if rec.has("apu"):
		var want_apu: Array = []
		for q in rec.apu:
			want_apu.append([int(q[1]), int(q[2]), int(q[3])])
		var got_apu: Array = Sound.apu
		census_add("apu.stores_recorded", want_apu.size())
		census_add("apu.stores_native", got_apu.size())
		if want_apu.size() != got_apu.size():
			cur_diffs.append("apu sequence length %d recorded %d" % [got_apu.size(), want_apu.size()])
		for i in mini(want_apu.size(), got_apu.size()):
			if int(got_apu[i][0]) != int(want_apu[i][0]) or int(got_apu[i][1]) != int(want_apu[i][1]) \
					or int(got_apu[i][2]) != int(want_apu[i][2]):
				cur_diffs.append("apu store %d %04X/%d=%04X recorded %04X/%d=%04X at %s" % [i, int(got_apu[i][0]),
						int(got_apu[i][1]), int(got_apu[i][2]), int(want_apu[i][0]), int(want_apu[i][1]),
						int(want_apu[i][2]), str(rec.apu[i][0])])
				break
	else:
		census_add("apu.passes_without_record", 1)
	if call_i != calls.size():
		cur_diffs.append("order calls %d recorded %d" % [call_i, calls.size()])
	if not host.errors.is_empty() and host.errors.size() > err_n:
		cur_diffs.append("errors skeleton %s" % str(host.errors.slice(err_n, err_n + 3)))
	# exit registers (recorded at the RTL, before its pull)
	var ex: Dictionary = rec.out
	var hr := host_regs()
	if not bool(rec.get("terminal", false)):
		hr.sp = (int(hr.sp) - 3) & 0xFFFF
	elif int(host.get_meta("far_pc", -1)) != str(rec.far_pc).hex_to_int():
		cur_diffs.append("pass far-exit %06X recorded %s" % [int(host.get_meta("far_pc", -1)), rec.far_pc])
	for k in ["a", "x", "y", "sp", "db"]:
		var mask := 0xFF if k == "db" else 0xFFFF
		if (int(hr[k]) & mask) != (int(ex[k]) & mask):
			cur_diffs.append("pass exit %s %04X recorded %04X" % [k, int(hr[k]) & mask, int(ex[k]) & mask])
	if (int(hr.p) & 0xF3) != (int(ex.p) & 0xF3):
		cur_diffs.append("pass exit P %02X recorded %02X" % [int(hr.p) & 0xF3, int(ex.p) & 0xF3])
	# the recorded exit image: every change of the pass in boundary order (the capture's third field)
	var allw: Array = []
	var k := 0
	for s in rec.segs:
		for p in s.w:
			allw.append([int(p[2]) if p.size() > 2 else 0, k, int(p[0]), int(p[1])])
			k += 1
	allw.sort()
	for q in allw:
		img[int(q[2])] = int(q[3])
		mem[int(q[2])] = int(q[3])
	# the pass's changed cells: recorded (exit vs entry) against native (own vs entry), stack scratch excluded
	var want := {}
	for o in by_seg:
		if is_stack(o):
			continue
		if img[o] != entry[o]:
			want[o] = img[o]
	var got := {}
	for o in host.own:
		if is_stack(o):
			continue
		if only_inner.has(o):
			continue
		if int(host.own[o]) != entry[o]:
			got[o] = int(host.own[o])
	cmp_cells("pass", want, got)
	# the next pass starts from the recorded image: mem already holds it
	return {"diffs": cur_diffs, "fed": fed_names, "how": skel.order.map(func(x): return "%06X:%s" % [x[1], x[2]]),
			"calls": calls.size(), "calls_equal": calls_equal[0]}


var census: Dictionary = {}
var pass_irq: Dictionary = {}       # call index -> the interrupts recorded between top-level calls before it
var call_irq: Array = []            # the running call's interrupt groups, in order
var call_irq_i := 0
## routine -> the offset of its first instruction that can read WRAM (its prologue before it only pushes / sets
## banks and flags: receipts port-044 scripts/prologues.py); an interrupt recorded at or before it is served at the
## call point
const PROLOGUE := {0x8CF522: 6, 0x91C62E: 8, 0x8FAF5F: 6, 0x91BA84: 6, 0x8EE5AE: 2, 0x8C89B7: 3, 0x8F8979: 6,
		0x8CCA8E: 6, 0x8FC5B3: 6, 0x9198EE: 6, 0x90DBC1: 6, 0x8096BA: 6, 0x808FED: 6, 0x8F97C8: 6}


## The shared contract's interrupt hook (port-044): the per-pass replay serves the recorded interrupt writes here.
## Between top-level calls ("call:<i>"): the interrupts the recording shows there, into memory (and over the host's
## stores of those cells, as the interrupt came after them). At the entity loop's frame poll ("poll", k): when the
## polled frame word moved since the previous poll, the call's next interrupt group; at a frame wait ("wait"): the
## call's next interrupt group; inside a call the cells go below the call's own stores (the call's view of them; the
## call's comparison and the after-call input step are unchanged).
func interrupt_point(h, where: String, k: int) -> void:
	if where.begins_with("call:"):
		var grp: Array = pass_irq.get(k, [])
		for e in grp:
			for p in e.w:
				var o := int(p[0])
				mem[o] = int(p[1])
				if h.own.has(o):
					h.own[o] = int(p[1])
				injected[o] = true
			census_add("served.interrupt.between_calls", 1)
		return
	var serve := where == "wait"
	if where == "poll" and k > 0 and k < h.polls.size() and int(h.polls[k]) != int(h.polls[k - 1]):
		serve = true
	if not serve or call_irq_i >= call_irq.size():
		return
	for e in call_irq[call_irq_i]:
		for p in e.w:
			var o := int(p[0])
			if not h.own.has(o):
				mem[o] = int(p[1])
		census_add("served.interrupt." + where, 1)
	call_irq_i += 1


func census_add(k: String, n: int) -> void:
	census[k] = int(census.get(k, 0)) + n


func is_stack(o: int) -> bool:
	return (o <= sp0 and sp0 - o < STACK) or (o >= stack_extra_lo and o < 0x2000)

func cmp_cells(tag: String, want: Dictionary, got: Dictionary) -> bool:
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
			extra.append("%05X=%02X" % [o, int(got[o])])
	if not missing.is_empty():
		missing.sort()
		cur_diffs.append("%s writes-missing %s" % [tag, str(missing.slice(0, 8))])
	if not extra.is_empty():
		extra.sort()
		cur_diffs.append("%s writes-extra %s" % [tag, str(extra.slice(0, 8))])
	if not wrong.is_empty():
		wrong.sort()
		cur_diffs.append("%s writes-wrong %s" % [tag, str(wrong.slice(0, 8))])
	return missing.is_empty() and extra.is_empty() and wrong.is_empty()


## the hooks of the skeleton's call_system: seat the call's named events, compare after it
func call_begin(h, site: int, target: int) -> void:
	if call_i >= calls.size():
		cur_diffs.append("order extra call %06X at %06X (the recording has %d calls)" % [target, site, calls.size()])
		return
	var c: Dictionary = calls[call_i]
	var s: Dictionary = c.seg
	var name := "%06X" % target
	if str(s.name) != name or str(s.site) != "%06X" % site:
		cur_diffs.append("order call %d %s at %06X recorded %s at %s" % [call_i, name, site, str(s.name), str(s.site)])
	var r: Dictionary = s["in"]
	# port-074: the skeleton's own register effects ahead of this call (test-side adapter: the readable skeleton
	# decides on named state) set onto the register file, then the full entry compare as landed
	TestSmall.pass_skeleton_registers(h, target, skel.order.back()[1] if not skel.order.is_empty() else -1)
	var hr := host_regs()
	pass_entry = {"a": h.A, "x": h.X, "y": h.Y, "db": h.DB, "c": h.C, "v": h.V, "errors": h.errors.size()}
	# a plain call (a readable small system, the brightness step) is made without the JSL's frame: the recorded
	# entry S is the caller's before the push either way
	if not pass_plain(target):
		hr.sp = (int(hr.sp) + 3) & 0xFFFF
	if (int(hr.a) & 0xFFFF) != (int(r.a) & 0xFFFF) or (int(hr.x) & 0xFFFF) != (int(r.x) & 0xFFFF) \
			or (int(hr.y) & 0xFFFF) != (int(r.y) & 0xFFFF) or int(hr.sp) != (int(r.sp) & 0xFFFF) \
			or int(hr.db) != (int(r.db) & 0xFF) or (int(hr.p) & 0x30) != (int(r.p) & 0x30):
		cur_diffs.append("entry %s %s recorded %s" % [name, regs_str(hr), regs_str(r)])
	# named events of the call, in order
	var draws := []
	var rng := []
	var states := []
	var snd_rec := 0
	if s.has("events"):
		for ev in s.events:
			if str(ev.name) == "sound":
				snd_rec += 1                   # port-044: a small call's sender runs natively (counted)
				continue
			draws.append([int(ev.ret_a), int(ev.ret_p), int(ev.ret_x), int(ev.ret_y), str(ev.name), []])
			if str(ev.name) == "rng_step":
				rng.append(int(ev.ret_a))
				states.append([])
	for e in c.inner:
		# port-044: the RNG steps run natively (counted against the recording, their values never read)
		if str(e.name) == "rng_step" and bool(e.get("native", false)):
			rng.append(-1)
			continue
		if str(e.name) == "sound" and bool(e.get("native", false)):
			if int(e.get("depth", 1)) == 1:
				snd_rec += 1
			continue
		if target == 0x8CD3E2:
			continue                           # the VM loop's named returns are its hosts' own (vm_adapter.gd)
		elif str(e.kind) != "event":
			continue
		var o: Dictionary = e.out
		draws.append([int(o.a), int(o.p), int(o.x), int(o.y), str(e.name), e.get("state", [])])
	h.draws = draws
	var vmh := []
	for e in c.inner:
		if str(e.kind) == "event" and str(e.name) == "vm_host" and int(e.get("depth", 1)) == 1:
			vmh.append(e)
	var snd := []
	for e in c.inner:
		if str(e.kind) == "event" and str(e.name) == "sound" and int(e.get("depth", 1)) == 1 \
				and not bool(e.get("native", false)):
			var so: Dictionary = e.out
			snd.append([int(so.a), int(so.p), int(so.x), int(so.y), "sound", []])
	h.set_meta("vm_hosts", {"list": vmh, "i": 0, "sounds": snd, "si": 0})
	h.draw_i = 0
	h.draw_states = states
	var di := [0]
	cur_draw = [di, rng.size(), draws.size()]
	h.draw = Callable()                    # port-044: no recorded draw is served (a tape draw is an error by name)
	h.set_meta("rng_steps0", RngStep.steps)
	h.set_meta("sound_calls0", Sound.calls)
	h.set_meta("sound_rec", snd_rec)
	h.polls = s.get("polls", [])
	h.poll_i = 0
	h.waits = 0
	# the call's interrupts (a top-level interrupt with the ones nested in it), served at its interrupt points
	call_irq = []
	for e in c.inner:
		if str(e.kind) != "irq" or bool(e.get("before_call", false)):
			continue
		if str(e.get("parent", "")) != "irq" or call_irq.is_empty():
			call_irq.append([e])
		else:
			call_irq[call_irq.size() - 1].append(e)
	call_irq_i = 0
	# an interrupt the recording shows in a routine's prologue, before its first WRAM read (the entity loop's
	# PHB / PEA / PLB / PLB ahead of its start read of $0100), is served at the call point itself
	var pro: int = int(PROLOGUE.get(target, 0))
	while call_irq_i < call_irq.size() and pro > 0:
		var r0: int = str(call_irq[call_irq_i][0].get("ret", "0")).hex_to_int()
		if r0 < target or r0 > target + pro:
			break
		for e in call_irq[call_irq_i]:
			for p in e.w:
				var o := int(p[0])
				mem[o] = int(p[1])
				if h.own.has(o):
					h.own[o] = int(p[1])
				injected[o] = true
			census_add("served.interrupt.call_prologue", 1)
		call_irq_i += 1
	for e in c.inner:
		if bool(e.get("before_call", false)):
			for p in e.w:
				var o := int(p[0])
				mem[o] = int(p[1])
				if h.own.has(o):
					h.own[o] = int(p[1])
				injected[o] = true
	own_before = h.own.duplicate()
	err_n = h.errors.size()


func call_end(h, site: int, target: int, how: String) -> void:
	if call_i >= calls.size():
		return
	var c: Dictionary = calls[call_i]
	call_i += 1
	var s: Dictionary = c.seg
	var name := "%06X" % target
	var n0 := cur_diffs.size()
	if h.errors.size() > err_n:
		cur_diffs.append("errors %s %s" % [name, str(h.errors.slice(err_n, err_n + 3))])
	if target == 0x8CD3E2:
		var hm: Dictionary = h.get_meta("vm_hosts", {})
		if int(hm.get("i", 0)) != hm.get("list", []).size():
			cur_diffs.append("hosts %s consumed %d recorded %d" % [name, int(hm.get("i", 0)), hm.list.size()])
		if int(hm.get("si", 0)) != hm.get("sounds", []).size():   # the recorded (song load) sender events
			cur_diffs.append("sounds %s consumed %d recorded %d" % [name, int(hm.get("si", 0)), hm.sounds.size()])
	var used: int = int(h.draw_i)
	var want_n: int = int(cur_draw[2])
	if target == 0x8F97C8:
		want_n = int(cur_draw[1])          # the entity loop's draw_i counts its native RNG steps
	if how != "fed" and used != want_n and not Small.ROUTINES.has(target):
		cur_diffs.append("draws %s consumed %d recorded %d" % [name, used, want_n])
	var ran: int = RngStep.steps - int(h.get_meta("rng_steps0", RngStep.steps))
	if ran != int(cur_draw[1]):
		cur_diffs.append("rng_steps %s ran %d recorded %d" % [name, ran, int(cur_draw[1])])
	census_add("executed.rng_step", ran)
	var sran: int = Sound.calls - int(h.get_meta("sound_calls0", Sound.calls))
	if sran != int(h.get_meta("sound_rec", 0)):
		cur_diffs.append("sound_calls %s ran %d recorded %d" % [name, sran, int(h.get_meta("sound_rec", 0))])
	census_add("executed.sound", sran)
	if how == "system" and h.polls.size() != h.poll_i and target == 0x8F97C8:
		cur_diffs.append("polls %s consumed %d recorded %d" % [name, h.poll_i, h.polls.size()])
	var r: Dictionary = s.get("out", {})
	prev_how = how
	# port-074: a plain call's exit registers mapped from its outcome (test-side adapter, test_small.gd)
	if pass_plain(target):
		TestSmall.pass_exit_registers(h, target, pass_entry, skel.pass_outcome)
	if not r.is_empty() and declared_mode and DECLARED.has(target):
		declared_exit(h, name, DECLARED[target], r)
	elif not r.is_empty():
		var hr := host_regs()
		for k in ["a", "x", "y", "sp", "db"]:
			var mask := 0xFF if k == "db" else 0xFFFF
			if (int(hr[k]) & mask) != (int(r[k]) & mask):
				cur_diffs.append("exit %s %s %04X recorded %04X" % [name, k, int(hr[k]) & mask, int(r[k]) & mask])
		if (int(hr.p) & 0xF3) != (int(r.p) & 0xF3):
			cur_diffs.append("exit %s P %02X recorded %02X" % [name, int(hr.p) & 0xF3, int(r.p) & 0xF3])
	# changed cells of the call: native (own against the state before the call) vs recorded (the call segment)
	var want := {}
	var vm_end: bool = c.has("want_end")
	var cw: Dictionary = c.want_end if vm_end else c.want
	for o in cw:
		if is_stack(o):
			continue
		want[o] = int(cw[o])
	var got := {}
	var evc: Dictionary = h.get_meta("vm_ev_cells", {})
	var aside: Dictionary = h.get_meta("vm_aside", {})
	for o in h.own:
		if is_stack(o):
			continue
		var before: int = int(own_before[o]) if own_before.has(o) else int(mem[o])
		if int(h.own[o]) != before:
			got[o] = int(h.own[o])
	# inside the VM loop: a cell the call stored and a named event stored after it (set aside by the adapter) has
	# the event's value at the call's end
	for o in aside:
		if not vm_end or h.own.has(o) or is_stack(o) or not want.has(o):
			continue                           # (its value at the end is the event's: the call's only if it logged it)
		var before2: int = int(own_before[o]) if own_before.has(o) else int(mem[o])
		if int(evc[o]) != before2:
			got[o] = int(evc[o])
	if vm_end:
		# a store the capture could not log: the call stored the value a named engine event had left (its cell's
		# value at the call's end is the recorded one)
		var fin: Dictionary = c.fin
		for o in got.keys():
			if not want.has(o) and fin.has(o) and int(fin[o]) == int(got[o]):
				got.erase(o)
	cmp_cells("call %s" % name, want, got)
	if target == 0x8CD3E2 and cur_diffs.size() > n0:
		var diag: Array = h.get_meta("vm_cell_diag", [])
		var cells := []
		for o in want:
			if not got.has(o) or int(got[o]) != int(want[o]):
				cells.append(["%05X" % o, want[o], h.own.get(o), h.view.get(o), mem.get(o), own_before.get(o)])
		diag.append([s["in"].get("frame", -1), cells])
		h.set_meta("vm_cell_diag", diag)
	for o in evc:
		h.view.erase(o)
		if vm_end and aside.has(o) and not h.own.has(o):
			h.own[o] = int(evc[o])
	h.set_meta("vm_ev_cells", {})
	h.set_meta("vm_aside", {})
	# the cells interrupts and named events wrote inside the call: applied as inputs by name
	var lw2 := last_writes(c)
	for o in lw2:
		if lw2[o][1]:
			continue                           # the call's own store is the last one
		mem[o] = int(lw2[o][0])                # below the call's own stores and the events' view
		if h.own.has(o):
			h.own[o] = int(lw2[o][0])
		injected[o] = true
	if cur_diffs.size() == n0:
		recp.eq[0] += 1
	if not by_target.has(name):
		by_target[name] = [0, 0]
	by_target[name][0] += 1
	if cur_diffs.size() == n0:
		by_target[name][1] += 1
	if call_log != null:
		call_log.store_line(JSON.stringify({"p": cur_pass, "i": call_i - 1, "n": name, "d": cur_diffs.slice(n0)}))
	if how == "fed":
		fed_names.append(name)


## port-074: the calls the skeleton makes as plain functions (no return frame): the small systems but the HUD, and
## the brightness step.
static func pass_plain(target: int) -> bool:
	return (Small.ROUTINES.has(target) and target != 0x8F8979) or Landed.PASS_PLAIN.has(target)


## port-067: the declared live outputs of a readable call compared (sp, db, the m/x widths); every other exit
## register that differs is counted (diag.undeclared_exit.<name>.<register>) and reseated from the recording.
func declared_exit(h, name: String, live: Array, r: Dictionary) -> void:
	var hr := host_regs()
	for k in ["a", "x", "y", "sp", "db"]:
		var mask := 0xFF if k == "db" else 0xFFFF
		if (int(hr[k]) & mask) == (int(r[k]) & mask):
			continue
		if live.has(k):
			cur_diffs.append("exit %s %s %04X recorded %04X" % [name, k, int(hr[k]) & mask, int(r[k]) & mask])
		else:
			census_add("diag.undeclared_exit.%s.%s" % [name, k], 1)
	if (int(hr.p) & 0x30) != (int(r.p) & 0x30) and live.has("widths"):
		cur_diffs.append("exit %s widths %02X recorded %02X" % [name, int(hr.p) & 0x30, int(r.p) & 0x30])
	if (int(hr.p) & 0xC3) != (int(r.p) & 0xC3):
		census_add("diag.undeclared_exit.%s.flags" % name, 1)
	h.A = int(r.a) & 0xFFFF
	h.X = int(r.x) & 0xFFFF
	h.Y = int(r.y) & 0xFFFF
	var pp := int(r.p)
	h.C = (pp & 1) != 0
	h.Z = (pp & 2) != 0
	h.V = (pp & 0x40) != 0
	h.N = (pp & 0x80) != 0


## an absent system's call: its recorded outcome by name (the call segment's cells and exit registers)
func feed_call(site: int, target: int) -> void:
	if call_i >= calls.size():
		host.errors.append("fed call %06X at %06X: no recorded call left" % [target, site])
		return
	apply_seg(calls[call_i].seg)


## The last write of each cell in a call: the call's own changes and those of the named events and interrupts inside
## it, ordered by the capture's boundary number (third field; captures without it order the call before its inner
## segments). Returns {cell: [value, by_call]}.
func last_writes(c: Dictionary) -> Dictionary:
	var out := {}
	var segs: Array = [[c.seg, true]]
	for e in c.inner:
		if not bool(e.get("before_call", false)):
			segs.append([e, bool(e.get("native", false))])
	var seqs := {}
	var k := 0
	for pair in segs:
		for p in pair[0].w:
			var o := int(p[0])
			var q: int = int(p[2]) if p.size() > 2 else k
			if not seqs.has(o) or q >= int(seqs[o]):
				seqs[o] = q
				out[o] = [int(p[1]), pair[1]]
		k += 1000000
	return out


func apply_seg(s: Dictionary) -> void:
	for p in s.w:
		host.own[int(p[0])] = int(p[1])
	var r: Dictionary = s.out
	host.A = int(r.a) & 0xFFFF
	host.X = int(r.x) & 0xFFFF
	host.Y = int(r.y) & 0xFFFF
	host.S = int(r.sp) & 0xFFFF
	host.DB = int(r.db) & 0xFF
	var pp := int(r.p)
	host.C = (pp & 1) != 0
	host.Z = (pp & 2) != 0
	host.V = (pp & 0x40) != 0
	host.N = (pp & 0x80) != 0
	host.m8 = (pp & 0x20) != 0
	host.x8 = (pp & 0x10) != 0


## port-067: every unit record of a readable call (DECLARED) alone from its own entry state: the read set seated
## as the host's memory (a read outside it is an unrecorded read), the written cells, the I/O stores (bus, width,
## value in order), the named events and the declared live exit registers compared; the undeclared exit registers
## that differ are counted.
func declared_units(path: String, rom: PackedByteArray) -> Dictionary:
	var res := {"calls": 0, "equal": 0, "unrecorded_reads": 0, "first_diffs": [], "undeclared": {}}
	var h = PassHost.new()
	h.sound_replay = true
	h.rom = rom
	var fh := FileAccess.open(path, FileAccess.READ)
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		var u: Dictionary = JSON.parse_string(line)
		var target := str(u.r).hex_to_int()
		if not DECLARED.has(target):
			continue
		var diffs := declared_unit(h, u, target, res)
		res.calls += 1
		if diffs.is_empty():
			res.equal += 1
		elif res.first_diffs.size() < 30:
			res.first_diffs.append({"r": str(u.r), "p": int(u.p), "f": int(u.f), "diffs": diffs})
	return res


func declared_unit(h, u: Dictionary, target: int, res: Dictionary) -> Array:
	var diffs := []
	h.mem = {}
	for p in u.reads:
		h.mem[int(p[0])] = int(p[1])
	h.reset(u["in"])
	var sp0u := int(u["in"].sp) & 0xFFFF
	var draws := []
	for ev in u.events:
		draws.append([int(ev.ret_a), int(ev.ret_p), int(ev.ret_x), int(ev.ret_y), str(ev.name), []])
	h.draws = draws
	h.draw_i = 0
	h.draw = Callable()
	TestSmall.pass_run_unit(h, target)
	if not h.errors.is_empty():
		diffs.append("errors %s" % str(h.errors.slice(0, 3)))
	if not h.unrecorded.is_empty():
		res.unrecorded_reads += h.unrecorded.size()
		var ks: Array = h.unrecorded.keys()
		ks.sort()
		diffs.append("unrecorded read %s" % str(ks.slice(0, 6).map(func(k): return "%05X" % k)))
	var ex: Dictionary = u.out
	var live: Array = DECLARED[target]
	var hr := {"a": h.A, "x": h.X, "y": h.Y, "sp": h.S, "db": h.DB}
	for k in ["a", "x", "y", "sp", "db"]:
		var mask := 0xFF if k == "db" else 0xFFFF
		if (int(hr[k]) & mask) == (int(ex[k]) & mask):
			continue
		if live.has(k):
			diffs.append("exit %s %04X recorded %04X" % [k, int(hr[k]) & mask, int(ex[k]) & mask])
		else:
			res.undeclared[k] = int(res.undeclared.get(k, 0)) + 1
	if (h.p_byte() & 0x30) != (int(ex.p) & 0x30):
		diffs.append("exit widths %02X recorded %02X" % [h.p_byte() & 0x30, int(ex.p) & 0x30])
	if (h.p_byte() & 0xC3) != (int(ex.p) & 0xC3):
		res.undeclared["flags"] = int(res.undeclared.get("flags", 0)) + 1
	var want := {}
	for p in u.w:
		want[int(p[0])] = int(p[1])
	var got := {}
	for o in h.own:
		if o <= sp0u and sp0u - o < STACK:
			continue
		got[o] = int(h.own[o])
	var bad := []
	for o in want:
		if not got.has(o):
			bad.append("missing %05X" % o)
		elif int(got[o]) != int(want[o]):
			bad.append("wrong %05X=%02X/%02X" % [o, int(got[o]), int(want[o])])
	var exempt := TestSmall.dma_cells(u.get("io", []))
	for o in got:
		if not want.has(o) and not exempt.has(o):
			bad.append("extra %05X=%02X" % [o, int(got[o])])
	if not bad.is_empty():
		bad.sort()
		diffs.append("writes %s" % str(bad.slice(0, 8)))
	var rio: Array = u.io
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
	var nev := []
	for e in h.events:
		if str(e[0]) != "frame_wait":
			nev.append(str(e[0]))
	var rev := []
	for ev in u.events:
		rev.append(str(ev.name))
	if nev != rev:
		diffs.append("events %s recorded %s" % [str(nev), str(rev)])
	return diffs


## Synthetic menu probes: no font, message or cartridge table is embedded in the test.
class ChoiceHost extends "res://engine/pass/vm_fetch.gd":
	var pads: Array = []
	var choice_draws: Array = []
	var erases: Array = []
	var sounds: Array = []
	func text_draw_glyph(rec: int, code: int, ret: int) -> int:
		choice_draws.append([rec, code, ret, rd16(text_DP_GLYPH_X), rd16(text_DP_GLYPH_Y)])
		text_put(0x02, 0xABCD)
		return 7
	func text_choice_erase(_rec: int, code: int) -> int:
		erases.append(code)
		text_put(0x02, 0xDCBA)
		return 8
	func text_nested_pass(_site: String) -> void:
		text_put(0x02, 0xBEEF)
		if pads.is_empty():
			stop("synthetic menu exhausted its pads")
			return
		text_put(text_INPUT, int(pads.pop_front()))
	func emit_sound(site: int, _target: int, command: int, _argument: int, _byte_caller: bool = false) -> int:
		sounds.append([site, command])
		return 0


func choice_fixture(pads: Array, flags: int = 0) -> ChoiceHost:
	var h := ChoiceHost.new()
	for i in 0x1000:
		h.mem[i] = 0
	h.text_put(h.text_MARKS, 2)
	h.text_put(h.text_MARKS + 2, flags)
	h.text_put(h.text_MARKS + 4, 0x1305)
	h.text_put(h.text_MARKS + 6, 0x41)
	h.text_put(h.text_MARKS + 8, 0x2307)
	h.text_put(h.text_MARKS + 10, 0x42)
	h.pads = pads.duplicate()
	return h


func choice_selftest() -> int:
	var bad: Array = []
	var h := choice_fixture([0x0400, 0x8000])
	if h.text_choose(0x034D, 0) != 1 or h.choice_draws.size() != 2 or h.erases != [0x41, 0x42]:
		bad.append("down_then_confirm")
	if h.choice_draws[1].slice(3) != [0x23, 7] or h.rd16(h.text_MARKS) != 0 or h.rd16(h.text_INPUT) != 0:
		bad.append("pen_and_latch")
	h = choice_fixture([0x0800, 0x8000])
	if h.text_choose(0x034D, 0) != 1:
		bad.append("up_wrap")
	h = choice_fixture([0x0400, 0x8000])
	if h.text_choose(0x034D, 1) != 0:
		bad.append("down_wrap")
	h = choice_fixture([0x0800], 2)
	if h.text_choose(0x034D, 0) != 0xFFFF or not h.erases.is_empty():
		bad.append("up_escape")
	h = choice_fixture([0x0400], 2)
	if h.text_choose(0x034D, 1) != 0xFFFE:
		bad.append("down_escape")
	h = choice_fixture([0x4000])
	if h.text_choose(0x034D, 0) != 0xFFFF or h.rd16(h.text_INPUT) != 0:
		bad.append("cancel")
	h = choice_fixture([0x0200, 0x8000])
	if h.text_choose(0x034D, 0) != 1:
		bad.append("left")
	h = choice_fixture([0x0100, 0x8000])
	if h.text_choose(0x034D, 0) != 1:
		bad.append("right")
	h = choice_fixture([])
	h.text_put(h.text_MARKS, 0)
	h.text_choose(0x034D, 0)
	if h.errors.is_empty() or not str(h.errors[0]).contains("8CAB89"):
		bad.append("unreached_empty_stop")
	h = choice_fixture([])
	h.text_put(0x0347, 3)
	h.text_put(0x0349, 2)
	var repeat_words := []
	for pad in [0x0400, 0x0400, 0x0400, 0x0400, 0x0400, 0x0400, 0, 0x0400]:
		repeat_words.append(h.text_choice_repeat(pad))
	if repeat_words != [0x0400, 0, 0, 0x0400, 0, 0x0400, 0, 0x0400]:
		bad.append("repeat_delays")
	h = choice_fixture([0x0400, 0x8000])
	h.text_put(h.FETCH_ACCUM, 0)
	h.text_put(h.FETCH_SIGN, 0xFFFF)
	var evaluation := {"stack_top": 0x01E0, "data_bank": 0x8E, "result_high": 0}
	h.fetch_op_text_call(evaluation)
	if h.rd16(h.FETCH_ACCUM) != 1 or h.rd16(h.FETCH_SIGN) != 0 or evaluation.stack_top != 0x01E0 or not h.errors.is_empty():
		bad.append("fetch_answer_and_stack")
	print(JSON.stringify({"choice_selftest": "PASS" if bad.is_empty() else "FAIL", "failures": bad}))
	return 0 if bad.is_empty() else 1
