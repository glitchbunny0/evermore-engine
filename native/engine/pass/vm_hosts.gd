## vm_hosts.gd — the VM's engine hosts (engine/vmhost/host.gd) on the pass host (missions port-041 round 2, port-060).
## host.gd runs a host over the VM's memory (`run_for_vm`); the pass's VM is the adapter (vm_adapter.gd) whose
## memory is the pass host, so every WRAM read (bank $7E and $7F) the host makes that its own stores do not cover
## reads the pass host, and its stores, which run_for_vm hands to the VM after the return, are stored on the pass
## host by the adapter. The pass adds two VM-mode targets (the position commit 8F:C279 and the pause settle 80:85D8), the
## frame waits' interrupt point (the pass host's provider runs the NMI there) and 90:CD19 for the object creation.
extends "res://engine/vmhost/host.gd"

var P = null                      # the pass host

const land_VM_ONLY := [0x8FC279, 0x8085D8]   # VM-mode only: run_for_vm runs both, no unit seam


## The pass adds two VM-mode targets to the hosts (8F:C279, the position commit of opcode 42; 80:85D8, the pause
## settle): the VM bridge (run_for_vm) runs both; they have no unit-entry seam.
static func supports(target: int) -> bool:
	return HOSTS.has(target) or land_VM_ONLY.has(target)


## A unit replay enters the hosts by their seams (ENTRIES); the two VM-mode targets have none, and no run entered them.
func run_host(target: int) -> void:
	if land_VM_ONLY.has(target):
		errors.append("vmhost: %06X runs in VM mode only" % target)
	else:
		super.run_host(target)


## The frame wait's interrupt point: the pass host's provider runs the NMI here (the shared contract's "wait").
func vmh_frame_interrupt() -> void:
	if P != null and P.has_method("interrupt_point"):
		P.interrupt_point("wait", int(P.waits))
		P.waits = int(P.waits) + 1


## 90:CD19 for a new object (objpass.gd create_object): the scene-start object's palette (vmhost/routines.gd).
## The recorded request leaves no modelled condition bit (no spawn follows a scene-start creation).
func new_object_palette(_slot: int) -> bool:
	vmh().init_object_palette()
	return false


func rd8(bus: int) -> int:
	if vm == null or P == null:
		return super.rd8(bus)
	bus &= 0xFFFFFF
	var o := wram_off(bus)
	if o < 0:
		return super.rd8(bus)
	if own.has(o):
		return own[o]
	if view.has(o):
		return view[o]
	return P.rd8(0x7E0000 + o)
