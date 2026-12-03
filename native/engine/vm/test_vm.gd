## test_vm.gd — headless job runner and self-tests for native/engine/vm (mission port-009).
##
## usage: godot --headless --path native --script res://engine/vm/test_vm.gd -- JOB.json OUT.json
##
## JOB.json keys:
##   resource      path of the program resource (title_vm_program.json, written by native/importer/title_program.py)
##   passes        [frame, ...]  the frames on which the game runs the VM pass, in order (a measurement input)
##   inputs        [[addr, byte], ...] engine-owned cells declared for the whole run
##   pass_inputs   {"<pass index>": [[addr, byte], ...]} engine-owned cells declared from that pass on
##   camera        [[x, y] | null, ...] the camera position published before each pass (engine event
##                 camera_publish); null = no publish before that pass
##   rng           [[w0, w1, w2, w3, carry], ...] the RNG calls the fetch operator 42 draws, in call order: the draw is
##                 word 0 of NativeRng.step_words(state, carry)
##   object_results [["new", handle] | ["alt", 0], ...] results of the engine's object-table call, in call order
##   patch         [[addr24, byte], ...] changes to the private copy of the program image (negative controls)
##   max_passes    optional cap
##   mode          "calls" (port-032): replay recorded calls of the demo opcodes one by one (see _run_calls)
## OUT.json keys: selftests, trace [[frame, cell, pc, op, pass]], events [[frame, cell, name, args]], stopped,
##   unset_reads, input_reads, passes_run, rng_draws, queue (final), clock.
extends SceneTree

const TitleVMScript = preload("res://engine/vm/vm.gd")
const Handlers = preload("res://engine/vm/handlers.gd")
const NativeRng = preload("res://engine/rng.gd")

var _rng_rows: Array = []
var _rng_pos := 0


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		printerr("usage: -- JOB.json OUT.json")
		quit(2)
		return
	var out := {"selftests": _selftests()}
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if typeof(job) != TYPE_DICTIONARY:
		out["error"] = "job unreadable"
		_write(args[1], out)
		quit(2)
		return
	if str(job.get("mode", "")) == "calls":
		_run_calls(job, out)
	elif job.has("resource"):
		_run_job(job, out)
	_write(args[1], out)
	quit(0)


func _draw() -> int:
	if _rng_pos >= _rng_rows.size():
		return 0
	var r: Array = _rng_rows[_rng_pos]
	_rng_pos += 1
	var st := PackedInt32Array([int(r[0]), int(r[1]), int(r[2]), int(r[3])])
	return NativeRng.step_words(st, int(r[4]))[0]


func _run_job(job: Dictionary, out: Dictionary) -> void:
	var res = JSON.parse_string(FileAccess.get_file_as_string(str(job.resource)))
	if typeof(res) != TYPE_DICTIONARY:
		out["error"] = "resource unreadable"
		return
	var vm = TitleVMScript.new()
	var why: String = vm.load_resource(res)
	if why != "":
		out["error"] = "resource refused: " + why
		return
	for p in job.get("patch", []):
		vm.prog[int(p[0])] = int(p[1])
	vm.object_results = job.get("object_results", [])
	_rng_rows = job.get("rng", [])
	_rng_pos = 0
	vm.rng_draw = Callable(self, "_draw")
	vm.boot()
	for c in job.get("inputs", []):
		vm.set_input(int(c[0]), int(c[1]))
	var passes: Array = job.get("passes", [])
	var pin: Dictionary = job.get("pass_inputs", {})
	var cam: Array = job.get("camera", [])
	var cap := int(job.get("max_passes", passes.size()))
	var n := 0
	for i in range(mini(passes.size(), cap)):
		var key := str(i + 1)
		if pin.has(key):
			for c in pin[key]:
				vm.set_input(int(c[0]), int(c[1]))
		if i < cam.size() and cam[i] != null:
			vm.camera_publish(int(cam[i][0]), int(cam[i][1]))
		vm.run_pass(int(passes[i]))
		n += 1
		if not vm.stopped.is_empty():
			break
	out["passes_run"] = n
	out["trace"] = vm.trace
	out["events"] = vm.events
	out["stopped"] = vm.stopped
	out["unset_reads"] = vm.unset_reads
	var ir := {}
	for k in vm.input_reads:
		ir[str(k)] = vm.input_reads[k]
	out["input_reads"] = ir
	out["rng_draws"] = vm.rng_draws
	out["clock"] = vm.rd16(0x0B19)
	var q := []
	var x := 0
	while x < 80 and vm.mem.has(0x2F28 + x) and vm.rd16(0x2F28 + x) != 0:
		q.append(vm.rd16(0x2F28 + x))
		x += 2
	out["queue"] = q


