## feeder.gd — the live chip consumer. The original scheduled measure mode
## is described below; the explicit own mode at the end uses engine-declared
## protocol waits and its own clock, without a capture or schedule.
##
## While the port runs, the engine's sound module (engine/objpass/sound.gd `_port`) hands every byte it stores to an
## APU port ($2140..$2143) to `deliver(port, value)`, in order; the runner (engine/chain/runner.gd) calls `start()` in
## its free run and `finish()` when the run ends. The feeder powers ONE chip (the SoeAudio extension: true IPL bytes,
## zero APU RAM, the DSP in bsnes' fast batching mode, the oracle's) and lands the i-th delivered byte at the i-th
## recorded write position of a chip capture (audio/chipref): a write recorded inside SMP instruction N lands at the
## boundary where completed == max(N, 1) - 1 (the port-081 landing law). It reads POSITIONS ONLY: the schedule file
## native/audio/audible.py writes from the capture carries the write positions and the comparison points, never a
## recorded value or port. At every comparison point (frame, completed) it writes one `CRPT` record (the format of
## audio/chipref/chipref_compare.py) from this same chip instance.
##
## In step with the picture (port-094): the play scene (native/play/play.gd) calls `advance_for_frame(k)` on its own
## thread once game frame k is due for playing, and the chip then advances through the comparison points of frames
## <= k — but never past a write the engine has not yet handed (the landing law: the byte must be in the port when
## the stream crosses its position), so the advance stops before the first such write and waits for its delivery.
## Writes keep advancing the chip exactly as before (deliver -> _points_through/_run_to). The play scene's thread
## and the runner's worker thread share the chip, so ONE lock (`mu`) covers every chip call and every counter both
## sides touch. Each hand writes one step-log row `m <frame> <made> <unhanded>` (made = the samples the tap counts
## at that moment, -1 when the tap is off; unhanded = the boundary of the first recorded write the engine has not
## delivered yet, -1 when none is left) — the log an a3 check reads against the capture's samples.bin.idx.
##
## Every chip call returns in bounded time: the chip runs through `run_bounded` (the stall guard of audio/host): a
## core that spins (a STOP or SLEEP the shifted program reaches) is ended and reported as a stop at the first
## comparison point it could not reach; the chip is not run again, deliveries are still counted.
##
## The wrap-up (the point catch-up of port-093, the tap dump close, the summary line) runs in `finish()` as before
## when nothing follows the run. With the step log on (movie mode) the play scene keeps handing frames for a few
## movie frames after the worker's run ends (the pipe may hold its last records), so `finish()` only marks the run
## ended and the LAST hand performs the wrap-up: every point then lands with its own frame's hand.
##
## Environment (all set by native/audio/audible.py; the port's own run sets none of them and runs with sound off):
##   NATIVE_AUDIO_SCHEDULE  the positions-only schedule (`audible-schedule 1`, `w <frame> <N>`, `p <frame> <completed>`,
##                          `end writes=<w> points=<p>`)
##   NATIVE_AUDIO_IPL       the 64 IPL bytes
##   NATIVE_AUDIO_POINTS    the point records written
##   NATIVE_AUDIO_STEP_LOG  port-094: one row `m <frame> <made> <unhanded>` per handed game frame (the play scene's
##                          hands; movie.py's a3 judge reads it)
##   NATIVE_AUDIO_TEST      the test switch, off when unset: comma-separated `change=<i>` (the i-th engine byte is
##                          delivered with its low bit flipped), `suppress=<i>` (the i-th engine byte is never
##                          delivered), `skip=<f>` (port-094: the frame advance is skipped on game frame f), 
##                          `dsp_fast=0` (the DSP in its one-clock mode), and, in the own mode (port-142),
##                          `starve=<kind>`: ONE named wait kind gets a budget of 1, so a run-out can be produced
##                          on demand — this is the one own-mode seam a person's run (the play scene) may set;
##                          every other own-mode seam stays measure-only (refused in play by name). An unknown
##                          kind is refused by name ("unknown wait kind: starve=<part>").
##   NATIVE_AUDIO_SUMMARY   the summary line written at the end (also printed). The own mode writes it whenever the
##                          run's host ends the scene (port-142): at the frame budget's clean end, at a picture-path
##                          stop, and now also at a window close — the wait statistics (`waits`, per kind `taken`
##                          and `ran_out`) are in the summary on every one of those ends, so a stalled person's
##                          run ended by its window leaves them behind.
## Set by native/play/movie.py (port-090; the play scene drains the tap, native/play/play.gd):
##   NATIVE_AUDIO_TAP       non-empty: the sample tap of audio/host is armed before the chip powers, so every sample
##                          the chip makes is kept, in order, for the play scene (soe_audio_tap_*: module state)
##   NATIVE_AUDIO_TAP_DUMP  the raw dump of the same samples (int16 left, int16 right, little-endian), written by the
##                          tap itself and closed in finish()
##   NATIVE_AUDIO_TAP_INDEX the samples the chip made by each comparison point: one row `s <frame> <samples>` per
##                          point (the format of the chipref capture's samples.bin.idx), written in finish()
extends RefCounted

