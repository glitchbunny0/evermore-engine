## test_title_state.gd — headless job runner and self-tests for native/engine/title_state (mission port-015).
##
## usage: godot --headless --path native --script res://engine/title_state/test_title_state.gd -- JOB.json OUT.json
##
## JOB.json keys:
##   resource        path of the event VM's program resource (title_vm_program.json, importer title_program.py)
##   state_resource  path of title_state.json (importer title_state_import.py)
##   passes          [frame, ...] the frames on which the game runs the VM pass (a measurement input)
##   rng             [[w0, w1, w2, w3, carry], ...] the RNG calls the fetch operator 42 draws, in call order
##   object_results  [["new", handle] | ["alt", 0], ...] the object-table call results, in call order
##   palette_slots   optional {slot offset: key} initial allocator table (default: all free)
##   intro_resource  optional path of intro_timeline.json (the camera the seed and the bolt take)
## Producer-only mode (no `resource`): keys state_resource, events [[frame, cell, name, args]], draws
##   [[frame, cell, pointer, value]], palette_slots -> OUT.bolt.
## The VM runs with ZERO boot cells: no declared input, no camera publish, no per-pass cell.
## OUT.json keys: selftests, vm {passes_run, stopped, events, rng_draws}, bolt {passes, first_slot, errors, diag},
##   draws [[frame, cell, pointer, value], ...], camera {x, y, from_frame} | null, seed {cam?, cell_23c1, cell_23c5, cell_241f}
extends SceneTree

const TitleVMScript = preload("res://engine/vm/vm.gd")
const NativeRng = preload("res://engine/rng.gd")
const BoltState = preload("res://engine/title_state/bolt_state.gd")
const SeedState = preload("res://engine/title_state/seed_state.gd")
const IntroLaw = preload("res://poweron/intro/law.gd")

var _rng_rows: Array = []
var _rng_pos := 0
var _vm = null
var _draw_log: Array = []


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: -- JOB.json OUT.json")
		quit(2)
		return
	var out := {"selftests": _selftests()}
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if typeof(job) != TYPE_DICTIONARY:
		out["error"] = "job unreadable"
		_write(args[1], out)
		quit(2)
		return
	if job.has("resource"):
		_run_job(job, out)
	elif job.has("events"):
		_produce_only(job, out)
	_write(args[1], out)
	quit(0)


## Producer-only mode (unit tests): events and draw log given directly, no VM.
func _produce_only(job: Dictionary, out: Dictionary) -> void:
	var bolt = BoltState.new()
	var why: String = bolt.load_resource(str(job.state_resource))
	if why != "":
		out["error"] = "state resource refused: " + why
		return
	var slots := {}
	for k in job.get("palette_slots", {}):
		slots[int(k)] = int(job.palette_slots[k])
	out["bolt"] = bolt.produce(job.events, job.get("draws", []), slots)
	_seed(job, out)


## The VM's RNG source at check time: the logged call's step word, with the draw's place logged.
func _draw() -> int:
	if _rng_pos >= _rng_rows.size():
		return 0
	var r: Array = _rng_rows[_rng_pos]
	_rng_pos += 1
	var st := PackedInt32Array([int(r[0]), int(r[1]), int(r[2]), int(r[3])])
	var v: int = NativeRng.step_words(st, int(r[4]))[0]
	_draw_log.append([_vm.frame, _vm.dp7e, (_vm.ptr_bank << 16) | _vm.ptr_lo, v])
	return v


func _run_job(job: Dictionary, out: Dictionary) -> void:
	var res = JSON.parse_string(FileAccess.get_file_as_string(str(job.resource)))
	if typeof(res) != TYPE_DICTIONARY:
		out["error"] = "resource unreadable"
		return
	_vm = TitleVMScript.new()
	var why: String = _vm.load_resource(res)
	if why != "":
		out["error"] = "resource refused: " + why
		return
	var bolt = BoltState.new()
	why = bolt.load_resource(str(job.state_resource))
	if why != "":
		out["error"] = "state resource refused: " + why
		return
	_vm.object_results = job.get("object_results", [])
	_rng_rows = job.get("rng", [])
	_rng_pos = 0
	_vm.rng_draw = Callable(self, "_draw")
	_vm.boot()
	var passes: Array = job.get("passes", [])
	# the camera cells the director's wait loop reads: published once per pass, before the VM pass, from the landed
	# intro timeline law at the pass frame (the first pass runs before the first publish)
	var tl_const := {}
	if job.has("intro_resource"):
		var tl = JSON.parse_string(FileAccess.get_file_as_string(str(job.intro_resource)))
		if typeof(tl) == TYPE_DICTIONARY and tl.has("constants"):
			for k in tl.constants:
				tl_const[k] = tl.constants[k].value
	var n := 0
	for i in range(passes.size()):
		if i >= int(job.get("first_publish_pass", 1)) and not tl_const.is_empty():
			var row: Dictionary = IntroLaw.law_rows(tl_const, int(passes[i]), int(passes[i]))[int(passes[i])]
			_vm.camera_publish(int(row.x), int(row.y))
		_vm.run_pass(int(passes[i]))
		n += 1
		if not _vm.stopped.is_empty():
			break
	out["vm"] = {"passes_run": n, "stopped": _vm.stopped, "rng_draws": _vm.rng_draws, "events": _vm.events.size(),
			"unset_reads": _vm.unset_reads.size(), "input_reads": _vm.input_reads.size()}
	var slots := {}
	for k in job.get("palette_slots", {}):
		slots[int(k)] = int(job.palette_slots[k])
	out["bolt"] = bolt.produce(_vm.events, _draw_log, slots)
	out["draws"] = _draw_log
	out["events"] = _vm.events
	if job.has("intro_resource"):
		out["camera"] = _camera(str(job.intro_resource))
	_seed(job, out)


