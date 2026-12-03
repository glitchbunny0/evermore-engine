## test_name_calls.gd — the name screen's routines against recorded calls (mission port-099, method 1): each recorded
## call (the original's registers and 128 KiB WRAM at its entry and at its return, census/calls.py style) runs the
## readable routine of chain/name_screen.gd (or the landed mode-host routine it calls) on the mode host from the
## entry image, with its arguments taken where the original's caller hands them (registers or direct page); the
## WRAM at the return is compared with the recorded exit image (all 128 KiB, the stack page from $xx00 up to the
## entry stack pointer excluded: the readable code pushes no return frames), and a handed-back value the caller uses
## (80:8838's buttons in A, 8C:BD6E's count in X) with the recorded register. A call that spans frames takes its
## frame-wait NMIs natively (chain/nmi.gd, the pad word of the frame from the recorded exit image, an input); NMIs
## the original took inside code (no frame wait) run natively after the call (named, counted).
## Usage: godot --headless --path native --script res://engine/chain/test_name_calls.gd -- JOB.json OUT.json
## JOB: {rom, calls: [{i, entry, in: regs, out: regs, in_image, out_image}]}
extends SceneTree

const ModeHost = preload("res://engine/chain/boot_host.gd")
const NameScreen = preload("res://engine/chain/name_screen.gd")

const BLOCK := 1024
const WRAM := 0x20000

var pad_word := 0

class NameMemory extends RefCounted:
	var cells := {}
	var errors: Array = []
	const text_LINE_LIMIT := 0x10
	const text_LEFT := 0x12
	const text_PEN_X := 0x14
	func get16(at: int) -> int:
		return int(cells.get(at, 0)) | (int(cells.get(at + 1, 0)) << 8)
	func put16(at: int, value: int) -> void:
		cells[at] = value & 0xFF
		cells[at + 1] = (value >> 8) & 0xFF
	func get8(at: int) -> int:
		return int(cells.get(at, 0))
	func store(at: int, value: int, _width: int) -> void:
		put16(at, value)
	func mode_signed_below(a: int, b: int) -> bool:
		return a < b
	func text_put_char(_rec: int, _letter: int) -> void:
		pass

class EntryProbe extends NameScreen:
	var seen_pointer := -1
	func entry_loop(_grid: int, _rec: int, _cursor: int) -> bool:
		seen_pointer = h.get16(name_STRING_POINTER) | (h.get8(name_STRING_POINTER + 2) << 16)
		return false
	func glyph_width(_code: int) -> int:
		return 1


func story_selftest() -> int:
	var h = NameMemory.new()
	var ns = EntryProbe.new(h)
	var rows: Array = []
	for destination in [0x7E2210, 0x7E2234]:
		h.put16(0x22, destination & 0xFFFF)
		h.put16(0x24, destination >> 16)
		ns.enter_name()
		rows.append(["entry_preserves_caller_pointer", ns.seen_pointer == destination])
		h.put16(0x0379 + h.text_LINE_LIMIT, 32)
		var letter := 0x34
		var count := ns.put_letter(0, letter, 0x0379)
		rows.append(["letter_uses_caller_pointer", count == 1 and h.get16(destination) == letter])
	var bad := 0
	for row in rows:
		if not row[1]:
			bad += 1
	print(JSON.stringify({"story_selftests": rows, "failed": bad}))
	return 0 if bad == 0 else 1


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args == PackedStringArray(["--story-selftest"]):
		quit(story_selftest())
		return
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


func nmi_pad() -> int:
	return pad_word


## One call of the routine `entry` with the recorded entry registers `r`: returns the handed-back value (or -1).
func call_routine(h, ns, entry: String, r: Dictionary) -> int:
	var a := int(r.a) & 0xFFFF
	var x := int(r.x) & 0xFFFF
	var y := int(r.y) & 0xFFFF
	match entry:
		"808CAD":
			ns.prepare_menu(0x80)
		"8085D8":
			h.mode_blank_screen()
		"8CA144":
			h.mode_select_font(0x80, x)
		"8CAED7":
			h.mode_init_text_windows(0x80)
		"8CBB0A":
			ns.picture_setup(0x80)
		"8CC8B9":
			ns.reset_text_queue()
		"8D8000":
			ns.load_screen(0x80)
		"8CBA0E":
			ns.draw_panel(0x80, h.get16(0x02), h.get16(0x04), h.get16(0x06), h.get16(0x08))
		"8CBE83":
			ns.lay_out_grid(0x80, y)
		"90CFDB":
			ns.load_cursor_colours()
		"8CBE20":
			ns.place_grid_cursor(0x80, x)
		"8CBDF5":
			ns.place_name_cursor(y)
		"8CBA02":
			ns.end_frame()
		"808838":
			return ns.auto_repeat(a)
		"908115":
			ns.restart_object(y)
		"8CBD6E":
			return ns.put_letter(x, a, y)
		"8CBDA9":
			return ns.remove_letter(y, x)
		"8CACE6":
			return ns.rub_out(y, a)
		_:
			h.stop("no readable routine for %s in this test" % entry)
	return -1


## The handed-back register a caller reads (none: "").
static func result_register(entry: String) -> String:
	match entry:
		"808838":
			return "a"
		"8CBD6E":
			return "x"
	return ""


func run(job: Dictionary, out_path: String) -> int:
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var h = ModeHost.new()
	h.rom = rom
	h.me_sound_native = true
	h.me_wait_nmi = true
	h.set_meta("nmi_input", Callable(self, "nmi_pad"))
	var ns = NameScreen.new(h)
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
		h.me_nmi_run = 0
		h.me_stops = []
		var got := call_routine(h, ns, entry, r_in)
		var frames := int(r_out.frame) - int(r_in.frame)
		var after := 0
		while h.errors.is_empty() and h.me_nmi_run < frames:
			h.run_nmis(1, "test_after_call")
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
		var reg := result_register(entry)
		var reg_ok := true
		if reg != "":
			reg_ok = (got & 0xFFFF) == (int(r_out[reg]) & 0xFFFF)
		var exact: bool = h.errors.is_empty() and bad == 0 and reg_ok
		var p: Dictionary = per.get(entry, {"calls": 0, "exact": 0, "spanning": 0, "nmi_after": 0, "cells": 0})
		p.calls += 1
		p.exact += 1 if exact else 0
		p.spanning += 1 if frames > 0 else 0
		p.nmi_after += after
		p.cells += cells.size()
		per[entry] = p
		if not exact:
			rows.append({"i": int(c.i), "entry": entry, "frame": int(r_in.frame), "cells_bad": bad, "shown": shown,
					"errors": h.errors.duplicate(), "reg": reg, "reg_ok": reg_ok, "got": got,
					"want": int(r_out[reg]) if reg != "" else -1, "nmi_after": after})
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"per": per, "fails": rows, "ms": Time.get_ticks_msec() - t0}) + "\n")
	f.close()
	return 0