const Loader = preload("res://audio/loader.gd")

const SAMPLE_LIMIT := 256          # DSP samples one instruction may produce before the guard ends it (ordinary: <= 1)
const SCHEDULE_HEADER := "audible-schedule 1"
const RAM_SIZE := 65536
const IPL_SIZE := 64

static var on := false              # feeding (start() succeeded, finish() not yet run)
static var started := false         # start() ran in this process
static var chip = null
static var write_n := PackedInt64Array()       # recorded write positions N, in order
static var write_frame := PackedInt64Array()   # their recorded frames (named in reports only)
static var point_frame := PackedInt64Array()
static var point_done := PackedInt64Array()
static var next_write := 0          # the recorded write the next delivered byte takes
static var next_point := 0
static var completed := 0           # SMP instructions completed by the chip
static var engine_bytes := 0        # bytes the engine stored to the APU ports while feeding
static var delivered := 0           # bytes handed to the feed (after the test switch)
static var landed := 0              # bytes written into the chip
static var extra := 0               # delivered bytes past the last recorded write
static var points := 0
static var stopped := false
static var stop_frame := -1         # the first comparison point the chip could not reach
static var stop_rc := 0
static var stop_pc := -1
static var change_at := -1
static var suppress_at := -1
static var skip_at := -1            # port-094: the game frame whose advance the test switch skips
static var dsp_fast := 1
static var test_text := "none"
static var out: FileAccess = null
static var digest: HashingContext = null
static var summary_path := ""
static var points_path := ""
static var started_ms := 0
static var tap_on := false           # the sample tap armed (NATIVE_AUDIO_TAP)
static var tap_dump_path := ""
static var tap_index := PackedInt64Array()   # tap samples made by each recorded comparison point
static var mu := Mutex.new()         # port-094: one lock around every chip call (play scene's thread, runner's)
static var step_log: FileAccess = null       # port-094: NATIVE_AUDIO_STEP_LOG, one row per handed game frame
static var feeding_done := false     # port-094: the runner's run ended (no delivery will ever follow)
static var own := false
static var play_clock := false
static var engine_horizon := 0
static var send_bytes_left := 0
static var wrapped := false          # port-094: the wrap-up ran (summary written, files closed)


## Sound off: one line, and the summary when audible.py asked for one.
static func _off(reason: String) -> void:
	on = false
	wait_stats.clear()   # port-142: a refused start leaves no wait counts (waits_text() reads empty)
	starve_kind = ""
	var line := "sound off: " + reason
	print(line)
	if summary_path != "":
		var sf := FileAccess.open(summary_path, FileAccess.WRITE)
		if sf != null:
			sf.store_line("audible-feeder status=off reason=" + reason.replace(" ", "_"))
			sf.close()


