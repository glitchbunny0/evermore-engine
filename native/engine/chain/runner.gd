## runner.gd — the logic chain (mission port-043): ONE cumulative native run of the landed pass skeleton
## (native/engine/pass/skeleton.gd, composed, not edited) from a start image, with the NMI's logic native
## (chain/nmi.gd) and the pass loop 8E:E514 between passes native (chain/pass_loop.gd).
## Usage: godot --headless --path native --script res://engine/chain/runner.gd -- JOB.json OUT.json
## (checks/chain_check.py drives it).
##
## Derived from the per-pass replay (pass/test_pass.gd, port-041) with these changes: the host memory is the chain's
## own image: after the start image NO recorded WRAM is applied except the named in-pass event outcomes (RNG steps,
## sound senders, VM hosts: counted by name per pass); the recorded interrupt cells are never applied: every NMI
## runs natively at its position from the TIMING file (schema chain-timing/1: per pass its frame and per NMI the
## call it lands in and where: "poll" after k entity-loop handler rounds, "call" inside a call, "before" before a
## call); the entity loop's frame polls come from the native frame counter and the timing's round count. At every
## pass entry the chain image (all 128 KiB, the stack page below the stack pointer excluded and counted) and the
## entry registers are compared with the recorded entry image and registers.
## port-045: the in-pass events run natively (port-044's classification: the RNG step, the sound senders, the VM and
## text hosts; a frame wait inside a call takes the call's next timing NMI); with the job's `boot` field leg 1 starts at
## power-on (zero WRAM, chain/boot_host.gd: the power-on path to the first mode entry); with `join` the pass loop's
## exit arm 8E:E533 runs natively (the title mode's exit, mode_host.gd exit_run) and the next mode entry runs on the
## chain's own image: one run from power-on to the terminal pass, the recorded images only compared.
## port-184: the death path's far exit (the game's own restart after the game-over screen) is a terminal pass the
## loop recognizes by its restart flag: its after-terminal boot runs on the tape's recorded restart timing
## (boot_timing.restarts, one entry per restart, in order, restart_boot_bt); the attract demo's soft reset keeps the
## power-on timing; a defeat far exit with no entry left stops by name (RESTART_BOOT_STOP).
extends SceneTree

const PassHost = preload("res://engine/pass/pass_host.gd")
const Skeleton = preload("res://engine/pass/skeleton.gd")
const Small = preload("res://engine/pass/small.gd")

const STACK := 0x200
const NativeHosts = preload("res://engine/pass/vm_hosts.gd")
const RngStep = preload("res://engine/objpass/rng_step.gd")
const Sound = preload("res://engine/objpass/sound.gd")
const StoryName = preload("res://engine/chain/name_screen.gd")
const FormulaScreen = preload("res://engine/chain/formula_screen.gd")
const Feeder = preload("res://audio/feeder.gd")
const Nmi = preload("res://engine/chain/nmi.gd")
const PassLoop = preload("res://engine/chain/pass_loop.gd")
const Handlers = preload("res://engine/vm/handlers.gd")        # port-108: the room's named end (STOP_FIGHT)
const ModeHost = preload("res://engine/chain/boot_host.gd")   # port-045: the mode host with the power-on path
const Clock = preload("res://engine/chain/clock.gd")          # port-091: the recording-free run's clock
const TapeRows = preload("res://poweron/tape.gd")             # port-108: the object pass NMI positions (obj_nmi_draws)
const FULL_EVERY := 50
var timing: Dictionary = {}       # frame -> [[call index, where, k], ...]
var chain_on := false            # inside a leg: the host memory is the chain's
var dirty: Dictionary = {}       # cells touched (either side) since the last entry compare
var bad: Dictionary = {}         # cells that differed at the last compare
var nmi_now: Array = []          # the NMIs of the current pass: [call index, where, k]
var nmi_n := 0
var nmi_stops: Array = []
var ev_count: Dictionary = {}    # named in-pass events still consumed from the recording, by name
var cur_frame := 0
var flip: Array = []             # negative b1: [frame, cell, xor]
var leg_rows: Array = []
var unplaced := 0
var mem: Dictionary = {}
var img := PackedByteArray()
var host
var skel
var recp: Dictionary = {}
var call_i := 0
var calls: Array = []           # the recorded call segments of the pass, in order, with their nested segments
var cur_diffs: Array = []
var excluded_stack_top := 0       # the compare rule's stack-page window: cells below the recorded pass-entry
var excluded_stack_floor := 0x20000  # top (and, on a terminal pass, above the recorded exit top) are not compared
var own_before: Dictionary = {}
var err_n := 0
var injected: Dictionary = {}
var fed_names: Array = []
var cur_draw: Array = []
var prev_how := ""
var join := false                # port-045: the chain crosses the title mode's exit into the next mode entry
var native_mode_sound := false   # port-045: the mode entry's sender runs natively
var joined: Dictionary = {}      # the title mode's exit result (when the chain crossed it)
var boot_job = null              # port-045: the power-on path's timing (the boot NMIs): leg 1 starts at power-on


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if job == null:
		quit(3)
		return
	if bool(job.get("free", false)):
		quit(replay_free(job, args[1]))
		return
	quit(replay(job, args[1]))


func replay(job: Dictionary, out_path: String) -> int:
	var out := {"passes": 0, "errors": [], "legs": [], "events": {}, "nmi": 0, "nmi_stops": [], "found": {},
			"fed_by_name": {}}
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	if rom.size() < 0x300000:
		out.errors.append("rom image not readable")
	img = FileAccess.get_file_as_bytes(str(job.base))
	if img.size() != 0x20000:
		out.errors.append("base image not 128 KiB")
	host = ModeHost.new()            # the pass host with the mode entry (chain/mode_host.gd)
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
	skel.discover()
	for t in skel.found:
		out.found["%06X" % int(t)] = skel.found[t]
	# the timing file (chain-timing/1, validated by the check): per pass its frame and its NMIs
	var tj = JSON.parse_string(FileAccess.get_file_as_string(str(job.timing)))
	var tpass: Array = tj.passes if typeof(tj) == TYPE_DICTIONARY and tj.has("passes") else []
	if tpass.is_empty():
		out.errors.append("timing file empty or unreadable")
	join = bool(job.get("join", false))
	boot_job = job.get("boot", null)
	native_mode_sound = bool(job.get("native_mode_sound", false))
	for fl in job.get("flip", []):
		flip.append([int(fl[0]), int(fl[1]), int(fl[2])])
	var legs: Array = job.legs
	var rows_fh := FileAccess.open(str(job.rows), FileAccess.WRITE)
	var fh := FileAccess.open(str(job.passes), FileAccess.READ)
	var idx := -1
	var leg = null
	var li := 0
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		idx += 1
		_exit_applied = false
		var rec: Dictionary = JSON.parse_string(line)
		apply_rec(rec.pre)
		if leg == null and li < legs.size() and idx == int(legs[li].p0):
			leg = {"name": str(legs[li].name), "p0": int(legs[li].p0), "p1": int(legs[li].p1), "passes": 0,
					"exact": 0, "first_bad": null, "stop": "", "nmi": 0, "events": {}, "excluded_stack": 0,
					"full_compares": 0, "reg_bad": 0, "cell_bad": 0, "f0": int(rec.f), "f1": -1}
			var crossing: bool = legs[li].has("mode") and not joined.is_empty() and str(joined.stop) == ""
			if not crossing:
				mem = {}
			var booted := false
			if li == 0 and boot_job != null and legs[li].has("mode"):
				# port-045: leg 1 from power-on: zero WRAM, the native power-on path to the first mode entry
				joined = run_boot(boot_job)
				crossing = str(joined.stop) == ""
				booted = true
				if not crossing:
					leg.stop = "power-on path: " + str(joined.stop)
					leg["joined"] = joined.duplicate()
			if booted and not crossing:
				pass
			elif crossing:
				# port-045: the chain crossed the title mode's exit: the mode entry runs on the chain's own image
				leg["mode"] = run_mode_joined(legs[li].mode)
				leg["joined"] = joined.duplicate()
			elif legs[li].has("mode"):
				# the leg starts at its mode entry's START image: the native mode entry makes the first pass's entry
				leg["mode"] = run_mode(legs[li].mode)
			else:
				for o in img.size():
					mem[o] = img[o]
				dirty = {}
			bad = {}
			chain_on = true
		if leg == null:
			apply_recorded_exit(rec)
			continue
		if idx >= tpass.size() or int(tpass[idx].f) != int(rec.f):
			leg.stop = "timing has no pass at f%d (pass %d)" % [int(rec.f), idx]
		elif not rec.pre.is_empty() and idx != int(leg.p0):
			leg.stop = "mode entry before f%d inside the leg (%d cells): not native in this run" % [int(rec.f), rec.pre.size()]
		if leg.stop == "":
			nmi_now = tpass[idx].nmi
			cur_frame = int(rec.f)
			leg["last"] = idx >= int(leg.p1) or bool(rec.get("terminal", false))
			var ent := compare_entry(rec, leg)
			if leg.passes == 0 and leg.has("mode"):
				leg.mode["exact"] = ent.is_empty()
				leg.mode["diffs"] = ent.slice(0, 12)
				leg.mode["excluded_stack"] = leg.excluded_stack
				if str(leg.mode.stop) != "":
					leg.stop = "mode entry: " + str(leg.mode.stop)
			leg.passes += 1
			leg.f1 = int(rec.f)
			if ent.is_empty():
				leg.exact += 1
			elif leg.first_bad == null:
				leg.first_bad = {"p": idx, "f": int(rec.f), "diffs": ent.slice(0, 12)}
			var res := run_pass(rec)
			out.passes += 1
			rows_fh.store_line(JSON.stringify({"leg": leg.name, "p": idx, "f": int(rec.f), "entry_ok": ent.is_empty(),
					"entry": ent.slice(0, 4), "inpass": res.diffs.slice(0, 3), "nmi": nmi_n}))
			for n in res.fed:
				out.fed_by_name[n] = int(out.fed_by_name.get(n, 0)) + 1
			if res.stop != "":
				leg.stop = res.stop
		if leg.stop != "" or idx >= int(leg.p1):
			leg.nmi = nmi_n
			leg.events = ev_count.duplicate()
			out.legs.append(leg)
			out.nmi += nmi_n
			nmi_n = 0
			ev_count = {}
			chain_on = false
			if idx < int(leg.p1) and leg.stop == "":
				leg.stop = "recording ended"
			leg = null
			li += 1
			if not _exit_applied:
				apply_recorded_exit(rec)
	if leg != null:
		leg.stop = "recording ended before the leg's last pass"
		leg.nmi = nmi_n
		leg.events = ev_count.duplicate()
		out.legs.append(leg)
	rows_fh.close()
	if job.has("soft_reset"):
		out["soft_reset"] = run_soft_reset(job.soft_reset)
	out.nmi_stops = nmi_stops
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	return 0


var _exit_applied := false


## the recorded image only (the chain's memory never takes recorded WRAM)
func apply_rec(w: Array) -> void:
	for p in w:
		var o := int(p[0])
		img[o] = int(p[1])
		if chain_on:
			dirty[o] = true


## the recorded exit image of a pass: every change in boundary order (the capture's third field)
func apply_recorded_exit(rec: Dictionary) -> void:
	var allw: Array = []
	var k := 0
	for s in rec.segs:
		for p in s.w:
			allw.append([int(p[2]) if p.size() > 2 else 0, k, int(p[0]), int(p[1])])
			k += 1
	allw.sort()
	for q in allw:
		img[int(q[2])] = int(q[3])
		if chain_on:
			dirty[int(q[2])] = true
	_exit_applied = true


## the pass-entry comparison: the chain's image and registers against the recorded entry
func compare_entry(rec: Dictionary, leg: Dictionary) -> Array:
	var diffs := []
	var r: Dictionary = rec["in"]
	# port-079: the engine keeps no register file: the pass-entry registers are not modelled (chain_check prints so);
	# a pass is exact when its game memory is (the cells below)
	var sp := int(r.sp) & 0xFFFF
	var lo := sp & 0xFF00
	leg.excluded_stack = sp - lo + 1
	var cells: Dictionary = {}
	if leg.passes % FULL_EVERY == 0 or bool(leg.get("last", false)):
		leg.full_compares += 1
		for o in img.size():
			cells[o] = true
	else:
		for o in dirty:
			cells[o] = true
		for o in bad:
			cells[o] = true
	var nb := {}
	var wrong := []
	for o in cells:
		if o >= lo and o <= sp:
			continue
		if int(mem.get(o, 0)) != img[o]:
			nb[o] = true
			if wrong.size() < 8:
				wrong.append(o)
	if not nb.is_empty():
		leg.cell_bad += 1
		var ks := nb.keys()
		ks.sort()
		var shown := []
		for o in ks.slice(0, 8):
			shown.append("%05X=%02X/%02X" % [o, int(mem.get(o, 0)), img[o]])
		diffs.append("entry-cells %d differ (chain/recorded) %s" % [nb.size(), " ".join(shown)])
	bad = nb
	dirty = {}
	return diffs


## the NMI's memory surface over the chain: reads the host's view (own over mem), writes both (the NMI's store is
## the cell's latest)
class ChainMem:
	var h
	var r
	func _init(host_, runner_):
		h = host_
		r = runner_
	func rd8(o: int) -> int:
		if h.own.has(o):
			return int(h.own[o])
		return int(r.mem.get(o, 0))
	func wr8(o: int, v: int) -> void:
		r.mem[o] = v & 0xFF
		r.dirty[o] = true
		r.bdirty[o] = true
		if h.own.has(o):
			h.own[o] = v & 0xFF


var stop_exit := false            # the leg ended at the title mode's exit, crossed natively
var terminal_reached := false    # the terminal pass's far exit (80:8034) was reached
var restart_entries: Array = []  # port-184: the tape's boot_timing.restarts (the job's boot field), in order
var restart_taken := 0           # port-184: restart entries taken by after-terminal boots, one per defeat far exit


## port-045 diagnostic (never blocking): the soft reset after the terminal pass: the power-on path from 80:8034 on the
## chain's image (the boot host; the frame waits take native NMIs; the NMI positions outside the waits and the seed
## draw are NOT recorded for the replay: the power-on ones are reused, named as such), compared with the third mode
## entry's recorded start image
func run_soft_reset(sr: Dictionary) -> Dictionary:
	var out := {"ran": false}
	if not terminal_reached:
		out["stop"] = "no terminal pass reached"
		return out
	host.reset()
	host.mem = mem
	host.me_sound_native = true
	host.me_events = {}
	host.me_out = []
	host.me_stops = []
	host.me_nmi_run = 0
	var bt: Dictionary = sr.get("boot", {})
	var why: String = host.boot_run(bt.get("boot_nmi", []), bt.get("boot_seed", []), 0x808034)
	for o in host.own:
		mem[o] = int(host.own[o])
	host.own = {}
	host.view = {}
	out["ran"] = true
	out["stop"] = why
	out["nmi_waits"] = host.me_wait_n
	out["nmi_timing_placed"] = host.be_nmi_i
	out["blocks"] = host.be_blocks
	var start := FileAccess.get_file_as_bytes(str(sr.start))
	var want: Dictionary = sr["in"]
	var sp := int(want.sp) & 0xFFFF
	var lo := sp & 0xFF00
	var n := 0
	var shown := []
	for o in start.size():
		if o >= lo and o <= sp:
			continue
		if int(mem.get(o, 0)) != start[o]:
			n += 1
			if shown.size() < 16:
				shown.append("%05X=%02X/%02X" % [o, int(mem.get(o, 0)), start[o]])
	out["cells_differ"] = n
	out["cells"] = shown
	return out


## port-045: the title mode's exit, native on the mode host over the chain's image, from the pass loop's exit arm
## 8E:E533 to the next mode entry's JSL 80:8CC1 taken (chain/mode_host.gd exit_run); its frame waits take native NMIs
func run_exit() -> Dictionary:
	host.reset()
	host.mem = mem
	host.me_sound_native = true
	host.me_events = {}
	host.me_out = []
	host.me_stops = []
	host.me_nmi_run = 0
	var ph := clk_phase
	clk_phase = "exit"
	if clk != null:
		clk.wait_i = 0
	var why: String = host.exit_run(0x8EE533, 0x808CC1)
	clk_phase = ph
	for o in host.own:
		mem[o] = int(host.own[o])
		dirty[o] = true
	bfull = true
	var r := {"stop": why, "nmi_waits": host.me_wait_n, "events": host.me_events.duplicate(),
			"outputs": host.me_out.size(), "nmi_stops": host.me_stops.duplicate(), "f": cur_frame,
			"kind": "title_exit", "nmi_timing": 0}
	nmi_n += host.me_nmi_run
	host.own = {}
	host.view = {}
	return r


## port-045: the power-on path, native on the boot host from zero WRAM after the reset vector's JML
## (chain/boot_host.gd boot_run) to the first mode entry's JSL 80:8CC1 taken; its NMIs: one per frame wait, the rest at
## the timing's positions (the job's boot field)
func run_boot(bt: Dictionary) -> Dictionary:
	mem = {}
	host.reset()
	host.mem = mem
	host.me_sound_native = true
	host.me_events = {}
	host.me_out = []
	host.me_stops = []
	host.me_nmi_run = 0
	var why: String = host.boot_run(bt.get("boot_nmi", []), bt.get("boot_seed", []))
	for o in host.own:
		mem[o] = int(host.own[o])
		dirty[o] = true
	var r := {"stop": why, "nmi_waits": host.me_wait_n, "nmi_timing": host.be_nmi_run, "blocks": host.be_blocks,
			"events": host.me_events.duplicate(), "outputs": host.me_out.size(), "nmi_stops": host.me_stops.duplicate(),
			"f": 0, "kind": "power_on",
			"seed_draws": host.be_seed_used}
	nmi_n += host.me_nmi_run
	host.own = {}
	host.view = {}
	return r


## port-045: the mode entry on the chain's image after the native title exit: first the chain's image and registers
## are compared with the recorded START image (all 128 KiB, the stack page from $xx00 up to the stack pointer
## excluded and counted), then the native mode entry runs on the chain's image (not the recorded one)
func run_mode_joined(md: Dictionary) -> Dictionary:
	var start := FileAccess.get_file_as_bytes(str(md.start))
	var want: Dictionary = md["in"]
	var sdiffs := []
	var sp := int(want.sp) & 0xFFFF
	var lo := sp & 0xFF00
	var n := 0
	var shown := []
	for o in start.size():
		if o >= lo and o <= sp:
			continue
		if int(mem.get(o, 0)) != start[o]:
			n += 1
			if shown.size() < 12:
				shown.append("%05X=%02X/%02X" % [o, int(mem.get(o, 0)), start[o]])
	if n > 0:
		sdiffs.append("start-cells %d differ (chain/recorded) %s" % [n, " ".join(shown)])
	joined["start_diffs"] = sdiffs
	joined["start_excluded_stack"] = sp - lo + 1
	joined["start_exact"] = sdiffs.is_empty()
	# the mode entry on the chain's image
	host.reset()
	host.mem = mem
	host.me_sounds = md.sounds
	host.me_sound_native = native_mode_sound
	host.me_nmi = md.nmi
	host.me_track = true
	host.me_carry = {}
	host.me_events = {}
	host.me_out = []
	host.me_stops = []
	host.me_nmi_run = 0
	var stop: String = host.mode_entry(0x808CC1, setup_caller(str(joined.get("kind", ""))))
	host.me_track = false
	var r := {"stop": stop, "events": host.me_events.duplicate(), "nmi_run": host.me_nmi_run,
			"nmi_stops": host.me_stops.duplicate(), "outputs": host.me_out.size()}
	mem = host.mem
	for o in host.own:
		mem[o] = int(host.own[o])
	host.own = {}
	host.view = {}
	r["f"] = int(md.f)
	r["nmi"] = int(r.nmi_run)
	r["carry_n"] = host.me_carry.size()
	r["exact"] = false
	r["excluded_stack"] = 0
	r["joined"] = true
	count_ev("mode_entry.sound_8C84F1", int(r.events.get("sound", 0)))
	count_ev("mode_entry.native.sound", int(r.events.get("sound_native", 0)))
	return r


## the native mode entry from its recorded start image and start registers (inputs by name: the timing's NMI
## counts, the sound sender's recorded outcomes); its image becomes the chain's memory, its registers the first
## pass's entry registers
func run_mode(md: Dictionary) -> Dictionary:
	var start := FileAccess.get_file_as_bytes(str(md.start))
	host.me_sound_native = native_mode_sound
	host.reset()
	var image := {}
	for o in start.size():
		image[o] = start[o]
	host.mem = image
	host.me_sounds = md.sounds
	host.me_nmi = md.nmi
	host.me_track = true
	host.me_carry = {}
	host.me_events = {}
	host.me_out = []
	host.me_stops = []
	host.me_nmi_run = 0
	var stop: String = host.mode_entry(0x808CC1, str(md.caller_ret).hex_to_int())   # the recorded caller
	host.me_track = false
	var r := {"stop": stop, "events": host.me_events.duplicate(), "nmi_run": host.me_nmi_run,
			"nmi_stops": host.me_stops.duplicate(), "outputs": host.me_out.size()}
	mem = host.mem
	for o in host.own:
		mem[o] = int(host.own[o])
	host.own = {}
	host.view = {}
	r["f"] = int(md.f)
	r["nmi"] = int(r.nmi_run)
	r["carry_n"] = host.me_carry.size()
	r["exact"] = false
	r["excluded_stack"] = 0
	count_ev("mode_entry.sound_8C84F1", int(r.events.get("sound", 0)))
	count_ev("mode_entry.native.sound", int(r.events.get("sound_native", 0)))
	return r


func native_nmi(where: String) -> void:
	if story_name_on and run_on and not run_q.is_empty():
		story_name_last_row = run_q.pop_front()
		story_name_rows += 1
		story_tail = [0, 0, 0, 0]
		if not map_edit_k.is_empty():
			map_edit_k.pop_front()
	split_n = [0, 0, 0]
	var cm := ChainMem.new(host, self)
	var res := Nmi.run(cm, nmi_input())
	nmi_after(cm)
	nmi_n += 1
	if on_bnd != null:
		host.get_meta("native_events").append(["nmi", where, res.dma])
	if str(res.stop) != "":
		nmi_stops.append("f%d %s: %s" % [cur_frame, where, str(res.stop)])
		cur_diffs.append("nmi-stop %s" % str(res.stop))


