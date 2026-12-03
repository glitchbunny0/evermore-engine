## test_small.gd — a2: every recorded call of each small system of the frame-logic pass, alone from its own entry
## state (mission port-041; checks/pass_check.py `units` drives it). Usage: godot --headless --path native --script
## res://engine/pass/test_small.gd -- JOB.json OUT.json
##
## A unit record (pass_check capture, the Stepper of entity_host_check.py) carries the call's entry registers, its
## read set (bytes read before its own stores, live values), its write set read back at the return, its I/O stores,
## its named events (sound senders, RNG draws: the registers they hand back) and its exit registers. The replay
## seats the read set as the host's memory (a read outside it is an error by name), runs the transcription
## (small.gd) and compares the exit registers, the written cells (set and values; stack scratch below the entry S
## excluded) and the I/O stores.
extends SceneTree

const PassHost = preload("res://checks/cpu/pass_cpu.gd")   # port-079: pass_host.gd + the harness register file
const Small = preload("res://engine/pass/small.gd")
const ModeHost = preload("res://engine/chain/mode_host.gd")   # port-148: the whole-WRAM host of the dog switch


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var job = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if job == null:
		quit(3)
		return
	if job.has("dog_switch"):
		quit(replay_dog_switch(job, args[1]))
		return
	quit(replay(job, args[1]))


## port-148 (checks/dog_switch_check.py): the SELECT hand-over's recorded calls, each from the original's whole WRAM
## at its head with its register inputs by value (the routine's arguments); one output row per call: the cells it
## changed (value differs from the entry image), the type handlers it ran, its errors. `plant` ([cell, xor]) alters
## every entry image (a negative control).
class DogObserver:
	var waits := 0
	func interrupt_point(_h, where: String, _k: int) -> void:
		if where == "wait":
			waits += 1


func replay_dog_switch(job: Dictionary, selftest_path: String) -> int:
	var rom := FileAccess.get_file_as_bytes(str(job.rom))
	var ims := FileAccess.get_file_as_bytes(str(job.images))
	var f := FileAccess.open(str(job.out), FileAccess.WRITE)
	var plant: Array = job.get("plant", [])
	var k := 0
	for c in job.calls:
		var im := ims.slice(k * 0x20000, (k + 1) * 0x20000)
		k += 1
		if plant.size() == 2:
			im[int(plant[0])] = im[int(plant[0])] ^ int(plant[1])
		var h = ModeHost.new()
		h.rom = rom
		h.mem = {}
		for o in im.size():
			h.mem[o] = im[o]
		h.own = {}
		h.view = {}
		h.me_sound_native = true
		var ob := DogObserver.new()
		h.hooks = ob
		h.anim_handler_runs = {}
		var x: int = int(c.x) & 0xFFFF
		var y: int = int(c.y) & 0xFFFF
		match str(c.r):
			"8CF522": Small.pass_music_request(h)
			"8CF57D": Small.pass_select_pressed(h)
			"8CF5A8": Small.pass_switch_leader(h)
			"8F98E8": h.restart_track(h.rd16(0x00004E))
			"8F98C7": h.release_track(x)
			"8F950B": Small.pass_health_blink(h)
			"8FCBB3": h.anim_step(y)
			_:
				h.errors.append("no adapter for %s" % str(c.r))
		if ob.waits != 0:
			h.errors.append("a wait-free routine took %d frame waits" % ob.waits)
		var changed: Array = []
		for o in h.own:
			if int(h.own[o]) != im[int(o)]:
				changed.append([int(o), int(h.own[o])])
		var handlers: Array = []
		for e in h.anim_handler_runs:
			handlers.append("%04X" % int(e))
		f.store_line(JSON.stringify({"r": str(c.r), "changed": changed, "handlers": handlers, "errors": h.errors}))
	f.close()
	var res := dog_switch_selftests()
	var sf := FileAccess.open(selftest_path, FileAccess.WRITE)
	sf.store_string(JSON.stringify(res) + "\n")
	sf.close()
	return 0 if bool(res.ok) else 1


## Synthetic checks of the switch's arithmetic (no recording): the leader word flips between the party records.
func dog_switch_selftests() -> Dictionary:
	var rows := []
	rows.append(["boy_to_dog", (0x4E89 ^ 0x01BE) == 0x4F37])
	rows.append(["dog_to_boy", (0x4F37 ^ 0x01BE) == 0x4E89])
	rows.append(["blink_members", int(Small.BLINK_BOY.record) == 0x4E89 and int(Small.BLINK_DOG.record) == 0x4F37])
	var ok := true
	for r in rows:
		ok = ok and bool(r[1])
	return {"rows": rows, "ok": ok}