static func start() -> void:
	if started:
		return
	started = true
	summary_path = OS.get_environment("NATIVE_AUDIO_SUMMARY")
	var schedule := OS.get_environment("NATIVE_AUDIO_SCHEDULE")
	var mode := OS.get_environment("NATIVE_AUDIO_MODE")
	if mode != "" and mode != "own" and mode != "schedule":
		_off("unknown mode " + mode)
		return
	if Thread.is_main_thread():
		play_clock = Engine.get_main_loop().root.get_node_or_null("Play") != null
	engine_horizon = int(OS.get_environment("POWERON_FRAMES"))
	own = mode == "own"
	if own:
		if schedule != "":
			_off("own mode refuses NATIVE_AUDIO_SCHEDULE")
			return
		_start_own()
		return
	if schedule == "":
		_off("no capture (NATIVE_AUDIO_SCHEDULE unset)")
		return
	var got: Dictionary = Loader.load_chip()
	if got.chip == null:
		_off(str(got.reason))
		return
	var why := _read_schedule(schedule)
	if why != "":
		got.chip.free()
		_off("schedule " + why)
		return
	var ipl := FileAccess.get_file_as_bytes(OS.get_environment("NATIVE_AUDIO_IPL"))
	if ipl.size() != IPL_SIZE:
		got.chip.free()
		_off("ipl: %d bytes, not %d" % [ipl.size(), IPL_SIZE])
		return
	why = _read_test(OS.get_environment("NATIVE_AUDIO_TEST"))
	if why != "":
		got.chip.free()
		_off("test switch " + why)
		return
	points_path = OS.get_environment("NATIVE_AUDIO_POINTS")
	out = FileAccess.open(points_path, FileAccess.WRITE) if points_path != "" else null
	if out == null:
		got.chip.free()
		_off("points file not writable (NATIVE_AUDIO_POINTS)")
		return
	var sl := OS.get_environment("NATIVE_AUDIO_STEP_LOG")
	if sl != "":
		step_log = FileAccess.open(sl, FileAccess.WRITE)
		if step_log == null:
			got.chip.free()
			_off("step log not writable (NATIVE_AUDIO_STEP_LOG)")
			return
	chip = got.chip
	chip.set_dsp_fast(dsp_fast)
	# port-090: the sample tap, armed before power so that it keeps the chip's first sample too
	if OS.get_environment("NATIVE_AUDIO_TAP") != "":
		chip.tap_arm(true)
		tap_dump_path = OS.get_environment("NATIVE_AUDIO_TAP_DUMP")
		if tap_dump_path != "" and chip.tap_dump(tap_dump_path) != 0:
			chip.tap_arm(false)
			chip.free()
			chip = null
			out.close()
			_off("tap dump not writable (NATIVE_AUDIO_TAP_DUMP)")
			return
		tap_on = true
	var ram := PackedByteArray()
	ram.resize(RAM_SIZE)
	chip.power(ipl, ram)
	digest = HashingContext.new()
	digest.start(HashingContext.HASH_MD5)
	started_ms = Time.get_ticks_msec()
	on = true
	print("sound on: chip fed live; schedule writes=%d points=%d dsp_fast=%d test=%s tap=%s" % [write_n.size(),
			point_done.size(), dsp_fast, test_text, "on" if tap_on else "off"])


static func _read_schedule(path: String) -> String:
	if not FileAccess.file_exists(path):
		return "missing: " + path
	var lines := FileAccess.get_file_as_string(path).split("\n", false)
	if lines.is_empty() or lines[0] != SCHEDULE_HEADER:
		return "header"
	var ended := false
	for k in range(1, lines.size()):
		var t := lines[k].split(" ")
		if ended:
			return "rows after the end row"
		match t[0]:
			"w":
				if t.size() != 3:
					return "bad write row %d" % k
				write_frame.append(int(t[1]))
				write_n.append(int(t[2]))
			"p":
				if t.size() != 3:
					return "bad point row %d" % k
				point_frame.append(int(t[1]))
				point_done.append(int(t[2]))
			"end":
				if lines[k] != "end writes=%d points=%d" % [write_n.size(), point_done.size()]:
					return "end row does not match the rows"
				ended = true
			_:
				return "unknown row %d" % k
	if not ended:
		return "has no end row (truncated)"
	if point_done.is_empty():
		return "has no comparison points"
	return ""


static func _read_test(text: String) -> String:
	if text == "":
		return ""
	test_text = text
	for part in text.split(","):
		var kv := part.split("=")
		if kv.size() != 2 or not kv[1].is_valid_int():
			return "unreadable: " + part
		match kv[0]:
			"change":
				change_at = int(kv[1])
			"suppress":
				suppress_at = int(kv[1])
			"skip":
				skip_at = int(kv[1])
			"dsp_fast":
				dsp_fast = int(kv[1])
			_:
				return "unknown: " + part
	return ""


## The engine stored `value` to APU port `port` (0..3): the next byte of the live delivery.
static func deliver(port: int, value: int, kind: String = "plain") -> void:
	if own:
		_deliver_own(port, value, kind)
		return
	if not on:
		return
	var i := engine_bytes
	engine_bytes += 1
	if i == suppress_at:
		return
	if i == change_at:
		value ^= 0x01
	mu.lock()
	delivered += 1
	if next_write >= write_n.size():
		extra += 1
		mu.unlock()
		return
	var boundary: int = max(write_n[next_write], 1) - 1
	next_write += 1
	if stopped:
		mu.unlock()
		return
	_points_through(boundary)
	_run_to(boundary)
	if not stopped:
		chip.port_write(port, value)
		landed += 1
	mu.unlock()


