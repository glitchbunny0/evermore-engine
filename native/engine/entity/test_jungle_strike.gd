## Recorded-call adapter for jungle combat and player control. No recorded result enters engine logic.
## -- JOB OUT: JOB has rom and records (jungle_strike_check capture's entity-call rows).
extends SceneTree

const Replay = preload("res://engine/objpass/test_objpass.gd")
const Host = Replay.ObjUnitHost

# The scene adapter uses an image rather than the object host. Track every read and
# store, including unchanged stores, so its unit check has the same strict contract.
class TrackProbe extends "res://engine/scene/scene_change.gd":
	var own := {}
	var available := {}
	var missing := {}
	func r8(o: int) -> int:
		var off := o & 0x1FFFF
		if not own.has(off) and not available.has(off):
			missing[off] = true
		return super.r8(off)
	func r16(o: int) -> int:
		return r8(o) | (r8(o + 1) << 8)
	func w8(o: int, v: int) -> void:
		own[o & 0x1FFFF] = v & 0xFF
		super.w8(o, v)
	func w16(o: int, v: int) -> void:
		w8(o, v)
		w8(o + 1, v >> 8)

class AnimationReadProbe extends Host:
	var old_bank_reads := 0
	func rd8(bus: int) -> int:
		if (bus & 0xFFFF) == 0x4002:
			old_bank_reads += 1
		return super.rd8(bus)

class ReselectProbe extends Host:
	var blocked := false
	var selected := 0
	var chosen_cursor := -1
	func footprint_is_blocked(_slot: int) -> bool:
		return blocked
	func anim_set_stand_animation() -> void:
		selected += 1
		if chosen_cursor >= 0:
			put16(get16(SLOT), chosen_cursor)
			put8(get16(SLOT) + 2, chosen_cursor >> 16)

class EnemyArmProbe extends "res://engine/entity/b597.gd":
	var hit := false
	var calls := []
	func attack_hits(attacker: int, target: int) -> bool:
		calls.append(["hit", attacker, target])
		return hit
	func damage_amount(attacker: int, target: int) -> int:
		calls.append(["amount", attacker, target])
		return 17
	func apply_damage(target: int, amount: int) -> void:
		calls.append(["damage", target, amount])
	func link_attacker(attacker: int, target: int) -> void:
		calls.append(["link", attacker, target])

class StingProbe extends "res://engine/entity/b597.gd":
	var hit := false
	var calls := []
	func attack_hits(attacker: int, target: int) -> bool:
		calls.append(["hit", attacker, target])
		return hit
	func damage_amount(attacker: int, target: int) -> int:
		calls.append(["amount", attacker, target])
		return 16
	func apply_direct_damage(target: int, amount: int) -> void:
		calls.append(["direct", target, amount])
	func link_attacker(attacker: int, target: int) -> void:
		calls.append(["link", attacker, target])

