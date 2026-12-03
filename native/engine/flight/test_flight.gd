## test_flight.gd — the escape flight's routines (engine/flight/flight.gd) against recorded calls (mission port-112,
## moved onto the pass-host seams in port-113): each recorded call (the original's registers and 128 KiB WRAM at its
## entry and at its return, census/calls.py style, exec arm 80:BC00 and the routines below) runs the readable routine
## on the PASS host (pass/pass_host.gd, the host VM opcode 99 runs the scene on in the chain: port_store rows,
## hud_queue_vram, upload_cgram, Sound.send) from the entry image. The scene's frame hooks (Flight.frame_nmi,
## Flight.wait_frame) run the native NMI (chain/nmi.gd) on the host's memory with the pad word of the call's exit
## image (an input); a call that spans more frames than its own frame points takes the rest after the call (named,
## counted). The WRAM at the return is compared with the recorded exit image (all 128 KiB, the stack page from $xx00
## up to the entry stack pointer excluded: the readable code pushes no return frames).
## Usage: godot --headless --path native --script res://engine/flight/test_flight.gd -- JOB.json OUT.json
## JOB: {rom, calls: [{i, entry, in: regs, out: regs, in_image, out_image}]}
extends SceneTree

const PassHost = preload("res://engine/pass/pass_host.gd")
const Flight = preload("res://engine/flight/flight.gd")
const Nmi = preload("res://engine/chain/nmi.gd")

const BLOCK := 1024
const WRAM := 0x20000

var pad_word := 0
var nmi_count := 0


## the native NMI's memory surface over the pass host (own stores first, then the seated image)
class HostMem:
	var h
	func _init(host_):
		h = host_
	func rd8(o: int) -> int:
		if h.own.has(o):
			return int(h.own[o])
		if h.view.has(o):
			return int(h.view[o])
		return int(h.mem.get(o, 0))
	func wr8(o: int, v: int) -> void:
		h.own[o] = v & 0xFF


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if job == null:
		quit(3)
		return
	quit(run(job, args[1]))


## The cells where two images differ (blockwise first: most 1 KiB blocks are equal).
static func changed(a: PackedByteArray, b: PackedByteArray) -> Array:
	var out := []
	var o := 0
	while o < WRAM:
		if a.slice(o, o + BLOCK) != b.slice(o, o + BLOCK):
			for k in range(o, o + BLOCK):
				if a[k] != b[k]:
					out.append(k)
		o += BLOCK
	return out


## A recorded image: raw 128 KiB, or zlib-compressed (`.z`).
static func image(path: String) -> PackedByteArray:
	var b := FileAccess.get_file_as_bytes(path)
	if path.ends_with(".z"):
		return b.decompress(WRAM, FileAccess.COMPRESSION_DEFLATE)
	return b


## the scene's frame hook on the pass host: one native NMI (the runner's flight_nmi without the boundary record)
func host_nmi(h, _why: String) -> void:
	var res: Dictionary = Nmi.run(HostMem.new(h), pad_word)
	nmi_count += 1
	if str(res.stop) != "":
		h.stop("test_flight: NMI stop: %s" % str(res.stop))


## The routine `entry` -> the readable method of flight.gd.
const ROUTINES := {"80C308": "route_position", "80C35E": "route_position_reverse", "80C3E2": "route_zoom",
 "80C40A": "route_volume", "80C450": "route_brightness", "80C48D": "turn_by",
 "80CEE1": "turn_friction", "80CF06": "speed_friction", "80DB15": "velocity_vectors",
 "80DB3B": "accumulate_velocity", "80DB73": "integrate_velocity", "80DBA5": "apply_velocity",
 "80DBFC": "retain_fractions", "80DB09": "move_world", "80D919": "matrix", "80DF33": "camera",
 "80DC22": "centre_scroll", "80DF05": "brightness_step",
 "80BC7A": "prepare_route", "80BE09": "reset_scroll", "80BE30": "load_scene", "80C0D0": "load_terrain",
 "80C0B5": "load_sampling_rows", "80C15B": "upload_characters", "80C16D": "upload_map", "80C17F": "upload_palette",
 "80DD8B": "upload_characters", "80DDB6": "upload_map", "80E14A": "terrain_animation", "90CBCD": "clear_palette",
 "80C4A3": "advance_route", "80DE02": "fade_out", "90D532": "request_cycle", "90D582": "cycle_palettes"}
