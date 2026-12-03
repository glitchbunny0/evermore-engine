## skeleton.gd — the frame-logic pass 8E:E3EF as a native skeleton (mission port-041).
##
## The pass in the original's order and branches (8E:E3EF..E48B): PHB/PHK/PLB, X, Y and dp $7E saved; 8C:F522; the
## $22EA bit 3 / $0104 bit 12 latch (ORA #$0020 into $22EA); the pass clock $0B19/$0B1B; $143E (0: the VM block,
## $FFFF: skip to 8E:E441, else 8E:E124 first); the VM loop 8C:D3E2, 91:C62E, the object pass 8F:AF5F, 91:BA84,
## 8F:950B; 8E:E5AE, 8C:89B7, 8F:8979, 8C:CA8E, the map pass 90:983E; the object runner on slot $0DED when $0CB5 is
## set; 8F:C5B3, 91:98EE, 90:DBC1, 90:D800, 8C:C7F9, 80:96BA, 90:98F2, 80:8FED, the entity loop 8F:97C8; dp $7E, Y, X,
## DB restored; RTL.
##
## Each top-level call goes through `call_system(site, target)`: a small system transcribed here (small.gd), a big
## system discovered by path (engine/<dir>/system.gd per the batch's shared contract: `ROUTINES` and
## `run(host, routine)`), or — the file absent — the call's recorded outcome fed by name through the host's `feed`
## Callable (the check prints the fed set per pass). The host is pass_host.gd (entity_host.gd's surface through the
## object pass's subclass chain, so every discovered system runs on the same memory).
extends RefCounted

const Small = preload("res://engine/pass/small.gd")
const Landed = preload("res://engine/pass/landed.gd")

## the big systems of the pass and the directory that ships each (shared contract of the batch)
const BIG := {0x8F97C8: "entity_loop", 0x8FAF5F: "objpass", 0x90983E: "mappass", 0x8FC5B3: "sprites",
		0x90D800: "sprites", 0x8096BA: "sprites"}
## the object runner's slot at 8E:E459 (LDY #$0DED before the JSL 90:80D2)
const RUNNER_SLOT := 0x0DED
## the pass's top-level call sites in program order (site -> target)
const SITES := [
	[0x8EE3F7, 0x8CF522], [0x8EE429, 0x8EE124], [0x8EE42D, 0x8CD3E2], [0x8EE431, 0x91C62E], [0x8EE435, 0x8FAF5F],
	[0x8EE439, 0x91BA84], [0x8EE43D, 0x8F950B], [0x8EE441, 0x8EE5AE], [0x8EE445, 0x8C89B7], [0x8EE449, 0x8F8979],
	[0x8EE44D, 0x8CCA8E], [0x8EE451, 0x90983E], [0x8EE45D, 0x9080D2], [0x8EE461, 0x8FC5B3], [0x8EE465, 0x9198EE],
	[0x8EE469, 0x90DBC1], [0x8EE46D, 0x90D800], [0x8EE471, 0x8CC7F9], [0x8EE475, 0x8096BA], [0x8EE479, 0x9098F2],
	[0x8EE47D, 0x808FED], [0x8EE481, 0x8F97C8],
]

var systems: Dictionary = {}      # target -> the discovered system script (null: absent, fed by name)
var found: Dictionary = {}        # target -> res:// path of the discovered file
var order: Array = []             # [site, target, how] of the calls this pass made ("small", "system", "fed")
var pass_outcome: Dictionary = {}  # the last plain call's outcome (small.gd / landed.gd: its decided values by name)


## Discovery by path: engine/<dir>/system.gd, kept when it lists the routine in ROUTINES.
func discover() -> void:
	systems = {}
	found = {}
	for t in BIG:
		var path := "res://engine/%s/system.gd" % BIG[t]
		systems[t] = null
		if FileAccess.file_exists(path):
			var s = load(path)
			if s != null and s.ROUTINES.has(t):
				systems[t] = s
				found[t] = path