var call_nmi_left := 0
const MAP_PASS := 0x90983E                 # port-096: its zero-position run NMIs fire at the call's start
const OBJ_PASS := 0x8FAF5F                 # port-107: the object pass: its zero-position run NMIs fire at its start
const WAIT_CALLS := [0x8CD3E2, 0x8F8979, 0x8EE124]   # calls whose waits own their in-call NMIs
var death_on := false
const RESTART_BOOT_STOP := "restart boot: the tape has no restart boot timing (seed draw 80:81C2; far exit 80:84C9 -> %06X)"
var death_first_blend := false

## The defeat call has coarse call NMIs, not VM producer positions. Its waits and nested polls spend them.
func death_nmi(h, why: String) -> void:
	if call_nmi_left <= 0:
		h.stop("party defeat: no call NMI left at " + why)
		return
	call_nmi_left -= 1
	brec(h, "death_" + why)
	native_nmi("party defeat " + why)
	clk_note("call", 0, why == "wait")

## A zero poll group retains a tick between nested passes. Do not spend it again at loop entry.
func death_scene_point(h, phase: String) -> void:
	if not death_on: return
	if phase == "before_colours" and not death_first_blend:
		death_first_blend = true
		death_nmi(h, "blend")
	elif phase == "before_text":
		nest_last_n = pad_n
	elif phase == "after_song":
		# Recorded defeat call: CPU-time NMIs in its song upload.
		for i in 29: death_nmi(h, "song")


## the shared contract's interrupt hook: a frame wait (80:858C) inside a call takes the call's next native NMI from
## the timing (port-045); the entity loop's polls and the between-call points keep the timing's own placement
func interrupt_point(h, where: String, _k: int) -> void:
	if where == "banner_begin" or where == "banner_end":
		banner_point(h, where)
		return
	if banner_on:
		banner_interrupt(h, where, _k)
		return
	if ring_on:
		ring_point(h, where, _k)
		return
	if SPLIT_STEP.has(where):
		pass_text_split_point(h, where)
		return
	if where == "map_edit":
		while not map_edit_k.is_empty() and int(map_edit_k[0]) == 1 and not run_q.is_empty() \
				and run_le(run_q[0], run_cnt):
			run_fire(h, null, "map_edit")
		return
	if where == "fade":
		fade_point(h)
		return
	if where == "draw":
		if not obj_draws_k.is_empty():
			obj_draw_fire(h, "draw")
		return
	if nest_depth > 0 and (where == "poll" or where.begins_with("call:")):
		if where == "poll" and _k == nest_kk:
			nest_poll_nmi(h)
		return
	if where == "wait" and h == host and host.has_meta("name_screen"):
		name_text_wait()
		return
	if clk_rule and where == "wait" and not run_on:
		rule_wait_nmi(h)
		return
	if run_on and (where == "wait" or where == "step"):
		run_step(h, 2 if where == "wait" else _k, null)
		return
	if where == "step":
		return
	if where == "wait" and call_nmi_left > 0:
		call_nmi_left -= 1
		count_ev("nmi_at_wait", 1)
		if free_run:
			brec_wait(h)
		native_nmi("wait")
		clk_note("call", 0, true)
	elif where == "poll" and free_run and poll_kk >= 0 and not poll_done and _k == poll_kk \
			and bctrl != "poll_callend":
		# port-048 law 1: the poll NMI at the entity loop's LAST frame poll, before its tick read
		poll_done = true
		tail_take_poll_row()
		call_first_nmis(h, call_i, "%06X" % 0x8F97C8, "in_loop")
		if not clk_pass_gate("poll"):
			return
		brec(h, "poll")
		native_nmi("poll %06X" % 0x8F97C8)
		clk_note("poll", poll_kk, false)


## port-099: a frame wait inside the name screen's text drawing (80:858C in the text hosts) takes one NMI on every
## clock, through the mode host like its own frame waits (the boundary record, the logic log); a rule clock's gate
## decides as at any frame wait.
func name_text_wait() -> void:
	var gw: int = host.mode_clock_gate("wait")
	if gw == 2:
		host.stop("clock: NMI withheld at a frame wait: no NMI ends the frame")
		return
	if gw == 1:
		return
	host.run_nmis(1, "wait")
	host.me_wait_n += 1


func count_ev(name: String, n: int = 1) -> void:
	ev_count[name] = int(ev_count.get(name, 0)) + n


func run_pass(rec: Dictionary) -> Dictionary:
	var entry := img.duplicate()
	_exit_applied = false
	# the recorded calls with their nested segments (events, interrupts) in order
	calls = []
	var cur = null
	var only_inner: Dictionary = {}      # cells written by events / interrupts only (inputs by name)
	var by_seg: Dictionary = {}
	var native_at: Dictionary = {}
	for s in rec.segs:
		var k := str(s.kind)
		var native := false
		if k == "call":
			cur = {"seg": s, "inner": []}
			calls.append(cur)
			native_at = {}
		elif k == "skel":
			cur = null
		elif cur != null:
			cur.inner.append(s)
			# port-045: the named in-pass events port-044 runs natively (the RNG step, the sound senders, the VM
			# hosts incl. the text hosts) run natively in the chain too; a segment nested in a native one is native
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
		elif k == "irq":
			unplaced += 1
		for p in s.w:
			if ((k == "event" or k == "event_n") and not native) or k == "irq" or k == "event_w":
				if not by_seg.has(int(p[0])):
					only_inner[int(p[0])] = true
			else:
				by_seg[int(p[0])] = true
				only_inner.erase(int(p[0]))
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
	host.reset()
	host.set_meta("far_pc", -1)
	host.mem = mem
	excluded_stack_top = int(rec["in"].sp) & 0xFFFF            # the recorded pass entry's stack pointer (the stack-page rule)
	excluded_stack_floor = (int(rec.out.sp) + 1) if bool(rec.get("terminal", false)) else 0x20000
	err_n = 0
	var calls_equal := [0]
	recp = {"eq": calls_equal}
	# negative b1: one native cell flipped at this pass's entry (a private job field)
	for fl in flip:
		if int(fl[0]) == int(rec.f):
			var o := int(fl[1])
			mem[o] = int(mem.get(o, 0)) ^ int(fl[2])
			dirty[o] = true
			bdirty[o] = true
	Sound.apu.clear()
	skel.run_pass(host)
	if call_i != calls.size():
		cur_diffs.append("order calls %d recorded %d" % [call_i, calls.size()])
	if not host.errors.is_empty() and host.errors.size() > err_n:
		cur_diffs.append("errors skeleton %s" % str(host.errors.slice(err_n, err_n + 3)))
	var ex: Dictionary = rec.out
	var terminal := bool(rec.get("terminal", false))
	if terminal and int(host.get_meta("far_pc", -1)) != str(rec.far_pc).hex_to_int():
		cur_diffs.append("pass far-exit %06X recorded %s" % [int(host.get_meta("far_pc", -1)), rec.far_pc])
	# the recorded exit image (recorded side only), then the chain's own stores folded into the chain's memory
	apply_recorded_exit(rec)
	for o in host.own:
		mem[o] = int(host.own[o])
		dirty[o] = true
	var want := {}
	for o in by_seg:
		if is_stack(o):
			continue
		if img[o] != entry[o]:
			want[o] = img[o]
	var got := {}
	for o in host.own:
		if is_stack(o) or only_inner.has(o):
			continue
		if int(host.own[o]) != entry[o]:
			got[o] = int(host.own[o])
	cmp_cells("pass", want, got)
	host.own = {}
	host.view = {}
	var stop := ""
	if terminal:
		stop = "terminal pass (the VM's non-returning exit 80:84C9 -> 80:8034)"
		terminal_reached = true
	else:
		# the pass returns; the loop 8E:E518..E514 runs natively to the next pass's JSL
		var lr := PassLoop.run(ChainMem.new(host, self))
		stop = str(lr.stop)
		if join and stop.begins_with("8E:E533"):
			joined = run_exit()
			stop = "" if str(joined.stop) == "" else "title mode's exit: " + str(joined.stop)
			if stop == "":
				stop_exit = true
	return {"diffs": cur_diffs, "fed": fed_names, "calls": calls.size(), "calls_equal": calls_equal[0], "stop": stop}


## The mode setup's caller after the chain's previous stage: the boot's mode call (power-on) or the attract
## dispatcher's (the title mode's exit).
func setup_caller(kind: String) -> int:
	return ModeHost.chain_BOOT_SETUP_CALLER if kind == "power_on" else ModeHost.mode_ATTRACT_SETUP_CALLER


func is_stack(o: int) -> bool:
	return (o <= excluded_stack_top and excluded_stack_top - o < STACK) or (o >= excluded_stack_floor and o < 0x2000)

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
	if banner_on:
		banner_call_begin(h, target)
		return
	if not entry_pcs.is_empty() or entry_all_f != null:
		entry_call(site, target)
	if nest_depth > 0:
		nest_call_begin(h, target)
		return
	if free_run:
		call_begin_free(h, site, target)
		return
	if call_i >= calls.size():
		cur_diffs.append("order extra call %06X at %06X (the recording has %d calls)" % [target, site, calls.size()])
		return
	var c: Dictionary = calls[call_i]
	var s: Dictionary = c.seg
	var name := "%06X" % target
	if str(s.name) != name or str(s.site) != "%06X" % site:
		cur_diffs.append("order call %d %s at %06X recorded %s at %s" % [call_i, name, site, str(s.name), str(s.site)])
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
		# port-045 (port-044's rule): the RNG steps and the senders run natively (counted, values never read)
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
	var vmh_rec := 0
	for e in c.inner:
		if str(e.kind) == "event" and str(e.name) == "vm_host" and int(e.get("depth", 1)) == 1:
			vmh.append(e)
			if not bool(e.get("native", false)):
				vmh_rec += 1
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
	h.waits = 0
	# the recorded in-pass events the chain still CONSUMES (applied from the recording), by name
	count_ev("sound", snd.size())
	count_ev("vm_host", vmh_rec)
	count_ev("draw_other", draws.size())
	# the native NMIs the timing places inside this call: served at the call's frame waits (80:858C), the rest at
	# the call's end
	call_nmi_left = 0
	for t in nmi_now:
		if int(t[0]) == call_i and (str(t[1]) == "call" or str(t[1]) == "run"):   # port-050: run = call here
			call_nmi_left += 1
	# the NMIs the timing places before this call
	for t in nmi_now:
		if int(t[0]) == call_i and str(t[1]) == "before":
			native_nmi("before %s" % name)
	# the frame polls of the entity loop: the native frame counter, k handler rounds before the NMI's tick
	h.polls = []
	if target == 0x8F97C8:
		var cm := ChainMem.new(h, self)
		var c0 := cm.rd8(0x0100) | (cm.rd8(0x0101) << 8)
		var kk := -1
		for t in nmi_now:
			if int(t[0]) == call_i and str(t[1]) == "poll":
				kk = int(t[2])
		if kk < 0:
			cur_diffs.append("timing has no poll NMI for the entity loop call %d" % call_i)
		else:
			for i in kk:
				h.polls.append(c0)
			h.polls.append((c0 + 1) & 0xFFFF)
			poll_kk = kk
	h.poll_i = 0
	for e in c.inner:
		if bool(e.get("before_call", false)) and str(e.kind) != "irq":
			count_ev("event_w", 1)
			for p in e.w:
				var o := int(p[0])
				if is_nmi_cell(o):
					continue
				mem[o] = int(p[1])
				dirty[o] = true
				if h.own.has(o):
					h.own[o] = int(p[1])
				injected[o] = true
	own_before = h.own.duplicate()
	err_n = h.errors.size()


func call_end(h, site: int, target: int, how: String) -> void:
	if banner_on:
		banner_call_end(h, target)
		return
	if nest_depth > 0:
		return
	if free_run:
		call_end_free(h, site, target, how)
		return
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
		if int(hm.get("si", 0)) != hm.get("sounds", []).size():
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
	count_ev("native.rng_step", ran)
	var sran: int = Sound.calls - int(h.get_meta("sound_calls0", Sound.calls))
	if sran != int(h.get_meta("sound_rec", 0)):
		cur_diffs.append("sound_calls %s ran %d recorded %d" % [name, sran, int(h.get_meta("sound_rec", 0))])
	count_ev("native.sound", sran)
	if how == "system" and h.polls.size() != h.poll_i and target == 0x8F97C8:
		cur_diffs.append("polls %s consumed %d recorded %d" % [name, h.poll_i, h.polls.size()])
	prev_how = how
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
	var lw2 := last_writes(c, true)
	for o in lw2:
		if lw2[o][1]:
			continue                           # the call's own store is the last one
		mem[o] = int(lw2[o][0])                # below the call's own stores and the events' view
		dirty[o] = true
		if h.own.has(o):
			h.own[o] = int(lw2[o][0])
		injected[o] = true
	for t in nmi_now:
		if int(t[0]) == call_i - 1 and str(t[1]) == "poll":
			native_nmi("%s %s" % [str(t[1]), name])
	while call_nmi_left > 0:
		call_nmi_left -= 1
		native_nmi("call %s" % name)
	if cur_diffs.size() == n0:
		recp.eq[0] += 1
	if how == "fed":
		fed_names.append(name)


## an absent system's call: its recorded outcome by name (the call segment's cells and exit registers)
func feed_call(site: int, target: int) -> void:
	if call_i >= calls.size():
		host.errors.append("fed call %06X at %06X: no recorded call left" % [target, site])
		return
	apply_seg(calls[call_i].seg)


## The last write of each cell in a call: the call's own changes and those of the named events and interrupts inside
## it, ordered by the capture's boundary number (third field; captures without it order the call before its inner
## segments). Returns {cell: [value, by_call]}.
func last_writes(c: Dictionary, chain: bool = false) -> Dictionary:
	var out := {}
	var segs: Array = [[c.seg, true]]
	for e in c.inner:
		if chain and str(e.kind) == "irq":
			continue                           # the chain's NMIs are native (never the recorded cells)
		if chain and str(e.kind) == "event_w":
			# a stepped small call's non-own cells: the NMI cells an interrupt inside it left are native
			var keep := {"kind": e.kind, "w": [], "before_call": e.get("before_call", false)}
			for p in e.w:
				if not is_nmi_cell(int(p[0])):
					keep.w.append(p)
			segs.append([keep, false])
			continue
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


## the WRAM cells the NMI's stores can reach (nmi.gd): the frame counter $0100..$0103, the joypad words
## $0104/$0105 and $0EC8/$0EC9, the hook $0125..$0129, the VRAM queue index $013B/$013C, $1170/$1171, the edit ring
## index $1174/$1175 and its markers $11F7..$1276, the CGRAM queue index $1292/$1293
static func is_nmi_cell(o: int) -> bool:
	return (o >= 0x0100 and o <= 0x0105) or o == 0x0EC8 or o == 0x0EC9 or (o >= 0x0125 and o <= 0x0129) \
			or o == 0x013B or o == 0x013C or o == 0x1170 or o == 0x1171 or o == 0x1174 or o == 0x1175 \
			or (o >= 0x11F7 and o <= 0x1276) or o == 0x1292 or o == 0x1293


# ---- port-046: the recording-free mode ----------------------------------------------------------------------------
## Job field `free`: the run is driven by the gated ROM, the imported scene/zone tables, the chain timing
## (chain-timing/2: per pass its frame and its NMIs [call index, poll|call|before, k]; per mode entry its NMI phase
## counts) and the boot timing (the power-on path's NMI positions and the seed draw 80:81C2) only: no capture call
## list, no recorded host target, no recorded WRAM, image or event. The passes follow each other natively (the pass
## loop 8E:E514, the title mode's exit 8E:E533 -> the next mode entry, the terminal pass's far exit), the timing's
## pass rows are consumed in order. Optional `compare` {passes: a prepared capture, base: its base.bin}: the
## pass-entry compare of port-043..045 over the same run (the recorded side is read only to compare; it is never
## applied to the chain). Rows: per pass its frame and in-pass diffs; every DIGEST_EVERY passes and at the end the
## md5 of the chain's 128 KiB image and the entry registers (the two modes' runs are compared by these).
var free_run := false
var free_rows = null
const DIGEST_EVERY := 25


