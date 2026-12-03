extends Node
## replay.gd — the browser check's replay scene (native/audio/web, port-117).
##
## Runs INSIDE a private web export (webchip.py bakes this scene, the extension, the true IPL and one chip capture
## into the export's data; nothing cartridge-derived ever lands in a repo). It is audio/chipref/chipref_replay.cpp's
## replay driven through the SAME SoeAudio GDExtension the port uses, in the browser:
##
##   power    the true 64 IPL bytes, zero APU RAM, the DSP's fast batching mode (the oracle's) — set_dsp_fast(1)
##            before power, exactly as the desktop replay;
##   landing  each recorded write (a `w` row of the capture, WITH its value in the baked schedule) lands at the
##            boundary where completed == max(N, 1) - 1 (the port-081 landing law: the write of instruction N
##            latches at the boundary BEFORE instruction max(N, 1));
##   running  whole instruction stretches between landings (one run_bounded call per stretch, the stall guard of
##            audio/host at SAMPLE_LIMIT), never one call per instruction;
##   points   at every comparison point (`p` row) one line with the frame, the completed count and the md5 of the
##            deciding pair — APU RAM 64 KiB (spcram) + the 128 DSP registers (dspregs), the bytes
##            audio/chipref/chipref_compare.py decides on;
##   the tap  armed BEFORE power, drained as the run goes (tap_push into a live AudioStreamGeneratorPlayback —
##            the sound is the live chip's output) and hashed: the raw dump the tap itself writes (every pair,
##            int16 L,R little-endian) is md5'd through the last point's pair count, and the pair count at every
##            point's index (pushed + pending: what left toward the generator plus what waits; a dropped pair
##            never leaves) is printed at the end.
##
## The judge (webchip.py) recomputes every one of these numbers from the capture's own points.bin / samples.bin
## and prints the web-chip summary line. Test switches (off unless the baked config names them; webchip.py prints
## its test-switch line first): flip=<i> (the i-th recorded write, counted from 0, delivered with its low bit
## flipped) and tap_drop=<i> (the extension's tap_test: tap pair i is taken but never pushed).
##
## Output lines (console; the driver stops at the terminal ones):
##   webchip scene up writes=<w> points=<p> test=<...>
##   webchip point frame=<f> completed=<c> md5=<hex>          (one per comparison point)
##   webchip tap-counts part=<k>/<n> counts=<c,c,...>         (the per-point pair counts, chunked)
##   webchip tap points=<p> pairs=<n> md5=<hex>               (all pairs through the last point)
##   webchip done points=<p> completed=<c> instructions=<i> run_ms=<ms> pushed=<pushed> pending=<pending>
##   webchip stopped rc=<rc> pc=<hex> completed=<c> points=<p>   (the stall guard fired)
##   webchip REFUSED <reason> | webchip error <what>              (terminal)
const SAMPLE_LIMIT := 256          # DSP samples one instruction may produce before the guard ends it
const RAM_SIZE := 65536
const COUNT_CHUNK := 512
const MAX_PUSH := 1 << 30
const SCHEDULE_HEADER := "webchip-replay 1"

var chip = null
var pb: AudioStreamGeneratorPlayback = null
var write_n := PackedInt64Array()      # recorded write positions N, in order
var write_port := PackedInt64Array()
var write_value := PackedInt64Array()
var point_frame := PackedInt64Array()
var point_done := PackedInt64Array()
var counts := PackedInt64Array()       # the tap's pair count at every point's index
var flip_at := -1
var tap_drop_at := -1
var test_text := "none"
var dump_path := ""
var completed := 0