func selftests(e) -> Array:
	var rows := []
	for same_script in [false, true]:
		var p := AnimationReadProbe.new()
		p.mem = {}
		p.rom.resize(0x300000)
		var table: int = p.anim_ANIM_SETS & 0x3FFFFF
		p.rom[table] = 0x34
		p.rom[table + 1] = 0x12
		p.rom[table + 2] = 0x10
		p.put16(0x4000 + p.anim_F_SCRIPT, 0x1234 if same_script else 0x2345)
		p.put8(0x4000 + p.anim_F_CURSOR_BANK, 0x10)
		var selected: Array = p.anim_set_animation(0x4000, 0)
		rows.append(["animation_bank_read_%s" % str(same_script),
			bool(selected[1]) != same_script and p.old_bank_reads == (1 if same_script else 0)])
	for blocked in [false, true]:
		for cursor in [-1, 0x128765, 0x228765]:
			var p := ReselectProbe.new()
			p.mem = {}
			p.put16(p.SLOT, 0x4000)
			p.put16(0x4000, 0x8765)
			p.put8(0x4002, 0x12)
			p.put16(p.SCRIPT_PTR, 0x1234)
			p.put8(p.SCRIPT_PTR + 2, 0x34)
			p.blocked = blocked
			p.chosen_cursor = cursor
			p.run_handler(0x908815, 0x48, 0x4000, false)
			var expected: int = 0x341234 if blocked else (0x128765 if cursor < 0 else cursor)
			var actual: int = p.get16(p.SCRIPT_PTR) | (p.get8(p.SCRIPT_PTR + 2) << 16)
			rows.append(["reselect_%s_%d" % [str(blocked), cursor], actual == expected and p.selected == (0 if blocked else 1)])
	for hit in [false, true]:
		var p := EnemyArmProbe.new()
		p.hit = hit
		var continued := p.apply_enemy_damage(123, 456)
		var want := [["hit", 123, 456]]
		if hit:
			want.append_array([["amount", 123, 456], ["damage", 456, 17], ["link", 123, 456]])
		rows.append(["enemy_hit_%s" % str(hit), continued and p.calls == want])
	for gate in [0x0000, 0x0080]:
		for hit in [false, true]:
			var p := StingProbe.new()
			p.mem = {0x2261: gate}
			p.hit = hit
			var continued := p.apply_sting_effect(123, 456, true)
			var want := [["hit", 123, 456]] if gate == 0 else []
			if gate == 0 and hit:
				want.append_array([["amount", 123, 456], ["direct", 456, 16], ["link", 123, 456]])
			rows.append(["sting_%s_%s" % [str(gate != 0), str(hit)], continued and p.calls == want])
	var sp := StingProbe.new()
	sp.mem = {0x2261: 0x0080}
	sp.hit = true
	var ungated_continued := sp.apply_sting_effect(123, 456, false)
	rows.append(["sting_ungated", ungated_continued and sp.calls == [["hit", 123, 456], ["amount", 123, 456], ["direct", 456, 16], ["link", 123, 456]]])
	var dog := 0x4F37
	for immune in [0x0000, 0x4000]:
		for barred in [0x0000, 0x0109]:
			e.mem = {}
			e.reset()
			e.put16(dog + 0x0010, immune)
			e.put16(dog + 0x0014, barred)
			e.put16(dog + 0x0076, 29)
			e.put16(dog + 0x0012, 0x0040)
			e.apply_direct_damage(dog, 16)
			var blocked: bool = immune != 0 or barred != 0
			var health: int = 29 if blocked else 45
			var flags: int = 0x0040 if blocked else 0x0458
			var damage_word: int = 0 if blocked else 16
			rows.append(["sting_apply_%04X_%04X" % [immune, barred],
				e.get16(dog + 0x0076) == health and e.get16(dog + 0x0012) == flags and e.get16(0x0EA2) == damage_word
				and e.errors.is_empty() and e.unrecorded.is_empty()])
	var random := RandomNumberGenerator.new()
	random.seed = 144
	for i in 1024:
		var limit: int = [0, 1, 255, 256, 257, 32767, 65535][i % 7] if i < 49 else random.randi() & 0xFFFF
		var value: int = [0, 1, 255, 256, 257, 32767, 65535][(i / 7) % 7] if i < 49 else random.randi() & 0xFFFF
		e.mem = {0x000E: 0, 0x000F: 0}
		e.reset()
		e.replay_named = true
		e.draw_i = 0
		e.draws = [[value, 0, 0, 0, "rng_step", []]]
		var got: int = e.random_spread(limit, 0)
		var expected: int = (limit * value) >> 16
		rows.append(["spread_%d" % i, got == expected and e.get16(2) == expected and e.get16(4) == 0 and e.errors.is_empty() and e.unrecorded.is_empty()])
	return rows

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if not job is Dictionary:
		quit(3)
		return
	var e = Host.new()
	e.rom = FileAccess.get_file_as_bytes(str(job.rom))
	if e.rom.size() < 0x300000:
		quit(3)
		return
	if job.get("selftest", false):
		var rows := selftests(e)
		var fo := FileAccess.open(args[1], FileAccess.WRITE)
		fo.store_string(JSON.stringify({"selftests": rows}) + "\n")
		fo.close()
		var okay := true
		for row in rows:
			okay = okay and bool(row[1])
		quit(0 if okay else 1)
		return
	var input := FileAccess.open(str(job.records), FileAccess.READ)
	var output := FileAccess.open(args[1], FileAccess.WRITE)
	if input == null or output == null:
		quit(3)
		return
	while not input.eof_reached():
		var line := input.get_line()
		if line.is_empty():
			continue
		var rec: Dictionary = JSON.parse_string(line)
		e.mem = {}
		for p in rec.reads:
			e.mem[int(p[0])] = int(p[1])
		e.reset(rec.regs)
		e.replay_named = true
		e.sound_replay = true
		e.draw_i = 0
		e.draws = []
		for ev in rec.get("events", []):
			e.draws.append([int(ev.ret_a), int(ev.ret_p), int(ev.ret_x), int(ev.ret_y), str(ev.name), ev.get("state", [])])
		var result
		var io: Array
		var events: Array
		var errors: Array
		var unrecorded: Array
		var draws_used: int
		var written: Dictionary
		if str(rec.r) == "8F98E8":
			var track := TrackProbe.new()
			track.setup(PackedByteArray(), PackedByteArray(), [])
			for p in rec.reads:
				track.ram[int(p[0])] = int(p[1])
				track.available[int(p[0])] = true
			track.track_restart()
			written = track.own
			io = []
			events = []
			errors = [] if track.stopped.is_empty() else [track.stopped]
			unrecorded = track.missing.keys()
			draws_used = 0
		else:
			result = run_root(e, rec)
			written = e.own
			io = e.io
			events = e.events
			errors = e.errors
			unrecorded = e.unrecorded.keys()
			draws_used = e.draw_i
		var writes := []
		var keys: Array = written.keys()
		keys.sort()
		for off in keys:
			if off <= int(rec.regs.sp) and int(rec.regs.sp) - off < 0x200:
				continue
			writes.append([off, written[off]])
		output.store_line(JSON.stringify({"i": rec.i, "r": rec.r, "result": result, "writes": writes,
			"io": io, "events": events, "draws_used": draws_used, "errors": errors,
			"unrecorded": unrecorded}))
	input.close()
	output.close()
	quit(0)