func replay_free(job: Dictionary, out_path: String) -> int:
	free_run = true
	entry_setup()
	# port-108: where the original took its object pass NMIs, in the pass's RNG draws (the loaded tape's
	# obj_nmi_draws column; none outside a measured tape run)
	obj_draw_rows = {}
	for r in TapeRows.obj_nmi_draw_rows():
		obj_draw_rows["%d:%d" % [int(r[0]), int(r[1])]] = r[2]
	# port-108: where the original took a stepped call's 'call' NMIs, in the bank-$7F bytes the call stored before
	# them (the loaded tape's call_nmi_stores column)
	store_rows = {}
	for r in TapeRows.call_nmi_store_rows():
		store_rows["%d:%d" % [int(r[0]), int(r[1])]] = r[2]
	# port-108: the VM loop's NMIs that came right after a completed palette fade (the tape's vm_nmi_fades column)
	fade_rows = {}
	for r in TapeRows.vm_nmi_fade_rows():
		fade_rows["%d:%d" % [int(r[0]), int(r[1])]] = r[2]
	map_edit_rows = {}
	for r in TapeRows.map_nmi_edit_rows():
		map_edit_rows["%d:%d" % [int(r[0]), int(r[1])]] = r[2]
	intro_rows = {}
	for r in TapeRows.vm_intro_nmi_rows():
		intro_rows["%d:%d" % [int(r[0]), int(r[1])]] = int(r[2])
	# port-084: the driver's echo tracked (a send's wait may run out, as after the soft reset); the whole-run APU byte
	# stream collected when the environment names a file for it (ENGINE_APU_STREAM)
	Sound.echo_law = true
	Sound.driver_echo = Sound.DRIVER_START_ECHO
	Sound.stream = []
	Sound.stream_frame = 0
	Sound.stream_on = OS.get_environment("ENGINE_APU_STREAM") != ""
	# port-086: the live sound chip (native/audio/feeder.gd; one line `sound off: ...` unless audible.py set it up)
	Feeder.start()
	var out := {"passes": 0, "errors": [], "segments": [], "nmi": 0, "nmi_stops": [], "free": true,
			"inputs": [], "terminal": false, "digests": 0, "fed_by_name": {}}
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	out.inputs.append("rom")
	if rom.size() < 0x300000:
		out.errors.append("rom image not readable")
	host = ModeHost.new()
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
	out.inputs.append("scene_gen")
	host.set_meta("scene_zones", zones)
	host.set_meta("free", true)
	bnd_setup(job)
	pad_setup(job)
	host.hooks = self
	host.feed = func(site, target): free_feed(site, target)
	skel = Skeleton.new()
	skel.discover()
	# port-106: the text hosts' nested frame-logic pass (8C:A5E2 / A6DE / A7DE) runs through the runner
	host.set_meta("nested_pass", func(hh, site): nested_pass(hh, site))
	# port-091: the clock (chain/clock.gd): tape = the timing file + the boot timing (unchanged); hybrid = the rule +
	# the policy input (job clock.policy); native = the rule + the native policy (no timing input)
	var cj: Variant = job.get("clock", {})
	var ckind := str((cj as Dictionary).get("kind", "tape")) if typeof(cj) == TYPE_DICTIONARY else "tape"
	var tj = null
	if ckind == "tape":
		tj = JSON.parse_string(FileAccess.get_file_as_string(str(job.timing)))
		out.inputs.append("timing")
	clk = Clock.make(job, tj)
	clk_rule = clk.rule
	out["clock"] = clk.kind
	if clk.error != "":
		out.errors.append(clk.error)
	if ckind == "tape":
		if not job.has("boot"):
			out.errors.append("no boot timing (the recording-free run starts at power-on)")
		out.inputs.append("boot")
	else:
		out.inputs.append("clock " + ckind + (" (policy input)" if ckind == "hybrid" else " (no timing input)"))
	clk_out = str(job.get("clock_out", ""))
	var binp: Dictionary = clk.boot_inputs(job.get("boot", {}))
	# port-184: the tape's restart entries ride the job's boot field (the whole boot timing; tape.gd keeps it
	# whole): one closed entry per restart, taken in order by the after-terminal boots (restart_boot_bt)
	var boot_job: Dictionary = job.get("boot", {}) if typeof(job.get("boot", {})) == TYPE_DICTIONARY else {}
	restart_entries = boot_job.get("restarts", []) if typeof(boot_job.get("restarts", [])) == TYPE_ARRAY else []
	if clk_rule:
		host.set_meta("clock_gate", Callable(self, "clk_mode_gate"))
	native_mode_sound = true
	for fl in job.get("flip", []):
		flip.append([int(fl[0]), int(fl[1]), int(fl[2])])
	var cmp: Dictionary = job.get("compare", {})
	var cfh = null
	if not cmp.is_empty():
		img = FileAccess.get_file_as_bytes(str(cmp.base))
		cfh = FileAccess.open(str(cmp.passes), FileAccess.READ)
		out.inputs.append("compare (recorded side only)")
	else:
		img = PackedByteArray()
		img.resize(0x20000)
	free_rows = FileAccess.open(str(job.rows), FileAccess.WRITE)
	if not out.errors.is_empty():
		return free_finish(out, out_path)
	# the power-on path from zero WRAM to the first mode entry's JSL 80:8CC1
	clk_phase = "boot"
	clk_index = 0
	bnd_boot_start(job.boot if ckind == "tape" else {"boot_nmi": [], "boot_waits": 0, "boot_f1": int(binp.lead)})
	joined = run_boot(binp)
	bfull = true
	out["power_on"] = joined.duplicate()
	clk_boot_end(binp, int((job.get("boot", {}) as Dictionary).get("boot_f1", -1)) if ckind == "tape" else -1)
	if str(joined.stop) != "":
		out.errors.append("power-on path: " + str(joined.stop))
		return free_finish(out, out_path)
	var pass_i := 0
	var mode_i := 0
	while true:
		if mode_i >= clk.mode_count():
			out.errors.append("timing has no mode entry %d" % mode_i)
			break
		if clk_stop != "":
			break
		var leg := {"name": "seg%d" % mode_i, "passes": 0, "compared": 0, "exact": 0, "first_bad": null, "stop": "",
				"nmi": 0, "f0": -1, "f1": -1, "reg_bad": 0, "cell_bad": 0, "full_compares": 0, "excluded_stack": 0,
				"diff_passes": 0, "first_diff": null, "events": {}}
		var mf: int = clk.mode_frame(mode_i, nmi_count())
		Sound.stream_frame = mf
		clk_phase = "mode"
		clk_index = mode_i
		clk.wait_i = 0
		clk.anchors.append(["mode", mode_i, mf, nmi_count()])
		leg["mode"] = run_mode_free(clk.tmodes[mode_i] if ckind == "tape" else {"f": mf, "nmi": [
				["setup", int(clk.mode_nmi(mode_i).setup)], ["zone", int(clk.mode_nmi(mode_i).zone)]]})
		clk.prod_modes.append({"f": mf, "nmi": [["setup", host.me_setup_ran], ["zone", host.me_zone_ran]]})
		clk.anchors.append(["mode_end", mode_i, mf, nmi_count(), host.me_zone_waits])
		clk.mode_done(mode_i)
		clk_phase = "pass"
		mode_i += 1
		if str(leg.mode.stop) != "":
			leg.stop = "mode entry: " + str(leg.mode.stop)
			out.segments.append(leg)
			break
		chain_on = true
		dirty = {}
		bad = {}
		var crossed := false
		while true:
			# port-116: a tape with the rest of the tail's last pass (the resumed row, --chain-stop) holds the tail at
			# that row: the tail passes play from the lumped rows while they last, the row's own entries join the pass
			# that reaches 8C:D2CE (far_end_resume)
			var tail_pass: bool = tail_live() and (pass_i >= clk.pass_count() or pass_i == tail_hold_i)
			if pass_i >= clk.pass_count() and not tail_pass:
				leg.stop = "timing has no pass %d" % pass_i
				break
			if host.has_meta("boundary_closed") and clk != null and clk.kind == "native" and clk.horizon < 0:
				# port-123: a game run (the native clock, no horizon) stops with its consumer — its picture path
				# ended or its session budget ran out. The tape and hybrid clocks and a horizon'd native run keep
				# their own ends (the timing's passes, the policy's, the horizon stop).
				leg.stop = "the boundary consumer closed at b%d (the picture path ended; the run stops with it)" % [
					int(host.get_meta("boundary_closed", -1))]
				break
			if tail_pass:
				# port-114: a pass of the flight's tail (the tape's lumped terminal pass): its NMIs come from the tail's
				# rows (tail_polls / tail_rows), its frame from the labels the NMIs reached
				nmi_now = []
				cur_frame = maxi(cur_frame + 1, blabel - LABEL_AFTER)
				count_ev("tail_passes", 1)
				var rng_now := ""
				for o in range(0x0133, 0x013B):
					rng_now += "%02X" % (int(mem.get(o, 0)) & 0xFF)
				tail_steps_log.append([cur_frame, blabel, RngStep.steps, rng_now])
			else:
				nmi_now = clk.pass_nmi(pass_i)
				cur_frame = clk.pass_frame(pass_i, nmi_count())
			if clk.horizon >= 0 and cur_frame > clk.horizon:
				leg.stop = "clock: horizon f%d reached before the terminal pass (pass %d)" % [clk.horizon, pass_i]
				break
			clk_index = pass_i
			clk.pass_begin(pass_i, cur_frame)
			clk.anchors.append(["pass", pass_i, cur_frame, nmi_count()])
			if leg.f0 < 0:
				leg.f0 = cur_frame
			leg.f1 = cur_frame
			var rec = null
			if cfh != null:
				var line: String = cfh.get_line()
				rec = JSON.parse_string(line) if line != "" else null
				if rec == null or int(rec.f) != cur_frame:
					leg.stop = "compare: the capture has no pass at f%d (pass %d)" % [cur_frame, pass_i]
					break
				apply_rec(rec.pre)
				leg["last"] = bool(rec.get("terminal", false))
				var ent := compare_entry(rec, leg)
				leg.compared += 1
				if ent.is_empty():
					leg.exact += 1
				elif leg.first_bad == null:
					leg.first_bad = {"p": pass_i, "f": cur_frame, "diffs": ent.slice(0, 12)}
			if pass_i % DIGEST_EVERY == 0:
				free_digest(pass_i, "entry")
				out.digests += 1
			bsync(cur_frame, "pass")
			Sound.stream_frame = cur_frame
			gap_left = 0 if tail_pass and pass_i == tail_hold_i else clk.pass_nmiless(pass_i)
			loop_pass_i = pass_i
			var res := run_pass_free()
			if clk.log_on:
				clk.plog.append({"p": pass_i, "f": cur_frame, "at_wait": clk_at_wait, "fired": clk.cur.size()})
			clk_at_wait = []
			leg.passes += 1
			out.passes += 1
			if not res.diffs.is_empty():
				leg.diff_passes += 1
				if leg.first_diff == null:
					leg.first_diff = {"p": pass_i, "f": cur_frame, "diffs": res.diffs.slice(0, 6)}
			free_rows.store_line(JSON.stringify({"seg": leg.name, "p": pass_i, "f": cur_frame,
					"diffs": res.diffs.slice(0, 3), "nmi": nmi_n}))
			if rec != null:
				if res.terminal and int(res.far) != str(rec.get("far_pc", "-1")).hex_to_int():
					leg.stop = "terminal far exit %06X, the capture %s" % [int(res.far), str(rec.get("far_pc", ""))]
				apply_recorded_exit(rec)   # the recorded side only (the next entry's compare)
			if not (tail_pass and pass_i == tail_hold_i) or resume_taken:
				if resume_taken and pass_i == tail_hold_i:
					tail_hold_i = -1          # port-116: the resumed row is this pass's rest: taken
				pass_i += 1
			if res.terminal:
				out.terminal = true
				if leg.stop == "":
					leg.stop = "terminal pass (the VM's non-returning exit, far pc %06X)" % int(res.far)
				if (on_bnd != null or bool(job.get("second_cycle_chain", false))) and bool(job.get("after_terminal", true)):
					# port-184: the after-terminal boot's timing (restart_boot_bt): the defeat restart's own
					# recorded restart timing, the attract reset's power-on timing, or the named stop when the
					# tape has no entry left for a defeat far exit
					var rb: Dictionary = restart_boot_bt(bool(res.get("restart", false)), binp, int(res.far))
					if str(rb.stop) != "":
						leg.stop = str(rb.stop)
						break
					out["after_terminal"] = bnd_after_terminal(rb.boot,
							(int(clk.tmodes[mode_i].f) if mode_i < clk.mode_count() else -1) if ckind == "tape" else -2,
							mode_i, str(rb.boot_timing))
					# port-084: the second cycle - the reset's boot path ended in its mode call (80:B3D6), so the next
					# mode entry and its passes follow on the tape's timing as after power-on
					if (bool(job.get("second_cycle", false)) or bool(job.get("second_cycle_chain", false))) \
							and bool(out.after_terminal.get("mode_call", false)) \
							and mode_i < clk.mode_count():
						var mf2: int = clk.mode_frame(mode_i, nmi_count())
						joined = {"kind": "power_on", "stop": "", "f": mf2}
						out["second_cycle"] = {"mode_f": mf2, "from_pass": pass_i}
						crossed = true
				break
			if str(res.stop) == "title_exit":
				crossed = true
				leg["joined"] = joined.duplicate()
				break
			if str(res.stop) != "":
				leg.stop = str(res.stop)
				break
			if clk_stop != "":
				leg.stop = clk_stop
				break
			clk.pass_done(pass_i - 1)
		leg.nmi = nmi_n
		leg.events = ev_count.duplicate()
		ev_count = {}
		out.nmi += nmi_n
		nmi_done += nmi_n
		nmi_n = 0
		chain_on = false
		out.segments.append(leg)
		if not crossed:
			break
	free_digest(pass_i, "end")
	out.digests += 1
	out["boundary"] = bnd_out()
	out["pad"] = pad_out()
	if not name_rows.is_empty():
		out["name"] = {"nmis": name_rows, "uploads": name_uploads}
	if out.pad.has("error"):
		out.errors.append(str(out.pad.error))
	return free_finish(out, out_path)


func free_finish(out: Dictionary, out_path: String) -> int:
	Feeder.finish()
	entry_finish(out)
	if clk != null:
		out["clock_stop"] = clk_stop
		out["clock_withheld"] = clk.withheld.size()
		if clk_out != "":
			var cf := FileAccess.open(clk_out, FileAccess.WRITE)
			if cf != null:
				cf.store_string(JSON.stringify(clk.produced()) + "\n")
				cf.close()
				out["clock_out"] = clk_out
			else:
				out.errors.append("clock: cannot write the produced timing %s" % clk_out)
	if free_rows != null:
		free_rows.close()
	if Sound.stream_on:
		out["apu_stream"] = write_apu_stream(OS.get_environment("ENGINE_APU_STREAM"))
	out.nmi_stops = nmi_stops
	# port-114: the RNG state at the run's end (7E:0133..013A, the four words 80:859B steps): the tail's 484 draws
	# leave their mark here and nowhere in the black pictures; RUNNER_WRAM_OUT names a file for the whole 128 KiB image
	var rng_hex := ""
	for o in range(0x0133, 0x013B):
		rng_hex += "%02X" % (int(mem.get(o, 0)) & 0xFF)
	out["end_rng_cells"] = rng_hex
	out["end_rng_steps"] = RngStep.steps
	out["e7x_rng"] = tail_rng_at_return
	out["tail_steps_log"] = tail_steps_log
	var vm_ops: Array = host.get_meta("vm_pass_ops", [])
	out["end_vm_ops"] = vm_ops.slice(maxi(0, vm_ops.size() - 60))
	var wram_out := OS.get_environment("RUNNER_WRAM_OUT")
	if wram_out != "":
		var image := PackedByteArray()
		image.resize(0x20000)
		for o in mem:
			if int(o) >= 0 and int(o) < 0x20000:
				image[int(o)] = int(mem[o]) & 0xFF
		var wf := FileAccess.open(wram_out, FileAccess.WRITE)
		if wf != null:
			wf.store_buffer(image)
			wf.close()
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	return 0


## port-084: the whole-run APU byte stream, one write per line `<frame> <port 0-3> <byte hex>`
func write_apu_stream(path: String) -> Dictionary:
	var fa := FileAccess.open(path, FileAccess.WRITE)
	if fa == null:
		return {"path": path, "error": "cannot write"}
	for e in Sound.stream:
		fa.store_line("%d %d %02X" % [int(e[0]), int(e[1]), int(e[2])])
	fa.close()
	return {"path": path, "writes": Sound.stream.size()}


## the md5 of the chain's whole 128 KiB image (cells never written read 0) with the entry registers
func free_digest(p: int, at: String) -> void:
	var b := PackedByteArray()
	b.resize(0x20000)
	for o in mem:
		var oo := int(o)
		if oo >= 0 and oo < 0x20000:
			b[oo] = int(mem[o]) & 0xFF
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_MD5)
	hc.update(b)
	var md := hc.finish().hex_encode()
	free_rows.store_line(JSON.stringify({"digest": md, "at": at, "p": p, "f": cur_frame,
			"regs": ""}))


## a mode entry on the chain's image (after the power-on path or the title mode's exit): its NMIs from the timing's
## phase counts, the sender native, no recorded start image or sound outcome
func run_mode_free(mt: Dictionary) -> Dictionary:
	# port-104: after a committed name the next mode (the prologue) is no longer the name screen: its frame waits
	# take the clock's NMIs as any mode's; the NAME SET log goes on (tag `prologue`) for the logic check's pairing
	if host.has_meta("name_screen"):
		host.remove_meta("name_screen")
		host.set_meta("name_log", "prologue")
		Rows.tiles = true                     # port-106: the zone tile loads go to the provider as rows
	bsync(int(mt.f), "mode")
	host.reset()
	host.mem = mem
	host.me_sounds = []
	host.me_sound_native = true
	var nm := {}
	for e in mt.nmi:
		nm[str(e[0])] = int(e[1])
	host.me_nmi = nm
	host.me_zone_rule = clk_rule
	host.me_track = true
	host.me_carry = {}
	host.me_events = {}
	host.me_out = []
	host.me_stops = []
	host.me_nmi_run = 0
	var stop: String = host.mode_entry(0x808CC1, setup_caller(str(joined.get("kind", ""))))
	host.me_track = false
	var r := {"stop": stop, "events": host.me_events.duplicate(), "nmi_run": host.me_nmi_run,
			"nmi_stops": host.me_stops.duplicate(), "outputs": host.me_out.size(), "f": int(mt.f),
			"zone_loader_waits": host.me_zone_waits, "zone_word": -1}
	for zo in host.me_out:
		if str(zo[0]) == "zone_load":
			r["zone_word"] = int(zo[1])
			zone_word_now = int(zo[1])      # port-123: the entry log's zone word (the cell $0ADB)
	mem = host.mem
	for o in host.own:
		mem[o] = int(host.own[o])
	bfull = true
	host.own = {}
	host.view = {}
	nmi_n += int(r.nmi_run)
	count_ev("mode_entry.native.sound", int(r.events.get("sound_native", 0)))
	count_ev("mode_entry.sound_8C84F1", int(r.events.get("sound", 0)))
	return r


const BND_CLOSED := "the boundary consumer closed"   # port-137: the nested wait's close stop, verbatim


## one pass on the chain's image: the skeleton's calls run natively, the timing's NMIs at their places
func run_pass_free() -> Dictionary:
	call_i = 0
	cur_diffs = []
	host.reset()
	host.set_meta("far_pc", -1)
	host.set_meta("logic_frame", cur_frame)
	host.mem = mem
	excluded_stack_floor = 0x20000
	err_n = host.errors.size()
	var err0 := err_n
	for fl in flip:
		if int(fl[0]) == cur_frame:
			var o := int(fl[1])
			mem[o] = int(mem.get(o, 0)) ^ int(fl[2])
			dirty[o] = true
			bdirty[o] = true
	Sound.apu.clear()
	skel.run_pass(host)
	var want_calls := 0
	for t in nmi_now:
		want_calls = max(want_calls, int(t[0]) + 1)
	if call_i < want_calls:
		cur_diffs.append("timing places an NMI at call %d, the pass made %d calls" % [want_calls - 1, call_i])
	if host.errors.size() > err0:
		cur_diffs.append("errors skeleton %s" % str(host.errors.slice(err0, err0 + 3)))
	var far := int(host.get_meta("far_pc", -1))
	for o in host.own:
		mem[o] = int(host.own[o])
		dirty[o] = true
		bdirty[o] = true
	host.own = {}
	host.view = {}
	if far >= 0 and bool(host.get_meta("defeat_restart", false)):
		# The death path's far exit lands in the boot code: the game's own restart, a terminal pass the loop
		# recognizes by the restart flag. Its after-terminal boot takes the tape's own recorded restart timing
		# (restart_boot_bt); the power-on path's boot timing and seed are never reused — the restart's seed draw
		# (80:81C2) reads the PPU counters. A defeat far exit with no restart entry left stops there by name.
		host.set_meta("defeat_restart", false)
		terminal_reached = true
		return {"diffs": cur_diffs, "stop": "", "terminal": true, "far": far, "restart": true}
	if far >= 0:
		terminal_reached = true
		return {"diffs": cur_diffs, "stop": "", "terminal": true, "far": far}
	# port-108: the room ends at the original's first entry of the fight's start (80:B02E, 8F:B691, 90:81B3: the
	# first of them the port reaches; vm/handlers.gd stop_fight_start names it by address): the run ends there.
	# port-110: the fight plays; the room ends at the first entry of 80:BC00 (vm/handlers.gd STOP_NEXT_SCENE)
	for k in range(err0, host.errors.size()):
		if str(host.errors[k]).contains(Handlers.STOP_FIGHT) or str(host.errors[k]).contains(Handlers.STOP_NEXT_SCENE):
			return {"diffs": cur_diffs, "stop": "room: %s (in the pass of f%d)" % [str(host.errors[k]), cur_frame],
					"terminal": false, "far": -1}
	# port-137: the nested wait's consumer close is a stop by name, never a set-aside routine: surface it
	# verbatim so the run's stop reads the close (the wrap below would read it as a set-aside stop)
	for k in range(err0, host.errors.size()):
		if str(host.errors[k]).begins_with(BND_CLOSED):
			return {"diffs": cur_diffs, "stop": str(host.errors[k]), "terminal": false, "far": -1}
	# port-104: in the prologue (after a committed name) a pass whose engine stopped by name (an arm or routine the
	# port does not have yet) ends the run there, by that name
	if host.has_meta("name_log") and host.errors.size() > err0:
		return {"diffs": cur_diffs, "stop": "prologue: set aside at f%d: %s" % [cur_frame, str(host.errors[err0])],
				"terminal": false, "far": -1}
	var lr := PassLoop.run(ChainMem.new(host, self))
	var stop := str(lr.stop)
	if stop.begins_with("8E:E533"):
		joined = run_exit()
		stop = "title_exit" if str(joined.stop) == "" else "title mode's exit: " + str(joined.stop)
	elif stop.begins_with("8E:E4E1") or stop.begins_with("8E:E500"):
		stop = run_ring_menu(stop.begins_with("8E:E500"))
	return {"diffs": cur_diffs, "stop": stop, "terminal": false, "far": -1}


## port-146: the pass loop's ring arm (8E:E4E1 the boy's, 8E:E500 the dog's) runs the ring menu natively
## (engine/ring/ring.gd) between the two passes: every frame wait of the ring takes the frame's NMI (the boundary
## record, then the native NMI; a rule clock's gate decides as at any frame wait), the frame after a title text takes
## its NMI inside its work (ring.gd overrun_point). The ring's NMIs fill the frames the tape counts between the passes.
## Its stores fold into the chain's memory; a routine the ring does not have yet ends the run by its name. The loop
## then goes on at 8E:E514 (the arm's JMP): the next pass.
const Ring = preload("res://engine/ring/ring.gd")
var ring_on := false
var ring_nmis := 0
var ring_frame0 := 0                    # the frame the ring opened after (its first frame's NMI ends ring_frame0 + 1)
var ring_wait_set := {}                 # the recorded frame-wait frames (boot_wait_frames) as a set

var story_name_on := false
var story_name_last_row: Array = []
var story_name_rows := 0
## port-170: the shop ring's producer steps after its last NMI (the ring's tail, counted per class): the call's
## run position after the ring is the last consumed row's counts plus these, so the VM's next wait takes its row.
var story_tail_on := false
var story_tail := [0, 0, 0, 0]


## A modal screen inside a VM call owns its frame waits and text cuts, not producer-step NMIs.
## Like the flight, it consumes the call's run positions and resumes from the last consumed counts.
func run_story_name(vm) -> void:
	story_name_on = true
	story_name_last_row = []
	story_name_rows = 0
	ring_on = true
	ring_nmis = 0
	ring_frame0 = next_nmi_frame() - 2 if not pad_nmi_frames.is_empty() else cur_frame
	host.set_meta("name_screen", "party")
	StoryName.new(host).run_story(vm, Ring.new(host))
	host.remove_meta("name_screen")
	ring_on = false
	story_name_on = false
	if run_on and not story_name_last_row.is_empty():
		for i in 4:
			run_cnt[i] = int(story_name_last_row[i])
	count_ev("story_name_run_rows", story_name_rows)


## port-165: VM opcode 63 (8C:E376), the formula screen (engine/chain/formula_screen.gd), modal inside the VM call
## as the name screen above: its frame waits and text cuts take the ring's NMI points, the call's run positions are
## consumed and resumed from the last consumed counts.
func run_story_formula(_vm) -> void:
	story_name_on = true
	story_name_last_row = []
	story_name_rows = 0
	ring_on = true
	ring_nmis = 0
	ring_frame0 = next_nmi_frame() - 2 if not pad_nmi_frames.is_empty() else cur_frame
	FormulaScreen.new(host).run_story()
	ring_on = false
	story_name_on = false
	if run_on and not story_name_last_row.is_empty():
		for i in 4:
			run_cnt[i] = int(story_name_last_row[i])
	count_ev("story_formula_run_rows", story_name_rows)


func run_story_shop(evaluation: Dictionary) -> void:
	story_name_on = true
	story_name_last_row = []
	story_name_rows = 0
	ring_on = true
	ring_nmis = 0
	ring_frame0 = next_nmi_frame() - 2 if not pad_nmi_frames.is_empty() else cur_frame
	story_tail_on = true
	story_tail = [0, 0, 0, 0]
	Ring.new(host).shop(int(evaluation.stack_top))
	ring_on = false
	story_name_on = false
	story_tail_on = false
	if run_on and not story_name_last_row.is_empty():
		for i in 4:
			run_cnt[i] = int(story_name_last_row[i]) + int(story_tail[i])
	count_ev("story_shop_run_rows", story_name_rows)


func run_ring_menu(dog: bool) -> String:
	var err0: int = host.errors.size()
	var label0 := blabel
	host.own = {}
	host.view = {}
	ring_on = true
	ring_nmis = 0
	ring_frame0 = cur_frame
	host.split_steps = not split_rec.is_empty()
	Ring.new(host).pass_loop_arm(dog)
	host.split_steps = not split_rec.is_empty()
	ring_on = false
	count_ev("ring_menu_nmis", ring_nmis)
	# the ring's frames in the boundary census (native-out.json): the labels it opened and closed at, its NMIs
	bnamed["ring_menu_open_label f%d" % cur_frame] = label0
	bnamed["ring_menu_close_label f%d" % cur_frame] = blabel
	bnamed["ring_menu_nmis f%d" % cur_frame] = ring_nmis
	for o in host.own:
		mem[o] = int(host.own[o])
		dirty[o] = true
		bdirty[o] = true
	host.own = {}
	host.view = {}
	if host.errors.size() > err0:
		return "ring menu at f%d: %s" % [cur_frame, str(host.errors[err0])]
	if clk_stop != "":
		return clk_stop
	return ""


## port-147: whether a ring frame takes its NMI inside its work: a CPU-time race of the original (the same title
## draw overruns its frame or not by the frame's other work). On a recorded clock the tape's NMI-wait column
## (job boot_wait_frames, a recorded input like the chain timing) says it: the frame whose logic never entered the
## frame wait 80:858C took its NMI inside its work. Without it (the native clock) the ring's own guess `asked`
## decides (ring.gd: the frame after a title text, the weapon ring's name).
## `asked` bit 0: the native guess; bit 1 (RING_LEAVE_LAST): the point leaves the last of a run of in-work frames
## to a later point (the status screen's draw leaves it to its loop's set-up, where it lands after the colour loads).
const RING_LEAVE_LAST := 2

