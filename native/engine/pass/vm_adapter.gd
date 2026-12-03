## The landed VM interpreter (engine/vm/vm.gd + handlers.gd) on the
## pass host for the slot's opcode run 8C:D47B / 8C:D481. Engine calls (vm.host) consume the VM call's recorded
## depth-1 vm_host events in order (registers; cells into the host's memory at that point).
extends "res://engine/vm/vm.gd"

const Sound = preload("res://engine/objpass/sound.gd")

const NH = preload("res://engine/pass/vm_hosts.gd")
const Small = preload("res://engine/pass/small.gd")
const SceneAdapter = preload("res://engine/pass/scene_adapter.gd")
const Flight = preload("res://engine/flight/flight.gd")

var h
var hosts: Array = []
var host_i := 0
var nh = null                     # the native hosts (vm_hosts.gd), made on first use
var native_calls := 0
var named_calls := 0
var sounds: Array = []            # the call's recorded sound events (depth 1), as [a, p, x, y, name, state]
var sound_i := 0


func bind(host_) -> void:
	h = host_
	mask_set = PackedInt32Array()
	mask_clear = PackedInt32Array()
	for i in 8:
		mask_set.append(h.rom8(0x80A87E + i))
		mask_clear.append(h.rom8(0x80A886 + i))
	resource = {"slot_table": {"base": 0x28FC, "stride": 0x4F, "end": 0x2F28, "queue": 0x2F28}}


func rd8(addr: int) -> int:
	return h.rd8(0x7E0000 + (addr & 0xFFFF))


func wr8(addr: int, v: int) -> void:
	h.store(0x7E0000 + (addr & 0xFFFF), v & 0xFF, 1)


func rom8(a24: int) -> int:
	return h.rom8(a24)


func rb() -> int:
	var a := (ptr_bank << 16) | ptr_lo
	ptr_lo = (ptr_lo + 1) & 0xFFFF
	return h.rom8(a)


## Handlers that run with DB = $80 (their dispatch arm sets it: 8C:DC79, DDF3, DD71, EAD0); every other handler
## runs with DB = $7E (the VM loop's PEA $7E7E).
const DB80_OPS := [0x47, 0x51, 0x55, 0x9A]


## The fetch evaluator 8C:EE44 on the pass host (vm_fetch.gd `land_fetch`): the program pointer lives in dp $82..$84
## while it runs; it returns the evaluated word. The inputs are values the VM loop holds (the opcode's data bank, the
## dispatch word's high byte). The operand stack is scratch on the stack page (FETCH_OPERAND_STACK: where the
## original's S sits inside the pass's VM loop; below every pass entry's stack pointer, so no check compares it).
const FETCH_OPERAND_STACK := 0x1FEC

## port-153 diagnostic (env-gated, off when empty): RUNNER_VM_OPS_OUT names a file that takes one line per VM opcode
## run, "frame slot op@pc" — read by no engine path.
static var _ops_out := OS.get_environment("RUNNER_VM_OPS_OUT")
static var _ops_f = null


static func _ops_line(t: String) -> void:
	if _ops_f == null:
		_ops_f = FileAccess.open(_ops_out, FileAccess.WRITE)
	if _ops_f != null:
		_ops_f.store_line(t)
		_ops_f.flush()


func fetch() -> int:
	_fetch_depth += 1
	h.store(0x000082, ptr_lo, 2)
	h.store(0x000084, ptr_bank, 1)
	var data_bank := 0x80 if DB80_OPS.has(cur_op) else 0x7E
	var got: Dictionary = h.land_fetch(FETCH_OPERAND_STACK, data_bank, vmx_dispatch_word >> 8)
	ptr_lo = h.rd8(0x000082) | (h.rd8(0x000083) << 8)
	ptr_bank = h.rd8(0x000084)
	_fetch_depth -= 1
	if not h.errors.is_empty():
		stop("fetch evaluator: %s" % str(h.errors[h.errors.size() - 1]))
	return int(got.word)


