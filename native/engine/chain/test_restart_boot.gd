## test_restart_boot.gd — port-184's restart boot timing choice (engine/chain/runner.gd restart_boot_bt),
## headless: at a defeat far exit the after-terminal boot takes the tape's boot_timing.restarts entries in order
## (one closed entry per defeat far exit, the entry's own boot_nmi/boot_seed through the tape clock's boot_inputs),
## and an attract reset between two defeats consumes no entry; the attract demo's soft reset (any other terminal
## pass) keeps the power-on timing, named as reused; a defeat far exit with no entry left — the entries exhausted
## or the tape carrying none — stops by name with RESTART_BOOT_STOP's wording (the seed draw 80:81C2 and the far
## exit named). Every field of the choice is read with .get(): a wrong choice fails a row, never the script.
## Usage: godot --headless --path native --script res://engine/chain/test_restart_boot.gd -- OUT.json
extends SceneTree

const Clock = preload("res://engine/chain/clock.gd")


class RestartRunner extends "res://engine/chain/runner.gd":
	func _init() -> void:
		pass


func _check(out: Dictionary, name: String, got, want) -> void:
	if str(got) != str(want):
		out.bad.append("%s: got %s want %s" % [name, str(got), str(want)])
	out.checks += 1


## the choice's four fields, read with .get() so a missing key fails the row instead of erroring the script
func choice(out: Dictionary, tag: String, d: Dictionary) -> void:
	_check(out, tag + ".stop", str(d.get("stop", "<missing>")), "")
	_check(out, tag + ".nmi", d.get("boot", {}).get("boot_nmi", null), d.get("want_nmi"))
	_check(out, tag + ".seed", d.get("boot", {}).get("boot_seed", null), d.get("want_seed"))
	_check(out, tag + ".lead", d.get("boot", {}).get("lead", null), -1)
	_check(out, tag + ".named", str(d.get("boot_timing", "<missing>")), str(d.get("want_name")))


func fixture(entries: Array) -> RestartRunner:
	var r := RestartRunner.new()
	r.clk = Clock.make({"clock": {"kind": "tape"}},
			{"passes": [{"f": 10, "nmi": []}], "modes": [{"f": 10, "nmi": {"setup": 0, "zone": 0}}]})
	r.restart_entries = entries
	return r


func entry(seed0: int, nmi0: int) -> Dictionary:
	return {"at_f": 9000 + seed0, "boot_f1": 9100 + seed0, "boot_nmi": [nmi0, nmi0 + 1],
			"boot_seed": [seed0, seed0 + 1], "boot_waits": 3 + seed0}


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		quit(2)
		return
	var out := {"checks": 0, "bad": []}
	var power_on := {"boot_nmi": [700, 701], "boot_seed": [7, 8], "lead": -1}
	var e0 := entry(11, 40)
	var e1 := entry(22, 50)
	var r := fixture([e0, e1])

	# a defeat far exit takes the restart entries in order: entry 0, then entry 1 (an attract reset between them
	# consumes nothing), each booted on the entry's own boot_nmi/boot_seed through the tape clock's boot_inputs
	var d0: Dictionary = r.restart_boot_bt(true, power_on, 0x808034)
	d0["want_nmi"] = e0.boot_nmi
	d0["want_seed"] = e0.boot_seed
	d0["want_name"] = "the restart's own (tape boot_timing.restarts[0])"
	choice(out, "defeat_0", d0)
	var attract_mid: Dictionary = r.restart_boot_bt(false, power_on, 0x808034)
	attract_mid["want_nmi"] = power_on.boot_nmi
	attract_mid["want_seed"] = power_on.boot_seed
	attract_mid["want_name"] = "the power-on path's (reused)"
	choice(out, "attract_between_defeats", attract_mid)
	var d1: Dictionary = r.restart_boot_bt(true, power_on, 0x808034)
	d1["want_nmi"] = e1.boot_nmi
	d1["want_seed"] = e1.boot_seed
	d1["want_name"] = "the restart's own (tape boot_timing.restarts[1])"
	choice(out, "defeat_1", d1)

	# the attract demo's soft reset on its own: the power-on timing, unchanged and named as reused
	var a: Dictionary = fixture([]).restart_boot_bt(false, power_on, 0x808034)
	a["want_nmi"] = power_on.boot_nmi
	a["want_seed"] = power_on.boot_seed
	a["want_name"] = "the power-on path's (reused)"
	choice(out, "attract", a)

	# a defeat far exit with the entries exhausted stops by name, the wording naming the seed draw and the far exit
	var x: Dictionary = r.restart_boot_bt(true, power_on, 0x808034)
	_check(out, "exhausted.stop", str(x.get("stop", "<missing>")), str(r.RESTART_BOOT_STOP % 0x808034))
	_check(out, "exhausted.names_seed_draw", str(x.get("stop", "")).contains("80:81C2"), true)
	_check(out, "exhausted.names_far_exit", str(x.get("stop", "")).contains("80:84C9"), true)

	# a tape with no restarts at all: the first defeat far exit stops by the same name
	var n: Dictionary = fixture([]).restart_boot_bt(true, power_on, 0x808034)
	_check(out, "no_restarts.stop", str(n.get("stop", "<missing>")), str(r.RESTART_BOOT_STOP % 0x808034))
	r.free()

	var failed: int = out.bad.size()
	print("restart_boot rows=%d failed=%d" % [out.checks, failed])
	var fh := FileAccess.open(str(args[0]), FileAccess.WRITE)
	if fh != null:
		fh.store_string(JSON.stringify(out) + "\n")
		fh.close()
	quit(1 if failed > 0 else 0)