## port-032 job mode "calls": every recorded call of a demo opcode replayed on its own. JOB keys: resource (the
## vm_scripts.py resource: spans + tables), images (a file of 65536-byte bank-$7E images, one per call, in order),
## calls [{op, f, t, q, q_end, ptr, a, x, y, dp, results: [{a, x, y}]}], patch [[addr24, byte]].
## OUT: calls [{exit_ptr, carry, writes [[cell, byte]], io [[addr, width, value]], events, stopped, suspended}].
func _run_calls(job: Dictionary, out: Dictionary) -> void:
	var res = JSON.parse_string(FileAccess.get_file_as_string(str(job.resource)))
	if typeof(res) != TYPE_DICTIONARY:
		out["error"] = "resource unreadable"
		return
	var vm = TitleVMScript.new()
	var why: String = vm.load_resource(res)
	if why != "":
		out["error"] = "resource refused: " + why
		return
	for t in res.get("tables", []):
		var b: PackedByteArray = str(t.hex).hex_decode()
		for i in range(b.size()):
			vm.rom_tables[int(t.start) + i] = b[i]
	for p in job.get("patch", []):
		vm.prog[int(p[0])] = int(p[1])
	var f := FileAccess.open(str(job.images), FileAccess.READ)
	if f == null:
		out["error"] = "images unreadable"
		return
	# port-040: native hosts (job keys rom = the gated ROM path, images7f = the calls' bank-$7F images)
	var f7: FileAccess = null
	if bool(job.get("native_hosts", false)):
		var bridge = load("res://engine/vmhost/host.gd").new()
		bridge.rom = FileAccess.get_file_as_bytes(str(job.rom))
		if bridge.rom.size() < 0x300000:
			out["error"] = "rom image not readable"
			return
		vm.native_hosts = bridge
		f7 = FileAccess.open(str(job.images7f), FileAccess.READ)
		if f7 == null:
			out["error"] = "bank-7F images unreadable"
			return
	var rows := []
	var i := 0
	for c in job.calls:
		f.seek(i * 65536)
		if f7 != null:
			f7.seek(i * 65536)
			vm.native_hosts.img7f = f7.get_buffer(65536)
		i += 1
		vm.base_image = f.get_buffer(65536)
		vm.mem7f = {}
		vm.host_log = []
		vm.host_draws = c.get("draws", [])
		vm.host_native_pos = 0
		vm.mem = {}
		vm.inputs = {}
		vm.events = []
		vm.trace = []
		vm.wlog = []
		vm.iolog = []
		vm.stopped = {}
		vm.suspended = ""
		vm.unset_reads = []
		vm._unset_seen = {}
		vm.host_results = c.get("results", [])
		vm.host_pos = 0
		vm.frame = int(c.f)
		vm.dp7e = int(c.t)
		vm.dp80 = int(c.q)
		vm.dp86 = int(c.q_end)
		vm.ptr_lo = int(c.ptr) & 0xFFFF
		vm.ptr_bank = (int(c.ptr) >> 16) & 0xFF
		vm.vmx_dispatch_word = int(c.x)         # the recorded dispatch: the opcode's table offset (A = X)
		if int(c.dp) != vm.DIRECT_PAGE:
			vm.stop("recorded direct page %04X (the VM runs at D = 0)" % int(c.dp))   # port-079
		vm.skip_save = false
		vm.vmx_continue_slot = true
		vm.cur_op = int(c.op)
		vm.log_writes = true
		var known: bool = Handlers.run(vm, int(c.op))
		vm.log_writes = false
		if not known:
			vm.stop("opcode %02X is not implemented" % int(c.op))
		rows.append({"exit_ptr": (vm.ptr_bank << 16) | vm.ptr_lo, "carry": vm.vmx_continue_slot, "writes": vm.wlog,
			"io": vm.iolog, "events": vm.events, "stopped": vm.stopped, "suspended": vm.suspended,
			"hosts_used": vm.host_pos, "host_calls": vm.host_log})
	f.close()
	out["calls"] = rows


func _write(path: String, out: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out))
	f.close()


# Synthetic call host: checks mask ordering and the scratch-word reload without any game recording.
class MaskVM extends "res://engine/vm/vm.gd":
	var calls: Array = []
	var clear_mask := false
	func host(target: int, inputs: Dictionary = {}, _cells: Array = []) -> Dictionary:
		calls.append([target, int(inputs.object), rd16(0x4C)])
		if clear_mask:
			wr16(0x02, 0)
		return {}


