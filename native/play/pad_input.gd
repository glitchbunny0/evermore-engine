extends RefCounted
## pad_input.gd — Godot input becomes the SNES pad word the engine reads (mission port-101).
##
## One InputMap action per SNES button (B Y Select Start Up Down Left Right A X L R), each with a default keyboard
## and joypad binding (native/play/README.md lists them). word() builds the 16-bit joypad word from the action
## states in the original's bit order: the layout the NMI stores at 7E:0EC8 (high byte B Y Select Start Up Down Left
## Right, low byte A X L R; Start = 0x1000, R = 0x0010). Opposite directions pressed together both set their bits,
## as the hardware reports them: nothing is filtered here that the original does not filter.
##
## The runner (engine/chain/runner.gd) asks its static `pad_source` Callable for the word of every NMI: play.gd
## hands it PadInput.live; a scripted check run (poweron.gd, env POWERON_PAD=scripted) hands it Scripted.source,
## which feeds real InputEvents from the recording's pad words and reads the word back through this same path.

const ACTION_PREFIX := "snes_"

## the bit of every button in the NMI's word (the original's order; test_pad_input.gd pins it to engine/chain/nmi.gd)
const BIT := {"B": 0x8000, "Y": 0x4000, "Select": 0x2000, "Start": 0x1000, "Up": 0x0800, "Down": 0x0400,
		"Left": 0x0200, "Right": 0x0100, "A": 0x0080, "X": 0x0040, "L": 0x0020, "R": 0x0010}

## the default keyboard binding (physical keys): the layout of a pad under the right hand
const KEY := {"B": KEY_Z, "Y": KEY_A, "Select": KEY_BACKSPACE, "Start": KEY_ENTER, "Up": KEY_UP, "Down": KEY_DOWN,
		"Left": KEY_LEFT, "Right": KEY_RIGHT, "A": KEY_X, "X": KEY_S, "L": KEY_Q, "R": KEY_W}

## the default joypad binding (Godot's standard layout: the SNES pad's face buttons sit where Xbox's do, rotated)
const JOY := {"B": JOY_BUTTON_A, "Y": JOY_BUTTON_X, "Select": JOY_BUTTON_BACK, "Start": JOY_BUTTON_START,
		"Up": JOY_BUTTON_DPAD_UP, "Down": JOY_BUTTON_DPAD_DOWN, "Left": JOY_BUTTON_DPAD_LEFT,
		"Right": JOY_BUTTON_DPAD_RIGHT, "A": JOY_BUTTON_B, "X": JOY_BUTTON_Y, "L": JOY_BUTTON_LEFT_SHOULDER,
		"R": JOY_BUTTON_RIGHT_SHOULDER}


static func action_of(button: String) -> String:
	return ACTION_PREFIX + button


## add the actions and their default events to the InputMap (idempotent: an existing action is left as it is)
static func install() -> void:
	for button in BIT:
		var action := action_of(button)
		if InputMap.has_action(action):
			continue
		InputMap.add_action(action)
		var k := InputEventKey.new()
		k.physical_keycode = KEY[button]
		InputMap.action_add_event(action, k)
		var j := InputEventJoypadButton.new()
		j.button_index = JOY[button]
		j.device = -1
		InputMap.action_add_event(action, j)


## the pad word of the actions' state right now (any thread: Input's state is mutex-guarded)
static func word() -> int:
	var w := 0
	for button in BIT:
		if Input.is_action_pressed(action_of(button)):
			w |= int(BIT[button])
	return w


## the runner's pad source in play mode: the live word (the NMI's host frame is not needed)
static func live(_frame: int, _next_frame: int = -1) -> int:
	return word()


## the scripted check source for a recording's rows [[frame, word]...] (device key | joy | mixed)
static func scripted(pad_rows: Array, dev: String = "key") -> Scripted:
	return Scripted.new(pad_rows, dev, word)


