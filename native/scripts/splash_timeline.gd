extends SceneTree

## M502 splash timeline — the engine side (native component).
##
## Computes the per-frame splash display state table from the NATIVE
## timeline resource the importer wrote (splash_timeline.json): the 15
## parameters, the two table windows, the four capture-sourced anchors
## (T_LOADS, LAG, PLAG, blank end = loop end + 3). Per frame the timeline
## holds the display state (INIDISP on/blank, BG1/BG2 h/v scroll, CGRAM
## words 2 and 3 as red levels) — the law of the lead spike
## spikes/05-timeline-law/s05.py, ported natively, parameter names kept.
##
## This script reads no ROM, no capture and no oracle file at run time:
## the only file it opens is the generated resource. The resource
## directory is generated (gitignored); override it with SPLASH_GEN_DIR.
## The rows go out as JSON at SPLASH_TIMELINE_OUT. The run-time file-open
## audit is listed in the output (no SNES-layout image may appear).

const GEN_DIR_ENV := "SPLASH_GEN_DIR"
const OUT_ENV := "SPLASH_TIMELINE_OUT"
const HI := 460

## run-time file-open audit: every file this component opens is listed here
var _opened: Array = []


func _audit_open(path: String, purpose: String) -> void:
	_opened.append({"path": path, "purpose": purpose})


func _fail(msg: String) -> void:
	push_error(msg)
	quit(1)


func _load_json(path: String) -> Dictionary:
	_audit_open(path, "native timeline resource json")
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		_fail("missing native resource: " + path)
		return {}
	var data: Variant = JSON.parse_string(txt)
	if data == null or not (data is Dictionary):
		_fail("bad resource json: " + path)
		return {}
	return data


## two's-complement 16-bit view (the s16 of the law)
func s16(v: int) -> int:
	return v - 0x10000 if (v & 0x8000) != 0 else v


## The timeline law (lead s05.py law(), verbatim shape): iteration frame ->
## shadow/palette values after that frame's work. A shadow write in
## iteration frame k is presented at k + LAG; a direct CGRAM write at
## k + PLAG. The table read is word(base + x): x steps +4 masked $3F,
## so each window is 32 words from its table base.
func law(prm: Dictionary, t1: Array, t2: Array, t_loads: int, lag: int) -> Dictionary:
	var m := 0xFFFF
	var ev := {}
	var h1: int = int(prm["h1_init"])
	var v1: int = int(prm["v1_init"])
	var h2: int = int(prm["h2_init"])
	var v2: int = int(prm["v2_init"])
	var sh := {"bg1h": h1, "bg1v": v1, "bg2h": h2, "bg2v": v2,
			"ini": int(prm["inidisp_on"]) & 0xFF, "w2": 0, "w3": 0}
	var k: int = t_loads
	ev[k] = sh.duplicate()
	k += int(prm["wait_n"])          # wait loop: n frame waits
	var x := 0
	var c: int = int(prm["ctr_init"])
	while true:
		h1 = (h1 - int(prm["h_step"])) & m
		sh["bg1h"] = (h1 + int(t1[x >> 1])) & m
		v1 = (v1 + int(prm["v_step"])) & m
		sh["bg1v"] = v1
		h2 = (h2 - int(prm["h_step"])) & m
		sh["bg2h"] = (h2 + int(t2[x >> 1])) & m
		v2 = (v2 + int(prm["v_step"])) & m
		sh["bg2v"] = v2
		x = (x + int(prm["x_step"])) & int(prm["x_mask"])
		ev[k] = sh.duplicate()       # shadows written in this iteration frame
		k += 1                       # jsl wait-frame
		var a: int = c
		var val: Variant = null
		if s16((a - int(prm["fade_in_end"])) & m) < 0:   # cmp ; bpl -> out
			a = (a + 1) & m
			c = a
			val = null if (a & 0x8000) != 0 else a
		else:
			c = (c + 1) & m
			if s16((a - int(prm["fade_out_end"])) & m) >= 0:
				val = null
			else:
				a = (a - 1) & m
				a = a ^ m
				a = (a + int(prm["fade_out_base"])) & m
				a = a >> 1
				val = a
		if val != null:
			sh["w2"] = (int(val) >> 2) & 0xFF   # lsr lsr; the low byte is stored
			sh["w3"] = ((int(val) >> 2) & 0xFF) >> 1
			if not ev.has(k):
				ev[k] = sh.duplicate()
			else:
				ev[k]["w2"] = sh["w2"]
				ev[k]["w3"] = sh["w3"]
		if s16((v1 - int(prm["v_end"])) & m) >= 0:
			break
	return {"ev": ev, "last_k": k}


