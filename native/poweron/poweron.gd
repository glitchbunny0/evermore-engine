extends Node
## Power-on runner: ONE Godot process draws frame 1..N of the native port
## from power-on and appends each frame as raw RGBA8 (256x224x4 bytes,
## frame i at index i-1) to the file named by env POWERON_OUT, then quits.
##
## Frame law: a 256x224 SubViewport (UPDATE_ALWAYS, opaque black background rect, NEAREST filtering on the canvas items), per
## frame the scene graph for that frame is set, then `await RenderingServer.frame_post_draw`, then the viewport image is read
## back — the image IS the frame that was drawn (lead spike 03-godot-runner, exact on a 2600-frame playback control).
##
## Scene segments (native/poweron/segments/*.gd, filename order):
## a segment extends Node and implements
## func begin(frame: int, viewport: SubViewport) -> void called
## once on the first frame of the segment;
## adds its nodes under the viewport (that first frame already renders what begin built) func
## step(frame: int) -> bool called on every later frame to update the nodes; returns false once the
## segment has ended — the runner then frees the segment and every node it added under the viewport,
## and begins the next segment on the NEXT frame. With no segment active the frame is black.
##
## Files this runner opens are logged to the file named by env
## POWERON_OPEN_LOG (path + purpose, JSON) through poweron/audit.gd, the
## same pattern as native/scripts/title_scene.gd _audit_open. A segment
## MUST log every file it opens the same way (PoweronAudit.log_open).
##
## Logic segments (port-016): a segment script that declares const LOGIC_ONLY := true runs ALONGSIDE
## the drawing segments instead of in their sequence: the runner begins it on frame 1 (begin(1,
## viewport)) and calls step(frame) on every later frame BEFORE the frame's drawing segment is pumped;
## it must not add nodes under the viewport (it draws nothing). When step returns false it is retired.
## After the last frame the runner calls finish(horizon) on it if it has the method (the place to flush
## a private log; every file it opens goes through the audit registry). Drawing segments keep the
## contract above unchanged.
##
## The input tape (port-016): env POWERON_TAPE names a tape file (poweron/tape.gd, format poweron-tape/1:
## the original's pass schedule and random draws, fed like joypad input). The runner opens it through the
## audit registry, refuses a tape that carries anything else than the schema allows (exit 1) and exposes
## it to segments through the static state of tape.gd. Without POWERON_TAPE nothing changes. The runner
## reports consumed/unused/exhausted entries in the open log (key "tape"); it never repairs a tape.
##
## The scripted pad (port-101, a check mode): env POWERON_PAD=scripted plays the tape's joypad column through REAL Godot InputEvents
## (play/pad_input.gd Scripted: Input.parse_input_event + flush, the word read back from the InputMap actions) as the runner's pad
## source, in lockstep with the engine's NMIs on the tape clock: the events are parsed and flushed on this (the main) thread between
## the frames it takes from the boundary pipe. Env POWERON_PAD_DEVICE = key (default) | joy | mixed picks the events' device. Without
## POWERON_PAD nothing changes (the engine reads the tape's pad rows itself). The census lands in the open log under "pad_input".
##
## This script reads env POWERON_OUT / POWERON_FRAMES / POWERON_OPEN_LOG /
## POWERON_TAPE / NATIVE_GEN_DIR / POWERON_DISCARD (port-140: 1 = no picture file, no read-back;
## POWERON_OUT keeps its path and run directory) and nothing else. NATIVE_GEN_DIR is only handed
## to segments (gen_dir); the runner itself never opens anything from it.
##
## Play mode (port-090, native/play/play.gd): a host scene may add this runner as a child and listen to
## two signals; they change nothing in the run. frame_drawn(frame) after frame `frame` was read back
## and appended (the post-draw of the engine frame that drew it, before the next frame's segments are
## pumped) run_finished(doc) after the open log was written, right before quit(0) `vp` (the SubViewport
## the frames are drawn into) is built before the first frame is pumped; a host shows it on screen
## through its texture.

signal frame_drawn(frame: int)
signal run_finished(doc: Dictionary)

const Audit = preload("res://poweron/audit.gd")
const Tape = preload("res://poweron/tape.gd")
const DemoState = preload("res://poweron/pipe/demo_state.gd")
const PadInput = preload("res://play/pad_input.gd")
const ChainRunner = preload("res://engine/chain/runner.gd")

const OUT_ENV := "POWERON_OUT"
const FRAMES_ENV := "POWERON_FRAMES"
const OPEN_LOG_ENV := "POWERON_OPEN_LOG"
const TAPE_ENV := "POWERON_TAPE"
const GEN_DIR_ENV := "NATIVE_GEN_DIR"
const ONLY_ENV := "POWERON_SEGMENT_ONLY"
const PAD_ENV := "POWERON_PAD"
const PAD_DEVICE_ENV := "POWERON_PAD_DEVICE"