## port-094: game frame `frame` is due for playing (the play scene's thread, once per drawn frame, before it pushes
## the tap into the generator): the chip advances through every comparison point of frames <= `frame`, each point
## still taken at its exact recorded position. The advance never passes a write the engine has not delivered yet
## (the landing law): it stops before the first such boundary and waits for that write's own delivery, which keeps
## advancing the chip as today. Writes the step-log row for this hand.
static func advance_for_frame(frame: int) -> void:
	mu.lock()
	if on and not stopped and frame != skip_at:
		if own:
			_advance_own(frame)
		else:
			_advance_points(frame)
	if step_log != null and chip != null:
		var made := int(chip.tap_total()) if tap_on else -1
		var unhanded: int = max(write_n[next_write], 1) - 1 if next_write < write_n.size() else -1
		step_log.store_line("m %d %d %d" % [frame, made, unhanded])
	# movie mode: the last hand performs the deferred wrap-up — every point taken, the chip stopped, or the run
	# over with a point the advance can never reach (an undelivered write: missing bytes, the run has ended)
	var blocked: bool = next_point < point_done.size() and next_write < write_n.size() \
			and max(write_n[next_write], 1) - 1 < point_done[next_point]
	if feeding_done and not wrapped and step_log != null \
			and (stopped or next_point >= point_done.size() or blocked):
		_wrap_up()
	mu.unlock()


static func _advance_points(frame: int) -> void:
	while next_point < point_done.size() and point_frame[next_point] <= frame:
		if next_write < write_n.size() and max(write_n[next_write], 1) - 1 < point_done[next_point]:
			break   # an undelivered write lands before this point: the chip cannot pass it
		_run_to(point_done[next_point])
		if stopped:
			return
		_record_point(next_point)
		next_point += 1


## Every comparison point at or before the boundary, in order, each taken before the writes that land there.
static func _points_through(boundary: int) -> void:
	while next_point < point_done.size() and point_done[next_point] <= boundary:
		_run_to(point_done[next_point])
		if stopped:
			return
		_record_point(next_point)
		next_point += 1


static func _run_to(boundary: int) -> void:
	if stopped or boundary <= completed:
		return
	var rc: int = chip.run_bounded(boundary - completed, SAMPLE_LIMIT)
	if rc != 0:
		stopped = true
		stop_rc = rc
		stop_pc = chip.stall_pc() if rc == 3 else -1
		# the first comparison point not reached (past the last point: the recorded frame of the write landing)
		stop_frame = point_frame[next_point] if next_point < point_frame.size() else write_frame[next_write - 1]
		print("sound stop: the chip stalled (rc %d, instruction at %04X) before the frame-%d comparison point" % [
				rc, stop_pc, stop_frame])
		return
	completed = boundary


static func _record_point(k: int) -> void:
	var blob: PackedByteArray = chip.point_blob()
	var smp_len: int = chip.point_smp_len()
	var head := PackedByteArray()
	head.resize(24)
	head.encode_u8(0, 0x43)   # "CRPT"
	head.encode_u8(1, 0x52)
	head.encode_u8(2, 0x50)
	head.encode_u8(3, 0x54)
	head.encode_u32(4, point_frame[k])
	head.encode_u64(8, point_done[k])
	head.encode_u32(16, smp_len)
	head.encode_u32(20, blob.size() - smp_len)
	out.store_buffer(head)
	out.store_buffer(blob)
	digest.update(head)
	digest.update(blob)
	points += 1
	if tap_on:
		tap_index.append(int(chip.tap_total()))


## The runner's run ended (its worker thread, right after the last record was pushed): with nothing following the
## run this is also the wrap-up (port-093's behavior, audible.py's runs); with the step log on (movie mode) the
## wrap-up belongs to the play scene (Feeder.host_wrap, at its run_finished — after the pipe's end-of-stream marker
## every delivery has happened, and the scene outlives the worker's shutdown).
static func finish() -> void:
	if not on:
		return
	mu.lock()
	feeding_done = true
	if step_log == null and not wrapped and not (own and play_clock):
		_wrap_up()
	mu.unlock()


## port-094: the play scene calls this when ITS runner finished (every record was consumed, the pipe's end-of-stream
## marker included: no delivery can follow). Performs the wrap-up unless it already ran.
static func host_wrap() -> void:
	if not started or chip == null:
		return
	mu.lock()
	feeding_done = true
	if not wrapped:
		_wrap_up()
	mu.unlock()


