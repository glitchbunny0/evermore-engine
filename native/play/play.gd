extends Node
## play.gd — the port's run, watched and heard (missions port-090 and port-093, charter G2 milestone 4).
##
## The play scene hosts the power-on runner (poweron/poweron.tscn, unchanged in what it draws, reads and writes) and
## makes its run leave the process:
##   picture  the runner's SubViewport (the frame it draws and reads back) shown on the window at 1:1 by a TextureRect
##            (nearest filtering); the window is the project's 256x224
##   sound    an AudioStreamPlayer with an AudioStreamGenerator at 32000 Hz (NATIVE_PLAY_MIX_RATE; the PAL game's own
##            rate: soe-G runs 50.007 frames per second and the chip makes 32000/50.007 = 640.684 samples per game
##            frame, so one game frame per 50 fps movie frame mixes exactly 640 = 32000/50 samples — nothing is ever
##            resampled or dropped) fed the live chip's samples: the chip is native/audio/feeder.gd's (fed exactly as
##            native/audio/audible.py feeds it: the engine's bytes at a chip capture's write positions); the sample
##            tap of audio/host keeps every sample it makes, in order, and this scene pushes them into the generator
##            from C++ (SoeAudio.tap_push), oldest first, as much as the generator has room for, once per game frame
##            (the runner's frame_drawn signal: the post-draw of the engine frame that drew the game frame, before
##            the movie writer mixes that frame's audio)
## Playback starts once at least NATIVE_PLAY_PREFILL samples are pending (the movie tool passes the capture's first
## two comparison points' count — S230: without a prefill of that size the stream underruns right after the first
## point), not on a full generator; from then on the generator is kept as full as the tap allows, so it never runs
## dry while the tap has samples. Nothing is ever dropped or resampled: the generator plays the tap's stream as it
## is, in order (a negative control's test switch aside).
##
## The drain (port-093): the runner quits the tree itself at the end of its run (poweron.gd's get_tree().quit(0),
## right after run_finished). Godot 4.7 has no way to cancel that quit, so this scene intercepts it from inside the
## synchronous run_finished handler by taking the runner node out of the tree: the runner's get_tree() is then null
## and its quit line aborts with ONE deterministic SCRIPT ERROR (`Cannot call method 'quit' on a null value` at
## poweron.gd's quit line; receipts/port-093/q93-quit-experiment.txt proves the mechanism and that the movie keeps
## recording). The movie then keeps running — the runner's SubViewport, now outside the tree, stops updating and the
## window repeats its last picture — while this scene keeps pushing the tap into the generator until the tap is empty
## AND the generator has played out (room == capacity twice in a row), so the wav carries the whole tap. Then this
## scene quits the process itself (exit 0) after writing its summary. movie.py's script-error count whitelists
## exactly that one expected abort.
##
## Frame-advance experiment (port-094): each handed game frame asks the feeder to reach its comparison points
## (Feeder.advance_for_frame, native/audio/feeder.gd). Deliveries still advance immediately, so this does NOT bound
## the chip's sample lead by the picture pipe's capacity. movie.py checks and refuses excess lead.
## A no-op whenever the feeder is off (no capture): the scene then shows the picture and plays nothing.
##
## Movie mode (native/play/movie.py): `--write-movie <dir>/f.png --fixed-fps 50` under xvfb-run + opengl3 with
## [audio] driver/mix_rate and [editor] movie_writer/mix_rate 32000; one engine frame per game frame, so the movie's
## frame k shows game frame k+1 and its wav is the generator's output.
##
## A person's run (port-138, PLAY-ON): with POWERON_OUT unset — no measure, movie or check harness drove the
## process — the scene is the game and it is HEARD by default: it supplies the harness the runner requires
## (a scratch POWERON_OUT under user://, POWERON_FRAMES = NATIVE_PLAY_FRAMES or 21000, the default gated ROM and
## the built gen root when the environment names none) and turns the port's own sound on (NATIVE_AUDIO_MODE own,
## the sample tap, the IPL NATIVE_AUDIO_IPL names or ~/.local/share/evermore/chipref/audible-run1/ipl.rom — see
## _person_run). When the extension does not load or no IPL is found it prints one named
## "play: sound off: <reason>" line and the game runs silent. Every tool-driven run (POWERON_OUT set, or a
## NATIVE_AUDIO_MODE / NATIVE_AUDIO_TAP set by audible.py, movie.py or sound_latch_check.py) keeps its explicit
## environment exactly as before.
##
## Paced by its sound (port-139, PACED-SOUND): every windowed play run whose tap plays and that writes no movie
## is PACED — the game runs in real time with its sound, in step with the picture. The mixer consumes the
## generator in real time, so the queue of queued sound (the tap's pending samples plus the generator's fill)
## drains at the PAL rate exactly: the main thread HOLDS the runner's next game frame while that queue exceeds
## NATIVE_PLAY_HOLD samples (default 4096), each hold made of short slices that pump Godot's input and window
## events and redraw the window (the held picture), never one long blocking sleep — a person's presses and the
## window close keep flowing (a hold slice is 1 ms). A pusher thread moves the tap into the generator every
## 2 ms under one lock shared with the main thread's pushes (the sound does not starve while the main thread
## waits on the engine's pipe), a paced run's prefill rides out the first frames (4000 when NATIVE_PLAY_PREFILL
## names none), and NATIVE_PLAY_CAPTURE=<file> arms an AudioEffectCapture on the Master bus whose consumed
## samples (int16 stereo, little-endian) a seam writes for native/play/pace_check.py — the transport judge
## "what the mixer consumed equals the tap, sample for sample" (sample-exact only when the audio server mixes
## at the generator's rate: run capture runs in a private 32000 project view, movie.py's idiom; pace_check.py
## run builds one). Movie runs (fixed fps) are unchanged: no pacing, no pusher, no capture.
##
## SOUND-WAITS (port-142): the scene closes the feeder's bookkeeping on an early stop — the window close is
## handled here (auto-accept quit is off; a WM_DELETE_WINDOW ends the RUN, and the scene's end wraps the
## feeder), so the feeder's summary with the per-kind wait counts (`taken`, `ran_out`) lands even on a
## person's run that looks hung and is ended by its window (S400's r1). While the runner still replays the
## engine the close ends the run through its own normal end path (poweron.gd's request_stop), which joins
## the runner's worker thread before anything quits — a quit under a live engine thread freed the scripts
## it was still executing (port-142 r1's teardown crash). The play summary
## (NATIVE_PLAY_SUMMARY) carries the same counts from the feeder's wait_stats (`waits_<kind>_taken=<n>
## waits_<kind>_ran_out=<n>` for every kind, or `sound_waits=off` when the own mode never ran), and every
## own-mode wait that runs out printed its `sound-wait-ran-out ...` line the moment it ran out — the play
## summary's ran_out per kind equals those lines' count per kind. `starve=<kind>` in NATIVE_AUDIO_TEST (the
## feeder's own switch, port-142) gives one wait kind a budget of 1 so a run-out can be produced on demand;
## the sound-on line names it (test=starve=<kind>).
##
## ENGINE-STOP-SAYS (port-143): when the ENGINE ends a live-pad run by name — a set-aside routine or an
## arm that is not transcribed, whatever the runner records in the run directory's native-out.json — the
## person's window says so instead of silently repeating its last picture. The replay's result lands in
## native-out.json when the replay ends (mid-run), so the scene polls that file per drawn frame (its
## (mtime,size) stamp is snapshotted at setup: the run directory is shared across a person's sessions,
## so only THIS run's write is read) and names the stop by measure.py's rule (port-096): the last
## segment's stop, else "runner error: <first error>", else the last named stop. One
## "play: STOP <name>" line — the name byte for byte as the runner recorded it — and the run ends the
## way a picture-path stop ends: the runner's own request_stop (port-140) ends it through its normal
## end path (the replay's worker joins before anything quits, port-142 r2), then run_finished's stop
## branch takes _finish("stop") — exit 3. The runner's own quit(0) follows run_finished's emit on the
## same stack and Godot honors the LAST quit, so the runner leaves the tree first (port-093's
## intercept: its quit line aborts with the one expected script error) and this scene's quit(3) stands.
## The play summary carries the stop in its `stop=` field (raw text; `stop=none` when the run ended
## without an engine stop). A pending window close still owns the end (end=window_close, port-142):
## the poll stays silent once the close asked the run to end, and the run's own ends are not engine
## stops: when the frame budget (or the desk's close) shuts the boundary consumer, the replay's last
## stop names that close ("the boundary consumer closed at b...") — the session ending itself, never
## the engine ending the person's run; the rule leaves it to the budget's own end (port-138's law).
##
## Environment (all optional; without the tap the scene shows the picture and plays nothing — except a
## person's run, port-138 below, which turns the tap and the port's own sound mode on by default):
##   NATIVE_PLAY_FRAMES  port-138: the frame budget of a person's run (POWERON_OUT unset), default
##                       21000 — every other run's budget comes from its own harness
##   NATIVE_PLAY_LOG     per game frame one row: `frame,drawn,tap_total,pending,pushed,room,skips` (CSV header);
##                        the drain steps append rows with a negative frame (-n = the n-th step after the run)
##   NATIVE_PLAY_SUMMARY  the summary line written at the end (also printed)
##   NATIVE_PLAY_MIX_RATE the generator's rate (default 32000; movie.py's 60 fps diagnostic passes 31947)
##   NATIVE_PLAY_PREFILL  pending tap samples needed before playback starts (default 1280, the nominal two PAL
##                        points; movie.py passes the capture's own first-two-points count)
##   NATIVE_PLAY_TEST     the test switch of the generator's input (negative controls only; the tap and its dump keep
##                        every sample): `drop=<i>` (tap sample i is never pushed), `zero=1` (every pushed frame is 0)
##   NATIVE_PLAY_PAD      port-101: `live` (default) — the engine reads the pad from Godot input at every NMI
##                        (pad_input.gd: an InputMap action per SNES button, keyboard and joypad; README.md lists the
##                        binding); `tape` — the recorded tape path as before (a movie run, Engine.get_write_movie_path()
##                        non-empty, always takes it: a movie is a recording, not a game). With POWERON_PAD set the
##                        runner's scripted pad (poweron.gd) is the source instead.
##   NATIVE_PLAY_PRESS_MODE  port-124: `label` — NATIVE_PLAY_PRESS holds each press at the runner's own boundary labels
##                        (down at the NMIs labelled F .. F+hold-1) instead of sending key events at the drawn display
##                        frame; empty (default) keeps the key events. The pad reads and the report stay as they are.
##   NATIVE_PLAY_PRESS    diagnostic: `<game frame>:<Button>[:<hold frames>],...` real key events sent on the main thread
##                        when that game frame is drawn (parse_input_event + flush), the button released `hold` frames
##                        later (default 6); with NATIVE_PLAY_PAD_REPORT (a file) the press report is written there
##                        (and printed), on ONE clock, the display frame (port-102): per press the frame drawn when
##                        the key was sent, the label b of the first NMI that read the button (runner.gd nmi_label:
##                        boundary b precedes NMI b) and the display frame of the picture that NMI made (b + 1:
##                        40-demo draws record b at frame b + 1 or stops by name), and their difference; a press no NMI
##                        read (one inside the title -> name load, whose frames run no NMI) is listed with -1, never
##                        dropped. The tape clock's host frame of that NMI is kept beside it (it drifts across the load)
##   NATIVE_PLAY_HOLD     port-139: the pacing bound in samples (tap pending + generator fill; default 4096) above
##                        which the main thread holds the runner's next game frame (paced runs only)
##   NATIVE_PLAY_CAPTURE  port-139: <file> — the Master bus's consumed samples (AudioEffectCapture), int16 stereo
##                        little-endian, written for native/play/pace_check.py (paced runs only; refused, by name in
##                        the log, on a movie run)
## and the runner's and the feeder's own variables (POWERON_*, NATIVE_GEN_DIR, NATIVE_AUDIO_*).

