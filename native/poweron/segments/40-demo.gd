extends Node
## 40-demo (port-049; the one engine run from power-on since port-092): every picture of the power-on run, one
## frame-boundary record per frame.
##
## The segment begins on frame 1 and is the run's only picture source (port-092 retired the picture segments
## 10-splash, 20-intro, 30-title and 50-replay). A record source runs in a worker thread behind
## poweron/pipe/boundary_pipe.gd and pushes records [b, wram, events] (the frozen record interface: b the oracle
## boundary label, picture f = b + 1); the segment pops them on the main thread and hands each to the provider
## (poweron/demo/provider.gd boundary()), whose sink is the composer (poweron/demo/composer.gd apply()) drawing into
## the runner's viewport. The splash, the intro, the title, the attract demo, the soft reset and the second cycle's
## splash all come from the same run's records and draw through the same composer.
##
## Frame law: on frame f the segment shows picture f, made from record b = f - 1. The first record is b0 (the source's
## first_b, 2), so the first picture is b0 + 1 = 3; frames before it are black, as the original's. A frame whose
## record yields no picture is a stop by name ("no-picture"), as is any provider refusal (record-order, event-key,
## rom-hash-gate, ...) or a producer error carried by the pipe. After a stop the segment stays black to the horizon.
## The segment ends (step returns false) when the pipe delivers the end-of-stream marker (the native run's end).
##
## Sources (port-052, rows port-054): the native source (poweron/pipe/native_source.gd: the recording-free native
## run, runner.gd replay_free, from the tape's chain timing and boot timing, the gated ROM and the gen root's scene
## tables; job switch provider_rows set, the runner's own rows regrouped onto the records by label f) fills the slot
## with no env. Env POWERON_DEMO_CAPTURE names a capture-format-2 directory - the TEST-ONLY CaptureSource
## (poweron/pipe/capture_source.gd; the official measure refuses any run whose environment holds the name); it wins
## when set. A source that cannot start (no tape v3, no scene tables, a ROM the gate refuses) is a stop by name: the
## segment stays black.
##
## Inputs: NATIVE_GEN_DIR/42-demo/demo_provider (native/importer/demo_provider.py, this segment's build row), the
## native source's NATIVE_GEN_DIR/43-scene/scene_tables (this segment's scene-table rows) and tape (env POWERON_TAPE), and
## the gated ROM named by env POWERON_ROM (measure.py passes it; the provider refuses any image but the one its
## importer gated). Check-side envs (refused by the measure): POWERON_PIPE_NEG - a transport negative in the pipe
## (drop:B / dup:B / swap:B) or hold:K, a fixed FIFO of K records in the native source instead of its release rule
## (port-102) - and POWERON_DEMO_BEGIN
## (the frame a standalone run begins showing pictures).
## The census lands in poweron/pipe/demo_state.gd (written into the open log under "demo").

const Audit = preload("res://poweron/audit.gd")
const Pipe = preload("res://poweron/pipe/boundary_pipe.gd")
const CaptureSource = preload("res://poweron/pipe/capture_source.gd")
const NativeSource = preload("res://poweron/pipe/native_source.gd")
const DemoState = preload("res://poweron/pipe/demo_state.gd")
const Provider = preload("res://poweron/demo/provider.gd")
const Composer = preload("res://poweron/demo/composer.gd")

const CAPTURE_ENV := "POWERON_DEMO_CAPTURE"
const ROM_ENV := "POWERON_ROM"
const GEN_DIR_ENV := "NATIVE_GEN_DIR"
const NEG_ENV := "POWERON_PIPE_NEG"
const BEGIN_ENV := "POWERON_DEMO_BEGIN"
const OUT_ENV := "POWERON_OUT"
const PROVIDER_DIR := "42-demo/demo_provider"
## port-102: the pipe's capacity. One queued record: the engine runs at most the queued record plus the native
## source's held ones ahead of the picture (the release rule, poweron/pipe/native_source.gd), so play mode reads a
## press within a few frames of the picture the player saw. Measure and play take the same capacity (S265: queue 4
## and queue 1 give the same default value and wall).
const QUEUE := 1