## port-074: a unit record's call: the small systems are plain calls (the unit's entry S is after the JSL's push, so
## the adapter pops the return address the original's RTL pops), their exit registers mapped from the outcome
## (pass_exit_registers); 8F:8979 (hud.gd hud_status_bar) as well: the HUD leaves 16-bit widths (8C:CA8E loads a word
## first), DB untouched, and its RTL pops the return address (moved here from hud.gd f_8F8979, port-079).
static func pass_run_unit(h, target: int) -> void:
	if target == 0x8F8979:
		h.hud_status_bar()
		h.m8 = false
		h.x8 = false
		h.S = (h.S + 3) & 0xFFFF
		return
	var entry := {"a": h.A, "x": h.X, "y": h.Y, "db": h.DB, "c": h.C, "v": h.V, "errors": h.errors.size()}
	var outcome: Dictionary = Small.run(h, target)
	h.S = (h.S + 3) & 0xFFFF
	pass_exit_registers(h, target, entry, outcome)


## port-074: the test-side register adapter. The readable systems decide on named values and work no register; the
## recordings carry the original's exit registers. This maps each system's outcome (small.gd / landed.gd returns)
## and its entry registers (the ones the original passes through) onto the register file the original leaves, so
## the harnesses compare every exit register exactly. N/Z "of the bank" are the original's last PLB (the caller's
## data bank pulled back); "of" a value: its sign and zero bits at 16 bits.
static func pass_exit_registers(h, target: int, entry: Dictionary, outcome: Dictionary) -> void:
	if h.errors.size() > int(entry.errors):
		return                                # a stop by name in this call: the call is failed by its error
	var pull_bank := func():
		h.N = (int(entry.db) & 0x80) != 0
		h.Z = (int(entry.db) & 0xFF) == 0
	match target:
		0x8CF522:
			# LDA $0EC8; SEP #$10 (X / Y high bytes cleared); LDX $3BBE; CMP top (equal: RTL) or the push and the
			# list walk (LDA [table] = 0 ends it; X the table index, Y the last list offset, C its last CMP); PLB
			h.Y = int(entry.y) & 0xFF
			if not bool(outcome.pushed):
				h.A = int(outcome.request)
				h.X = int(outcome.top)
				h.C = true
			else:
				h.A = 0
				h.X = int(outcome.lists_end)
				if int(outcome.last_offset) >= 0:
					h.Y = int(outcome.last_offset)
				h.C = bool(outcome.not_below)
			pull_bank.call()
		0x9098F2:
			# LDA $C9 / DEC A / STA: A the countdown left
			pass_value(h, int(outcome.left))
		0x808FED:
			# CPX $143A (C set: not below, or the fill loop's last CPX equal); SEP #$10; LDX #$40; REP; LDA #1; PLB
			h.A = 0x0001
			h.X = 0x0040
			h.Y = int(entry.y) & 0xFF
			h.C = true
			pull_bank.call()
		0x8C89B7:
			# still: TDC, LDA $9B (8-bit, zero), REP. A moving level ends in the volume sender: A / X / Y are the
			# sender's (objpass/sound.gd), its flags the caller's at its entry (PLP): LDA #$0028 (N / Z clear), C and
			# V of the 8-bit CLC / ADC of step and level (the senders of a fade-out restore them too)
			if not bool(outcome.moved):
				h.A = 0
				h.Z = true
				h.N = false
			else:
				var step: int = int(outcome.step)
				var level: int = int(outcome.level_sum) - step
				var low: int = int(outcome.level_sum) & 0xFF
				h.N = false
				h.Z = false
				h.C = int(outcome.level_sum) > 0xFF
				h.V = ((step ^ low) & (level ^ low) & 0x80) != 0
		0x91C62E:
			h.A = 0                               # LDA $23B5 (zero); PLB
			pull_bank.call()
		0x91BA84:
			# 90:CA01 on an odd frame loads Y from the second record ($0F42); LDA $0FB4 (zero); PLB
			if int(outcome.second_record) >= 0:
				h.Y = int(outcome.second_record)
			h.A = 0
			pull_bank.call()
		0x8CCA8E:
			h.A = int(outcome.markers)            # LDA $0B79, the BIT tests; PLB
			pull_bank.call()
		0x8CC7F9:
			h.X = int(outcome.read_end)           # LDX $0B2F; CPX $0B31 (equal)
			h.C = true
			h.Z = true
			h.N = false
		0x9198EE:
			# the two walks end with Y = A = $3914 (TYA / ADC / TAY; CPY equal), X the last record's +$14 (zero)
			h.A = 0x3914
			h.X = 0
			h.Y = 0x3914
			h.C = true
			h.V = false
			pull_bank.call()
		0x90DBC1:
			# the walk ends with A = $64E7 (ADC #$2C; CMP equal), X the last record $64BB, Y its zero word; PLB
			h.A = 0x64E7
			h.X = 0x64BB
			h.Y = 0
			h.C = true
			h.V = false
			pull_bank.call()
		0x8F950B:
			pass_blink_registers(h, entry, outcome)
		0x8EE5AE:
			pass_brightness_registers(h, outcome)


