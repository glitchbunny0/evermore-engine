## test_ring.gd — the ring menu (ring.gd) on the original's recorded ring (mission port-146). No recorded value
## enters engine logic: the replay starts the native ring from the original's WRAM at the pass loop's ring arm and
## compares the native WRAM at every frame wait with the original's image at the same wait.
## usage: godot --headless --path native --script res://engine/ring/test_ring.gd -- JOB OUT
## JOB (json): rom, images (raw concatenated 128 KiB WRAM images: [0] the arm, then one per frame wait, the last
## at the loop's next pass call), rows (one row per image: frame, pc), pad ([frame, word] rows), pad_shift (the
## frame offset of an NMI's pad word from the waiting frame), resync (true: every frame starts from the original's
## image = a per-frame replay; false: the ring runs on its own state = the composed replay), dog, plant ([cell,
## xor] of the arm image, a negative control), skip (cells excluded: [first, last] ranges).
## Selftests (no job): synthetic checks of the ring's arithmetic.
extends SceneTree

const ModeHost = preload("res://engine/chain/mode_host.gd")
const Ring = preload("res://engine/ring/ring.gd")
const Windows = preload("res://engine/ring/windows.gd")
const Nmi = preload("res://engine/chain/nmi.gd")

class Observer:
	var t                                   # the test
	func interrupt_point(h, where: String, _k: int) -> void:
		t.point(h, where, _k)

var images := PackedByteArray()
var rows: Array = []
var pad := {}
var pad_shift := 1
var resync := false
var skip: Array = []
var i := 0
var out_rows: Array = []
var compared := 0
var equal := 0
var first_bad = null
var nmis := 0
var overruns := 0
var overrun_at := -1                    # the image index whose frames took overrun NMIs
var overrun_n := 0                      # the overrun NMIs taken after image overrun_at


func image(k: int) -> PackedByteArray:
	return images.slice(k * 0x20000, (k + 1) * 0x20000)


func skipped(o: int) -> bool:
	for r in skip:
		if o >= int(r[0]) and o <= int(r[1]):
			return true
	return false


func host_image(h) -> PackedByteArray:
	var im := PackedByteArray()
	im.resize(0x20000)
	for o in h.mem:
		im[int(o)] = int(h.mem[o])
	for o in h.own:
		im[int(o)] = int(h.own[o])
	return im


func load_image(h, im: PackedByteArray) -> void:
	h.mem = {}
	for o in im.size():
		h.mem[o] = im[o]
	h.own = {}
	h.view = {}


func point(h, where: String, _k: int = 0) -> void:
	if where == "wait":
		i += 1
		var got := host_image(h)
		var row := {"i": i, "frame": -1, "diffs": 0, "first": []}
		if i < rows.size():
			var want := image(i)
			row.frame = int(rows[i].frame)
			var n := 0
			var first: Array = []
			for o in 0x20000:
				if got[o] != want[o] and not skipped(o):
					n += 1
					if first.size() < 12:
						first.append(["%05X" % o, got[o], want[o]])
			row.diffs = n
			row.first = first
			compared += 1
			if n == 0:
				equal += 1
			elif first_bad == null:
				first_bad = row
			if resync:
				load_image(h, want)
		else:
			row["beyond"] = true
		out_rows.append(row)
		run_nmi(h, int(row.frame))
	elif where == "ring_overrun":
		if not overrun_due(_k):
			return
		overrun_n += 1
		overruns += 1
		run_nmi(h, int(rows[mini(i, rows.size() - 1)].frame))


## port-147: the recording's clock says how many frames after image i took their NMI inside their work: the
## frames the next image is on beyond a frame ending at its wait (the arm and the first wait share a frame).
## `asked` bit 1: the point leaves the last of those frames to a later point (runner.gd RING_LEAVE_LAST).
func overrun_due(asked: int) -> bool:
	if i + 1 >= rows.size():
		return false
	if overrun_at != i:
		overrun_at = i
		overrun_n = 0
	var step := int(rows[i + 1].frame) - int(rows[i].frame)
	var left := step - (0 if i == 0 else 1) - overrun_n
	return left > (1 if (asked & 2) != 0 else 0)