## The produced part of the text seed: the camera and the three boot cells, from the state resource.
func _seed(job: Dictionary, out: Dictionary) -> void:
	var sd = SeedState.new()
	var why: String = sd.load_resource(str(job.state_resource))
	if why != "":
		out["seed_error"] = "state resource refused: " + why
		return
	var cam = null
	if out.get("camera") != null:
		cam = [int(out.camera.x), int(out.camera.y)]
	out["seed"] = sd.produce(cam)


## The camera the title holds: the intro timeline's end point (x_end, y_end), valid from its last leg's end.
func _camera(path: String):
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(d) != TYPE_DICTIONARY or not d.has("constants") or not d.has("derived"):
		return null
	return {"x": int(d.constants.x_end.value), "y": int(d.constants.y_end.value), "from_frame": int(d.derived.leg2_end)}


func _write(path: String, out: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()


# ---- self-tests: synthetic streams, no ROM bytes --
func _selftests() -> Array:
	var rows := []
	var b = BoltState.new()
	var none := Callable()
	# shr: the pushed value is shifted by the accumulator (not the other way round)
	var v: int = b.evaluate([["loc", 0], ["push"], ["const", 1], ["shr"]], {0: 10}, none)
	rows.append(["shr pushed>>acc", v == 5])
	# add / sub / and
	v = b.evaluate([["loc", 0], ["push"], ["loc", 1], ["add"]], {0: 700, 1: 5}, none)
	rows.append(["add", v == 705])
	v = b.evaluate([["loc", 0], ["push"], ["const", 10], ["sub"]], {0: 3}, none)
	rows.append(["sub wraps 16 bit", v == 0xFFF9])
	v = b.evaluate([["loc", 0], ["push"], ["const", 15], ["and"]], {0: 0x1234}, none)
	rows.append(["and", v == 4])
	# arithmetic shift: a negative constant pushed with its sign word
	v = b.evaluate([["const", 0xFF80], ["push"], ["const", 2], ["shr"]], {}, none)
	rows.append(["shr arithmetic on a signed negative", v == 0xFFE0])
	# rng: the draw callable is called once, in order
	var q := [7, 9]
	v = b.evaluate([["rng"], ["push"], ["rng"], ["add"]], {}, func(): return q.pop_front())
	rows.append(["rng order and add", v == 16 and q.is_empty()])
	# allocator: slot 8 free, key kept in slot 8, a second key takes 10
	b.res = {"palette": {"order": [8, 10, 0, 2, 4], "free_order": [8, 10, 0, 2], "key": 1}}
	var slots := {}
	var s1: int = b.allocate_palette(slots, 1)
	var s2: int = b.allocate_palette(slots, 1)
	var s3: int = b.allocate_palette(slots, 2)
	rows.append(["allocator first-free then found then next-free", s1 == 8 and s2 == 8 and s3 == 10])
	# seed cells: a byte store and a word store assemble the seed words (synthetic values, no ROM bytes)
	var sd = SeedState.new()
	var why: String = sd.load_dictionary({"schema": "title-state/1", "text_cells": {"high_byte_7e2420": 3, "cells": {
		"cell_23c1": {"width": 2, "value": 0x1201}, "cell_23c5": {"width": 2, "value": 0x2000},
		"cell_241f": {"width": 1, "value": 2}}}})
	var seed: Dictionary = sd.produce([512, 0])
	rows.append(["seed cells: 23c1 low byte, 23c5 word, 241f byte + high byte, cam",
		why == "" and seed.cell_23c1 == 1 and seed.cell_23c5 == 0x2000 and seed.cell_241f == 0x302 and seed.cam == [512, 0]])
	rows.append(["seed cells: no camera -> no cam key", not sd.produce(null).has("cam")])
	rows.append(["seed resource without text_cells refused", SeedState.new().load_dictionary({"schema": "title-state/1"}) != ""])
	return rows