const Loader = preload("res://audio/loader.gd")
const Feeder = preload("res://audio/feeder.gd")   # port-094: the frame advance (the chip makes this frame's samples
                                                  # when this frame is played; sound off unless the feeder is on)
const Runner = preload("res://poweron/poweron.tscn")
const PadInput = preload("res://play/pad_input.gd")         # port-101: Godot input -> the pad word
const ChainRunner = preload("res://engine/chain/runner.gd")   # its static pad_source is the engine's pad
const DemoState = preload("res://poweron/pipe/demo_state.gd")  # port-102: a stop of the picture path ends play mode

const HOME_ROM := "roms/soe/soe-G.sfc"              # build.py's own ROM default
const HOME_GEN_ROOT := ".local/share/evermore/port-gen"   # build.py's own gen-root default
const HOME_IPL := ".local/share/evermore/chipref/audible-run1/ipl.rom"   # the default IPL rule (port-138)
const PERSON_OUT := "user://play-frames.raw"        # the scratch picture stream of a person's run
const PERSON_FRAMES := 21000                        # the first-room measure horizon (S386)

const BUFFER_SECONDS := 0.5          # generator room: nearest power of two above 32000 * 0.5 = 16384 frames
const MAX_PUSH := 1 << 30
const DRAIN_MAX_FRAMES := 40000      # a stuck tap ends the drain with a reason instead of hanging the movie
const EMPTY_STEPS_TO_QUIT := 2       # tap empty AND generator played out this many frames in a row -> quit
const HOLD_BOUND := 4096             # port-139: queued sound (tap pending + generator fill) above which the next
                                     # game frame waits (NATIVE_PLAY_HOLD); S392/S397's measured bound
