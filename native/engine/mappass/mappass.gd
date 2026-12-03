## mappass.gd — the per-frame map pipeline and its replay-entry table.
extends "res://engine/mappass/anim_adapter.gd"

const CAMERA_EFFECT := 0x7E23C9
const CAMERA_MODE := 0x7E241F
const CAMERA_MODE_TABLE := 0x908E6D
## The map pass's routines by address, for the unit replays (mappass/system.gd): each is a function called with its
## inputs by value (the replay names them: test_mappass.gd). The pass itself calls map_pass().
const ROUTINE_FUNCTIONS := {
	0x90983E: "map_pass", 0x9098AA: "shake_step", 0x9098FF: "stream_background", 0x9099A1: "stream_row",
	0x909A00: "stream_column", 0x909A9D: "scroll_copy", 0x909E98: "camera_step", 0x909FCE: "follow",
	0x90A1B9: "zone_animation_entry", 0x90A421: "edit_schedule", 0x90A5D5: "setup_edit", 0x90A4AB: "edit_apply",
	0x90A6F4: "edit_scripts", 0x90CBB8: "palette_pass", 0x90D4A4: "fade_gate", 0x90D582: "colour_cycles",
	0x90D5AF: "cycle_slot", 0x808650: "vram_upload", 0x8085FA: "cgram_upload",
}


func map_pass() -> void:
	palette_pass()
	edit_schedule()
	if not skip_adapter:
		zone_animation_step()
	edit_scripts()
	shake_step()
	if not errors.is_empty():
		return
	var effect := rd16(CAMERA_EFFECT)
	if effect != 0:
		if effect & 0x8000:
			stop_arm(0x909875, 0x808E51)
		else:
			stop_arm(0x90986A if wrap16(effect - 1) == 0 else 0x90985D,
				0x91BCB3 if wrap16(effect - 1) == 0 else 0x91BCF4)
		return
	camera_step()
	var mode := rd16(CAMERA_MODE)
	var target := rom16(CAMERA_MODE_TABLE + 2 * mode)
	if target != 0x9A9D:
		stop_arm(0x909889, 0x900000 | target)
		return
	scroll_copy()
	stream_background()
	edit_apply()


## 90:A1B9: the zone animation step (a replay may set it aside: `skip_adapter`).
func zone_animation_entry() -> void:
	if not skip_adapter:
		zone_animation_step()


## One map-pass routine by its address with its inputs (`args`, in the function's parameter order).
func run_routine(addr: int, args: Array = []) -> void:
	if ROUTINE_FUNCTIONS.has(addr):
		callv(ROUTINE_FUNCTIONS[addr], args)
	else:
		errors.append("no map pass routine %06X" % addr)
