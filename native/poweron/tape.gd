extends RefCounted
## tape.gd — the power-on measure's input tape, read in the runner (mission port-016).
##
## The tape is the original's pass schedule and random draws, fed to the native port like joypad input
## (format poweron-tape/2 — poweron-tape/1 is still read — written by native/poweron/tape.py, handed to the runner
## by env POWERON_TAPE). It carries ONLY: per frame the VM pass flag, the object-runner pass flag and (v2,
## port-026) the NMI-wait flag (an entry of 80:858C: the original's recorded pass ends); the raw RNG return values in the
## game's call order with the call site of each; controller input. The schema is closed: this reader refuses
## (like measure.py's audit) any other field or shape, so a tape that smuggles a camera row, a WRAM cell, a
## handle, a seed, a palette, a tile or a pixel never reaches a segment.
##
## The file is opened through the audit registry (poweron/audit.gd), like every file of the runner. The tape is
## consumed, never repaired: a draw request past the end of a site's list returns EXHAUSTED and is counted; an
## entry nobody asked for is counted as unused. `report()` returns both for the open log.
##
## One tape per process: the state is static (the runner loads it once, segments read it).

const Audit = preload("res://poweron/audit.gd")

const SCHEMA := "poweron-tape/2"
const SCHEMA_V1 := "poweron-tape/1"
const SCHEMA_V3 := "poweron-tape/3"
## port-150: tape v4 = v3 + the text NMI splits (SPLIT_KEY). The reader reads a v4 tape as a v3 tape plus the
## column: `schema` stays the reader's family (SCHEMA_V3), `file_schema` keeps the file's own tag; v3 tapes load and
## play as before (no column: every text frame keeps today's NMI points).
const SCHEMA_V4 := "poweron-tape/4"
const SCHEMA_WIDTH := {"poweron-tape/1": 2, "poweron-tape/2": 3, "poweron-tape/3": 3, "poweron-tape/4": 3}
const TOP_KEYS := ["schema", "rom_md5", "oracle_md5", "frames", "schedule", "draws", "joypad"]
## port-049: tape v3 adds exactly these (the chain timing and the boot timing of the measure's session; tape.py
## validates them with chain_check's own validators; port-052: the reader keeps them as `timing` / `boot_timing`
## for 40-demo's native record source, poweron/pipe/native_source.gd)
const TIMING_KEYS := ["timing", "boot_timing"]
## port-096: tape v3 may add the timing of the original's NMIs (rows [n, frame]: the n-th NMI since power-on ran in
## host frame `frame`, the NMIs after it one per frame up to the next row; tape.py's docstring). Required when the
## joypad column has rows: the runner reads each NMI's joypad frame from it by its own NMI count.
const NMI_KEY := "nmi_frames"
## port-108: tape v3 may add where in the object pass 8F:AF5F each NMI the original took inside it fell (rows
## [f, call index, [k, ...]]: k = the object pass's RNG draws before the NMI; tape.py's docstring). Optional.
const OBJ_KEY := "obj_nmi_draws"
## port-108: and where in a single-stepped pass call (8C:C7F9) each 'call' NMI fell (rows [f, call index, [k, ...]]:
## k = the bank-$7F bytes the call's stores wrote before the NMI; tape.py's docstring). Optional.
const STORE_KEY := "call_nmi_stores"
## port-108: and per VM loop call the NMIs that came right after a completed palette fade (rows [f, call index,
## [k, ...]]: k > 0 = the CGRAM queue entries appended before it, 0 = the start rule; tape.py's docstring). Optional.
const FADE_KEY := "vm_nmi_fades"
## port-109: per map-call run NMI, 1 places it at the protected edit operation, 0 keeps the run index.
const EDIT_KEY := "map_nmi_edits"
const INTRO_KEY := "vm_intro_nmis"
## port-112: and per escape-flight scene the frame its loop setup polls the vblank (rows [entry, poll]; tape.py),
## port-113: optionally with the loop's first frame (rows [entry, poll, loop]).
const FLIGHT_KEY := "flight_frames"
## port-150: per NMI that came after text work since the previous NMI, where it split that work (rows [f, class,
## stores, enqueues, fills, return pc, direct page]; tape.py split_rows_rule). The runner reads f, the class and the
## counts on the tape clock; the return pc and the direct page are the capture's evidence, never read.
const SPLIT_KEY := "text_nmi_splits"
## port-152: tape v4 optional column: one row per pass of play under the target banner (8E:E48C) {f, nmi}, the
## timing passes' row shape with the banner's own call indexes 0..5 (tape.py banner_rows_rule)
const BANNER_KEY := "banner_passes"
const BANNER_CALLS := 6
const FLICKER_SITE := 0x8CF057
const BOLT_SITE := 0x91CAB3
const AUTHORIZED_SITES := [0x8CF057, 0x91CAB3]
const EXHAUSTED := -1
const MAX_BYTES := 16 << 20
const MAX_FRAMES := 200000  # port-167: the forest fight, the calm after and the walk east
const MAX_DRAWS_PER_FRAME := 16