func _ready() -> void:
	var t0 := Time.get_ticks_msec()
	var why := _read_config("res://data/config.txt")
	if why != "":
		_fail("config " + why)
		return
	why = _read_schedule("res://data/schedule.txt")
	if why != "":
		_fail("schedule " + why)
		return
	var ipl := FileAccess.get_file_as_bytes("res://data/ipl.rom")
	if ipl.size() != 64:
		_fail("ipl: %d bytes, not 64" % ipl.size())
		return
	var read_ms := Time.get_ticks_msec() - t0
	var Loader = load("res://audio/loader.gd")
	var got: Dictionary = Loader.load_chip()
	if got.chip == null:
		_fail("loader: " + str(got.reason))
		return
	chip = got.chip
	var player := AudioStreamPlayer.new()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = 32000.0
	# a buffer big enough for the WHOLE tap (the 6581-frame horizon makes ~4.22M pairs; 140 s at 32000 Hz holds
	# 4.48M): every pair the chip makes leaves through tap_push (the audible path), so the per-point count
	# (pushed + pending) is the exact pair count at that point and a dropped pair shows up as the off-by-one
	gen.buffer_length = 140.0
	player.stream = gen
	add_child(player)
	player.play()
	pb = player.get_stream_playback()
	# the tap, armed before power; the dump file keeps every pair the chip makes
	chip.set_dsp_fast(1)
	chip.tap_arm(true)
	dump_path = ProjectSettings.globalize_path("user://webchip-tap.raw")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://"))
	if chip.tap_dump(dump_path) != 0:
		_fail("tap dump not writable (%s)" % dump_path)
		return
	if tap_drop_at >= 0:
		chip.tap_test(tap_drop_at, false)
	var ram := PackedByteArray()
	ram.resize(RAM_SIZE)
	chip.power(ipl, ram)
	print("webchip scene up writes=%d points=%d test=%s" % [write_n.size(), point_done.size(), test_text])
	var run_ms := 0
	var stopped := false
	var pi := 0
	var wi := 0
	var steps := 0
	var last_drain := -1000000
	while pi < point_done.size():
		# the comparison point(s) at this boundary, taken before the writes landing there
		while pi < point_done.size() and point_done[pi] == completed:
			_record_point(pi)
			pi += 1
		if pi >= point_done.size():
			break
		# the writes delivered AT this boundary (the landing law: the write of instruction N is delivered when
		# completed == max(N, 1) - 1, after the point at that boundary, before instruction max(N, 1) runs)
		while wi < write_n.size() and _land(wi) == completed:
			var value := int(write_value[wi])
			if wi == flip_at:
				value ^= 0x01
			chip.port_write(int(write_port[wi]), value)
			wi += 1
		if wi < write_n.size() and _land(wi) < completed:
			_fail("write %d missed its instruction (schedule not in stream order)" % wi)
			stopped = true
			break
		# the whole stretch to the next event boundary (a point or a landing), never one call per instruction
		var target := int(point_done[pi])
		if wi < write_n.size():
			target = mini(target, _land(wi))
		var rc: int = chip.run_bounded(target - completed, SAMPLE_LIMIT)
		if rc != 0:
			print("webchip stopped rc=%d pc=%04X completed=%d points=%d" % [rc, chip.stall_pc(), completed, pi])
			stopped = true
			break
		completed = target
		steps += 1
		# the audible path, throttled (a tap_push per stretch would cost more than the chip itself). The run never
		# waits on the generator: the FIFO holds what the playback has not taken yet, so the per-point count
		# (pushed + pending) is exact either way — a yield per point would cost far more than the chip itself.
		if pi % 16 == 0 or steps - last_drain >= 200:
			_drain()
			last_drain = steps
	if not stopped:
		var t_end := Time.get_ticks_msec()
		_finish(t0)
		print("webchip times read_ms=%d loop_ms=%d finish_ms=%d" % [read_ms, t_end - t0 - read_ms,
				Time.get_ticks_msec() - t_end])
	get_tree().quit(0)


## the boundary (completed count) the i-th recorded write lands at: max(N, 1) - 1
func _land(i: int) -> int:
	return maxi(int(write_n[i]), 1) - 1


func _record_point(k: int) -> void:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(chip.spcram())
	ctx.update(chip.dspregs())
	print("webchip point frame=%d completed=%d md5=%s" % [point_frame[k], point_done[k], ctx.finish().hex_encode()])
	counts.append(int(chip.tap_pushed()) + int(chip.tap_pending()))


## the audible path: as much of the tap as the generator has room for, oldest first
func _drain() -> void:
	if pb != null:
		chip.tap_push(pb, MAX_PUSH)


func _finish(t0: int) -> void:
	chip.tap_dump("")   # close + flush the dump
	var pairs := int(counts[counts.size() - 1]) if counts.size() > 0 else 0
	var md5 := ""
	var dump := FileAccess.get_file_as_bytes(dump_path)
	if dump.size() >= 4 * pairs:
		var ctx := HashingContext.new()
		ctx.start(HashingContext.HASH_MD5)
		ctx.update(dump.slice(0, 4 * pairs))
		md5 = ctx.finish().hex_encode()
	else:
		_fail("tap dump short: %d bytes for %d pairs" % [dump.size(), pairs])
		return
	var parts := int(ceil(float(counts.size()) / COUNT_CHUNK))
	for j in range(parts):
		var from := j * COUNT_CHUNK
		var to := mini(from + COUNT_CHUNK, counts.size())
		var row := ""
		for k in range(from, to):
			row += ("," if k > from else "") + str(counts[k])
		print("webchip tap-counts part=%d/%d counts=%s" % [j + 1, parts, row])
	print("webchip tap points=%d pairs=%d md5=%s" % [counts.size(), pairs, md5])
	print("webchip done points=%d completed=%d instructions=%d run_ms=%d pushed=%d pending=%d" % [
		counts.size(), completed, chip.instruction_count(), Time.get_ticks_msec() - t0,
		chip.tap_pushed(), chip.tap_pending()])


func _fail(reason: String) -> void:
	print("webchip REFUSED " + reason)
	get_tree().quit(0)


func _read_config(path: String) -> String:
	if not FileAccess.file_exists(path):
		return "missing: " + path
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var kv := line.split("=")
		if kv.size() != 2:
			return "unreadable: " + line
		match kv[0]:
			"flip":
				flip_at = int(kv[1])
			"tap_drop":
				tap_drop_at = int(kv[1])
			_:
				return "unknown: " + line
	if flip_at >= 0 or tap_drop_at >= 0:
		var parts: Array = []
		if flip_at >= 0:
			parts.append("flip=%d" % flip_at)
		if tap_drop_at >= 0:
			parts.append("tap_drop=%d" % tap_drop_at)
		test_text = ",".join(parts)
	return ""


func _read_schedule(path: String) -> String:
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
				if t.size() != 5 or not t[2].is_valid_int() or not t[3].is_valid_int() or not t[4].is_valid_int():
					return "bad write row %d" % k
				write_n.append(int(t[2]))
				write_port.append(int(t[3]))
				write_value.append(int(t[4]))
			"p":
				if t.size() != 3 or not t[2].is_valid_int():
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
	for k in range(1, write_n.size()):
		if write_n[k] < write_n[k - 1]:
			return "write positions out of order at %d" % k
	for k in range(1, point_done.size()):
		if point_done[k] < point_done[k - 1]:
			return "points out of order at %d" % k
	return ""
