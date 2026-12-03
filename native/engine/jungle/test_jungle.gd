## Recorded-call replay of the jungle's text-frame routines; inputs and expected images stay private.
## godot --headless --path native --script res://engine/jungle/test_jungle.gd -- JOB OUT
extends SceneTree

const Host = preload("res://engine/pass/pass_host.gd")
const Jungle = preload("res://engine/jungle/jungle.gd")
const Vm = preload("res://engine/pass/vm_adapter.gd")
const Handlers = preload("res://engine/vm/handlers.gd")

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if typeof(job) != TYPE_DICTIONARY:
		quit(3)
		return
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var result := {"calls": 0, "equal": 0, "first_bad": []}
	var fh := FileAccess.open(str(job.calls), FileAccess.READ)
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		var r: Dictionary = JSON.parse_string(line)
		var h = Host.new()
		h.rom = rom
		var before := Marshalls.base64_to_raw(str(r.before))
		var after := Marshalls.base64_to_raw(str(r.after))
		for k in before.size():
			h.mem[k] = before[k]
		var entry: int = str(r.pc).hex_to_int()
		match entry:
			0x8CB426:
				Jungle.border(h, int(r.regs.y))
			0x8086B2:
				Jungle.queue_stride(h, int(r.regs.x), int(r.regs.y) & 0xFF)
			0x8CB922:
				h.text_corner_blank(int(r.regs.y))
			0x8CDEB8:
				h.set_meta("free", true)
				var vm = Vm.new()
				vm.bind(h)
				vm.dp7e = h.rd16(0x7E)
				vm.cur_op = 0xC1
				vm.vmx_dispatch_word = 0xC1 << 1
				if not Handlers.run(vm, 0xC1) or not vm.stopped.is_empty():
					h.errors.append(str(vm.stopped))
			_:
				h.errors.append("unrecognized recorded entry")
		var differing: Array = []
		var top: int = int(r.regs.sp)
		for k in before.size():
			if k <= top and k > top - 0x200:
				continue
			var actual: int = int(h.own.get(k, before[k]))
			if actual != after[k] and differing.size() < 16:
				differing.append([k, actual, after[k]])
		var ok: bool = differing.is_empty() and h.errors.is_empty()
		result.calls += 1
		if ok:
			result.equal += 1
		elif result.first_bad.size() < 12:
			result.first_bad.append({"pc": r.pc, "frame": r.frame, "diff": differing, "errors": h.errors})
	var out := FileAccess.open(args[1], FileAccess.WRITE)
	out.store_line(JSON.stringify(result))
	out.close()
	print(JSON.stringify(result))
	quit(0 if result.calls > 0 and result.calls == result.equal else 1)
