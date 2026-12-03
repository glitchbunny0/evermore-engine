## Replay of the object pass 8F:AF5F and its transcribed routines (mission port-037) on the original's recorded calls.
## Usage: -- JOB.json OUT.json. JOB: mode ("units" or "pass"), records (units.jsonl / objpass.jsonl from
## checks/objpass_check.py), rom (the gated ROM path), routines (comma list for units, empty = all), and for the pass
## mode optionally units (a units.jsonl of the same recording) with fed (comma list of routines whose recorded outcome
## is applied at the call; empty = none: every routine the pass reaches must be transcribed).
## Each call runs from its recorded entry registers and read set; the registers handed back (A X Y, carry, S), the
## written WRAM cells (set and values, stack scratch below the entry S excluded), the I/O stores and the named events
## (RNG draw sites, sound senders) are compared. All recorded content stays private.
extends SceneTree
const ObjPass = preload("res://checks/cpu/objpass_cpu.gd")   # port-079: objpass.gd + the harness register file
const REFERENCE_OBJPASS := "res://checks/reference/objpass/objpass.gd"   # loaded only by --registers full
const System = preload("res://engine/objpass/system.gd")

# Readable mode: the exit registers compared per routine are the seam's live outputs declared in the fence's
# README (a routine not listed has none); the exit S (the return-stack contract) is always compared. The full mode
# runs the line-by-line reference (checks/reference/objpass/objpass.gd) and compares every register (diagnostic).
const DECLARED_OUTPUTS := {
	"80870C": ["x"],
	"8FB045": ["a", "x", "y", "c"],
	"8FB28F": ["a", "x", "y"],
	"90DCE3": ["a", "x", "y"],
	"9094B0": ["a", "x", "y"],
	# port-066 (anim.gd seams): 8F:911A hands its carry to objpass.gd (8F:C1FD); 8F:CBB3 has no live output
	"8F911A": ["c"],
	"8FCBB3": [],
}

