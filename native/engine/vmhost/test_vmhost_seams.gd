## test_vmhost_seams.gd — the unit replays' entry seams of the VM's engine hosts (harness side, port-075).
##
## The unit replays (test_vmhost.gd, vm_demo_check.py units) enter each host routine from a recorded call's registers:
## each seam takes the routine's inputs from the registers the original passes them in, runs the readable routine
## (routines.gd) and returns like the original (its RTL pops the recorded return address). The engine's VM mode calls
## the routines directly with named inputs (host.gd vmx_run_routine); nothing under native/engine loads this file.
extends "res://checks/cpu/vmhost_cpu.gd"   # port-079: host.gd + the harness register file


# seam: 8F:A8E4 (inputs in dp $46/$48; no live output)
func h_8FA8E4() -> void:
	vmh().select_walk_class_at_target()
	rtl()


# seam: 8F:C266 (inputs in dp $4C/$46/$48)
func h_8FC266() -> void:
	vmh().place_at_target()
	rtl()


# seam: 8F:AA33, input A = the wake mask
func h_8FAA33() -> void:
	vmh().move_to_target(A)
	rtl()


# seam: 8F:AA84, input A = the wake mask
func h_8FAA84() -> void:
	vmh().move_by_offset(A)
	rtl()


# seam: 8F:CCE2 (input in dp $4C)
func h_8FCCE2() -> void:
	vmh().stop_scripted_move()
	rtl()


# seam: 8F:CD0D (input in dp $4C; port-108)
func h_8FCD0D() -> void:
	vmh().halt_object()
	rtl()


# seam: 8F:C03A, inputs Y = the object, A = the amount
func h_8FC03A() -> void:
	vmh().add_to_counter(Y, A)
	rtl()


# seam: 8F:DE42 (inputs in dp $02/$08/$46/$48); the full-ring arm leaves through 8C:C8E4's RTL, the same return
func h_8FDE42() -> void:
	vmh().create_in_alternate_ring()
	rtl()


# seam: 8C:A144, input X = the font record offset
func h_8CA144() -> void:
	vmh().select_font(X)
	rtl()


# seam: 90:A372, inputs X = the cell list, A = the requested frame
func h_90A372() -> void:
	vmh().set_cell_list_limit(X, A)
	rtl()


# seam: 90:A2A7 (inputs in dp $06/$0A/$0C)
func h_90A2A7() -> void:
	vmh().retarget_zone_animations()
	rtl()


# seam: 8C:D0B8, input A = the text record
func h_8CD0B8() -> void:
	vmh().select_text(A)
	rtl()


# seam: 8C:D0F6, input A = the text record (port-108)
func h_8CD0F6() -> void:
	vmh().select_text_rotating(A)
	rtl()


# seam: 8C:C8E4 (no register input; port-108)
func h_8CC8E4() -> void:
	vmh().log_text_pointer()
	rtl()


# seam: 8C:C906 (no register input)
func h_8CC906() -> void:
	vmh().open_text_record()
	rtl()


# seam: 8C:C920 (no register input; the carry passes through untouched, as in the original)
func h_8CC920() -> void:
	vmh().close_text_record()
	rtl()


# port-079: moved unchanged from engine/objpass/objpass.gd (the engine's VM mode calls vmx_create_object).
# seam: object creation (VM host 8C:E0DA, the spawner); X live (the new object), A and Y as its last legacy call
# (90:CD7F) left them; bank $7E for the legacy callees, the caller's bank given back.
func f_8FB045() -> void:
	var caller_bank := DB
	DB = 0x7E
	X = create_object()
	DB = caller_bank
	rtl()