func call_routine(ns, entry: String, r: Dictionary) -> void:
	if entry == "80C48D":
		ns.turn_by(int(r.a))
	elif entry == "80DD8B" or entry == "80DDB6":
		ns.interleaved_upload(entry == "80DD8B", ns.word(0x26) | (ns.byte(0x28) << 16), ns.word(0x2E), int(r.x))
	elif entry == "80DBA5":
		ns.apply_velocity(false)
	else:
		ns.call(ROUTINES[entry])


func run(job: Dictionary, out_path: String) -> int:
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var h = PassHost.new()
	h.rom = rom
	var ns = Flight.new(h)
	ns.frame_nmi = func(why: String) -> void: host_nmi(h, why)
	ns.wait_frame = func() -> void: host_nmi(h, "wait")
	var mem := {}
	var cur := PackedByteArray()
	var per := {}
	var rows := []
	var t0 := Time.get_ticks_msec()
	for c in job.calls:
		var img_in := image(str(c.in_image))
		var img_out := image(str(c.out_image))
		if img_in.size() != WRAM or img_out.size() != WRAM:
			rows.append({"i": int(c.i), "entry": str(c.entry), "errors": ["recorded image not 128 KiB"]})
			continue
		if cur.is_empty():
			for o in WRAM:
				mem[o] = img_in[o]
		else:
			for o in changed(cur, img_in):
				mem[o] = img_in[o]
		cur = img_in
		var entry := str(c.entry)
		var r_in: Dictionary = c["in"]
		var r_out: Dictionary = c["out"]
		pad_word = img_out[0x0EC8] | (img_out[0x0EC9] << 8)
		h.reset()
		h.mem = mem
		nmi_count = 0
		call_routine(ns, entry, r_in)
		var frames := int(r_out.frame) - int(r_in.frame)
		# the NMIs the original took over the call = the frame counter 7E:0100's step (every NMI steps it by one;
		# the setup's song upload leaves NMI-less frames, so the frame span overcounts)
		var nmis := ((img_out[0x0100] | (img_out[0x0101] << 8)) - (img_in[0x0100] | (img_in[0x0101] << 8))) & 0xFFFF
		var after := 0
		while h.errors.is_empty() and nmi_count < nmis:
			host_nmi(h, "test_after_call")
			after += 1
		# the compare: every cell where the entry and exit images differ or the routine stored
		var sp := int(r_in.sp) & 0xFFFF
		var lo := sp & 0xFF00
		var cells := {}
		for o in changed(img_in, img_out):
			cells[o] = true
		for o in h.own:
			cells[o] = true
		var bad := 0
		var shown := []
		for o in cells:
			if o >= lo and o <= sp:
				continue
			var v: int = int(h.own[o]) if h.own.has(o) else int(mem[o])
			if v != img_out[o]:
				bad += 1
				if shown.size() < 8:
					shown.append("%05X=%02X/%02X" % [o, v, img_out[o]])
		var exact: bool = h.errors.is_empty() and bad == 0
		var p: Dictionary = per.get(entry, {"calls": 0, "exact": 0, "spanning": 0, "nmi_after": 0, "cells": 0})
		p.calls += 1
		p.exact += 1 if exact else 0
		p.spanning += 1 if frames > 0 else 0
		p.nmi_after += after
		p.cells += cells.size()
		per[entry] = p
		if not exact:
			rows.append({"i": int(c.i), "entry": entry, "frame": int(r_in.frame), "cells_bad": bad, "shown": shown,
					"errors": h.errors.duplicate(), "nmi_in_call": nmi_count - after, "nmi_after": after})
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"host": "pass/pass_host.gd", "per": per, "fails": rows,
			"ms": Time.get_ticks_msec() - t0}) + "\n")
	f.close()
	return 0