# port-077: the test-side adapter of the units replay. The routine-table entries (objpass/system.gd TRANSCRIBED)
# that no engine code enters run here on the recorded registers: each entry seam maps the recorded entry registers
# to the readable routine's arguments and its results onto the recorded exit registers (moved unchanged from
# engine/objpass/anim.gd).
class ObjUnitHost extends ObjPass:
	# port-079: the units replay's entry dispatch and the entry seams no engine code enters any more, moved here (one
	# tab deeper). Moved unchanged: from engine/objpass/anim.gd _gb, _g_s0, G_ROUTINES, g_run, _g_rtl,
	# anim_bridge_animation_exit and anim_release_track_registers; from engine/objpass/objpass.gd f_9080D2 and
	# f_8FB045. ADAPTED: objpass.gd ENTRY_NAMES (without 8F:AF5F, 90:94B0, 8F:B28F and 90:DCE3, which the engine
	# calls by value now and no unit entry names) and run_routine (an address it does not know is an error by
	# name; the engine's register dispatch it fell back to is gone).
	var _gb: Dictionary = {}          # seam: entry address -> its entry seam (anim_init_entries)
	var _g_s0 := 0x10000             # seam: the entry S of the running entry seam (its caller's return address sits above it)
	const G_ROUTINES := [0x80AE77, 0x8F9828, 0x8F9855, 0x8F98AF, 0x8F9BC6, 0x8F9BD5, 0x8F9D6E, 0x8FA73B, 0x8FA75B, 0x8FA914, 0x8FA92E, 0x8FA9B6, 0x8FAABC, 0x8FAB1F, 0x8FCBB3, 0x8FD169, 0x8FD645, 0x8FD678, 0x8FD731, 0x8FD7D9, 0x8FD823, 0x8FD932, 0x8FD97B, 0x8FDA51]


	# seam: objpass.gd run_routine (the routine table G_ROUTINES and 8F:911A), objpass/system.gd TRANSCRIBED (the units
	# replay) and pass/vm_adapter.gd (90:8124) run an entry on the original's registers: its entry seam (anim_BRIDGES),
	# whose return lifts the caller's return address; a set-aside entry stops by name.
	func g_run(entry: int) -> void:
		if _gb.is_empty():
			anim_init_entries()
		var outer := _g_s0
		_g_s0 = S
		var seam = _gb.get(entry)
		if seam == null:
			stop("%06X (in the 8F:CBB3 subtree) not transcribed" % entry)
		else:
			seam.call()
		_g_s0 = outer


	# seam: as _g_rts, the 3-byte return.
	func _g_rtl() -> int:
		S = (S + 3) & 0xFFFF
		return 0x1000000


	# seam: the registers 90:8124 leaves (A: 1 after a restart, else the script's high byte and the bank byte; X the
	# set entry; Y the object; 16-bit), then its RTL.
	func anim_bridge_animation_exit(result: Array) -> int:
		var entry: int = result[0]
		A = 1 if result[1] else (rd16(anim_ANIM_SETS + entry) & 0xFF00) | rd8(anim_ANIM_SETS + 2 + entry)
		X = entry
		m8 = false
		return _g_rtl()


	const ENTRY_NAMES := {
		0x8F91E6: "f_8F91E6", 0x8F9441: "f_8F9441",
		0x8F8388: "f_8F8388", 0x8F855D: "f_8F855D", 0x8FDD65: "f_8FDD65",
		0x8FDBDE: "f_8FDBDE", 0x8FDC7A: "f_8FDC7A", 0x8FAC34: "f_8FAC34",
		0x90A655: "f_90A655", 0x90DE81: "f_90DE81", 0x9080D2: "f_9080D2",
		0x8FC185: "f_8FC185", 0x8FB045: "f_8FB045", 0x8FA8E4: "f_8FA8E4",
		0x8FA8EC: "f_8FA8EC", 0x80870C: "f_80870C",
	}

	# seam: legacy system dispatch; the address keys are entries of this fence's declared seam table.
	func run_routine(addr: int) -> void:
		if ENTRY_NAMES.has(addr):
			Callable(self, ENTRY_NAMES[addr]).call()
		elif G_ROUTINES.has(addr) or addr == 0x8F911A:
			g_run(addr)
		else:
			errors.append("objpass system: no routine %06X" % addr)


	# seam: legacy entry; live outputs are declared in README.md.
	func f_9080D2() -> void:
		run_scripts(Y)
		rtl()


	# seam: object creation (VM host 8C:E0DA, the spawner); X live (the new object), A and Y as its last legacy call
	# (90:CD7F) left them; bank $7E for the legacy callees, the caller's bank given back.
	func f_8FB045() -> void:
		var caller_bank := DB
		DB = 0x7E
		X = create_object()
		DB = caller_bank
		rtl()


	const UNIT_BRIDGES := {
		0x80AE77: "anim_bridge_facing_of_delta",
		0x8F911A: "anim_bridge_draw_counter",
		0x8F9828: "anim_bridge_acquire_track",
		0x8F9BC6: "anim_bridge_follow_track_walking",
		0x8F9BD5: "anim_bridge_follow_track",
		0x8F9D6E: "anim_bridge_face_point",
		0x8FA73B: "anim_bridge_aim_at_object",
		0x8FA9B6: "anim_bridge_facing8_of_delta",
		0x8FA914: "anim_bridge_smaller_size",
		0x8FA92E: "anim_bridge_axis_distance",
		0x8FAABC: "anim_bridge_route_cost",
		0x8FAB1F: "anim_bridge_random_facing",
		0x8FCBB3: "anim_bridge_step",
		0x8FD169: "anim_bridge_pursue",
		0x8FD645: "anim_bridge_spot_party",
		0x8FD678: "anim_bridge_member_in_reach",
		0x8FD731: "anim_bridge_choose_target",
		0x8FD7D9: "anim_bridge_target_in_reach",
		0x8FD823: "anim_bridge_pick_party_target",
		0x8FD932: "anim_bridge_track_or_wait",
		0x8FD97B: "anim_bridge_target_out_of_range",
		0x8FDA51: "anim_bridge_keep_home_range",
		0x8FA75B: "anim_bridge_aim_at_probe",
		0x8F9855: "anim_bridge_acquire_near_track",
		0x8F98AF: "anim_bridge_release_slot_track",
	}

	# ADAPTED (port-079): the set-aside entries' stops (engine anim.gd anim_init_entries, its engine bridge table gone)
	# and the unit bridges.
	func anim_init_entries() -> void:
		for entry in anim_SET_ASIDE:
			_gb[entry] = anim_set_aside_stop.bind(entry)
		for entry in UNIT_BRIDGES:
			_gb[entry] = Callable(self, UNIT_BRIDGES[entry])

	# objpass.gd's ENTRY_NAMES entries only the units replay enters (the frozen run_routine calls them by name):
	# moved unchanged from engine/objpass/objpass.gd (port-077).
	# seam: record entries have no live outputs outside this fence.
	# seam: legacy entry; live outputs are declared in README.md.
	func f_8F91E6() -> void:
		leader_record()
		rtl()

	# seam: legacy entry; live outputs are declared in README.md.
	func f_8F9441() -> void:
		second_record()
		rtl()

	# seam: legacy entry; live outputs are declared in README.md.
	func f_8F8388() -> void:
		leader_stats()
		rtl()

	# seam: legacy entry; live outputs are declared in README.md.
	func f_8F855D() -> void:
		second_stats()
		rtl()

	# seam: activity entries; no live outputs.
	# seam: legacy entry; live outputs are declared in README.md.
	func f_8FDD65() -> void:
		spawn_tick()
		rtl()

	# seam: legacy entry; live outputs are declared in README.md.
	func f_8FDBDE() -> void:
		activity_sweep(C)
		rts()

	# seam: legacy entry; live outputs are declared in README.md.
	func f_8FDC7A() -> void:
		ambient_point(C)
		rtl()

	# seam: legacy entry; live outputs are declared in README.md.
	func f_8FAC34() -> void:
		rts()

	# seam: legacy entry; live outputs are declared in README.md.
	func f_90A655() -> void:
		if get16(0x0FCC) != 0:
			stop("90:A658 $0FCC nonzero arm not transcribed")
		rtl()

	# seam: legacy entry; live outputs are declared in README.md.
	func f_90DE81() -> void:
		effect_scan()
		rtl()

	# seam: legacy entry; live outputs are declared in README.md.
	func f_8FC185() -> void:
		C = state_hook(get16(SLOT), C)
		rtl()

	# the walk class of the probe point (8F:A8E4) as a routine-table entry; no live output.
	func f_8FA8E4() -> void:
		obj_classify_probe_point()
		rtl()

	# seam: legacy entry; live outputs are declared in README.md.
	func f_80870C() -> void:
		var digits := decimal_digits(A)
		A = digits[0]
		X = digits[1]
		x8 = false
		rtl()

	# the walk class of the tile word in A into dp $44 (8F:AA42's callee); no live output (8F:AA4A pulls A, the carry
	# comes from 8F:9866).
	func f_8FA8EC() -> void:
		put16(WALK_CLASS, walk_class_for_tile(A))
		rtl()

	# seam: the standing set of the current object (8F:D645's exit when nothing is spotted); exit registers as
	# 90:8124 leaves them.
	func anim_bridge_stand_animation() -> int:
		var result := anim_set_type_animation(anim_TYPE_STAND)
		Y = anim_word(anim_CUR_SLOT)
		return anim_bridge_animation_exit(result)

	# seam: 8F:9828 / 8F:9855 (JSL targets): X = the track, A = the track when one is held, N its top bit.
	func anim_bridge_acquire_track() -> int:
		return anim_bridge_track_exit(anim_acquire_track())

	func anim_bridge_acquire_near_track() -> int:
		return anim_bridge_track_exit(anim_acquire_near_track())

	# seam: the exit of 8F:9828 / 8F:9855: X = the track, N its top bit, A = the track when one is held; RTL.
	func anim_bridge_track_exit(track: int) -> int:
		X = track
		N = anim_negative(track)
		if not N:
			A = track
		return _g_rtl()

	# seam: 8F:98AF (JSL target; vm_adapter.gd reads X and Y): Y = the object, X = the track it held.
	func anim_bridge_release_slot_track() -> int:
		anim_release_track_registers()
		return _g_rtl()

	# seam: 8F:98AF on the registers (moved from anim.gd, port-079): Y = the object in; X = the track it held,
	# A = $FFFF after a release.
	func anim_release_track_registers() -> void:
		var track := anim_release_slot_track(Y)
		if not anim_negative(track):
			A = NO_VALUE
		X = track

	# seam: 8F:A73B / 8F:A75B (JSL targets): X = the track, A = its flags word after the goal test; Y kept.
	func anim_bridge_aim_at_object() -> int:
		return anim_bridge_goal_exit(anim_aim_track_at_object(Y))

	func anim_bridge_aim_at_probe() -> int:
		return anim_bridge_goal_exit(anim_aim_track_at_probe())

	# seam: the exit of 8F:A73B / 8F:A75B: X = the track, A = its flags word; RTL.
	func anim_bridge_goal_exit(track: int) -> int:
		X = track
		A = anim_word(TRACK_BASE + TRACK_FLAGS + track)
		return _g_rtl()

	# seam: 8F:9D6E (JSR target): A = the point's y, X = its x, Y = the object; A = the distance and C the condition
	# bit after (8F:DBAB hands C to the RNG step).
	func anim_bridge_face_point() -> int:
		var result := anim_face_point(Y, X, A)
		A = result[0]
		C = result[1]
		return _g_rts(0x8F)

	# seam: 8F:AABC (JSL target): A = the budget in; A = the value and C = within after (16-bit).
	func anim_bridge_route_cost() -> int:
		var result := anim_route_cost(A)
		A = result[0]
		C = result[1]
		m8 = false
		return _g_rtl()

	# seam: 8F:A9B6 (JSL target): A = the facing.
	func anim_bridge_facing8_of_delta() -> int:
		var result := anim_facing8_of_delta(C)
		A = result[0]
		C = result[1]
		return _g_rtl()

	# seam: 8F:9BC6 / 8F:9BD5 (JSL targets): no input; Y = the object after (16-bit).
	func anim_bridge_follow_track_walking() -> int:
		anim_follow_track(true)
		return anim_bridge_follow_exit()

	func anim_bridge_follow_track() -> int:
		anim_follow_track(false)
		return anim_bridge_follow_exit()

	# seam: the exit of 8F:9BC6 / 8F:9BD5: Y = the object (dp $4C), 16-bit; RTL.
	func anim_bridge_follow_exit() -> int:
		Y = anim_word(anim_CUR_SLOT)
		m8 = false
		return _g_rtl()

	# seam: 8F:911A entered through the block dispatcher (objpass.gd run_routine): X = the party record; C out.
	func anim_bridge_draw_counter() -> int:
		C = anim_draw_counter(X)
		return _g_rtl()

	# seam: 8F:D645 (JSR target): Y = the object. Spotted: X = the member (the caller makes it the target), RTS.
	# Not: the caller's return address is dropped and the standing animation ends the step (its RTL).
	func anim_bridge_spot_party() -> int:
		var member := anim_spot_party_member(Y)
		if member != 0:
			X = member
			return _g_rts(0x8F)
		S = (S + 2) & 0xFFFF
		return anim_bridge_stand_animation()

	# seam: 8F:D731 (JSR target): A = the aggression level, Y = the object; A = X = the target, Z its absence.
	func anim_bridge_choose_target() -> int:
		X = anim_choose_target(Y, A)
		A = X
		Z = X == 0
		return _g_rts(0x8F)

	# seam: 8F:D823 (JSR target): Y = the object; A = X = the target, Z its absence.
	func anim_bridge_pick_party_target() -> int:
		X = anim_pick_party_target(Y)
		A = X
		Z = X == 0
		return _g_rts(0x8F)

	# seam: 8F:D932 (JSR target): Y = the object. Going on: RTS with the carry set (the caller's RNG step rotates it
	# in). Ended: the caller's return address dropped, then the RTL.
	func anim_bridge_track_or_wait() -> int:
		if anim_track_or_wait(Y):
			C = true
			return _g_rts(0x8F)
		S = (S + 2) & 0xFFFF
		return _g_rtl()

	# seam: 8F:D97B (JSR target): Y = the object; C = out of range.
	func anim_bridge_target_out_of_range() -> int:
		C = anim_target_out_of_range(Y)
		return _g_rts(0x8F)

	# seam: 8F:DA51 (JSR target): Y = the object. Going on: RTS. Ended: the caller's return dropped, then the RTL.
	func anim_bridge_keep_home_range() -> int:
		if anim_keep_home_range(Y):
			return _g_rts(0x8F)
		S = (S + 2) & 0xFFFF
		return _g_rtl()

	# seam: 8F:D169 / 8F:D1A0 (JSR targets): Y = the object. Going on: RTS; ended: the caller's return dropped, RTL.
	func anim_bridge_pursue() -> int:
		return anim_bridge_go_on_or_end(anim_pursue(Y))

	# seam: going on: RTS to the caller; ended: the caller's return address dropped (its PLA), then the RTL.
	func anim_bridge_go_on_or_end(go_on: bool) -> int:
		if go_on:
			return _g_rts(0x8F)
		S = (S + 2) & 0xFFFF
		return _g_rtl()

	# seam: 8F:CBB3 entered through the block dispatcher (objpass.gd run_routine): as f_8FCBB3. ADAPTED (port-079):
	# the type handlers are plain calls now and never lift S themselves, so the step always returns through _g_rtl.
	func anim_bridge_step() -> int:
		anim_step(Y)
		return _g_rtl()

	# seam: 8F:A914 / 8F:A92E (JSR targets, 8-bit A; the routine table's entries): the byte in A's low half, Z its
	# absence (the high half kept), then the RTS.
	func anim_bridge_smaller_size() -> int:
		return anim_bridge_byte_exit(anim_smaller_size())

	# seam: 8F:A92E (JSR target): as 8F:A914.
	func anim_bridge_axis_distance() -> int:
		return anim_bridge_byte_exit(anim_axis_distance())

	# seam: the exit of the 8-bit distance helpers: A low byte = the value, Z = the value is zero; RTS.
	func anim_bridge_byte_exit(value: int) -> int:
		A = (A & 0xFF00) | value
		Z = value == 0
		return _g_rts(0x8F)

	# seam: 8F:D678 (JSR target): X = the member, Y = the object. In reach: its own return address dropped (PLA), so the
	# RTS leaves its caller too; else RTS.
	func anim_bridge_member_in_reach() -> int:
		if anim_member_in_reach(Y, X):
			S = (S + 2) & 0xFFFF
		return _g_rts(0x8F)

	# seam: 8F:D7D9 (JSR target): X = the target, Y = the measuring object; C = out of reach, A = the last distance.
	func anim_bridge_target_in_reach() -> int:
		C = not anim_target_in_reach(Y, X)
		A = anim_last_distance
		return _g_rts(0x8F)

	# seam: 8F:AB1F (JSL target; the routine table's entry): Y = the object, C = the bit the RNG step rotates in;
	# A = the facing, then the RTL.
	func anim_bridge_random_facing() -> int:
		A = anim_random_facing_toward_probe(Y, C)
		return _g_rtl()

	# seam: 80:AE77 (JSL target): A = the facing.
	func anim_bridge_facing_of_delta() -> int:
		A = anim_facing_of_delta()
		return _g_rtl()

	# seam: RTS / RTL of an entry seam: the return out of the running call (its caller pushed the return address before
	# the entry) only moves S, the caller continues on its own; 0x1000000 is the returned mark the seams hand back.
	func _g_rts(_bank: int) -> int:
		S = (S + 2) & 0xFFFF
		return 0x1000000