## A value's register image: A and its sign / zero bits.
static func pass_value(h, value: int) -> void:
	h.A = value & 0xFFFF
	h.N = (value & 0x8000) != 0
	h.Z = (value & 0xFFFF) == 0


## 8F:950B per its end: the last LDA / CMP of the decision, the plain colours' 9597 tail (LDA #$7E .. ADC #$01C2 ..
## LDA #$E1; LDX #$1E; JML 80:85FA, the landed seam), a blend's 95E4 tail (90:D36F leaves Y = $FFFE; LDA $14; ASL;
## TAX; JSL 80:85FA; PLB).
static func pass_blink_registers(h, entry: Dictionary, outcome: Dictionary) -> void:
	match str(outcome.get("end", "")):
		"paused":
			pass_value(h, int(outcome.word))      # LDA $22EB; BIT #1 (Z clear)
			h.Z = false
		"held":
			pass_value(h, int(outcome.word))      # CMP #$4E89 (C set); LDX #$4E89; LDA
			h.X = 0x4E89
			h.C = true
		"counting":
			var old := int(outcome.word)          # LDA $0B47; DEC $0B47; CMP #$000F
			h.A = old
			h.X = 0x4E89
			h.C = old >= 0x000F
			h.Z = old == 0x000F
			h.N = ((old - 0x000F) & 0x8000) != 0
		"plain":
			h.A = 0x00E1
			h.X = 0x001E
			h.C = false
			h.V = false
			h.N = false
			h.Z = false
		"blend":
			h.A = (int(outcome.colours) * 2) & 0xFFFF
			h.X = h.A
			h.Y = 0xFFFE
			h.C = false
			h.V = false
			h.N = (int(entry.db) & 0x80) != 0
			h.Z = (int(entry.db) & 0xFF) == 0
		"healthy":
			pass_value(h, 0)                      # LDA $0B49 (zero); C of the health CMP (or of CMP #$4E89)
			h.X = 0x4E89
			h.C = int(outcome.health) == 0 or int(outcome.health) >= 0x0400
		"waiting":
			pass_value(h, int(outcome.word))      # AND #$0007
			h.X = 0x4E89
			h.C = int(outcome.health) >= 0x0400


## 8E:E5AE's registers along the original's path from the values its step decided on (the reads before the stores):
## SEP #$20, A = $0B8B, CMP $0B83; REP #$20; LDA $0106 / BIT #$80 (force blank: RTL); LDA $0B83 (inactive: RTL);
## else SEP #$20, LDA $0B83 (8-bit), CMP $0106, the step (DEC / INC $0106, CMP again), REP #$20.
static func pass_brightness_registers(h, decided: Dictionary) -> void:
	var cap: int = int(decided.cap)
	var latch: int = int(decided.latch)
	var shadow: int = int(decided.shadow)
	h.sep(0x20)
	h.lda(cap)
	h.cmp(latch & 0xFF)
	if not h.C:
		latch = (latch & 0xFF00) | cap
	h.rep(0x20)
	h.lda(shadow)
	h.bit_imm(0x0080)
	var active := false
	if h.Z:
		h.lda(latch)
		active = h.N
	if active:
		h.sep(0x20)
		h.lda(latch & 0xFF)
		h.cmp(shadow & 0xFF)
		if not h.Z:
			var s2: int = ((shadow + 1) if not h.N else (shadow - 1)) & 0xFF
			h.cmp(s2)
		h.rep(0x20)


