## cells.gd — the title's zone cell-step chain, native (mission port-014).
##
## What it is. The title's logo reveal and strike flicker are map-word edits made by the cell-step
## chain of bank $90: the director's VM stores a cell-list limit (routine $90:A372), and every scan
## pass of the caller routine ($90:A421) walks the two cell lists downward, calls the setup routine
## ($90:A5D5) for at most one list per pass, and the setup walks a ROM record's rectangle
## (row-major, one mask bit per cell; a set bit sends the cell to the index step $90:A4DE). The
## index step XORs the cell's 16-bit state with a stream word from the ROM stream, uses the result
## as a byte offset into the bank-$7F table, and queues that table word plus a packed destination
## ($90:A504/$90:A53F); a copy loop ships the queue to video memory and the edit is visible two
## frames after the pass that ran the step.
##
## The law (one statement per line; each is proved per session by native/checks/cells_check.py):
##   * inputs: the harness supplies the limit events [frame, list, raw_limit] and the frame
##     each scan pass's cell WORK runs on — for a pass the frame boundary cuts in two that is
##     the frame its steps land on (see README "The per-pass frame input"; the oracle-side
##     derivation uses LIM and SCAN records only); the class predicts everything else. No
##     oracle file is opened.
##   * on_limit(list, A): limit[list] = min(A, record count of the list); the progress flag is set
##     to 0xFF when the list's counter already equals that limit (the arm clears nothing then), and
##     to 0x00 otherwise;
##   * scan_pass(frame): lists are scanned from the last index down; a flag with its top bit set is
##     skipped; a zero flag takes the call; a positive flag is decremented and takes the call when
##     it reaches zero; the pass makes at most one call;
##   * the call: with c the list's counter and l its limit — c < l: the record number is c and the
##     counter is incremented after the call; c > l: the counter is decremented first and the
##     record number is the decremented value; c == l: the record number is c and the counter does
##     not move; afterwards the flag is 0xFF when the counter equals the limit, else the setup's
##     return byte (1);
##   * the setup walk: cells of the rectangle x1 <= x < x1+w, y1 <= y < y1+h in row-major order,
##     cell index x + y*48; a new mask byte is consumed from the stream every eight cells, one
##     stream word per visited cell; the state of a visited cell becomes old XOR stream word;
##   * the write: destination ((row & 0x1F) << 5) | (col & 0x1F) with row = index/48, col =
##     index%48; destinations below 0xA0 (grid rows 0..4, the logo rows) are map block $0400
##     (the destination gains 0x400) and take their word from the table's second column
##     (byte offset state | 2); destinations at or above 0xA0 are block $0000 and take the word
##     at the state itself (the two columns are the two BG maps' word tables — the empty word
##     0xE800 sits in a column wherever that block has no tile for the state);
##   * visibility: every edit of a pass at frame F is visible at frame F + 2.
##
## What it needs: the resource title_cells.json (importer native/importer/title_cells.py) — the
## initial 2256 state words (the format-7 decode), the bank-$7F table bytes (the format-3 payload
## placed by the M394 cell rule), the records of both lists with their streams, and the constants.
##
## What it gives: scan_pass(frame) returns the pass's edits {"vram_word", "value",
## "visible_frame"}; map_word(vram_word) returns the chain's current word for a map position (the
## overlay semantics: -1 where the chain has not written the position yet — the caller composes
## the overlay onto the background; nothing outside the chain's own writes is claimed).
class_name TitleCells
extends RefCounted

const SCHEMA := "title-cells/1"
const BLOCK_SPLIT := 0xA0            # destinations below this (grid rows 0..4) go to the +0x400 block
const NO_WORD := -1                  # map_word answer for a position the chain has not written

var stride := 48
var grid_w := 48
var list_count := 2
var table_base := 0x11A0
var win2_offset := 0x400
var visible_delay := 2
var setup_return_byte := 1

var state: PackedInt32Array = PackedInt32Array()      # 2256 words, the bank-$7F state cells
var table: PackedByteArray = PackedByteArray()        # the placed table (offset state - table_base)
var nrecords: PackedInt32Array = PackedInt32Array()   # per list
var records: Array = []                               # per list: [{x1,y1,w,h,stream: PackedByteArray}]
var flags: PackedInt32Array = PackedInt32Array()      # progress flag per list
var counters: PackedInt32Array = PackedInt32Array()   # counter cell per list
var limits: PackedInt32Array = PackedInt32Array()     # limit cell per list
var overlay: Dictionary = {}                          # vram_word -> last written value
var edits: Array = []                                 # every edit ever made
var trace: Array = []                                 # every step {frame,list,idx,old,word,new,value,vram_word}
var steps_run := 0
var calls_run := 0
var last_call := [-1, -1]                             # [list, record] of the most recent call


