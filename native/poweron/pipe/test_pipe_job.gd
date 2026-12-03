extends SceneTree
## test job for poweron/pipe/boundary_pipe.gd (port-049; run by native/poweron/test_pipe.py):
##   godot --headless --path native --script res://poweron/pipe/test_pipe_job.gd -- <case>
## cases: order (a synthetic source of N small records through a queue of 2, every b in order, the end marker
## with its label and reason), error (a producer error arrives by name after the records pushed before it),
## shutdown (the consumer stops after a few records; the blocked producer is woken and joined),
## drop / dup / swap (the transport negatives at b 5). Prints one line "PIPE <case> ..." and quits 0.

const Pipe = preload("res://poweron/pipe/boundary_pipe.gd")


class Src extends RefCounted:
	var n := 20
	var fail_at := -1
	var stopped_early := false

	func run(push: Callable) -> Dictionary:
		var last := -1
		for b in range(n):
			if b == fail_at:
				return {"error": "synthetic-producer", "why": "failed at b%d" % b}
			var w := PackedByteArray()
			w.resize(16)
			w.fill(b & 0xFF)
			if not push.call(b, w, [{"kind": "x", "b": b}]):
				stopped_early = true
				return {"end": last, "reason": "shut down"}
			last = b
		return {"end": last, "reason": "synthetic end"}


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var case := String(args[0]) if args.size() > 0 else "order"
	var src := Src.new()
	var p := Pipe.new()
	if case == "error":
		src.fail_at = 7
	if case in ["drop", "dup", "swap"]:
		p.set_negative("%s:5" % case)
	p.start(src, 2)
	var got: Array = []
	var marker := {}
	var limit := 3 if case == "shutdown" else 1000
	while got.size() < limit:
		var it: Variant = p.pop()
		if typeof(it) == TYPE_DICTIONARY:
			marker = it
			break
		if it[1][0] != (it[0] & 0xFF) or it[2][0]["b"] != it[0]:
			print("PIPE %s BAD payload at b%d" % [case, it[0]])
		got.append(it[0])
	p.shutdown()
	print("PIPE %s got=%s marker=%s early=%s census=%s note=%s" % [case, JSON.stringify(got), JSON.stringify(marker),
		src.stopped_early, JSON.stringify(p.census), p.neg_note])
	quit(0)
