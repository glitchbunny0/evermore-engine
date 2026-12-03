## test_palette.gd — headless job runner and self-tests for native/engine/palette (mission port-012).
##
## usage: godot --headless --path native --script res://engine/palette/test_palette.gd -- JOB.json OUT.json
##
## JOB.json keys:
##   resource     path of the palette resource (title_palette.json, written by native/importer/title_palette.py)
##   events       [[frame, slot, name, args], ...] the director's event rows (mission 09's native VM run);
##                only palette_fade and thread_spawn are consumed, every other name is ignored
##   pass_flags   [[entry, exit], ...] the draw's pass flags: the frames each VM pass entered and exited on
##   from_frame   the frame the module opens at (the state the resource's init law places)
##   to_frame     the last frame to run
##   sweep        optional: build the blend sweep (every factor value over every window word) and the delta
##                grid for the independent second method
## OUT.json keys: selftests, cgram [[frame, [127 words]]...], sweep {blend: {...}, deltas: [...]}.
extends SceneTree

const PaletteScript = preload("res://engine/palette/palette.gd")

const TARGET := 1024            # the title events' target colour word
const DELTA_GRID := [[1, 0, 0], [0, -1, 0], [0, 0, 40], [31, 0, 0], [0, 63, 0], [0, 0, 16000], [-5, -5, -5]]


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: -- JOB.json OUT.json")
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var out := {"selftests": _selftests()}
	if typeof(job) != TYPE_DICTIONARY:
		out["error"] = "job unreadable"
		_write(args[1], out)
		quit(2)
		return
	_run_job(job, out)
	_write(args[1], out)
	quit(0)


func _run_job(job: Dictionary, out: Dictionary) -> void:
	var pal = PaletteScript.new()
	var why: String = pal.load_resource(str(job.resource))
	if why != "":
		out["error"] = "resource refused: " + why
		return
	var from_f := int(job.get("from_frame", 0))
	pal.open_at(from_f - 1)   # the loop's first end_pass completes from_frame
	var pass_by_entry := {}
	for pf in job.get("pass_flags", []):
		pass_by_entry[int(pf[0])] = int(pf[1])
	var events_by_frame := {}
	for ev in job.get("events", []):
		var f := int(ev[0])
		if not events_by_frame.has(f):
			events_by_frame[f] = []
		events_by_frame[f].append(ev)
	var rows := [[from_f, _words127(pal)]]
	var to_f := int(job.get("to_frame", from_f))
	for f in range(from_f, to_f + 1):
		if pass_by_entry.has(f):
			pal.set_pass(f, int(pass_by_entry[f]))
		for ev in events_by_frame.get(f, []):
			pal.on_event(str(ev[2]), ev[3])
		pal.end_pass()
		rows.append([f, _words127(pal)])
	out["cgram"] = rows
	if job.get("sweep", false):
		out["sweep"] = _sweep(pal)


func _words127(pal) -> Array:
	var full: PackedInt32Array = pal.cgram_words()
	var rows := []
	for k in range(127):
		rows.append(full[129 + k])
	return rows


func _sweep(pal) -> Dictionary:
	var blend := {}
	var words: PackedInt32Array = pal.window_words
	for factor in range(0, 261):
		var row := []
		for k in range(words.size()):
			row.append(PaletteScript.blend_word(words[k], TARGET, factor))
		blend[str(factor)] = row
	var deltas := []
	for k in range(words.size()):
		for g in DELTA_GRID:
			var w: int = words[k]
			deltas.append([w, g[0], g[1], g[2], PaletteScript.apply_deltas(w, g[0], g[1], g[2])])
	return {"target": TARGET, "blend": blend, "deltas": deltas}