func ring_overrun_due(asked: int) -> bool:
	if bwaits.is_empty():
		return (asked & 1) == 1
	if ring_wait_set.is_empty():
		for w in bwaits:
			ring_wait_set[int(w)] = true
	# the ring's next NMI ends frame ring_frame0 + 1 + ring_nmis; the column's flag of frame f (Tape.wait_flag) is the
	# logic of the frame that NMI ends
	var f := ring_frame0 + 1 + ring_nmis
	if ring_wait_set.has(f):
		return false
	return (asked & RING_LEAVE_LAST) == 0 or not ring_wait_set.has(f + 1)


## port-150: the text NMI split (a recorded input, job text_nmi_splits from the tape's column; tape clock only): per
## frame whose NMI the original took after text work since its previous NMI, the counts of the native steps since
## then (glyph-draw tile-buffer stores, completed enqueues, fill tile DMAs) and the class of the work it split
## (1 glyph store, 2 / 3 an enqueue before / after its end moved, 4 a fill DMA, 5 other work). The text host and the
## queue call the point BEFORE each step (split_store / split_enqueue / split_fill). Classes 1..4: the frame's NMI
## fires at the point where the counts since the port's previous NMI equal the record (an enqueue split before its
## end moved is the point before its end store), and the frame's ring_overrun points stand aside. Class 5: the
## frame's own ring_overrun points stay, taken only while the counts equal the record. Every record: at the latest
## at the point whose step would carry a count past the record (the step runs after the NMI). Frames without a
## record keep today's points; the own clock keeps its own guesses (overrun_point, nmi_before_last_request,
## text_run_with_nmi).
const SPLIT_GLYPH := 1
const SPLIT_FILL := 4
const SPLIT_OTHER := 5
const SPLIT_STEP := {"split_store": 0, "split_enqueue": 1, "split_fill": 2}
var split_rec := {}                     # frame -> [class, stores, enqueues, fills]
var split_n := [0, 0, 0]                # the native steps since the previous NMI: stores, enqueues, fills
var split_done := {}                    # the record frames whose NMI was placed


func split_due() -> bool:
	var f := ring_frame0 + 1 + ring_nmis
	return split_rec.has(f) and not split_done.has(f)


func split_at_record() -> bool:
	var r: Array = split_rec[ring_frame0 + 1 + ring_nmis]
	return int(split_n[0]) == int(r[1]) and int(split_n[1]) == int(r[2]) and int(split_n[2]) == int(r[3])


## A concrete text split owns the next normal-pass NMI's cut even while the outer call still has nested polls.
## Its frame is the frame that NMI closes (the input-NMI map's next frame minus one), not the pass's entry.
## The split column uses the closed-frame label; the pad column uses the NMI-entry label. Only an outside-wait run
## NMI moves here: this point never creates an extra NMI or applies recorded memory or rendered results.
func pass_text_split_pending() -> bool:
	if not free_run or clk_rule:
		return false
	if not death_on and (not run_on or run_q.is_empty() or int(run_q[0][4]) != 0):
		return false
	var f := next_nmi_frame() - 1
	return split_rec.has(f) and not split_done.has(f) and int(split_rec[f][0]) != SPLIT_OTHER


func pass_text_split_point(h, where: String) -> void:
	var si: int = SPLIT_STEP[where]
	if pass_text_split_pending() and (death_on or run_le(run_q[0], run_cnt)):
		var f := next_nmi_frame() - 1
		var r: Array = split_rec[f]
		var exact := int(split_n[0]) == int(r[1]) and int(split_n[1]) == int(r[2]) and int(split_n[2]) == int(r[3])
		var bound := int(split_n[si]) + 1 > int(r[1 + si])
		if exact or bound:
			split_done[f] = true
			count_ev("pass_text_split_nmis" if exact else "pass_text_split_bound_nmis", 1)
			if death_on: death_nmi(h, "text_split")
			else: run_fire(h, null, "text_split")
	split_n[si] += 1                    # the native step executes after its interrupt point


## the ring's NMI points: a frame wait ("wait") or the overrun inside a frame's work ("ring_overrun", when due)
func ring_point(h, where: String, k: int = 1) -> void:
	if SPLIT_STEP.has(where):
		var si: int = SPLIT_STEP[where]
		var fire := false
		if split_due():
			var r: Array = split_rec[ring_frame0 + 1 + ring_nmis]
			if int(r[0]) != SPLIT_OTHER and split_at_record():
				fire = true
				count_ev("text_split_nmis", 1)
			elif int(split_n[si]) + 1 > int(r[1 + si]):
				fire = true                     # the step would pass the record: the NMI comes first
				count_ev("text_split_bound_nmis", 1)
		if not fire:
			split_n[si] += 1
			return
		split_done[ring_frame0 + 1 + ring_nmis] = true
		if not clk_pass_gate("text split"):
			h.stop("clock: NMI withheld at a text split")
			return
		brec(h, "text_split")
		native_nmi("text split")
		clk_note("call", 0, false)
		split_n[si] += 1                        # the step runs after the NMI
	elif where == "wait":
		if split_due():
			# the recorded split never came before the frame's wait: the wait takes the NMI (named in the census)
			count_ev("text_split_missed", 1)
			split_done[ring_frame0 + 1 + ring_nmis] = true
		if clk_rule:
			var gw: int = clk.wait_gate(clk_phase, clk_index, nmi_count())
			if gw == 2:
				clk_halt("ring wait")
				h.stop("clock: NMI withheld at a ring frame wait")
				return
			if gw == 1:
				return
		count_ev("nmi_at_wait", 1)
		if free_run:
			brec_wait(h)
		native_nmi("ring wait")
		clk_note("call", 0, true)
	elif where == "ring_overrun":
		if split_due():
			if int(split_rec[ring_frame0 + 1 + ring_nmis][0]) != SPLIT_OTHER or not split_at_record():
				count_ev("text_split_overrun_aside", 1)
				return
			split_done[ring_frame0 + 1 + ring_nmis] = true
		if not ring_overrun_due(k):
			return
		if not clk_pass_gate("ring overrun"):
			h.stop("clock: NMI withheld inside a ring frame")
			return
		brec(h, "ring_overrun")
		native_nmi("ring overrun")
		clk_note("call", 0, false)
	else:
		return
	ring_nmis += 1
	gap_left = maxi(0, gap_left - 1)


## port-152 (TARGET-RING): the pass of play under the target banner (8E:E48C, ring.gd play_under_banner) inside the
## ring: its six calls run natively on the host (8C:CA8E, 90:987B, 8F:C5B3, 80:96BA, 80:8FED, the entity loop 8F:97C8),
## and its NMIs are placed like a frame pass's from its own row (job banner_passes, the tape's banner_passes column,
## the timing passes' row shape with the banner's call indexes): [5, poll, k] the entity loop's round count (the NMI
## at its k-th poll, before the tick read), [ci, call, 0] at call ci's end, [ci, before, 0] before call ci. The row of
## the pass is the one of the frame its NMI ends (ring_frame0 + 1 + ring_nmis, the split rows' frame); a recorded
## clock meeting a pass with no row stops by name, naming the frame. The native clock keeps its own timing (the
## poll round of every entity loop). The NMIs count as the ring's (ring_nmis): the ring's frames go on.
var banner_rec := {}                    # frame -> the row's NMI entries
var banner_on := false
var banner_now: Array = []
var banner_ci := 0
var banner_kk := -1
var banner_polled := false
var banner_f := -1


func banner_point(h, where: String) -> void:
	if where == "banner_end":
		banner_on = false
		count_ev("banner_passes", 1)
		return
	banner_f = ring_frame0 + 1 + ring_nmis
	banner_ci = 0
	banner_kk = -1
	banner_polled = false
	banner_now = []
	if clk != null and clk.native_poll() >= 0:
		banner_on = true                        # the native clock: its own poll round, no recorded row
		return
	if not banner_rec.has(banner_f):
		h.stop("8E:E48C (a pass of play under the target banner) at f%d: the tape has no banner row for it" % banner_f)
		return
	banner_now = banner_rec[banner_f]
	banner_on = true


func banner_interrupt(h, where: String, k: int) -> void:
	if where == "poll":
		if banner_kk >= 0 and not banner_polled and k == banner_kk:
			banner_polled = true
			banner_nmi(h, "banner poll", "poll")
		return
	if where.begins_with("call:"):
		return
	ring_point(h, where, k)


func banner_nmi(h, what: String, kind: String) -> void:
	if not clk_pass_gate(what):
		h.stop("clock: NMI withheld at a " + what)
		return
	brec(h, "banner_" + kind)
	native_nmi(what)
	clk_note("call", 0, false)
	count_ev("banner_nmis_" + kind, 1)
	ring_nmis += 1
	gap_left = maxi(0, gap_left - 1)


func banner_call_begin(h, target: int) -> void:
	h.draws = []
	h.draw_i = 0
	h.draw_states = []
	h.draw = Callable()
	h.waits = 0
	for t in banner_now:
		if int(t[0]) == banner_ci and str(t[1]) == "before":
			banner_nmi(h, "banner before %06X" % target, "before")
	h.polls = []
	h.poll_i = 0
	if target != 0x8F97C8:
		return
	var cm := ChainMem.new(h, self)
	var c0 := cm.rd8(0x0100) | (cm.rd8(0x0101) << 8)
	var kk := -1
	for t in banner_now:
		if int(t[0]) == banner_ci and str(t[1]) == "poll":
			kk = int(t[2])
	if kk < 0 and clk != null:
		kk = clk.native_poll()
	if kk < 0:
		h.stop("8E:E48C at f%d: the banner row has no poll entry for the entity loop" % banner_f)
		return
	for i in kk:
		h.polls.append(c0)
	h.polls.append((c0 + 1) & 0xFFFF)
	banner_kk = kk


func banner_call_end(h, target: int) -> void:
	if target == 0x8F97C8 and h.polls.size() != h.poll_i:
		cur_diffs.append("banner f%d: polls %06X consumed %d of the row's %d" % [banner_f, target, h.poll_i,
				h.polls.size()])
	if target == 0x8F97C8 and banner_kk >= 0 and not banner_polled and clk != null and clk.native_poll() >= 0:
		banner_polled = true                    # the native clock: the loop ended before its round, the NMI here
		banner_nmi(h, "banner poll at the call's end", "poll")
	for t in banner_now:
		if int(t[0]) == banner_ci and str(t[1]) == "call":
			banner_nmi(h, "banner call %06X" % target, "call")
	banner_ci += 1


## no recorded call list: the hooks only place the timing's NMIs and the entity loop's polls
func call_begin_free(h, _site: int, target: int) -> void:
	death_on = target == 0x8EE124
	if death_on: death_first_blend = false
	# The retained flight counters belong only to its still-open tail, not to later VM calls.
	# Keep this before the last tail call moves its remaining rows into run_q.
	var tail_active := tail_live()
	h.draws = []
	h.set_meta("vm_hosts", {"list": [], "i": 0, "sounds": [], "si": 0})
	h.draw_i = 0
	h.draw_states = []
	h.draw = Callable()
	h.waits = 0
	call_nmi_left = 0
	poll_kk = -1
	poll_done = false
	bbuf = []
	swaits = []
	inert_ran = 0
	inert_done = false
	if h.has_meta("inert_img"):
		h.remove_meta("inert_img")
	if h.has_meta("scene_waits"):
		h.remove_meta("scene_waits")
	run_q = []
	run_cnt = [0, 0, 0, 0]
	clk_ci = call_i
	# port-106: a call's poll entries other than the entity loop's are the round counts of the entity loops in the
	# frame-logic passes a text host nests inside it (combined_capture.py tape: the call's recorded polls), in order
	nest_polls = []
	nest_poll_i = 0
	nest_last_n = -1
	if target != 0x8F97C8:
		for t in nmi_now:
			if int(t[0]) == call_i and str(t[1]) == "poll":
				nest_polls.append(int(t[2]))
	if target == 0x8CD3E2 and not nest_polls.is_empty() and flight_in_pass():
		# port-114: the flight pass's poll rows are the entity-loop polls of this pass and the passes after it (the
		# capture lumps them into its one terminal pass, closed at 8C:D2CE): never a nested pass's
		tail_polls = nest_polls.duplicate()
		nest_polls = []
	for t in nmi_now:
		if int(t[0]) == call_i and str(t[1]) == "call":
			call_nmi_left += 1
		elif int(t[0]) == call_i and str(t[1]) == "run":
			var pos: Array = (t[2] as Array).duplicate()
			if run_ord_f != cur_frame:
				run_ord_f = cur_frame
				run_ord = 0
			if bctrl.begins_with("run_shift:") and cur_frame == int(bctrl.split(":")[1]) \
					and run_ord == int(bctrl.split(":")[2]):
				# negative control b2: run entry I of the pass at timing frame F moved by one step of class C
				var ccls: int = int(bctrl.split(":")[3])
				pos[ccls] = int(pos[ccls]) + 1
				run_bump("run_shifted")
				run_log.append(["shifted", cur_frame, run_ord, t[2], pos])
			run_ord += 1
			run_q.append(pos)
	if target == 0x8CD3E2 and tail_pass_on and tail_polls.is_empty() and not tail_rows.is_empty():
		# port-114: the last pass of the tail: its VM call takes the tail's remaining rows (op 22's frame waits) on the
		# counts of the last row the tail's polls took
		for v in tail_rows:
			run_q.append((v as Array).duplicate())
		tail_rows = []
	# port-091: under a rule clock the VM loop's calls always keep the run index (their wait NMIs are made at the wait,
	# with the call's own counts, even when the policy places no NMI in the call)
	run_on = free_run and (not run_q.is_empty() or (clk_rule and target == 0x8CD3E2)) and bctrl != "run_callend"
	# port-118: the tape's vm_intro_nmis names, per VM loop call, how many of its run NMIs the original took in the
	# call's intro work (before its first RNG sweep — derived from the capture's seg order; absent = port-106's poll
	# placement). The intro region ends at the call's FIRST DRAW (RngStep.steps moves off its value at the call's
	# start), the exact witness of the first sweep: every run NMI fired before that counts against the tape's count
	# (run_fire), whichever rule fired it — the original's intro NMIs are simply the call's first ones. The flight's
	# tail calls are intro-named too (their climbs hold hundreds of NMI-only frames: the original froze its RNG there
	# and drew again only after the last), so the tail keeps no special case.
	intro_left = 0
	intro_on = 0
	intro_steps0 = -1
	if target == 0x8CD3E2 and intro_rows.has("%d:%d" % [cur_frame, call_i]):
		intro_on = int(intro_rows["%d:%d" % [cur_frame, call_i]])
		intro_left = intro_on
		intro_steps0 = RngStep.steps
	if run_on and target == 0x8CD3E2 and tail_active and not tail_cnt.is_empty():
		for i in 4:
			run_cnt[i] = int(tail_cnt[i])
	if target == 0x8CD3E2:
		resume_cnt0 = run_cnt.duplicate()        # port-116: the VM call's counts at its start (far_end_resume)
	run_name = "%06X" % target
	map_edit_k = []
	if run_on and target == MAP_PASS and bctrl != "map_edit_off" \
			and map_edit_rows.has("%d:%d" % [cur_frame, call_i]):
		var positions: Array = map_edit_rows["%d:%d" % [cur_frame, call_i]]
		if positions.size() == run_q.size():
			map_edit_k = positions.duplicate()
		else:
			cur_diffs.append("map edit positions do not pair with the call's run NMIs")
	if free_run and not run_q.is_empty() and bctrl == "run_callend":
		call_nmi_left += run_q.size()        # control: the port-048 placement (law 5: at the call's end)
		run_q = []
	# port-092: an NMI the timing places inside a call that holds no frame wait (every pass call but the VM loop and the
	# text host 8F:8979, whose frame waits take their NMIs) came before the call's work: it fires at the call's start
	# (record and logic together), not at its end (port-048 law 5). The title's sprite-list call 80:8FED: its VRAM queue
	# entries show after this NMI, on the next picture. Job ctrl "call_end" restores law 5.
	# port-108: a stepped call with the tape's store positions (call_nmi_stores: per 'call' NMI the bank-$7F bytes the
	# call stored before it): an NMI with k > 0 fires right after the call's k-th such byte (bank7f_store), the rest
	# (k = 0) at the start below. The message queue step 8C:C7F9 draws its text into the box's tile buffer, and the
	# NMI ships the tile columns already queued as they stand: the glyph rows drawn before it show one frame earlier.
	# Job ctrl "store_off" restores the port-092 start rule.
	store_k = []
	store_n = 0
	if free_run and call_nmi_left > 0 and not WAIT_CALLS.has(target) and bctrl != "store_off" \
			and store_rows.has("%d:%d" % [cur_frame, call_i]):
		var sks: Array = store_rows["%d:%d" % [cur_frame, call_i]]
		if sks.size() == call_nmi_left:
			for k in sks:
				if int(k) > 0:
					store_k.append(int(k))
			call_nmi_left -= store_k.size()
			store_target = target
			store_on = true
		else:
			run_bump("store_skip")
	if free_run and call_nmi_left > 0 and not WAIT_CALLS.has(target) and bctrl != "call_end":
		while call_nmi_left > 0:
			if not clk_pass_gate("call_start"):
				break
			call_nmi_left -= 1
			bnamed["callstart %06X" % target] = int(bnamed.get("callstart %06X" % target, 0)) + 1
			if on_bnd != null:
				bemit(bimage(h), "call_start")
			native_nmi("call start %06X" % target)
			clk_note("call", 0, false)
	# port-092: an NMI of the VM loop whose position holds no producer step at all (every count zero, not in a wait)
	# came before the loop's first thread work: it fires at the call's start, before the threads' palette fades and
	# uploads (the title's overrun passes: their fade step shows after this NMI, on the pass's next picture). Job ctrl
	# "vm_zero_end" restores the port-050 placement (the latest point: before the first producer step / the call's end).
	# port-096: the map pass 90:983E likewise (an entity-ring position of zero: the NMI came before the pass's work; a
	# High session's title overrun pass f1635 shows it: at the call's end its picture f1637 missed by 886 pixels).
	# port-107: the object pass 8F:AF5F likewise in the prologue (after a committed name) when an earlier call of the same
	# pass took run NMIs (the VM loop overran the frame: a long dialogue call): the original took the object pass's
	# zero-count NMI in the leader's walk, before the activity sweep reads the frame counter (8F:DC01: its idle stamp
	# test sets the carry the ambient point's RNG step 8F:DCCF rotates in; at the call's end the RNG went off by that
	# bit, and the lab's lightning bolts 91:CA79 showed it). The attract demo's one such NMI (default session pass 4155)
	# keeps the call-end placement (at the start its pictures diverge from f4265). The NMI's position is CPU time the
	# timing does not carry: this is a witnessed rule (one prologue pass per session), not a law. Job ctrl
	# "obj_zero_end" restores the call-end placement.
	# port-108: with the tape's object pass positions (obj_nmi_draws: per NMI the object pass's RNG draws before it)
	# the call's zero-count run NMIs fire right after their draw (k = 0: here, at the start). The position is where
	# the original's CPU time put the NMI: before the activity sweep's frame clock read and idle stamp (8F:DBFD; the
	# prologue's dialogue passes) or after it (the ambient point's draw 8F:DCCF follows the stamp; the room's song
	# upload pass), which decides the carry of a later draw. Job ctrl "obj_draw_off" restores the port-107 rule.
	obj_draws_k = []
	if run_on and target == OBJ_PASS and bctrl != "obj_draw_off" and obj_draw_rows.has("%d:%d" % [cur_frame, call_i]):
		var ks: Array = obj_draw_rows["%d:%d" % [cur_frame, call_i]]
		var all_zero := ks.size() == run_q.size()
		for v in run_q:
			all_zero = all_zero and run_eq(v, [0, 0, 0, 0]) and int(v[4]) == 0
		if all_zero:
			obj_draws_k = ks.duplicate()
			obj_draws0 = RngStep.steps
			obj_draw_fire(h, "at_start")
		else:
			run_bump("obj_draw_skip")
	elif run_on and target == OBJ_PASS and bctrl != "obj_zero_end" and h.has_meta("name_log") and _earlier_call_ran_nmis():
		while not run_q.is_empty() and run_eq(run_q[0], [0, 0, 0, 0]) and int(run_q[0][4]) == 0:
			run_fire(h, null, "at_start")
	# port-108: the VM loop's run NMIs that came right after a completed palette fade (vm_nmi_fades: per run entry
	# k > 0 = the CGRAM queue entries the call appended before it, with the CGRAM lock released): such an NMI shipped
	# the fade's colours (a picture one frame earlier than the start rule's), so it fires right after the fade at which
	# the call's appended entries reach k (fade_point); k = 0 entries keep the start rule. Only when every run entry
	# of the call is zero-count. Job ctrl "fade_off" restores the start rule.
	fade_k = []
	if run_on and target == 0x8CD3E2 and bctrl != "fade_off" and fade_rows.has("%d:%d" % [cur_frame, call_i]):
		var fks: Array = fade_rows["%d:%d" % [cur_frame, call_i]]
		var fzero := fks.size() == run_q.size()
		for v in run_q:
			fzero = fzero and run_eq(v, [0, 0, 0, 0]) and int(v[4]) == 0
		if fzero:
			fade_k = fks.duplicate()
			fade_q0 = ChainMem.new(h, self).rd8(0x1290)
		else:
			run_bump("fade_skip")
	if run_on and (target == 0x8CD3E2 or target == MAP_PASS) and bctrl != "vm_zero_end" and not flight_in_pass():
		# port-106: a call that nests frame-logic passes needs one queued NMI outside its waits per nested pass (the
		# NMI at that pass's entity-loop poll): a zero-count entry fires at the start only while more are queued
		while not run_q.is_empty() and run_eq(run_q[0], [0, 0, 0, 0]) and int(run_q[0][4]) == 0 \
				and (nest_polls.is_empty() or _queued_outside_waits() > nest_polls.size()) \
				and (fade_k.is_empty() or int(fade_k[0]) == 0) \
				and (map_edit_k.is_empty() or int(map_edit_k[0]) == 0) and not pass_text_split_pending():
			if not fade_k.is_empty():
				fade_k.pop_front()
			run_fire(h, null, "at_start")
	for t in nmi_now:
		if int(t[0]) == call_i and str(t[1]) == "before":
			if not clk_pass_gate("before"):
				continue
			brec(h, "before")
			native_nmi("before %06X" % target)
			clk_note("before", t[2], false)
	h.polls = []
	if target == 0x8F97C8:
		var cm := ChainMem.new(h, self)
		var c0 := cm.rd8(0x0100) | (cm.rd8(0x0101) << 8)
		var kk := -1
		for t in nmi_now:
			if int(t[0]) == call_i and str(t[1]) == "poll":
				kk = int(t[2])
		if kk < 0 and clk != null and clk.native_poll() >= 0:
			kk = clk.native_poll()           # port-091 NativeClock: the constant poll round
		if kk < 0 and not tail_polls.is_empty():
			kk = int(tail_polls.pop_front())     # port-114: the flight pass's lumped polls, one per entity loop
			tail_poll_open = true
		if kk < 0:
			cur_diffs.append("timing has no poll NMI for the entity loop call %d" % call_i)
		else:
			for i in kk:
				h.polls.append(c0)
			h.polls.append((c0 + 1) & 0xFFFF)
			poll_kk = kk
	h.poll_i = 0
	err_n = h.errors.size()