## The slot's opcode loop 8C:D48B..D497 (vm.gd `_run_slot`), with the cells the original handlers store that the
## landed handlers leave out: opcode 86 (8C:E67C) keeps the fetched sound value in dp $9A (STA $9A, 16-bit) before
## its sender call.
func _run_slot(y: int) -> void:
	ptr_lo = rd16(y)
	ptr_bank = rd8(y + 2)
	skip_save = false
	while stopped.is_empty():
		var op := rb()
		h.store(0x7E0082, ptr_lo, 2)              # INC $82 before the handler, including the non-returning arm
		h.store(0x7E0084, ptr_bank, 1)
		cur_op = op
		trace.append([frame, y, (ptr_bank << 16) | ptr_lo, op, pass_index])
		vmx_continue_slot = true
		# 8C:D48B..D494: LDA [$82], INC $82, AND #$00FF, ASL A, TAX, JSR ($ECBE,X): the opcode's table offset
		vmx_dispatch_word = (op << 1) & 0xFFFF
		var ev_n := events.size()
		var census: Dictionary = h.get_meta("vm_ops", {})
		census["%02X" % op] = int(census.get("%02X" % op, 0)) + 1
		h.set_meta("vm_ops", census)
		var tr: Array = h.get_meta("vm_pass_ops", [])
		tr.append("%02X@%06X" % [op, ((ptr_bank << 16) | ptr_lo) - 1])
		h.set_meta("vm_pass_ops", tr)
		if _ops_out != "":
			_ops_line("%d %04X %02X@%06X" % [frame, y, op, ((ptr_bank << 16) | ptr_lo) - 1])
		if op == 0x22:
			SceneAdapter.new().run_on_vm(self)
		elif op == 0xBA:
			var kind: int = rb() << 1
			wr16(0x02, h.rom16(0x8EB55A + kind))
			wr16(0x08, 0)
			wr16(0x46, rb() << 3)
			var cell_y: int = rb() << 3
			wr16(0x48, cell_y)
			Handlers._object_tail(self, cell_y)
		elif op == 0x43:
			wr16(0x4C, fetch())
			var px: int = fetch()
			wr16(0x46, px)
			wr16(0x48, fetch())
			Handlers._position_tail(self)
		elif op == 0x20:
			# 8C:DFD9 (port-104): place the party at the operand cell (pass/scene_adapter.gd place_on_vm)
			var cell_x: int = rb() << 3
			var cell_y: int = rb() << 3
			SceneAdapter.new().place_on_vm(self, cell_x, cell_y)
		elif op == 0xA9:
			_op_a9()
		elif op == 0x2A:
			var obj: int = fetch()
			_call_cd0d(obj)
		elif op == 0x99:
			# port-112: the escape flight (8C:EA70 -> 80:BC00) plays inside this call (engine/flight/flight.gd)
			_op99()
			if not stopped.is_empty():
				return
		elif op == 0x7F:
			if h.hooks != null and h.hooks.has_method("run_story_name"):
				h.hooks.run_story_name(self)
			else:
				stop("8C:E57B name entry needs its in-pass timing host")
			if not h.errors.is_empty():
				stop(str(h.errors[h.errors.size() - 1]))
		elif op == 0x63:
			# port-165: the formula screen (8C:E376) runs inside this call (engine/chain/formula_screen.gd)
			if h.hooks != null and h.hooks.has_method("run_story_formula"):
				h.hooks.run_story_formula(self)
			else:
				stop("8C:E376 formula screen needs its in-pass timing host")
			if not h.errors.is_empty():
				stop(str(h.errors[h.errors.size() - 1]))
		elif op == 0x78:
			_op78()
		elif op == 0x79:
			_op78()
			if stopped.is_empty():
				_op79_wait()
		elif not Handlers.run(self, op):
			stop("opcode %02X is not implemented" % op)
			return
		if stopped.is_empty():
			_engine_arm(op, ev_n)
		if not vmx_continue_slot:
			break
	if not stopped.is_empty():
		return
	if not skip_save:
		wr16(y, ptr_lo)
		wr8(y + 2, ptr_bank)


