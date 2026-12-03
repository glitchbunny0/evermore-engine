## Oracle-call replay: full slot image and operand cursor at handler entry/exit.
## Usage: -- JOB.json OUT.json; all recorded content stays private.
extends SceneTree
const Runner = preload("res://engine/objects/object_runner.gd")
const Entity = preload("res://engine/entity/entity.gd")

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if job.has("demo_resource"):
		quit(demo_replay(job, args[1]))
		return
	var resource = JSON.parse_string(FileAccess.get_file_as_string(str(job.resource)))
	var runner = Runner.new()
	var out := {"calls": 0, "equal": 0, "first_diff": null, "errors": [], "by_opcode": {}, "selftests": []}
	if not runner.load_resource(resource.get("object_scripts", {})):
		out.errors.append_array(runner.errors)
	else:
		# The callback is the unchanged title palette allocation (not a record's exit value).
		runner.palette_request = func(_key): return 0x0A
		var fh := FileAccess.open(str(job.records), FileAccess.READ)
		while not fh.eof_reached():
			var line := fh.get_line()
			if line == "": continue
			var record = JSON.parse_string(line)
			var entry: Dictionary = record.entry
			var after: Dictionary = record.exit
			var slot = Runner.Slot.new()
			slot.image = str(entry.image).hex_decode()
			runner.ptr = int(entry.ptr)
			var ok: bool = runner.handler(slot, int(entry.op))
			var same: bool = ok and slot.image.hex_encode() == str(after.image) and runner.ptr == int(after.ptr)
			out.calls += 1
			var key := "%02X%s" % [int(entry.op), ":tick" if entry.tick else ""]
			out.by_opcode[key] = int(out.by_opcode.get(key, 0)) + 1
			if same:
				out.equal += 1
			elif out.first_diff == null:
				var expected := str(after.image).hex_decode()
				var diffs := []
				for at in slot.image.size():
					if slot.image[at] != expected[at]: diffs.append(at)
				out.first_diff = {"f": entry.f, "h": entry.h, "op": entry.op, "offsets": diffs,
						"ptr_native": runner.ptr, "ptr_oracle": after.ptr}
		out.errors.append_array(runner.errors)
		# Independent algebraic fixtures, not copied script bytes.
		var slot = Runner.Slot.new()
		runner.ptr = 0xC8FFFF
		runner.handler(slot, 3)
		out.selftests.append(["duration_saves_post_opcode_cursor", slot.duration == 3 and slot.cursor == 0xFFFF])
		slot.restart = 0x4321
		runner.handler(slot, 0x2D)
		out.selftests.append(["restart_uses_slot_not_current_cursor", slot.cursor == 0x4321 and runner.ptr == 0xC84321])
		var before: PackedByteArray = slot.image.duplicate()
		runner.handler(slot, 0x21)
		out.selftests.append(["normal_noop_preserves_slot", before == slot.image])
		slot.bank = 0xC8
		slot.cursor = 0xFFFF
		slot.duration = 2
		runner.bytes[0xC8FFFF] = 0x80
		runner.run(slot)
		out.selftests.append(["tick_holds_saved_cursor", slot.cursor == 0xFFFF and slot.duration == 1])
		runner.run(slot)
		out.selftests.append(["tick_expiry_wraps_word_not_bank", slot.cursor == 0 and slot.bank == 0xC8 and slot.duration == 1])
		var target := int(resource.object_scripts.idle_target)
		runner.select(slot, target)
		slot.duration = 7
		slot.cursor += 2
		var saved: int = slot.cursor
		runner.select(slot, target)
		out.selftests.append(["same_pointer_does_not_restart", slot.cursor == saved and slot.duration == 7])
		slot.ww(0x3C, 0x2000)
		var named_stop: bool = not runner.handler(slot, 0x41) and str(runner.errors[-1]).contains("outside title")
		out.selftests.append(["effectful_loop_is_named_stop", named_stop])
		runner.errors.clear()
	var f := FileAccess.open(args[1], FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	var tests_ok := true
	for test in out.selftests:
		tests_ok = tests_ok and bool(test[1])
	quit(0 if out.errors.is_empty() and out.calls == out.equal and tests_ok else 1)


## Demo replay (mission port-031): every recorded handler call of the attract window, entry state in, exit state
## compared; host calls are named events whose arguments and call-time slot image are compared before the
## callee's recorded outcome (its slot/dp writes, the registers it hands back) is fed.
func word_at(buf: PackedByteArray, at: int) -> int:
	return buf[at] | (buf[at + 1] << 8)

func host_event(st: Dictionary, runner, slot, site: int, callee: int, args: Dictionary, feeds_slot := true) -> Dictionary:
	var evs: Array = st.events
	while st.idx < evs.size() and str(evs[st.idx].k) == "M":
		st.diffs.append("arm marker %s" % evs[st.idx].marker)
		st.idx += 1
	if st.idx + 1 >= evs.size() or str(evs[st.idx].k) != "C" or str(evs[st.idx + 1].k) != "B":
		st.diffs.append("host %06X at %06X not recorded" % [callee, site])
		return {}
	var c: Dictionary = evs[st.idx]
	var b: Dictionary = evs[st.idx + 1]
	st.idx += 2
	st.host_events += 1
	if int(c.pc) != site or int(c.callee) != callee:
		st.diffs.append("host target %06X/%06X recorded %06X/%06X" % [site, callee, int(c.pc), int(c.callee)])
	var cdp: PackedByteArray = str(c.dp).hex_decode()
	for key in args:
		var want: int
		if key == "a":
			want = int(c.regs.a) & 0xFFFF
		elif key == "y":
			want = int(c.regs.y) & 0xFFFF
		else:
			want = word_at(cdp, str(key).substr(2).hex_to_int())
		if int(args[key]) != want:
			st.diffs.append("host %06X arg %s %04X recorded %04X" % [callee, key, int(args[key]), want])
	if slot.image.hex_encode() != str(c.image):
		st.diffs.append("host %06X slot at call %s" % [callee, first_offsets(slot.image, str(c.image).hex_decode())])
	var ndp: PackedByteArray = runner.dp.duplicate()
	ndp[0x5D] = runner.ptr & 0xFF
	ndp[0x5E] = (runner.ptr >> 8) & 0xFF
	ndp[0x5F] = (runner.ptr >> 16) & 0xFF
	if ndp != cdp:
		st.diffs.append("host %06X dp at call %s" % [callee, first_offsets(ndp, cdp)])
	var bimg: PackedByteArray = str(b.image).hex_decode()
	var cimg: PackedByteArray = str(c.image).hex_decode()
	var bdp: PackedByteArray = str(b.dp).hex_decode()
	var fx := {}
	for at in cimg.size():
		if bimg[at] != cimg[at]:
			fx[at] = bimg[at]
	var dfx := {}
	for at in cdp.size():
		if bdp[at] != cdp[at]:
			if at >= 0x5D and at <= 0x5F:
				st.diffs.append("host %06X wrote the cursor dp $%02X" % [callee, at])
			else:
				dfx[at] = bdp[at]
	var key := "%06X" % callee
	st.fed[key] = st.fed.get(key, {})
	if feeds_slot:
		for at in fx:
			st.fed[key]["slot+%02X" % at] = 1
	else:
		st.fed[key]["returned slot+0C"] = 1
	for at in dfx:
		st.fed[key]["dp%02X" % at] = 1
	return {"a": int(b.regs.a) & 0xFFFF, "carry": int(b.regs.p) & 1, "y": int(b.regs.y) & 0xFFFF,
			"slot": fx, "dp": dfx, "image_after": bimg}

## Mission port-033 (native callees): the event of a call to one of the four entity routines. The call's arguments,
## slot image and direct page are compared as in host_event; the host hands back only the world the routine reads
## (the stepped call's read set and its entry registers, from the same session), never its outcome: the routine
## runs in the runner's engine (object_runner.run_entity). The fed set of these callees stays empty.
func host_world(st: Dictionary, runner, slot, site: int, callee: int, args: Dictionary) -> Dictionary:
	var evs: Array = st.events
	while st.idx < evs.size() and str(evs[st.idx].k) == "M":
		st.diffs.append("arm marker %s" % evs[st.idx].marker)
		st.idx += 1
	if st.idx + 1 >= evs.size() or str(evs[st.idx].k) != "C" or str(evs[st.idx + 1].k) != "B":
		st.diffs.append("host %06X at %06X not recorded" % [callee, site])
		return {}
	var c: Dictionary = evs[st.idx]
	st.idx += 2
	st.host_events += 1
	if int(c.pc) != site or int(c.callee) != callee:
		st.diffs.append("host target %06X/%06X recorded %06X/%06X" % [site, callee, int(c.pc), int(c.callee)])
	var cdp: PackedByteArray = str(c.dp).hex_decode()
	for key in args:
		var want: int
		if key == "a":
			want = int(c.regs.a) & 0xFFFF
		elif key == "y":
			want = int(c.regs.y) & 0xFFFF
		else:
			want = word_at(cdp, str(key).substr(2).hex_to_int())
		if int(args[key]) != want:
			st.diffs.append("host %06X arg %s %04X recorded %04X" % [callee, key, int(args[key]), want])
	if slot.image.hex_encode() != str(c.image):
		st.diffs.append("host %06X slot at call %s" % [callee, first_offsets(slot.image, str(c.image).hex_decode())])
	var ndp: PackedByteArray = runner.dp.duplicate()
	ndp[0x5D] = runner.ptr & 0xFF
	ndp[0x5E] = (runner.ptr >> 8) & 0xFF
	ndp[0x5F] = (runner.ptr >> 16) & 0xFF
	if ndp != cdp:
		st.diffs.append("host %06X dp at call %s" % [callee, first_offsets(ndp, cdp)])
	var key := "%06X" % callee
	st.fed[key] = st.fed.get(key, {})
	st.native[key] = int(st.native.get(key, 0)) + 1
	if not c.has("entity") or int(c.entity) < 0 or int(c.entity) >= st.entity.size():
		st.diffs.append("host %06X: no stepped call recorded" % callee)
		return {}
	var rec: Dictionary = st.entity[int(c.entity)]
	if str(rec.r) != key:
		st.diffs.append("host %06X: stepped call is %s" % [callee, str(rec.r)])
	var draws := []
	for ev in rec.get("events", []):
		if str(ev.name) == "rng_step":
			draws.append(int(ev.ret_a))
	return {"reads": rec.reads, "regs": rec.regs, "draws": draws}

func first_offsets(a: PackedByteArray, b: PackedByteArray) -> Array:
	var out := []
	for at in min(a.size(), b.size()):
		if a[at] != b[at]:
			out.append("+%02X" % at)
	return out

func demo_replay(job: Dictionary, out_path: String) -> int:
	var resource = JSON.parse_string(FileAccess.get_file_as_string(str(job.demo_resource)))
	var runner = Runner.new()
	var out := {"calls": 0, "equal": 0, "first_diffs": [], "errors": [], "by_opcode": {}, "kinds": {},
			"host_events": 0, "fed": {}, "load_errors": []}
	if not runner.load_demo_resource(resource):
		out.load_errors.append_array(runner.errors)
		var f0 := FileAccess.open(out_path, FileAccess.WRITE)
		f0.store_string(JSON.stringify(out) + "\n")
		f0.close()
		return 1
	var st := {"idx": 0, "events": [], "diffs": [], "host_events": 0, "fed": {}, "native": {}, "entity": []}
	var slot = Runner.Slot.new()
	var native: bool = job.has("entity_records")
	if native:
		# Mission port-033: the four entity routines run natively; their world reads come from the same session.
		var ef := FileAccess.open(str(job.entity_records), FileAccess.READ)
		while ef != null and not ef.eof_reached():
			var el := ef.get_line()
			if el != "":
				st.entity.append(JSON.parse_string(el))
		runner.entity = Entity.new()
		runner.entity.rom = FileAccess.get_file_as_bytes(str(job.rom))
		out["native_callees"] = Runner.ENTITY_ROUTINES.map(func(a): return "%06X" % a)
	runner.host = func(site, callee, args):
		if native and Runner.ENTITY_ROUTINES.has(callee):
			return host_world(st, runner, slot, site, callee, args)
		return host_event(st, runner, slot, site, callee, args)
	runner.palette_request = func(key):
		if native:
			var rn: Dictionary = runner.call_host(slot, 0x908863, 0x90CD7F, {"a": key})
			return int(rn.image_after[0x0C]) if rn.has("image_after") else -1
		var r: Dictionary = host_event(st, runner, slot, 0x908863, 0x90CD7F, {"a": key}, false)
		var dfx: Dictionary = r.get("dp", {})
		for at in dfx:
			runner.dp[int(at)] = int(dfx[at])
		return int(r.image_after[0x0C]) if r.has("image_after") else -1
	var fh := FileAccess.open(str(job.records), FileAccess.READ)
	while not fh.eof_reached():
		var line := fh.get_line()
		if line == "": continue
		var rec = JSON.parse_string(line)
		var entry: Dictionary = rec.entry
		var after: Dictionary = rec.exit
		slot.image = str(entry.image).hex_decode()
		runner.ptr = int(entry.ptr)
		runner.object_slot = int(entry.h)
		runner.handle = int(entry.h)
		runner.dp = str(entry.dp).hex_decode()
		runner.product = -1
		runner.cells = {}
		for k in entry.cells:
			var raw: PackedByteArray = str(entry.cells[k]).hex_decode()
			for i in raw.size():
				runner.cells[k.hex_to_int() + i] = raw[i]
		runner.errors.clear()
		st.idx = 0
		st.events = rec.events
		st.diffs = []
		var op := int(entry.op)
		var ok: bool = runner.handler(slot, op)
		var diffs: Array = st.diffs
		if not ok or not runner.errors.is_empty():
			diffs.append("handler failed: %s" % str(runner.errors))
		if st.idx < st.events.size():
			diffs.append("recorded events not met natively: %d" % (st.events.size() - st.idx))
		var eimg: PackedByteArray = str(after.image).hex_decode()
		if slot.image != eimg:
			diffs.append("exit slot %s" % str(first_offsets(slot.image, eimg)))
		if runner.ptr != int(after.ptr):
			diffs.append("exit cursor %06X recorded %06X" % [runner.ptr, int(after.ptr)])
		if runner.object_slot != (int(after.regs.y) & 0xFFFF):
			diffs.append("object slot %04X recorded exit Y %04X" % [runner.object_slot, int(after.regs.y) & 0xFFFF])
		var ndp: PackedByteArray = runner.dp.duplicate()
		ndp[0x5D] = runner.ptr & 0xFF
		ndp[0x5E] = (runner.ptr >> 8) & 0xFF
		ndp[0x5F] = (runner.ptr >> 16) & 0xFF
		var edp: PackedByteArray = str(after.dp).hex_decode()
		if ndp != edp:
			diffs.append("exit dp %s" % str(first_offsets(ndp, edp)))
		if after.has("product"):
			var pw := str(after.product).hex_decode()
			if runner.product != (pw[0] | (pw[1] << 8)):
				diffs.append("exit product $4216 %04X recorded %04X" % [runner.product, pw[0] | (pw[1] << 8)])
		out.calls += 1
		var key := "%02X" % op
		if not out.by_opcode.has(key):
			out.by_opcode[key] = [0, 0]
		out.by_opcode[key][0] += 1
		if diffs.is_empty():
			out.equal += 1
			out.by_opcode[key][1] += 1
		else:
			for d in diffs:
				var kind: String = str(d).split(" ")[0] + " " + str(d).split(" ")[1]
				out.kinds["%s %s" % [key, kind]] = int(out.kinds.get("%s %s" % [key, kind], 0)) + 1
			if out.first_diffs.size() < 40:
				out.first_diffs.append({"f": entry.f, "h": entry.h, "op": key, "ptr": "%06X" % int(entry.ptr), "diffs": diffs})
	out.host_events = st.host_events
	out.fed = st.fed
	out.native_calls = st.native
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	return 0 if out.calls > 0 and out.calls == out.equal else 1
