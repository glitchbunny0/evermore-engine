extends RefCounted
## BoundaryPipe (port-049): one frame-boundary record at a time from a record source running in a worker
## Thread to the demo segment on the main thread.
##
## Record interface (lead run 52, frozen): a record is [b, wram, events] - b the oracle frame label of the
## boundary (its picture is f = b + 1), wram a PackedByteArray of 131072 bytes the consumer may keep, events an
## Array of event dictionaries in provider.gd's shape. A producer pushes records in b order through the Callable
## push(b, wram, events) -> bool, which blocks while the queue is full and returns false once the pipe is shutting
## down (the producer must then return).
##
## A source is an object with run(push: Callable) -> Dictionary, called once in the worker thread. Its return value
## is the end-of-stream marker: {"end": <last boundary label pushed>, "reason": <text>} or {"error": <name>,
## "why": <text>} (a producer error, propagated by name). The pipe appends it after the last record.
##
## The Semaphore idiom of the Godot docs (Thread + Mutex + Semaphore): `_items` counts queued entries, `_space`
## counts free slots; the queue is bounded by `capacity`. pop() blocks for the next entry and returns either a
## record (Array) or the marker (Dictionary with "end" or "error"). shutdown() wakes and joins the thread.
## No scene-tree or GPU work happens in the thread.

var capacity := 4
var _queue: Array = []
var _mutex := Mutex.new()
var _items := Semaphore.new()
var _space := Semaphore.new()
var _thread: Thread = null
var _quit := false
var _source: Object = null
var _done := false            # the marker was popped

## diagnostics (never blocking): records pushed / popped, the blocking waits on each side, the deepest queue
var census := {"pushed": 0, "popped": 0, "producer_waits": 0, "consumer_waits": 0, "max_depth": 0,
		"capacity": 0, "end": null, "reason": "", "error": ""}


## start the source in a worker thread
func start(source: Object, cap: int = 4) -> void:
	capacity = maxi(1, cap)
	census["capacity"] = capacity
	for i in range(capacity):
		_space.post()
	_source = source
	_thread = Thread.new()
	_thread.start(_produce)


func _produce() -> void:
	var marker: Variant = null
	if _source == null or not _source.has_method("run"):
		marker = {"error": "pipe-source", "why": "the record source has no run(push)"}
	else:
		marker = _source.run(push)
		if typeof(marker) != TYPE_DICTIONARY or not (marker.has("end") or marker.has("error")):
			marker = {"error": "pipe-source", "why": "the record source ended without an end-of-stream marker"}
	_put(marker)


## the transport negatives (check-side only, env POWERON_PIPE_NEG; the measure refuses the env by name):
## "drop:B" the record of boundary B is lost, "dup:B" it is delivered twice, "swap:B" the records of B and B+1
## travel in swapped order. hold:K (the native source's FIFO depth) is not a transport negative: the segment
## routes it to poweron/pipe/native_source.gd before this sees it. Set before start().
var neg_kind := ""
var neg_b := -1
var _held: Array = []
var neg_note := ""


func set_negative(spec: String) -> String:
	var p := spec.split(":")
	if p.size() != 2 or not (p[0] in ["drop", "dup", "swap"]) or not p[1].is_valid_int():
		return "pipe-neg: '%s' is not drop:B, dup:B or swap:B (hold:K is the native source's hold)" % spec
	neg_kind = p[0]
	neg_b = int(p[1])
	return ""


## the producer side (worker thread): blocks while the queue is full; false = the pipe is shutting down
func push(b: int, wram: PackedByteArray, events: Array) -> bool:
	if neg_kind != "":
		if b == neg_b and neg_kind == "drop":
			neg_note = "record b%d dropped by the pipe" % b
			return true
		if b == neg_b and neg_kind == "dup":
			neg_note = "record b%d delivered twice by the pipe" % b
			if not _put([b, wram, events]):
				return false
		if b == neg_b and neg_kind == "swap":
			_held = [b, wram, events]
			return true
		if _held.size() > 0 and b == neg_b + 1:
			neg_note = "records b%d and b%d swapped by the pipe" % [neg_b, b]
			if not _put([b, wram, events]):
				return false
			var h := _held
			_held = []
			return _put(h)
	return _put([b, wram, events])


func _put(item: Variant) -> bool:
	if _quit:
		return false
	if not _space.try_wait():
		_mutex.lock()
		census["producer_waits"] = int(census["producer_waits"]) + 1
		_mutex.unlock()
		_space.wait()
	if _quit:
		return false
	_mutex.lock()
	_queue.append(item)
	if typeof(item) == TYPE_ARRAY:
		census["pushed"] = int(census["pushed"]) + 1
	census["max_depth"] = maxi(int(census["max_depth"]), _queue.size())
	_mutex.unlock()
	_items.post()
	return true


## the consumer side (main thread): the next record [b, wram, events] or the marker Dictionary. After the marker
## every pop returns the marker again (no thread wait).
func pop() -> Variant:
	if _done:
		return _marker()
	if not _items.try_wait():
		census["consumer_waits"] = int(census["consumer_waits"]) + 1
		_items.wait()
	_mutex.lock()
	var item: Variant = _queue.pop_front()
	_mutex.unlock()
	_space.post()
	if typeof(item) == TYPE_ARRAY:
		census["popped"] = int(census["popped"]) + 1
		return item
	_done = true
	var m: Dictionary = item
	if m.has("error"):
		census["error"] = "%s: %s" % [m["error"], m.get("why", "")]
	else:
		census["end"] = int(m["end"])
		census["reason"] = String(m.get("reason", ""))
	return m


func _marker() -> Dictionary:
	if String(census["error"]) != "":
		return {"error": census["error"]}
	return {"end": census["end"], "reason": census["reason"]}


## clean shutdown: wake a producer blocked on a full queue and join the thread (idempotent)
func shutdown() -> void:
	if _thread == null:
		return
	_quit = true
	for i in range(capacity + 1):
		_space.post()
	_thread.wait_to_finish()
	_thread = null
	_mutex.lock()
	_queue.clear()
	_mutex.unlock()
