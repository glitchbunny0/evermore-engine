## system.gd — the object pass 8F:AF5F as a top-level system of the frame-logic pass 8E:E3EF (mission port-037),
## per the shared contract: `ROUTINES` lists the entry addresses, `run(host, routine)` runs one call from the host's
## current registers and memory (an objpass.gd host: entity_host.gd's surface by composition) and returns with the
## original's exit registers and writes. The whole subtree is transcribed (objpass.gd over anim.gd); a routine runs
## from a recording only when the caller feeds it by name (`absent`, named by the check).
extends RefCounted

const ROUTINES := [0x8FAF5F]
const TRANSCRIBED := [0x8FAF5F, 0x8F91E6, 0x8F9441, 0x8F8388, 0x8F855D, 0x8FDD65, 0x8FDBDE, 0x8FDC7A, 0x8FAC34,
		0x90A655, 0x90DE81, 0x9080D2, 0x8F911A, 0x8FC185,
		# anim.gd: the animation step 8F:CBB3 and its subtree
		0x8FCBB3, 0x80AE77, 0x8F9828, 0x8F9855, 0x8F98AF, 0x8F9BC6, 0x8F9BD5, 0x8F9D6E, 0x8FA73B, 0x8FA75B, 0x8FA914,
		0x8FA92E, 0x8FA9B6, 0x8FAABC, 0x8FAB1F, 0x8FD169, 0x8FD645, 0x8FD678, 0x8FD731, 0x8FD7D9, 0x8FD823, 0x8FD932,
		0x8FD97B, 0x8FDA51]


static func run(host, routine: int) -> void:
	if not (ROUTINES.has(routine) or TRANSCRIBED.has(routine)):
		host.errors.append("objpass system: routine %06X is not an entry of this system" % routine)
		return
	if not host.has_method("object_pass"):
		host.errors.append("objpass system: the host is not an objpass host")
		return
	if routine == 0x8FAF5F:
		host.object_pass()                 # the pass's call: a plain function call (port-079)
	else:
		host.run_routine(routine)          # a unit replay's entry (test_objpass.gd ObjUnitHost seams)