func run_nmi(h, frame: int) -> void:
	nmis += 1
	Nmi.run(ModeHost.HostMem.new(h), int(pad.get(frame + pad_shift, 0)))


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		var res := selftests()
		print(JSON.stringify(res))
		quit(0 if bool(res.ok) else 1)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if typeof(job) != TYPE_DICTIONARY:
		print("job not readable")
		quit(2)
		return
	if job.has("leaves"):
		run_leaves(job)
	if not job.has("images"):
		quit(0)
		return
	var h = ModeHost.new()
	h.rom = FileAccess.get_file_as_bytes(str(job.rom))
	images = FileAccess.get_file_as_bytes(str(job.images))
	rows = JSON.parse_string(FileAccess.get_file_as_string(str(job.rows)))
	for r in job.get("pad", []):
		pad[int(r[0])] = int(r[1])
	pad_shift = int(job.get("pad_shift", 1))
	resync = bool(job.get("resync", false))
	skip = job.get("skip", [])
	var arm := image(0)
	for p in job.get("plant", []):
		arm[int(p[0])] = arm[int(p[0])] ^ int(p[1])
	load_image(h, arm)
	h.me_sound_native = true
	var ob := Observer.new()
	ob.t = self
	h.hooks = ob
	var ring = Ring.new(h)
	var t0 := Time.get_ticks_msec()
	if bool(job.get("shop", false)):
		ring.shop(int(job.stack_top))
	else:
		ring.pass_loop_arm(bool(job.get("dog", false)))
	# the loop's next pass call (8E:E514): the last image
	var final := {"compared": false}
	if rows.size() > 0 and not bool(job.get("no_final", false)):
		var got := host_image(h)
		var want := image(rows.size() - 1)
		var n := 0
		var first: Array = []
		for o in 0x20000:
			if got[o] != want[o] and not skipped(o):
				n += 1
				if first.size() < 12:
					first.append(["%05X" % o, got[o], want[o]])
		final = {"compared": true, "diffs": n, "first": first}
	var res := {"waits": i, "images": rows.size(), "compared": compared, "equal": equal, "first_bad": first_bad,
			"final": final, "nmis": nmis, "overruns": overruns, "errors": h.errors, "resync": resync,
			"wall_ms": Time.get_ticks_msec() - t0}
	var f := FileAccess.open(args[1], FileAccess.WRITE)
	f.store_line(JSON.stringify(res))
	for r in out_rows:
		f.store_line(JSON.stringify(r))
	f.close()
	print(JSON.stringify({"waits": i, "compared": compared, "equal": equal, "final": final.get("diffs", -1),
			"errors": h.errors.slice(0, 3), "first_bad": first_bad}))
	quit(0)


## Synthetic checks of the ring's arithmetic (no ROM).
func selftests() -> Dictionary:
	return _selftests()


class LeafObserver:
	var waits := 0
	func interrupt_point(_h, where: String, _k: int) -> void:
		if where == "wait" or where == "ring_overrun":
			waits += 1


