## test_vm_shift.gd — the fetch evaluator's shift operators (28/29), vectors and forms (mission port-017).
##
## The vectors are read off the ROM's own arms, byte for byte (8C:EF06..EF14 for op 28, 8C:EF17..EF3A for
## op 29; the gated-ROM read is receipted in the port-017 receipts). Diagnostic: this file decides nothing
## about a capture; the capture check (title_vm_check.py) does.
##
## usage: godot --headless --path native --script res://engine/vm/test_vm_shift.gd
##        godot --headless --path native --script res://engine/vm/test_vm_shift.gd -- JOB.json OUT.json
##
## No args: run the vectors, print one row per vector plus `shift_vectors total=N ok=N`, exit 0 only when
## every vector matches. With JOB.json OUT.json (the title_vm_check.py job shape): run the vectors, then run
## the job through the VM exactly like test_vm.gd does, and report the operand forms the run's shift operators
## actually exercised (from vm.shift_ops). OUT.json keys: vectors, vectors_ok, vectors_total, forms,
## shift_ops, passes_run, stopped, error. The job plumbing is duplicated from test_vm.gd on purpose
## (test_vm.gd is not this mission's file); the OUT.json of test_vm.gd is unchanged.
extends SceneTree

const TitleVMScript = preload("res://engine/vm/vm.gd")
const NativeRng = preload("res://engine/rng.gd")

var _rng_rows: Array = []
var _rng_pos := 0


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var rows: Array = []
	_vectors(rows)
	var ok := 0
	for r in rows:
		print("vec %s got=%04X want=%04X ok=%s" % [r[0], r[1], r[2], r[1] == r[2]])
		if r[1] == r[2]:
			ok += 1
	print("shift_vectors total=%d ok=%d" % [rows.size(), ok])
	var out := {"vectors": rows, "vectors_ok": ok, "vectors_total": rows.size()}
	if args.size() >= 2:
		var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
		if typeof(job) == TYPE_DICTIONARY:
			_run_job(job, out)
		else:
			out["error"] = "job unreadable"
	if args.size() >= 2:
		var f := FileAccess.open(args[1], FileAccess.WRITE)
		f.store_string(JSON.stringify(out))
		f.close()
	print("shift_forms %s" % JSON.stringify(out.get("forms", {})))
	quit(0 if ok == rows.size() else 1)


# ---- the vectors (each names the arm lines it exercises) ----
func _vectors(rows: Array) -> void:
	var push := 41            # op 41: push acc, then the sign word on top
	var shl := 28             # 8C:EF06: PLA->sign $04, PLA->value, count = $02, ASL count times
	var shr := 29             # 8C:EF17: PLA->sign, zero: STZ $04 + LSR; nonzero: STA $04, LSR unless
	                          # value bit 15 set -> SEC/ROR count times (ones in at bit 15)
	var endb := 0x80          # a byte with the top bit set halts after its operator (0 -> return acc)
	# op 28: value << count, 16-bit A
	_fetch(shl, [0x34, push, 0x33, shl, endb], 0x0020, rows)        # EF0E ASL x3: 4 << 3
	_fetch(shl, [0x34, push, 0x30, shl, endb], 0x0000, rows)        # EF0C BEQ: count 0 leaves $02 (the count)
	_fetch(shl, [0x34, push, 0x02, 16, shl, endb], 0x0000, rows)    # 16-bit A: count 16 -> 0
	_fetch(shl, [0x35, push, 0x02, 20, shl, endb], 0x0000, rows)    # count 20 keeps shifting a zero A
	_fetch(shl, [0x35, push, 0x3F, shl, endb], 0x8000, rows)        # 5 << 15: the top bit
	_fetch(shl, [0x03, 0xFF, 0xFF, push, 0x31, shl, endb], 0xFFFE, rows)  # 0xFFFF << 1, pushed sign kept in $04
	# op 28 keeps the pushed sign word (EF07 STA $04 before the count test): witnessed through op 29's
	# arm selection -- the shifted result keeps bit 15 set, and a nonzero pushed sign word sends op 29
	# into the SEC/ROR arm (0xFF82) where a dropped sign word would take the LSR arm (0x1F82)
	_fetch(shr, [0x01, 0x05, push, 0x32, shl, push, 0x33, shr, endb], 0xFF82, rows)
	# op 29, pushed sign word zero (EF1B STZ $04): logical shift right
	_fetch(shr, [0x34, push, 0x31, shr, endb], 0x0002, rows)        # 4 >> 1
	_fetch(shr, [0x34, push, 0x30, shr, endb], 0x0000, rows)        # count 0 leaves $02 (the count)
	_fetch(shr, [0x34, push, 0x02, 16, shr, endb], 0x0000, rows)    # count 16 -> 0
	# op 29, pushed sign word nonzero, value bit 15 clear (EF2D BPL takes the LSR loop, sign stays)
	_fetch(shr, [0x03, 0x05, 0x0F, push, 0x32, shr, endb], 0x03C1, rows)  # 0x0F05 >> 2, logical
	# op 29, pushed sign word nonzero, value bit 15 set (EF33 SEC / EF34 ROR count times: ones in at bit 15)
	_fetch(shr, [0x03, 0x23, 0x81, push, 0x32, shr, endb], 0xE048, rows)  # (0x8123 >> 2) | 0xC000
	_fetch(shr, [0x03, 0x23, 0x81, push, 0x34, shr, endb], 0xF812, rows)  # (0x8123 >> 4) | 0xF000
	_fetch(shr, [0x03, 0x23, 0x81, push, 0x02, 16, shr, endb], 0xFFFF, rows)  # every ROR fills bit 15
	_fetch(shr, [0x03, 0x23, 0x81, push, 0x02, 18, shr, endb], 0xFFFF, rows)  # and stays $FFFF


func _fetch(shop: int, bytes: Array, want: int, rows: Array) -> void:
	var vm = TitleVMScript.new()
	var stream := PackedByteArray(bytes)
	var why: String = vm.load_resource(_synthetic(stream))
	if why != "":
		rows.append(["resource_refused_op%d" % shop, -1, want])
		return
	vm.ptr_bank = 0x93
	vm.ptr_lo = 0xC000
	rows.append(["op%d_%d" % [shop, rows.size()], vm.fetch() & 0xFFFF, want])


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


# ---- operand forms a run actually exercised (diagnostic; from vm.shift_ops) ----
func _forms(rec: Array) -> Dictionary:
	var f := {"op28": 0, "op29": 0, "sign_word_nonzero": 0, "count_zero": 0, "ones_fill": 0, "logical": 0}
	for r in rec:
		if int(r[0]) == 28:
			f.op28 += 1
		else:
			f.op29 += 1
			if int(r[1]) != 0 and (int(r[2]) & 0x8000) != 0:
				f.ones_fill += 1
			else:
				f.logical += 1
		if int(r[1]) != 0:
			f.sign_word_nonzero += 1
		if int(r[3]) == 0:
			f.count_zero += 1
	return f


# ---- job runner: the test_vm.gd contract, duplicated verbatim (that file is not this mission's) ----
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
	out["stopped"] = vm.stopped
	out["forms"] = _forms(vm.shift_ops)
	out["shift_ops"] = vm.shift_ops