## The engine calls of the arms the landed handlers keep as named events only, made here as the original makes them
## (the landed handler has run: its fetches and stores are done, its event names the call):
##   86 (8C:E67C)  the fetched sound value into dp $9A (STA $9A), then the sender 8C:84F1 (A = $28, Y = the value):
##                 a named I/O event (the next recorded sound event of the call)
##   58 / 59 (8C:E088 / E075)  dp $9B set (the landed store), then JSL 8C:89B7 with DB = $80 (pass/small.gd)
##   29 (8C:D7B2)  the operand word into dp $26 and the byte into dp $28 (the allocator's inputs)
##   5C (8C:E1CC)  JSL 90:A372 with X = the list, A = the limit (port-040's native host)
##   C0 (8C:DF0E)  A = 3: for the title objects 4E89 and 4F37, STY $4C and JSL 8F:CD0D (LDY $4C, JSL 8F:98AF the
##                 landed objpass/anim.gd transcription, flag word +$10 |= $20, RTL)
func _engine_arm(op: int, ev_n: int) -> void:
	match op:
		0x86:
			for k in range(ev_n, events.size()):
				if str(events[k][2]) == "sound_command":
					var v: int = int(events[k][3][1]) & 0xFF
					wr16(0x9A, v)
					_sound(0x8CE68F, 0x8C84F1, 0x28, v)
		0x26:
			for k in range(ev_n, events.size()):
				if str(events[k][2]) == "pause_call_9094B0":
					_host_on_pass(0x9094B0, {"pause": 0x8F00})
					wr16(0x0106, 0)
				elif str(events[k][2]) == "pause_call_8085D8":
					host(0x8085D8)
		0x30:
			for k in range(ev_n, events.size()):
				if str(events[k][2]) == "sound_command":
					_sound(0x8CDA9C, 0x8C84F1, 0x30, rd16(0x243B))
				elif str(events[k][2]) == "sound_select":
					var song: int = h.rom16(0x8C8700 + int(events[k][3][0]))
					if (song & 0x8000) == 0:
						_sound(0x8CDAB8, 0x8C8662, song, 0)      # 8C:8662 takes its Y from the command
		0x33:
			for k in range(ev_n, events.size()):
				if str(events[k][2]) == "sound_sequence":
					var index: int = int(events[k][3][0])
					_sound(0x8CDAD1, 0x8C84F1, 0x1A, 0x0000)
					_sound(0x8CDAE2, 0x8C84F1, 0x2A, 0x00A0)
					_sound(0x8CDAEC, 0x8C84F1, 0x2C, 0x0000)
					var sequence: int = h.rom16(0x8C87E0 + index)
					if (sequence & 0x8000) == 0:
						_sound(0x8CDAF7, 0x8C85E7, sequence, 0)  # the song load sets its own Y
		0x58, 0x59:
			# 8C:E088 / E075: JSL 8C:89B7, the music fade (pass/small.gd), its senders the call's recorded ones
			var dd: Array = h.draws
			var di: int = h.draw_i
			h.draws = sounds
			h.draw_i = sound_i
			Small.pass_sound_fade(h)
			sound_i = h.draw_i
			h.draws = dd
			h.draw_i = di
		0x29:
			# 8C:D7B2: the operand word and byte go through dp $26 / $28 into the allocator 8C:D2FD
			for k in range(ev_n, events.size()):
				if str(events[k][2]) == "thread_spawn":
					wr16(0x26, int(events[k][3][0]) & 0xFFFF)
					wr16(0x28, int(events[k][3][1]) & 0xFF)
		0x5C:
			var lst: int = 0
			var lim: int = 0
			for k in range(ev_n, events.size()):
				if str(events[k][2]) == "cell_list_limit":
					lst = int(events[k][3][0]) & 0xFFFF
					lim = int(events[k][3][1]) & 0xFFFF
			host(0x90A372, {"list": lst, "limit": lim})
		0x97:
			for k in range(ev_n, events.size()):
				if str(events[k][2]) == "palette_fade":
					_fade_8CE8B2(events[k][3])
					# port-108: the fade's lock is released here (its colours are queued): an NMI the original took
					# right after a completed fade takes them (runner.gd fade_point, the tape's vm_nmi_fades)
					if h != null and h.has_method("interrupt_point"):
						h.interrupt_point("fade", 0)
		0xB3:
			# port-044: 8C:D71A's direct-page cells: dp $02 the operand word, $2E the opcode's address, $26 / $28
			# the call's target (16-bit stores, as the original)
			for k in range(ev_n, events.size()):
				if str(events[k][2]) == "call_args_B3":
					var ca: Array = events[k][3]
					wr16(0x02, int(ca[0]) & 0xFFFF)
					wr16(0x2E, int(ca[1]) & 0xFFFF)
					wr16(0x26, int(ca[2]) & 0xFFFF)
					wr16(0x28, int(ca[3]) & 0xFFFF)
		0x9B:
			# port-044: the object release 8C:E134 whole: JSL 8C:F08F (the fetched object into dp $4C and Y), TYX,
			# DEC +$3E (the landed handler's), JSL 8F:B28F (objpass.gd)
			for k in range(ev_n, events.size()):
				if str(events[k][2]) != "object_release":
					continue
				var ro: int = int(events[k][3][0]) & 0xFFFF
				wr16(0x4C, ro)
				h.release_object(ro)
		0xB5:
			# port-044: the object spawn 8C:EC1C, whole: the eight fetched values (the landed handler's fetches)
			# into dp $46 / $48 / $4A / $08 / $04 / $02 / $4C and X; dp $06 := 90:D9A9,X; JSL 90:DCE3 (objpass.gd)
			for k in range(ev_n, events.size()):
				if str(events[k][2]) != "object_spawn":
					continue
				var g: Array = events[k][3]
				wr16(0x46, int(g[2]) & 0xFFFF)
				wr16(0x48, int(g[3]) & 0xFFFF)
				wr16(0x4A, int(g[4]) & 0xFFFF)
				wr16(0x08, int(g[7]) & 0xFFFF)
				wr16(0x04, int(g[6]) & 0xFFFF)
				wr16(0x02, int(g[5]) & 0xFFFF)
				wr16(0x4C, int(g[1]) & 0xFFFF)
				var x0: int = int(g[0]) & 0xFFFF
				wr16(0x06, h.rom16(0x90D9A9 + x0))
				h.spawn_effect()
		0xC0:
			for obj in [0x4E89, 0x4F37]:
				_call_cd0d(obj)