# The reference is byte-identical to the pin. The captures run the RNG step over as a named event (its state cells
# are not in the read set), so both modes hand back the recorded draw (registers and the state it leaves). Built at
# run time and only for --registers full (a diagnostic): the reference is a block-form transcription that needs the
# register file, which the readable engine no longer has; when it does not load, the full mode refuses by name.
const RECORDED_REFERENCE_BODY := """
func rng_step(site: int) -> void:
	events.append(["rng_step", "%06X" % site])
	if draw_i >= draws.size():
		errors.append("RNG event at %06X without a recorded return" % site)
		return
	var d: Array = draws[draw_i]
	draw_i += 1
	A = int(d[0]) & 0xFFFF
	var p := int(d[1])
	C = (p & 1) != 0
	Z = (p & 2) != 0
	V = (p & 0x40) != 0
	N = (p & 0x80) != 0
	X = int(d[2]) & (0xFF if x8 else 0xFFFF)
	Y = int(d[3]) & (0xFF if x8 else 0xFFFF)
	rng_drawn = true
	rng_w0 = A
	rng_state = d[5]
"""

func recorded_reference():
	var s := GDScript.new()
	s.source_code = 'extends "%s"\n' % REFERENCE_OBJPASS + RECORDED_REFERENCE_BODY
	if s.reload() != OK:
		return null
	return s.new()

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
	if str(job.get("mode", "")) == "party_fall":
		return party_fall_selftests(job, out_path)
	if str(job.get("mode", "")) == "wake_calls":
		return wake_calls(job, out_path)
	if str(job.get("mode", "")) == "handler_calls":
		return handler_calls(job, out_path)
	if str(job.get("mode", "")) == "part_list_calls":
		return part_list_calls(job, out_path)
	if str(job.get("mode", "")) == "part_list_frame_calls":
		return part_list_frame_calls(job, out_path)
	var out := {"calls": 0, "equal": 0, "first_diffs": [], "errors": [], "by_routine": {}, "unrecorded_reads": 0,
			"kinds": {}, "absent": {}, "fed_used": {}, "absent_calls": 0, "undeclared_exit_diffs": {},
			"handlers": {}}
	var registers := str(job.get("registers", "declared"))
	var e = recorded_reference() if registers == "full" else ObjUnitHost.new()
	if e == null:
		out.errors.append("the reference engine (%s) does not load over this engine: the full-register mode is unavailable" % REFERENCE_OBJPASS)
		var fr := FileAccess.open(out_path, FileAccess.WRITE)
		fr.store_string(JSON.stringify(out) + "\n")
		fr.close()
		return 1
	e.sound_replay = true                   # the capture runs the sound senders over as named events
	if registers != "full":
		e.replay_named = true
	e.rom = FileAccess.get_file_as_bytes(str(job.rom))
	if e.rom.size() < 0x300000:
		out.errors.append("rom image not readable")
	var mode := str(job.get("mode", "units"))
	var only := str(job.get("routines", ""))
	var fed_set := str(job.get("fed", ""))
	var units_by_pass := {}
	if mode == "pass" and str(job.get("units", "")) != "":
		for u in read_lines(str(job.units)):
			var p := int(u.p)
			if not units_by_pass.has(p):
				units_by_pass[p] = []
			units_by_pass[p].append(u)
	for rec in read_lines(str(job.records)):
		var r := "8FAF5F" if mode == "pass" else str(rec.r)
		if only != "" and not only.contains(r):
			continue
		e.fed = {}
		e.fed_used = {}
		e.absent_hit = {}
		var feed_err := []
		if mode == "pass" and fed_set != "":
			var queue: Array = []
			if units_by_pass.is_empty():
				for u in rec.get("fed", []):            # recorded by the pass capture itself (same recording)
					if fed_set.contains(str(u.r)):
						queue.append(u)
			for u in units_by_pass.get(int(rec.i), []):
				if fed_set.contains(str(u.r)) and str(u.ret).substr(0, 2) == "8F":
					queue.append(u)
			var qi := [0]
			for a in fed_set.split(","):
				if a == "":
					continue
				e.fed[a.hex_to_int()] = func(site): feed(e, queue, qi, site, feed_err)
		if "anim_handler_runs" in e:
			e.anim_handler_runs = {}             # port-070: the type handlers (8F:CB75 values) this call dispatched
		var diffs := run_call(e, rec, r, out, registers)
		if "anim_handler_runs" in e:
			for h in e.anim_handler_runs:
				var hk := "8F%04X" % int(h)
				if not out.handlers.has(hk):
					out.handlers[hk] = [0, 0, 0]
				out.handlers[hk][0] += 1
				out.handlers[hk][1] += int(e.anim_handler_runs[h])
				out.handlers[hk][2] += 1 if diffs.is_empty() else 0
		diffs.append_array(feed_err)
		out.calls += 1
		if not out.by_routine.has(r):
			out.by_routine[r] = [0, 0]
		out.by_routine[r][0] += 1
		out.unrecorded_reads += e.unrecorded.size()
		for a in e.absent_hit:
			var k := "%06X" % int(a)
			out.absent[k] = int(out.absent.get(k, 0)) + int(e.absent_hit[a])
		if not e.absent_hit.is_empty():
			out.absent_calls += 1
		for a in e.fed_used:
			var k := "%06X" % int(a)
			out.fed_used[k] = int(out.fed_used.get(k, 0)) + int(e.fed_used[a])
		if diffs.is_empty():
			out.equal += 1
			out.by_routine[r][1] += 1
		else:
			for d in diffs:
				var kind: String = r + " " + str(d).split(" ")[0]
				out.kinds[kind] = int(out.kinds.get(kind, 0)) + 1
			if out.first_diffs.size() < 40:
				out.first_diffs.append({"r": r, "f": rec.f, "i": rec.i, "slot": read_word(rec, 0x4C), "diffs": diffs})
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	return 0 if out.calls > 0 and out.calls == out.equal and out.errors.is_empty() else 1