const PACED_PREFILL := 4000          # port-139: a paced run's prefill rides out the first frames (S397)
const HOLD_SLICE_USEC := 1000        # port-139: one hold slice: pump events, redraw, wait this long
const HOLD_REDRAW_SLICES := 16       # port-139: redraw the window every Nth slice (~16 ms; every slice would
                                     # spend the host's software renderer on redraws and starve the mixer)
const PUSHER_PERIOD_USEC := 2000     # port-139: the pusher thread's period (S397)

var runner: Node = null
var view: TextureRect = null
var player: AudioStreamPlayer = null
var pb: AudioStreamGeneratorPlayback = null
var tap = null                       # a SoeAudio handle for the tap (module state; never powered)
var sound := "off"
var sound_reason := ""
var test_text := "none"
var mix_rate := 32000
var prefill_pairs := 1280
var play_frame := -1                 # the game frame playback started on
var play_drawn := -1                 # Engine.get_frames_drawn() at that moment (the movie frame index)
var capacity := -1                   # the generator's buffer size in frames (room right after play())
var first_push := -1
var frames := 0
var draining := false                # the runner finished; the movie is playing the tap out
var drain_steps := 0
var drain_pushed := 0
var empty_steps := 0
var quit_intercepted := false
var pushed_min := -1
var pushed_max := -1
var pushed_min_live := -1            # min over the frames after playback started
var rows_file: FileAccess = null
var t0 := 0
var pad_mode := "tape"               # port-101: live | tape | scripted (the runner's POWERON_PAD)
var press_by_label := false          # port-124: NATIVE_PLAY_PRESS_MODE=label (presses held by the runner's boundary label)
var press_script: Array = []         # diagnostic presses: {frame, button, hold, issued, released, first_read_frame, first_read_n}
var pad_mutex := Mutex.new()
var pad_reads := 0                   # NMIs the live source was asked for
var pad_nonzero := 0
var stopped := ""                    # port-102: the picture path's stop by name (play mode ends with it)
var ended := false                   # port-142: _finish ran (the scene's end is on its way; no second run)
var close_pending := false           # port-142 r2: a window close asked the RUN to end (the runner is
                                     # still replaying; the scene ends when the run's own end path lands)
var default_sound := false           # port-138: this person's run turned the sound on by default (or tried)
var pacing := false                  # port-139: this run paces the game by its sound (windowed, tap, no movie)
var hold_bound := HOLD_BOUND         # port-139: the pacing bound (NATIVE_PLAY_HOLD)
var push_mu := Mutex.new()           # port-139: one lock around every push (main thread, pusher thread)
var pusher: Thread = null            # port-139: moves the tap into the generator every PUSHER_PERIOD_USEC
var pusher_quit := false
var hold_n := 0                      # port-139: holds taken (diagnostics)
var hold_usec := 0                   # port-139: total time spent holding the next frame
var hold_max_usec := 0               # port-139: the longest single hold
var queued_max := -1                 # port-139: the largest queued sound seen (the A/V latency diagnostic)
var capture: AudioEffectCapture = null   # port-139: NATIVE_PLAY_CAPTURE's seam on the Master bus
var capture_file: FileAccess = null
var capture_frames := 0
var nout_path := ""                  # port-143: the run's native-out.json (the engine's own stop by name)
var nout_stamp := ""                 # its (mtime,size) at setup: only THIS run's write is polled
var stop_end := false                # port-143: _finish ran on the engine-stop end (the runner's
                                     # coroutine is still inside run_finished's emit; no free here)


func _home(rel: String) -> String:
	return OS.get_environment("HOME").path_join(rel)