## Opcode 78 (8C:E4B1), the object condition gate, whole: the landed handler (handlers.gd) models the plain path
## and stops by name on the other; here both. JSL 8C:F08F (fetch, STA $4C, TAY), the operand word (pushed), the
## selector fetch (X); the gate passes when the object is below $4E89 with +$2A zero and either its +$10 bit 3 or a
## zero $23D9: PLA, STZ $23D9, SEC. Otherwise the interrupt path: STZ $23D9, +$2E := $0400, +$10 := (+$10 | $40) &
## $DFFE, +$12 &= $FCFF, the arm JMP ($E501,X) (the table from the gated image): +$12 |= $0200 / $0100, +$10 |=
## $2000 / 1, or +$01 and +$03 := 0; then PLX (the operand): bit 15 clear: A = the word at C4:42D2 + X, else X :=
## (operand & $7FFF) + the object's +$60 and A = the word at 8E:0032 + X; TAX, JSL 90:8124 (the landed objpass/anim.gd
## transcription), SEC.
func _op78() -> void:
	var o: int = fetch()
	wr16(0x4C, o)
	var operand: int = rw()
	var sel: int = fetch()
	var y: int = rd16(0x4C)
	var gate := false
	if y < 0x4E89 and rd16(y + 0x2A) == 0:
		if (rd16(y + 0x10) & 8) != 0 or rd16(0x23D9) == 0:
			gate = true
	wr16(0x23D9, 0)
	if gate:
		emit("object_gate_pass", [o, sel, operand])
		return
	wr16(y + 0x2E, 0x0400)
	wr16(y + 0x10, (rd16(y + 0x10) | 0x0040) & 0xDFFE)
	var a: int = rd16(y + 0x12) & 0xFCFF
	wr16(y + 0x12, a)
	var arm: int = h.rom16(0x8C0000 | ((0xE501 + sel) & 0xFFFF))
	match arm:
		0xE53A:
			pass
		0xE516:
			wr16(y + 0x12, a | 0x0200)
		0xE51E:
			wr16(y + 0x12, a | 0x0100)
		0xE531:
			wr16(y + 0x10, rd16(y + 0x10) | 0x2000)
		0xE50D:
			wr16(y + 3, 0)
			wr16(y + 1, 0)
		0xE526:
			wr16(y + 0x10, rd16(y + 0x10) | 0x0001)
		_:
			stop("opcode 78: arm %04X of 8C:E501 not transcribed" % arm)
			return
	var x: int = operand
	var v: int
	if (x & 0x8000) == 0:
		v = h.rom16(0xC442D2 + x)
	else:
		x = ((x & 0x7FFF) + rd16(y + 0x60)) & 0xFFFF
		v = h.rd16(0x8E0000 | ((0x0032 + x) & 0xFFFF))
	emit("object_interrupt", [o, sel, operand])
	h.anim_set_animation(y, v & 0xFFFF)          # 90:8124 (objpass/anim.gd): the object, the animation set
	if not h.errors.is_empty():
		stop("opcode 78: 90:8124 %s" % str(h.errors[h.errors.size() - 1]))


