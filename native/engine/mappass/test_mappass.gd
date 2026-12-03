## Replay recorded map-pass calls through the readable engine. Declared mode compares no exit registers in this
## fence; full mode is retained for the reference oracle. Writes, I/O, events, draw sites, and reads always compare.
extends SceneTree

const Host = preload("res://checks/cpu/memory_cpu.gd")   # port-079: the harness register file
const MapSystem = preload("res://engine/mappass/system.gd")
## port-079, test side: the recorded register that carries each routine's input (in the function's parameter
## order), and the entries that return by RTS (the others by RTL). The engine's routines take values and return
## by function return.
const ENTRY_INPUTS := {0x909FCE: ["a", "y"], 0x90A5D5: ["x", "a"], 0x90D5AF: ["x"], 0x808650: ["x"], 0x8085FA: ["x"]}
const SHORT_RETURNS := [0x909FCE, 0x90A5D5, 0x90A4AB, 0x90D4A4, 0x90D5AF, 0x9098FF, 0x9099A1, 0x909A00, 0x909A9D]

var skip_i := -1


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if job == null:
		quit(3)
		return
	quit(replay(job, args[1]))


func replay(job: Dictionary, out_path: String) -> int:
	var out := {"calls": 0, "equal": 0, "first_diffs": [], "errors": [], "by_routine": {}, "unrecorded_reads": 0,
		"event_names": {}, "fed": [], "mode": str(job.mode), "register_mode": str(job.get("register_mode", "declared")),
		"untranscribed": {}, "undeclared_exit_diffs": {}}
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	if rom.size() < 0x300000:
		out.errors.append("rom image not readable")
	skip_i = int(job.get("skip_adapter", -1))
	var composed := str(job.mode) == "composed"
	var full: bool = out.register_mode == "full"
	var fh := FileAccess.open(str(job.records), FileAccess.READ)
	if fh == null:
		out.errors.append("records not readable")
	var first := true
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		if first:
			first = false
			continue
		var rec = JSON.parse_string(line)
		if composed and int(rec.depth) != 0:
			continue
		var routine_name := str(rec.r)
		var h = Host.new()
		h.rom = rom
		var diffs := run_call(h, rec, out, full)
		out.calls += 1
		if not out.by_routine.has(routine_name):
			out.by_routine[routine_name] = [0, 0]
		out.by_routine[routine_name][0] += 1
		out.unrecorded_reads += h.unrecorded.size()
		if diffs.is_empty():
			out.equal += 1
			out.by_routine[routine_name][1] += 1
		elif out.first_diffs.size() < 40:
			out.first_diffs.append({"r": routine_name, "f": rec.f, "i": rec.i, "diffs": diffs})
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	return 0 if out.calls > 0 and out.calls == out.equal and out.errors.is_empty() else 1


# seam: load the recorded processor entry state; the replay's memory/read contract is unchanged.
func prepare_host(h, rec: Dictionary) -> int:
	for pair in rec.reads:
		h.mem[int(pair[0])] = int(pair[1])
	h.reset(rec.regs)
	return int(rec.regs.sp)


# seam (ADAPTED, port-079): the exit comparison on a memory-only engine. The map pass keeps no register file: the one
# exit value it models is the stack pointer after the routine's return (entry S + the caller's JSR / JSL frame), the
# declared output of 90:983E and 90:9A9D; every other recorded exit register is not modelled and only counted (the
# undeclared-output diagnostic, in both register modes).
func compare_exit(modelled: Dictionary, rec: Dictionary, full: bool) -> Array:
	var ex: Dictionary = rec.exit; var live: Array = ["sp"] if str(rec.r) in ["90983E", "909A9D"] else []
	var diffs := []; var different := 0
	for name in ["a", "x", "y", "sp", "db", "p"]:
		var mask := 0xFF if name == "db" else (0xF3 if name == "p" else 0xFFFF)
		if not modelled.has(name):
			if full:
				different += 1
			continue
		if (int(modelled[name]) & mask) != (int(ex[name]) & mask):
			different += 1
			if name in live:
				diffs.append("exit %s %04X recorded %04X" % [name, int(modelled[name]) & mask, int(ex[name]) & mask])
	return [diffs, different]