static var loaded := false
static var path := ""
static var refusals: Array = []
static var frames := 0
static var rom_md5 := ""
static var oracle_md5 := ""
static var _vm: PackedByteArray = PackedByteArray()
static var _obj: PackedByteArray = PackedByteArray()
static var _wait: PackedByteArray = PackedByteArray()
static var schema := ""
static var _wait_asked := 0
static var _site_values: Dictionary = {}       # site -> PackedInt32Array of values, call order
static var _site_cursor: Dictionary = {}       # site -> next index
static var _site_exhausted: Dictionary = {}    # site -> requests past the end
static var _joypad: Array = []
static var _nmi_frames: Array = []
static var _obj_draws: Array = []
static var _call_stores: Array = []
static var _vm_fades: Array = []
static var _flight: Array = []
static var _map_edits: Array = []
static var _intro_nmis: Array = []
static var _splits: Array = []
static var _banner: Array = []
static var file_schema := ""
static var _vm_taken := 0
static var _vm_late := 0                       # frames asked past the schedule
static var _draw_total := 0
## port-049: the frame offset of the splash replay (50-replay.gd): a frame-indexed read of frame f reads the tape
## row of global frame f + offset (lead spike S148). 0 everywhere else.
static var offset := 0
## port-052: tape v3's chain timing (chain_check's chain-timing doc) and boot timing, as parsed; empty otherwise
static var timing: Dictionary = {}
static var boot_timing: Dictionary = {}


static func reset() -> void:
	loaded = false
	path = ""
	refusals = []
	frames = 0
	rom_md5 = ""
	oracle_md5 = ""
	_vm = PackedByteArray()
	_obj = PackedByteArray()
	_wait = PackedByteArray()
	schema = ""
	_wait_asked = 0
	_site_values = {}
	_site_cursor = {}
	_site_exhausted = {}
	_joypad = []
	_nmi_frames = []
	_obj_draws = []
	_call_stores = []
	_vm_fades = []
	_flight = []
	_map_edits = []
	_intro_nmis = []
	_splits = []
	_banner = []
	file_schema = ""
	_vm_taken = 0
	_vm_late = 0
	_draw_total = 0
	offset = 0
	timing = {}
	boot_timing = {}