# ---- self-tests: a synthetic one-thread program, no ROM bytes --
func _synthetic(bytes: PackedByteArray) -> Dictionary:
	return {
		"schema": "title-vm-program/1",
		"root": {"word": 0x4000, "byte": 0, "pc": 0x93C000},
		"zone": {"word": 0x4100, "byte": 0, "pc": 0x93C100},
		"slot_table": {"base": 0x28FC, "stride": 0x4F, "end": 0x2F28, "queue": 0x2F28},
		"spans": [{"label": "t", "start": 0x93C000, "end": 0x93C000 + bytes.size(), "hex": bytes.hex_encode()},
			{"label": "z", "start": 0x93C100, "end": 0x93C102, "hex": "0000"}],
		"handler_table": {"entries": {}, "signatures": {}},
		"bit_masks": {"set": [1, 2, 4, 8, 16, 32, 64, 128], "clear": [254, 253, 251, 247, 239, 223, 191, 127]},
	}


func _selftests() -> Array:
	var rows := []
	var vm = TitleVMScript.new()
	# 18: [2258+0] := fetch(literal 5 halting); 0C: set bit 3 of [2258+1] then clear bit 3; A7: wait 3 passes; 3A yield
	var prog := PackedByteArray([
		0x18, 0x00, 0x00, 0x35 | 0x80,            # var 0 := 5
		0x0C, 0x0B, 0x00, 0x31 | 0x80,            # bit 11 (byte 1, bit 3) set (fetch 1)
		0xA7, 0x03,                               # wait 3
		0x0C, 0x0B, 0x00, 0x30 | 0x80,            # clear it (fetch 0)
		0x3A, 0x00])
	var why: String = vm.load_resource(_synthetic(prog))
	rows.append(["load", why == ""])
	vm.boot()
	vm.run_pass(1)
	rows.append(["var_store", vm.rd8(0x2258) == 5])
	rows.append(["bit_set", (vm.rd8(0x2259) & 8) == 8])
	rows.append(["wait_state", vm.rd16(0x28FC + 3) == 4])
	vm.run_pass(2)
	rows.append(["wait_holds", (vm.rd8(0x2259) & 8) == 8])
	vm.run_pass(3)
	rows.append(["wait_ends", (vm.rd8(0x2259) & 8) == 0])
	# 1D (port-169): the table's 1D entry is 19's body (8C:DBB5): [$2834 + word] := fetch(literal 5), then the
	# program's end opcode runs clean on the same pass
	var vm6 = TitleVMScript.new()
	vm6.load_resource(_synthetic(PackedByteArray([0x1D, 0x10, 0x00, 0x35 | 0x80, 0x00])))
	vm6.boot()
	vm6.run_pass(1)
	rows.append(["var2834_store", vm6.rd16(0x2844) == 5])
	rows.append(["var2834_no_stop", vm6.stopped.is_empty()])
	rows.append(["var2834_slot_ends", not vm6.vmx_continue_slot])
	# fetch evaluator: 4 + 3 via push (41) and add (26): bytes 0x34 (lit 4), 41, 0x33 (lit 3), 26|80
	var vm2 = TitleVMScript.new()
	vm2.load_resource(_synthetic(PackedByteArray([0x34, 41, 0x33, 26 | 0x80, 0, 0])))
	vm2.ptr_bank = 0x93
	vm2.ptr_lo = 0xC000
	rows.append(["fetch_add", vm2.fetch() == 7])
	# jump arithmetic: forward across the bank end, backward across the bank start
	var vm3 = TitleVMScript.new()
	vm3.ptr_bank = 0x93
	vm3.ptr_lo = 0xFFF0
	Handlers._jump_apply(vm3, 0x20, true)
	rows.append(["jump_forward_bank", vm3.ptr_bank == 0x94 and vm3.ptr_lo == 0x8010])
	vm3.ptr_bank = 0x93
	vm3.ptr_lo = 0x8010
	Handlers._jump_apply(vm3, 0xFF00 - 0x30, false)
	rows.append(["jump_back_bank", vm3.ptr_bank == 0x92 and vm3.ptr_lo == 0xFEE0])
	# an undeclared read is listed, a declared input is served, an unknown opcode stops by name
	var vm4 = TitleVMScript.new()
	vm4.load_resource(_synthetic(PackedByteArray([0x00, 0x00])))
	vm4.rd8(0x1234)
	rows.append(["unset_listed", vm4.unset_reads.size() == 1])
	vm4.set_input(0x1235, 9)
	rows.append(["input_served", vm4.rd8(0x1235) == 9 and vm4.unset_reads.size() == 1])
	var vm5 = TitleVMScript.new()
	vm5.load_resource(_synthetic(PackedByteArray([0x7F, 0x00])))
	vm5.boot()
	vm5.run_pass(1)
	rows.append(["unknown_op_stops", not vm5.stopped.is_empty() and str(vm5.stopped.reason).begins_with("opcode 7F")])
	_mask_tests(rows)
	_face_tests(rows)
	_shop_tests(rows)
	return rows