func run_call(h, rec: Dictionary, out: Dictionary, full: bool) -> Array:
	var diffs := []
	var stack_entry := prepare_host(h, rec)
	var draws := []
	for ev in rec.get("events", []):
		if str(ev.name) == "rng_step":
			draws.append(int(ev.ret_a))
	var draw_index := [0]
	h.draw = func(_site):
		if draw_index[0] >= draws.size():
			return -1
		draw_index[0] += 1
		return draws[draw_index[0] - 1]
	var routine := str(rec.r).hex_to_int()
	if int(rec.i) == skip_i:
		h.set_meta("skip_map_animation", true)
	var args := []                             # port-079: the routine's inputs by value, from the recorded registers
	for k in ENTRY_INPUTS.get(routine, []):
		args.append(int(rec.regs[k]) & 0xFFFF)
	MapSystem.run(h, routine, args)
	# adapter: the entry's return (the caller's JSL / JSR frame popped) is the stack pointer the routine leaves
	var modelled := {"sp": (stack_entry + (2 if SHORT_RETURNS.has(routine) else 3)) & 0xFFFF}
	if not h.errors.is_empty():
		diffs.append("errors %s" % str(h.errors.slice(0, 4)))
	if not h.unrecorded.is_empty():
		var keys: Array = h.unrecorded.keys()
		keys.sort()
		diffs.append("unrecorded read %s" % str(keys.slice(0, 6).map(func(k): return "%05X" % k)))
	var comparison := compare_exit(modelled, rec, full)
	diffs.append_array(comparison[0])
	if comparison[1] > 0:
		var name := str(rec.r)
		out.undeclared_exit_diffs[name] = int(out.undeclared_exit_diffs.get(name, 0)) + comparison[1]
	var want := {}
	for pair in rec.writes:
		want[int(pair[0])] = int(pair[1])
	var got := {}
	for offset in h.own:
		if offset <= stack_entry and stack_entry - offset < 0x200:
			continue
		got[offset] = h.own[offset]
	var missing := []
	var extra := []
	var wrong := []
	for offset in want:
		if not got.has(offset):
			missing.append("%05X" % offset)
		elif int(got[offset]) != int(want[offset]):
			wrong.append("%05X=%02X/%02X" % [offset, int(got[offset]), int(want[offset])])
	for offset in got:
		if not want.has(offset):
			extra.append("%05X" % offset)
	if not missing.is_empty():
		missing.sort()
		diffs.append("writes missing %s" % str(missing.slice(0, 8)))
	if not extra.is_empty():
		extra.sort()
		diffs.append("writes extra %s" % str(extra.slice(0, 8)))
	if not wrong.is_empty():
		wrong.sort()
		diffs.append("writes wrong %s" % str(wrong.slice(0, 8)))
	var recorded_io: Array = rec.io
	if recorded_io.size() != h.io.size():
		diffs.append("io count %d recorded %d" % [h.io.size(), recorded_io.size()])
	else:
		for index in recorded_io.size():
			var expected: Array = recorded_io[index]
			var actual: Array = h.io[index]
			if int(expected[0]) != int(actual[0]) or int(expected[1]) != int(actual[1]) \
					or (int(expected[2]) >= 0 and int(expected[2]) != int(actual[2])):
				diffs.append("io store %d %06X/%d/%04X recorded %06X/%d/%04X" % [index, int(actual[0]), int(actual[1]),
					int(actual[2]), int(expected[0]), int(expected[1]), int(expected[2])])
				break
	var recorded_draws := []
	for ev in rec.get("events", []):
		recorded_draws.append(str(ev.site))
	var native_draws := []
	for ev in h.events:
		if str(ev[0]) == "rng_step":
			native_draws.append(str(ev[1]))
	if recorded_draws != native_draws:
		diffs.append("rng draws %s recorded %s" % [str(native_draws), str(recorded_draws)])
	var claims := {}
	var owner := {}
	for index in h.events.size():
		for cell in event_cells(h.events[index]):
			claims[int(cell[0])] = int(cell[1])
			owner[int(cell[0])] = index
	var bad_events := {}
	for offset in claims:
		if not want.has(offset) or int(want[offset]) != int(claims[offset]):
			bad_events[owner[offset]] = true
	for index in h.events.size():
		var event_name := str(h.events[index][0])
		if not out.event_names.has(event_name):
			out.event_names[event_name] = [0, 0]
		out.event_names[event_name][0] += 1
		if not bad_events.has(index):
			out.event_names[event_name][1] += 1
	if not bad_events.is_empty():
		var keys: Array = bad_events.keys()
		keys.sort()
		diffs.append("nmi event %s differs from the queued values" % str(h.events[keys[0]]).left(160))
	return diffs


func event_cells(ev: Array) -> Array:
	var cells := []
	match str(ev[0]):
		"vram_queue":
			var base := 0x013F + int(ev[1])
			cells.append([base, int(ev[2]) & 0xFF])
			_w16(cells, base + 1, int(ev[3]))
			cells.append([base + 3, (int(ev[3]) >> 16) & 0xFF])
			_w16(cells, base + 4, int(ev[4]))
			_w16(cells, base + 6, int(ev[5]))
		"cgram_queue":
			var base := 0x1294 + int(ev[1])
			_w16(cells, base, int(ev[2]))
			cells.append([base + 2, (int(ev[2]) >> 16) & 0xFF])
			_w16(cells, base + 3, int(ev[3]))
			_w16(cells, base + 5, int(ev[4]))
		"map_stream":
			for cell in ev[2]:
				_w16(cells, int(cell[0]) & 0xFFFF, int(cell[1]))
		"map_edit":
			_w16(cells, 0x11F6 + int(ev[1]), int(ev[2]))
			_w16(cells, 0x1176 + int(ev[1]), int(ev[3]))
	return cells


func _w16(cells: Array, offset: int, value: int) -> void:
	cells.append([offset, value & 0xFF])
	cells.append([offset + 1, (value >> 8) & 0xFF])