## Register-side values present at frame f: last shadow event with
## k <= f - LAG, palette with k <= f - PLAG (the s05.py predict()).
func predict(prm: Dictionary, t1: Array, t2: Array, t_loads: int,
		lag: int, plag: int) -> Dictionary:
	var r := law(prm, t1, t2, t_loads, lag)
	var ev: Dictionary = r["ev"]
	var out := {}
	for f in range(t_loads, HI + 10):
		var ks: Array = []
		var kp: Array = []
		for k in ev.keys():
			if k <= f - lag:
				ks.append(k)
			if k <= f - plag:
				kp.append(k)
		if ks.is_empty() or kp.is_empty():
			continue
		var rsh: Dictionary = ev[ks.max()]
		var rpa: Dictionary = ev[kp.max()]
		out[f] = [rsh["bg1h"], rsh["bg1v"], rsh["bg2h"], rsh["bg2v"],
				rpa["w2"], rpa["w3"]]
	return out


func _initialize() -> void:
	var gen := OS.get_environment(GEN_DIR_ENV)
	if gen.is_empty():
		gen = "res://generated"
	var tl := _load_json(gen + "/splash_timeline.json")
	if tl.is_empty():
		return
	var prm: Dictionary = tl["params"]
	var t1: Array = tl["tables"]["t1"]["words"]
	var t2: Array = tl["tables"]["t2"]["words"]
	var anchors: Dictionary = tl["anchors"]
	var t_loads: int = int(anchors["T_LOADS"]["value"])
	var lag: int = int(anchors["LAG"]["value"])
	var plag: int = int(anchors["PLAG"]["value"])
	var blank_off: int = int(anchors["BLANK_END_OFFSET"]["value"])

	var isched: Dictionary = tl["ini_schedule"]
	if not isched["blank_start"].has("observed_value"):
		_fail("timeline resource carries no observed blank_start")
		return
	var blank_start: int = int(isched["blank_start"]["observed_value"])
	var blank_v: int = int(isched["blank"]["value"])
	var boot_v: int = int(isched["boot"]["value"])
	var end_v: int = int(isched["end"]["value"])

	var pred := predict(prm, t1, t2, t_loads, lag, plag)
	var lr := law(prm, t1, t2, t_loads, lag)
	var loop_end: int = int(lr["last_k"])
	var blank_end: int = loop_end + blank_off
	var on_begin: int = t_loads + lag

	var rows: Array = []
	var fkeys: Array = pred.keys()
	fkeys.sort()
	for f in fkeys:
		if f > HI:
			continue
		var v: Array = pred[f]
		rows.append({"f": f, "bg1h": v[0], "bg1v": v[1], "bg2h": v[2],
				"bg2v": v[3], "w2red": v[4], "w3red": v[5]})

	var ini: Array = []
	for f in range(1, HI + 1):
		var v := boot_v
		if f >= blank_end:
			v = end_v
		elif f >= on_begin:
			v = int(isched["on"]["value"])
		elif f >= blank_start:
			v = blank_v
		ini.append({"f": f, "inidisp": v})

	var out := {
		"what": "M502 splash timeline rows (native component)",
		"bounds": {"loop_end": loop_end, "blank_end": blank_end,
				"on_begin": on_begin, "blank_start": blank_start},
		"open_audit": _opened,
		"rows": rows,
		"ini_schedule": ini,
	}
	var out_path := OS.get_environment(OUT_ENV)
	if out_path.is_empty():
		_fail("SPLASH_TIMELINE_OUT not set")
		return
	var fh := FileAccess.open(out_path, FileAccess.WRITE)
	if fh == null:
		_fail("cannot write " + out_path)
		return
	fh.store_string(JSON.stringify(out))
	fh.close()
	print("TIMELINE OK rows=", rows.size(), " loop_end=", loop_end)
	quit(0)
