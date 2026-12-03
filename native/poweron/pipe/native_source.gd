extends RefCounted
## NativeSource (port-052, rows port-054): the native run as 40-demo's record source, records AND rows.
## CaptureSource's contract (setup on the main thread, run(push) once in the pipe's worker thread, records
## [b, a private copy of the 128 KiB image, events] pushed in b order, an end-of-stream marker returned).
##
## The run is native/engine/chain/runner.gd replay_free (used as landed), its job built exactly as
## native/engine/chain/records_job.gd builds it (native/checks/native_records.py writes that job): free, the gated
## ROM, the chain timing (a file path), the boot timing (an object), the imported scene tables, a rows file, no flips,
## b0 = 2, and the in-process `on_boundary` Callable called (b, wram, events) per boundary (b = the oracle frame
## label, picture f = b + 1). No recorded WRAM image, frame image, pass record or event file is opened for records.
##   timing / boot timing  the tape's (env POWERON_TAPE, poweron-tape/3, opened by the runner through the audit
##                         registry; poweron/tape.gd keeps both fields). The runner reads its timing from a file: the
##                         tape's timing object is written unchanged (re-serialised) into the run directory.
##   scene tables          the gen-root importer rows ../43-scene/scene_program + ../43-scene/scene_tables of
##                         40-demo.import.json (native/importer/vm_scripts.py, native/engine/scene/scene_import.py:
##                         the two importers chain_check.scene_tables runs).
##   ROM                   env POWERON_ROM, gated here: its md5 must equal the md5 the scene-table importer's banked
##                         gate recorded in scene_import.json (a refusal names the rom-hash-gate).
## Every file the runner opens is logged here, on the main thread, before the worker starts.
##
## port-121 (LOCKSTEP): env POWERON_LOCKSTEP_OUT names a file for the boundary-image dump — every
## (b, image) _bnd receives, in combined_capture.py's wram-stream/1 block format (the index rows land at
## <file>.index.jsonl).  Off when the env is empty; on, nothing else changes (the dump observes the image
## the pipe would push anyway).  native/checks/lockstep_check.py joins the dump with the same run's
## RUNNER_RNG_BOUNDARY_OUT log (the boundary kinds) and the session capture's wram-stream (the original).
##
## Rows (port-054): the source sets the runner's job switch `provider_rows` (port-051), so on_boundary's events
## argument carries the capture-format-2 rows the native run emitted since the previous boundary, each with its own
## label `f` (a row made while boundary b is next carries f = b - 1; oam_ship carries f = b; text rows made inside a
## call reach on_boundary at the call's end). The rows are regrouped onto the record of their own label f (a row
## labelled before the first record goes with the first record, as the capture-format files do). A row whose record
## was already pushed stops the run by name ("row-late: row <kind> f<F> after record b<B> was pushed"); never a silent
## clamp.
##
## The release rule (port-102): a held record b leaves the source as soon as no row labelled <= b can still arrive:
## the boundary after b has delivered its rows (every row made while b + 1 was next is labelled b and rides that
## boundary) AND no text call still queued in chain/rows.gd's `tq` (text calls in call order, open or waiting behind an
## open one; their rows leave when the call returns, labelled with the frame the call began in) carries a label <= b.
## So a record waits one boundary, and longer only while a text call that began in or before its frame is queued.
## HOLD = 16 stays as an upper bound only: a record is never held deeper than HOLD (a forced release is counted; a row
## that then comes late is the named row-late stop), so the pipe never waits on an open call forever. The check-side
## env hold:K (40-demo POWERON_PIPE_NEG) swaps in the old fixed FIFO of K records instead of the rule.
## The census carries the release mode, hold, the row-lag histogram (delivery boundary - row label) and max, rows_late,
## rows_attached and the release census: records released, the wait histogram (release boundary - record label), the
## most records held at once, the deepest wait and the text call behind it, and the forced releases.
##
## End of stream (the native rule, port-092): the run's last record. The records go on through the native run's own
## soft reset (after the terminal pass the runner re-enters the boot path at 80:8034, runner.gd bnd_after_terminal,
## and emits that path's records from its collected buffer, in label order) and through the second cycle (the job sets
## the runner's `second_cycle`: after the soft reset's boot path the run goes on with the next mode entry and its
## passes, port-084), so the second cycle's splash and black come from the same run. The FIFO is flushed at the run's
## end. The census counts the records the soft reset's buffer delivered (`reset_records`) and names the runner's
## after_terminal.from_label.