## The wrap-up: the final point catch-up (nothing follows the run any more), the files closed, the summary line.
## Always under `mu` (from finish() or from the last hand in movie mode). The chip object stays alive: the play
## scene's tap handle reads the same module state, and the process ends with the movie.
static func _wrap_up() -> void:
	if own:
		_wrap_own()
		return
	wrapped = true
	on = false
	if not stopped:
		_points_through(point_done[point_done.size() - 1])
	out.close()
	# port-090: the tap's dump is complete (the chip runs no more); the FIFO stays for the play scene to drain
	var tap_samples := -1
	if tap_on:
		if tap_dump_path != "":
			chip.tap_dump("")
		tap_samples = int(chip.tap_total())
		var ip := OS.get_environment("NATIVE_AUDIO_TAP_INDEX")
		if ip != "":
			var xf := FileAccess.open(ip, FileAccess.WRITE)
			if xf != null:
				for k in range(tap_index.size()):
					xf.store_string("s %d %d\n" % [point_frame[k], tap_index[k]])
				xf.close()
	if step_log != null:
		step_log.close()
		step_log = null
	var missing := write_n.size() - next_write
	var line := ("audible-feeder status=on engine_bytes=%d delivered=%d landed=%d recorded=%d extra=%d missing=%d "
			+ "points=%d points_expected=%d completed=%d stopped=%s stop_rc=%d stop_pc=%d dsp_fast=%d test=%s "
			+ "guard_max_samples=%d pid=%d wall_ms=%d points_md5=%s tap=%s tap_samples=%d") % [
			engine_bytes, delivered, landed, write_n.size(), extra, missing, points, point_done.size(), completed,
			"none" if not stopped else str(stop_frame), stop_rc, stop_pc, dsp_fast, test_text,
			int(chip.guard_max_samples()), OS.get_process_id(), Time.get_ticks_msec() - started_ms,
			digest.finish().hex_encode(), "on" if tap_on else "off", tap_samples]
	print(line)
	if summary_path != "":
		var sf := FileAccess.open(summary_path, FileAccess.WRITE)
		if sf != null:
			sf.store_line(line)
			sf.close()


## Own clock: no capture, positions, or chip feedback into engine state.
## port-142 (SOUND-WAITS): every own-mode wait that runs out of its budget prints ONE line at the moment it
## runs out (`sound-wait-ran-out kind=... own_frame=... send=... port=... want=... seen=... used=...`: the
## wait kind, the own frame, the send index, the wanted port and value, the four port values seen when the
## wait gave up, the instructions the wait used), so a sound runaway names itself instead of looking like a
## hang (S400's r1). The per-kind `taken`/`ran_out` counts live in wait_stats; `waits_text()` carries them
## into the play scene's summary, and _wrap_own carries them in the feeder's summary — which now also lands
## on an early stop (the play scene's window close, port-142). The starve seam (`starve=<kind>` in
## NATIVE_AUDIO_TEST) gives one named kind a budget of 1 so a run-out can be produced on demand.
const CPF := 880685338668.583
const PRIME_INSTRUCTIONS := 3475
const HANDSHAKE_BUDGET := 1000
const SEND_BUDGET := 200000
const READY_BUDGET := 200000
const FRAME_BUDGET := 200000
const DISPATCH_PC := 0x0BF3
const WAITS := ["ipl_ready", "handshake", "dispatcher", "send_echo", "echo"]   # the own mode's wait kinds,
                                                                              # in every report's order
static var clock_base := 0.0
static var clock_acc := 0.0
static var clock_scale := 1.0
static var jitter_seed := 0
static var own_frame := 0
static var late_frames := 0
static var pending_echo := -1
static var previous_counter := -1
static var send_index := -1
static var drop_send := -1
static var flip_send := -1
static var waits_off := false
static var no_dispatch := false
static var wait_stats: Dictionary = {}
static var starve_kind := ""         # port-142: the starve seam's wait kind (its budget is 1; "" = none)
static var wait_usec := 0
static var wait_instructions := 0
static var frame_instructions := 0
static var landing: FileAccess = null
static var ipl_answer := false        # port-139: the driver was handed to the IPL (a counter wait answered by
                                      # its ready signature, or the engine's own transfer declaration: the
                                      # ipl_ready wait, an upload's data bytes) — the previous send's counter
                                      # echo was answered by the upload's own protocol, so no send_echo wait is
                                      # owed until the next send's bytes land (a fresh command reaches the
                                      # dispatcher; a counter-looking byte meanwhile is the upload's aftermath,
                                      # not the chased echo)
static var absorbed_cycles := 0.0     # port-139: chip time re-based into the play clock (an upload's own work)
static var absorb_count := 0
static var absorb_at := PackedInt32Array()   # port-139: the own-frame of each absorb (the diagnostic that
                                             # reads the original's own stall at the same transfers)