const SEGMENTS_DIR := "res://poweron/segments"

var vp: SubViewport
var _bg: ColorRect

## state handed to segments (the runner reads it, never opens from it)
var gen_dir := ""

## every file this process opens (audit.gd registry)
var opened: Array:
	get:
		return Audit.opened

var _segment_paths: Array = []      # res:// paths, filename order
var _active: Node = null            # active segment instance (null = black)
var _seg_rows: Array = []           # {"name","path","begin","end","active_at_stop"}
var _scripts: Dictionary = {}       # res:// path -> loaded GDScript (loaded once, in _split_logic)
var _logic: Array = []              # logic-only segments: {"name","inst","alive"}
var _pad_script = null              # port-101: the scripted pad (PadInput.Scripted) when env POWERON_PAD=scripted
var _stop_requested := false        # port-140 (DESK): a host asked the frame loop to end at the current frame

## port-140 (DESK): the host stop request (idempotent) — the run ends through its normal end path.
func request_stop() -> void:
	_stop_requested = true


func _ready() -> void:
	_run()


func _fail(msg: String) -> void:
	push_error(msg)
	get_tree().quit(1)


func _build_viewport() -> void:
	vp = SubViewport.new()
	vp.size = Vector2i(256, 224)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.transparent_bg = false
	add_child(vp)
	_bg = ColorRect.new()
	_bg.color = Color(0, 0, 0, 1)
	_bg.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_bg.size = Vector2(256, 224)
	vp.add_child(_bg)


## port-101: the pad source of the run. POWERON_PAD=scripted: the tape's joypad column as real InputEvents; an
## unknown value is refused. The play scene sets its own live source before this runner starts and sets no POWERON_PAD.
func _pad_setup() -> bool:
	var mode := OS.get_environment(PAD_ENV)
	if mode == "":
		return true
	if mode != "scripted":
		_fail("poweron: %s=%s is not 'scripted'" % [PAD_ENV, mode])
		return false
	var dev := OS.get_environment(PAD_DEVICE_ENV)
	if dev == "":
		dev = "key"
	if not (dev in ["key", "joy", "mixed"]):
		_fail("poweron: %s=%s is not key, joy or mixed" % [PAD_DEVICE_ENV, dev])
		return false
	PadInput.install()
	_pad_script = PadInput.scripted(Tape.joypad_rows(), dev)
	ChainRunner.pad_source = Callable(_pad_script, "source")
	return true


func _discover_segments() -> void:
	var names := DirAccess.get_files_at(SEGMENTS_DIR)
	var gd_names: Array = []
	# port-049, check-side only (the measure refuses the env): POWERON_SEGMENT_ONLY=<name> runs that one segment
	# alone (demo_segment_check.py's held-out run of 40-demo begun at a capture's first record)
	var only := OS.get_environment(ONLY_ENV)
	for n in names:
		if only != "" and String(n) != only + ".gd":
			continue
		if String(n).ends_with(".gd"):
			gd_names.append(String(n))
	gd_names.sort()
	for n in gd_names:
		_segment_paths.append(SEGMENTS_DIR + "/" + n)


func _audit_open(path: String, purpose: String) -> void:
	Audit.log_open(path, purpose)


## load every segment script once (audited); a script with `const LOGIC_ONLY := true` leaves the drawing
## sequence and becomes a logic segment (instantiated here, begun on frame 1)
func _split_logic() -> bool:
	var drawing: Array = []
	for path in _segment_paths:
		_audit_open(path, "segment script")
		var script: Variant = load(path)
		if script == null or not script is GDScript:
			_fail("segment script failed to load: " + path)
			return false
		_scripts[path] = script
		var consts: Dictionary = script.get_script_constant_map()
		if consts.get("LOGIC_ONLY", false) == true:
			var inst: Variant = script.new()
			if inst == null or not inst is Node or not inst.has_method("begin") or not inst.has_method("step"):
				_fail("logic segment lacks begin/step: " + path)
				return false
			_logic.append({"name": path.get_file().get_basename(), "inst": inst, "alive": true})
		else:
			drawing.append(path)
	_segment_paths = drawing
	return true


func _logic_pump(frame: int) -> void:
	for row in _logic:
		if not row["alive"]:
			continue
		if frame == 1:
			row["inst"].begin(frame, vp)
		elif not row["inst"].step(frame):
			row["alive"] = false


