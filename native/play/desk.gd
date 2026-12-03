extends Node
## desk.gd — the desk host (port-140, DESK): one window a person can close at any moment.
##
## The desk scene hosts the play scene (native/play/play.tscn, untouched — another mission's
## fence) as a PERSON'S RUN and stays out of its way:
##
##   picture  the play scene shows the runner's SubViewport on the window exactly as before;
##            the desk turns the runner's picture-sink switch on (POWERON_DISCARD=1, set in
##            _init before the play child or its runner read any environment): the run writes
##            no picture file and reads nothing back, so a person's session no longer costs
##            ~224 KB per game frame of scratch disk (S391 r1: 688,128,000 bytes for 3000
##            frames; ~4.8 GB at the old 21000-frame budget) — frame_drawn still fires per
##            frame, POWERON_OUT keeps its path and its directory (the native source's run
##            directory), and every measure, movie and check run (POWERON_OUT set by its own
##            harness) keeps its explicit environment byte-for-byte.
##   budget   none unless NATIVE_PLAY_FRAMES names one: the play scene's person-run default
##            is 21000 frames, so the desk names a sentinel budget (100000000 frames — S392
##            r3: a 100000000-frame budget starts and runs normally) in NATIVE_PLAY_FRAMES
##            before the play child reads it. A person's session ends when the person ends
##            it, not at seven minutes.
##   close    the tree's auto-quit is turned OFF (get_tree().auto_accept_quit = false), so a
##            window close emits the root's close_requested signal instead of quitting the
##            process; the desk turns that into the runner's host stop request (poweron.gd
##            request_stop(), port-140), which ends the frame loop AT THE CURRENT FRAME
##            through the runner's normal end path — segment shutdown (the picture pipe's
##            worker joined), the open log, run_finished — after which the play scene writes
##            its summary and quits the process with exit 0 (its drain first, when sound is
##            still playing: the same path every play run already takes). One named
##            "desk: window-close stop" line is printed per run. A backstop quits exit 0 if
##            the process is somehow still alive 120 s after the close.
##
## Test seam (the checks): DESK_TEST_CLOSE_AT=<game frame> emits root.close_requested — the
## same signal a window close emits — when that game frame is drawn, so a check can close the
## window at a deterministic frame under xvfb. Nothing else reads it.
##
## The desk reads DESK_TEST_CLOSE_AT and (only when POWERON_OUT is unset, i.e. a person's run)
## writes POWERON_DISCARD and NATIVE_PLAY_FRAMES into the environment; everything else belongs
## to the play scene's own environment (NATIVE_PLAY_PRESS and friends work unchanged).

const DemoState = preload("res://poweron/pipe/demo_state.gd")

const CLOSE_AT_ENV := "DESK_TEST_CLOSE_AT"
const DISCARD_ENV := "POWERON_DISCARD"          # poweron.gd's picture-sink switch
const FRAMES_ENV := "NATIVE_PLAY_FRAMES"        # the play scene's person-run budget env
const OUT_ENV := "POWERON_OUT"
const NO_BUDGET := 100000000                    # S392 r3: starts and runs normally
const BACKSTOP_AFTER_CLOSE_MS := 120000         # the play scene normally quits long before

var play: Node = null
var _person := false                # POWERON_OUT was unset when the desk loaded (a person's run)
var _frame := -1                  # the last game frame drawn
var _closed := false              # one window close handled per run
var _close_frame := -1
var _close_ticks := -1
var _first_picture := -1          # the frame the picture path drew its first picture
var _close_at := -2               # DESK_TEST_CLOSE_AT (-2 = unset)


## before ANY child exists: the environment the play scene and its runner read in their own
## _ready. Only a person's run (POWERON_OUT unset) is touched; a tool-shaped environment
## keeps exactly what its harness set.
func _init() -> void:
	_person = OS.get_environment(OUT_ENV) == ""
	if not _person:
		return
	if OS.get_environment(DISCARD_ENV) == "":
		OS.set_environment(DISCARD_ENV, "1")
	var budget := OS.get_environment(FRAMES_ENV)
	if not (budget.is_valid_int() and int(budget) > 0):
		OS.set_environment(FRAMES_ENV, str(NO_BUDGET))


func _ready() -> void:
	play = $Play
	var seam := OS.get_environment(CLOSE_AT_ENV)
	if seam != "":
		if not (seam.is_valid_int() and int(seam) > 0):
			push_error("desk: %s must be a positive game frame: %s" % [CLOSE_AT_ENV, seam])
			get_tree().quit(2)
			return
		_close_at = int(seam)
	# the tree must not quit on a window close: the close becomes the desk's stop request
	get_tree().auto_accept_quit = false
	get_tree().root.close_requested.connect(_on_close)
	if play != null and play.runner != null:
		play.runner.frame_drawn.connect(_on_frame_drawn)
	var kind := "person" if _person else "tool (POWERON_OUT set; the desk changed nothing)"
	print("desk: up; run=%s discard=%s budget=%s close_at=%d" % [kind,
		OS.get_environment(DISCARD_ENV) if OS.get_environment(DISCARD_ENV) != "" else "unset",
		OS.get_environment(FRAMES_ENV), _close_at])


func _on_frame_drawn(frame: int) -> void:
	_frame = frame
	if _close_at > 0 and frame == _close_at and not _closed:
		# the test seam: emit what a window close emits (a person clicks the window's X)
		print("desk: test close (DESK_TEST_CLOSE_AT=%d) emits close_requested" % frame)
		get_tree().root.close_requested.emit()


func _on_close() -> void:
	if _closed:
		return          # one close per run: the stop request is idempotent, the line is not
	_closed = true
	_close_frame = _frame
	_close_ticks = Time.get_ticks_msec()
	print("desk: window-close stop at game frame %d" % _close_frame)
	if play != null and play.runner != null and play.runner.has_method("request_stop"):
		play.runner.request_stop()


func _process(_delta: float) -> void:
	if _first_picture < 0:
		var fp := int(DemoState.demo.get("first_picture", -1))
		if fp > 0:
			_first_picture = fp
			print("desk: first picture drawn (game frame %d)" % fp)
	if _closed and Time.get_ticks_msec() - _close_ticks > BACKSTOP_AFTER_CLOSE_MS:
		# never seen in a healthy run (the play scene quits after its summary); a safety net
		# so a closed window can never leave the process running
		print("desk: backstop quit after the window close (game frame %d)" % _close_frame)
		get_tree().quit(0)