static func _own_test(text: String) -> String:
	if text == "":
		return ""
	# port-142: `starve=<kind>` is the play seam — a person's run may starve ONE wait kind (budget 1) to
	# produce a run-out on demand, and the sound-on line names it (test=starve=<kind>). Every other own
	# test stays a measure/check seam and keeps port-138's refusal in play. An unknown kind is refused
	# by name wherever the switch is read.
	var starve_only := true
	for part in text.split(","):
		if not part.begins_with("starve="):
			starve_only = false
	if not starve_only and (OS.get_environment("POWERON_OUT") == "" or play_clock):
		return "own tests require the measure path"
	test_text = text
	var seen := {}
	for part in text.split(","):
		var kv := part.split("=")
		if kv.size() != 2 or seen.has(kv[0]):
			return "unreadable or duplicate: " + part
		seen[kv[0]] = true
		if kv[0] == "starve":
			if not WAITS.has(kv[1]):
				return "unknown wait kind: " + part
			starve_kind = kv[1]
			continue
		if kv[0] == "scale":
			if not kv[1].is_valid_float() or not is_finite(float(kv[1])) or float(kv[1]) <= 0.0 or float(kv[1]) > 10.0:
				return "invalid scale: " + part
			clock_scale = float(kv[1])
			continue
		if not kv[1].is_valid_int():
			return "unreadable: " + part
		var n := int(kv[1])
		match kv[0]:
			"seed":
				if n < 0 or n > 0xFFFFFFFF:
					return "invalid seed: " + part
				jitter_seed = n
			"drop_send", "flip_send":
				if n < 0:
					return "invalid send index: " + part
				if kv[0] == "drop_send":
					drop_send = n
				else:
					flip_send = n
			"waits_off", "no_dispatch":
				if n != 1:
					return "expected 1: " + part
				if kv[0] == "waits_off":
					waits_off = true
				else:
					no_dispatch = true
			_:
				return "unknown: " + part
	return ""


static func _start_own() -> void:
	var why := _own_test(OS.get_environment("NATIVE_AUDIO_TEST"))
	if why != "":
		_off("test switch " + why)
		return
	for kind in WAITS:   # after the switch: a refused switch leaves no counts for waits_text()
		wait_stats[kind] = {"taken": 0, "ran_out": 0, "instructions": 0, "max_instructions": 0}
	var got: Dictionary = Loader.load_chip()
	if got.chip == null:
		_off(str(got.reason))
		return
	for method in ["cycle_clock", "instruction_count", "spc_state", "port_read"]:
		if not got.chip.has_method(method):
			got.chip.free()
			_off("extension lacks " + method)
			return
	var ipl_path := OS.get_environment("NATIVE_AUDIO_IPL")
	preload("res://poweron/audit.gd").log_open(ipl_path, "own sound IPL")
	var ipl := FileAccess.get_file_as_bytes(ipl_path)
	if ipl.size() != IPL_SIZE:
		got.chip.free()
		_off("ipl: wrong size")
		return
	var lp := OS.get_environment("NATIVE_AUDIO_LANDING")
	if lp == "":
		lp = "user://sound-landing.txt"
	landing = FileAccess.open(lp, FileAccess.WRITE)
	if landing == null:
		got.chip.free()
		_off("landing log not writable")
		return
	landing.store_line("sound-landing 1")
	chip = got.chip
	chip.set_dsp_fast(1)
	if OS.get_environment("NATIVE_AUDIO_TAP") != "":
		chip.tap_arm(true)
		tap_on = true
		tap_dump_path = OS.get_environment("NATIVE_AUDIO_TAP_DUMP")
		if tap_dump_path != "" and chip.tap_dump(tap_dump_path) != 0:
			chip.tap_arm(false)
			chip.free()
			chip = null
			_off("tap dump not writable")
			return
	var ram := PackedByteArray()
	ram.resize(RAM_SIZE)
	chip.power(ipl, ram)
	started_ms = Time.get_ticks_msec()
	on = true
	_run_own(PRIME_INSTRUCTIONS)
	clock_base = float(chip.cycle_clock())
	print("sound on: own clock cpf=%s prime=%d handshake_budget=%d send_budget=%d ready_budget=%d frame_budget=%d test=%s" % [
			CPF, PRIME_INSTRUCTIONS, HANDSHAKE_BUDGET, SEND_BUDGET, READY_BUDGET, FRAME_BUDGET, test_text])


static func _run_own(n: int = 1) -> void:
	if stopped:
		return
	var rc: int = chip.run_bounded(n, SAMPLE_LIMIT)
	if rc == 0:
		completed += n
	else:
		completed = int(chip.instruction_count())
	if rc != 0:
		stopped = true
		stop_rc = rc
		stop_pc = int(chip.stall_pc()) if rc == 3 else int(chip.spc_state().pc)
		stop_frame = own_frame