## port-074: the skeleton's register effects ahead of a call (8E:E3EF's own instructions between its calls): the
## first call gets A = the dp $7E word the pass saves (LDA $7E); after 8C:F522 the latch / clock code ends with
## LDA $143E (CMP #$FFFF unless zero); after the map pass 90:983E, LDA $0CB5 (LDY #$0DED when set: the skeleton's
## K2 line sets Y).
static func pass_skeleton_registers(h, target: int, previous: int) -> void:
	if previous == -1 and target == 0x8CF522:
		pass_value(h, h.rd16(0x00007E))
	elif previous == 0x8CF522:
		var scene_state: int = h.rd16(0x7E143E)
		pass_value(h, scene_state)
		if scene_state != 0:
			h.C = scene_state == 0xFFFF
			h.Z = scene_state == 0xFFFF
			h.N = ((scene_state + 1) & 0x8000) != 0
	elif previous == 0x90983E:
		var runner: int = h.rd16(0x7E0CB5)
		pass_value(h, runner)
		if runner != 0:
			h.N = false
			h.Z = false


func replay(job: Dictionary, out_path: String) -> int:
	var out := {"calls": 0, "equal": 0, "by_routine": {}, "first_diffs": [], "errors": [], "unrecorded_reads": 0,
			"reg_diag": {}, "reg_calls": 0, "first_reg_diffs": []}
	var h = PassHost.new()
	h.sound_replay = true                     # port-044: unit records hold no sender inputs (objpass.gd)
	h.rom = FileAccess.get_file_as_bytes(str(job.rom))
	if h.rom.size() < 0x300000:
		out.errors.append("rom image not readable")
	var fh := FileAccess.open(str(job.units), FileAccess.READ)
	while fh != null and not fh.eof_reached():
		var line := fh.get_line()
		if line == "":
			continue
		var u: Dictionary = JSON.parse_string(line)
		var r := str(u.r)
		var all_diffs := run_unit(h, u)
		# port-079: exit registers are a diagnostic (the engine keeps no register file; a1 compares content):
		# `exit <register>` lines are counted per routine and register, every other line decides the call
		var diffs := []
		var reg_seen := false
		for d in all_diffs:
			if str(d).begins_with("exit "):
				var key := "%s.%s" % [r, str(d).split(" ")[1]]
				out.reg_diag[key] = int(out.reg_diag.get(key, 0)) + 1
				reg_seen = true
			else:
				diffs.append(d)
		if reg_seen:
			out.reg_calls += 1
			if out.first_reg_diffs.size() < 10:
				out.first_reg_diffs.append({"r": r, "p": int(u.p), "f": int(u.f), "diffs": all_diffs})
		out.calls += 1
		if not out.by_routine.has(r):
			out.by_routine[r] = [0, 0]
		out.by_routine[r][0] += 1
		if diffs.is_empty():
			out.equal += 1
			out.by_routine[r][1] += 1
		elif out.first_diffs.size() < 30:
			out.first_diffs.append({"r": r, "p": int(u.p), "f": int(u.f), "diffs": diffs})
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out) + "\n")
	f.close()
	return 0 if out.calls > 0 and out.calls == out.equal and out.errors.is_empty() else 1