## begin the next segment at `frame`, if one is left
func _begin_next(frame: int) -> void:
	if _segment_paths.is_empty():
		return
	var path: String = _segment_paths.pop_front()
	var script: Variant = _scripts.get(path)
	if script == null or not script is GDScript:
		_fail("segment script not loaded: " + path)
		return
	var inst: Variant = script.new()
	if inst == null or not inst is Node:
		_fail("segment instantiation failed: " + path)
		return
	if not inst.has_method("begin") or not inst.has_method("step"):
		_fail("segment lacks begin/step: " + path)
		return
	_active = inst
	inst.begin(frame, vp)
	_seg_rows.append({"name": path.get_file().get_basename(), "path": path,
			"begin": frame, "end": null, "active_at_stop": false})


## free the active segment and every node it added under the viewport
## (the runner's own black background rect stays)
func _end_active() -> void:
	if _active != null:
		_active.free()
		_active = null
	for c in vp.get_children():
		if c != _bg:
			vp.remove_child(c)
			c.free()


## advance the segment state machine for `frame`; called before the draw
func _segment_pump(frame: int) -> void:
	if _active == null:
		_begin_next(frame)
		return
	var ok: bool = _active.step(frame)
	if not ok:
		_seg_rows[_seg_rows.size() - 1]["end"] = frame
		_end_active()


func _run() -> void:
	Audit.reset()
	var n := int(OS.get_environment(FRAMES_ENV))
	var out_path := OS.get_environment(OUT_ENV)
	var log_path := OS.get_environment(OPEN_LOG_ENV)
	gen_dir = OS.get_environment(GEN_DIR_ENV)
	if out_path.is_empty() or n <= 0:
		_fail("poweron: POWERON_OUT and POWERON_FRAMES must be set")
		return
	var discard := OS.get_environment("POWERON_DISCARD") == "1"   # port-140: no file opened, no read-back
	_audit_open(out_path, "raw RGBA8 frame stream (write, one file, appended per frame)" if not discard else "raw RGBA8 frame stream (POWERON_DISCARD=1: no file opened, nothing read back)")
	if not log_path.is_empty():
		_audit_open(log_path, "file-open audit log (write)")
	var tape_path := OS.get_environment(TAPE_ENV)
	if not tape_path.is_empty():
		if not Tape.load_file(tape_path):
			_fail("poweron: tape refused: " + JSON.stringify(Tape.refusals))
			return
	if not _pad_setup():
		return
	_build_viewport()
	_discover_segments()
	_audit_open(SEGMENTS_DIR, "segment discovery (directory listing)")
	if not _split_logic():
		return
	var out := FileAccess.open(out_path, FileAccess.WRITE) if not discard else null
	if out == null and not discard:
		_fail("poweron: cannot open POWERON_OUT " + out_path)
		return
	var t0 := Time.get_ticks_msec()
	if _pad_script != null:
		_pad_script.service()
	for i in range(1, n + 1):
		if _stop_requested:
			n = i - 1                   # port-140: the host stop ends the run AT THE CURRENT FRAME (end path unchanged)
			break
		_logic_pump(i)
		_segment_pump(i)
		if _pad_script != null:
			_pad_script.service()      # port-101: the main thread applies the events of the engine's next NMI
		await RenderingServer.frame_post_draw
		if not discard:             # port-140: no GPU read-back, no store — frame_drawn still fires below
			var got := vp.get_texture().get_image()
			got.convert(Image.FORMAT_RGBA8)
			out.store_buffer(got.get_data())
		frame_drawn.emit(i)
	if out != null: out.close()
	var ms := Time.get_ticks_msec() - t0
	if _active != null:
		_seg_rows[_seg_rows.size() - 1]["end"] = n
		_seg_rows[_seg_rows.size() - 1]["active_at_stop"] = true
		# port-049: a segment with a worker thread (40-demo's record pipe) joins it when the runner quits
		if _active.has_method("shutdown"):
			_active.shutdown()
	for row in _logic:
		_seg_rows.append({"name": row["name"], "path": "", "begin": 1, "end": n if row["alive"] else null,
				"active_at_stop": row["alive"], "logic": true})
		if row["inst"].has_method("finish"):
			row["inst"].finish(n)
	var doc := {"frames": n, "wall_ms": ms, "segments": _seg_rows, "opened": Audit.opened}
	# port-049: the demo path's census (the title's exit, 40-demo's records / pictures / pipe / end of stream, the
	# splash replay)
	doc["demo"] = {"title_exit": DemoState.demo.get("title_exit", -1), "segment": DemoState.demo,
		"replay": DemoState.replay}
	if not tape_path.is_empty():
		doc["tape"] = Tape.report(n)
	if _pad_script != null:
		doc["pad_input"] = _pad_script.census()
	if not log_path.is_empty():
		var lf := FileAccess.open(log_path, FileAccess.WRITE)
		if lf != null:
			lf.store_string(JSON.stringify(doc, "  "))
			lf.close()
	print("poweron frames=%d ms=%d segments=%d" % [n, ms, _seg_rows.size()])
	run_finished.emit(doc)
	get_tree().quit(0)