const Audit = preload("res://poweron/audit.gd")
const Tape = preload("res://poweron/tape.gd")
const Rows = preload("res://engine/chain/rows.gd")   # port-102: the release rule reads its static text-call queue

const RUNNER := "res://engine/chain/runner.gd"
const SCENE_TABLES := "43-scene/scene_tables"
const B0 := 2
const HOLD := 16                # port-102: the release rule's upper bound (hold:K: a fixed FIFO of K instead)
const RULE := "the native run's last record (through its own soft reset and the second cycle)"
const RELEASE := "a record leaves once the boundary after it delivered its rows and no queued text call is labelled at or before it (upper bound HOLD)"
const ROWS_SRC := "native (job provider_rows: the runner's own capture-format-2 rows, regrouped by label f)"
const ZONE_PARTS := ["grid", "table", "alpha", "gamma"]
const LOCKSTEP_EVERY := 64      # port-121: a full image every N boundaries, XOR deltas in between
const LOCKSTEP_BYTES := 0x20000

var error := ""
var first_b := B0
var end_b := -1
var job := {}
var runner = null
var out_path := ""
var hold := 0
var grp: RowHold
var census := {}
var _pushed := -1
var _stopped := false
var _reset_records := 0
var _native_events := 0
# port-121 (LOCKSTEP): the boundary-image dump (env POWERON_LOCKSTEP_OUT names the data file; off when
# empty, and then no other behaviour changes).  _bnd appends (b, image) in combined_capture.py's
# wram-stream/1 block format: the index rows go to <data>.index.jsonl beside the data file, each block
# is a full zlib image every LOCKSTEP_EVERY boundaries and the XOR delta (u64 words) to the previous
# boundary's image in between.  native/checks/lockstep_check.py is the reader; the boundary KIND is not
# in the dump (it joins the run's RUNNER_RNG_BOUNDARY_OUT log on the label b).
var _lock_out := ""
var _lock_data = null
var _lock_index = null
var _lock_prev := PackedByteArray()
var _lock_n := 0
var _lock_off := 0
var _lock_blocks := 0
var _lock_bytes := 0