## Opcode 79 (8C:E557, port-106): opcode 78's gate (JSR 8C:E4B1, _op78), then the object in dp $4C waits for the
## slot: an object with no waiting slot (+$88 zero) takes this one (+$88 := the slot, +$8A := $20) and the slot the
## flag wait (state 6 on bit $20 of its +9 word, cleared: 8C:D42F runs it once the object sets the bit); the slot
## leaves the scheduler either way (CLC).
## 8C:EA70: the scene's six operands (the kind word, the route's two endpoints as map cells, the travel heading
## from the last fetch's high byte), then 80:BC00 with the data bank $80. Every NMI inside the scene comes from
## its own frame points through the runner's flight hooks (the pass host's observer).
func _op99() -> void:
	wr16(0x0E72, fetch())
	for at in [0x0E76, 0x0E77, 0x0E78, 0x0E79]:
		wr8(at, fetch())
	var heading: int = fetch()
	wr16(0x0E7A, ((heading >> 8) | (heading << 8)) & 0xFFFF)
	if not stopped.is_empty():
		return
	var scene = Flight.new(h)
	var observer = h.hooks
	if observer != null and observer.has_method("flight_nmi"):
		scene.frame_nmi = func(why: String) -> void: observer.flight_nmi(h, why)
		scene.setup_nmis = func() -> void: observer.flight_setup_nmis(h)
		scene.wait_frame = func() -> void: observer.flight_nmi(h, "wait")
	if observer != null and observer.has_method("flight_begin"):
		observer.flight_begin(h)
	scene.run_scene()
	if observer != null and observer.has_method("flight_end"):
		observer.flight_end(h)
	if h.errors.is_empty() and (observer == null or not observer.has_method("flight_tail_ready") \
			or not observer.flight_tail_ready(h)):
		h.stop("flight: 8C:EAB5 (op 99's tail) needs the tape's run rows after the flight's own (a tape recorded with --flight-chain); this tape has none")
	if h.errors.is_empty():
		_op99_tail(scene)
	if not h.errors.is_empty():
		stop(str(h.errors[h.errors.size() - 1]))


## port-114: 8C:EAB5..EACF, op 99's tail after the scene (the data bank still $80): the pause settle 80:85D8 (two
## frames, forced blank), the display registers and the status bar frame 8E:E08B, a frame wait 80:858C (with its
## free-list reset 80:8F84), the text windows 8C:AED7, the status bar's values 8F:87D4 and the frame's WRAM fills
## 80:8E99; PLB, SEC: the slot goes on with its next opcode. The frame waits are the pass host's (the run index's
## wait steps: the tape's rows after the flight's own).
func _op99_tail(scene) -> void:
	host(0x8085D8)
	if not h.errors.is_empty() or not stopped.is_empty():
		return
	h.mode_init_display(0x80)                  # 8E:E08B (chain/mode_blocks.gd)
	if not h.errors.is_empty():
		return
	_frame_wait(scene)                         # 80:858C
	if not h.errors.is_empty():
		return
	h.mode_init_text_windows(0x80)             # 8C:AED7 (chain/mode_blocks.gd)
	if not h.errors.is_empty():
		return
	h.hud_first_frame()                        # 8F:87D4 (pass/hud.gd: the status bar's first frame)
	if not h.errors.is_empty():
		return
	h.boot_sprite_cache_fill()                 # 80:8E99 (chain/boot_blocks.gd) up to its jump into 80:8F8B
	if h.errors.is_empty():
		scene.splice_free_lists()              # 80:8F8B (flight.gd)
	h.set_meta("op99_tail_done", true)


## 80:858C on the pass host: the frame counter's change is the pass host's frame wait (its interrupt point), then
## 80:8F84 (flight.gd reset_free_lists, the same routine)
func _frame_wait(scene) -> void:
	h.interrupt_point("wait", int(h.waits))
	h.waits = int(h.waits) + 1
	if h.errors.is_empty():
		scene.reset_free_lists()


func _op79_wait() -> void:
	var obj: int = rd16(0x4C)
	var slot: int = dp7e
	if rd16(obj + 0x88) == 0:
		wr16(obj + 0x88, slot)
		wr16(slot + 3, 6)
		wr16(obj + 0x8A, 0x20)
		wr16(slot + 5, 0x20)
		wr16(slot + 9, 0)
	vmx_continue_slot = false