## port-138 (PLAY-ON): a person's run — POWERON_OUT unset, so no measure / movie / check harness drove
## this process — is made whole by the scene itself and HEARD by default:
##   harness  POWERON_OUT    a scratch picture stream under user:// (the runner requires one; it is
##                          truncated by the runner's own open and deleted when the scene ends; the
##                          raw pictures cost ~224 KB per game frame, ~4.6 GB over a full 21000-frame
##                          session before that deletion — the desk launcher's drain is future work)
##           POWERON_FRAMES NATIVE_PLAY_FRAMES, default 21000 (the first-room measure horizon, S386);
##                          a person's session ends at the budget like every play run (port-123)
##           POWERON_ROM    ~/roms/soe/soe-G.sfc (build.py's own default) when unset
##           NATIVE_GEN_DIR (PORT_GEN_ROOT or ~/.local/share/evermore/port-gen) plus the gated ROM's
##                          md5-named child, when unset and that child exists (a missing build is the
##                          picture path's own named stop, never a sound decision)
##   sound    NATIVE_AUDIO_MODE own and NATIVE_AUDIO_TAP 1 — the port's own sound mode and the sample
##           tap — with the IPL NATIVE_AUDIO_IPL names or the ONE documented default rule:
##           ~/.local/share/evermore/chipref/audible-run1/ipl.rom (the shared reference IPL every
##           capture and measure of this port runs with). When the extension does not load or no IPL
##           is found the scene prints one named "play: sound off: <reason>" line and the game runs
##           silent (the feeder prints its own off line after it).
## A run driven by a tool keeps its explicit environment EXACTLY as before: POWERON_OUT set (the
## measure path, movie.py, the checks), or any NATIVE_AUDIO_MODE / NATIVE_AUDIO_TAP set (audible.py,
## movie.py, sound_latch_check.py) — nothing here overrides either.
func _person_run() -> void:
	if OS.get_environment("POWERON_OUT") != "" or OS.get_environment("NATIVE_AUDIO_MODE") != "" \
			or OS.get_environment("NATIVE_AUDIO_TAP") != "":
		return
	default_sound = true
	OS.set_environment("POWERON_OUT", PERSON_OUT)
	var budget := OS.get_environment("NATIVE_PLAY_FRAMES")
	OS.set_environment("POWERON_FRAMES", budget if budget.is_valid_int() and int(budget) > 0
			else str(PERSON_FRAMES))
	var rom := OS.get_environment("POWERON_ROM")
	if rom == "" and FileAccess.file_exists(_home(HOME_ROM)):
		OS.set_environment("POWERON_ROM", _home(HOME_ROM))
		rom = _home(HOME_ROM)
	if OS.get_environment("NATIVE_GEN_DIR") == "" and rom != "":
		var digest := FileAccess.get_md5(rom)
		if digest != "":
			var gen := _home(HOME_GEN_ROOT).path_join(digest.substr(0, 8))
			if DirAccess.dir_exists_absolute(gen):
				OS.set_environment("NATIVE_GEN_DIR", gen)
	var ipl := OS.get_environment("NATIVE_AUDIO_IPL")
	if ipl == "":
		ipl = _home(HOME_IPL)
		if FileAccess.file_exists(ipl):
			OS.set_environment("NATIVE_AUDIO_IPL", ipl)
		else:
			sound_reason = "no ipl (NATIVE_AUDIO_IPL unset and the default %s missing)" % ipl
	OS.set_environment("NATIVE_AUDIO_MODE", "own")
	OS.set_environment("NATIVE_AUDIO_TAP", "1")


func _ready() -> void:
	t0 = Time.get_ticks_msec()
	_person_run()      # port-138: before anything reads the audio or runner environment
	# port-142: the window close is this scene's early stop, not the kernel's instant quit — the WM_DELETE
	# WINDOW request arrives as NOTIFICATION_WM_CLOSE_REQUEST and ends through _finish, which wraps the
	# feeder first (its summary with the wait counts lands even when the run is ended by its window).
	get_tree().set_auto_accept_quit(false)
	mix_rate = int(OS.get_environment("NATIVE_PLAY_MIX_RATE")) if OS.get_environment("NATIVE_PLAY_MIX_RATE") != "" \
			else 32000
	var pp := OS.get_environment("NATIVE_PLAY_PREFILL")
	prefill_pairs = int(pp) if pp != "" else 1280
	view = TextureRect.new()
	view.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	view.stretch_mode = TextureRect.STRETCH_KEEP
	view.position = Vector2.ZERO
	view.size = Vector2(256, 224)
	add_child(view)
	player = AudioStreamPlayer.new()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = float(mix_rate)
	gen.buffer_length = BUFFER_SECONDS
	player.stream = gen
	add_child(player)
	var lp := OS.get_environment("NATIVE_PLAY_LOG")
	if lp != "":
		rows_file = FileAccess.open(lp, FileAccess.WRITE)
		if rows_file != null:
			rows_file.store_line("frame,drawn,tap_total,pending,pushed,room,skips")
	_tap_setup()
	_pad_setup()
	_pace_setup()
	# port-094: power the feeder BEFORE the runner starts: the worker's own Feeder.start() (runner.gd's free run)
	# would come too late for the first hands — the runner's first frames are drawn before any record is needed,
	# and the chip must make frame 1's samples when frame 1 is played. Idempotent (the worker's call no-ops); with
	# no schedule it prints the same "sound off: ..." line the worker's call would print.
	Feeder.start()
	if default_sound and (tap == null or not Feeder.on):
		# port-138: the named line of a person's run whose default sound could not start (no
		# extension, no IPL, the feeder's own refusal names itself on its line above)
		var why := sound_reason if sound_reason != "" else "the feeder turned the chip off (its own line above)"
		print("play: sound off: " + why)
	runner = Runner.instantiate()
	runner.frame_drawn.connect(_on_frame_drawn)
	runner.run_finished.connect(_on_run_finished)
	add_child(runner)
	# the runner built its SubViewport in its _ready (before its first frame): show it
	if runner.vp != null:
		view.texture = runner.vp.get_texture()
	print("play: scene up; sound=%s%s mix_rate=%d prefill=%d movie=%s test=%s" % [sound,
			"" if sound_reason == "" else " (" + sound_reason + ")", mix_rate, prefill_pairs,
			Engine.get_write_movie_path(), test_text])


