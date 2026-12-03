## SceneChange.op22 composed on the pass host. Imported zone images stay outside the source tree; the shared
## image is copied at the call boundary because the landed scene engine also writes directly to its ram array.
## The frame-reset service is a named scheduling/I/O event; scene logic and entity placement run natively.
extends "res://engine/scene/scene_change.gd"

var vm
var written := {}
## port-048 (law 2): the image of the call's inert phase: a copy of the scene's ram at the FIRST decompressor
## (8C:9C22) or tile-loader (8C:CC4F) run entry. The runner hands it to the boundary records of the call's inert
## in-call NMIs (and its NMI-less boundaries); it never feeds the logic. Each frame wait (80:858C) of the scene engine
## takes one NMI: its record is the scene's ram at the wait, marked before / after the inert image was taken.
var first_inert := PackedByteArray()
var first_inert_at := ""
var wait_imgs: Array = []
var dry := false                    # port-050: the counting dry run (no hooks)
var dry_waits: Array = []
var dry_post := -1                  # the frame waits after the inert phase (the dry run's count; -1: not counted)


func _snap_inert(at: String) -> void:
	if first_inert.is_empty():
		first_inert = ram.duplicate()
		first_inert_at = at


func decompress() -> void:
	_snap_inert("8C9C22")
	super.decompress()


func tile_load(t: int) -> void:
	_snap_inert("8CCC4F")
	super.tile_load(t)


## port-050 (co-position): the runner takes this wait's NMI here, record and logic together on the memory the wait
## sees (scene_wait_nmi returns true); otherwise (no runner, a recorded replay, job ctrl "scene_callend") the record
## image is kept for the call's end as before.
func wait_frame() -> void:
	if dry:
		dry_waits.append(not first_inert.is_empty())
		super.wait_frame()
		return
	var hk = vm.h.get("hooks") if vm != null and vm.h != null else null
	var taken := false
	if hk != null and hk.has_method("scene_wait_nmi"):
		taken = bool(hk.scene_wait_nmi(vm.h, self, not first_inert.is_empty()))
	if not taken:
		wait_imgs.append([ram.duplicate(), not first_inert.is_empty()])
	super.wait_frame()

func w8(o: int, value: int) -> void:
	if (o & 0x1FFFF) == 0x013D and not dry and vm != null and vm.h != null:
		# port-050: a ring-end store is a producer step of the run index (the runner takes the NMIs due before it)
		var hk = vm.h.get("hooks")
		if hk != null and hk.has_method("run_ring"):
			hk.run_ring(vm.h, self)
	super.w8(o, value)
	written[o & 0x1FFFF] = true

func w16(o: int, value: int) -> void:
	w8(o, value)
	w8(o + 1, value >> 8)

func run_on_vm(v) -> void:
	vm = v
	var h = vm.h
	ram.resize(0x20000)
	for o in ram.size():
		ram[o] = int(h.own[o]) if h.own.has(o) else (int(h.view[o]) if h.view.has(o) else int(h.mem.get(o, 0)))
	rom = h.rom
	for bank in range(rom.size() >> 16):
		rom_banks[bank] = bank
	zone_images = h.get_meta("scene_zones", {})
	w16(0x82, vm.ptr_lo)
	w8(0x84, vm.ptr_bank)
	var before := ram.duplicate()
	var hk = h.get("hooks")
	if hk != null and hk.has_method("scene_wait_nmi") and bool(hk.call("scene_dry_wanted")):
		# port-050: a dry run of the same scene change on a copy counts its frame waits before / after the inert
		# phase (the native engine's own structure, no recorded input); the state is restored before the real run
		var keep := [ram.duplicate(), events.duplicate(), stopped, todo_hits.duplicate(), hw_mul_a,
				hw_div_a, hw_q, hw_r, wmadd, written.duplicate(), first_inert, first_inert_at, wait_imgs.duplicate()]
		dry = true
		dry_waits = []
		op22()
		dry = false
		ram = keep[0]; events = keep[1]; stopped = keep[2]; todo_hits = keep[3]
		hw_mul_a = keep[4]; hw_div_a = keep[5]; hw_q = keep[6]; hw_r = keep[7]
		wmadd = keep[8]; written = keep[9]; first_inert = keep[10]; first_inert_at = keep[11]; wait_imgs = keep[12]
		dry_post = 0
		for w in dry_waits:
			if bool(w):
				dry_post += 1
	op22()
	if not first_inert.is_empty() and not h.has_meta("inert_img"):
		if str(h.get_meta("inert_rule", "")) == "entry":
			# port-048 finding (job ctrl "inert_entry", a measured variant, not the card's law): the scene change's
			# entry image (before op 22 sets the zone word) in place of the first decompressor / tile-loader entry
			h.set_meta("inert_img", before)
			h.set_meta("inert_at", "op22-entry")
		else:
			h.set_meta("inert_img", first_inert)
			h.set_meta("inert_at", first_inert_at)
	if h.has_meta("native_events"):
		h.get_meta("native_events").append_array(events)
	if not wait_imgs.is_empty():
		var ws: Array = h.get_meta("scene_waits", [])
		ws.append_array(wait_imgs)
		h.set_meta("scene_waits", ws)
	if not stopped.is_empty() or not todo_hits.is_empty():
		vm.stop("scene_change: %s %s" % [stopped, str(todo_hits)])
		return
	for o in ram.size():
		if written.has(o) or ram[o] != before[o]:
			h.store(0x7E0000 + o, ram[o], 1)
	vm.ptr_lo = r16(0x82)
	vm.ptr_bank = r8(0x84)
	vm.dp80 = r16(0x80)
	vm.dp86 = r16(0x86)
	vm.dp7e = r16(0x7E)
	vm.skip_save = true
	vm.ret_carry = false
	# Placement calls are made by the scene engine itself, not by a VM handler. Consume their contract rows by
	# target only; no recorded values are used for their native result.
	while vm.host_i < vm.hosts.size() and str(vm.hosts[vm.host_i].target) == "8FC279":
		vm.host_i += 1