func _write(path: String, out: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()


# ---- self-tests: a synthetic resource, no ROM bytes --
func _synthetic() -> Dictionary:
	var words := []
	for k in range(127):
		words.append((0x0400 if k < 64 else (0x7FFF - k)))
	var load_words := []
	for i in range(15):
		load_words.append(0x1234 if i % 2 == 0 else 0x0000)
	return {
		"schema": "title-palette/1",
		"window": {"src_base": 0x7E6187, "dest_base": 0x7E65F1, "offset": 258, "words": 127,
			"cgram_first_word": 129},
		"fill": {"site": 0x808000, "byte": 0},
		"pieces": [],
		"window_words": words,
		"loads": [{"spawn_arg": 7, "from_byte": 160, "to_byte": 190, "words": load_words}],
		"init": {"black_offsets": [64, 65, 94]},
		"pins": {},
		"counts": {"window_words": 127, "pieces": 0, "loads": 1, "black_words": 3},
	}


func _selftests() -> Array:
	var rows := []
	# blend edges: factor 0 copies, factor 0x100 takes the target, mid factors floor per channel
	rows.append(["blend_zero_copies", PaletteScript.blend_word(0x7FFF, 1024, 0) == 0x7FFF])
	rows.append(["blend_full_target", PaletteScript.blend_word(0x7FFF, 1024, 0x100) == 1024])
	rows.append(["blend_mid_channel", PaletteScript.blend_word(0x001F, 0, 0x80) == 0x000F])
	rows.append(["blend_mid_green", PaletteScript.blend_word(0x03E0, 0, 0x80) == 0x01E0])
	rows.append(["blend_mid_blue", PaletteScript.blend_word(0x7C00, 0, 0x80) == 0x3C00])
	# delta clamps: negative to zero, below the limit keeps, at or above the limit takes the ceiling
	rows.append(["delta_negative_zero", PaletteScript.apply_deltas(0, -1, 0, 0) == 0])
	rows.append(["delta_below_keeps", PaletteScript.apply_deltas(4, 3, 0, 0) == 7])
	rows.append(["delta_ceiling_red", PaletteScript.apply_deltas(30, 5, 0, 0) == 31])
	rows.append(["delta_ceiling_green", PaletteScript.apply_deltas(0x03C0, 0, 64, 0) == 0x03E0])
	rows.append(["delta_ceiling_blue", PaletteScript.apply_deltas(0x7C00, 0, 0, 20000) == 0x7C00])
	rows.append(["delta_keeps_other_fields", PaletteScript.apply_deltas(0x7C00, 1, 0, 0) == 0x7C01])
	# the module: init places the window words and the black set, an unknown event is ignored
	var pal = PaletteScript.new()
	var why: String = pal.load_dictionary(_synthetic())
	rows.append(["load_ok", why == "" and pal.cgram_words()[129] == 0x0400 and pal.cgram_words()[129 + 64] == 0])
	rows.append(["load_bad_schema", pal.load_dictionary({"schema": "nope"}) != ""])
	pal.on_event("object_gate_pass", [1, 2, 3])
	pal.set_pass(10, 10)
	pal.end_pass()
	rows.append(["unknown_event_ignored", pal.cgram_words()[129] == 0x0400])
	# a fade at entry 10, exit 10: lands in the state after 11, ships at the state after 12
	pal.open_at(10)
	pal.on_event("palette_fade", [0, 0, 0, 0x80, 1024, 129, 127])
	pal.end_pass()
	var landed: int = pal.cgram_words()[129 + 1]
	rows.append(["fade_not_landed_same_frame", landed == 0x0400])
	pal.end_pass()
	rows.append(["fade_landed_next", pal.cgram_words()[129 + 1] == PaletteScript.blend_word(0x0400, 1024, 0x80)])
	pal.end_pass()
	rows.append(["fade_shipped_exit_plus_2", pal.cgram_words()[129 + 1] == PaletteScript.blend_word(0x0400, 1024, 0x80)])
	# a straddled pass (entry 20, exit 21) ships one frame later: at the state after 23
	pal.open_at(20)
	pal.set_pass(20, 21)
	pal.on_event("palette_fade", [0, 0, 0, 0x40, 1024, 129, 127])
	pal.end_pass()   # frame 21: landed, not shipped
	pal.end_pass()   # frame 22: still not shipped
	rows.append(["straddle_landed_not_shipped", pal.cgram_words()[129 + 2] == 0x0400])
	pal.end_pass()   # frame 23: shipped
	rows.append(["straddle_shipped_exit_plus_2", pal.cgram_words()[129 + 2]
		== PaletteScript.blend_word(0x0400, 1024, 0x40)])
	# a thread load: spawn at 30 refreshes the source at 31 and ships CGRAM at 32
	pal.load_dictionary(_synthetic())
	pal.open_at(30)
	pal.set_pass(30, 30)
	pal.on_event("thread_spawn", [7, 0, 10492, "call"])
	pal.end_pass()   # 31: source refreshed
	rows.append(["thread_load_not_shipped_early",
		pal.cgram_words()[129 + 80] == 0x7FFF - 80])
	pal.end_pass()   # 32: shipped
	rows.append(["thread_load_shipped", pal.cgram_words()[129 + 80] == 0x1234])
	return rows