## port-101: the engine's pad. Live (default): Godot input through pad_input.gd; a movie run, NATIVE_PLAY_PAD=tape or
## POWERON_PAD (the runner's scripted pad) leaves the tape path / the runner's own source in place.
## port-123: a LIVE run is THE GAME — no tape configured, no movie, no scripted pad — and a game runs on its own
## clock with no horizon: when POWERON_CLOCK names none the play scene itself selects the native clock, and it sets
## NATIVE_PLAY_NO_HORIZON so the clock never stops the run at a frame count (play mode ends by its picture-path
## stop, port-102; the session's frame budget ends the harness, not the game). A tape given here selects the check
## path (the tape clock) exactly as before: this default never overrides a configured clock or a tape.
func _pad_setup() -> void:
	var want := OS.get_environment("NATIVE_PLAY_PAD")
	if want != "" and want != "live" and want != "tape":
		push_error("play: NATIVE_PLAY_PAD must be live or tape: " + want)
		get_tree().quit(2)
		return
	if OS.get_environment("POWERON_PAD") != "":
		pad_mode = "scripted"
	elif Engine.get_write_movie_path() != "" or want == "tape":
		pad_mode = "tape"
	else:
		pad_mode = "live"
		PadInput.install()
		ChainRunner.pad_source = Callable(self, "_pad_source")
		# port-143: the run's native-out.json — where the replay writes its own result (the engine's stop
		# by name lives there when the replay ends by name). POWERON_OUT is set by here (a person's run
		# set it in _person_run, a tool run brought its own); without it the replay has no run directory
		# of its own and there is nothing to poll.
		var po := OS.get_environment("POWERON_OUT")
		if po != "":
			nout_path = po.get_base_dir().path_join("native-out.json")
			nout_stamp = _nout_stamp()
		if OS.get_environment("POWERON_TAPE") == "":
			# the game (port-123): the port's own clock, no horizon — set before the runner child starts (its
			# segments read POWERON_CLOCK; the chain's clock reads NATIVE_PLAY_NO_HORIZON)
			if OS.get_environment("POWERON_CLOCK") == "":
				OS.set_environment("POWERON_CLOCK", "native")
			OS.set_environment("NATIVE_PLAY_NO_HORIZON", "1")
	press_by_label = OS.get_environment("NATIVE_PLAY_PRESS_MODE") == "label"
	for part in OS.get_environment("NATIVE_PLAY_PRESS").split(",", false):
		var f := part.split(":")
		if f.size() < 2 or not f[0].is_valid_int() or not PadInput.BIT.has(f[1]):
			push_error("play: NATIVE_PLAY_PRESS unreadable: " + part)
			get_tree().quit(2)
			return
		press_script.append({"frame": int(f[0]), "button": f[1], "hold": int(f[2]) if f.size() > 2 else 6,
				"issued": -1, "released": -1, "first_read_frame": -1, "first_read_n": -1, "first_read_label": -1})


## the runner's pad source (the engine's thread): the live word at this NMI
func _pad_source(frame: int, _next_frame: int = -1) -> int:
	var w := PadInput.word()
	pad_mutex.lock()
	pad_reads += 1
	if press_by_label:
		# port-124: NATIVE_PLAY_PRESS_MODE=label — the diagnostic presses are held by the runner's own boundary label
		# (a press F:B:H is down at the NMIs labelled F .. F+H-1), not by the display frame the main thread has drawn:
		# the display trails the engine thread by a run-dependent number of frames, which made the same script reach
		# the game at labels that differ from run to run (the pad reads that carry a button differed between runs)
		var lab := ChainRunner.nmi_label
		for p in press_script:
			if lab >= int(p.frame) and lab < int(p.frame) + int(p.hold):
				w |= int(PadInput.BIT[p.button])
				if int(p.issued) < 0:
					p.issued = lab
			elif lab >= int(p.frame) + int(p.hold) and int(p.issued) >= 0 and int(p.released) < 0:
				p.released = lab
	if w != 0:
		pad_nonzero += 1
		for p in press_script:
			if int(p.issued) >= 0 and int(p.first_read_frame) < 0 and (w & int(PadInput.BIT[p.button])) != 0:
				p.first_read_frame = frame
				p.first_read_n = pad_reads
				p.first_read_label = ChainRunner.nmi_label
	pad_mutex.unlock()
	return w


## the diagnostic presses of a drawn game frame (the main thread): real key events, then the releases that are due
func _press_step(frame: int) -> void:
	if press_by_label:
		return                       # the engine thread holds the presses (see _pad_source)
	for p in press_script:
		if int(p.issued) < 0 and int(p.frame) <= frame:
			var k := InputEventKey.new()
			k.physical_keycode = PadInput.KEY[p.button]
			k.pressed = true
			Input.parse_input_event(k)
			Input.flush_buffered_events()
			pad_mutex.lock()
			p.issued = frame
			pad_mutex.unlock()
		elif int(p.issued) >= 0 and int(p.released) < 0 and frame >= int(p.issued) + int(p.hold):
			var r := InputEventKey.new()
			r.physical_keycode = PadInput.KEY[p.button]
			r.pressed = false
			Input.parse_input_event(r)
			Input.flush_buffered_events()
			p.released = frame


func _pad_report() -> void:
	var rows: Array = []
	for p in press_script:
		var read := int(p.first_read_label) >= 0
		var pic := int(p.first_read_label) + 1 if read else -1
		var lat := pic - int(p.issued) if read and int(p.issued) >= 0 else -1
		rows.append(("press %s frame=%d issued_at_drawn=%d released_at_drawn=%d read=%s first_read_nmi_label=%d "
				+ "picture_drawn_at=%d latency_frames=%d first_read_nmi_n=%d tape_clock_nmi_frame=%d") % [
				p.button, p.frame, p.issued, p.released, "yes" if read else "no", p.first_read_label, pic, lat,
				p.first_read_n, p.first_read_frame])
	var head := "play pad mode=%s source_reads=%d nonzero=%d presses=%d clock=display_frame stop=%s" % [pad_mode,
			pad_reads, pad_nonzero, press_script.size(), stopped.replace(" ", "_") if stopped != "" else "none"]
	print(head)
	for r in rows:
		print(r)
	var rp := OS.get_environment("NATIVE_PLAY_PAD_REPORT")
	if rp != "":
		var f := FileAccess.open(rp, FileAccess.WRITE)
		if f != null:
			f.store_line(head)
			for r in rows:
				f.store_line(r)
			f.close()


## port-143: the run's native-out.json stamp — mtime and size (a write in the same second as the
## snapshot still changes the size; "" when the file is not there).
func _nout_stamp() -> String:
	if nout_path == "" or not FileAccess.file_exists(nout_path):
		return ""
	var f := FileAccess.open(nout_path, FileAccess.READ)
	if f == null:
		return ""
	var stamp := "%d:%d" % [FileAccess.get_modified_time(nout_path), f.get_length()]
	f.close()
	return stamp


## port-143: the engine's own stop by name, from the run directory's native-out.json — the replay's
## own result, written there WHEN the replay ends (mid-run; the runner keeps drawing after that, the
## port-141 silence this closes). The rule is measure.py's engine_stop (port-096): the last segment's
## stop is the run's stop; a last segment without one but with runner errors ends on the first error,
## by name; else the last named stop; else "" (a run that has not ended by name — the horizon, the
## Polled per drawn frame through the file's stamp (a parse that lands inside the
## write returns no dictionary and the next frame re-reads it); `force` reads it as-is (run_finished:
## the pipe's worker is joined there, the file is final). The ONE "play: STOP <name>" line is printed
## here, by whichever call first names the stop. A stop that names the run's own end — the boundary
## consumer closed by the frame budget or the desk's close ("the boundary consumer closed at b...") —
## is not the engine ending the person's run: the rule leaves it unnamed (the budget ends the session
## as it always did, port-138; a window close keeps end=window_close, port-142).
const CONSUMER_CLOSED := "boundary consumer closed"