## port-108: a palette fade (op 97) of the VM loop completed (vm_adapter.gd): the call's run NMIs whose CGRAM
## entry count the call's appended entries reached fire here, then the start-rule entries right behind them
func fade_point(h) -> void:
	if fade_k.is_empty() or int(fade_k[0]) <= 0:
		return
	var cm := ChainMem.new(h, self)
	if cm.rd8(0x0F3E) != 0:
		return
	var d: int = (cm.rd8(0x1290) - fade_q0 + 0xE0) % 0xE0
	if d % 7 != 0:
		cur_diffs.append("vm loop fade: queue end moved by %d (no whole entry count)" % d)
		fade_k = []
		return
	@warning_ignore("integer_division")
	var n: int = d / 7
	while not fade_k.is_empty() and int(fade_k[0]) > 0 and n >= int(fade_k[0]) and not run_q.is_empty():
		fade_k.pop_front()
		run_bump("fade_fired")
		run_fire(h, null, "fade")
		while not fade_k.is_empty() and int(fade_k[0]) == 0 and not run_q.is_empty():
			fade_k.pop_front()
			run_fire(h, null, "fade")


## port-108: a store of `w` bytes into bank $7F by the open call (pass_host.gd store): the call's 'call' NMIs whose
## store count it reached fire here (call_nmi_stores), in the original's order, right after the store
func bank7f_store(h, w: int) -> void:
	if not store_on:
		return
	store_n += w
	while not store_k.is_empty() and store_n >= int(store_k[0]):
		store_k.pop_front()
		if not clk_pass_gate("call_store"):
			continue
		bnamed["callstore %06X" % store_target] = int(bnamed.get("callstore %06X" % store_target, 0)) + 1
		if on_bnd != null:
			bemit(bimage(h), "call_store")
		native_nmi("call store %06X" % store_target)
		clk_note("call", 0, false)


## port-107: whether the timing places run NMIs in an earlier call of the current pass (a call that overran the frame)
## port-108: fire the object pass's run NMIs whose draw count the pass has reached (obj_nmi_draws)
func obj_draw_fire(h, why: String) -> void:
	while not obj_draws_k.is_empty() and not run_q.is_empty() and int(obj_draws_k[0]) <= RngStep.steps - obj_draws0:
		obj_draws_k.pop_front()
		run_fire(h, null, why)


func _earlier_call_ran_nmis() -> bool:
	for t in nmi_now:
		if int(t[0]) < call_i and str(t[1]) == "run":
			return true
	return false


func call_end_free(h, _site: int, target: int, how: String) -> void:
	call_i += 1
	if target == 0x8EE124: death_on = false
	var name := "%06X" % target
	if h.errors.size() > err_n:
		cur_diffs.append("errors %s %s" % [name, str(h.errors.slice(err_n, err_n + 3))])
	if target == 0x8F97C8 and h.polls.size() != h.poll_i:
		cur_diffs.append("polls %s consumed %d timing %d" % [name, h.poll_i, h.polls.size()])
	# the VM loop's cells set aside by the adapter (vm_adapter.gd): none without recorded events; kept for symmetry
	var evc: Dictionary = h.get_meta("vm_ev_cells", {})
	var aside: Dictionary = h.get_meta("vm_aside", {})
	if not evc.is_empty() or not aside.is_empty():
		cur_diffs.append("recorded event cells inside %s (recording-free run)" % name)
	h.set_meta("vm_ev_cells", {})
	h.set_meta("vm_aside", {})
	count_ev("native.rng_step", 0)
	if not nest_polls.is_empty() and nest_poll_i != nest_polls.size():
		cur_diffs.append("nested passes %s took %d entity-loop round counts of the timing's %d" % [name, nest_poll_i,
				nest_polls.size()])
	for t in nmi_now:
		if int(t[0]) == call_i - 1 and str(t[1]) == "poll" and not poll_done and target == 0x8F97C8:
			call_first_nmis(h, call_i - 1, name, "at_end")
			if not clk_pass_gate("poll"):
				continue
			brec(h, "poll_callend")
			native_nmi("poll %s" % name)
			clk_note("poll", t[2], false)
	if target == 0x8F97C8 and clk != null and clk.native_poll() >= 0 and poll_kk >= 0 and not poll_done:
		# port-091 NativeClock: the loop ended before its poll round: the poll NMI at the call's end
		if clk_pass_gate("poll"):
			brec(h, "poll_callend")
			native_nmi("poll %s" % name)
			clk_note("poll", poll_kk, false)
	poll_done = false
	poll_kk = -1
	if not fade_k.is_empty() and int(fade_k[0]) > 0:
		cur_diffs.append("vm loop %s: NMI after CGRAM entry %d not reached" % [name, int(fade_k[0])])
	fade_k = []
	if store_on:
		# diagnostic: the bank-$7F bytes the call stored in all (the capture's n7f is the original's)
		bnamed["callstore_bytes %s f%d" % [name, cur_frame]] = store_n
		store_on = false
	if not store_k.is_empty():
		# port-108: the call stored fewer bank-$7F bytes than the position names: its NMIs go back to the call's count
		cur_diffs.append("stepped call %s: NMI after bank-7F byte %d not reached (%d bytes)" % [name, int(store_k[0]),
				store_n])
		call_nmi_left += store_k.size()
		store_k = []
	if not obj_draws_k.is_empty():
		# port-108: the object pass made fewer draws than the position names: its NMI stays at the call's end
		cur_diffs.append("object pass %s: NMI after draw %d not reached (%d draws)" % [name, int(obj_draws_k[0]),
				RngStep.steps - obj_draws0])
		obj_draws_k = []
	run_call_end(h)
	bnd_call_end(h, name)
	if how == "fed":
		cur_diffs.append("fed call %s (recording-free run: no recorded outcome)" % name)


## an absent system's call has no recorded outcome in the recording-free run: an error by name
func free_feed(site: int, target: int) -> void:
	host.errors.append("absent system %06X at %06X: no native system (recording-free run)" % [target, site])


# ---- port-048: the frame-boundary records of the recording-free run ------------------------------------------------
## Job field `on_boundary` (a Callable, set in-process by a Godot job script; a JSON job never carries one): the runner
## calls on_boundary.call(b, wram, events) once per native NMI, in order, before the NMI's logic runs, plus once per
## boundary without an NMI, with b = the oracle frame label of the boundary (picture f = b + 1), wram = a copy of the
## 128 KiB native WRAM image (the chain's image with the in-call overlay: the host's view and own cells) and events =
## the native engine's own named events since the previous boundary (unmapped). The positions (the card's laws):
##   1. a poll NMI at the entity loop's LAST frame poll, before its tick read (interrupt_point "poll", k = the timing's
##      round count); the logic NMI runs there too (job `ctrl` "poll_callend": back at the loop call's end);
##   2. the in-call NMIs left at a call's end of a call that entered the decompressor 8C:9C22 / the tile loader
##      8C:CC4F / a frame wait inside the scene engine: all take the ONE image of that first entry (the inert phase,
##      asserted: forced blank and the queue gate $0F3C set or every upload ring empty; a failure is named); a mode
##      entry's zone NMIs take the zone loader's first such image (`ctrl` "inert_callend": the call-end image);
##   4. the pass's boundaries without an NMI (the timing's next pass frame - this frame - the pass's NMI count) follow
##      that inert group with the same image; any label still missing at the next pass / mode entry is padded with the
##      current image and counted by name (pad_*);
##   5. every other in-call NMI at the call's end with the call-end image, counted by the call's name.
## Labels: the boot NMIs end at the boot timing's boot_f1 (the first mode entry); labels before them are padded with
## the zero image; each mode entry and pass starts at its timing frame. The run past the terminal pass: the boot from
## 80:8034 (the boot host; the attract reset reuses the power-on path's boot timing, named as such, and the defeat
## restart boots on its own recorded restart timing, port-184) until it stops.
## port-092, the boot paths' frame waits (job `boot_wait_frames`: the frames whose logic entered the frame wait 80:858C,
## ascending, a recorded input - the tape's NMI-wait column): when given, a boot path's frame-wait NMI (power-on and
## soft reset alike) closes its recorded frame: its label is the next listed frame of the path + 1, and the labels
## before it that no NMI closed (the path's NMI-disabled frames: before the first NMI enable, and between 80:B756 and
## 80:8227 while the sound driver loads) repeat the last emitted image (law 4), counted as pad_boot_wait; the power-on
## path then takes no leading zero-image pad, and the soft reset's labels follow its waits instead of its pad count.
## Job `reset_wait_frames` (the same for the soft reset only; a session's in-wait NMI rows) wins for the soft reset.
## Job `boot_nmi_frames` (the power-on path's NMIs outside a frame wait: the frame each was taken in, in order - a raw
## boot capture's int_at frames) labels those NMIs the same way: such an NMI's label is its frame, the labels before it
## no NMI closed repeat the last image; the frame waits between follow them (the power-on path then needs no
## boot_wait_frames).
var on_bnd = null
var blabel := 2
var bwaits: Array = []          # port-092: the boot paths' recorded frame-wait frames (job boot_wait_frames)
var bwait_i := 0
var brwaits: Array = []         # port-092: the soft reset's recorded frame-wait frames (job reset_wait_frames)
var bnmis: Array = []           # port-092: the power-on path's recorded NMI frames outside waits (job boot_nmi_frames)
var bnmi_i := 0
var bimg := PackedByteArray()
var bdirty: Dictionary = {}
var bfull := true
var bctrl := ""
var bcen: Dictionary = {}
# port-118: the RNG-boundary diagnostic's surface (env RUNNER_RNG_BOUNDARY_OUT names its path; off when empty)
var rngb_out := OS.get_environment("RUNNER_RNG_BOUNDARY_OUT")
var rngb_f = null
var rngb_n := 0
# port-124: the zone route diagnostic (env-gated, off when the env is empty). RUNNER_ZONE_ROUTE_OUT names a file: one line
# "b kind zone x y" for the first boundary and for every boundary whose image differs from the previous boundary's in
# the zone word 7E:0ADB, the boy X word 7E:4EA3 or the boy Y word 7E:4EA5 — and (port-136 r2) for every entity poll whose
# read differs from the previous POLL's read in those words (the polls keep their own change stream, so the first poll
# reading a new value is an explicit record even when a wait row just logged the same values; checks/flight_align.py reads
# the arrival off that record — review round 1). RUNNER_IMAGE_AT (comma list of boundary
# labels) + RUNNER_IMAGE_DIR: the boundary image at those labels goes to <dir>/at<b>.bin (131072 bytes).
var zr_out := OS.get_environment("RUNNER_ZONE_ROUTE_OUT")
var zr_f = null
var zr_last := ""
var zr_poll_last := ""
var zr_img_dir := OS.get_environment("RUNNER_IMAGE_DIR")
var zr_img_at: Dictionary = _zr_parse(OS.get_environment("RUNNER_IMAGE_AT"))


func _zr_parse(text: String) -> Dictionary:
	var d := {}
	for t in text.split(",", false):
		if t.strip_edges().is_valid_int():
			d[int(t.strip_edges())] = true
	return d


func zone_route_note(im: PackedByteArray, kind: String) -> void:
	if im.size() < 0x4EA7:
		return
	var zw := int(im[0x0ADB]) | (int(im[0x0ADC]) << 8)
	var bx := int(im[0x4EA3]) | (int(im[0x4EA4]) << 8)
	var by := int(im[0x4EA5]) | (int(im[0x4EA6]) << 8)
	var key := "%d %d %d" % [zw, bx, by]
	# port-136 r2: an entity poll whose read differs from the previous POLL's read logs its own row even when the
	# all-boundary stream just logged the same values from a wait (the placement): the polls' change stream then names
	# the FIRST entity poll that read the placed point in a new zone — the record flight_align.py's arrival reads.
	var poll_new := kind == "poll" and key != zr_poll_last
	if zr_out != "" and (key != zr_last or poll_new):
		if zr_f == null:
			zr_f = FileAccess.open(zr_out, FileAccess.WRITE)
		if zr_f != null:
			zr_f.store_line("%d %s %s" % [blabel, kind, key])
			zr_f.flush()
		zr_last = key
	if kind == "poll":
		zr_poll_last = key
	if zr_img_dir != "" and zr_img_at.has(blabel):
		var gf := FileAccess.open("%s/at%d.bin" % [zr_img_dir, blabel], FileAccess.WRITE)
		if gf != null:
			gf.store_buffer(im)
			gf.close()

var bnamed: Dictionary = {}
var binert_fail: Array = []
var bover: Array = []
var bchk := 0
var bmis := 0
var bbuf: Array = []
var gap_left := 0
var poll_kk := -1
var poll_done := false
var bcollect := false
var blast := PackedByteArray()      # the image of the last boundary emitted (law 4: an NMI-less boundary repeats it)
var bcbuf: Array = []

# port-136: the flight cells diagnostic (env-gated, off when the env is empty). RUNNER_FLIGHT_LOG names a file: one
# line "why b kind progress wx wy zone ctr [pad]" per flight NMI and per the native setup's pad record (b the
# record's boundary label; the cells read from the record's own image: the scene kind 7E:0E72, the route progress
# 7E:0E74, the world x/y 7E:14AE/14B0, the zone word 7E:0ADB, and the frame counter word 7E:0100 — the flight's
# advance steps on its bit 2 (flight.gd 80:C4A3 `kind & $0100 & 4`), so the counter's phase at the loop's first
# frame carries into every loop frame and the log names it directly). checks/flight_align.py aligns the port's
# flight on these rows — the loop's frames are the records of the "vblank" NMIs (the first one closes the loop's
# first frame), the runner's own event, never a label guess.
var flight_log_out := OS.get_environment("RUNNER_FLIGHT_LOG")
var flight_log_f = null


func flight_log_note(why: String, pad: bool) -> void:
	if flight_log_out == "":
		return
	if flight_log_f == null:
		flight_log_f = FileAccess.open(flight_log_out, FileAccess.WRITE)
	if flight_log_f == null:
		return
	if blast.size() >= 0x14B2:
		flight_log_f.store_line("%s %d %d %d %d %d %d %d%s" % [why.replace(" ", "_"), blabel - 1,
			int(blast[0x0E72]) | (int(blast[0x0E73]) << 8), int(blast[0x0E74]) | (int(blast[0x0E75]) << 8),
			int(blast[0x14AE]) | (int(blast[0x14AF]) << 8), int(blast[0x14B0]) | (int(blast[0x14B1]) << 8),
			int(blast[0x0ADB]) | (int(blast[0x0ADC]) << 8), int(blast[0x0100]) | (int(blast[0x0101]) << 8),
			" pad" if pad else ""])
		flight_log_f.flush()


func bnd_setup(job: Dictionary) -> void:
	var cb = job.get("on_boundary", null)
	on_bnd = cb if typeof(cb) == TYPE_CALLABLE else null
	blabel = int(job.get("b0", 2))
	bwaits = []
	bwait_i = 0
	for w in job.get("boot_wait_frames", []):
		bwaits.append(int(w))
	banner_rec = {}
	for r in job.get("banner_passes", []):
		banner_rec[int(r.f)] = r.nmi
	split_rec = {}
	for r in job.get("text_nmi_splits", []):
		if int(r[1]) >= SPLIT_GLYPH and int(r[1]) <= SPLIT_OTHER:
			split_rec[int(r[0])] = [int(r[1]), int(r[2]), int(r[3]), int(r[4])]
	host.split_steps = not split_rec.is_empty()
	brwaits = []
	for w in job.get("reset_wait_frames", []):
		brwaits.append(int(w))
	bnmis = []
	bnmi_i = 0
	for w in job.get("boot_nmi_frames", []):
		bnmis.append(int(w))
	bctrl = str(job.get("ctrl", ""))
	prows = bool(job.get("provider_rows", false)) and on_bnd != null
	if prows:
		Rows.start()
		rows_label()
	bfull = true
	nmi_label = -1
	if bctrl == "inert_entry":
		host.set_meta("inert_rule", "entry")
	if on_bnd != null:
		host.set_meta("bnd_hook", Callable(self, "bnd_mode_hook"))
		host.set_meta("bnd_nmiless", Callable(self, "bnd_nmiless"))
		host.set_meta("native_events", [])


## the current boundary image: the chain image (incremental over the cells changed since the last boundary, a full
## rebuild after a phase that folds its own cells) with the in-call overlay (the host's view, then its own cells)
func bimage(h) -> PackedByteArray:
	if bfull:
		bimg = PackedByteArray()
		bimg.resize(0x20000)
		for o in mem:
			var oo := int(o)
			if oo >= 0 and oo < 0x20000:
				bimg[oo] = int(mem[o]) & 0xFF
		bfull = false
		bdirty = {}
	else:
		for o in bdirty:
			var oo := int(o)
			if oo >= 0 and oo < 0x20000:
				bimg[oo] = int(mem.get(o, 0)) & 0xFF
		bdirty = {}
		bchk += 1
		if bchk % 250 == 0:                      # diagnostic: the incremental image against a full rebuild
			var fl := PackedByteArray()
			fl.resize(0x20000)
			for o in mem:
				var oo := int(o)
				if oo >= 0 and oo < 0x20000:
					fl[oo] = int(mem[o]) & 0xFF
			if fl != bimg:
				bmis += 1
	var out := bimg.duplicate()
	if h != null:
		for o in h.view:
			var oo := int(o)
			if oo >= 0 and oo < 0x20000:
				out[oo] = int(h.view[o]) & 0xFF
		for o in h.own:
			var oo := int(o)
			if oo >= 0 and oo < 0x20000:
				out[oo] = int(h.own[o]) & 0xFF
	return out


func bemit(im: PackedByteArray, kind: String) -> void:
	bcen[kind] = int(bcen.get(kind, 0)) + 1
	# port-118: the eight RNG bytes 7E:0133..013A of the boundary image, one line per boundary
	# ("b kind CCEE CCEE CCEE CCEE") — checks/rng_boundary_check.py reads this (env-gated diagnostic; off
	# unless the env names a path)
	if rngb_out != "":
		var line := "%d %s %s" % [blabel, kind, im.slice(0x0133, 0x013B).hex_encode()]
		if rngb_f == null:
			rngb_f = FileAccess.open(rngb_out, FileAccess.WRITE)
		if rngb_f != null:
			rngb_f.store_line(line)
			rngb_n += 1
			if rngb_n % 256 == 0:
				rngb_f.flush()
	if zr_out != "" or zr_img_dir != "":
		zone_route_note(im, kind)
	var ev: Array = host.get_meta("native_events", [])
	host.set_meta("native_events", [])
	if prows:
		ev = Rows.take()
	blast = im
	if bcollect:
		bcbuf.append([im.duplicate(), ev, kind])
		return
	if prows:
		prow_ship(ev, im, kind, blabel)
	nmi_label = blabel                           # port-102: the boundary before the next NMI (that NMI's label)
	var taken = on_bnd.call(blabel, im.duplicate(), ev)
	if typeof(taken) == TYPE_BOOL and not taken:
		host.set_meta("boundary_closed", blabel)   # port-099: the consumer took its last record (the name loop ends)
		# A game run has no horizon: a rejected boundary must also stop an in-call screen loop.
		# Those loops observe host.errors; the outer pass loop cannot see this metadata until they return.
		# Keep the tape, hybrid and bounded native clocks' own end rules unchanged.
		if clk != null and clk.kind == "native" and clk.horizon < 0:
			host.stop("the boundary consumer closed at b%d while publishing %s (the picture path ended; the run stops with it)" % [blabel, kind])
	blabel += 1
	if prows:
		rows_label()


# ---- port-051: the provider's rows (job `provider_rows`; off = the landed behaviour) --------------------------------
## With provider_rows the on_boundary `events` argument carries the capture-format-2 rows emitted since the previous
## boundary (chain/rows.gd), in emission order: a row made while boundary b is the next one is labelled b - 1 (the
## capture's frame label: an event labelled f reaches picture f + 1); the NMI of boundary b ships OAM (8082E9, taken
## when $0F3C == 0 and the word $D9 != 0 at the NMI) with the boundary image's 7E:AC42 x $220, labelled b.
## Negative controls (job ctrl): rows_oam_late (oam_ship one label late), rows_text_late (text rows' f and hit_b one
## label late), rows_no_screen (screen_set / screen_rst suppressed).
var prows := false
const Rows = preload("res://engine/chain/rows.gd")
const NO_SHIP := ["nmiless", "pad_boot", "pad_pass", "pad_mode", "pad_reset"]


func rows_label() -> void:
	Rows.label = blabel - 1
	Rows.nxt = blabel