## load(gen_dir): the gen root, the resource directory, or the resource file itself
func load(gen_dir: String) -> bool:
	var path := gen_dir + "/title_cells.json"
	if gen_dir.ends_with(".json"):
		path = gen_dir
	if not FileAccess.file_exists(path):
		path = gen_dir + "/14-title-cells/title_cells.json"
	if not FileAccess.file_exists(path):
		push_error("title_cells.json not found under %s" % gen_dir)
		return false
	var res = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(res) != TYPE_DICTIONARY or res.get("schema", "") != SCHEMA:
		push_error("resource schema mismatch: %s" % str(res.get("schema")))
		return false
	var c = res["constants"]
	stride = int(c["stride"])
	grid_w = int(c["grid_w"])
	list_count = int(c["list_count"])
	table_base = int(c["table_base"])
	win2_offset = int(c["win2_offset"])
	visible_delay = int(c["visible_delay"])
	setup_return_byte = int(c["setup_return_byte"])
	state = PackedInt32Array(res["state0_words"])
	var tb = PackedByteArray()
	tb.resize(res["table_bytes"].length() / 2)
	var i := 0
	while i < tb.size():
		tb[i] = _hexpair(res["table_bytes"], i)
		i += 1
	table = tb
	records = []
	nrecords = PackedInt32Array()
	nrecords.resize(list_count)
	for lst in range(list_count):
		var l = res["lists"][lst]
		nrecords[lst] = int(l["nrecords"])
		var rs := []
		for r in l["records"]:
			var st = PackedByteArray()
			st.resize(r["stream"].length() / 2)
			var k := 0
			while k < st.size():
				st[k] = _hexpair(r["stream"], k)
				k += 1
			rs.push_back({"x1": int(r["x1"]), "y1": int(r["y1"]), "w": int(r["w"]),
					"h": int(r["h"]), "stream": st})
		records.push_back(rs)
	flags = PackedInt32Array()
	flags.resize(list_count)
	counters = PackedInt32Array()
	counters.resize(list_count)
	limits = PackedInt32Array()
	limits.resize(list_count)
	for lst in range(list_count):
		flags[lst] = 0xFF
		counters[lst] = 0
		limits[lst] = 0
	overlay = {}
	edits = []
	trace = []
	steps_run = 0
	calls_run = 0
	return true


static func _hexpair(hex: String, byte_index: int) -> int:
	return hex.substr(byte_index * 2, 2).hex_to_int()


## on_limit(list, limit): the raw accumulator value of the cell-list limit event
func on_limit(list: int, limit: int) -> void:
	var capped: int = mini(limit, nrecords[list])
	limits[list] = capped
	flags[list] = 0xFF if counters[list] == capped else 0x00


## scan_pass(frame): one pass of the scan routine; returns the pass's edits
func scan_pass(frame: int) -> Array:
	for list in range(list_count - 1, -1, -1):
		var f: int = flags[list]
		if f & 0x80:
			continue
		if f == 0:
			return _call(list, frame)
		f -= 1
		flags[list] = f
		if f == 0:
			return _call(list, frame)
	return []


func _call(list: int, frame: int) -> Array:
	var c: int = counters[list]
	var lim: int = limits[list]
	var rec_no := c
	if c < lim:
		counters[list] = c + 1
	elif c > lim:
		counters[list] = c - 1
		rec_no = c - 1
	var out: Array = _run_setup(list, rec_no, frame)
	calls_run += 1
	last_call = [list, rec_no]
	flags[list] = 0xFF if counters[list] == limits[list] else setup_return_byte
	return out


## _run_setup: the rectangle walk; each visited cell is one index step
func _run_setup(list: int, rec_no: int, frame: int) -> Array:
	var rec = records[list][rec_no]
	var st: PackedByteArray = rec["stream"]
	var pos := 0
	var mask := 0
	var out: Array = []
	var i := 0
	var cells: int = int(rec["w"]) * int(rec["h"])
	while i < cells:
		if i % 8 == 0:
			mask = st[pos]
			pos += 1
		if (mask >> (i % 8)) & 1:
			var x: int = int(rec["x1"]) + i % int(rec["w"])
			var y: int = int(rec["y1"]) + i / int(rec["w"])
			var idx: int = x + y * stride
			var old: int = state[idx]
			var word: int = st[pos] | (st[pos + 1] << 8)
			pos += 2
			var new_state: int = (old ^ word) & 0xFFFF
			state[idx] = new_state
			steps_run += 1
			var e := _edit(idx, new_state, frame)
			trace.push_back({"frame": frame, "list": list, "record": rec_no, "idx": idx,
					"old": old, "word": word, "new": new_state,
					"value": e["value"], "vram_word": e["vram_word"]})
			out.push_back(e)
		i += 1
	return out


## _edit: the destination law, the block split, the block's own table column, the visible frame
func _edit(idx: int, new_state: int, frame: int) -> Dictionary:
	var dest: int = _dest(idx)
	var value := 0
	if dest < BLOCK_SPLIT:                       # grid rows 0..4: the second map block
		var off2: int = (new_state | 2) - table_base
		value = table[off2] | (table[off2 + 1] << 8)
		dest += win2_offset
	else:                                        # rows 5..31: the first map block
		var off: int = new_state - table_base
		value = table[off] | (table[off + 1] << 8)
	var e := {"vram_word": dest, "value": value, "visible_frame": frame + visible_delay}
	overlay[dest] = value
	edits.push_back(e)
	return e


func _dest(idx: int) -> int:
	var row: int = idx / stride
	var col: int = idx % stride
	return ((row & 0x1F) << 5) | (col & 0x1F)


## map_word(vram_word): the chain's current word for a map position; NO_WORD where it has
## never written the position (the overlay semantics — see the class comment)
func map_word(vram_word: int) -> int:
	return int(overlay.get(vram_word, NO_WORD))