## Scripted — the check mode: a recording's pad words played through REAL InputEvents (Input.parse_input_event +
## Input.flush_buffered_events), the word read back through word(). The runner keeps its own tape clock and asks this
## source for each NMI's host frame (and the host frame of the NMI after it). The events are sent ON THE MAIN THREAD,
## in lockstep with the engine's NMIs:
##   - the engine thread (the pipe's worker) calls source(frame, next_frame). If the pressed set already is the
##     recording's word of `frame` it reads the word back at once; otherwise it waits (the gate) until the main thread
##     has applied the events of `frame`. Having read, it announces `next_frame`, the host frame of its next NMI.
##   - the main thread calls service() between the frames it takes from the boundary pipe: it applies the events of the
##     announced frame (one event per button whose state changes, then Input.flush_buffered_events) and wakes the gate.
## Why the announcement: the main thread blocks in the pipe until the engine's next record, so it cannot be asked;
## it applies the events of the NMI after the one just read, before it blocks. The engine never reads a frame before
## the events of that frame are in place, and never reads past them (the events of frame g are applied only after
## the engine read the NMI before g). A gate that gets no service in GATE_TIMEOUT_MS gives up by name (gate_timeouts)
## and reads the stale state: that shows as a wrong word, never as a hang.
class Scripted extends RefCounted:
	## test plants only (a check's copy edits these; the shipped values are the defaults)
	const LATE_FRAMES := 0          # events applied this many frames late
	const GATE_TIMEOUT_MS := 60000
	## the keys the script presses, independent of PadInput.KEY (a swapped binding there then shows as a wrong
	## word, test_pad_input.gd pins both tables equal on the shipped tree)
	const SCRIPT_KEY := {"B": KEY_Z, "Y": KEY_A, "Select": KEY_BACKSPACE, "Start": KEY_ENTER, "Up": KEY_UP,
			"Down": KEY_DOWN, "Left": KEY_LEFT, "Right": KEY_RIGHT, "A": KEY_X, "X": KEY_S, "L": KEY_Q, "R": KEY_W}
	const SCRIPT_JOY := {"B": JOY_BUTTON_A, "Y": JOY_BUTTON_X, "Select": JOY_BUTTON_BACK,
			"Start": JOY_BUTTON_START, "Up": JOY_BUTTON_DPAD_UP, "Down": JOY_BUTTON_DPAD_DOWN,
			"Left": JOY_BUTTON_DPAD_LEFT, "Right": JOY_BUTTON_DPAD_RIGHT, "A": JOY_BUTTON_B,
			"X": JOY_BUTTON_Y, "L": JOY_BUTTON_LEFT_SHOULDER, "R": JOY_BUTTON_RIGHT_SHOULDER}
	## the original's word layout again, the script's own copy (a swapped bit in PadInput.BIT then shows as a wrong word)
	const SCRIPT_BIT := {"B": 0x8000, "Y": 0x4000, "Select": 0x2000, "Start": 0x1000, "Up": 0x0800, "Down": 0x0400,
			"Left": 0x0200, "Right": 0x0100, "A": 0x0080, "X": 0x0040, "L": 0x0020, "R": 0x0010}
	const BUTTON_ORDER := ["B", "Y", "Select", "Start", "Up", "Down", "Left", "Right", "A", "X", "L", "R"]


	var rows: Dictionary = {}       # host frame -> the recording's word
	var device := "key"             # key | joy | mixed (keys for the face buttons and shoulders, joypad for the rest)
	var held: Dictionary = {}       # button -> true while its press event is in
	var asked := 0                  # NMIs asked
	var events := 0                 # InputEvents sent
	var events_main := 0            # ... sent on the main thread (all of them, or the run is wrong)
	var events_off_main := 0        # ... sent from any other thread (must stay 0 once a worker thread asks)
	var presses := 0
	var releases := 0
	var gate_waits := 0             # reads that had to wait for the main thread's events
	var gate_timeouts := 0
	var services := 0               # service() calls with an announced frame
	var mismatches := 0             # NMIs whose word read back differs from the recording's word of the frame
	var first_mismatch: Array = []  # [frame, wanted, got]
	var by_device := {"key": 0, "joy": 0}
	var read_word: Callable          # PadInput.word: the InputMap actions' word
	var _mutex := Mutex.new()
	var _go := Semaphore.new()
	var _announced := -1            # the host frame of the engine's next NMI (-1: none announced)

	func _init(pad_rows: Array, dev: String, reader: Callable) -> void:
		read_word = reader
		for r in pad_rows:
			rows[int(r[0])] = int(r[1]) & 0xFFFF
		device = dev

	## the word the script wants in a frame (0 outside the recording or before the first frame)
	func wanted(frame: int) -> int:
		var f := frame - LATE_FRAMES
		if f < 0:
			return 0
		return int(rows.get(f, 0))

	func use_joy(button: String) -> bool:
		match device:
			"joy":
				return true
			"mixed":
				return BUTTON_ORDER.find(button) % 2 == 1
		return false

	func event_for(button: String, pressed: bool) -> InputEvent:
		if use_joy(button):
			var j := InputEventJoypadButton.new()
			j.button_index = SCRIPT_JOY[button]
			j.device = 0
			j.pressed = pressed
			by_device["joy"] = int(by_device["joy"]) + 1
			return j
		var k := InputEventKey.new()
		k.physical_keycode = SCRIPT_KEY[button]
		k.pressed = pressed
		by_device["key"] = int(by_device["key"]) + 1
		return k

	## the word of the buttons the script holds down now
	func held_word() -> int:
		var w := 0
		for button in BUTTON_ORDER:
			if bool(held.get(button, false)):
				w |= int(SCRIPT_BIT[button])
		return w

	## send the events that make the pressed set the word `want` (caller holds the mutex; the thread is counted)
	func _apply(want: int) -> void:
		var sent := false
		var on_main := OS.get_thread_caller_id() == OS.get_main_thread_id()
		for button in BUTTON_ORDER:
			var down := (want & int(SCRIPT_BIT[button])) != 0
			if down == bool(held.get(button, false)):
				continue
			Input.parse_input_event(event_for(button, down))
			held[button] = down
			events += 1
			if on_main:
				events_main += 1
			else:
				events_off_main += 1
			if down:
				presses += 1
			else:
				releases += 1
			sent = true
		if sent:
			Input.flush_buffered_events()
			_go.post()

	## the main thread, between the frames it takes from the pipe: apply the events of the announced NMI frame
	func service() -> void:
		_mutex.lock()
		if _announced >= 0:
			services += 1
			_apply(wanted(_announced))
		_mutex.unlock()

	## the runner's pad source (the engine's thread; a caller on the main thread applies the events itself): read the
	## script's word of `frame` back from Input once the events of that frame are in place, announce `next_frame`
	func source(frame: int, next_frame: int = -1) -> int:
		var want := wanted(frame)
		var on_main := OS.get_thread_caller_id() == OS.get_main_thread_id()
		var t0 := Time.get_ticks_msec()
		var waited := false
		var got := 0
		while true:
			_mutex.lock()
			if on_main:
				_apply(want)
			if held_word() == want or Time.get_ticks_msec() - t0 > GATE_TIMEOUT_MS:
				if held_word() != want:
					gate_timeouts += 1
				asked += 1
				got = int(read_word.call())
				_announced = next_frame
				if waited:
					gate_waits += 1
				_mutex.unlock()
				break
			_mutex.unlock()
			waited = true
			while not _go.try_wait() and Time.get_ticks_msec() - t0 <= GATE_TIMEOUT_MS:
				OS.delay_msec(1)
		if got != want:
			_mutex.lock()
			mismatches += 1
			if first_mismatch.is_empty():
				first_mismatch = [frame, want, got]
			_mutex.unlock()
		return got

	func census() -> Dictionary:
		return {"mode": "scripted", "device": device, "late_frames": LATE_FRAMES, "rows": rows.size(),
				"asked": asked, "events": events, "events_main_thread": events_main,
				"events_off_main_thread": events_off_main, "presses": presses, "releases": releases,
				"gate_waits": gate_waits, "gate_timeouts": gate_timeouts, "services": services,
				"by_device": by_device, "mismatches_vs_script": mismatches, "first_mismatch": first_mismatch}