static func _is_int(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	return typeof(v) == TYPE_FLOAT and v == floorf(v) and absf(v) < 1.0e15


static func _is_md5(v: Variant) -> bool:
	if typeof(v) != TYPE_STRING or String(v).length() != 32:
		return false
	for c in String(v):
		if not "0123456789abcdef".contains(c):
			return false
	return true


## Loads and audits the tape file (logged through the audit registry). Returns true when clean; the
## refusals are in `refusals` otherwise.
static func load_file(p: String) -> bool:
	reset()
	path = p
	Audit.log_open(p, "power-on input tape (read)")
	if not FileAccess.file_exists(p):
		refusals.append({"field": "<file>", "rule": "tape file missing"})
		return false
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		refusals.append({"field": "<file>", "rule": "tape file unreadable"})
		return false
	if f.get_length() > MAX_BYTES:
		refusals.append({"field": "<file>", "rule": "tape file exceeds %d bytes" % MAX_BYTES})
		return false
	var txt := f.get_as_text()
	f.close()
	var doc: Variant = JSON.parse_string(txt)
	if typeof(doc) != TYPE_DICTIONARY:
		refusals.append({"field": "<root>", "rule": "the tape is not a JSON object"})
		return false
	_audit(doc)
	if not refusals.is_empty():
		return false
	_ingest(doc)
	loaded = true
	return true


static func _bad(field: String, rule: String) -> void:
	refusals.append({"field": field, "rule": rule})


static func _audit(doc: Dictionary) -> void:
	var keys: Array = TOP_KEYS.duplicate()
	var timed: bool = doc.get("schema", "") == SCHEMA_V3 or doc.get("schema", "") == SCHEMA_V4
	if timed:
		keys += TIMING_KEYS
	var allowed: Array = keys + ([NMI_KEY, OBJ_KEY, STORE_KEY, FADE_KEY, EDIT_KEY, FLIGHT_KEY, INTRO_KEY] if timed else [])
	if doc.get("schema", "") == SCHEMA_V4:
		allowed.append(SPLIT_KEY)
		allowed.append(BANNER_KEY)
	for k in doc.keys():
		if not allowed.has(String(k)):
			_bad(String(k), "forbidden field: the tape schema carries only " + ", ".join(allowed))
	for k in keys:
		if not doc.has(k):
			_bad(k, "required field missing")
	if not refusals.is_empty():
		return
	if timed:
		for k in TIMING_KEYS:
			if typeof(doc[k]) != TYPE_DICTIONARY:
				_bad(k, "a timing field is an object (chain_check's schema)")
		if not refusals.is_empty():
			return
	if typeof(doc["schema"]) != TYPE_STRING or not SCHEMA_WIDTH.has(String(doc["schema"])):
		_bad("schema", "schema is not " + SCHEMA + " or " + SCHEMA_V1)
		return
	var width: int = SCHEMA_WIDTH[String(doc["schema"])]
	for k in ["rom_md5", "oracle_md5"]:
		if not _is_md5(doc[k]):
			_bad(k, "not a 32-hex md5")
	var n_v: Variant = doc["frames"]
	if not _is_int(n_v) or int(n_v) < 1 or int(n_v) > MAX_FRAMES:
		_bad("frames", "frames must be an integer 1..%d" % MAX_FRAMES)
		return
	var n := int(n_v)
	var sched: Variant = doc["schedule"]
	if typeof(sched) != TYPE_ARRAY or sched.size() != n:
		_bad("schedule", "schedule must hold exactly `frames` rows")
	else:
		for i in range(n):
			var row: Variant = sched[i]
			var ok: bool = typeof(row) == TYPE_ARRAY and row.size() == width
			if ok:
				for x in row:
					if not _is_int(x) or int(x) < 0 or int(x) > 1:
						ok = false
			if not ok:
				_bad("schedule[%d]" % i, "a schedule row is [vm_pass, object_runner_pass, nmi_wait], each 0 or 1"
					if width == 3 else "a schedule row is [vm_pass, object_runner_pass], each 0 or 1")
				break
	var draws: Variant = doc["draws"]
	if typeof(draws) != TYPE_ARRAY or draws.size() > MAX_DRAWS_PER_FRAME * n:
		_bad("draws", "draws must be a list of at most %d rows" % (MAX_DRAWS_PER_FRAME * n))
	else:
		for i in range(draws.size()):
			var d: Variant = draws[i]
			if typeof(d) != TYPE_ARRAY or d.size() != 2 or not _is_int(d[0]) or not _is_int(d[1]):
				_bad("draws[%d]" % i, "a draw row is [call site, raw return value] (two integers)")
				break
			if not AUTHORIZED_SITES.has(int(d[0])):
				_bad("draws[%d]" % i, "call site %06X is not an authorized consumer site" % int(d[0]))
				break
			if int(d[1]) < 0 or int(d[1]) > 0xFFFF:
				_bad("draws[%d]" % i, "a raw RNG return value is 16 bit")
				break
	var pad: Variant = doc["joypad"]
	if typeof(pad) != TYPE_ARRAY or pad.size() > n:
		_bad("joypad", "joypad must be a list of at most `frames` rows")
	else:
		var last := 0
		for i in range(pad.size()):
			var r: Variant = pad[i]
			if typeof(r) != TYPE_ARRAY or r.size() != 2 or not _is_int(r[0]) or not _is_int(r[1]) \
					or int(r[0]) < 1 or int(r[0]) > n or int(r[0]) < last or int(r[1]) < 0 or int(r[1]) > 0xFFFF:
				_bad("joypad[%d]" % i, "a joypad row is [frame, buttons] in frame order")
				break
			last = int(r[0])
	if not refusals.is_empty():
		return
	var orule := obj_nmi_draws_rule(doc.get(OBJ_KEY), n)
	if orule != "":
		_bad(OBJ_KEY, orule)
		return
	orule = position_rows_rule(doc.get(STORE_KEY), n, STORE_KEY)
	if orule != "":
		_bad(STORE_KEY, orule)
		return
	orule = position_rows_rule(doc.get(FADE_KEY), n, FADE_KEY)
	if orule != "":
		_bad(FADE_KEY, orule)
		return
	orule = flight_frames_rule(doc.get(FLIGHT_KEY), n)
	if orule != "":
		_bad(FLIGHT_KEY, orule)
		return
	orule = position_rows_rule(doc.get(EDIT_KEY), n, EDIT_KEY)
	if orule == "":
		for r in doc.get(EDIT_KEY, []):
			for k in r[2]:
				if int(k) != 0 and int(k) != 1:
					orule = "map edit positions are 0 (ordinary run index) or 1 (protected edit operation)"
	if orule != "":
		_bad(EDIT_KEY, orule)
		return
	orule = intro_rows_rule(doc.get(INTRO_KEY), n)
	if orule != "":
		_bad(INTRO_KEY, orule)
		return
	orule = split_rows_rule(doc.get(SPLIT_KEY), n)
	if orule != "":
		_bad(SPLIT_KEY, orule)
		return
	orule = banner_rows_rule(doc.get(BANNER_KEY), n)
	if orule != "":
		_bad(BANNER_KEY, orule)
		return
	if not doc.has(NMI_KEY):
		if (pad as Array).size() > 0:
			_bad(NMI_KEY, "joypad rows need the nmi_frames column (the frame of every NMI)")
		return
	var rule := nmi_frames_rule(doc[NMI_KEY], n)
	if rule != "":
		_bad(NMI_KEY, rule)
		return
	for i in range((pad as Array).size()):
		if nmi_of_frame(doc[NMI_KEY], int(pad[i][0])) < 0:
			_bad("joypad[%d]" % i, "no NMI ran in frame %d (nmi_frames): a joypad row is the word of an NMI" % int(pad[i][0]))
			break


## port-108: the shape rule of the obj_nmi_draws column (tape.py obj_nmi_draws_rule; absent is fine); "" when it holds
static func obj_nmi_draws_rule(rows: Variant, n: int) -> String:
	return position_rows_rule(rows, n, OBJ_KEY)


## port-150: the shape rule of the text_nmi_splits column (tape.py split_rows_rule; absent is fine); "" when it holds
static func split_rows_rule(rows: Variant, n: int) -> String:
	if rows == null:
		return ""
	if typeof(rows) != TYPE_ARRAY or (rows as Array).is_empty() or (rows as Array).size() > n:
		return "%s must be a non-empty list of at most `frames` rows when present" % SPLIT_KEY
	var prev := 0
	for i in range((rows as Array).size()):
		var r: Variant = rows[i]
		var ok: bool = typeof(r) == TYPE_ARRAY and (r as Array).size() == 7
		if ok:
			for x in r:
				if not _is_int(x):
					ok = false
		if ok:
			ok = int(r[0]) >= 1 and int(r[0]) <= n and int(r[1]) >= 0 and int(r[1]) <= 5 and int(r[2]) >= 0 \
					and int(r[3]) >= 0 and int(r[4]) >= 0 and int(r[5]) >= 0 and int(r[5]) <= 0xFFFFFF \
					and int(r[6]) >= 0 and int(r[6]) <= 0xFFFF
		if not ok:
			return "%s[%d]: a row is [f, class 0..5, stores, enqueues, fills, return pc, direct page] (f 1..frames, counts >= 0)" % [SPLIT_KEY, i]
		if int(r[0]) <= prev:
			return "%s[%d]: rows rise strictly in f (one NMI ends a frame)" % [SPLIT_KEY, i]
		prev = int(r[0])
	return ""


## port-152: the shape rule of the banner_passes column (tape.py banner_rows_rule; absent is fine); "" when it holds
static func banner_rows_rule(rows: Variant, n: int) -> String:
	if rows == null:
		return ""
	if typeof(rows) != TYPE_ARRAY or (rows as Array).is_empty() or (rows as Array).size() > n:
		return "%s must be a non-empty list of at most `frames` rows when present" % BANNER_KEY
	var prev := 0
	for i in range((rows as Array).size()):
		var r: Variant = rows[i]
		if typeof(r) != TYPE_DICTIONARY or (r as Dictionary).size() != 2 or not (r as Dictionary).has("f") \
				or not (r as Dictionary).has("nmi") or not _is_int(r["f"]) or int(r["f"]) < 1 or int(r["f"]) > n \
				or typeof(r["nmi"]) != TYPE_ARRAY:
			return "%s[%d]: a row is {f, nmi} (f 1..frames)" % [BANNER_KEY, i]
		var polls := 0
		for e in r["nmi"]:
			var ok: bool = typeof(e) == TYPE_ARRAY and (e as Array).size() == 3 and _is_int(e[0]) and _is_int(e[2])
			if ok:
				var where := str(e[1])
				ok = int(e[0]) >= 0 and int(e[0]) < BANNER_CALLS and int(e[2]) >= 0 \
						and (where == "poll" or where == "call" or where == "before") \
						and (where != "poll" or int(e[0]) == BANNER_CALLS - 1) and (where == "poll" or int(e[2]) == 0)
				if where == "poll":
					polls += 1
			if not ok:
				return "%s[%d]: an entry is [call 0..5, poll|call|before, k] (poll only on the entity loop, k 0 otherwise)" % [BANNER_KEY, i]
		if polls != 1:
			return "%s[%d]: the entity loop's poll entry must appear exactly once" % [BANNER_KEY, i]
		if int(r["f"]) <= prev:
			return "%s[%d]: rows rise strictly in f" % [BANNER_KEY, i]
		prev = int(r["f"])
	return ""


## port-118: the shape rule of the vm_intro_nmis column (tape.py intro_rows_rule; absent is fine); "" when it holds
static func intro_rows_rule(rows: Variant, n: int) -> String:
	if rows == null:
		return ""
	if typeof(rows) != TYPE_ARRAY or (rows as Array).is_empty():
		return "%s must be a non-empty list when present" % INTRO_KEY
	var prev := 0
	for i in range((rows as Array).size()):
		var r: Variant = rows[i]
		if typeof(r) != TYPE_ARRAY or r.size() != 3 or not _is_int(r[0]) or not _is_int(r[1]) or not _is_int(r[2]) \
				or int(r[0]) < 1 or int(r[0]) > n or int(r[1]) < 0 or int(r[2]) < 1:
			return ("%s[%d]: a row is [f, call index, k] (f 1..frames, call >= 0, k >= 1; a call the column does "
				+ "not name keeps the poll placement)" % [INTRO_KEY, i])
		if int(r[0]) < prev:
			return "%s[%d]: rows rise in f" % [INTRO_KEY, i]
		prev = int(r[0])
	return ""


## port-108: the shape rule of an in-call NMI position column (tape.py position_rows_rule; absent is fine)
static func position_rows_rule(rows: Variant, n: int, key: String) -> String:
	if rows == null:
		return ""
	if typeof(rows) != TYPE_ARRAY or (rows as Array).is_empty():
		return "%s must be a non-empty list when present" % key
	var prev := 0
	for i in range((rows as Array).size()):
		var r: Variant = rows[i]
		var ok: bool = typeof(r) == TYPE_ARRAY and r.size() == 3 and _is_int(r[0]) and _is_int(r[1]) \
				and typeof(r[2]) == TYPE_ARRAY and not (r[2] as Array).is_empty()
		if ok:
			for k in r[2]:
				ok = ok and _is_int(k) and int(k) >= 0
			ok = ok and int(r[0]) >= 1 and int(r[0]) <= n and int(r[1]) >= 0
		if not ok:
			return "%s[%d]: a row is [f, call index, [k, ...]] (f 1..frames, k >= 0)" % [key, i]
		if int(r[0]) <= prev:
			return "%s[%d]: rows rise in f" % [key, i]
		prev = int(r[0])
	return ""


## port-096: the shape rule of the nmi_frames column (tape.py nmi_frames_rule); "" when it holds
static func nmi_frames_rule(rows: Variant, n: int) -> String:
	if typeof(rows) != TYPE_ARRAY or (rows as Array).is_empty() or (rows as Array).size() > n:
		return "nmi_frames must be a non-empty list of at most `frames` rows"
	var prev: Array = []
	for i in range((rows as Array).size()):
		var r: Variant = rows[i]
		if typeof(r) != TYPE_ARRAY or r.size() != 2 or not _is_int(r[0]) or not _is_int(r[1]) \
				or int(r[0]) < 1 or int(r[1]) < 1 or int(r[1]) > n:
			return "nmi_frames[%d]: a row is [n, frame] (integers, n >= 1, frame 1..frames)" % i
		if prev.is_empty():
			if int(r[0]) != 1:
				return "nmi_frames[0]: the column starts at the first NMI (n = 1)"
		elif not (int(r[0]) > int(prev[0]) and int(r[1]) - int(r[0]) > int(prev[1]) - int(prev[0])):
			return "nmi_frames[%d]: rows rise in n, and a row starts after the previous run's frames" % i
		prev = [int(r[0]), int(r[1])]
	return ""


## port-096: the n of the NMI that ran in `frame` under the nmi_frames rows, -1 when no NMI ran there
static func nmi_of_frame(rows: Array, frame: int) -> int:
	for i in range(rows.size()):
		var n0 := int(rows[i][0])
		var f0 := int(rows[i][1])
		var last := (f0 + int(rows[i + 1][0]) - n0 - 1) if i + 1 < rows.size() else -1
		if f0 <= frame and (last < 0 or frame <= last):
			return n0 + frame - f0
	return -1


static func _ingest(doc: Dictionary) -> void:
	frames = int(doc["frames"])
	file_schema = String(doc["schema"])
	schema = SCHEMA_V3 if file_schema == SCHEMA_V4 else file_schema
	rom_md5 = String(doc["rom_md5"])
	oracle_md5 = String(doc["oracle_md5"])
	_vm.resize(frames)
	_obj.resize(frames)
	var waits := schema == SCHEMA or schema == SCHEMA_V3
	if waits:
		_wait.resize(frames)
	for i in range(frames):
		_vm[i] = int(doc["schedule"][i][0])
		_obj[i] = int(doc["schedule"][i][1])
		if waits:
			_wait[i] = int(doc["schedule"][i][2])
	for s in AUTHORIZED_SITES:
		_site_values[s] = PackedInt32Array()
		_site_cursor[s] = 0
		_site_exhausted[s] = 0
	for d in doc["draws"]:
		_site_values[int(d[0])].append(int(d[1]))
		_draw_total += 1
	for r in doc["joypad"]:
		_joypad.append([int(r[0]), int(r[1])])
	for r in doc.get(NMI_KEY, []):
		_nmi_frames.append([int(r[0]), int(r[1])])
	for r in doc.get(FLIGHT_KEY, []):
		var row: Array = []
		for x in r:
			row.append(int(x))
		_flight.append(row)
	for r in doc.get(OBJ_KEY, []):
		var ks: Array = []
		for k in r[2]:
			ks.append(int(k))
		_obj_draws.append([int(r[0]), int(r[1]), ks])
	for r in doc.get(STORE_KEY, []):
		var ks: Array = []
		for k in r[2]:
			ks.append(int(k))
		_call_stores.append([int(r[0]), int(r[1]), ks])
	for r in doc.get(EDIT_KEY, []):
		var ks: Array = []
		for k in r[2]:
			ks.append(int(k))
		_map_edits.append([int(r[0]), int(r[1]), ks])
	for r in doc.get(FADE_KEY, []):
		var ks: Array = []
		for k in r[2]:
			ks.append(int(k))
		_vm_fades.append([int(r[0]), int(r[1]), ks])
	for r in doc.get(INTRO_KEY, []):
		_intro_nmis.append([int(r[0]), int(r[1]), int(r[2])])
	for r in doc.get(SPLIT_KEY, []):
		_splits.append([int(r[0]), int(r[1]), int(r[2]), int(r[3]), int(r[4])])   # f, class and counts only
	for r in doc.get(BANNER_KEY, []):
		var ents: Array = []
		for e in r["nmi"]:
			ents.append([int(e[0]), str(e[1]), int(e[2])])
		_banner.append({"f": int(r["f"]), "nmi": ents})
	if schema == SCHEMA_V3:
		timing = doc["timing"]
		boot_timing = doc["boot_timing"]


## the VM pass flag of `frame` (1-based). A frame past the tape is NOT a pass; it is counted as late.
static func vm_pass(frame: int) -> bool:
	frame += offset
	if not loaded:
		return false
	if frame < 1 or frame > frames:
		_vm_late += 1
		return false
	if _vm[frame - 1] == 1:
		_vm_taken += 1
		return true
	return false


## whether the tape carries the NMI-wait column (poweron-tape/2)
static func has_wait() -> bool:
	return loaded and (schema == SCHEMA or schema == SCHEMA_V3)


## the NMI-wait flag of `frame` (poweron-tape/2): the original entered its NMI wait 80:858C in that frame. A frame
## past the tape, or a poweron-tape/1 tape, carries none.
static func wait_flag(frame: int) -> bool:
	frame += offset
	if not has_wait() or frame < 1 or frame > frames:
		return false
	_wait_asked += 1
	return _wait[frame - 1] == 1


## the object-runner pass flag of `frame` (no consumer is ported yet: it is read, never taken)
static func obj_pass(frame: int) -> bool:
	frame += offset
	if not loaded or frame < 1 or frame > frames:
		return false
	return _obj[frame - 1] == 1


## the next raw RNG return value recorded at call site `site`, in call order; EXHAUSTED (-1) past the end
## (counted, never repaired: the caller decides what an exhausted tape means)
static func draw(site: int) -> int:
	if not loaded or not _site_values.has(site):
		return EXHAUSTED
	var vals: PackedInt32Array = _site_values[site]
	var at: int = _site_cursor[site]
	if at >= vals.size():
		_site_exhausted[site] = int(_site_exhausted[site]) + 1
		return EXHAUSTED
	_site_cursor[site] = at + 1
	return vals[at]


## port-096: the joypad column as loaded, rows [frame, word] (the word the original's NMI of that host frame stored
## at 7E:0EC8, little-endian: Start = 0x1000); the runner's NMIs read them by frame (job `pad`)
static func joypad_rows() -> Array:
	return _joypad.duplicate(true)


## port-096: the nmi_frames column as loaded, rows [n, frame] (empty when the tape has none); the runner keys each
## NMI's joypad frame by it (job `pad_nmi_frames`)
static func nmi_frame_rows() -> Array:
	return _nmi_frames.duplicate(true)


## port-112: the flight_frames column as loaded, rows [entry, poll] or [entry, poll, loop] (empty when the tape has none)
static func flight_rows() -> Array:
	return _flight.duplicate(true)


## port-112: the shape rule of the flight_frames column (tape.py flight_frames_rule); "" when it holds
static func flight_frames_rule(rows: Variant, n: int) -> String:
	if rows == null:
		return ""
	if typeof(rows) != TYPE_ARRAY or (rows as Array).size() > 8:
		return "flight_frames must be a list of at most 8 rows"
	for i in (rows as Array).size():
		var r: Variant = rows[i]
		if typeof(r) != TYPE_ARRAY or (r.size() != 2 and r.size() != 3) or not _is_int(r[0]) or not _is_int(r[1]) \
				or int(r[0]) < 1 or int(r[0]) >= int(r[1]) or int(r[1]) > n:
			return ("flight_frames[%d]: a row is [entry frame, poll frame] or [entry, poll, loop] (integers, entry < poll"
					+ " <= frames, poll < loop <= poll + 2)") % i
		if r.size() == 3 and (not _is_int(r[2]) or int(r[2]) <= int(r[1]) or int(r[2]) > mini(n, int(r[1]) + 2)):
			return ("flight_frames[%d]: a row is [entry frame, poll frame] or [entry, poll, loop] (integers, entry < poll"
					+ " <= frames, poll < loop <= poll + 2)") % i
	return ""


## port-108: the obj_nmi_draws column as loaded, rows [f, call index, [k, ...]] (empty when the tape has none); the
## runner places the object pass's in-call NMIs by it (runner.gd obj_draw_rows)
static func obj_nmi_draw_rows() -> Array:
	return _obj_draws.duplicate(true)


## port-108: the call_nmi_stores column as loaded, rows [f, call index, [k, ...]] (empty when the tape has none); the
## runner places a stepped call's 'call' NMIs by it (runner.gd store_rows)
static func call_nmi_store_rows() -> Array:
	return _call_stores.duplicate(true)


## port-108: the vm_nmi_fades column as loaded (empty when the tape has none); runner.gd fade_rows
static func vm_nmi_fade_rows() -> Array:
	return _vm_fades.duplicate(true)


## port-118: the vm_intro_nmis column as loaded, rows [f, call index, k] (empty when the tape has none); the
## runner fires the call's first k run NMIs in its intro work by it (runner.gd intro_rows)
static func vm_intro_nmi_rows() -> Array:
	return _intro_nmis.duplicate(true)


## port-150: the text NMI split rows [f, class, stores, enqueues, fills] (the evidence columns are not handed on)
static func text_nmi_split_rows() -> Array:
	return _splits.duplicate(true)


## port-152: the banner pass rows {f, nmi} (empty when the tape has none); the ring's play under the banner
## (ring.gd play_under_banner, runner.gd banner_begin) places its NMIs from them on the check path
static func banner_pass_rows() -> Array:
	return _banner.duplicate(true)


static func map_nmi_edit_rows() -> Array:
	return _map_edits.duplicate(true)


static func joypad_at(frame: int) -> int:
	frame += offset
	var v := 0
	for r in _joypad:
		if r[0] == frame:
			v = r[1]
	return v


## consumed / unused / exhausted counts for the open log
static func report(horizon: int) -> Dictionary:
	if not loaded:
		return {"loaded": false, "path": path, "refusals": refusals}
	var sites := {}
	var unused_total := 0
	var exhausted_total := 0
	for s in AUTHORIZED_SITES:
		var total: int = _site_values[s].size()
		var used: int = _site_cursor[s]
		sites["%06X" % s] = {"total": total, "used": used, "unused": total - used, "exhausted_requests": _site_exhausted[s]}
		unused_total += total - used
		exhausted_total += int(_site_exhausted[s])
	var vm_total := 0
	var obj_total := 0
	var upto := mini(horizon, frames)
	for i in range(upto):
		vm_total += _vm[i]
		obj_total += _obj[i]
	var wait_total := 0
	for i in range(mini(horizon, _wait.size())):
		wait_total += _wait[i]
	return {"loaded": true, "path": path, "schema": schema, "frames": frames, "horizon": horizon,
			"wait_rows": wait_total, "wait_flags_asked": _wait_asked,
			"rom_md5": rom_md5, "oracle_md5": oracle_md5,
			"schedule_exhausted": horizon > frames,
			"vm_pass_rows": vm_total, "vm_pass_rows_taken": _vm_taken, "vm_pass_rows_unused": vm_total - _vm_taken,
			"vm_frames_past_tape": _vm_late,
			"obj_pass_rows": obj_total, "obj_pass_rows_taken": 0, "obj_pass_rows_unused": obj_total,
			"draws_by_site": sites, "draws_total": _draw_total, "draws_unused": unused_total,
			"draws_exhausted_requests": exhausted_total,
			"joypad_rows": _joypad.size(), "joypad_rows_unused": _joypad.size(), "nmi_frames_rows": _nmi_frames.size()}
