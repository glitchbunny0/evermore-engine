extends SceneTree
## test_pad_input.gd — port-101: pad_input.gd on synthetic input only (no ROM, no tape, no cartridge value).
##   godot --headless --path native --script res://play/test_pad_input.gd
## Prints `ok <name>` / `FAIL <name>: ...` per check and `test_pad_input PASS|FAIL n=<checks>`; exit 0 on PASS.

const PadInput = preload("res://play/pad_input.gd")
const Nmi = preload("res://engine/chain/nmi.gd")
const ChainRunner = preload("res://engine/chain/runner.gd")

var n := 0
var bad := 0


func check(name: String, cond: bool, why: String = "") -> void:
	n += 1
	if cond:
		print("ok %s" % name)
	else:
		bad += 1
		print("FAIL %s: %s" % [name, why])


func key_event(button: String, pressed: bool) -> InputEventKey:
	var k := InputEventKey.new()
	k.physical_keycode = PadInput.KEY[button]
	k.pressed = pressed
	return k


func joy_event(button: String, pressed: bool) -> InputEventJoypadButton:
	var j := InputEventJoypadButton.new()
	j.button_index = PadInput.JOY[button]
	j.device = 0
	j.pressed = pressed
	return j


func send(ev: InputEvent) -> void:
	Input.parse_input_event(ev)
	Input.flush_buffered_events()


func hx(v: int) -> String:
	return "%04X" % v