## A fed call (composed check, named): the recorded call of the routine at this point of the pass, its entry
## registers checked against the native state, its writes, exit registers, I/O stores and events applied.
func feed(e, queue: Array, qi: Array, site: int, errs: Array) -> void:
	if qi[0] >= queue.size():
		errs.append("fed call at %06X: no recorded call left" % site)
		return
	var u: Dictionary = queue[qi[0]]
	qi[0] += 1
	var rg: Dictionary = u.regs
	if (int(rg.a) & 0xFFFF) != e.A or (int(rg.x) & 0xFFFF) != e.X or (int(rg.y) & 0xFFFF) != e.Y:
		errs.append("fed call %s at %06X: entry A X Y S %04X %04X %04X %04X recorded %04X %04X %04X %04X" % [str(u.r),
				site, e.A, e.X, e.Y, e.S, int(rg.a) & 0xFFFF, int(rg.x) & 0xFFFF, int(rg.y) & 0xFFFF, int(rg.sp) & 0xFFFF])
	for p in u.writes:
		e.own[int(p[0])] = int(p[1])
	for s in u.io:
		e.io.append([int(s[0]), int(s[1]), int(s[2])])
	for ev in u.get("events", []):
		e.draw_i += 1
		if str(ev.name) == "rng_step":
			e.events.append(["rng_step", str(ev.site)])
		else:
			e.events.append([str(ev.name), str(ev.target), str(ev.site), int(ev.a)])
	var ex: Dictionary = u.exit
	e.A = int(ex.a) & 0xFFFF
	e.X = int(ex.x) & 0xFFFF
	e.Y = int(ex.y) & 0xFFFF
	e.DB = int(ex.db) & 0xFF
	var pp := int(ex.p)
	e.C = (pp & 1) != 0
	e.Z = (pp & 2) != 0
	e.V = (pp & 0x40) != 0
	e.N = (pp & 0x80) != 0
	e.m8 = (pp & 0x20) != 0
	e.x8 = (pp & 0x10) != 0