func _shop_tests(rows: Array) -> void:
	# Equal amounts and the borrow crossing the low word of the money counter.
	for have in [0, 0xFFFF, 0x10000, 0x10001]:
		var vm = TitleVMScript.new()
		vm.load_resource(_synthetic(PackedByteArray([0xB0, 0, 0, 1, 4, 0])))
		vm.ptr_bank = 0x93
		vm.ptr_lo = 0xC000
		vm.wr16(0x0AC6, have & 0xFFFF)
		vm.wr8(0x0AC8, have >> 16)
		Handlers.run(vm, 0x0B)
		rows.append(["money_compare_%d" % have, vm.ptr_lo == (0xC00A if have < 0x10000 else 0xC006)
				and vm.rd16(0x02) == 0 and vm.rd16(0x04) == 1 and vm.stopped.is_empty()])
	var shop_vm = TitleVMScript.new()
	Handlers.run(shop_vm, 0x88)
	rows.append(["shop_clear", shop_vm.rd16(0x0B97) == 0xFFFF and shop_vm.rd16(0x0E6E) == 0])
	for test in [[1, 2], [9, 4], [49, 8]]:
		var item: int = int(test[0])
		shop_vm.ptr_bank = 0x93
		shop_vm.ptr_lo = 0xC000
		shop_vm.prog[0x93C000] = 0x82
		shop_vm.prog[0x93C001] = item
		shop_vm.prog[0x93C002] = 0xB7
		shop_vm.rom_tables[0x8CE712 + item] = item + 2
		var at: int = (0 if item == 1 else (1 if item == 9 else 2))
		var before: int = shop_vm.rd16(0x0E6E)
		Handlers.run(shop_vm, 0x89)
		rows.append(["shop_append_%d" % item, shop_vm.rd8(0x0B97 + at) == item + 2
				and shop_vm.rd8(0x0B98 + at) == 0xFF and shop_vm.rd16(0x0BC7 + 2 * at) == 7
				and shop_vm.rd16(0x0E6E) == (before | int(test[1])) and shop_vm.stopped.is_empty()])


func _mask_tests(rows: Array) -> void:
	for mask in range(16):
		for linked in [0, 0x5100]:
			for op in [0x2C, 0x2D]:
				var vm := MaskVM.new()
				vm.ptr_bank = 0x93
				vm.ptr_lo = 0xC000
				vm.prog[0x93C000] = mask
				vm.dp7e = 0x28FC
				vm.wr16(vm.dp7e + 0x0D, linked)
				var expected: Array = []
				var target: int = 0x8FCD0D if op == 0x2C else 0x8FCCE2
				if (mask & 8) != 0 and linked != 0:
					expected.append([target, linked, linked])
				if (mask & 1) != 0:
					expected.append([target, 0x4E89, 0x4E89])
				if (mask & 2) != 0:
					expected.append([target, 0x4F37, 0x4F37])
				var known: bool = Handlers.run(vm, op)
				rows.append(["mask_%02X_%d_%d" % [op, mask, linked], known and vm.calls == expected and vm.ptr_lo == 0xC001 and vm.vmx_continue_slot])
	# The release form reloads the mask from scratch after its callee; the halt form preserves it privately.
	for op in [0x2C, 0x2D]:
		var vm := MaskVM.new()
		vm.ptr_bank = 0x93
		vm.ptr_lo = 0xC000
		vm.prog[0x93C000] = 11
		vm.dp7e = 0x28FC
		vm.wr16(vm.dp7e + 0x0D, 0x5100)
		vm.clear_mask = true
		Handlers.run(vm, op)
		rows.append(["mask_callee_scratch_%02X" % op, vm.calls.size() == (3 if op == 0x2C else 1)])


func _face_tests(rows: Array) -> void:
	# x/y differences, facing of first: horizontal, vertical, ties, identical and wraparound positions.
	for v in [[20, 3, 12], [-20, 3, 4], [3, 20, 0], [3, -20, 8], [20, 20, 0], [-20, -20, 8], [0, 0, 0], [0xFFFF, 0, 4], [0, 0xFFFF, 8]]:
		var vm = TitleVMScript.new()
		var first := 0x5100
		var second := 0x5200
		vm.wr16(first + 0x1A, int(v[0]))
		vm.wr16(first + 0x1C, int(v[1]))
		vm.wr16(second + 0x1A, 0)
		vm.wr16(second + 0x1C, 0)
		Handlers._face_pair(vm, first, second)
		rows.append(["facing_%s" % str(v), vm.rd16(first + 0x22) == int(v[2]) and vm.rd16(second + 0x22) == (int(v[2]) ^ 8) and vm.rd16(0x12) == (int(v[0]) & 0xFFFF) and vm.rd16(0x1A) == (int(v[1]) & 0xFFFF)])