## 8C:EAEB: property dispatch, table read from the gated image. The arithmetic arms are transcribed in full;
## an entry outside this property family is refused by target.
func _op_a9() -> void:
	var obj: int = fetch()
	wr16(0x4C, obj)
	var prop: int = fetch()
	var slot: int = rd16(0x4C)
	var target: int = h.rom16(0x8CEAF9 + prop)
	var field := 0x10
	var mask := 0
	var clear := false
	match target:
		0xEB31:
			wr16(slot + 0x22, prop)
			return
		0xEB3B, 0xEB53:
			wr16(slot + 0x10, rd16(slot + 0x10) | (0x4000 if target == 0xEB3B else 2))
			wr16(slot + 0x76, 0)
			wr16(slot + 0x12, rd16(slot + 0x12) & 0xFB87)
			return
		0xEB36: mask = 0xBFFF; clear = true
		0xEB6B: mask = 0xFFFD; clear = true
		0xEB70: field = 0x12; mask = 0xEFFF; clear = true
		0xEB75: field = 0x12; mask = 0x1000
		0xEB7A: field = 0x12; mask = 0x4000
		0xEB7F: field = 0x12; mask = 0xBFFF; clear = true
		0xEB84: mask = 0x0400
		0xEB89: mask = 0xFBFF; clear = true
		0xEB8E: mask = 0x0080
		0xEB93: mask = 0xFF7F; clear = true
		0xEBA8: field = 0x12; mask = 0xC000
		0xEBAD: field = 0x12; mask = 0x3FFF; clear = true
		0xEBC2: field = 0x14; mask = 0x0020
		0xEBC7: field = 0x14; mask = 0xFFDF; clear = true
		0xEBCC: field = 0x14; mask = 0x0040
		0xEBD1: field = 0x14; mask = 0xFFBF; clear = true
		0xEBD6: field = 0x14; mask = 0x0800
		0xEBDB: field = 0x14; mask = 0xF7FF; clear = true
		_:
			stop("opcode A9 property %04X target %04X not transcribed" % [prop, target])
			return
	wr16(slot + field, (rd16(slot + field) & mask) if clear else (rd16(slot + field) | mask))

## 8F:CD0D: object animation call (the same native body as the title-pair opcode C0).
func _call_cd0d(obj: int) -> void:
	wr16(0x4C, obj)
	h.anim_release_slot_track(obj)               # 8F:98AF (objpass/anim.gd)
	wr16(obj + 0x10, rd16(obj + 0x10) | 0x20)

## A sound sender call of a handler (port-044): 8C:84F1 / 8C:8662 run natively on the pass host (objpass/sound.gd:
## the WRAM effects, the port stores as I/O outputs), and the song load 8C:85E7 with its IPL upload, with the
## handler's A / Y at the JSL (16-bit, DB = $80).
func _sound(site: int, target: int, a: int, y: int) -> void:
	Sound.sender(h, target, a & 0xFFFF, y & 0xFFFF, false)


## A JSL of a handler into engine code (vm.gd `host`): the named event with its inputs as the landed VM emits it; a
## target port-040 ships natively (engine/vmhost HOSTS) runs on the pass host (vm_hosts.gd) with the handler's
## inputs, its stores stored on the pass host, its live results the handler's; any other target (the presentation
## services the landed VM keeps as named events: map streaming, the DMA work, the force-blank wait) takes the call's
## recorded named event, in order: its results, and its cells as the check's inputs (the event's own segment).
func host(target: int, inputs: Dictionary = {}, cells: Array = []) -> Dictionary:
	if target == 0x9094B0 or ON_PASS_TEXT.has(target):
		return _host_on_pass(target, inputs)     # port-044: on the pass host (objpass.gd f_9094B0, text_hosts.gd)
	emit(str(Handlers.HOST_NAMES.get(target, "host_%06X" % target)), vmx_call_columns(target, inputs, cells))
	var free_run: bool = bool(h.get_meta("free", false))
	if free_run and not NH.supports(target):
		stop("host call %06X: no native host (recording-free run)" % target)
		return {}
	var ev: Dictionary = {}
	if free_run:
		pass                                     # port-046: recording-free: no recorded engine call is matched
	elif host_i >= hosts.size():
		stop("host call %06X: the recording has no engine call left" % target)
		return {}
	else:
		ev = hosts[host_i]
		host_i += 1
		if str(ev.target) != "%06X" % target:
			stop("host call %06X where the recording has %s" % [target, str(ev.target)])
			return {}
	if NH.supports(target):
		if nh == null:
			nh = NH.new()
			nh.rom = h.rom
		nh.P = h
		var d: Array = h.draws.slice(h.draw_i)
		mem = {}
		mem7f = {}
		var rec: Dictionary = nh.run_for_vm(self, target, cur_op, d, inputs)
		h.draw_i += int(nh.draw_i)
		for o in mem:
			h.store(0x7E0000 + int(o), int(mem[o]), 1)
		for o in mem7f:
			h.store(0x7E0000 + int(o), int(mem7f[o]), 1)
		mem = {}
		mem7f = {}
		for e in rec.io:
			h.io.append(e)
		native_calls += 1
		if not rec.errors.is_empty():
			stop("native host %06X: %s" % [target, str(rec.errors.slice(0, 2))])
		elif not rec.unrecorded.is_empty():
			stop("native host %06X read unrecorded cells %s" % [target, str(rec.unrecorded.slice(0, 4))])
		elif int(rec.far_pc) >= 0:
			h.set_meta("far_pc", int(rec.far_pc))
		return vmx_results(target, rec, rec.live)
	named_calls += 1
	# the event's cells are the check's inputs from the point of the call: the handler reads them after it (opcode
	# 47 ORs its flag into the record's flag word 8C:B051 leaves); the check does not count them as the call's own
	# (a cell the call stored before is set aside: its store stays the call's, the event's value is read through)
	var evc: Dictionary = h.get_meta("vm_ev_cells", {})
	var aside: Dictionary = h.get_meta("vm_aside", {})
	for p in ev.w:
		var o := int(p[0])
		h.view[o] = int(p[1])
		if h.own.has(o):
			aside[o] = h.own[o]
			h.own.erase(o)
		evc[o] = int(p[1])
	h.set_meta("vm_ev_cells", evc)
	h.set_meta("vm_aside", aside)
	return vmx_results(target, ev.out, ["a", "x", "y"])


