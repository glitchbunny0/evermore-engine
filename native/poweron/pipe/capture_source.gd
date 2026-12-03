extends RefCounted
## CaptureSource (port-049) - TEST ONLY: a record source over a capture-format-2 directory (wram.bin +
## wram.idx.jsonl, events.jsonl, summary.json), read exactly as poweron/demo/record_job.gd reads it: the events of
## record b are the rows labelled b (rows labelled before the first record go with it), the WRAM image of record b
## is the running xor of the deltas. run(push) is called in the pipe's worker thread; every record is pushed as
## [b, a private copy of the 128 KiB image, its events] in b order.
##
## Enabled only by env POWERON_DEMO_CAPTURE (the 40-demo segment reads it); the official measure refuses any run
## whose environment holds that name (native/poweron/measure.py), whatever this source reports.
##
## End of stream (the capture's rule): the last record before the soft reset's first boot-path event - the first
## event whose pc lies in the power-on path 80:8000..80:81FF (the reset entry 80:8020 through the seed draw
## 80:81C2), labelled after the first record (a capture begun at power-on labels the power-on path's own events at
## or before its first record). With no such event the stream ends at the capture's last record.

const Audit = preload("res://poweron/audit.gd")

const BOOT_LO := 0x808000
const BOOT_HI := 0x8081FF
const RULE := "the last record before the soft reset's first boot-path event (an event pc in 80:8000..80:81FF)"

var cap := ""
var error := ""
var first_b := -1
var last_b := -1
var end_b := -1
var boot_event := ""
var idx: Array = []
var evs := {}
var nev := 0
var summary := {}


## open and index the capture on the main thread (the open audit is not touched from the worker thread)
func setup(dir: String) -> String:
	cap = dir
	for n in ["summary.json", "wram.idx.jsonl", "events.jsonl", "wram.bin"]:
		Audit.log_open(cap.path_join(n), "demo capture record source (TEST ONLY, env POWERON_DEMO_CAPTURE; read)")
		if not FileAccess.file_exists(cap.path_join(n)):
			return _stop("capture-format", "%s missing" % cap.path_join(n))
	var s: Variant = JSON.parse_string(FileAccess.get_file_as_string(cap.path_join("summary.json")))
	if typeof(s) != TYPE_DICTIONARY or int(s.get("format", 0)) != 2:
		return _stop("capture-format", "%s is not capture format 2" % cap)
	summary = s
	for line in FileAccess.get_file_as_string(cap.path_join("wram.idx.jsonl")).split("\n", false):
		idx.append(JSON.parse_string(line))
	if idx.is_empty():
		return _stop("capture-format", "%s has no records" % cap)
	first_b = int(idx[0]["f"])
	last_b = int(idx[idx.size() - 1]["f"])
	var boot_at := -1
	for line in FileAccess.get_file_as_string(cap.path_join("events.jsonl")).split("\n", false):
		var e: Variant = JSON.parse_string(line)
		var lab := int(e["f"])
		if lab < first_b:
			lab = first_b
		if not evs.has(lab):
			evs[lab] = []
		evs[lab].append(e)
		nev += 1
		if boot_at < 0 and lab > first_b and e.has("pc"):
			var pc := String(e["pc"]).hex_to_int()
			if pc >= BOOT_LO and pc <= BOOT_HI:
				boot_at = lab
				boot_event = "%s %s at b%d" % [e["kind"], e["pc"], lab]
	end_b = (boot_at - 1) if boot_at > 0 else last_b
	return ""


func _stop(name: String, why: String) -> String:
	if error == "":
		error = "%s: %s" % [name, why]
	return error


## the worker-thread body: push every record through end_b, then return the end-of-stream marker
func run(push: Callable) -> Dictionary:
	if error != "":
		return {"error": "capture-source", "why": error}
	var wf := FileAccess.open(cap.path_join("wram.bin"), FileAccess.READ)
	if wf == null:
		return {"error": "capture-source", "why": "wram.bin unreadable"}
	var cur := PackedByteArray()
	var zero := PackedByteArray()
	zero.resize(1024)
	zero.fill(0)
	var pushed := -1
	for r in idx:
		var b := int(r["f"])
		if b > end_b:
			break
		wf.seek(int(r["off"]))
		var x := wf.get_buffer(int(r["len"])).decompress(0x20000, FileAccess.COMPRESSION_DEFLATE)
		if x.size() != 0x20000:
			return {"error": "capture-wram", "why": "record b%d decompresses to %d bytes" % [b, x.size()]}
		if cur.size() == 0:
			cur = x
		else:
			for c in range(128):
				var o := c * 1024
				if x.slice(o, o + 1024) != zero:
					for j in range(0, 1024, 8):
						cur.encode_s64(o + j, cur.decode_s64(o + j) ^ x.decode_s64(o + j))
		if not push.call(b, cur.duplicate(), evs.get(b, [])):
			return {"end": pushed, "reason": "pipe shut down by the consumer"}
		pushed = b
	if pushed != end_b:
		return {"error": "capture-source", "why": "end-of-stream boundary b%d never reached (last b%d)" % [end_b, pushed]}
	var why := "capture end: %s; boundary b%d (%s)" % [RULE, end_b, boot_event if boot_event != "" else
			"no boot-path event: the capture's last record"]
	return {"end": end_b, "reason": why}
