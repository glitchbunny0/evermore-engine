## system.gd — the frame-logic pass system 8F:97C8, the demo's entity update loop (mission port-036), per the batch's
## shared contract: `ROUTINES` lists its entry, `run(host, routine)` runs one call from the host's current registers
## and memory and returns with the original's exit registers and stores in the host. The host is the memory surface
## native/engine/entity/entity_host.gd (or any subclass): its state is adopted by the loop engine (loop.gd, a
## subclass over port-033's routines), the call runs, and the state goes back (composition; the tables are shared).
## The named events the call consumes come from the host: `polls` (the frame counter values the poll 8F:97D2 reads),
## `draw` (the tape's RNG draw) and `draw_states` (the RNG state each draw leaves).
extends RefCounted

const Loop = preload("res://engine/entity_loop/loop.gd")
const ROUTINES := [0x8F97C8]


static func run(host, routine: int) -> void:
	if not ROUTINES.has(routine):
		host.errors.append("entity_loop system: no routine %06X" % routine)
		return
	if host.has_method("run_loop_routine"):
		host.run_loop_routine(routine)
		return
	var L = Loop.new()
	L.adopt(host)
	if host.has_method("interrupt_point"):
		L.set_meta("pass_host", host)            # the shared contract's poll interrupt point (port-044)
	for k in ["polls", "poll_i", "draw_states", "draw_i"]:
		var v = host.get(k)
		if v != null:
			L.set(k, v)
	L.run_loop_routine(routine)
	host.adopt(L)
	for k in ["poll_i", "draw_i"]:
		if host.get(k) != null:
			host.set(k, L.get(k))