var _pipe = null
var _prov = null
var _comp = null
var _source = null
var _begin := -1
var _show_from := -1
var _state := "idle"           # idle | live | stopped | ended
var _census := {}
var _t0 := 0


func begin(frame: int, viewport: SubViewport) -> void:
	_t0 = Time.get_ticks_msec()
	_begin = frame
	_census = {"begin": frame, "title_exit": DemoState.title_exit, "source": "none", "records_taken": 0, "records_before_begin": 0, "pictures": 0,
		"first_picture": -1, "last_picture": -1, "end_boundary": null, "end_reason": "", "stop": "",
		"pipe": {}, "wall_ms": 0}
	DemoState.demo = _census
	var be := OS.get_environment(BEGIN_ENV)
	_show_from = int(be) if be.is_valid_int() and int(be) > frame else frame
	_census["show_from"] = _show_from
	var cap := OS.get_environment(CAPTURE_ENV)
	_census["source"] = "capture (TEST ONLY): " + cap if not cap.is_empty() else "native"
	var gen := OS.get_environment(GEN_DIR_ENV)
	var rom := OS.get_environment(ROM_ENV)
	# the check-side negative env: hold:K is the native source's FIFO depth, the rest are pipe transport negatives
	var neg := OS.get_environment(NEG_ENV)
	var pipe_neg := ""
	var hold := 0
	if neg != "":
		if neg.begins_with("hold:"):
			hold = int(neg.substr(5))
			if hold < 1:
				_stop("pipe-neg: '%s' is not hold:K with K >= 1" % neg)
				return
			_census["pipe_neg"] = neg
		else:
			pipe_neg = neg
	# every file the provider may open: its manifest, the atlases and each zone file the manifest names
	var pdir := gen.path_join(PROVIDER_DIR)
	var mp := pdir.path_join("demo_provider.json")
	Audit.log_open(mp, "demo provider manifest (importer demo_provider; read)")
	Audit.log_open(pdir.path_join("atlas16.bin"), "demo provider sprite atlas (read)")
	Audit.log_open(pdir.path_join("atlas8.bin"), "demo provider sprite atlas (read)")
	var man: Variant = JSON.parse_string(FileAccess.get_file_as_string(mp)) if FileAccess.file_exists(mp) else null
	if typeof(man) == TYPE_DICTIONARY and typeof(man.get("zones")) == TYPE_DICTIONARY:
		for z in man["zones"].keys():
			Audit.log_open(pdir.path_join(String(man["zones"][z]["file"])), "demo provider zone words (read)")
	Audit.log_open(rom, "the gated ROM (env POWERON_ROM, demo provider; read)")
	_prov = Provider.new()
	var why: String = _prov.setup(gen.path_join(PROVIDER_DIR), rom)
	if why != "":
		_stop(why)
		return
	_comp = Composer.new()
	_comp.setup(viewport)
	# the composer's draw goes into the runner's viewport itself: its rect leaves the composer's own SubViewport
	_comp.vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_comp.vp.remove_child(_comp.rect)
	viewport.add_child(_comp.rect)
	_comp.rect.visible = false
	_prov.sink = Callable(_comp, "apply")
	if not cap.is_empty():
		_source = CaptureSource.new()
		why = _source.setup(cap)
		if why != "":
			_stop("capture-source: " + why)
			return
		_census["capture_first_record"] = _source.first_b
		_census["capture_last_record"] = _source.last_b
		_census["end_rule"] = CaptureSource.RULE
		_census["end_rule_boundary"] = _source.end_b
		_census["end_rule_event"] = _source.boot_event
		print("40-demo: capture source (TEST ONLY) %s records b%d..b%d; end-of-stream rule: %s -> boundary b%d (%s)" % [
			cap, _source.first_b, _source.last_b, CaptureSource.RULE, _source.end_b, _source.boot_event])
	else:
		_source = NativeSource.new()
		why = _source.setup(gen, rom, OS.get_environment(OUT_ENV).get_base_dir(), hold)
		_census["native"] = _source.census
		if why != "":
			_stop("native-source: " + why)
			return
		_census["end_rule"] = NativeSource.RULE
		print("40-demo: native source (runner replay_free in the pipe's worker thread) from b%d; timing %s passes %d; rows: %s (hold %d); end-of-stream rule: %s" % [
			_source.first_b, str(_source.census.get("timing_schema")), int(_source.census.get("timing_passes", 0)),
			str(_source.census.get("rows_source")), int(_source.census.get("hold", 0)), NativeSource.RULE])
	# the first picture is the first record's: b0 + 1 (frames before it stay black)
	_show_from = maxi(_show_from, int(_source.first_b) + 1)
	_census["show_from"] = _show_from
	_prov.first_picture = _show_from
	_pipe = Pipe.new()
	if pipe_neg != "":
		why = _pipe.set_negative(pipe_neg)
		if why != "":
			_stop(why)
			return
		_census["pipe_neg"] = pipe_neg
	_pipe.start(_source, QUEUE)
	_state = "live"
	_frame(frame)