func run_unit(h, u: Dictionary) -> Array:
	var diffs := []
	h.mem = {}
	for p in u.reads:
		h.mem[int(p[0])] = int(p[1])
	h.reset(u["in"])
	var sp0 := int(u["in"].sp) & 0xFFFF
	var draws := []
	var rng := []
	for ev in u.events:
		draws.append([int(ev.ret_a), int(ev.ret_p), int(ev.ret_x), int(ev.ret_y), str(ev.name), []])
		if str(ev.name) == "rng_step":
			rng.append(int(ev.ret_a))
	h.draws = draws
	h.draw_i = 0
	var di := [0]
	h.draw = func(_site):
		if di[0] >= rng.size():
			return -1
		di[0] += 1
		return rng[di[0] - 1]
	var target := str(u.r).hex_to_int()
	if not Small.ROUTINES.has(target):
		return ["not transcribed %s" % str(u.r)]
	pass_run_unit(h, target)
	if not h.errors.is_empty():
		diffs.append("errors %s" % str(h.errors.slice(0, 3)))
	if not h.unrecorded.is_empty():
		var ks: Array = h.unrecorded.keys()
		ks.sort()
		diffs.append("unrecorded read %s" % str(ks.slice(0, 6).map(func(k): return "%05X" % k)))
	var ex: Dictionary = u.out
	var hr := {"a": h.A, "x": h.X, "y": h.Y, "sp": h.S, "db": h.DB}
	for k in ["a", "x", "y", "sp", "db"]:
		var mask := 0xFF if k == "db" else 0xFFFF
		if (int(hr[k]) & mask) != (int(ex[k]) & mask):
			diffs.append("exit %s %04X recorded %04X" % [k, int(hr[k]) & mask, int(ex[k]) & mask])
	if (h.p_byte() & 0xF3) != (int(ex.p) & 0xF3):
		diffs.append("exit P %02X recorded %02X" % [h.p_byte() & 0xF3, int(ex.p) & 0xF3])
	var want := {}
	for p in u.w:
		want[int(p[0])] = int(p[1])
	var got := {}
	for o in h.own:
		if o <= sp0 and sp0 - o < 0x200:
			continue
		got[o] = int(h.own[o])
	var bad := []
	for o in want:
		if not got.has(o):
			bad.append("missing %05X" % o)
		elif int(got[o]) != int(want[o]):
			bad.append("wrong %05X=%02X/%02X" % [o, int(got[o]), int(want[o])])
	# port-044: cells the unit's write set cannot hold (the Stepper records CPU stores only): the WRAM bytes of a B -> A
	# DMA the call started (native: objpass.gd _dma_to_wram); their values are compared per pass by test_pass.gd (a1)
	var exempt := dma_cells(u.get("io", []))
	for o in got:
		if not want.has(o):
			if exempt.has(o):
				continue
			bad.append("extra %05X=%02X" % [o, int(got[o])])
	if not bad.is_empty():
		bad.sort()
		diffs.append("writes %s" % str(bad.slice(0, 8)))
	var rio: Array = u.io
	if rio.size() != h.io.size():
		diffs.append("io count %d recorded %d" % [h.io.size(), rio.size()])
	else:
		for i in rio.size():
			var a: Array = rio[i]
			var b: Array = h.io[i]
			if int(a[0]) != int(b[0]) or int(a[1]) != int(b[1]) or (int(a[2]) >= 0 and int(a[2]) != int(b[2])):
				diffs.append("io store %d %06X/%d/%04X recorded %06X/%d/%04X" % [i, int(b[0]), int(b[1]), int(b[2]),
						int(a[0]), int(a[1]), int(a[2])])
				break
	var nev := []
	for e in h.events:
		if str(e[0]) == "frame_wait":
			continue                         # the Stepper steps through the frame wait 80:858C (not a named event)
		nev.append(str(e[0]))
	var rev := []
	for ev in u.events:
		rev.append(str(ev.name))
	if nev != rev:
		diffs.append("events %s recorded %s" % [str(nev.slice(0, 6)), str(rev.slice(0, 6))])
	return diffs


## The WRAM cells the B -> A DMAs in an I/O store log write (pass_check.py dma_wram_cells, the same law).
static func dma_cells(io: Array) -> Dictionary:
	var regs := PackedInt32Array()
	regs.resize(0x80)
	var cells := {}
	var wmadd := 0
	for e in io:
		var bus := int(e[0])
		var w := int(e[1])
		var v := int(e[2])
		if v < 0:
			continue
		var vals := [v & 0xFF] if w == 1 else [v & 0xFF, (v >> 8) & 0xFF]
		for k in vals.size():
			var o: int = (bus & 0xFFFF) + k
			if o >= 0x4300 and o < 0x4380:
				regs[o - 0x4300] = int(vals[k])
			elif o >= 0x2181 and o <= 0x2183:
				var sh := 8 * (o - 0x2181)
				wmadd = ((wmadd & ~(0xFF << sh)) | (int(vals[k]) << sh)) & 0x1FFFF
			elif o == 0x420B:
				for ch in 8:
					if (int(vals[k]) & (1 << ch)) == 0:
						continue
					var r := ch * 16
					if (regs[r] & 0x80) == 0:
						if regs[r + 1] == 0x80:      # A -> B into WMDATA: the bytes at WMADD
							var n2: int = regs[r + 5] | (regs[r + 6] << 8)
							if n2 == 0:
								n2 = 0x10000
							for _j in n2:
								cells[wmadd] = true
								wmadd = (wmadd + 1) & 0x1FFFF
							regs[r + 5] = 0
							regs[r + 6] = 0
						continue
					var a: int = regs[r + 2] | (regs[r + 3] << 8)
					var bank: int = regs[r + 4]
					var n: int = regs[r + 5] | (regs[r + 6] << 8)
					if n == 0:
						n = 0x10000
					var step := 0 if (regs[r] & 0x08) != 0 else (-1 if (regs[r] & 0x10) != 0 else 1)
					for _i in n:
						if bank == 0x7E or bank == 0x7F:
							cells[((bank - 0x7E) << 16) | a] = true
						elif (bank & 0x40) == 0 and a < 0x2000:
							cells[a] = true
						a = (a + step) & 0xFFFF
					regs[r + 5] = 0
					regs[r + 6] = 0
					regs[r + 2] = a & 0xFF
					regs[r + 3] = (a >> 8) & 0xFF
	return cells