func read_word(rec: Dictionary, off: int) -> int:
	var lo := -1
	var hi := -1
	for p in rec.reads:
		if int(p[0]) == off: lo = int(p[1])
		if int(p[0]) == off + 1: hi = int(p[1])
	return (lo | (hi << 8)) if lo >= 0 and hi >= 0 else -1


func run_call(e, rec: Dictionary, r: String, out: Dictionary, registers: String) -> Array:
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
	System.run(e, r.hex_to_int())
	if r == "8FAF5F":
		e.S = (e.S + 3) & 0xFFFF            # adapter (port-079): the RTL popping the caller's JSL frame; the pass is a plain call
	if not e.errors.is_empty():
		diffs.append("errors %s" % str(e.errors.slice(0, 4)))
	if not e.unrecorded.is_empty():
		var ks: Array = e.unrecorded.keys()
		ks.sort()
		diffs.append("unrecorded read %s" % str(ks.slice(0, 6).map(func(k): return "%05X" % k)))
	var ex: Dictionary = rec.exit
	var live: Array = DECLARED_OUTPUTS.get(r, [])
	for k in ["a", "x", "y"]:
		var nv: int = {"a": e.A, "x": e.X, "y": e.Y}[k]
		var different: bool = nv != (int(ex[k]) & 0xFFFF)
		if different and (registers == "full" or live.has(k)):
			diffs.append("exit %s %04X recorded %04X" % [k.to_upper(), nv, int(ex[k]) & 0xFFFF])
		elif different:
			out.undeclared_exit_diffs[r + "." + k] = int(out.undeclared_exit_diffs.get(r + "." + k, 0)) + 1
	var carry_differs: bool = e.C != ((int(ex.p) & 1) != 0)
	if carry_differs and (registers == "full" or live.has("c")):
		diffs.append("exit carry %d recorded %d" % [1 if e.C else 0, int(ex.p) & 1])
	elif carry_differs:
		out.undeclared_exit_diffs[r + ".c"] = int(out.undeclared_exit_diffs.get(r + ".c", 0)) + 1
	if e.S != (int(ex.sp) & 0xFFFF):
		diffs.append("exit S %04X recorded %04X" % [e.S, int(ex.sp)])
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