func prow_ship(ev: Array, im: PackedByteArray, kind: String, b: int) -> void:
	for r in ev:
		if bctrl == "rows_text_late" and (str(r.kind) == "glyph" or str(r.kind) == "win_fill"):
			r["f"] = int(r.f) + 1
			r["hit_b"] = int(r.hit_b) + 1
			if r.has("b"):
				r["b"] = int(r.b) + 1
	if bctrl == "rows_no_screen":
		var keep: Array = []
		for r in ev:
			if str(r.kind) != "screen_set" and str(r.kind) != "screen_rst":
				keep.append(r)
		ev.clear()
		ev.append_array(keep)
	if NO_SHIP.has(kind) or kind.begins_with("pad_"):
		return
	if im[0x0F3C] == 0 and (im[0x00D9] | (im[0x00DA] << 8)) != 0:
		var lb := b + (1 if bctrl == "rows_oam_late" else 0)
		ev.append({"f": lb, "kind": "oam_ship", "pc": "8082E9", "src": "7EAC42",
				"data": im.slice(0xAC42, 0xAC42 + 0x220).hex_encode()})
		Rows._count("oam_ship")


func brec(h, kind: String) -> void:
	if on_bnd != null:
		bpad_to_nmi()
		bemit(bimage(h), kind)


## port-106: in the prologue an NMI whose logic runs right after its record (the entity loop's poll, a run NMI of a
## non-scene call) is labelled by its own host frame (the nmi_frames rows, the NMI's index = pad_n + 1): frames in a
## pass where no NMI ran (a song upload with NMIs off inside the VM's call) come BEFORE it and repeat the last image
func bpad_to_nmi() -> void:
	if on_bnd == null or bcollect or not host.has_meta("name_log") or blast.is_empty():
		return
	var n: int = pad_n + 1
	var frame := -1
	for row in pad_nmi_frames:                     # a pure lookup (pad_frame_of keeps a forward-only segment cursor)
		if int(row[0]) <= n:
			frame = int(row[1]) + n - int(row[0])
	while frame > blabel and (gap_left > 0 or flight_on):
		if gap_left > 0:
			gap_left -= 1
		bemit(flight_pad_image() if flight_on else blast, "pad_nmi_frame")


## port-112: the escape flight (engine/flight/flight.gd, VM opcode 99) owns the frame inside the VM's call: every NMI
## it takes comes from one of its own frame points (a vblank poll, a frame wait) and runs here: the boundary record
## (padded to the NMI's own host frame by nmi_frames: the song upload's frames without an NMI repeat the last
## image), then the native NMI. The setup's NMIs are CPU time: the tape's flight_frames row names the frame label of
## the loop setup's vblank poll (the first entry of 80:C1A4), and every NMI nmi_frames places in a frame up to that
## label is the setup's (the NMI of host frame L runs before the logic labelled L).
var flight_on := false


## port-112: a frame without an NMI inside the flight ships nothing: its record repeats the last image with the
## queues as that image's NMI left them (the colour queue's read index 7E:1292 at its end 7E:1290, the VRAM queue's
## 7E:013B at 7E:013D), so the rows the scene made since (its palette and tile uploads under forced blank) are not
## overwritten by a second ship of entries the last NMI already shipped (the room's colour cycle, 90:CBCD's
## cleared queue)
func flight_pad_image() -> PackedByteArray:
	var im := blast.duplicate()
	im[0x1292] = im[0x1290]
	im[0x1293] = im[0x1291]
	im[0x013B] = im[0x013D]
	im[0x013C] = im[0x013E]
	return im


func flight_nmi(h, why: String) -> void:
	count_ev("flight_nmi", 1)
	flight_on = true
	flight_take_run_row()
	brec(h, "flight")
	flight_log_note(why, false)
	native_nmi("flight " + why)


## port-114: a tape recorded through the flight's whole pass (capture_firsts.py --flight-chain) holds the VM call's
## run-index rows for every NMI of the pass, the flight's first: the flight places its own NMIs at its frame points,
## so each flight NMI takes the call's next row (the capture's counts do not move inside the scene: its producer
## steps are not the VM call's), and no row fires from a producer step while the scene runs. After the scene the run
## index goes on from the counts of the last row the flight took: op 99's tail and the VM's next opcodes take the
## rows after the flight's own (their frame waits, the ring-end stores). A tape without such rows (FLIGHT-A's)
## leaves the queue empty and changes nothing.
var flight_scene := false
var flight_rows_taken := 0
var flight_last_row: Array = []


func flight_take_run_row() -> void:
	if not (flight_scene and run_on) or run_q.is_empty():
		return
	flight_last_row = run_q.pop_front()
	flight_rows_taken += 1
	if not map_edit_k.is_empty():
		map_edit_k.pop_front()


func flight_begin(_h) -> void:
	flight_scene = true
	flight_rows_taken = 0
	flight_last_row = []


func flight_end(_h) -> void:
	flight_scene = false
	count_ev("flight_run_rows_taken", flight_rows_taken)
	var cm := ChainMem.new(_h, self)
	var cells := ""
	for o in range(0x0133, 0x013B):
		cells += "%02X" % cm.rd8(o)
	tail_rng_at_return = [cells, RngStep.steps]
	if run_on and not flight_last_row.is_empty():
		for i in 4:
			run_cnt[i] = int(flight_last_row[i])


## port-114: after the scene, op 99's tail runs only on the run rows the tape holds after the flight's own (a tape
## recorded with --chain-end-before E7 has none: the run stops by name at 8C:EAB5, as FLIGHT-A).
## port-136 (clock.gd decision 4): under the native clock the tail runs on native frame waits (its systems are the
## landed engine's own; every frame wait takes its NMI by the rule) — no recorded rows are needed.
func flight_tail_ready(_h) -> bool:
	return (run_on and not run_q.is_empty()) or (clk != null and clk.native_flight_tail())


## port-114: the tail after op 99 (the slot waits with op A7; the passes go on until its op 22 enters 8C:D2CE). The
## capture lumps those passes into its one terminal pass: its poll rows (tail_polls) are the entity-loop polls of the
## flight pass and the passes after it, one each, and the run rows left after the flight pass's VM call (tail_rows)
## are their poll NMIs, in order, then op 22's frame waits. The runner plays the passes after the tape's last one
## from these until the stop by name.
var tail_polls: Array = []
var tail_rows: Array = []
var tail_cnt: Array = []
var tail_pass_on := false
var tail_poll_open := false
var tail_rng_at_return: Array = []   # diagnostic: the RNG cells and RngStep.steps at op 99's return (E7x)
var tail_steps_log: Array = []       # diagnostic: per tail pass [its frame, the label, RngStep.steps at its start]


func tail_take_poll_row() -> void:
	if not tail_poll_open:
		return
	tail_poll_open = false
	for k in tail_rows.size():
		if int(tail_rows[k][4]) == 0:
			tail_cnt = (tail_rows[k] as Array).slice(0, 4)
			tail_rows.remove_at(k)
			count_ev("tail_poll_rows", 1)
			return
	count_ev("tail_poll_without_row", 1)


func tail_live() -> bool:
	return tail_pass_on and (not tail_polls.is_empty() or not tail_rows.is_empty())


## port-116: the rest of the tail's last pass. A capture with --chain-stop (pass_check.py CHAIN_STOP) resumes the pass
## whose op 22 reached the flight's far end 8C:D2CE: its row (the tape pass after the lumped terminal one, at that
## pass's own entry frame) holds the pass's NMIs from 8C:D2CE on -- its call 0 is the VM call (the zone change's
## frame waits and in-call NMIs as run rows counted from that call's site), then the pass's later calls. At 8C:D2CE
## (scene_adapter.gd vm_queue_reset) the runner takes that row into the current pass: the VM call's counts are
## rebased to the call's own start, its run rows queued, the later calls' entries shifted to this pass's call
## indices. False (the stop by name stays): no resumed row, or the row is not at this pass's frame.
var tail_hold_i := -1
var loop_pass_i := 0
var resume_cnt0: Array = []
var resume_taken := false


func far_end_resume(_h) -> bool:
	## port-136 (clock.gd decision 5): under the native clock the zone change into the jungle goes on — the native
	## clock has no tape pass to resume (clk.tpass is empty; the checks below read it), and the landed scene engine
	## runs op 22's zone load on the pass host with its own frame waits. Once per run.
	if clk != null and clk.native_jungle_resume() and not resume_taken:
		resume_taken = true
		count_ev("far_end_resume_native", 1)
		return true
	if resume_taken or tail_hold_i < 0 or clk == null or tail_hold_i >= clk.pass_count():
		return false
	bnamed["resume_row_f"] = int(clk.tpass[tail_hold_i].f)
	bnamed["resume_pass_f"] = cur_frame
	if int(clk.tpass[tail_hold_i].f) != cur_frame:
		count_ev("resume_frame_differs", 1)
		return false
	resume_taken = true
	var vm_ci: int = call_i
	var keep: Array = []
	for t in nmi_now:
		if int(t[0]) < vm_ci:
			keep.append(t)
	for t in clk.pass_nmi(tail_hold_i):
		var e: Array = (t as Array).duplicate(true)
		e[0] = int(e[0]) + vm_ci
		keep.append(e)
		if int(e[0]) != vm_ci:
			continue
		if str(e[1]) == "run":
			run_q.append((e[2] as Array).duplicate())
		elif str(e[1]) == "call":
			call_nmi_left += 1
	nmi_now = keep
	if resume_cnt0.size() == 4:
		for i in 4:
			run_cnt[i] = int(run_cnt[i]) - int(resume_cnt0[i])
	run_on = free_run and not run_q.is_empty() and bctrl != "run_callend"
	count_ev("resumed_rows", run_q.size())
	return true


## port-114: the pass of the current frame enters the flight (a flight_frames row's entry frame lies in it: from its
## frame up to the next pass's): its VM call's zero-count run rows are the flight's setup NMIs, never the call start's
func flight_in_pass() -> bool:
	var nxt := 1 << 40
	for f in timing:
		if int(f) > cur_frame and int(f) < nxt:
			nxt = int(f)
	if clk != null and clk_index + 1 < clk.tpass.size():
		nxt = mini(nxt, int(clk.tpass[clk_index + 1].f))
	for r in TapeRows.flight_rows():
		if int(r[0]) >= cur_frame and int(r[0]) < nxt:
			return true
	return false


## the host frame of the next NMI (n = pad_n + 1) under the nmi_frames rows, -1 without the column (a pure lookup)
func next_nmi_frame() -> int:
	var n: int = pad_n + 1
	var frame := -1
	for row in pad_nmi_frames:
		if int(row[0]) <= n:
			frame = int(row[1]) + n - int(row[0])
	return frame


func flight_setup_nmis(h) -> void:
	if clk != null and clk.native_flight_setup_frames() >= 0:
		flight_setup_native(h)
		return
	var poll := -1
	var loop := -1
	for r in TapeRows.flight_rows():
		if int(r[0]) >= cur_frame and (poll < 0 or int(r[1]) < poll):
			poll = int(r[1])
			loop = int(r[2]) if r.size() > 2 else -1
	if poll < 0:
		h.stop("flight: the tape has no flight_frames row at or after f%d (the setup's NMIs are CPU time)" % cur_frame)
		return
	var fired := 0
	while next_nmi_frame() >= 0 and next_nmi_frame() <= poll and h.errors.is_empty():
		flight_nmi(h, "setup")
		fired += 1
		if fired > 4000:
			h.stop("flight: the setup's NMIs do not reach the poll frame %d" % poll)
			return
	count_ev("flight_setup_nmis", fired)
	# port-113: the vblank poll 80:C1A4 waits for an NMI unless the setup ended inside the vblank of its last NMI;
	# the tape's loop frame (the loop's first entry) says which: loop - poll NMIs from the poll to the loop, one of
	# them the frame wait 80:858C's (no loop frame: the poll waits, as port-112's dev session)
	h.set_meta("flight_poll_nmi", loop < 0 or loop - poll >= 2)
	count_ev("flight_poll_nmi", 1 if loop < 0 or loop - poll >= 2 else 0)


## port-136 (clock.gd decision 3): the flight's setup under the native clock — no tape row exists, so the clock's
## own constants place it: FLIGHT_SETUP_NMIS NMIs (each shipping the queues, one per frame), then the NMI-less rest
## of the FLIGHT_SETUP_FRAMES span as pad records (the held image, flight_pad_image — the original's song upload
## leaves those frames without an NMI; their positions are recorded truth the native clock cannot derive, and no
## picture from the loop's first frame on depends on where they sat), then the poll waits for its own NMI
## (native_flight_poll_waits: d1's own phase, loop - poll = 2). The LABEL span entry -> the loop's first frame is
## 147 records exactly as d1's [21072, 21217, 21219], and the frame counter advances 122 (120 + the poll + the
## wait; the NMI-less frames do not run the handler's INC $0100) exactly as on d1, whose tape-clock run fired
## flight_setup_nmis = 120 inside the 145-frame span (the anchors show the song upload's 20-frame gap). The
## flight's progress steps on the counter's bit 2 (flight.gd 80:C4A3), so the counter's PHASE at the loop's first
## frame — state carried from the whole run before the flight, as on the original, whose two banked runs carry
## different phases (receipts phase.txt) — decides the loop's stepping.
func flight_setup_native(h) -> void:
	var frames: int = clk.native_flight_setup_frames()
	var nmis: int = mini(clk.native_flight_setup_nmis(), frames)
	var fired := 0
	while fired < frames and h.errors.is_empty():
		if fired < nmis:
			flight_nmi(h, "setup")
		else:
			bemit(flight_pad_image(), "flight_pad")
			flight_log_note("setup", true)
		fired += 1
	count_ev("flight_setup_nmis", mini(nmis, fired))
	h.set_meta("flight_poll_nmi", clk.native_flight_poll_waits())
	count_ev("flight_poll_nmi", 1 if clk.native_flight_poll_waits() else 0)


## a frame wait's NMI inside a call: after the call's inert-phase image was taken, its record follows the inert group
func brec_wait(h) -> void:
	if on_bnd == null:
		return
	if h.has_meta("inert_img") and bctrl != "inert_callend":
		bbuf.append(bimage(h))
	else:
		bemit(bimage(h), "wait")


static func is_inert(im: PackedByteArray) -> bool:
	var fb := (im[0x0106] & 0x80) != 0
	var e1 := (im[0x013B] | (im[0x013C] << 8)) == (im[0x013D] | (im[0x013E] << 8))
	var e2 := (im[0x1290] | (im[0x1291] << 8)) == (im[0x1292] | (im[0x1293] << 8))
	var e3 := (im[0x1172] | (im[0x1173] << 8)) == (im[0x1174] | (im[0x1175] << 8))
	return fb and (im[0x0F3C] != 0 or (e1 and e2 and e3))


## an NMI taken while the logic runs frame f closes that frame: its boundary label is f + 1 (capture format 2: the
## boundary b precedes NMI b; the timing's pass / mode frame is the frame the logic entered in)
const LABEL_AFTER := 1


func bsync(f: int, why: String) -> void:
	if on_bnd == null:
		return
	if blabel > f + LABEL_AFTER:
		bover.append("%s f%d: labels already at %d" % [why, f, blabel])
		return
	while blabel < f + LABEL_AFTER:
		# port-106: in the prologue a pass's NMI-less frames show what the last NMI shipped (the PPU keeps it; a
		# shadow the logic changed since ships only at the next NMI): their boundaries repeat the last image
		if why == "pass" and host.has_meta("name_log") and not blast.is_empty():
			bemit(blast, "pad_" + why)
		else:
			bemit(bimage(host), "pad_" + why)


func bnd_boot_start(bt: Dictionary) -> void:
	if on_bnd == null:
		return
	var nb: int = (bt.get("boot_nmi", []) as Array).size()
	var start: int = int(bt.get("boot_f1", 0)) + LABEL_AFTER - (nb + int(bt.get("boot_waits", 0)))
	if not bwaits.is_empty() or not bnmis.is_empty():
		return                      # port-092: the labels follow the recorded frames (bnd_wait_sync / bnd_nmi_sync)
	var zero := PackedByteArray()
	zero.resize(0x20000)
	while blabel < start:
		bemit(zero, "pad_boot")


## the NMIs of the mode host (boot, the title exit's waits, a mode entry's setup / zone NMIs, the soft reset)
func bnd_mode_hook(h, where: String) -> void:
	if on_bnd == null:
		return
	if where == "zone" and bctrl != "inert_callend" and h.has_meta("zone_inert") \
			and not (h.get_meta("zone_inert") as PackedByteArray).is_empty():
		var im: PackedByteArray = h.get_meta("zone_inert")
		if not is_inert(im):
			binert_fail.append("b%d mode zone NMI at %s: the inert-phase image is not inert" % [
					blabel, str(h.get_meta("zone_inert_at", ""))])
		bemit(im, "mode_zone_inert")
		return
	if where == "wait" and clk_phase == "boot":
		bnd_wait_sync()
	elif where == "boot" and clk_phase == "boot":
		bnd_nmi_sync()
	bemit(bimage(h), "mode_" + where)


## port-099: a frame of the title exit's work in which no NMI runs (the name screen's song load): its boundary
## repeats the last image
func bnd_nmiless(_h) -> void:
	if on_bnd != null and not blast.is_empty():
		bemit(blast, "nmiless")


## port-092: a boot path's frame-wait NMI closes its recorded frame (job boot_wait_frames): pad the labels before it
## with the last emitted image
func bnd_wait_sync() -> void:
	if bwaits.is_empty():
		return
	while bwait_i < bwaits.size() and int(bwaits[bwait_i]) + LABEL_AFTER < blabel:
		bwait_i += 1                # a listed frame already passed (a wait of the passes, not of this path)
	if bwait_i >= bwaits.size():
		return
	var target: int = int(bwaits[bwait_i]) + LABEL_AFTER
	bwait_i += 1
	while blabel < target:
		var im := blast
		if im.size() != 0x20000:
			im = PackedByteArray()
			im.resize(0x20000)
		bemit(im, "pad_boot_wait")


## port-092: a power-on NMI outside a frame wait takes its recorded frame as its label (job boot_nmi_frames)
func bnd_nmi_sync() -> void:
	if bnmi_i >= bnmis.size():
		return
	var target: int = int(bnmis[bnmi_i])
	bnmi_i += 1
	while blabel < target:
		var im := blast
		if im.size() != 0x20000:
			im = PackedByteArray()
			im.resize(0x20000)
		bemit(im, "pad_boot_nmi")


## port-050 (co-position): a frame wait (80:858C) of the scene engine takes the call's next NMI AT the wait: the record
## is the scene's memory the wait sees, the NMI logic runs on that same memory (the scene writes it back at its end).
## Job ctrl "scene_callend" (negative control b1): the port-048 placement (record at the wait, logic at the call's end).
var swaits: Array = []
var inert_done := false
var inert_ran := 0


class SceneMem:
	var sc
	func _init(sc_):
		sc = sc_
	func rd8(o: int) -> int:
		return int(sc.ram[o & 0x1FFFF])
	func wr8(o: int, v: int) -> void:
		sc.w8(o, v & 0xFF)


func scene_dry_wanted() -> bool:
	return free_run and bctrl != "scene_callend" and not run_on


func scene_wait_nmi(_h, sc, post: bool) -> bool:
	if run_on:
		run_step(_h, 2, sc)
		return true
	if not free_run or bctrl == "scene_callend" or (call_nmi_left <= 0 and not clk_rule):
		return false
	if post and not inert_done and int(sc.dry_post) >= 0:
		# the inert phase's NMIs (inside the decompressor / tile loader, between the waits before and after it): their
		# logic runs here, at the phase's end before the first wait after it, on the memory there (their records
		# stay the inert-phase image, law 2); count = the call's NMIs left - the waits still to come (the dry run)
		inert_done = true
		var n: int = call_nmi_left - (0 if clk_rule else int(sc.dry_post))   # rule: the waits take their own
		for i in max(n, 0):
			if not clk_pass_gate("inert"):
				break
			clk_note("call", 0, false)
			call_nmi_left -= 1
			inert_ran += 1
			count_ev("native.nmi_inert_at_phase_end", 1)
			var sm0 := SceneMem.new(sc)
			var r0 := Nmi.run(sm0, nmi_input())
			nmi_after(sm0)
			nmi_n += 1
			if on_bnd != null:
				host.get_meta("native_events").append(["nmi", "inert", r0.dma])
			if str(r0.stop) != "":
				nmi_stops.append("f%d inert: %s" % [cur_frame, str(r0.stop)])
				cur_diffs.append("nmi-stop %s" % str(r0.stop))
		if call_nmi_left <= 0 and not clk_rule:
			return false
	if clk_rule:
		var gw: int = clk.wait_gate(clk_phase, clk_index, nmi_count())
		if gw == 2:
			clk_halt("scene wait")
			return false
		if gw == 1:
			return true
	else:
		call_nmi_left -= 1
	clk_note("call", 0, true)
	count_ev("native.nmi_at_scene_wait", 1)
	if on_bnd != null:
		swaits.append([sc.ram.duplicate(), post])
	var sm := SceneMem.new(sc)
	var res := Nmi.run(sm, nmi_input())
	nmi_after(sm)
	nmi_n += 1
	if on_bnd != null:
		host.get_meta("native_events").append(["nmi", "scene_wait", res.dma])
	if str(res.stop) != "":
		nmi_stops.append("f%d scene_wait: %s" % [cur_frame, str(res.stop)])
		cur_diffs.append("nmi-stop %s" % str(res.stop))
	return true