func _engine_stop_poll(force := false) -> void:
	if stopped != "" or nout_path == "":
		return
	var stamp := _nout_stamp()
	if not force:
		if stamp == "" or stamp == nout_stamp:
			return
	var doc: Variant = JSON.parse_string(FileAccess.get_file_as_string(nout_path))
	if doc == null or typeof(doc) != TYPE_DICTIONARY:
		return
	nout_stamp = stamp
	var stops: Array = []
	for sg in doc.get("segments", []):
		stops.append(str(sg.get("stop", "")) if typeof(sg) == TYPE_DICTIONARY else "")
	var named: Array = stops.filter(func(x: String) -> bool: return x != "")
	var errors: Array = []
	for e in doc.get("errors", []):
		errors.append(str(e))
	var found := ""
	if not named.is_empty() and not stops.is_empty() and stops[-1] != "":
		found = named[-1]
	elif not errors.is_empty():
		found = "runner error: " + errors[0]
	elif not named.is_empty():
		found = named[-1]
	if found == "" or found.contains(CONSUMER_CLOSED):
		return
	stopped = found
	print("play: STOP " + stopped)


## port-139 (PACED-SOUND): pace this run by its sound when it is a windowed play run whose tap plays and that
## writes no movie — a person's run, or a tool's play-scene run on the game's own clock (sound_latch_check.py
## --play). Movie runs (the writer mixes at fixed fps) and headless runs are unchanged, and so is every run
## whose tap does not play (no sound, nothing to pace by).
func _pace_setup() -> void:
	var why := ""
	if tap == null:
		why = "no tap"
	elif Engine.get_write_movie_path() != "":
		why = "this run writes a movie"
	elif DisplayServer.get_name() == "headless":
		why = "no window"
	pacing = why == ""
	if not pacing:
		if OS.get_environment("NATIVE_PLAY_CAPTURE") != "":
			print("play: capture off: the capture seam is for paced play runs (" + why + ")")
		return
	var hold := OS.get_environment("NATIVE_PLAY_HOLD")
	hold_bound = int(hold) if hold.is_valid_int() and int(hold) > 0 else HOLD_BOUND
	if OS.get_environment("NATIVE_PLAY_PREFILL") == "":
		prefill_pairs = PACED_PREFILL   # a paced run's prefill rides out the first frames (S397)
	var cap_path := OS.get_environment("NATIVE_PLAY_CAPTURE")
	if cap_path != "":
		capture = AudioEffectCapture.new()
		capture.buffer_length = 2.0
		AudioServer.add_bus_effect(0, capture)
		capture_file = FileAccess.open(cap_path, FileAccess.WRITE)
		if capture_file == null:
			print("play: capture off: cannot write " + cap_path)
			capture = null
		else:
			print("play: capture on %s (server mix rate %d)" % [cap_path, AudioServer.get_mix_rate()])
	pusher = Thread.new()
	pusher.start(_pusher_loop)
	print("play: pacing on (hold bound %d samples, prefill %d%s)" % [hold_bound, prefill_pairs,
			", capture" if capture != null else ""])


func _tap_setup() -> void:
	if OS.get_environment("NATIVE_AUDIO_TAP") == "":
		sound_reason = "no tap (NATIVE_AUDIO_TAP unset)"
		return
	var got: Dictionary = Loader.load_chip()
	if got.chip == null:
		sound_reason = str(got.reason)
		return
	tap = got.chip
	var t := OS.get_environment("NATIVE_PLAY_TEST")
	if t != "":
		test_text = t
		var drop := -1
		var zero := false
		for part in t.split(","):
			var kv := part.split("=")
			if kv.size() != 2 or not kv[1].is_valid_int():
				push_error("play: test switch unreadable: " + part)
				get_tree().quit(2)
				return
			match kv[0]:
				"drop":
					drop = int(kv[1])
				"zero":
					zero = int(kv[1]) != 0
				_:
					push_error("play: test switch unknown: " + part)
					get_tree().quit(2)
					return
			tap.tap_test(drop, zero)
	sound = "tap"


## port-139: the pusher thread — the tap moves into the generator every 2 ms (one lock around every push,
## shared with the main thread's pushes), so the sound does not starve while the main thread waits on the
## engine's pipe or holds a frame; the same loop drains the capture seam. Touches nothing but the push, the
## capture file and its own counters; joined in _finish before anything it uses goes away.
func _pusher_loop() -> void:
	while not pusher_quit:
		if pb != null and tap != null:
			_push_room()
		_capture_drain()
		OS.delay_usec(PUSHER_PERIOD_USEC)


## port-139: the Master bus's consumed samples (int16 stereo, little-endian) for pace_check.py. One writer
## at a time: the pusher thread while it runs, then the final drain in _finish after the join.
func _capture_drain() -> void:
	if capture == null or capture_file == null:
		return
	var n := capture.get_frames_available()
	if n <= 0:
		return
	var buf := capture.get_buffer(n)
	var out := PackedByteArray()
	out.resize(n * 4)
	for i in range(n):
		var v: Vector2 = buf[i]
		out.encode_s16(i * 4, clampi(roundi(v.x * 32768.0), -32768, 32767))
		out.encode_s16(i * 4 + 2, clampi(roundi(v.y * 32768.0), -32768, 32767))
	capture_file.store_buffer(out)
	capture_frames += n


func _push_room() -> int:
	push_mu.lock()
	var room := _push_room_locked()
	push_mu.unlock()
	return room


func _push_room_locked() -> int:
	# the next pending tap samples into the generator, as much as it has room for; returns the room after the push
	var pushed := int(tap.tap_push(pb, MAX_PUSH))
	if pushed < 0:
		push_error("play: tap_push failed")
		pushed = 0
	if pushed > 0:
		if first_push < 0:
			first_push = frames
		if draining:
			drain_pushed += pushed
	return pb.get_frames_available()