## 8C:D481..D497 for the slot in Y: the VM cells live in the direct page as the original keeps them (dp $7E the
## slot, $80 the queue index, $86 the queue end, $82..$84 the pointer); the landed interpreter holds them in
## variables, so they are read before the run and written back after it (an END with a parent moves $80 back so
## the scheduler runs the parent in the same queue place).
func run_slot_on_host(y: int) -> void:
	dp7e = y
	dp80 = rd16(0x80)
	dp86 = rd16(0x86)
	_run_slot(y)
	if int(h.get_meta("far_pc", -1)) >= 0:
		return
	h.store(0x7E0082, ptr_lo, 2)
	h.store(0x7E0084, ptr_bank, 1)
	if skip_save:
		h.store(0x7E0083, 0, 2)                 # 8C:D6F3 STZ $83: the exit path saves no pointer
	if rd16(0x80) != (dp80 & 0xFFFF):
		h.store(0x7E0080, dp80 & 0xFFFF, 2)
	if rd16(0x86) != (dp86 & 0xFFFF):
		h.store(0x7E0086, dp86 & 0xFFFF, 2)
	if rd16(0x7E) != (dp7e & 0xFFFF):
		h.store(0x7E007E, dp7e & 0xFFFF, 2)


## Opcode 97 (8C:E8B2), the palette fade step, whole on the pass host (port-044; the landed handler fetched the
## seven values and counts $0F3E): dp $1C / $10 := f6 (the first colour, the count), $14 := 1, $02 := f5 * 2 (the
## colour offset), $04 := f4, $12 := f3 (the blend weight), $0E := f2 << 10, $0A := f1 << 5, $06 := f0 (the channel
## steps); per colour (DB = $80) 90:D36F blends [$26] = $7E:6187 + $02 toward [$2A] = $7E:0004... into [$2E] =
## $7E:65F1 + $02, then each channel of [$2E] plus its step, clamped (red 0..$1F, green 0..$3E0, blue negative to
## 0), stored back; the pointers step by 2. Then the CGRAM request 80:85FA ($28/$26 := $7E:65F1 + $02, $2E := $02 / 2,
## X := $1C * 2).
func _fade_8CE8B2(f: Array) -> void:
	wr16(0x1C, int(f[6]) & 0xFFFF)
	wr16(0x10, int(f[6]) & 0xFFFF)
	wr16(0x14, 1)
	wr16(0x02, (int(f[5]) << 1) & 0xFFFF)
	wr16(0x04, int(f[4]) & 0xFFFF)
	wr16(0x12, int(f[3]) & 0xFFFF)
	var f2: int = int(f[2]) & 0xFFFF
	f2 = ((f2 >> 8) | (f2 << 8)) & 0xFFFF
	wr16(0x0E, (f2 << 2) & 0xFFFF)
	wr16(0x0A, (int(f[1]) << 5) & 0xFFFF)
	wr16(0x06, int(f[0]) & 0xFFFF)
	wr16(0x2C, 0x0000)
	wr16(0x2A, 0x0004)
	wr16(0x28, 0x007E)
	wr16(0x26, (0x6187 + rd16(0x02)) & 0xFFFF)
	wr16(0x30, 0x007E)
	wr16(0x2E, (0x65F1 + rd16(0x02)) & 0xFFFF)
	while true:
		var n: int = (rd16(0x10) - 1) & 0xFFFF
		wr16(0x10, n)
		if (n & 0x8000) != 0:
			break
		# 90:D36F (pass/small.gd): one colour ($14 = 1) from [$26] toward [$2A] by the weight $12 into [$2E]
		Small.pass_blend(h, 1, rd16(0x12), _long_at(0x26), _long_at(0x2A), _long_at(0x2E))
		var c: int = h.rd16(_long_at(0x2E))
		wr16(0x08, c)
		var r: int = ((c & 0x001F) + rd16(0x06)) & 0xFFFF
		if (r & 0x8000) != 0:
			r = 0
		elif ((r - 0x0020) & 0x8000) == 0:
			r = 0x001F
		wr16(0x0C, r)
		var g: int = ((c & 0x03E0) + rd16(0x0A)) & 0xFFFF
		if (g & 0x8000) != 0:
			g = 0
		elif ((g - 0x0400) & 0x8000) == 0:
			g = 0x03E0
		wr16(0x0C, g | rd16(0x0C))
		var b: int = ((c & 0x7C00) + rd16(0x0E)) & 0xFFFF
		if (b & 0x8000) != 0:
			b = 0
		elif ((b - 0x8000) & 0x8000) == 0:
			b = 0x7C00
		var v: int = b | rd16(0x0C)
		h.store(_long_at(0x2E), v, 2)
		wr16(0x26, (rd16(0x26) + 2) & 0xFFFF)
		wr16(0x2E, (rd16(0x2E) + 2) & 0xFFFF)
	wr16(0x28, 0x007E)
	wr16(0x26, (0x65F1 + rd16(0x02)) & 0xFFFF)
	wr16(0x2E, rd16(0x02) >> 1)
	# 80:85FA (entity/palette_request.gd): the faded colours to CGRAM from bank $80, $1C colours
	h.upload_cgram(_long_at(0x26), rd16(0x2E), (rd16(0x1C) << 1) & 0xFFFF, 0x80)