## the row regroup: rows delivered at a boundary are attached to the record of their own label f (a row labelled
## before the first record goes with the first record); a record leaves by the release rule (above) or, with a fixed
## hold (`rule` false), once `hold` younger records wait behind it. A row whose record was already pushed is a named
## stop (the row-late error), never a silent clamp.
class RowHold:
	var hold := HOLD
	var rule := false             # true: the release rule (hold = its upper bound); false: a fixed FIFO of `hold`
	var calls = null              # the text-call queue the rule reads (null = chain/rows.gd's static tq; tests set one)
	var fifo: Array = []          # held records [b, wram, the text call it waits for]
	var pending := {}             # f -> rows attached to that record
	var first_b := -1             # the first record's label (the clamp target)
	var pushed := -1              # the last pushed record's label
	var lag_hist := {}
	var lag_max := 0
	var rows_late := 0
	var attached := 0
	var error := ""
	var released := 0             # release census (port-102)
	var wait_hist := {}           # release boundary - record label -> records
	var held_max := 0             # the most records held at once (after a boundary's releases)
	var wait_max := 0
	var wait_call := {}           # the text call behind the deepest wait (empty: none)
	var forced := 0               # records released by the upper bound while the rule still held them

	func _init(k: int = 0, release_rule: bool = false) -> void:
		hold = k if k > 0 else HOLD
		rule = release_rule

	## the earliest-labelled text call still queued (open, or closed behind an open one): {f, kind, pc, ret, open} or {}
	func text_floor() -> Dictionary:
		var q: Array = calls if calls != null else Rows.tq
		var best := {}
		for e in q:
			var row: Dictionary = e[0]
			var f := int(row.get("f", -1))
			if best.is_empty() or f < int(best.f):
				best = {"f": f, "kind": str(row.get("kind", "?")), "pc": str(row.get("pc", "")),
						"ret": str(row.get("ret", "")), "open": bool(e[2])}
		return best

	## a boundary record arrived (after its batch's rows): the records to push now, in b order ([b, wram, rows] each)
	func record(b: int, wram: PackedByteArray) -> Array:
		fifo.append([b, wram, {}])
		if first_b < 0:
			first_b = b
		var out: Array = []
		if not rule:
			if fifo.size() > hold:
				out.append(_pop())
			return out
		var text := text_floor()
		while not fifo.is_empty():
			var hb := int(fifo[0][0])
			var complete := hb < b                       # the boundary after hb has delivered its rows
			var open_text := not text.is_empty() and int(text.f) <= hb
			if complete and open_text:
				fifo[0][2] = text                         # the text call this record waits for
			if complete and not open_text:
				out.append(_release(b))
			elif fifo.size() > hold:
				forced += 1
				out.append(_release(b))
			else:
				break
		held_max = maxi(held_max, fifo.size())
		return out

	## the oldest held record leaves at boundary b (the release census, then the pop)
	func _release(b: int) -> Array:
		var waited: int = b - int(fifo[0][0])
		var why: Dictionary = fifo[0][2]
		released += 1
		wait_hist[waited] = int(wait_hist.get(waited, 0)) + 1
		if waited > wait_max:
			wait_max = waited
			wait_call = why
		return _pop()

	## rows delivered at boundary b: attach each to its label's record; "" or the row-late stop by name
	func rows(b: int, ev: Array) -> String:
		for x in ev:
			var f0 := int(x.get("f", -1))
			var f := f0
			var oldest := int(fifo[0][0]) if not fifo.is_empty() else pushed + 1
			if f < oldest:
				if f < first_b and oldest <= first_b:
					f = first_b          # a row labelled before the first record goes with the first record
				else:
					error = "row-late: row %s f%d after record b%d was pushed" % [
						str(x.get("kind", "?")), f0, f0 if f0 >= first_b else pushed]
					rows_late += 1
					return error
			if not pending.has(f):
				pending[f] = []
			(pending[f] as Array).append(x)
			attached += 1
			var lag: int = b - f0
			lag_hist[lag] = int(lag_hist.get(lag, 0)) + 1
			lag_max = maxi(lag_max, lag)
		return ""

	## pop the oldest held record with its attached rows ([b, wram, rows])
	func _pop() -> Array:
		var r: Array = fifo.pop_front()
		var b := int(r[0])
		var out: Array = []
		if b == first_b:
			var ks := pending.keys()
			ks.sort()
			for f in ks:
				if int(f) < b:
					var cl: Array = pending[f]
					out += cl
					pending.erase(f)
		var pr: Array = pending.get(b, [])
		out += pr
		pending.erase(b)
		pushed = b
		return [b, r[1], out]

	## end of stream: every held record with its rows, in b order
	func flush() -> Array:
		var out: Array = []
		while not fifo.is_empty():
			out.append(_pop())
		return out


func _stop(name: String, why: String) -> String:
	if error == "":
		error = "%s: %s" % [name, why]
	return error


## build the job and log every file the run opens (main thread); hold 0 = HOLD
func setup(gen: String, rom: String, run_dir: String, hold_k: int = 0) -> String:
	hold = hold_k if hold_k > 0 else HOLD
	grp = RowHold.new(hold, hold_k <= 0)          # port-102: the release rule unless a fixed hold:K was asked for
	census = {"source": "native", "rule": RULE, "b0": B0, "rows_source": ROWS_SRC, "hold": hold,
		"release": RELEASE if grp.rule else "fixed FIFO of %d records (check-side hold:K)" % hold,
		"records_pushed": 0, "end_boundary": null, "runner_after_terminal_from": null,
		"reset_records": 0, "native_events_counted": 0, "rows_attached": 0,
		"row_lag_hist": {}, "row_lag_max": 0, "rows_late": 0, "runner_wall_ms": 0}
	# port-091: the chain's clock (env POWERON_CLOCK, measure.py --clock): tape (default, unchanged), hybrid (the rule +
	# the policy input at env POWERON_CLOCK_POLICY; the tape's chain timing is not handed to the runner), native (the
	# rule + the native policy; no timing input at all)
	var ck := OS.get_environment("POWERON_CLOCK")
	if ck == "":
		ck = "tape"
	var clock := {"kind": ck}
	if ck != "tape":
		census["clock"] = ck
	if ck == "hybrid" or ck == "native":
		if ck == "hybrid":
			var pp := OS.get_environment("POWERON_CLOCK_POLICY")
			Audit.log_open(pp, "native source: the hybrid clock's policy input (clock_check.py prep; read)")
			var pol: Variant = JSON.parse_string(FileAccess.get_file_as_string(pp)) if FileAccess.file_exists(pp) else null
			if typeof(pol) != TYPE_DICTIONARY:
				return _stop("native-source", "hybrid clock: policy input %s unreadable" % pp)
			clock["policy"] = pol
			census["policy"] = pp
		return _setup_job(gen, rom, run_dir, clock)
	if not Tape.loaded or Tape.schema != Tape.SCHEMA_V3 or Tape.timing.is_empty() or Tape.boot_timing.is_empty():
		return _stop("native-source", "no chain timing: the native source needs a poweron-tape/3 tape (env POWERON_TAPE), loaded %s schema '%s'" % [
				str(Tape.loaded), Tape.schema])
	census["tape"] = Tape.path
	census["timing_schema"] = str(Tape.timing.get("schema", ""))
	census["timing_passes"] = (Tape.timing.get("passes", []) as Array).size()
	return _setup_job(gen, rom, run_dir, clock)