func _row(frame: int, total: int, pending: int, pushed: int, room: int, skips: int) -> void:
	if rows_file != null:
		rows_file.store_line("%d,%d,%d,%d,%d,%d,%d" % [frame, Engine.get_frames_drawn(), total, pending, pushed,
				room, skips])


func _on_frame_drawn(frame: int) -> void:
	frames = frame
	# port-102: a stop of the picture path (40-demo: row-late, no-picture, a provider refusal, a producer error) ends
	# play mode by its name: a game has no horizon to run black to
	if stopped == "" and pad_mode == "live" and str(DemoState.demo.get("stop", "")) != "":
		stopped = str(DemoState.demo.stop)
		print("play: STOP " + stopped)
		_finish("stop")
		return
	# port-143: the engine's own stop by name (the poll reads the replay's result and prints its ONE
	# STOP line). The person learns it here; the RUN ends, not the process — the replay's worker may
	# still be in its end-of-stream (port-142 r2's teardown), so the runner's own request_stop ends it
	# through its normal end path and the end lands in _on_run_finished's stop branch (_finish("stop"),
	# exit 3).
	if stopped == "" and pad_mode == "live" and not close_pending:
		_engine_stop_poll()
		if stopped != "":
			runner.request_stop()
			return
	if not press_script.is_empty():
		_press_step(frame)
	# port-094: this game frame is due for playing — the chip advances through this frame's comparison points
	# FIRST (in step with the picture: its samples for this frame exist before anything plays them). The feeder
	# serializes this with the runner's deliveries (one lock around every chip call); a no-op with sound off.
	Feeder.advance_for_frame(frame)
	var total := 0
	var pending := 0
	var pushed := 0
	var room := -1
	var skips := 0
	if tap != null:
		total = int(tap.tap_total())
		pending = int(tap.tap_pending())
		if pb == null and pending >= prefill_pairs:
			player.play()
			pb = player.get_stream_playback() as AudioStreamGeneratorPlayback
			capacity = pb.get_frames_available()
			play_frame = frame
			play_drawn = Engine.get_frames_drawn()
			sound = "playing"
		if pb != null:
			var before := int(tap.tap_pending())
			room = _push_room()
			pushed = before - int(tap.tap_pending())
			skips = pb.get_skips()
			pushed_min_live = pushed if pushed_min_live < 0 else mini(pushed_min_live, pushed)
	pushed_min = pushed if pushed_min < 0 else mini(pushed_min, pushed)
	pushed_max = maxi(pushed_max, pushed)
	_row(frame, total, pending, pushed, room, skips)
	if pacing and pb != null:
		_pace_hold()


## port-139: the hold that paces the game by its sound. This handler runs inside the runner's frame loop
## (poweron.gd's frame_drawn.emit), so holding here holds the runner's NEXT game frame while the queued sound
## — the tap's pending samples plus the generator's fill — exceeds the bound: the mixer consumes the queue in
## real time, so the game cannot outrun its own sound. Every slice is short and pumps Godot's input and window
## events and redraws the window (the held picture): the hold is never one long blocking sleep, and a person's
## presses and the window close keep flowing through it.
func _pace_hold() -> void:
	var queued := _queued_sound()
	queued_max = maxi(queued_max, queued)
	if queued <= hold_bound:
		return
	var start := Time.get_ticks_usec()
	var slices := 0
	while _queued_sound() > hold_bound:
		DisplayServer.process_events()
		if slices % HOLD_REDRAW_SLICES == 0:
			RenderingServer.force_draw()   # the window redraws the held picture while the hold lasts
		OS.delay_usec(HOLD_SLICE_USEC)
		slices += 1
	hold_n += 1
	var spent := Time.get_ticks_usec() - start
	hold_usec += spent
	hold_max_usec = maxi(hold_max_usec, spent)


## port-139: the queued sound the hold paces by — the tap's pending samples plus the generator's fill (the
## samples already handed to the mixer but not yet played). This is also the A/V latency: the sound's lead on
## the picture (queued_max in the summary).
func _queued_sound() -> int:
	if tap == null or pb == null:
		return 0
	var queued := int(tap.tap_pending())
	if capacity >= 0:
		queued += capacity - pb.get_frames_available()
	return queued


func _on_run_finished(_doc: Dictionary) -> void:
	# the runner has written everything it writes and is about to call get_tree().quit(0) (the line right after this
	# signal returns). With something left to play out, take the runner out of the tree: its get_tree() turns null and
	# that quit line aborts (one expected SCRIPT ERROR, whitelisted by movie.py) while the movie keeps recording and
	# this scene plays the tap out. With nothing to drain, let the runner quit the process as before.
	# port-094: the feeder's wrap-up happens here (its worker may still be in its own shutdown when the scene ends —
	# every record was consumed, so no delivery can follow; the summary and the tap index are written before quit).
	Feeder.host_wrap()
	# port-143: the engine's stop, read late (the replay ended inside the final frames, after the last
	# drawn one): the pipe's worker is joined by now, the file is final. The stop ends the run the way
	# the poll's request_stop lands: _finish("stop"), exit 3. The runner's own quit(0) follows THIS emit
	# on the same stack and Godot honors the LAST quit, so the runner leaves the tree first — its quit
	# line aborts with the one expected script error (port-093's intercept) and this scene's quit(3)
	# stands. The runner's coroutine is still inside this emit: no free here (stop_end).
	_engine_stop_poll(true)
	if stopped != "":
		stop_end = true
		quit_intercepted = true
		remove_child(runner)
		_finish("stop")
		return
	var pending := int(tap.tap_pending()) if tap != null else 0
	if pb == null or (pending == 0 and (capacity < 0 or pb.get_frames_available() >= capacity)):
		_finish("none")
		return
	quit_intercepted = true
	remove_child(runner)
	draining = true
	empty_steps = 0
	print("play: run finished; drain starts (the runner's quit is intercepted: its node left the tree, so its "
			+ "quit(0) aborts on the null tree — one expected script abort in the log; pending=%d)" % pending)
	if runner.vp != null and view != null:
		# the runner is about to leave the tree (and be freed at the end): keep the last picture on the window as
		# the scene's own texture, so the drain frames (and the writer's final frame) repeat it
		view.texture = ImageTexture.create_from_image(runner.vp.get_texture().get_image())