func _init() -> void:
	PadInput.install()
	PadInput.install()      # idempotent
	check("tables: BIT equals the engine's button table", PadInput.BIT == Nmi.BUTTON, str(PadInput.BIT))
	check("tables: the script's bit table equals BIT", PadInput.Scripted.SCRIPT_BIT == PadInput.BIT)
	check("tables: the script's keys equal the default keys", PadInput.Scripted.SCRIPT_KEY == PadInput.KEY)
	check("tables: the script's joypad buttons equal the default joypad binding", PadInput.Scripted.SCRIPT_JOY == PadInput.JOY)
	var keys := {}
	var joys := {}
	for b in PadInput.BIT:
		keys[PadInput.KEY[b]] = true
		joys[PadInput.JOY[b]] = true
	check("tables: 12 distinct keys and 12 distinct joypad buttons", keys.size() == 12 and joys.size() == 12)
	check("install: 12 actions", PadInput.BIT.size() == 12 and InputMap.has_action("snes_B") and InputMap.has_action("snes_R"))
	check("idle: word 0", PadInput.word() == 0)

	# every button alone by its key, then by its joypad button: the word is its bit and nothing else
	for b in PadInput.BIT:
		send(key_event(b, true))
		check("key %s alone" % b, PadInput.word() == int(PadInput.BIT[b]), "word %s" % hx(PadInput.word()))
		send(key_event(b, false))
		check("key %s released" % b, PadInput.word() == 0, "word %s" % hx(PadInput.word()))
		send(joy_event(b, true))
		check("joypad %s alone" % b, PadInput.word() == int(PadInput.BIT[b]), "word %s" % hx(PadInput.word()))
		send(joy_event(b, false))
		check("joypad %s released" % b, PadInput.word() == 0, "word %s" % hx(PadInput.word()))

	# combinations, opposites pass as the hardware passes them
	send(key_event("Left", true))
	send(key_event("Right", true))
	check("Left+Right both pass", PadInput.word() == 0x0300, hx(PadInput.word()))
	send(key_event("Up", true))
	send(key_event("Down", true))
	check("all four directions pass", PadInput.word() == 0x0F00, hx(PadInput.word()))
	for b in ["Left", "Right", "Up", "Down"]:
		send(key_event(b, false))
	check("released to 0", PadInput.word() == 0)
	send(key_event("B", true))
	send(joy_event("A", true))
	check("key B + joypad A", PadInput.word() == 0x8080, hx(PadInput.word()))
	send(key_event("B", false))
	send(joy_event("A", false))
	check("live() ignores the frame", PadInput.live(123) == PadInput.word())

	# the scripted source: a synthetic recording [frame, word]
	var rows := [[3, 0x1000], [4, 0x1000], [6, 0x8100], [9, 0x0300], [10, 0x0FFF & 0x0F00], [12, 0x00F0]]
	for dev in ["key", "joy", "mixed"]:
		var sc := PadInput.scripted(rows, dev)
		var want := {}
		for r in rows:
			want[int(r[0])] = int(r[1])
		var seen := true
		var first := ""
		for f in range(0, 16):
			var got := sc.source(f)
			var w := int(want.get(f, 0))
			if got != w and seen:
				seen = false
				first = "frame %d wanted %s got %s" % [f, hx(w), hx(got)]
		check("scripted %s: every frame's word equals the recording" % dev, seen, first)
		check("scripted %s: no mismatch counted" % dev, sc.mismatches == 0)
		check("scripted %s: presses = releases (all released at the end)" % dev, sc.presses == sc.releases and PadInput.word() == 0,
				"presses %d releases %d" % [sc.presses, sc.releases])
		check("scripted %s: events went through the device named" % dev, int(sc.by_device["joy" if dev == "joy" else "key"]) > 0
				and (dev != "key" or int(sc.by_device["joy"]) == 0) and (dev != "joy" or int(sc.by_device["key"]) == 0),
				str(sc.by_device))
	# a frame asked twice or out of order is a state set, not a replay of events
	var sc2 := PadInput.scripted([[5, 0x4000]], "key")
	check("scripted: frame -1 reads 0", sc2.source(-1) == 0)
	check("scripted: frame 5 reads Y", sc2.source(5) == 0x4000)
	var ev_before := sc2.events
	check("scripted: the same frame again reads Y and sends nothing", sc2.source(5) == 0x4000 and sc2.events == ev_before)
	check("scripted: frame 6 releases", sc2.source(6) == 0)

	# the engine's thread asks, the main thread serves: events parsed and flushed on the main thread only
	var sc3 := PadInput.scripted([[1, 0x8000], [2, 0x4000], [3, 0x1000], [5, 0x0800]], "key")
	var out: Array = []
	var t := Thread.new()
	t.start(func():
		for f in range(0, 8):
			out.append(sc3.source(f, f + 1)))
	var t0 := Time.get_ticks_msec()
	while t.is_alive() and Time.get_ticks_msec() - t0 < 20000:
		sc3.service()
		OS.delay_msec(1)
	t.wait_to_finish()
	check("scripted: engine thread reads every word, the main thread serves", out == [0, 0x8000, 0x4000, 0x1000, 0, 0x0800, 0, 0], str(out.map(hx)))
	check("scripted: all %d events on the main thread, none off it" % sc3.events,
			sc3.events == 8 and sc3.events_main == sc3.events and sc3.events_off_main == 0,
			"events %d main %d off %d" % [sc3.events, sc3.events_main, sc3.events_off_main])
	check("scripted: no gate timeout, no mismatch", sc3.gate_timeouts == 0 and sc3.mismatches == 0)
	# the runner's pad source: a source wins over the tape rows; no source = the tape rows, unchanged
	var r := ChainRunner.new()
	r.host = Node.new()
	r.pad_rows = {7: 0x0800}
	r.pad_nmi_frames = [[1, 1]]
	ChainRunner.pad_source = Callable()
	var tape_words: Array = []
	for i in 10:
		tape_words.append(r.nmi_input())
	check("runner without a source: the tape rows (frame 7 = Up)", tape_words == [0, 0, 0, 0, 0, 0, 0x0800, 0, 0, 0], str(tape_words))
	var r2 := ChainRunner.new()
	r2.host = Node.new()
	r2.pad_rows = {7: 0x0800}
	r2.pad_nmi_frames = [[1, 1]]
	ChainRunner.pad_source = func(frame: int, _next: int) -> int: return 0x1000 if frame == 3 else 0
	var src_words: Array = []
	for i in 10:
		src_words.append(r2.nmi_input())
	ChainRunner.pad_source = Callable()
	check("runner with a source: the source's words (frame 3 = Start), the tape rows unread", src_words == [0, 0, 0x1000, 0, 0, 0, 0, 0, 0, 0], str(src_words))
	check("runner with a source: pad_last is the word read", r2.pad_last == 0)

	print("test_pad_input %s n=%d bad=%d" % ["PASS" if bad == 0 else "FAIL", n, bad])
	quit(0 if bad == 0 else 1)