## port-157: synthetic checks of the party's branch of 90:84C4 (job mode "party_fall", job.rom the gated image; the
## palette records are read from it at run time): the dog's fall (no scene state, its own palette line back, the
## tail's hit bits dropped), the boy's fall (his slot into 7E:143E), a pending damage word keeping the state, the
## set-aside arms stopping by name, and a pending defeat thread starting in place of the fall. Writes
## {"selftests": [[name, ok], ...]}; returns 0 when every one holds.
func party_fall_selftests(job: Dictionary, out_path: String) -> int:
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var tests := []
	var dog := party_fall_host(rom, 0x4F37)
	dog.put_slot16(0x4F37, 0x0012, 0x0478)
	dog.object_defeated(0x4F37)
	tests.append(["dog_falls_without_scene", dog.errors.is_empty() and dog.get16(0x143E) == 0])
	tests.append(["dog_line_back", dog.get8(0x4F37 + 0x000C) == 0x0E and dog.get8(0x4F37 + 0x0074) == 0x0E
			and dog.get16(0x127A + 0x0E) == dog.get16(0x0A79)])
	tests.append(["dog_tail_drops_hit_bits", dog.slot16(0x4F37, 0x0012) == (0x0478 & 0xFB87)])
	var boy := party_fall_host(rom, 0x4E89)
	boy.object_defeated(0x4E89)
	tests.append(["boy_hands_slot_to_scene", boy.errors.is_empty() and boy.get16(0x143E) == 0x4E89])
	var hurt := party_fall_host(rom, 0x4F37)
	hurt.put_slot16(0x4F37, 0x0012, 0x0478)
	hurt.put_slot16(0x4F37, 0x0076, 0x0003)
	hurt.object_defeated(0x4F37)
	tests.append(["pending_damage_keeps_state", hurt.errors.is_empty() and hurt.slot16(0x4F37, 0x0012) == 0x0478])
	var second := party_fall_host(rom, 0x4E89)
	second.put_slot16(0x4E89, 0x00AC, 0x0001)
	second.object_defeated(0x4E89)
	tests.append(["second_chance_stops_by_name", second.errors.size() == 1 and str(second.errors[0]).begins_with("90:84F0")
			and second.get16(0x143E) == 0])
	var effect := party_fall_host(rom, 0x4E89)
	effect.put_slot16(0x4E89, 0x004C, 0x0002)
	effect.object_defeated(0x4E89)
	tests.append(["status_effect_stops_by_name", effect.errors.size() == 1 and str(effect.errors[0]).begins_with("91:BA61")
			and effect.get16(0x143E) == 0])
	# the boy with a pending defeat thread (+$68 bit 9; the raptor clearing's fall): the thread starts, the bit
	# clears, and 90:84E9 does not run (no scene state, his palette line untouched)
	var pending := party_fall_host(rom, 0x4E89)
	pending.put_slot16(0x4E89, 0x0068, 0x0200)
	pending.put_slot16(0x4E89, 0x0066, 0x8000)
	pending.object_defeated(0x4E89)
	tests.append(["pending_thread_starts", pending.errors.is_empty() and pending.slot16(0x4E89, 0x0068) == 0
			and pending.get16(0x143E) == 0 and pending.get8(0x4E89 + 0x000C) == 0x04])
	var ok := true
	for t in tests:
		ok = ok and bool(t[1])
	var fh := FileAccess.open(out_path, FileAccess.WRITE)
	fh.store_string(JSON.stringify({"selftests": tests}) + "\n")
	fh.close()
	return 0 if ok else 1


## A fresh unit host with one party member at health 0: no defeat thread, no second chance, no status effect, its
## own palette line (+$75: $0C the boy, $0E the dog) and a palette record word for each member.
func party_fall_host(rom: PackedByteArray, slot: int) -> ObjUnitHost:
	var e := ObjUnitHost.new()
	e.rom = rom
	e.reset()
	for field in [0x0046, 0x004C, 0x0052, 0x0058]:
		e.put_slot16(slot, field, 0xFFFF)
	e.put_slot16(slot, 0x002A, 0)
	e.put_slot16(slot, 0x0068, 0)
	e.put_slot16(slot, 0x00AC, 0)
	e.put_slot16(slot, 0x0076, 0)
	e.put8(slot + 0x0075, 0x0C if slot == 0x4E89 else 0x0E)
	e.put8(slot + 0x000C, 0x04)
	e.put8(slot + 0x0074, 0x04)
	e.put16(0x0A2F, 0xAD10)
	e.put16(0x0A79, 0xAE10)
	return e