func _process(_delta: float) -> void:
	if not draining:
		return
	drain_steps += 1
	var total := int(tap.tap_total()) if tap != null else 0
	var pending := int(tap.tap_pending()) if tap != null else 0
	var pushed := 0
	var room := -1
	var skips := pb.get_skips() if pb != null else 0
	if tap != null and pb != null:
		var before := int(tap.tap_pending())
		room = _push_room()
		pushed = before - int(tap.tap_pending())
	var played_out := pb != null and capacity >= 0 and pb.get_frames_available() >= capacity
	_row(-drain_steps, total, pending, pushed, room, skips)
	if pending == 0 and played_out:
		empty_steps += 1
		if empty_steps >= EMPTY_STEPS_TO_QUIT:
			_finish("drained")
			return
	else:
		empty_steps = 0
	if drain_steps >= DRAIN_MAX_FRAMES:
		_finish("drain_cap_reached")


## port-142: the window's close request (auto-accept quit is off) ends the scene through _finish, so the
## feeder's wrap-up — its summary with the per-kind wait counts — runs before the process ends even when
## the run is ended by its window instead of its budget.
## port-142 r2: a close that arrives while the runner still replays the engine must NOT end the process
## directly — the engine replay runs in the runner's worker thread (the demo segment's boundary pipe), and
## get_tree().quit would free the scripts that thread is still executing (the round-1 teardown: SIGSEGV /
## SIGABRT after the summaries had landed). The RUN is asked to end instead (poweron.gd's request_stop,
## port-140): its normal end path joins that worker (_active.shutdown -> the pipe's shutdown), run_finished
## intercepts the runner's quit as always, and the drain (or the nothing-to-drain end) runs _finish, whose
## summary names the close (end=window_close). A close after the run ended (draining, or _finish already
## ran) still ends the scene directly: no engine worker is alive there.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		print("play: window close")
		if ended or draining or runner == null:
			_finish("window_close")
			return
		close_pending = true
		runner.request_stop()


## port-142 r2: the reason a pending window close gives the summary — the run ended by its window,
## whichever internal end path (drained / nothing to drain) got there first.
func _end_reason(reason: String) -> String:
	return "window_close" if close_pending else reason


func _finish(reason: String) -> void:
	# idempotent: the summary is written once, by whichever path ends the scene
	if ended:
		return
	ended = true
	reason = _end_reason(reason)   # port-142 r2: a pending window close names the end
	Feeder.host_wrap()      # port-094: the feeder's summary and tap index before the process ends
	if pad_mode == "live" and (not press_script.is_empty() or stopped != ""):
		_pad_report()
		press_script = []
	if pusher != null:
		# port-139: the pusher leaves before anything it touches goes away (S392's r3 crash: a thread that
		# outlives the scene), then the capture's final drain runs on the main thread and the seam closes
		pusher_quit = true
		pusher.wait_to_finish()
		pusher = null
		_capture_drain()
		if capture_file != null:
			capture_file.close()
			print("play: capture closed frames=%d" % capture_frames)
	if rows_file != null:
		rows_file.close()
	if default_sound:
		# port-138: a person's run wrote its pictures to the scene's scratch stream; delete it (the
		# runner truncated it on open, so a crashed run's leftover is cleaned by the next run too)
		var p := ProjectSettings.globalize_path(PERSON_OUT)
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	draining = false
	var taken := int(tap.tap_taken()) if tap != null else 0
	var pushed := int(tap.tap_pushed()) if tap != null else 0
	var dropped := int(tap.tap_dropped()) if tap != null else -1
	var total := int(tap.tap_total()) if tap != null else 0
	var pending := int(tap.tap_pending()) if tap != null else 0
	var room := pb.get_frames_available() if pb != null else -1
	var drained := "no" if drain_steps == 0 else ("yes" if reason == "drained" else "partial")
	var waits := Feeder.waits_text()   # port-142: per-kind taken/ran_out from the feeder's own wait_stats
	if waits == "":
		waits = "sound_waits=off"      # the own mode never ran (sound off): no wait counts exist
	else:
		waits = "sound_waits=on " + waits
	var line := ("play-scene status=%s frames=%d mix_rate=%d prefill=%d play_frame=%d play_drawn=%d first_push=%d "
			+ "tap_total=%d taken=%d pushed=%d dropped=%d pending_end=%d generator_capacity=%d generator_room_end=%d "
			+ "skips=%d drain=%s drain_steps=%d drain_pushed=%d quit_intercepted=%s end=%s pushed_min=%d "
			+ "pushed_max=%d pushed_min_live=%d paced=%s hold_bound=%d hold_n=%d hold_ms=%d hold_max_ms=%d "
			+ "queued_max=%d capture_frames=%d server_mix_rate=%d %s test=%s movie=%s pid=%d wall_ms=%d stop=%s reason=%s") % [
			sound, frames, mix_rate, prefill_pairs, play_frame, play_drawn, first_push, total, taken, pushed, dropped,
			pending, capacity, room, pb.get_skips() if pb != null else 0, drained,
			drain_steps, drain_pushed, quit_intercepted, reason, pushed_min, pushed_max, pushed_min_live,
			pacing, hold_bound, hold_n, hold_usec / 1000, hold_max_usec / 1000, queued_max, capture_frames,
			AudioServer.get_mix_rate(), waits,
			test_text.replace(" ", "_"), Engine.get_write_movie_path(), OS.get_process_id(),
			Time.get_ticks_msec() - t0, stopped if stopped != "" else "none",
			sound_reason.replace(" ", "_") if sound_reason != "" else "none"]
	print(line)
	var sp := OS.get_environment("NATIVE_PLAY_SUMMARY")
	if sp != "":
		var sf := FileAccess.open(sp, FileAccess.WRITE)
		if sf != null:
			sf.store_line(line)
			sf.close()
	if quit_intercepted and runner != null and not stop_end:
		# the runner's coroutine is long over (it aborted at its quit line); free it so nothing leaks at exit.
		# The engine-stop end (stop_end) runs INSIDE run_finished's emit — the runner's coroutine is on
		# its own stack there; the tree's teardown frees the runner as the process exits.
		runner.free()
		runner = null
	get_tree().quit(3 if reason == "stop" else 0)
