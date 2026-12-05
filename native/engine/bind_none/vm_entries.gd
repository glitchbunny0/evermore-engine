## vm_entries.gd - thin entries of the bind_none cards over the event VM's one-handler host (mission port-221).
##
## vm_ops/ops_vm.gd seats the landed VM on a host at a handler's entry (the slot, the queue indices and the program
## pointer from the cells, put back afterwards); the entries below add the two handler bodies pass/vm_adapter.gd keeps
## inline in its opcode loop.
extends "res://engine/vm_ops/ops_vm.gd"


## 8C:EAEB - opcode A9, the selected object's property dispatch (vm_adapter's _op_a9 over the seated program pointer).
func property_dispatch() -> bool:
	vmx_continue_slot = true
	_op_a9()
	_put_back()
	return vmx_continue_slot


## 8F:CD0D - the object animation call for the object in dp $4C (vm_adapter's _call_cd0d).
func object_animation_call() -> void:
	_call_cd0d(rd16(0x4C))
	_put_back()