## Entry registers are arguments at this test seam only. The runtime keeps no CPU model.
func run_root(e, rec: Dictionary):
	var r: int = str(rec.r).hex_to_int()
	var slot: int = int(rec.regs.y) & 0xFFFF
	var current: int = e.get16(e.SLOT) if r in [0x8F9855, 0x8FB597, 0x8FB67D, 0x8FB72E, 0x8FB788, 0x8FB790, 0x8FB885, 0x8FBFFC, 0x908815] else slot
	match r:
		0x80AD61:
			return e.random_spread(e.rd16(2), int(rec.regs.p) & 1)
		0x8FCBB3:
			e.anim_step(slot)
		0x8FD03D:
			e.anim_dog(slot)
		0x8F9855:
			return e.anim_acquire_near_track()
		0x8FB597:
			e.run_attack(current)
		0x8FB67D:
			return e.apply_enemy_damage(current, slot)
		0x8FB72E:
			return e.apply_damage_effect(current, slot, 0x8F9787)
		0x8FB788:
			return e.apply_sting_effect(current, slot, true)
		0x8FB790:
			return e.apply_sting_effect(current, slot, false)
		0x8FB885:
			return e.footprint_is_blocked(current)
		0x8FBFFC:
			return e.damage_amount(current, slot)
		0x9087BF:
			e.handler_area_step(slot)
		0x908815:
			e.run_handler(r, 0x48, current, false)
		0x9088C1:
			e.handler_sound_word(slot, true)
		0x908953:
			e.handler_sound_id(slot, true)
		0x8FD169:
			return e.anim_pursue(slot)
		0x8FD823:
			return e.anim_pick_party_target(slot)
		0x8FD97B:
			return e.anim_target_out_of_range(slot)
		_:
			e.stop("jungle recorded-call adapter has no entry %06X" % r)
	return null