## a call's end: the in-call NMIs left by the timing (laws 2 and 5), the pass's NMI-less boundaries (law 4) after an
## inert group, then the frame waits' records buffered after the inert image. The scene engine's frame waits whose
## logic already ran at the wait (port-050) emit their record here in call order and run no logic here.
func bnd_call_end(h, name: String) -> void:
	var snap = null
	var snap_at := ""
	if h.has_meta("inert_img"):
		snap = h.get_meta("inert_img")
		snap_at = str(h.get_meta("inert_at", ""))
		h.remove_meta("inert_img")
	var use_snap: bool = snap != null and bctrl != "inert_callend"
	# the scene engine's frame waits (one NMI each) before / after the inert image: [image, post, logic ran]
	var waits: Array = []
	for w in h.get_meta("scene_waits", []):
		waits.append([w[0], w[1], false])
	for w in swaits:
		waits.append([w[0], w[1], true])
	var n_ran := swaits.size()
	var n_iran := inert_ran
	swaits = []
	inert_ran = 0
	inert_done = false
	if h.has_meta("scene_waits"):
		h.remove_meta("scene_waits")
	var pre: Array = []
	var post: Array = []
	if bctrl != "inert_callend" or n_ran > 0:
		for w in waits:
			if bool(w[1]):
				post.append(w)
			else:
				pre.append(w)
	var total := call_nmi_left + n_ran + n_iran
	if pre.size() + post.size() > total:
		if on_bnd != null:
			binert_fail.append("b%d call %s: scene waits %d exceed the call's NMIs %d" % [blabel, name,
					pre.size() + post.size(), total])
		pre = []
		post = []
	var n_inert := total - pre.size() - post.size()
	if use_snap and on_bnd != null and (n_inert > 0 or gap_left > 0) and not is_inert(snap):
		binert_fail.append("b%d call %s at %s: the inert-phase image is not inert" % [blabel, name, snap_at])
	var k := 0
	while k < total:
		var ran := false
		if k < pre.size():
			ran = bool(pre[k][2])
		elif k < pre.size() + n_inert:
			ran = k - pre.size() < n_iran
		else:
			ran = bool(post[k - pre.size() - n_inert][2])
		if on_bnd != null:
			if k == pre.size() and snap != null and gap_left > 0:
				# law 4: the pass's NMI-less boundaries (NMIs disabled for the load) precede the inert group and
				# repeat the last boundary's image (the state before the load)
				for i in gap_left:
					bemit(blast, "nmiless")
				gap_left = 0
			if k < pre.size():
				bemit(pre[k][0], "scene_wait")
			elif k < pre.size() + n_inert:
				if use_snap:
					bemit(snap, "inert")
				else:
					bnamed["callend " + name] = int(bnamed.get("callend " + name, 0)) + 1
					bemit(bimage(h), "callend")
			else:
				bemit(post[k - pre.size() - n_inert][0], "scene_wait_post")
		k += 1
		if not ran:
			call_nmi_left -= 1
			if not clk_pass_gate("call_end"):
				continue
			native_nmi("call %s" % name)
			clk_note("call", 0, false)
	call_nmi_left = 0
	if on_bnd != null and snap != null and gap_left > 0:
		for i in gap_left:
			bemit(blast, "nmiless")
		gap_left = 0
	if on_bnd != null:
		for im in bbuf:
			bemit(im, "wait_after_inert")
	bbuf = []


## port-184: the timing a terminal pass's after-terminal boot runs with (bnd_after_terminal's first argument).
## The defeat restart (the death path's far exit — chain/death_scene.gd set defeat_restart) takes the tape's own
## recorded restart timing: boot_timing.restarts, one closed entry per restart, taken in order, one per defeat far
## exit. Every other terminal pass (the attract demo's soft reset) keeps the power-on timing, reused. A defeat far
## exit with no entry left stops by name: the restart's seed draw (80:81C2) reads the PPU counters, so the power-on
## timing and seed are never reused for a restart.
func restart_boot_bt(restart: bool, power_on: Dictionary, far: int) -> Dictionary:
	if not restart:
		return {"stop": "", "boot": power_on, "boot_timing": "the power-on path's (reused)"}
	if restart_taken >= restart_entries.size():
		return {"stop": RESTART_BOOT_STOP % far, "boot": {}, "boot_timing": ""}
	var entry: Dictionary = restart_entries[restart_taken]
	restart_taken += 1
	return {"stop": "", "boot": clk.boot_inputs(entry),
			"boot_timing": "the restart's own (tape boot_timing.restarts[%d])" % [restart_taken - 1]}


## past the terminal pass: the boot from 80:8034 on the chain's image (the boot host) until it stops. The attract
## demo's soft reset reuses the power-on path's boot timing positions (named as such); the defeat restart boots on
## its own recorded restart timing (the tape's boot_timing.restarts entry, port-184's restart_boot_bt)
func bnd_after_terminal(bt: Dictionary, end_f: int, next_mode: int = -1, bt_name: String = "the power-on path's (reused)") -> Dictionary:
	var out := {"from_label": blabel, "boot_timing": bt_name, "end_f": end_f}
	if not terminal_reached:
		out["stop"] = "no terminal pass reached"
		return out
	host.reset()
	host.mem = mem
	host.me_sound_native = true
	host.me_events = {}
	host.me_out = []
	host.me_stops = []
	host.me_nmi_run = 0
	bfull = true
	# the soft reset's records are collected first: its NMIs end at the next mode entry's frame (the timing), the
	# boundaries before them without an NMI (law 4) take the reset's first NMI image
	bcollect = true
	bcbuf = []
	nmi_label = -1
	clk_phase = "reset"
	if clk != null:
		clk.wait_i = 0
	var why: String = host.boot_run(bt.get("boot_nmi", []), bt.get("boot_seed", []), 0x808034)
	clk_phase = "pass"
	bcollect = false
	reset_nmi += host.me_nmi_run
	if clk != null:
		clk.anchors.append(["reset", next_mode, -1, nmi_count(), host.me_wait_n])
	if end_f == -2:
		# port-091: a rule clock: the next mode entry's frame follows from the NMIs fired (the reset's included)
		end_f = clk.mode_frame(next_mode, nmi_count()) if next_mode >= 0 and next_mode < clk.mode_count() else -1
	for o in host.own:
		mem[o] = int(host.own[o])
	host.own = {}
	host.view = {}
	bfull = true
	var pad: int = (end_f + LABEL_AFTER - blabel - bcbuf.size()) if end_f >= 0 else 0
	out["collected"] = bcbuf.size()
	out["pad"] = pad
	var rw: Array = brwaits if not brwaits.is_empty() else bwaits
	var synced := not rw.is_empty()
	out["wait_synced"] = synced
	if synced:
		bwaits = rw
		# port-092: the reset's frame waits close their recorded frames (the listed frames from the reset's start on)
		bwait_i = 0
		while bwait_i < bwaits.size() and int(bwaits[bwait_i]) + LABEL_AFTER <= blabel:
			bwait_i += 1
		pad = 0
	if not bcbuf.is_empty():
		for i in max(pad, 0):
			bcen["pad_reset"] = int(bcen.get("pad_reset", 0)) + 1
			on_bnd.call(blabel, (bcbuf[0][0] as PackedByteArray).duplicate(), [])
			blabel += 1
	var prev_im: PackedByteArray = blast
	for r in bcbuf:
		if synced and str(r[2]) == "mode_wait" and bwait_i < bwaits.size():
			var target: int = int(bwaits[bwait_i]) + LABEL_AFTER
			bwait_i += 1
			while blabel < target:
				bcen["pad_boot_wait"] = int(bcen.get("pad_boot_wait", 0)) + 1
				var im := prev_im
				if im.size() != 0x20000:
					im = PackedByteArray()
					im.resize(0x20000)
				on_bnd.call(blabel, im.duplicate(), [])
				blabel += 1
		prev_im = r[0]
		if prows:
			# the collected rows were made before this boundary: their label is known only now
			for x in r[1]:
				x["f"] = blabel - 1
				if x.has("hit_b"):
					x["hit_b"] = blabel
			prow_ship(r[1], r[0], str(r[2]), blabel)
		on_bnd.call(blabel, r[0], r[1])
		blabel += 1
	if synced and end_f >= 0:
		while blabel < end_f + LABEL_AFTER:
			bcen["pad_reset"] = int(bcen.get("pad_reset", 0)) + 1
			on_bnd.call(blabel, (prev_im if prev_im.size() == 0x20000 else blast).duplicate(), [])
			blabel += 1
		if blabel > end_f + LABEL_AFTER:
			bover.append("soft reset: labels at %d past the next mode entry's frame %d" % [blabel, end_f])
	bcbuf = []
	if prows:
		rows_label()
		for x in Rows.rows:
			x["f"] = blabel - 1
	out["stop"] = why
	out["to_label"] = blabel
	out["nmi"] = host.me_nmi_run
	# port-084: the boot path reached its mode call (80:B3D6) with no error; `stop` may still name the reused power-on
	# NMI positions it could not place (they never recur on the reset's path)
	out["mode_call"] = host.be_done and host.errors.is_empty()
	return out


func bnd_out() -> Dictionary:
	return {"next_label": blabel, "census": bcen, "callend_by_name": bnamed, "inert_fail": binert_fail, "run": run_cen, "run_log": run_log,
			"label_over": bover, "incr_checks": bchk / 250, "incr_mismatch": bmis, "ctrl": bctrl,
			"on": on_bnd != null, "provider_rows": prows, "rows": Rows.census.duplicate() if prows else {}}


# ---- port-050: the run index (chain-timing/3) ------------------------------------------------------------------------
## An in-call NMI of the VM loop 8C:D3E2 carries its position in the call: [glyph draws 8C:A960, window fills 8C:B2F2,
## frame waits 80:858C, ring-end stores 7E:013D, in the wait loop] counted from the call's site by the capture. The
## native run counts the same producer steps (text hosts: the block entries and the shared wait point; the scene
## engine: its frame waits and its ring stores; the pass host's stores to 7E:013D) and takes the NMI - record and
## logic together, on the memory the call runs on - at its count: an NMI in a wait loop at that wait (after the
## step), any other NMI at the latest point its counts still hold (right before the next producer step, or the call's
## end). A count the native run passes without meeting fires late and is counted by name (run_late).
var run_q: Array = []
var obj_draw_rows: Dictionary = {}     # port-108: "f:call" -> [k, ...] (the tape's obj_nmi_draws)
var store_rows: Dictionary = {}         # port-108: "f:call" -> [k, ...] (the tape's call_nmi_stores)
var fade_rows: Dictionary = {}          # port-108: "f:call" -> [k, ...] (the tape's vm_nmi_fades)
var intro_rows: Dictionary = {}         # port-118: "f:call" -> k (the tape's vm_intro_nmis)
var intro_left := 0                     # port-118: this call's run NMIs still to fire before its first draw
var intro_on := 0                       # port-118: the count the tape named for this call (diagnostics)
var intro_steps0 := -1                  # port-118: RngStep.steps at the call's start (the intro region ends at its first draw)
var fade_k: Array = []                  # the open VM loop call's fade positions still due
var fade_q0 := 0                        # the CGRAM queue end 7E:1290 at the VM loop call's start
var store_k: Array = []                 # the open stepped call's store positions still due (k > 0)
var store_n := 0                        # the bank-$7F bytes the open call stored so far
var store_target := 0                   # the open stepped call's routine
var store_on := false                   # the open call places NMIs by its stores
var obj_draws_k: Array = []            # the open object pass call's positions still due
var obj_draws0 := 0                    # RngStep.steps at the object pass call's start
var run_cnt: Array = [0, 0, 0, 0]
var map_edit_rows: Dictionary = {}
var map_edit_k: Array = []
var run_on := false
var run_name := ""
var run_cen: Dictionary = {}
var run_ord := 0
var run_ord_f := -1
var run_log: Array = []
var run_defer := 0


static func run_le(v: Array, c: Array) -> bool:
	for i in 4:
		if int(v[i]) > int(c[i]):
			return false
	return true


static func run_eq(v: Array, c: Array) -> bool:
	for i in 4:
		if int(v[i]) != int(c[i]):
			return false
	return true


func run_bump(k: String) -> void:
	run_cen[k] = int(run_cen.get(k, 0)) + 1


func run_fire(h, sc, why: String) -> void:
	var v: Array = run_q.pop_front()
	# port-118: a run NMI of this call taken before its first draw is one of the tape's intro NMIs (vm_intro_nmis):
	# count it, whatever rule fired it, so the intro rule below fires exactly the recorded rest
	if intro_left > 0 and run_name == "8CD3E2" and RngStep.steps == intro_steps0:
		intro_left -= 1
		if intro_left == 0:
			count_ev("intro_nmis", intro_on)
	if not map_edit_k.is_empty():
		map_edit_k.pop_front()
	if not clk_pass_gate("run"):
		return
	clk_note("run", v.duplicate(), why == "wait")
	if not run_eq(v, run_cnt):
		run_bump("run_late")
	if run_log.size() < 4000:                    # diagnostic: label, call, position, the native counts, how
		run_log.append([blabel, run_name, v, run_cnt.duplicate(), why, cur_frame])
	run_bump("run_" + why)
	count_ev("native.nmi_run_" + why, 1)
	if on_bnd != null:
		if sc != null and gap_left > 0 and not (sc.first_inert as PackedByteArray).is_empty():
			# law 4: the pass's NMI-less boundaries precede the load's NMIs and repeat the last boundary's image
			for i in gap_left:
				bemit(blast, "nmiless")
			gap_left = 0
		var im: PackedByteArray = (sc.ram as PackedByteArray).duplicate() if sc != null else bimage(h)
		if sc == null:
			bpad_to_nmi()
		bemit(im, "run_" + why)
	if sc != null and bctrl == "scene_callend":
		# negative control b1: the scene engine's NMIs keep their record here, their logic goes back to the call's
		# end (port-048's placement)
		run_defer += 1
		return
	if sc != null:
		var sm := SceneMem.new(sc)
		var res := Nmi.run(sm, nmi_input())
		nmi_after(sm)
		nmi_n += 1
		if on_bnd != null:
			host.get_meta("native_events").append(["nmi", "run " + why, res.dma])
		if str(res.stop) != "":
			nmi_stops.append("f%d run: %s" % [cur_frame, str(res.stop)])
			cur_diffs.append("nmi-stop %s" % str(res.stop))
	else:
		native_nmi("run %s %s" % [run_name, why])


## a producer step of class `cls` (0 glyph draw, 1 window fill, 2 frame wait, 3 ring-end store) inside the call
func run_step(h, cls: int, sc) -> void:
	if story_tail_on and story_name_on and run_on:
		story_tail[cls] = int(story_tail[cls]) + 1
	if not run_on or flight_scene or story_name_on:
		return
	# port-106: while the call still has nested passes to run, its run NMIs land at their entity loops' polls
	# (nest_poll_nmi), never before a producer step
	while not run_q.is_empty() and run_le(run_q[0], run_cnt) and (sc != null or nest_poll_i >= nest_polls.size()) \
			and (map_edit_k.is_empty() or int(map_edit_k[0]) == 0) and not pass_text_split_pending():
		run_fire(h, sc, "before_step")
	run_cnt[cls] = int(run_cnt[cls]) + 1
	# port-118 (r2): the intro placement is per-call recorded truth (the tape's vm_intro_nmis, derived from the
	# capture's seg order; absent = port-106's poll placement). While the call still owes intro NMIs and its first
	# draw has not run (RngStep.steps still at the call's start value), the head row fires right after the producer
	# step that completes its counts: the first sweep (8F:DBFD) then reads the frame clock the NMI already bumped,
	# and its idle stamp test (8F:DC01) hands the ambient draw 8F:DCCF the other carry (the h recording, call at
	# f6834: 320 kind-0 rows for 319 polls, the surplus taken in the intro; the w2v control at f6872 is
	# shape-identical yet its recording took none there — no counts rule tells them apart, only the seg order does).
	# run_fire counts every pre-first-draw fire against the tape's count, so this loop fires exactly the recorded
	# rest; a surplus beyond it keeps the nested rules' placement.
	# A nested pass owns its poll NMI even before its first draw. Reaching the producer counts
	# inside that pass must not spend the poll's row here and then spend another row at its poll.
	while nest_depth == 0 and run_name == "8CD3E2" and intro_left > 0 and RngStep.steps == intro_steps0 \
			and not run_q.is_empty() and int(run_q[0][4]) == 0 \
			and run_le(run_q[0], run_cnt) \
			and (map_edit_k.is_empty() or int(map_edit_k[0]) == 0):
		run_fire(h, sc, "intro_work")
	if cls == 2 and clk_rule:
		# port-091 the rule: this frame wait takes the next NMI (record and logic at the wait), never from a list
		var gw: int = clk.wait_gate(clk_phase, clk_index, nmi_count())
		if gw == 2:
			clk_halt("run-index wait")
		elif gw == 0:
			var rv: Array = run_cnt.duplicate()
			rv.append(1)
			run_q.push_front(rv)
			run_fire(h, sc, "wait")
	elif cls == 2:
		while not run_q.is_empty() and int(run_q[0][4]) == 1 and run_le(run_q[0], run_cnt):
			run_fire(h, sc, "wait")
			# A text-scene wait returns as soon as its frame counter ticks. Nested calls can leave the
			# producer count ahead of the recording, but that does not let this wait consume the next
			# wait's NMI before the caller has queued its remaining transfer and restored its pen.
			if h != null and h.has_meta("jungle_scene_started"):
				break


## the ring-end store (7E:013D) of the pass host or the scene engine
func run_ring(h, sc = null) -> void:
	if run_on:
		run_step(h, 3, sc)


## port-104: the frame a routine is entered in, mid-call: the NMIs taken so far plus the call's queued run NMIs whose
## run-index counts the entry has already reached (the original took them before this point; the port runs their
## logic at the latest point the counts hold, here the call's end): [NMIs taken, queued reached, frame]
func entry_frame() -> Array:
	var reached := 0
	if run_on:
		while reached < run_q.size() and run_le(run_q[reached], run_cnt):
			reached += 1
	var n: int = pad_n + reached
	var frame := -1
	for row in pad_nmi_frames:                     # a pure lookup (pad_frame_of keeps a forward-only segment cursor)
		if int(row[0]) <= n:
			frame = int(row[1]) + n - int(row[0])
	return [pad_n, reached, frame]


func run_call_end(h) -> void:
	if not run_on:
		run_q = []
		return
	if host.has_meta("op99_tail_done") and not tail_pass_on and not tail_polls.is_empty():
		# port-114: the flight pass's VM call ends (the slot waits, op A7): its reached CPU-time rows fire here while
		# more rows outside the frame waits are queued than the tail's entity-loop polls; the rest are the tail's
		while not run_q.is_empty() and run_le(run_q[0], run_cnt) and int(run_q[0][4]) == 0 \
				and _queued_outside_waits() > tail_polls.size():
			run_fire(h, null, "at_end")
		tail_rows = run_q.duplicate()
		run_q = []
		tail_pass_on = true
		if clk != null and loop_pass_i + 1 < clk.pass_count():
			tail_hold_i = loop_pass_i + 1         # port-116: the tape's resumed row (the rest of the tail's last pass)
		run_on = false
		count_ev("tail_rows_kept", tail_rows.size())
		return
	while not run_q.is_empty():
		if not map_edit_k.is_empty() and int(map_edit_k[0]) != 0:
			cur_diffs.append("map edit NMI did not reach its protected operation")
		if not run_le(run_q[0], run_cnt):
			bnamed["run_unreached " + run_name] = int(bnamed.get("run_unreached " + run_name, 0)) + 1
			run_bump("run_unreached")
		run_fire(h, null, "at_end")
	while run_defer > 0:
		run_defer -= 1
		native_nmi("run %s deferred" % run_name)
	run_on = false


# ---- port-106: the frame-logic pass nested in a text host --------------------------------------------------------
## The text hosts (pass/text_hosts.gd) run the whole frame-logic pass nested while a subtitle prints or waits (JSL
## 8E:E3EF at 8C:A5E2 / A6DE / A7DE): the skeleton runs again on the same host (its VM loop meets the re-entry guard
## and returns). Its calls take no per-call setup of their own: the outer call's named-event state is kept aside and
## comes back after it. Its entity loop polls the frame counter like the top level; its round count is the outer
## call's next poll entry (nest_polls), and the NMI that ends the loop is the outer call's next run-index NMI, taken
## at that poll (record and logic together).
var nest_depth := 0
var nest_skel = null
var nest_polls: Array = []
var nest_poll_i := 0
var nest_kk := -1
var nest_runs := 0
var nest_last_n := -1             # the NMI count after the last nested entity loop's poll NMI (-1: none in this call)


func nested_pass(h, site: String) -> void:
	if nest_depth > 0:
		h.stop("8E:E3EF a frame-logic pass nested twice (text host JSL at %s)" % site)
		return
	if nest_skel == null:
		nest_skel = Skeleton.new()
		nest_skel.discover()
	var kept := {"polls": h.polls, "poll_i": h.poll_i, "draws": h.draws, "draw_i": h.draw_i,
			"draw_states": h.draw_states, "draw": h.draw, "waits": h.waits}
	h.draws = []
	h.draw_i = 0
	h.draw_states = []
	h.draw = Callable()
	nest_depth += 1
	nest_runs += 1
	if death_on and pad_n == nest_last_n and nest_poll_i < nest_polls.size() and int(nest_polls[nest_poll_i]) == 0 \
			and bctrl != "nest_zero_loop":
		# Party defeat: a zero round count says the original took an NMI between two nested entity loops with no
		# frame wait in between (CPU time). It fires at the nested pass's start, before the pass rebuilds the
		# sprite list, so it shows the previous pass's sprites; the loop's own start then sees it already spent.
		death_nmi(h, "pass_start")
	nest_skel.run_pass(h)
	nest_depth -= 1
	nest_kk = -1
	for k in kept:
		h.set(k, kept[k])
	count_ev("native.nested_pass", 1)


## a call of the nested pass: the entity loop takes the outer call's next round count
func nest_call_begin(h, target: int) -> void:
	if target != 0x8F97C8:
		return
	h.polls = []
	h.poll_i = 0
	if nest_poll_i >= nest_polls.size():
		# port-123 native-policy decision 1 (clock.native_nested_round): under the native clock the round count is
		# the clock's own (a frame's worth) when the call's recorded list holds none left; the tape and hybrid
		# clocks are not asked and keep their recorded-round stop.
		var nround: int = clk.native_nested_round(nest_polls.size() - nest_poll_i) if clk != null else -1
		if nround >= 0:
			nest_polls.append(nround)
			count_ev("native.nested_round", 1)
		else:
			h.stop("8E:E3EF nested pass %d: the timing holds no entity-loop round count for it (%d given)" % [
				nest_runs, nest_polls.size()])
			nest_kk = -1
			return
	nest_kk = int(nest_polls[nest_poll_i])
	nest_poll_i += 1
	if nest_kk == 0 and nest_poll_i < nest_polls.size() and bctrl != "nest_zero_loop":
		# a round count of 0 is how the capture's poll reads look when an NMI came between two nested entity loops
		# (the next loop starts on the stepped counter: its reads are one value later, the group before keeps only
		# the last loop's stepped read): one loop of the next count + 1 rounds. That NMI is the text call's frame
		# wait's (already taken at its wait) or, when no NMI ran since the last nested loop's, one the original took
		# inside this nested pass before its entity loop: the call's next run-index NMI, fired here at the loop's
		# start. Job ctrl "nest_zero_loop" keeps a separate 0-round loop.
		nest_kk = int(nest_polls[nest_poll_i]) + 1
		nest_poll_i += 1
		if death_on and pad_n == nest_last_n:
			death_nmi(h, "before_loop")
		elif pad_n == nest_last_n and run_on and not run_q.is_empty():
			count_ev("native.nested_cpu_nmi", 1)
			run_fire(h, null, "nested_before_loop")
	var cm := ChainMem.new(h, self)
	var c0 := cm.rd8(0x0100) | (cm.rd8(0x0101) << 8)
	for i in nest_kk:
		h.polls.append(c0)
	h.polls.append((c0 + 1) & 0xFFFF)


