## records_job.gd — the frame-boundary records of the recording-free run (mission port-048).
## Usage: godot --headless --path native --script res://engine/chain/records_job.gd -- JOB.json OUT.json DIR
## (native/checks/native_records.py drives it). Runs runner.gd replay_free on the JSON job with an in-process
## `on_boundary` callable (a JSON job never carries one) and writes, per boundary in call order:
##   DIR/slices.bin        the 1 KiB slices of the 128 KiB image that changed since the previous boundary
##                         (per boundary one DEFLATE blob of [slice index byte, 1024 bytes]...; the first boundary
##                         against the zero image)
##   DIR/slices.idx.jsonl  {"b": label, "off", "len", "raw", "n"}
##   DIR/native_events.jsonl  {"b": label, "events": [...]}: the native engine's own named events since the previous
##                         boundary (diagnostic only; unmapped)
extends SceneTree

const SLICE := 1024
var prev := PackedByteArray()
var fs: FileAccess
var fi: FileAccess
var fe: FileAccess
var off := 0
var nb := 0
var bad: Array = []
var last_b := -1


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if typeof(job) != TYPE_DICTIONARY:
		quit(3)
		return
	if job.has("on_boundary"):
		print("REFUSED records_job: the JSON job carries on_boundary")
		quit(2)
		return
	var od: String = args[2]
	fs = FileAccess.open(od + "/slices.bin", FileAccess.WRITE)
	fi = FileAccess.open(od + "/slices.idx.jsonl", FileAccess.WRITE)
	fe = FileAccess.open(od + "/native_events.jsonl", FileAccess.WRITE)
	if fs == null or fi == null or fe == null:
		quit(3)
		return
	prev.resize(0x20000)
	var R = load("res://engine/chain/runner.gd")
	var r = R.new()             # its own _init sees 3 user args and quits(2) on its own unattached tree
	job["on_boundary"] = Callable(self, "_bnd")
	var t0 := Time.get_ticks_msec()
	var result_code: int = r.replay_free(job, args[1])
	fs.close()
	fi.close()
	fe.close()
	print("records_job boundaries=%d bad=%d wall_ms=%d rc=%d" % [nb, bad.size(), Time.get_ticks_msec() - t0, result_code])
	for x in bad.slice(0, 10):
		print("records_job bad %s" % str(x))
	quit(result_code if bad.is_empty() else 4)


func _bnd(b: int, wram: PackedByteArray, events: Array) -> void:
	nb += 1
	if wram.size() != 0x20000:
		bad.append("b%d image of %d bytes" % [b, wram.size()])
		return
	if b <= last_b:
		bad.append("b%d after b%d" % [b, last_b])
	last_b = b
	var body := PackedByteArray()
	var n := 0
	for i in range(0x20000 / SLICE):
		var a := i * SLICE
		var s := wram.slice(a, a + SLICE)
		if s != prev.slice(a, a + SLICE):
			body.append(i)
			body.append_array(s)
			n += 1
	prev = wram
	var z := PackedByteArray()
	if body.size() > 0:
		z = body.compress(FileAccess.COMPRESSION_DEFLATE)
	fs.store_buffer(z)
	fi.store_line(JSON.stringify({"b": b, "off": off, "len": z.size(), "raw": body.size(), "n": n}))
	off += z.size()
	fe.store_line(JSON.stringify({"b": b, "events": events}))
