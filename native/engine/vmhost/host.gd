## host.gd — the engine hosts of the event VM's demo opcodes as native callees (missions port-040, port-060).
##
## The hosts are readable logic (routines.gd); this file is their entry surface:
##   HOSTS        the engine routines the VM's handlers call that run natively here (target -> name)
##   run_for_vm   the bridge: one host call over the VM's memory (VM mode)
##   run_host     one host call from the host's own registers and memory (unit replays)
## In VM mode each call runs its readable routine with the handler's inputs by role (vmx_run_routine). The unit
## replays enter a routine from recorded registers through one seam per routine (h_XXXXXX, run_host's ENTRIES): those
## seams live with the harness (test_vmhost_seams.gd); the far jump's seam h_8084C9 stays here (VM mode runs it too).
## LIVE_OUTPUTS names the exit registers a caller outside this directory reads; README.md lists them.
##
##   unit mode  (vm == null): memory is the recorded read set (`mem`), a read outside it is an error by name
##              (`unrecorded`).
##   VM mode    (vm set by run_for_vm): a WRAM read falls through to the VM's state (its own stores over the call's
##              bank-$7E base image) and to the call's bank-$7F image; the host's stores land in `own` and are handed
##              to the VM after the return; the declared live exit registers become the handler's.
extends "res://engine/vmhost/hosts.gd"

const vmx_Handlers = preload("res://engine/vm/handlers.gd")

const HOSTS := {
	0x8FA8E4: "object_def_select", 0x8FC266: "object_position_call", 0x8FAA33: "object_move_abs",
	0x8FAA84: "object_move_rel", 0x8FCCE2: "object_call_CCE2", 0x8FC03A: "object_call_C03A",
	0x8FCD0D: "object_call_CD0D", 0x8CD0F6: "text_select_rotating", 0x8CC8E4: "text_log",
	0x8FDE42: "object_create_alt", 0x8CA144: "submode_call", 0x90A372: "cell_list_limit",
	0x8084C9: "far_jump",
	# more logic callees of the same opcodes: the object creation (the landed objpass.gd transcription, by
	# composition), the zone animation retarget, the text record select and the text record's open/close latches
	0x8FB045: "object_create", 0x90A2A7: "zone_anim_retarget", 0x8CD0B8: "text_select",
	0x8CC906: "record_prepare", 0x8CC920: "run_wait_close",
}
## The exit registers some caller outside this directory reads after the call (handlers.gd / vm_adapter.gd /
## chain/runner.gd; README.md names the lines). Every other exit register is dead.
const LIVE_OUTPUTS := {0x8FB045: ["x"]}
## Handlers that run with DB = $80 (their dispatch arm sets it: 8C:DC79, DDF3, DD71, EAD0); every other handler
## runs with DB = $7E.
const DB80_OPS := [0x47, 0x51, 0x52, 0x55, 0x9A]
const FAR_END := 0x808034
const VM_STACK := 0x1F00
const HANDLER_BANK := 0x8C

var vm = null                     # the VM in VM mode (null in unit mode)
var img7f := PackedByteArray()    # VM mode: the call's bank-$7F image
var far_pc := -1                  # 80:84C9: the pc it leaves to (JML 80:8034)


func rd8(bus: int) -> int:
	if vm == null:
		return super.rd8(bus)
	bus &= 0xFFFFFF
	var o := wram_off(bus)
	if o < 0:
		return super.rd8(bus)
	if own.has(o):
		return own[o]
	if view.has(o):
		return view[o]
	if o < 0x10000:
		return vm.rd8(o)
	if vm.mem7f.has(o):
		return vm.mem7f[o]
	if o - 0x10000 < img7f.size():
		return img7f[o - 0x10000]
	unrecorded[o] = true
	return 0


## The entry table: each host routine's seam by the routine's address (data: the targets the handlers call).
const ENTRIES := {
	0x8FA8E4: "h_8FA8E4", 0x8FC266: "h_8FC266", 0x8FAA33: "h_8FAA33", 0x8FAA84: "h_8FAA84", 0x8FCCE2: "h_8FCCE2",
	0x8FC03A: "h_8FC03A", 0x8FDE42: "h_8FDE42", 0x8CA144: "h_8CA144", 0x90A372: "h_90A372", 0x8084C9: "h_8084C9",
	0x8FB045: "f_8FB045", 0x90A2A7: "h_90A2A7", 0x8CD0B8: "h_8CD0B8", 0x8CC906: "h_8CC906", 0x8CC920: "h_8CC920",
	0x8FCD0D: "h_8FCD0D", 0x8CD0F6: "h_8CD0F6", 0x8CC8E4: "h_8CC8E4",
}


