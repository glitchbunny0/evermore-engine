## Shared entry contract for the sprite pipeline. Composition adopts the caller's memory and event surfaces;
## unit replay enters the same readable routines through this one table.
extends RefCounted

const Pipeline = preload("res://engine/sprites/tasks.gd")
const ROUTINES := [0x8FC5B3, 0x90D800, 0x8096BA]

## The pipeline's entry points: one readable function per routine address of the original (port-072 turned the
## per-address register seams into this table). The second field names where the original's caller carries the
## routine's input: "slot" the object/task slot in Y, "x" a byte count or list address in X, "cell" the object
## handle read from the OBJECT_HANDLE cell; an optional third element is a fixed argument of that routine (the
## odd/even task step, the single/multi emit). Every entry is called as a function (no return frame).
const show_ENTRIES := {
	0x8FC5B3: ["write_requests", ""],
	0x8FC65A: ["request_object", "cell"],
	0x8FC6EF: ["attribute_gate", "cell"],
	0x8FC6F6: ["show_request_after_gate", ""],
	0x8FC708: ["attribute_gate", "slot"],
	0x8FC801: ["request_list", "x"],
	0x809609: ["insert_request", ""],
	0x809684: ["rebuild_pool", ""],
	0x8096BA: ["consume_requests", ""],
	0x809032: ["emit_frame", "", true],
	0x80903F: ["emit_frame", "", false],
	0x8096FD: ["load_16", "slot"],
	0x80A4B4: ["load_8", "slot"],
	0x90D800: ["build_task_list", ""],
	0x90D6B0: ["show_task_wait", ""],
	0x90D6B2: ["fade_to_slot_colour", "slot"],
	0x90D6E7: ["fade_to_black", ""],
	0x90D6F5: ["fade_to_white", ""],
	0x90D706: ["show_task_fade_back", ""],
	0x90D70E: ["step_sprite_task", "slot", true],
	0x90D71C: ["step_sprite_task", "slot", false],
	0x90D74F: ["draw_task", "slot"],
	0x90D755: ["step_held_task", "slot"],
	0x90D766: ["stop_task", "slot"],
	0x90D76C: ["draw_task", "slot"],
	0x90D2C9: ["colour_blend", ""],
	0x8085FA: ["upload_cgram_from_dp", "x", 0x8E],   # the uploader with the recorded byte count, on the pass's bank
}

# Every outside caller continues on memory writes and events only. In particular the pass skeleton and the bolt
# walk read no result register after these entries. The replay therefore compares this declared empty output set.
const LIVE_OUTPUTS := {}


# The system entry: one adopted pipeline, one readable function per routine address, called with the routine's
# input by value (`slot`: the object/task slot; `count_or_list`: a byte count or list address). The pass's
# top-level entries take none; the unit replay (test_sprites.gd run_call) hands each recorded call's input.
static func run(host, routine: int, slot: int = 0, count_or_list: int = 0) -> void:
	var pipeline = Pipeline.new()
	pipeline.adopt(host)
	if not show_ENTRIES.has(routine):
		host.errors.append("sprite system: no routine %06X" % routine)
		return
	var spec: Array = show_ENTRIES[routine]
	var args: Array = []
	match spec[1]:
		"slot":
			args = [slot]
		"x":
			args = [count_or_list]
		"cell":
			args = [pipeline.rd16(pipeline.OBJECT_HANDLE)]
	if spec.size() > 2:
		args.append(spec[2])
	pipeline.callv(spec[0], args)
	host.adopt(pipeline)