## The leaf replays: each recorded call of a wait-free ring routine from its entry image, its register inputs by
## value; one output row per call: the cells it changed (value differs from the entry image), its result.
func run_leaves(job: Dictionary) -> void:
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var ims := FileAccess.get_file_as_bytes(str(job.leaf_images))
	var f := FileAccess.open(str(job.leaf_out), FileAccess.WRITE)
	var k := 0
	for leaf in job.leaves:
		var im := ims.slice(k * 0x20000, (k + 1) * 0x20000)
		k += 1
		var h = ModeHost.new()
		h.rom = rom
		load_image(h, im)
		h.me_sound_native = true
		var ob := LeafObserver.new()
		h.hooks = ob
		var ring = Ring.new(h)
		var windows = Windows.new(ring)
		var result = null
		var a: int = int(leaf.a) & 0xFFFF
		var x: int = int(leaf.x) & 0xFFFF
		match str(leaf.r):
			"8E9BF4": ring.gather_shop_entries()
			"90CCC7": ring.clear_shop_palettes()
			"8E99D2": ring.gather_items()
			"8E9B6F": ring.gather_spells()
			"8E9B3A": ring.gather_allies()
			"8CC7BB": result = ring.count_flags()
			"8CC7DE": result = ring.sum_counters()
			"90CCD8": ring.reset_sprite_palettes()
			"90D013": ring.dim_screen()
			"8EAEBC": ring.create_icons()
			"90CF10": result = ring.palette_slot(a)
			"90CFDB": ring.load_palette(a, x)
			"8EB33D": ring.place_icons()
			"8EB520": ring.centre_sprite()
			"90987B": ring.map_step()
			"90D043": ring.zone_colours()
			"90CC8C": ring.restore_sprite_palettes()
			"8CC906": ring.open_text_record()
			"8CC920": ring.close_text_record()
			"90CD0F": ring.free_palette_slots()
			"80B255": result = ring.number_text()
			"80B2B9": ring.number_bcd()
			# port-149: the windows' wait-free routines (windows.gd)
			"8CBA8C": windows.highlight_panel(ring.word(0x02), ring.word(0x04), ring.word(0x06), ring.word(0x08))
			"8D99E8": windows.skills_icons()
			"8D93B4": windows.skills_header_sprites()
			"8D99C5": windows.skills_hand_sprite()
			"8D8734": windows.behaviour_markers()
			"8D870E": windows.behaviour_arrows()
			"8D8817": windows.emit_sprites(Windows.win_BEHAVIOUR_HEADER_SPRITES)
			"8D8851": windows.emit_sprites(Windows.win_BEHAVIOUR_LABEL_SPRITES)
			_:
				h.errors.append("no leaf adapter for %s" % str(leaf.r))
		if ob.waits != 0:
			h.errors.append("a wait-free routine took %d frame waits" % ob.waits)
		var changed: Array = []
		for o in h.own:
			if int(h.own[o]) != im[int(o)]:
				changed.append([int(o), int(h.own[o])])
		f.store_line(JSON.stringify({"r": str(leaf.r), "changed": changed, "result": result, "errors": h.errors}))
	f.close()


func _selftests() -> Dictionary:
	var rows_ := []
	# position_angle: (p x $80) << 1 / count = 256 p / count
	rows_.append(["angle_0_of_6", Ring.position_angle(0, 6) == 0])
	rows_.append(["angle_1_of_6", Ring.position_angle(1, 6) == 42])
	rows_.append(["angle_5_of_6", Ring.position_angle(5, 6) == 213])
	rows_.append(["angle_div0", Ring.position_angle(1, 0) == 0xFFFF])
	rows_.append(["product_low_times_high", Ring.product_of(0x0380) == 0x180])
	rows_.append(["swap", Ring.swap16(0x12AB) == 0xAB12])
	rows_.append(["negative", Ring.negative(0x8000) and not Ring.negative(0x7FFF)])
	# the weapon ring's mark (8E:AE13): another entry marked, the entry marked again (taken back), none marked
	rows_.append(["mark_new", Ring.mark_after_b(0xFFFF, 0) == 0 and Ring.mark_after_b(1, 0) == 0])
	rows_.append(["mark_taken_back", Ring.mark_after_b(0, 0) == 0xFFFF])
	# the behaviour window's boy marker (8D:861B up to 6, 8D:869A down to 0)
	rows_.append(["marker_down", Windows.marker_step(2, true) == 3 and Windows.marker_step(6, true) == 6])
	rows_.append(["marker_up", Windows.marker_step(2, false) == 1 and Windows.marker_step(0, false) == 0])
	# the scales (8D:863F / 8D:86B8): by 2, up to the level's bound (level 1: 0, 2), down to 0
	rows_.append(["scale_down_up", Windows.scale_step(0, 1, true) == 2 and Windows.scale_step(2, 1, true) == 2
			and Windows.scale_step(0, 0, true) == 0 and Windows.scale_step(0, 3, true) == 2])
	rows_.append(["scale_back", Windows.scale_step(2, 1, false) == 0 and Windows.scale_step(0, 1, false) == 0])
	var ok := true
	for r in rows_:
		ok = ok and bool(r[1])
	return {"ok": ok, "rows": rows_}
