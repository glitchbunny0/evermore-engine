## test_native_flight.gd — the port-136 native-policy decisions' unit surface (engine/chain/clock.gd),
## headless: every decision answers only under the native clock and with the recorded constants the code
## names (3: the flight setup's 145-frame span / 120 NMIs / the waiting poll; 4: the tail on native frame
## waits; 5: the jungle resume), the tape and hybrid clocks are never asked (their asks stay -1 / false, the
## port-123 decisions unchanged), and the no-recording guard (port-123) still refuses a recorded timing
## input on a native job and accepts a clean one.
## Usage: godot --headless --path native --script res://engine/chain/test_native_flight.gd -- OUT.json
extends SceneTree

const Clock = preload("res://engine/chain/clock.gd")


func _check(out: Dictionary, name: String, got, want) -> void:
	if str(got) != str(want):
		out.bad.append("%s: got %s want %s" % [name, str(got), str(want)])
	out.checks += 1


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		quit(2)
		return
	var out := {"checks": 0, "bad": []}

	# the three clocks from their jobs (clock.gd make): a clean native job, and a tape/hybrid shape each
	var native = Clock.make({"clock": {"kind": "native"}}, null)
	var tape = Clock.make({"clock": {"kind": "tape"}, "timing": "user://absent-timing.json"}, null)
	var hybrid = Clock.make({"clock": {"kind": "hybrid", "policy": {"schema": Clock.POLICY_SCHEMA}}}, null)

	# decision 3: the flight setup — the recorded constants, and only the native clock's ask
	_check(out, "native.setup_frames", native.native_flight_setup_frames(), 145)
	_check(out, "native.setup_nmis", native.native_flight_setup_nmis(), 120)
	_check(out, "native.poll_waits", native.native_flight_poll_waits(), true)
	_check(out, "tape.setup_frames", tape.native_flight_setup_frames(), -1)
	_check(out, "tape.setup_nmis", tape.native_flight_setup_nmis(), -1)
	_check(out, "tape.poll_waits", tape.native_flight_poll_waits(), false)
	_check(out, "hybrid.setup_frames", hybrid.native_flight_setup_frames(), -1)
	_check(out, "hybrid.setup_nmis", hybrid.native_flight_setup_nmis(), -1)
	_check(out, "hybrid.poll_waits", hybrid.native_flight_poll_waits(), false)

	# decision 4: op 99's tail on native frame waits; decision 5: the jungle resume — native only
	_check(out, "native.tail", native.native_flight_tail(), true)
	_check(out, "native.jungle", native.native_jungle_resume(), true)
	_check(out, "tape.tail", tape.native_flight_tail(), false)
	_check(out, "tape.jungle", tape.native_jungle_resume(), false)
	_check(out, "hybrid.tail", hybrid.native_flight_tail(), false)
	_check(out, "hybrid.jungle", hybrid.native_jungle_resume(), false)

	# port-123's decisions 1/2 stay: the native round when none is left, never when one is; the poll NMI native
	_check(out, "native.nested_round_left", native.native_nested_round(3), -1)
	_check(out, "native.nested_round_none", native.native_nested_round(0), Clock.POLL_ROUND)
	_check(out, "native.nested_poll_nmi", native.native_nested_poll_nmi(), true)
	_check(out, "tape.nested_poll_nmi", tape.native_nested_poll_nmi(), false)

	# the native clock asks for no pass NMI list and no NMI-less frames (its own NMIs are the rule's)
	_check(out, "native.pass_nmi", native.pass_nmi(0), [])
	_check(out, "native.nmiless", native.pass_nmiless(0), 0)

	# the no-recording guard (port-123, unchanged): a native job carrying recorded timing inputs is refused
	# by name before the first picture; a clean job passes
	var guard = Clock.make({"clock": {"kind": "native"}, "timing": "user://absent-timing.json"}, null)
	_check(out, "guard.refuses", guard.error != "" and guard.error.find("refuses the recorded timing input") >= 0, true)
	_check(out, "clean.accepts", native.error, "")

	# an unknown clock kind is still an error
	var odd = Clock.make({"clock": {"kind": "sidereal"}}, null)
	_check(out, "unknown_kind", odd.error != "", true)
	text_split_tests(out)
	tail_counter_tests(out)
	intro_poll_tests(out)

	out.verdict = "PASS" if out.bad.is_empty() else "FAIL"
	var f := FileAccess.open(args[0], FileAccess.WRITE)
	if f == null:
		quit(4)
		return
	f.store_string(JSON.stringify(out, "	", true))
	f.close()
	print("test_native_flight checks=%d bad=%d verdict=%s" % [out.checks, out.bad.size(), out.verdict])
	quit(0 if out.bad.is_empty() else 1)


