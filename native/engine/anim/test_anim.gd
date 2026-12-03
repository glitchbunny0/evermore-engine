## test_anim.gd — headless job runner of the zone animation engine (port-029).
## Usage: godot --headless --path native --script res://engine/anim/test_anim.gd -- JOB.json OUT.json
## JOB: {"resource": path of zone_anim.json, "scenes": [{"scene", "zone", "ops": [["rt", id, a, c] | ["drive"]]}]}
## OUT: per scene the setup cells at the first drive and, per drive, the transfers and the cells after it;
## plus "selftests" (synthetic fixtures, no resource bytes).
extends SceneTree

const ZoneAnimScript = preload("res://engine/anim/zone_anim.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var jv: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if typeof(jv) != TYPE_DICTIONARY:
		push_error("test_anim: job unreadable: " + args[0])
		quit(3)
		return
	var job: Dictionary = jv
	var res: Variant = JSON.parse_string(FileAccess.get_file_as_string(String(job["resource"])))
	var out := {"scenes": [], "errors": [], "selftests": _selftests()}
	for sc in job["scenes"]:
		var e = ZoneAnimScript.new()
		var row := {"scene": int(sc["scene"]), "zone": int(sc["zone"]), "setup": null, "calls": [], "rts": []}
		if typeof(res) != TYPE_DICTIONARY or not e.load_resource(res):
			row["error"] = " ".join(e.errors)
			out["scenes"].append(row)
			continue
		if not e.load_zone(int(sc["zone"])):
			row["error"] = "zone %d not in the resource" % int(sc["zone"])
			out["scenes"].append(row)
			continue
		var first := true
		for op in sc["ops"]:
			if String(op[0]) == "rt":
				row["rts"].append(e.retarget(int(op[1]), int(op[2]), int(op[3])))
			else:
				if first:
					row["setup"] = e.cells()
					first = false
				var x: Array = e.drive()
				var c: Dictionary = e.cells()
				row["calls"].append({"xfers": x, "enable": c["enable"], "timer": c["timer"], "idx": c["idx"]})
		out["errors"].append_array(e.errors)
		out["scenes"].append(row)
	var f := FileAccess.open(args[1], FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()
	quit(0)


## synthetic fixtures: a two-slot zone (ids 7, 7), durations 1 and 2, budget 1
func _selftests() -> Array:
	var res := {"schema": "zone-anim/2",
		"law": {"budget_slot_fires_per_call": 1, "transfer_bytes": 64, "second_half_source_step": 64,
			"second_half_dest_bit": 256},
		"zones": {"1": {"setup": {"bound": 2, "table_ptr": 0xC10000, "loader_exit": 0x2000},
			"headers": [{"id": 7, "count": 2, "group": 8}, {"id": 7, "count": 1, "group": 14},
				{"id": 255, "count": 0, "group": 0}],
			"slots": [{"frames": [{"duration": 1, "src": "C20001"}, {"duration": 2, "src": "C20101"}]},
				{"frames": [{"duration": 3, "src": "C20201"}]}]}}}
	var e = ZoneAnimScript.new()
	var t: Array = []
	t.append(["load", e.load_resource(res) and e.load_zone(1)])
	t.append(["base_from_exit", e.base == 0x80])
	var x1: Array = e.drive()
	t.append(["budget_one_fire_per_call", x1.size() == 2 and int(x1[0][0]) == 0xC20101])
	t.append(["deferred_slot_timer_negative", e.timer[1] == 0xFF])
	t.append(["deferred_fire_next_call", (e.drive() as Array).size() == 2 and e.idx[1] == 0])
	t.append(["retarget_found", e.retarget(7, 0xFF, 1)])
	t.append(["retarget_enable_counts", e.enable[0] == 0 and e.enable[1] == 1])
	t.append(["retarget_missing_id", not e.retarget(9, 0, 0)])
	return t