## port-172: the wake 8F:C446 and the sleep 8F:C4A9 (objpass.gd wake_object / sleep_object, the part-list record
## arms 8F:C458 and 8F:C4B6) on recorded calls of the original (job mode "wake_calls": job.rom the gated image,
## job.calls the call index, job.images the entry and return WRAM images, 2 x 128 KiB per call, in call order).
## Each call runs on a plain objpass host whose memory is the entry image (the wake's object = the entry Y, the
## sleep's = dp $4C); every WRAM cell outside the stack page is compared with the return image. job.plant "clear"
## runs a host whose part-list clear (8F:C4E9) does nothing (a negative control). Writes {calls, equal, kinds,
## first_diffs, errors}; returns 0 when every call is equal and none stopped. job.plant "unlink" runs a host whose
## object store of the record (+$86) is dropped (a negative control). port-175: job.plant "keepword" runs a host
## whose sleep release (8F:C4B6) clears the +$86 link but skips the record's first word (a negative control).
class WakeHost extends "res://engine/objpass/objpass.gd":
	var plant := ""
	func clear_part_list(record: int) -> void:
		if plant != "clear":
			super.clear_part_list(record)
	func release_part_list(slot: int) -> void:
		if plant == "keepword":
			put_slot16(slot, OBJ_PART_LIST, 0)
			return
		super.release_part_list(slot)
	func put_slot16(slot: int, field: int, value: int) -> void:
		if plant == "unlink" and field == OBJ_PART_LIST:
			return
		if plant == "unsigned" and (field == 0x0042 or field == 0x0044):
			value &= 0x00FF
		super.put_slot16(slot, field, value)
	func put16(cell: int, value: int) -> void:
		if plant == "pointer_word" and cell == 0x001B:
			value &= 0x00FF
		super.put16(cell, value)
	func part_axis_step(entry: int, counter: int, position: int, speed: int, target: int) -> void:
		if plant == "y_target" and target == 0x000D:
			target = 0x000C
		super.part_axis_step(entry, counter, position, speed, target)
	func anim_eight_way_facing() -> int:
		if plant == "four_way":
			return anim_facing_of_delta()
		return super.anim_eight_way_facing()
	func anim_set_walk_animation() -> void:
		if plant == "stand":
			anim_set_stand_animation()
			return
		super.anim_set_walk_animation()


func wake_calls(job: Dictionary, out_path: String) -> int:
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var calls = JSON.parse_string(FileAccess.get_file_as_string(str(job.calls)))
	var fh := FileAccess.open(str(job.images), FileAccess.READ)
	var out := {"calls": 0, "equal": 0, "kinds": {}, "first_diffs": [], "errors": []}
	for c in calls:
		var before := fh.get_buffer(0x20000)
		var after := fh.get_buffer(0x20000)
		var e := WakeHost.new()
		e.plant = str(job.get("plant", ""))
		e.rom = rom
		e.reset()
		for o in 0x20000:
			e.mem[o] = before[o]
		var slot := int(c.regs.y) if str(c.kind) == "wake" else (before[0x4C] | before[0x4D] << 8)
		var definition_bit := e.rom8(0x8E0007 + e.slot16(slot, 0x0060)) & 1
		var kind := "%s/%s/bit%d" % [str(c.kind), str(c.exit_pc), definition_bit]
		if str(c.kind) == "wake":
			e.wake_object(slot)
		else:
			kind += "/record" if e.slot16(slot, 0x0086) != 0 else "/none"
			e.sleep_object(slot)
		out.kinds[kind] = int(out.kinds.get(kind, 0)) + 1
		out.calls += 1
		var diffs := []
		for o in 0x20000:
			if o >= 0x1F00 and o <= 0x1FFF:
				continue
			var v: int = e.own[o] if e.own.has(o) else before[o]
			if v != after[o]:
				diffs.append("%05X native %02X recorded %02X" % [o, v, after[o]])
		if diffs.is_empty() and e.errors.is_empty():
			out.equal += 1
		elif out.first_diffs.size() < 8:
			out.first_diffs.append({"index": c.index, "frame": c.frame, "kind": kind, "errors": e.errors,
					"diffs": diffs.slice(0, 6), "ndiffs": diffs.size()})
	var fo := FileAccess.open(out_path, FileAccess.WRITE)
	fo.store_string(JSON.stringify(out) + "\n")
	fo.close()
	return 0 if out.equal == out.calls and out.calls > 0 else 1


## port-172: the type handler 8F:D6BF (anim.gd anim_ambusher, with 80:ADEF anim_eight_way_facing) on recorded
## calls of the original (job mode "handler_calls": job.calls / job.images as for wake_calls, the second image taken
## where the animation step returns to the object pass, 8F:B00E; the handler ends the step). Each call runs the
## dispatch arm on a plain objpass host whose memory is the handler's entry image (the object = the entry Y, the
## script byte = the entry A's low byte); every WRAM cell outside the stack page is compared. job.plant "four_way"
## (the four-way facing 80:AE77 in place of 80:ADEF) and "stand" (the standing set 90:828E in place of 90:824B) are
## negative controls. Kinds: "engaged" when the handler set state 7, else "walk".
func handler_calls(job: Dictionary, out_path: String) -> int:
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var calls = JSON.parse_string(FileAccess.get_file_as_string(str(job.calls)))
	var fh := FileAccess.open(str(job.images), FileAccess.READ)
	var out := {"calls": 0, "equal": 0, "kinds": {}, "first_diffs": [], "errors": []}
	for c in calls:
		var before := fh.get_buffer(0x20000)
		var after := fh.get_buffer(0x20000)
		var e := WakeHost.new()
		e.plant = str(job.get("plant", ""))
		e.rom = rom
		e.reset()
		for o in 0x20000:
			e.mem[o] = before[o]
		var slot := int(c.regs.y)
		e.anim_type_handler(slot, 0xD6BF, int(c.regs.a) & 0xFF)
		var kind := "engaged" if e.own.has(slot + 0x0078) and e.slot16(slot, 0x0078) == 7 else "walk"
		out.kinds[kind] = int(out.kinds.get(kind, 0)) + 1
		out.calls += 1
		var diffs := []
		for o in 0x20000:
			if o >= 0x1F00 and o <= 0x1FFF:
				continue
			var v: int = e.own[o] if e.own.has(o) else before[o]
			if v != after[o]:
				diffs.append("%05X native %02X recorded %02X" % [o, v, after[o]])
		if diffs.is_empty() and e.errors.is_empty():
			out.equal += 1
		elif out.first_diffs.size() < 8:
			out.first_diffs.append({"index": c.index, "frame": c.frame, "kind": kind, "errors": e.errors,
					"diffs": diffs.slice(0, 6), "ndiffs": diffs.size()})
	var fo := FileAccess.open(out_path, FileAccess.WRITE)
	fo.store_string(JSON.stringify(out) + "\n")
	fo.close()
	return 0 if out.equal == out.calls and out.calls > 0 else 1