static func _wait(kind: String, port: int, value: int, budget: int) -> void:
	if waits_off:
		return
	if kind == starve_kind:
		budget = 1   # port-142: the starve seam (NATIVE_AUDIO_TEST starve=<kind>) runs this kind out
	var t := Time.get_ticks_usec()
	var before := completed
	var used := 0
	var got := _wait_matches(kind, port, value)
	while not got and used < budget and not stopped:
		_run_own()
		used += 1
		got = _wait_matches(kind, port, value)
	if not wait_stats.has(kind):
		wait_stats[kind] = {"taken": 0, "ran_out": 0, "instructions": 0, "max_instructions": 0}
	wait_stats[kind].taken += 1
	wait_stats[kind].ran_out += int(not got)
	wait_stats[kind].instructions += completed - before
	wait_stats[kind].max_instructions = maxi(wait_stats[kind].max_instructions, completed - before)
	wait_instructions += completed - before
	wait_usec += Time.get_ticks_usec() - t
	if not got:
		# port-142: ONE line per run-out, at the moment it runs out: the wait kind, the own frame, the
		# send index, the wanted port and value, the four port values seen when the wait gave up, the
		# instructions the wait used. The count of these lines per kind equals the summaries' ran_out.
		print("sound-wait-ran-out kind=%s own_frame=%d send=%d port=%d want=%02X seen=%02X,%02X,%02X,%02X used=%d" % [
				kind, own_frame, send_index, port, value,
				int(chip.port_read(0)), int(chip.port_read(1)), int(chip.port_read(2)), int(chip.port_read(3)),
				completed - before])
	if kind == "echo" or kind == "send_echo":
		# port-139: a counter wait answered by the IPL's ready signature witnesses the handoff — the upload's
		# own protocol answered in the counter's place. A counter answer does NOT end the handoff: the byte
		# seen meanwhile can be the upload's aftermath; only the next send's own bytes do (a fresh command)
		if got and int(chip.port_read(port)) != value:
			ipl_answer = true


## port-142: the wait counts as the play scene's summary carries them — per kind, fixed order,
## `waits_<kind>_taken=<n> waits_<kind>_ran_out=<n>` fields. "" when the own mode never ran (sound off:
## there are no waits to carry). Called with the wrap already done (the counts are frozen by then); the
## lock keeps the read honest against a thread still inside a wait.
static func waits_text() -> String:
	if wait_stats.is_empty():
		return ""
	mu.lock()
	var parts := PackedStringArray()
	for kind in WAITS:
		if wait_stats.has(kind):
			parts.append("waits_%s_taken=%d" % [kind, wait_stats[kind].taken])
			parts.append("waits_%s_ran_out=%d" % [kind, wait_stats[kind].ran_out])
	mu.unlock()
	return " ".join(parts)


static func _wait_matches(kind: String, port: int, value: int) -> bool:
	if kind == "dispatcher":
		return int(chip.spc_state().pc) == DISPATCH_PC
	if kind == "ipl_ready":
		return int(chip.port_read(0)) == 0xAA and int(chip.port_read(1)) == 0xBB
	if kind == "echo" or kind == "send_echo":
		# port-139: a counter wait asks the command dispatcher's driver. While the chip shows the IPL's ready
		# signature (ports 0/1, the same fact the ipl_ready wait tests) the driver is not in the dispatcher —
		# it is running an upload's IPL protocol, which answers with upload bytes, never with a counter echo
		# (the engine's own upload paths are what hand it there: sound.gd sends the upload command, then
		# delivers the transfer's index/data pairs; the waits around that send are the transfer's own waits).
		if int(chip.port_read(0)) == 0xAA and int(chip.port_read(1)) == 0xBB:
			return true
	return int(chip.port_read(port)) == value


static func _flush_handshake() -> void:
	if pending_echo >= 0:
		_wait("handshake", 0, pending_echo, HANDSHAKE_BUDGET)
		pending_echo = -1


static func ipl_ready() -> void:
	if not own or not on:
		return
	mu.lock()
	_flush_handshake()
	_wait("ipl_ready", 0, 0, READY_BUDGET)
	ipl_answer = true   # port-139: the engine declared a transfer — the driver is handed to the IPL
	mu.unlock()


static func begin_send() -> void:
	if not own or not on:
		return
	mu.lock()
	_flush_handshake()
	if not no_dispatch:
		_wait("dispatcher", 0, 0, SEND_BUDGET)
	if previous_counter >= 0 and not ipl_answer:
		# port-139: no send_echo wait after an IPL handoff — the driver the upload handed the IPL to
		# cannot echo the previous send's counter; the upload's own protocol answered in its place (S395)
		_wait("send_echo", 2, previous_counter, SEND_BUDGET)
	ipl_answer = false   # the chase decision is made: this send's bytes are a fresh command for the driver
	send_index += 1
	send_bytes_left = 4
	mu.unlock()


static func echo_wait(counter: int) -> void:
	if not own or not on:
		return
	mu.lock()
	_flush_handshake()
	_wait("echo", 2, counter, SEND_BUDGET)
	mu.unlock()