## Synthetic text-step positions: no recording, font or game content is embedded here.
class TextSplitRunner extends "res://engine/chain/runner.gd":
	var fires: Array = []
	func _init() -> void:
		pass
	func next_nmi_frame() -> int:
		return 18
	func run_fire(_h, _sc, why: String) -> void:
		fires.append([why, split_n.duplicate(), run_q.pop_front()])
		split_n = [0, 0, 0]


func split_fixture() -> TextSplitRunner:
	var r := TextSplitRunner.new()
	r.free_run = true
	r.run_on = true
	r.run_cnt = [1, 0, 0, 0]
	r.run_q = [[1, 0, 0, 0, 0]]
	r.split_rec = {17: [1, 2, 1, 0]}
	r.split_n = [2, 1, 0]
	return r


func text_split_tests(out: Dictionary) -> void:
	var r := split_fixture()
	r.nest_polls = [2, 2]
	r.interrupt_point(null, "split_store", 0)
	_check(out, "text_split.nested_exact", r.fires.size(), 1)
	_check(out, "text_split.cut_before_store", r.fires[0][1] if not r.fires.is_empty() else [], [2, 1, 0])
	_check(out, "text_split.count_after_nmi", r.split_n, [1, 0, 0])
	_check(out, "text_split.consumed_only_queued", r.run_q.is_empty() and r.split_done.has(17), true)
	r.free()

	r = split_fixture()
	r.split_n = [0, 0, 0]
	r.run_step(null, 0, null)
	_check(out, "text_split.producer_waits_for_concrete_cut", r.fires.is_empty() and r.run_q.size() == 1, true)
	r.interrupt_point(null, "split_store", 0)
	_check(out, "text_split.early_step_keeps_queue", r.fires.is_empty(), true)
	r.split_n = [2, 0, 0]
	r.interrupt_point(null, "split_store", 0)
	_check(out, "text_split.bound_fires_before_passing_count", r.fires.size(), 1)
	r.free()

	r = split_fixture()
	r.run_cnt = [0, 0, 0, 0]
	r.interrupt_point(null, "split_store", 0)
	_check(out, "text_split.macro_position_not_reached", r.fires.is_empty(), true)
	r.free()

	r = split_fixture()
	r.clk_rule = true
	_check(out, "text_split.native_clock_ignores_record", r.pass_text_split_pending(), false)
	r.clk_rule = false
	r.free_run = false
	_check(out, "text_split.composed_units_unchanged", r.pass_text_split_pending(), false)
	r.free_run = true
	r.split_rec[17][0] = 5
	_check(out, "text_split.other_work_keeps_existing_points", r.pass_text_split_pending(), false)
	r.split_rec[17][0] = 1
	r.run_q[0][4] = 1
	_check(out, "text_split.wait_keeps_its_nmi", r.pass_text_split_pending(), false)
	r.run_q = []
	_check(out, "text_split.never_creates_an_nmi", r.pass_text_split_pending(), false)
	r.free()


func tail_counter_tests(out: Dictionary) -> void:
	for state in ["polls", "last_rows", "closed"]:
		var r := TextSplitRunner.new()
		var h = load("res://engine/pass/pass_host.gd").new()
		r.host = h
		r.free_run = true
		r.call_i = 0
		r.nmi_now = [[0, "run", [100, 100, 100, 100, 0]]]
		r.tail_pass_on = true
		r.tail_cnt = [2, 3, 4, 5]
		r.tail_polls = [1] if state == "polls" else []
		r.tail_rows = [[6, 7, 8, 9, 1]] if state == "last_rows" else []
		r.call_begin_free(h, 0, 0x8CD3E2)
		_check(out, "tail_counter." + state, r.run_cnt, [0, 0, 0, 0] if state == "closed" else [2, 3, 4, 5])
		_check(out, "tail_rows." + state, r.run_q.size(), 2 if state == "last_rows" else 1)
		r.free()


func intro_poll_tests(out: Dictionary) -> void:
	for depth in [0, 1]:
		var r := TextSplitRunner.new()
		r.free_run = true
		r.run_on = true
		r.run_name = "8CD3E2"
		r.run_cnt = [0, 0, 0, 0]
		r.run_q = [[0, 0, 0, 1, 0]]
		r.nest_polls = [3]
		r.nest_depth = depth
		r.intro_left = 1
		r.intro_steps0 = load("res://engine/objpass/rng_step.gd").steps
		r.run_step(null, 3, null)
		_check(out, "intro_poll.producer_depth_%d" % depth, r.fires.size(), 1 if depth == 0 else 0)
		if depth == 1:
			r.nest_poll_i = 1
			var h = load("res://engine/pass/pass_host.gd").new()
			r.nest_poll_nmi(h)
			_check(out, "intro_poll.fires_at_poll", r.fires.size(), 1)
			_check(out, "intro_poll.owner", r.fires[0][0] if not r.fires.is_empty() else "", "nested_poll")
			r.run_step(null, 3, null)
			_check(out, "intro_poll.no_second_nmi", r.fires.size(), 1)
		r.free()