## the runner's job (tape: the tape's timing file + boot timing; hybrid / native: the clock object, no timing)
func _setup_job(gen: String, rom: String, run_dir: String, clock: Dictionary) -> String:
	var ck := str(clock.kind)
	if run_dir == "" or not DirAccess.dir_exists_absolute(run_dir):
		return _stop("native-source", "no run directory for the runner's files (env POWERON_OUT's directory): '%s'" % run_dir)
	# the scene tables (gen-root importer row) and the ROM gate
	var sdir := gen.path_join(SCENE_TABLES)
	var mp := sdir.path_join("scene_import.json")
	Audit.log_open(mp, "native source: scene tables manifest (importer scene_import; read)")
	if not FileAccess.file_exists(mp):
		return _stop("native-source", "scene tables missing: %s (40-demo.import.json row ../43-scene/scene_tables)" % mp)
	var man: Variant = JSON.parse_string(FileAccess.get_file_as_string(mp))
	if typeof(man) != TYPE_DICTIONARY or typeof(man.get("zones")) != TYPE_DICTIONARY or typeof(man.get("rom")) != TYPE_DICTIONARY:
		return _stop("native-source", "scene tables manifest %s unreadable" % mp)
	for z in man["zones"].keys():
		for part in ZONE_PARTS:
			Audit.log_open(sdir + "/zones/" + str(z) + "." + part + ".bin", "native source: scene tables zone %s %s (read)" % [str(z), part])
	Audit.log_open(rom, "the gated ROM (env POWERON_ROM, native source run; read)")
	var want := str(man["rom"].get("md5", ""))
	var got := FileAccess.get_md5(rom) if FileAccess.file_exists(rom) else ""
	census["rom_md5"] = got
	if got == "" or got != want:
		return _stop("rom-hash-gate", "%s md5 %s is not the image the scene-table importer gated (%s)" % [rom, got, want])
	# the runner's timing file: the tape's timing object, re-serialised unchanged
	var tp := run_dir.path_join("native-timing.json")
	if ck == "tape":
		Audit.log_open(tp, "native source: the tape's chain timing for the runner (write, then read by the runner)")
		var tf := FileAccess.open(tp, FileAccess.WRITE)
		if tf == null:
			return _stop("native-source", "cannot write %s" % tp)
		tf.store_string(JSON.stringify(Tape.timing))
		tf.close()
	var rows := run_dir.path_join("native-free-rows.jsonl")
	out_path = run_dir.path_join("native-out.json")
	Audit.log_open(rows, "native source: the runner's pass rows (write)")
	Audit.log_open(out_path, "native source: the runner's result (write, read back)")
	job = {"free": true, "rom": rom, "timing": tp, "boot": Tape.boot_timing, "scene_gen": sdir, "rows": rows,
		"flip": [], "b0": B0, "provider_rows": true, "second_cycle": true}
	# port-092: the boot paths' frame waits (the tape's NMI-wait column, a recorded input like the chain timing): the
	# runner closes each boot-path frame wait on its recorded frame, so the splash (power-on and second cycle) lands
	# on its frames (runner.gd bnd_wait_sync). Under the native clock no tape field is read.
	if ck != "native" and Tape.loaded and Tape.has_wait():
		var waits: Array = []
		for f in range(1, Tape.frames + 1):
			if Tape.wait_flag(f):
				waits.append(f)
		job["boot_wait_frames"] = waits
		census["boot_wait_frames"] = waits.size()
	# port-150: where the original's NMI split the text work of a frame (the tape's text_nmi_splits column, a
	# recorded input like the wait column): the runner takes the frame's NMI at that native step
	if ck != "native" and Tape.loaded and not Tape.text_nmi_split_rows().is_empty():
		job["text_nmi_splits"] = Tape.text_nmi_split_rows()
		census["text_nmi_splits"] = (job["text_nmi_splits"] as Array).size()
	# port-152: the passes of play under the target banner (the tape's banner_passes column, the timing passes' row
	# shape): the ring's play under the banner places its NMIs from them (runner.gd banner_begin)
	if ck != "native" and Tape.loaded and not Tape.banner_pass_rows().is_empty():
		job["banner_passes"] = Tape.banner_pass_rows()
		census["banner_passes"] = (job["banner_passes"] as Array).size()
	# port-096: the pad as a recorded input (the tape's joypad column; tape and hybrid clocks): every NMI reads the word
	# of its frame (the tape's nmi_frames column names the frame of every NMI); no rows = every NMI reads 0. The pad cells after every NMI land in the runner's out (out.pad.cells).
	job["pad_cells"] = true
	if ck != "native" and Tape.loaded:
		job["pad"] = Tape.joypad_rows()
		job["pad_nmi_frames"] = Tape.nmi_frame_rows()
		census["pad_rows"] = (job["pad"] as Array).size()
		census["pad_nmi_frames_rows"] = (job["pad_nmi_frames"] as Array).size()
	if ck != "tape":
		job.erase("timing")
		job.erase("boot")
		job["clock"] = clock
		if ck == "native":
			job["clock"]["horizon"] = int(OS.get_environment("POWERON_FRAMES")) + 2 if OS.get_environment("POWERON_FRAMES") != "" else 7000
	var co := OS.get_environment("POWERON_CLOCK_OUT")
	if co != "":
		Audit.log_open(co, "native source: the timing the clock produced (write)")
		job["clock_out"] = co
	# port-121: the lockstep boundary-image dump (off unless the env names a file)
	_lock_out = OS.get_environment("POWERON_LOCKSTEP_OUT")
	var lock_err := _lock_open()
	if lock_err != "":
		return _stop("native-source", lock_err)
	var R: Variant = load(RUNNER)
	if R == null:
		return _stop("native-source", "runner script %s did not load" % RUNNER)
	runner = R.new()          # its _init sees no 2-argument job on the command line and quits on its own unattached tree
	return ""