static func _deliver_own(port: int, value: int, kind: String) -> void:
	if not on:
		return
	mu.lock()
	engine_bytes += 1
	if pending_echo >= 0 and kind != "partner":
		_flush_handshake()
	if kind == "send":
		send_bytes_left -= 1
		if send_bytes_left == 0:
			ipl_answer = false   # port-139: a send's four bytes landed — the driver has a fresh command
	if kind == "send" and port == 2:
		previous_counter = value
	if kind == "partner":
		ipl_answer = true      # port-139: an upload's data byte — the engine declared an IPL transfer
	if kind == "send" and send_index == drop_send:
		mu.unlock()
		return
	if kind == "send" and send_index == flip_send and port == 0:
		value ^= 1
	delivered += 1
	# A timed-out wait still delivers. A stalled chip is never run again.
	chip.port_write(port, value)
	landed += 1
	if landing != null:
		landing.store_line("w %d %d %02X" % [completed, port, value])
	if kind == "handshake" and port == 0:
		pending_echo = value
	mu.unlock()


# The runner's stream clock is used only without a play host. Play owns its
# frame clock through advance_for_frame, so a worker cannot run it ahead.
static func engine_frame(frame: int) -> void:
	if own and on and not play_clock:
		# The source may finish logic beyond the displayed measure horizon.
		# That post-demo tail must not add chip time to the measured run.
		advance_for_frame(mini(frame, engine_horizon) if engine_horizon > 0 else frame)


static func _advance_own(frame: int) -> void:
	if send_bytes_left > 0 or (play_clock and pending_echo >= 0):
		return
	while own_frame < frame and not stopped:
		own_frame += 1
		var u := 1.0
		if jitter_seed != 0:
			jitter_seed = (jitter_seed * 1103515245 + 12345) & 0xFFFFFFFF
			u = 0.25 + 1.5 * float((jitter_seed >> 8) & 0xFFFF) / 65535.0
		clock_acc += CPF * clock_scale * u
		var target := clock_base + clock_acc
		if play_clock:
			# port-139 (S396): the chip's time counts as real time. An upload legitimately puts the chip more
			# than one frame ahead of the frame clock (the IPL's own receive/copy work, run by the transfer's
			# handshake waits); re-base the clock to the chip instead of letting later frames run the clock's
			# errand — the paced picture then waits through the upload as the original's picture does.
			var lead := float(chip.cycle_clock()) - target
			if lead > CPF:
				absorbed_cycles += lead
				absorb_count += 1
				absorb_at.append(own_frame)
				clock_base += lead
				target = clock_base + clock_acc
		if float(chip.cycle_clock()) >= target:
			late_frames += 1
		var used := 0
		while float(chip.cycle_clock()) < target and used < FRAME_BUDGET and not stopped:
			_run_own()
			used += 1
		frame_instructions += used
		if not stopped and float(chip.cycle_clock()) < target:
			stopped = true
			stop_rc = 4
			stop_frame = own_frame


static func _wrap_own() -> void:
	wrapped = true
	on = false
	var h := HashingContext.new()
	h.start(HashingContext.HASH_MD5)
	h.update(chip.point_blob())
	var chip_md5 := h.finish().hex_encode()
	if landing != null:
		landing.store_line("end completed=%d chip_md5=%s writes=%d" % [completed, chip_md5, landed])
		landing.close()
	if tap_dump_path != "":
		chip.tap_dump("")
	var report := {"mode": "own", "completed": completed, "chip_md5": chip_md5,
			"engine_bytes": engine_bytes, "delivered": delivered, "landed": landed,
			"sends": send_index + 1, "frame": own_frame, "late_frames": late_frames,
			"waits": wait_stats, "wait_usec": wait_usec, "wait_instructions": wait_instructions,
			"frame_instructions": frame_instructions, "wall_ms": Time.get_ticks_msec() - started_ms,
			"tap_samples": int(chip.tap_total()) if tap_on else -1, "stopped": stopped,
			"stop_rc": stop_rc, "stop_pc": stop_pc, "test": test_text,
			"handshake_budget": HANDSHAKE_BUDGET, "send_budget": SEND_BUDGET,
			"ready_budget": READY_BUDGET, "frame_budget": FRAME_BUDGET,
			"engine_horizon": engine_horizon,
			"absorbs": absorb_count, "absorbed_frames": absorbed_cycles / CPF,
			"absorb_frames_list": absorb_at}
	var text := JSON.stringify(report)
	print("own-feeder " + text)
	print("own-absorb n=%d frames=%.1f" % [absorb_count, absorbed_cycles / CPF])
	if summary_path != "":
		var sf := FileAccess.open(summary_path, FileAccess.WRITE)
		if sf != null:
			sf.store_line(text)
			sf.close()