## One host call (the caller's JSL has pushed its return address; the seam's RTL pops it).
func run_host(target: int) -> void:
	if not ENTRIES.has(target):
		errors.append("vmhost: %06X is not one of the hosts" % target)
		return
	call(ENTRIES[target])


## VM mode, one call of `target` for the VM's handler of opcode `op`, handed its inputs by role (`inputs`, the roles
## of vm/handlers.gd vmx_CALL_INPUTS): the readable routine runs over the VM's memory, its stores (stack scratch
## excluded) are handed to the VM, and the call's record for the checks carries the live results by the column they
## leave in (LIVE_OUTPUTS).
func run_for_vm(the_vm, target: int, op: int, draws_in: Array, inputs: Dictionary = {}) -> Dictionary:
	vm = the_vm
	# the inputs by the column the original passes them in (the check's diagnostic record; the routine takes them
	# by role)
	var entry := {"a": 0, "x": 0, "y": 0}
	var columns: Dictionary = vmx_Handlers.vmx_CALL_INPUTS.get(target, {})
	for role in inputs:
		for col in columns.get(role, []):
			entry[str(col).to_lower()] = int(inputs[role]) & 0xFFFF
	_begin_call(draws_in)
	var results := vmx_run_routine(target, inputs)
	var rec := {"t": target, "writes": _hand_writes_to_vm(), "io": io.duplicate(), "events": events.duplicate(),
			"errors": errors.duplicate(), "far_pc": far_pc, "unrecorded": unrecorded.keys(),
			"live": LIVE_OUTPUTS.get(target, []), "a0": entry.a, "x0": entry.x, "y0": entry.y, "c0": false}
	rec.merge(results)
	vm = null
	return rec


## VM mode: the readable routine of `target` with the handler's inputs; returns the live results by column.
func vmx_run_routine(target: int, inputs: Dictionary) -> Dictionary:
	match target:
		0x8FA8E4:
			vmh().select_walk_class_at_target()
		0x8FC266:
			vmh().place_at_target()
		0x8FAA33:
			vmh().move_to_target(int(inputs.get("wake", 0)))
		0x8FAA84:
			vmh().move_by_offset(int(inputs.get("wake", 0)))
		0x8FCCE2:
			vmh().stop_scripted_move()
		0x8FCD0D:
			vmh().halt_object()
		0x8FC03A:
			vmh().add_to_counter(int(inputs.get("object", 0)), int(inputs.get("amount", 0)))
		0x8FDE42:
			vmh().create_in_alternate_ring()
		0x8CA144:
			vmh().select_font(int(inputs.get("font", 0)))
		0x90A372:
			vmh().set_cell_list_limit(int(inputs.get("list", 0)), int(inputs.get("limit", 0)))
		0x90A2A7:
			vmh().retarget_zone_animations()
		0x8CD0B8:
			vmh().select_text(int(inputs.get("text", 0)))
		0x8CD0F6:
			vmh().select_text_rotating(int(inputs.get("text", 0)))
		0x8CC8E4:
			vmh().log_text_pointer()
		0x8CC906:
			vmh().open_text_record()
		0x8CC920:
			vmh().close_text_record()
		0x8FC279:
			vmh().commit_position()
		0x8085D8:
			vmh().settle_two_frames()
		0x8FB045:
			return {"x": vmx_create_object()}
		0x8084C9:
			h_8084C9()
		_:
			errors.append("vmhost: %06X is not one of the hosts" % target)
	return {}


## 8F:B045, the object creation (objpass.gd create_object): returns the created object.
func vmx_create_object() -> int:
	return create_object() & 0xFFFF


func _begin_call(draws_in: Array) -> void:
	mem = {}
	reset()
	draws = draws_in
	draw_i = 0
	far_pc = -1


## The call's stores, stack scratch below the entry S excluded, handed to the VM (bank $7E, bank $7F).
func _hand_writes_to_vm() -> Array:
	var writes := []
	var cells: Array = own.keys()
	cells.sort()
	for o in cells:
		if o <= VM_STACK and VM_STACK - o < 0x200:
			continue
		writes.append([o, own[o]])
		if o < 0x10000:
			vm.mem[o] = own[o]
		else:
			vm.mem7f[o] = own[o]
	return writes


## 80:84C9, the attract cycle's exit: the stores, then the soft-reset marker word 1 the original leaves at the top
## of the reset stack ($1FFE: LDX #$1FFF / TXS / PEA $0001), read back by the main loop's soft-reset entry
## (chain/boot_host.gd boot_entry_marker), and the jump to the main loop at 80:8034 (no return).
const SOFT_RESET_MARKER_CELL := 0x001FFE
func h_8084C9() -> void:
	vmh().leave_attract_cycle()
	store(SOFT_RESET_MARKER_CELL, 0x0001, 2)
	far_pc = FAR_END