## the worker-thread body
func run(push: Callable) -> Dictionary:
	if error != "":
		return {"error": "native-source", "why": error}
	var cb := func(b: int, wram: PackedByteArray, ev: Array) -> bool:
		_bnd(push, b, wram, ev)
		# port-099: false tells the runner the consumer is done (the name loop's end); port-102: so does a row-late
		# stop, so a run that cannot end on its own (the name screen waiting for a press) ends with the stop's name
		return not _stopped and error == ""
	job["on_boundary"] = cb
	var t0 := Time.get_ticks_msec()
	var rc: int = runner.replay_free(job, out_path)
	census["runner_wall_ms"] = Time.get_ticks_msec() - t0
	_lock_close()                  # port-121: no _bnd call survives replay_free; flush the dump
	_fill_census()
	if error != "":
		census["end_boundary"] = grp.pushed
		return {"error": "row-late", "why": String(error).trim_prefix("row-late: ")}
	if _stopped:
		return {"end": grp.pushed, "reason": "pipe shut down by the consumer"}
	var res: Variant = JSON.parse_string(FileAccess.get_file_as_string(out_path))
	if rc != 0 or typeof(res) != TYPE_DICTIONARY:
		return {"error": "native-run", "why": "runner rc %d, result %s unreadable" % [rc, out_path]}
	census["runner_passes"] = int(res.get("passes", 0))
	census["runner_terminal"] = bool(res.get("terminal", false))
	census["runner_errors"] = (res.get("errors", []) as Array).size()
	var at: Dictionary = res.get("after_terminal", {})
	var from := int(at.get("from_label", -1))
	census["runner_after_terminal_from"] = from
	census["runner_next_label"] = int((res.get("boundary", {}) as Dictionary).get("next_label", -1))
	if not (res.get("errors", []) as Array).is_empty():
		return {"error": "native-run", "why": "runner errors: %s" % str((res["errors"] as Array).slice(0, 3))}
	_flush(push)
	end_b = grp.pushed
	census["end_boundary"] = end_b
	return {"end": end_b, "reason": "native end: %s; boundary b%d (the soft reset began at label %d)" % [RULE, end_b, from]}