## port-172: the object-script part-list opcode 90:8872 (objpass.gd handler_part_list, 8F:C997 inline) on recorded
## calls of the original (job mode "part_list_calls": entry = the opcode's handler entry, return image at its RTS
## 90:887F). The object = the entry Y. job.plant "pointer_word" (the pointer's upper word kept as one byte) is the
## negative control.
func part_list_calls(job: Dictionary, out_path: String) -> int:
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var calls = JSON.parse_string(FileAccess.get_file_as_string(str(job.calls)))
	var fh := FileAccess.open(str(job.images), FileAccess.READ)
	var out := {"calls": 0, "equal": 0, "kinds": {}, "first_diffs": [], "errors": []}
	for c in calls:
		var before := fh.get_buffer(0x20000)
		var after := fh.get_buffer(0x20000)
		var e := WakeHost.new()
		e.plant = str(job.get("plant", ""))
		e.rom = rom
		e.reset()
		for o in 0x20000:
			e.mem[o] = before[o]
		var slot := int(c.regs.y)
		e.handler_part_list(slot)
		var kind := "parts_%d" % e.get16(e.slot16(slot, 0x0086) + 2)
		out.kinds[kind] = int(out.kinds.get(kind, 0)) + 1
		out.calls += 1
		var diffs := []
		for o in 0x20000:
			if o >= 0x1F00 and o <= 0x1FFF:
				continue
			var v: int = e.own[o] if e.own.has(o) else before[o]
			if v != after[o]:
				diffs.append("%05X native %02X recorded %02X" % [o, v, after[o]])
		if diffs.is_empty() and e.errors.is_empty():
			out.equal += 1
		elif out.first_diffs.size() < 8:
			out.first_diffs.append({"index": c.index, "frame": c.frame, "kind": kind, "errors": e.errors,
					"diffs": diffs.slice(0, 6), "ndiffs": diffs.size()})
	var fo := FileAccess.open(out_path, FileAccess.WRITE)
	fo.store_string(JSON.stringify(out) + "\n")
	fo.close()
	return 0 if out.equal == out.calls and out.calls > 0 else 1


## port-172: the object-script part-list frame opcode 90:8880 (objpass.gd handler_part_list_frame with 8F:C89A
## part_list_step) on recorded calls of the original (job mode "part_list_frame_calls": entry image at 90:8880,
## return image at its RTS 90:88B2). The object = the entry Y. Every WRAM cell outside the stack page compared.
## Kinds: "moving" when an entry counter of the record was 3 or more at entry (the multiplier arm), else "landed";
## "/negative" when the first entry's x or y position byte has bit 7 set at the return (the sign extension matters).
## job.plant "unsigned" (+$42/+$44 take the position byte without its sign) and "y_target" (the y axis eases toward
## the x target) are negative controls.
func part_list_frame_calls(job: Dictionary, out_path: String) -> int:
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var calls = JSON.parse_string(FileAccess.get_file_as_string(str(job.calls)))
	var fh := FileAccess.open(str(job.images), FileAccess.READ)
	var out := {"calls": 0, "equal": 0, "kinds": {}, "first_diffs": [], "errors": []}
	for c in calls:
		var before := fh.get_buffer(0x20000)
		var after := fh.get_buffer(0x20000)
		var e := WakeHost.new()
		e.plant = str(job.get("plant", ""))
		e.rom = rom
		e.reset()
		for o in 0x20000:
			e.mem[o] = before[o]
		var slot := int(c.regs.y)
		var record := e.slot16(slot, 0x0086)
		var moving := false
		for part in e.get16(record + 2) & 0x00FF:
			var entry: int = record + 4 + 14 * part
			if before[entry + 4] >= 3 or before[entry + 5] >= 3:
				moving = true
		var kind := "moving" if moving else "landed"
		if (after[record + 0x0B] | after[record + 0x0D]) & 0x80:
			kind += "/negative"
		e.handler_part_list_frame(slot)
		out.kinds[kind] = int(out.kinds.get(kind, 0)) + 1
		out.calls += 1
		var diffs := []
		for o in 0x20000:
			if o >= 0x1F00 and o <= 0x1FFF:
				continue
			var v: int = e.own[o] if e.own.has(o) else before[o]
			if v != after[o]:
				diffs.append("%05X native %02X recorded %02X" % [o, v, after[o]])
		if diffs.is_empty() and e.errors.is_empty():
			out.equal += 1
		elif out.first_diffs.size() < 8:
			out.first_diffs.append({"index": c.index, "frame": c.frame, "kind": kind, "errors": e.errors,
					"diffs": diffs.slice(0, 6), "ndiffs": diffs.size()})
	var fo := FileAccess.open(out_path, FileAccess.WRITE)
	fo.store_string(JSON.stringify(out) + "\n")
	fo.close()
	return 0 if out.equal == out.calls and out.calls > 0 else 1