## port-104: VM opcode 20 (8C:DFD9): the slot's two operand bytes times 8 into dp $46 / $48, dp $44 cleared, then
## JSL 8F:B3E5 (entities_place: the party placed at that point, their object scripts started); the handler leaves
## the carry set (the slot goes on). Runs on a copy of the pass host's image like op 22; the changed cells go back.
func place_on_vm(v, x: int, y: int) -> void:
	vm = v
	var h = vm.h
	ram.resize(0x20000)
	for o in ram.size():
		ram[o] = int(h.own[o]) if h.own.has(o) else (int(h.view[o]) if h.view.has(o) else int(h.mem.get(o, 0)))
	rom = h.rom
	for bank in range(rom.size() >> 16):
		rom_banks[bank] = bank
	var before := ram.duplicate()
	w16(0x46, x)
	w16(0x48, y)
	w16(0x44, 0)
	entities_place()
	if not stopped.is_empty() or not todo_hits.is_empty():
		vm.stop("place (op 20, 8F:B3E5): %s %s" % [stopped, str(todo_hits)])
		return
	for o in ram.size():
		if written.has(o) or ram[o] != before[o]:
			h.store(0x7E0000 + o, ram[o], 1)


## port-114: after op 99's tail (the escape flight's end) the first entry of 8C:D2CE is the zone change into the jungle
## (E8): the run stops there by name (the jungle landing is the next card). The dry run (port-050's wait count) ends
## there too: the zone change past it is not played, and its engine calls would act on the pass host (an RNG draw).
const STOP_JUNGLE := "8C:D2CE after the flight: the zone change into the jungle (E8) is the next card"

func vm_queue_reset() -> void:
	if vm != null and vm.h.has_meta("op99_tail_done") and not dry:
		# port-116: the zone change goes on when the tape holds the rest of this pass (the runner's far_end_resume:
		# a capture with --chain-stop); without it the stop by name stays (port-114's tapes).
		# port-136 (clock.gd native-policy decision 5): under the native clock far_end_resume answers yes on the
		# clock's own rule (no tape pass exists to resume), so the zone change into the jungle goes on there too;
		# the STOP_JUNGLE below stays exactly as it is for every tape without the recorded pass.
		var hk = vm.h.get("hooks")
		if hk != null and hk.has_method("far_end_resume") and bool(hk.far_end_resume(vm.h)):
			vm.h.remove_meta("op99_tail_done")
			vm.h.set_meta("jungle_zone_change", true)
			super.vm_queue_reset()
			return
	if vm != null and vm.h.has_meta("op99_tail_done"):
		_stop(STOP_JUNGLE)
		if not dry:
			vm.h.set_meta("stop_at_name", STOP_JUNGLE)   # the pass ends here too (skeleton.gd): no later system runs
		return
	super.vm_queue_reset()


func wait_frame_reset() -> void:
	if bool(vm.h.get_meta("free", false)):
		# port-046: recording-free: the landed native form (scene_change.gd 80:85D8: wait, hook reset, $0106 := $8F,
		# wait, $72 := 0); its NMIs are the runner's (the timing places them in this call)
		super.wait_frame_reset()
		events.append(["frame_reset", []])
		return
	if vm.host_i >= vm.hosts.size() or str(vm.hosts[vm.host_i].target) != "8085D8":
		_stop("80:85D8 frame reset event absent")
		return
	var ev: Dictionary = vm.hosts[vm.host_i]
	vm.host_i += 1
	for p in ev.w:
		ram[int(p[0])] = int(p[1])
	events.append(["frame_reset", []])

## The landed map fill emits the VRAM operation but not its WRAM staging; materialize that staging here.
func map_fill(word: int) -> void:
	super.map_fill(word)
	var start: int = r16(0x0A)
	for row in range(r16(0x08)):
		for col in range(r16(0x06)):
			w16(0x1C800 + 2 * ((start + row * 32 + col) & 0x3FF), word)

func zl():
	return ZoneSurface.new(self)

func zone_load() -> void:
	zone_images_of(r16(0x0ADB))                 # port-104: an unimported zone decodes from the ROM (scene_change.gd)
	ZoneSurface.new(self).zone_load()

class ZoneSurface:
	extends "res://engine/scene/scene_zone.gd"
	func object_colours() -> void:
		for dest in range(0x62A5, 0x63A5, 0x20):
			sc.w16(dest, 0)
		super.object_colours()
		sc.w16(0x6303, sc.r16(0x0F52))
	func zone_colours() -> void:
		var first: int = sc.events.size()
		super.zone_colours()
		for k in range(first, sc.events.size()):
			var ev: Array = sc.events[k]
			if str(ev[0]) == "cgram_stage":
				var dest := 0x61A7
				for rec in ev[1]:
					for j in range(32):
						sc.w8(dest, sc.rom8(0x9D0000 | ((0xC323 + (int(rec) << 5) + j) & 0xFFFF)))
						dest += 1
	func palette_copy(rec: int, slot: int) -> void:
		super.palette_copy(rec, slot)
		var dest: int = 0x61A7 + 2 * (((slot << 3) + 0x81) - 0x10)
		for j in range(30):
			sc.w8(dest + j, sc.rom8(0x900000 | ((rec + 2 + j) & 0xFFFF)))