func _fill_census() -> void:
	census["records_pushed"] = grp.pushed - first_b + 1 if grp.pushed >= first_b else 0
	census["reset_records"] = _reset_records
	census["native_events_counted"] = _native_events
	census["rows_attached"] = grp.attached
	census["row_lag_hist"] = grp.lag_hist.duplicate()
	census["row_lag_max"] = grp.lag_max
	census["rows_late"] = grp.rows_late
	census["released"] = grp.released
	census["release_wait_hist"] = grp.wait_hist.duplicate()
	census["held_max"] = grp.held_max
	census["wait_max"] = grp.wait_max
	census["wait_call"] = grp.wait_call.duplicate()
	census["forced_releases"] = grp.forced


## port-121: open the dump files the env names (nothing to do when it is empty); "" or the refusal's why
func _lock_open() -> String:
	if _lock_out == "":
		return ""
	Audit.log_open(_lock_out, "native source: lockstep boundary images (write)")
	Audit.log_open(_lock_out + ".index.jsonl", "native source: lockstep boundary image index (write)")
	_lock_data = FileAccess.open(_lock_out, FileAccess.WRITE)
	_lock_index = FileAccess.open(_lock_out + ".index.jsonl", FileAccess.WRITE)
	if _lock_data == null or _lock_index == null:
		return "cannot write the lockstep dump %s" % _lock_out
	_lock_index.store_line(JSON.stringify({"schema": "wram-stream/1", "every": LOCKSTEP_EVERY,
		"bytes": LOCKSTEP_BYTES}))
	_lock_index.flush()
	return ""


## port-121: append one boundary image to the lockstep dump (wram-stream/1 blocks, the format the state's
## comment names).  The image is observed only: the dump never changes the record the pipe sees.
func _lock_append(b: int, wram: PackedByteArray) -> void:
	if _lock_data == null:
		return
	var full := _lock_n % LOCKSTEP_EVERY == 0
	var blob := PackedByteArray()
	if full:
		blob = wram
	else:
		blob.resize(LOCKSTEP_BYTES)
		for i in range(0, LOCKSTEP_BYTES, 8):
			blob.encode_u64(i, wram.decode_u64(i) ^ _lock_prev.decode_u64(i))
	var block := blob.compress(1)          # CompressionMode ZLIB (zlib stream; lockstep_check.py inflates it)
	var h := HashingContext.new()
	h.start(HashingContext.HASH_MD5)
	h.update(block)
	_lock_data.store_buffer(block)
	_lock_index.store_line(JSON.stringify({"f": b, "off": _lock_off, "len": block.size(),
		"kind": "full" if full else "delta", "md5": h.finish().hex_encode()}))
	_lock_off += block.size()
	_lock_n += 1
	_lock_blocks += 1
	_lock_bytes += block.size()
	_lock_prev = wram.duplicate()


## port-121: flush and close the dump; the census carries its totals (only when the env named a file)
func _lock_close() -> void:
	if _lock_data != null:
		_lock_data.close()
		_lock_data = null
	if _lock_index != null:
		_lock_index.close()
		_lock_index = null
	if _lock_out != "":
		census["lockstep_blocks"] = _lock_blocks
		census["lockstep_bytes"] = _lock_bytes
		census["lockstep_every"] = LOCKSTEP_EVERY


## on_boundary (worker thread): regroup the batch's rows, push the FIFO's overflow; the soft reset's records (the
## runner's collected buffer) and the second cycle's go on the same way
func _bnd(push: Callable, b: int, wram: PackedByteArray, ev: Array) -> void:
	_native_events += ev.size()
	if _lock_data != null:
		_lock_append(b, wram)      # port-121: before any early return, so the dump holds every emitted label
	if _stopped or error != "":
		return                      # a shut-down pipe or a row-late stop: the rest of the run is counted, never pushed
	if not (runner.bcbuf as Array).is_empty():
		_reset_records += 1         # a record of the soft reset's boot path (runner.gd bnd_after_terminal)
	if grp.rows(b, ev) != "":
		error = grp.error
		return
	for item in grp.record(b, wram.duplicate()):
		if not push.call(item[0], item[1], item[2]):
			_stopped = true
			return


## end of stream: push every held record with its rows (a shut-down pipe stops the flush)
func _flush(push: Callable) -> void:
	for item in grp.flush():
		if _stopped:
			return
		if not push.call(item[0], item[1], item[2]):
			_stopped = true
			return
