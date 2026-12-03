## pass_host.gd — the memory surface the frame-logic pass skeleton runs on (mission port-041).
##
## entity_host.gd's surface (port-033) through the object pass's subclass chain (vm_fetch.gd -> hud.gd -> objpass.gd -> anim.gd ->
## entity.gd -> ... -> entity_host.gd), extended here by subclass inside this directory (the batch's shared contract): one host
## carries every top-level system of the pass, so the map pass and the sprite pipeline (composed onto the host's
## tables), the entity loop (adopting the host's state) and the object pass (an objpass host) all read and write the
## same WRAM. The named events a call consumes are seated per call by the caller: `draws` (the object pass's
## [a, p, x, y, name, state] list), `draw` / `draw_states` (the RNG step's handed-back word and the state it leaves,
## for the systems that take a Callable), `polls` (the frame counter values the entity loop's poll 8F:97D2 reads).
## `feed` applies a call's recorded outcome by name when its system file is absent.
extends "res://engine/pass/vm_fetch.gd"

var polls: Array = []
var poll_i := 0
var draw_states: Array = []
var feed: Callable                 # (site, target) -> applies the recorded outcome of an absent system's call
var hooks: Object = null           # the check's per-call observer (call_begin / call_end), optional


## The shared contract's interrupt hook (port-044): called at the entity loop's frame poll (where "poll", k = the
## polls so far), at every frame wait inside the pass (where "wait", k = the waits so far in the call) and between
## top-level calls (where "call:<i>", k = i). The observer (the per-pass replay: the recorded interrupt writes; the
## chain's native NMI) runs there.
var waits := 0


func interrupt_point(where: String, k: int) -> void:
	if hooks != null and hooks.has_method("interrupt_point"):
		hooks.interrupt_point(self, where, k)


## port-050: a store that reaches the VRAM ring end 7E:013D is a producer step of the run index (the observer takes
## the NMIs due before it)
func store(bus: int, v: int, w: int) -> void:
	if hooks != null and w > 0:
		var o: int = wram_off(bus & 0xFFFFFF)
		if o >= 0 and o <= 0x013D and o + w > 0x013D and hooks.has_method("run_ring"):
			hooks.run_ring(self)
	super.store(bus, v, w)
	# port-108: a store into bank $7F (the text boxes' tile buffers) counts toward a stepped call's NMI position
	# (runner.gd bank7f_store), after the bytes landed
	if hooks != null and w > 0 and wram_off(bus & 0xFFFFFF) >= 0x10000 and hooks.has_method("bank7f_store"):
		hooks.bank7f_store(self, w)


func call_begin(site: int, target: int) -> void:
	if hooks != null:
		hooks.call_begin(self, site, target)


func call_end(site: int, target: int, how: String) -> void:
	if hooks != null:
		hooks.call_end(self, site, target, how)