## the nested entity loop's last poll: the outer call's next run-index NMI lands here. The call can hold more run NMIs
## than nested passes (an NMI the original took inside a nested pass's work, CPU time): while the queue still holds
## more entries than the call's nested passes left, and the entry after the front one is reached as well, the front
## one is such an NMI and fires first (record and logic), right before the poll's own.
func nest_poll_nmi(h) -> void:
	nest_kk = -1
	if death_on:
		death_nmi(h, "poll")
		nest_last_n = pad_n
		return
	if not run_on or run_q.is_empty():
		# port-123 native-policy decision 2 (clock.native_nested_poll_nmi): under the native clock the poll's NMI
		# is made by the native clock when the call holds no run-index NMI left; the tape and hybrid clocks are not
		# asked and keep their no-NMI stop.
		if clk != null and clk.native_nested_poll_nmi():
			# port-136: the poll's NMI CLOSES a frame of the nested pass, so its boundary record ships that frame's
			# picture exactly as the recorded clocks' poll NMI does (run_fire's record): a native run whose nested
			# pass waits inside a text host (the jungle intro's confirm wait, 8C:A691) otherwise emits no record at
			# all — the picture path starves, the display stops stepping, a live-key press is never sent, the pad
			# latch 7E:0104 stays empty and the wait never ends (S382 step 2's spin: minutes at full CPU, no
			# boundary). The record, then the NMI, as at every other poll.
			brec(h, "poll")
			# port-137: the close can land inside this wait (the budget runs out while the text box still
			# needs B): stop here on the consumer close -- the outer pass loop's stop (port-123 shape,
			# native clock, no horizon) is never reached from the nested wait (S385's spin)
			if host.has_meta("boundary_closed") and clk.kind == "native" and clk.horizon < 0:
				h.stop("the boundary consumer closed at b%d inside a nested wait (the picture path ended; the run stops with it)" % int(host.get_meta("boundary_closed", -1)))
				return
			native_nmi("nested poll")
			count_ev("native.nested_poll_nmi", 1)
			nest_last_n = pad_n
			return
		h.stop("8E:E3EF nested pass %d: its poll has no run-index NMI left in the call" % nest_runs)
		return
	var polls_left: int = nest_polls.size() - nest_poll_i + 1
	while run_q.size() >= 2 and run_le(run_q[1], run_cnt) and int(run_q[0][4]) == 0 \
			and _queued_outside_waits() > polls_left:
		run_fire(h, null, "nested_work")
	run_fire(h, null, "nested_poll")
	nest_last_n = pad_n


## the queued run NMIs not taken in a frame wait (those fire at their wait)
func _queued_outside_waits() -> int:
	var n := 0
	for v in run_q:
		if int(v[4]) == 0:
			n += 1
	return n


# ---- port-123: the entry log (env-gated, off by default) ----------------------------------------------------------
## Env ENGINE_ENTRY_PCS = a comma list of hex PCs (8FCD51,8CD241,...): the runner logs into its out doc's "entries"
## the FIRST entry it sees of each listed PC — a top-level system call of the pass skeleton (kind "call") or a call
## of a nested pass (kind "nest") — with the pass's frame and the zone word of the mode entry the run is in (the
## cell $0ADB the zone_words diagnostic reads; -1 before the first zone load). A listed PC the port never enters as
## a call of its own (its logic is inlined in a larger routine) is logged with kind "absent", frame -1; the handoff
## names the port routine that contains it, with routine_census.py's row as evidence.
## Env ENGINE_ENTRY_ALL names a file: EVERY call entry goes there as one JSON line {f, zone, site, target, nest} —
## a mapping diagnostic for the checks, read by no engine path.
var entry_pcs: Array = []          # the listed PCs, as ints
var entry_seen: Dictionary = {}    # pc -> true once logged
var entry_log: Array = []
var entry_all_f = null
var zone_word_now := -1            # the last mode entry's zone word (run_mode_free sets it)


func entry_setup() -> void:
	entry_pcs = []
	entry_seen = {}
	entry_log = []
	for part in OS.get_environment("ENGINE_ENTRY_PCS").split(",", false):
		var hex := part.strip_edges()
		if hex.is_valid_hex_number():
			entry_pcs.append(int(hex.hex_to_int()))
	for pc in entry_pcs:
		entry_log.append({"pc": "%06X" % pc, "kind": "absent", "frame": -1, "zone_word": -1})
	var allp := OS.get_environment("ENGINE_ENTRY_ALL")
	if allp != "":
		entry_all_f = FileAccess.open(allp, FileAccess.WRITE)


## one call entry observed (call_begin: every system call, top-level or nested)
func entry_call(site: int, target: int) -> void:
	if entry_all_f != null:
		entry_all_f.store_line(JSON.stringify({"f": cur_frame, "zone": zone_word_now, "site": "%06X" % site,
			"target": "%06X" % target, "nest": nest_depth}))
	if entry_pcs.is_empty() or entry_seen.has(target):
		return
	var i := entry_pcs.find(target)
	if i < 0:
		return
	entry_seen[target] = true
	entry_log[i] = {"pc": "%06X" % target, "kind": "call" if nest_depth == 0 else "nest", "frame": cur_frame,
		"zone_word": zone_word_now}


func entry_finish(out: Dictionary) -> void:
	if entry_all_f != null:
		entry_all_f.close()
		entry_all_f = null
		out["entry_all"] = OS.get_environment("ENGINE_ENTRY_ALL")
	if not entry_pcs.is_empty():
		out["entries"] = entry_log.duplicate()


# ---- port-091: the clock's surface in the run ---------------------------------------------------------------------
var clk = null                    # chain/clock.gd (the recording-free run only)
var clk_rule := false             # the rule: every frame wait the engine executes takes the next NMI
var clk_out := ""                 # job clock_out: the produced timing (chain-timing/3 + boot timing) written there
var clk_phase := "boot"           # boot / mode / pass / exit / reset (the test switches name a phase and an index)
var clk_index := 0
var clk_ci := 0                   # the current call's index in its pass (the produced NMI entries' first field)
var clk_stop := ""                # the first withheld NMI's stop (test switch withhold_after)
var clk_at_wait: Array = []       # tape + log: the pass's timing NMIs taken at a frame wait the game executed
var nmi_done := 0                 # the NMIs of the finished segments
var reset_nmi := 0                # the soft reset's NMIs (the boot host's, after the terminal pass)


## every NMI the run fired so far (the rule clocks' frame count, without the NMI-less frames)
func nmi_count() -> int:
	return nmi_done + nmi_n + reset_nmi


## the produced timing's entry of an NMI the run fired in the current call; tape + log: an at-wait mark
func clk_note(what: String, k: Variant, at_wait: bool) -> void:
	if clk == null or not free_run:
		return
	clk.note(clk_ci, what, k)
	if at_wait and clk.log_on:
		clk_at_wait.append([clk_ci, what, k])


## an NMI inside work / at a poll / before a call (not a rule wait): false when the clock withholds it (the run stops)
func clk_pass_gate(where: String) -> bool:
	if clk == null or not free_run:
		return true
	if clk.nmi_gate(clk_phase, clk_index, nmi_count()) == 2:
		clk_halt(where)
		return false
	return true


func clk_halt(where: String) -> void:
	if clk_stop == "":
		clk_stop = "clock: NMI withheld from f%d on (%s, %s %d, frame %d): no NMI ends the frame" % [
				clk.withhold_after, where, clk_phase, clk_index, clk.frame(nmi_count())]
	cur_diffs.append(clk_stop)


## the rule's NMI at a frame wait outside the run index (a pass call's 80:858C wait)
func rule_wait_nmi(h) -> void:
	var gw: int = clk.wait_gate(clk_phase, clk_index, nmi_count())
	if gw == 2:
		clk_halt("wait")
		return
	if gw == 1:
		return
	count_ev("nmi_at_wait", 1)
	if free_run:
		brec_wait(h)
	native_nmi("wait")
	clk_note("call", 0, true)


## port-091 r2: the order inside a call under a rule clock. The policy keeps the original's entry order: the call's
## inside-work NMIs it lists BEFORE the call's poll entry came first in the original (CPU time), so they fire here,
## right before the poll NMI (in the loop or at the call's end), each with the call-end image record; the rest keep
## their call-end place (bnd_call_end). TapeClock keeps today's order (byte-identical behaviour).
func call_first_nmis(h, ci: int, name: String, where: String) -> void:
	if not clk_rule or call_nmi_left <= 0:
		return
	var n := 0
	for t in nmi_now:
		if int(t[0]) != ci:
			continue
		if str(t[1]) == "poll":
			break
		if str(t[1]) == "call":
			n += 1
	for i in mini(n, call_nmi_left):
		call_nmi_left -= 1
		if not clk_pass_gate("call_end"):
			continue
		count_ev("native.nmi_call_before_poll_" + where, 1)
		if on_bnd != null:
			bnamed["callend " + name] = int(bnamed.get("callend " + name, 0)) + 1
			bemit(bimage(h), "callend")
		native_nmi("call %s" % name)
		clk_note("call", 0, false)


## the mode host's NMIs under a rule clock (boot, title exit, mode entry, soft reset): 0 take, 1 suppressed, 2 withheld
func clk_mode_gate(where: String) -> int:
	var n: int = nmi_count() + int(host.me_nmi_run)
	if where == "wait" or where == "zone_wait":
		return clk.wait_gate(clk_phase, clk_index, n)
	return clk.nmi_gate(clk_phase, clk_index, n)


## the boot's end: the produced boot timing (the boot's own waits, the positions it placed, the seed it drew, the
## frame it ended in); the rule clocks add the boot's NMI-less lead frames first
func clk_boot_end(binp: Dictionary, tape_f1: int) -> void:
	clk.boot_lead()
	var n := nmi_count()
	var f1: int = tape_f1 if clk.kind == "tape" else clk.frame(n)
	var placed: Array = []
	for e in (binp.get("boot_nmi", []) as Array).slice(0, int(host.be_nmi_i)):
		placed.append([int(e[0]), int(e[1])])
	var seed_used: Array = []
	for x in binp.get("boot_seed", []):
		seed_used.append(int(x))
	clk.prod_boot = {"boot_f1": f1, "boot_nmi": placed, "boot_seed": seed_used,
			"boot_waits": int(host.me_wait_n)}
	clk.anchors.append(["boot", 0, f1, n, int(host.me_wait_n), int(host.be_nmi_i)])


# ---- port-096: the pad as a recorded input --------------------------------------------------------------------------
## Job `pad`: the tape's joypad column, rows [frame, word]: the word the original's NMI of host frame `frame` stored at
## 7E:0EC8 (a little-endian word in the $4218 layout: Start = 0x1000, R = 0x0010; nmi.gd BUTTON names the bits). Every
## NMI the engine runs reads the word of its frame and stores it like the original (nmi.gd 80:8478); a frame without a
## row reads 0, no button.
## Job `pad_nmi_frames`: the tape's nmi_frames column, rows [n, frame]: the n-th NMI since power-on ran in host frame
## `frame`, the NMIs after it one per frame up to the next row. An NMI's frame is read from it by the runner's own NMI
## count (`pad_n`, every NMI site below calls nmi_input once), never from the picture records: an in-call, load-phase
## or inert NMI whose record is emitted late or early still reads its own frame. Pad rows without the column are an
## error by name (every NMI then reads 0).
## Job `pad_cells`: the cells [frame, frame counter $0100..$0103, $0EC8, $0104, word read, n] after every NMI, in
## out.pad.cells. With no rows nothing changes: every NMI reads 0, as before this card.
var pad_rows: Dictionary = {}
var pad_nmi_frames: Array = []
var pad_seg := 0                 # the nmi_frames row of the current NMI (n only rises)
var pad_cells_on := false
var pad_cells: Array = []
var pad_n := 0                   # NMIs run since power-on (the game's NMI order)
var pad_frame := -1              # the host frame of the NMI whose logic runs now (-1: no nmi_frames column)
var pad_read := 0                # NMIs that read a nonzero word
var pad_last := 0                # the word the last NMI read (the pad cells' word column)
## port-101: the live pad. A Callable(frame, next_frame) -> word set before the run by the host (play.gd: Godot input; poweron.gd's
## scripted check mode); static, so the host sets it on the script without reaching the runner the pipe's source builds.
## Invalid (the default) = the recorded tape path.
static var pad_source: Callable = Callable()
## port-102: the label of the boundary record emitted last (capture format 2: boundary b precedes NMI b, so while an
## NMI asks the pad source this is that NMI's label; its picture is b + 1, the display frame it is drawn at). -1 before
## the first record and while the soft reset collects its records. Static, read by the host's pad source (play.gd).
static var nmi_label := -1
var pad_by_buttons: Dictionary = {}
var pad_first: Array = []
var pad_unmapped := 0            # NMIs that ran with pad rows but no nmi_frames column (an error by name)
var pad_counter_is_n := 0        # diagnostic: NMIs after which the frame counter $0100 equals n
var pad_counter_first_not_n: Array = []


func pad_setup(job: Dictionary) -> void:
	pad_rows = {}
	for r in job.get("pad", []):
		pad_rows[int(r[0])] = int(r[1]) & 0xFFFF
	pad_nmi_frames = []
	for r in job.get("pad_nmi_frames", []):
		pad_nmi_frames.append([int(r[0]), int(r[1])])
	pad_seg = 0
	pad_cells_on = bool(job.get("pad_cells", false))
	pad_cells = []
	name_rows = []
	name_uploads = []
	pad_n = 0
	pad_frame = -1
	pad_read = 0
	pad_last = 0
	pad_by_buttons = {}
	pad_first = []
	pad_unmapped = 0
	pad_counter_is_n = 0
	pad_counter_first_not_n = []
	host.set_meta("nmi_input", Callable(self, "nmi_input"))
	host.set_meta("nmi_after", Callable(self, "nmi_after"))
	host.set_meta("nmi_dma", Callable(self, "name_log_dma"))
	host.set_meta("name_upload", Callable(self, "name_log_upload"))
	# port-099: the name screen has no exit before a confirm: a run with no boundary consumer (clock_check's runs) ends
	# it by name at a game counter (the job's name_horizon; default: the tape's last pad frame + 600)
	if host.has_meta("name_horizon"):
		host.remove_meta("name_horizon")
	var horizon := int(job.get("name_horizon", -1))
	if horizon < 0 and on_bnd == null and not pad_rows.is_empty():
		horizon = int(pad_rows.keys().max()) + 600
	if horizon >= 0:
		host.set_meta("name_horizon", horizon)


## the host frame of the n-th NMI under the nmi_frames rows (-1 without rows)
func pad_frame_of(n: int) -> int:
	if pad_nmi_frames.is_empty():
		return -1
	while pad_seg + 1 < pad_nmi_frames.size() and int(pad_nmi_frames[pad_seg + 1][0]) <= n:
		pad_seg += 1
	var row: Array = pad_nmi_frames[pad_seg]
	if int(row[0]) > n:
		return -1
	return int(row[1]) + n - int(row[0])


## the pad word of the NMI whose logic runs next: the word of its frame (see above). port-101: with a pad source set,
## the word comes from the source instead (it is asked with the NMI's host frame and the host frame of the NMI after
## it, -1 without an nmi_frames column);
## the tape's pad rows are then not read. Without a source this is the tape path, unchanged.
func nmi_input() -> int:
	if pad_cells_on:
		pad_cells_at_boundary()
	pad_n += 1
	pad_frame = pad_frame_of(pad_n)
	if host.has_meta("name_screen") or host.has_meta("name_log"):
		name_log_nmi()
	var word := 0
	if pad_source.is_valid():
		word = int(pad_source.call(pad_frame, pad_frame_of(pad_n + 1))) & 0xFFFF
	elif pad_frame < 0:
		if not pad_rows.is_empty():
			pad_unmapped += 1
	else:
		word = int(pad_rows.get(pad_frame, 0))
	pad_last = word
	if word != 0:
		pad_read += 1
		var names := Nmi.button_names(word)
		pad_by_buttons[names] = int(pad_by_buttons.get(names, 0)) + 1
		if pad_first.size() < 64:
			pad_first.append([pad_frame, word, names])
	return word


## after an NMI's logic: the pad cells it left (job pad_cells) and the counter-order diagnostic
func nmi_after(m) -> void:
	var c: int = int(m.rd8(0x0100)) | (int(m.rd8(0x0101)) << 8) | (int(m.rd8(0x0102)) << 16) | (int(m.rd8(0x0103)) << 24)
	if c == pad_n:
		pad_counter_is_n += 1
	elif pad_counter_first_not_n.is_empty():
		pad_counter_first_not_n = [pad_n, c]
	if not pad_cells_on:
		return
	pad_cells.append([pad_frame, c, int(m.rd8(0x0EC8)) | (int(m.rd8(0x0EC9)) << 8),
			int(m.rd8(0x0104)) | (int(m.rd8(0x0105)) << 8), pad_last, pad_n])
	pad_cells_m = m if host.has_meta("name_log") else null


## port-106: in the prologue a text wait clears the latch $0104 in the same frame as the NMI that set it (80:8597
## after a nested pass): the pad cells of an NMI's row are the ones its frame's logic left at the NEXT NMI (the
## boundary the original's row is), read on the memory that NMI ran on when the next one comes
var pad_cells_m = null


func pad_cells_at_boundary() -> void:
	if pad_cells_m == null or pad_cells.is_empty():
		return
	var row: Array = pad_cells[pad_cells.size() - 1]
	row[2] = int(pad_cells_m.rd8(0x0EC8)) | (int(pad_cells_m.rd8(0x0EC9)) << 8)
	row[3] = int(pad_cells_m.rd8(0x0104)) | (int(pad_cells_m.rd8(0x0105)) << 8)
	pad_cells_m = null


## port-099: the name screen's logic cells before every NMI from its preparation on (out.name.nmis rows [n, frame,
## where, counter, cells hex]): the engine's image when its frame's work is done and the NMI comes (NAME_SET as
## combined_capture.py's, in its order)
const NAME_SET := [[0xAC42, 0x220], [0x2210, 5], [0x1A500, 0x100], [0x0379, 1], [0x03DB, 1], [0x085D, 1]]
var name_rows: Array = []


func name_peek(o: int) -> int:
	if host.own.has(o):
		return int(host.own[o]) & 0xFF
	if host.view.has(o):
		return int(host.view[o]) & 0xFF
	return int(mem.get(o, 0)) & 0xFF


func name_log_nmi() -> void:
	var cells := PackedByteArray()
	for r in NAME_SET:
		for i in int(r[1]):
			cells.append(name_peek(int(r[0]) + i))
	var c: int = name_peek(0x0100) | (name_peek(0x0101) << 8) | (name_peek(0x0102) << 16) | (name_peek(0x0103) << 24)
	var tag := str(host.get_meta("name_screen")) if host.has_meta("name_screen") else str(host.get_meta("name_log", ""))
	name_rows.append([pad_n, pad_frame, str(host.get_meta("nmi_where", "")) + "/" + tag, c, cells.hex_encode()])
	# port-104: only the fade-out's first NMI after the confirm is the commit; the fade's later NMIs log as `fade`
	if str(host.get_meta("name_screen", "")) == "commit":   # port-153: the meta is absent once the name screen ends
		host.set_meta("name_screen", "fade")


## port-099: the uploads the name screen's logic makes, for the picture card (out.name.uploads rows [n, frame, kind,
## source, destination, length]): per NMI from the preparation on its transfers decoded from the queues it shipped
## (vram: the 8-byte ring entry at $013F+x: source long, VRAM word address, bytes; cgram: the 7-byte row at
## $1294+x: source long, CGRAM byte address, bytes; edit: one map word, its value as the source; oam: the shadow
## 7E:AC42, 544 bytes), with n = the NMI's number and frame = its host frame; the uploads the screen's preparation
## makes outside an NMI (forced blank) carry the last NMI's n and frame
var name_uploads: Array = []


func name_log_dma(m, dma: Array) -> void:
	if not host.has_meta("name_screen"):
		return
	for d in dma:
		match str(d[0]):
			"vram":
				var e: int = 0x013F + int(d[1])
				name_uploads.append([pad_n, pad_frame, "vram", Nmi.rd16(m, e + 1) | (int(m.rd8(e + 3)) << 16),
						Nmi.rd16(m, e + 4), Nmi.rd16(m, e + 6)])
			"cgram":
				var r: int = 0x1294 + int(d[1])
				name_uploads.append([pad_n, pad_frame, "cgram", Nmi.rd16(m, r) | (int(m.rd8(r + 2)) << 16),
						Nmi.rd16(m, r + 3), Nmi.rd16(m, r + 5)])
			"edit":
				name_uploads.append([pad_n, pad_frame, "edit", int(d[2]), int(d[1]), 2])
			"oam_chr":
				name_uploads.append([pad_n, pad_frame, "oam", 0x7EAC42, 0, 0x220])


func name_log_upload(kind: String, source: int, destination: int, length: int) -> void:
	if not host.has_meta("name_screen"):
		return
	name_uploads.append([pad_n, pad_frame, kind, source, destination, length])


func pad_out() -> Dictionary:
	var o := {"rows": pad_rows.size(), "nmi_frames_rows": pad_nmi_frames.size(), "nmis": pad_n,
			"nmis_read_nonzero": pad_read, "by_buttons": pad_by_buttons, "first": pad_first,
			"nmis_without_frames": pad_unmapped, "counter_equals_n": pad_counter_is_n,
			"counter_first_not_n": pad_counter_first_not_n}
	if pad_source.is_valid():
		o["source"] = "live"
	if pad_unmapped > 0:
		o["error"] = "pad rows given without the tape's nmi_frames column: %d NMIs read 0" % pad_unmapped
	if pad_cells_on:
		o["cells"] = pad_cells
	return o