## The long pointer the direct page holds at `cell` (word, then bank).
func _long_at(cell: int) -> int:
	return rd16(cell) | (rd8(cell + 2) << 16)


## port-044: the text-box hosts the handlers call with DB = $80 (8C:DD71 / 8C:DDF3 / opcode 47): 8C:A198 the text run,
## 8C:B051 the box open, 8C:B1AC the box close (pass/text_hosts.gd).
const ON_PASS_TEXT := [0x8CA198, 0x8CB051, 0x8CB1AC, 0x8CC9BA, 0x8CC9D4]


## port-044: an engine call a handler makes that runs on the pass host itself (objpass.gd transcription; it composes
## the map pass), in the recorded order of the call's engine calls: 90:94B0 the pause camera (no register input),
## and the text-box hosts (the record in Y, DB = $80; the box close tests the caller's LDY of it).
func _host_on_pass(target: int, inputs: Dictionary) -> Dictionary:
	if bool(h.get_meta("free", false)):
		pass                                     # port-046: recording-free: no recorded engine call is matched
	elif host_i >= hosts.size() or str(hosts[host_i].target) != "%06X" % target:
		stop("host call %06X: not the recording's next engine call" % target)
		return {}
	else:
		host_i += 1
	var record: int = int(inputs.get("record", 0)) & 0xFFFF
	match target:
		0x9094B0:
			h.pause_camera()
		0x8CA198:
			record = h.text_run(record)
		0x8CB051:
			h.text_box_open(record)
		0x8CB1AC:
			h.text_box_close(record, record != 0)  # the box close tests the handler's LDY of the record (8C:DD77)
		0x8CC9BA:
			h.text_wait_message_state(0x0040, "8CC9BF")   # port-108: 8C:C9A5's wait while a message is shown
		0x8CC9D4:
			h.text_wait_message_state(0x0080, "8CC9D9")   # port-108: 8C:C9CC's wait while a message is going
	h.set_meta("vm_native_on_pass", int(h.get_meta("vm_native_on_pass", 0)) + 1)
	if ON_PASS_TEXT.has(target):
		return {"record": record & 0xFFFF}       # the text hosts hand the record back
	return {}