## One pass from the host's current state (S after the caller's JSL push): the pass's decisions in order.
func run_pass(h) -> void:
	order = []
	var saved_dp7e := pass_enter(h)
	call_system(h, 0x8EE3F7, 0x8CF522)
	# 8E:E3FB: the $22EA bit 3 / $0104 bit 12 latch sets $22EA bit 5
	if (h.rd16(0x7E22EA) & 0x0008) != 0 and (h.rd16(0x7E0104) & 0x1000) != 0:
		h.store(0x7E22EA, h.rd16(0x7E22EA) | 0x0020, 2)
	# 8E:E417: the pass clock $0B19 (low word) / $0B1B (high word)
	var clock: int = (h.rd16(0x7E0B19) + 1) & 0xFFFF
	h.store(0x7E0B19, clock, 2)
	if clock == 0:
		h.store(0x7E0B1B, (h.rd16(0x7E0B1B) + 1) & 0xFFFF, 2)
	# 8E:E41F: the scene state $143E (0: the VM block; $FFFF: skip it; else 8E:E124 first)
	var scene_state: int = h.rd16(0x7E143E)
	if scene_state != 0xFFFF:
		if scene_state != 0:
			call_system(h, 0x8EE429, 0x8EE124)
			if int(h.get_meta("far_pc", -1)) >= 0 or not h.errors.is_empty():
				return
		call_system(h, 0x8EE42D, 0x8CD3E2)
		if int(h.get_meta("far_pc", -1)) >= 0:
			return                             # the cycle's non-returning exit to the main loop
		if h.has_meta("stop_at_name"):
			return                             # port-114: the run stops by name inside the VM call (8C:D2CE after the flight)
		call_system(h, 0x8EE431, 0x91C62E)
		call_system(h, 0x8EE435, 0x8FAF5F)
		call_system(h, 0x8EE439, 0x91BA84)
		call_system(h, 0x8EE43D, 0x8F950B)
	call_system(h, 0x8EE441, 0x8EE5AE)
	call_system(h, 0x8EE445, 0x8C89B7)
	call_system(h, 0x8EE449, 0x8F8979)
	call_system(h, 0x8EE44D, 0x8CCA8E)
	call_system(h, 0x8EE451, 0x90983E)
	# 8E:E455: the object runner on the slot $0DED while $0CB5 is set
	if h.rd16(0x7E0CB5) != 0:
		call_system(h, 0x8EE45D, 0x9080D2)
	call_system(h, 0x8EE461, 0x8FC5B3)
	call_system(h, 0x8EE465, 0x9198EE)
	call_system(h, 0x8EE469, 0x90DBC1)
	call_system(h, 0x8EE46D, 0x90D800)
	call_system(h, 0x8EE471, 0x8CC7F9)
	call_system(h, 0x8EE475, 0x8096BA)
	call_system(h, 0x8EE479, 0x9098F2)
	call_system(h, 0x8EE47D, 0x808FED)
	call_system(h, 0x8EE481, 0x8F97C8)
	pass_leave(h, saved_dp7e)


## 8E:E3EF / 8E:E485 — the pass saves the dp $7E word on entry and stores it back before its return (PHB/PHX/PHY
## and the data bank $8E for the systems leave nothing the systems or the caller read: each system takes its inputs
## as arguments and from memory).
func pass_enter(h) -> int:
	return h.rd16(0x00007E)


func pass_leave(h, saved_dp7e: int) -> void:
	h.store(0x00007E, saved_dp7e, 2)


## One top-level call, a plain function call: a small system (small.gd), the brightness step and the VM loop
## (landed.gd), a big system of another fence (engine/<dir>/system.gd), or - the file absent - the call's recorded
## outcome fed by name.
func call_system(h, site: int, target: int) -> void:
	# the shared contract's interrupt point between top-level calls (port-044): k = the calls run so far
	if h.has_method("interrupt_point"):
		h.interrupt_point("call:%d" % order.size(), order.size())
	if h.has_method("call_begin"):
		h.call_begin(site, target)
	var how := ""
	pass_outcome = {}
	if Small.ROUTINES.has(target):
		how = "small"
		if target == 0x8F8979:
			h.hud_status_bar()                 # hud.gd: the HUD
		else:
			pass_outcome = Small.run(h, target)
	elif target == 0x9080D2:
		how = "system"
		h.run_scripts(RUNNER_SLOT)            # objpass.gd: the object runner on the slot
	elif Landed.ROUTINES.has(target):
		how = "landed"
		pass_outcome = Landed.run(h, target)
	elif systems.get(target) != null:
		how = "system"
		systems[target].run(h, target)
	else:
		how = "fed"
		h.feed.call(site, target)
	order.append([site, target, how])
	if h.has_method("call_end"):
		h.call_end(site, target, how)