func step(frame: int) -> bool:
	if _state == "live":
		_frame(frame)
	_census["wall_ms"] = Time.get_ticks_msec() - _t0
	if _state == "ended":
		_close()
		return false
	return true


## take records until the one whose picture is `frame` (b = frame - 1) has been handed over
func _frame(frame: int) -> void:
	if frame < _show_from:
		return
	while true:
		var item: Variant = _pipe.pop()
		if typeof(item) == TYPE_DICTIONARY:
			_census["pipe"] = _pipe.census.duplicate()
			if item.has("error"):
				# port-102: the producer's reason rides the stop (row-late names the row and its record)
				_stop("pipe: " + String(item["error"]) + (": " + String(item["why"]) if item.has("why") else ""))
				return
			_census["end_boundary"] = item["end"]
			_census["end_reason"] = item["reason"]
			if _census.has("native"):
				_census["native"] = _source.census.duplicate()
			print("40-demo: end of stream at boundary b%d (frame %d): %s" % [int(item["end"]), frame, item["reason"]])
			_comp.rect.visible = false
			_state = "ended"
			return
		var b: int = item[0]
		_census["records_taken"] = int(_census["records_taken"]) + 1
		var before: int = _prov.pictures
		_prov.boundary(b, item[1], item[2])
		if _prov.error != "":
			_stop(_prov.error)
			return
		if b + 1 < frame:
			_census["records_before_begin"] = int(_census["records_before_begin"]) + 1
			continue
		if b + 1 > frame or _prov.pictures == before:
			_stop("no-picture: frame %d has no picture (record b%d)" % [frame, b])
			return
		_census["pictures"] = int(_census["pictures"]) + 1
		if int(_census["first_picture"]) < 0:
			_census["first_picture"] = frame
		_census["last_picture"] = frame
		_comp.rect.visible = true
		return


func _stop(why: String) -> void:
	if _comp != null:
		_comp.rect.visible = false
	_state = "stopped"
	_census["stop"] = why
	print("40-demo STOP " + why)
	_close()


func _close() -> void:
	if _pipe != null:
		_pipe.shutdown()
		_census["pipe"] = _pipe.census.duplicate()
		if _pipe.neg_note != "":
			_census["pipe_neg_note"] = _pipe.neg_note
		_pipe = null
	if _census.has("native") and _source != null:
		_census["native"] = _source.census.duplicate()     # the worker thread is joined: its census is final
	_census["wall_ms"] = Time.get_ticks_msec() - _t0


## the runner's end of run (and any free): join the worker thread
func shutdown() -> void:
	_close()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_close()
