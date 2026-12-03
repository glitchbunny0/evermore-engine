## system.gd — compose the readable map pass onto a frame-pass host.
extends RefCounted

const MapPass = preload("res://engine/mappass/mappass.gd")
const ROUTINES := [0x90983E]
const HOST_STATE := ["A", "X", "Y", "S", "DB", "C", "Z", "N", "V", "m8", "x8", "mul_a", "mul_b", "product"]


## One map-pass routine on the host's memory (composition): the pass's call 90:983E and the replays' entries, each a
## function called with its inputs by value (`args`).
static func run(host, routine: int, args: Array = []):
	var mp = CameraModes.new(); mp.skip_adapter = host.has_meta("skip_map_animation")
	mp.mem = host.mem; mp.own = host.own; mp.rom = host.rom; mp.io = host.io
	mp.events = host.events; mp.errors = host.errors; mp.unrecorded = host.unrecorded; mp.draw = host.draw
	if host.has_method("interrupt_point"):
		mp.set_meta("pass_host", host)
	for name in HOST_STATE:
		mp.set(name, host.get(name))
	if not ROUTINES.has(routine) and not MapPass.ROUTINE_FUNCTIONS.has(routine) \
			and not CameraModes.MODE_FUNCTIONS.has(routine):
		host.errors.append("map pass system: no routine %06X" % routine); return
	mp.run_routine(routine, args)
	return mp


## port-104: the map pass with the camera modes of the prologue's scene. The pass's camera-mode dispatch 90:9889
## (JSR ($8E6D,X) on the mode word 7E:241F) reaches, besides the plain copy 90:9A9D, the parallax copies 90:9B7A
## (background 1 takes the parallax position, background 2 the camera's) and 90:9B93 (the other way round); the
## streaming (90:98FF) and the map edits (90:A4AB) follow every mode as in the original.
class CameraModes extends "res://engine/mappass/mappass.gd":
	const MODE_PLAIN := 0x9A9D
	const MODE_PARALLAX_BG1 := 0x9B7A
	const MODE_PARALLAX_BG2 := 0x9B93
	const PARALLAX_ORIGIN_X := 0x7E2417      # the parallax origin subtracted from the camera
	const PARALLAX_ORIGIN_Y := 0x7E2419
	const PARALLAX_BIAS := 0x000F3A          # added to the origin distance times 16
	const PARALLAX_RATE_X := 0x7E22FA        # the signed 8-bit rate the hardware multiplier takes
	const PARALLAX_RATE_Y := 0x7E22FB
	const PARALLAX_BASE_X := 0x7E241B        # added to the product's middle word
	const PARALLAX_BASE_Y := 0x7E241D
	const PARALLAX_X := 0x12                 # dp scratch words the routine leaves
	const PARALLAX_Y := 0x14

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
		match target:
			MODE_PLAIN:
				scroll_copy()
			MODE_PARALLAX_BG1:
				parallax_copy_bg1()
			MODE_PARALLAX_BG2:
				parallax_copy_bg2()
			_:
				stop_arm(0x909889, 0x900000 | target)
				return
		stream_background()
		edit_apply()

	## The camera modes by address (the map redraw 90:953C dispatches on the same table: objpass.gd)
	const MODE_FUNCTIONS := {0x909B7A: "parallax_copy_bg1", 0x909B93: "parallax_copy_bg2"}

	func run_routine(addr: int, args: Array = []) -> void:
		if MODE_FUNCTIONS.has(addr):
			callv(MODE_FUNCTIONS[addr], args)
		else:
			super.run_routine(addr, args)

	## 90:9B7A
	func parallax_copy_bg1() -> void:
		parallax_position()
		put16(BG1_SCROLL_X, rd16(PARALLAX_X))
		put16(BG2_SCROLL_X, rd16(CAMERA_X))
		put16(BG1_SCROLL_Y, rd16(PARALLAX_Y))
		put16(BG2_SCROLL_Y, wrap16(rd16(CAMERA_Y) - 1))

	## 90:9B93
	func parallax_copy_bg2() -> void:
		parallax_position()
		put16(BG1_SCROLL_X, rd16(CAMERA_X))
		put16(BG2_SCROLL_X, rd16(PARALLAX_X))
		put16(BG1_SCROLL_Y, wrap16(rd16(CAMERA_Y) - 1))
		put16(BG2_SCROLL_Y, rd16(PARALLAX_Y))

	## 90:9BAC: per axis, ((camera - origin) * 16 + bias) times the signed rate on the hardware multiplier
	## ($211B low then high, $211C), the product's middle word ($2135) plus the base; the y result one less.
	func parallax_position() -> void:
		put16(PARALLAX_X, parallax_axis(CAMERA_X, PARALLAX_ORIGIN_X, PARALLAX_RATE_X, PARALLAX_BASE_X))
		put16(PARALLAX_Y, wrap16(parallax_axis(CAMERA_Y, PARALLAX_ORIGIN_Y, PARALLAX_RATE_Y, PARALLAX_BASE_Y) - 1))

	func parallax_axis(camera: int, origin: int, rate_cell: int, base: int) -> int:
		var factor := wrap16(wrap16(rd16(camera) - rd16(origin)) * 16 + rd16(PARALLAX_BIAS))
		store(0x00211B, factor & 0xFF, 1)
		store(0x00211B, factor >> 8, 1)
		var rate := rd8(rate_cell)
		store(0x00211C, rate, 1)
		var product := signed16(factor) * signed8(rate)
		return wrap16(((product >> 8) & 0xFFFF) + rd16(base))

	static func signed16(v: int) -> int:
		return v - 0x10000 if v & 0x8000 else v

	static func signed8(v: int) -> int:
		return v - 0x100 if v & 0x80 else v
