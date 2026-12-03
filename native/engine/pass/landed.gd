## landed.gd — the adapters that run landed routines written over the VM's WRAM dictionary on the pass host
## (mission port-041). The landed code keeps its memory interface (`rd8`/`wr8`/`rd16`/`wr16` on bank-$7E offsets);
## a View maps it onto the host (reads through the host's memory, stores as the host's own stores). The landed
## routines model memory only: 8E:E5AE is a plain call whose exit registers are dead. 8F:8979 runs in its register-faithful block form (hud.gd): its exit
## carry is live in the pass (8C:CA8E keeps C, 90:983E consumes it) and the landed routine (scene_change.gd
## call_8F8979) has no register file nor the HUD-off arm the demo runs.
extends RefCounted

const Brightness = preload("res://engine/screen/brightness.gd")
const VmAdapter = preload("res://engine/pass/vm_adapter.gd")

const DeathScene = preload("res://engine/chain/death_scene.gd")
const ROUTINES := [0x8EE5AE, 0x8CD3E2, 0x8EE124]
## the routines the skeleton calls as plain functions (no return frame)
const PASS_PLAIN := [0x8EE5AE, 0x8CD3E2]


## The VM's memory interface over the pass host (bank-$7E offsets; the pass's DB $8E mirrors the low 8 KiB).
class View:
	extends RefCounted
	var h
	func _init(host) -> void:
		h = host
	func rd8(o: int) -> int:
		return h.rd8(0x7E0000 + (o & 0x1FFFF))
	func rd16(o: int) -> int:
		return rd8(o) | (rd8(o + 1) << 8)
	func wr8(o: int, v: int) -> void:
		h.store(0x7E0000 + (o & 0x1FFFF), v & 0xFF, 1)
	func wr16(o: int, v: int) -> void:
		h.store(0x7E0000 + (o & 0x1FFFF), v & 0xFFFF, 2)


## Returns the routine's outcome by name (8E:E5AE: the values its step decided on; the VM loop: none).
static func run(h, target: int) -> Dictionary:
	match target:
		0x8EE5AE: return run_8EE5AE(h)
		0x8CD3E2: run_vm_loop(h)
		0x8EE124: DeathScene.new(h).run()
		_:
			h.stop("landed adapter: no routine %06X" % target)
	return {}


## 8E:E5AE — the INIDISP shadow stepper (screen/brightness.gd `step`): a plain call (no return frame). Returns the
## values the step decides on, read before its stores: the brightness cap $0B8B, the target latch $0B83 and the
## INIDISP shadow $0106.
static func run_8EE5AE(h) -> Dictionary:
	var v := View.new(h)
	var decided := {"cap": v.rd8(0x0B8B), "latch": v.rd16(0x0B83), "shadow": v.rd16(0x0106)}
	Brightness.step(v)
	return decided


## 8C:D3E2 — the VM loop: the re-entry guard $1438, then the queue $2F28 (slot handles, 0 ends) with the state
## dispatch on the slot's +3 word (the table 8C:D40E read from the gated image): 2 run, 4 the pass-clock wait
## (8C:D41C), 6 the flag wait (8C:D42F), 8 the $2429 wait (8C:D441), $0A the $1080/$10D0 wait (8C:D46B), $0C the
## camera wait (8C:D44A). A wait that ends, and state 2, run the slot's opcodes (8C:D47B / 8C:D481): the landed
## interpreter (engine/vm/vm.gd + handlers.gd) on the pass host through the adapter (vm_adapter.gd). Opcode 22
## composes the landed scene engine through scene_adapter.gd, then the scheduler runs the new zone thread. A plain
## call: the queue index lives in dp $80 and the running slot in dp $7E, as the original keeps them.
static func run_vm_loop(h) -> void:
	if h.rd16(VM_GUARD) != 0:
		return
	h.store(VM_GUARD, 1, 2)
	var index := 0
	while true:
		var slot: int = h.rd16(VM_QUEUE + index)              # 8C:D404
		if slot == 0:
			break
		h.store(VM_QUEUE_INDEX, index, 2)
		h.store(VM_RUNNING_SLOT, slot, 2)
		var state: int = h.rd16(0x7E0003 + slot)
		var handler: int = h.rom16(0x8C0000 | ((VM_STATE_TABLE + state) & 0xFFFF))
		match handler:
			0xD481: _vm_run(h, slot, false)
			0xD41C: _vm_wait_clock(h, slot)
			0xD42F: _vm_wait_flags(h, slot)
			0xD441: _vm_wait_2429(h, slot)
			0xD44A: _vm_wait_camera(h, slot)
			0xD46B: _vm_wait_pair(h, slot)
			_:
				h.stop("8C:D3FD VM slot state handler %04X (the slot's opcode run) not transcribed" % handler)
		if not h.errors.is_empty():
			return
		if int(h.get_meta("far_pc", -1)) >= 0:
			return
		index = (h.rd16(VM_QUEUE_INDEX) + 2) & 0xFFFF           # 8C:D400
	h.store(VM_GUARD, 0, 2)                                     # 8C:D409


const VM_GUARD := 0x7E1438
const VM_QUEUE := 0x7E2F28
const VM_QUEUE_INDEX := 0x7E0080
const VM_RUNNING_SLOT := 0x7E007E
const VM_STATE_TABLE := 0xD40E
const VM_STATE_RUN := 2


## 8C:D47B / 8C:D481 — the slot's opcode run (`set_state`: a wait that ended sets the slot's state back to run).
static func _vm_run(h, slot: int, set_state: bool = true) -> void:
	if set_state:
		h.store(0x7E0000 + ((slot + 3) & 0xFFFF), VM_STATE_RUN, 2)
	var vm = VmAdapter.new()
	vm.bind(h)
	var hm: Dictionary = h.get_meta("vm_hosts", {"list": [], "i": 0})
	vm.hosts = hm.list
	vm.host_i = int(hm.i)
	vm.sounds = hm.get("sounds", [])
	vm.sound_i = int(hm.get("si", 0))
	vm.run_slot_on_host(slot)
	hm.i = vm.host_i
	hm["si"] = vm.sound_i
	if int(h.get_meta("far_pc", -1)) >= 0:
		return
	if not vm.stopped.is_empty():
		h.stop("8C:D47B VM: %s" % str(vm.stopped))
		return
	if not vm.suspended.is_empty():
		h.stop("8C:D47B VM: suspended %s" % vm.suspended)


## The slot's wait words: +5 (and +7) the operands of its wait.
static func _slot_word(h, slot: int, field: int) -> int:
	return h.rd16(0x7E0000 + slot + field)


## 8C:D41C — the pass-clock wait: runs once the 32-bit pass clock $0B19/$0B1B reaches the slot's +5/+7 word pair
## (the high word's difference, borrow taken, is not negative).
static func _vm_wait_clock(h, slot: int) -> void:
	var low: int = h.rd16(0x7E0B19) - _slot_word(h, slot, 5)
	var high: int = (h.rd16(0x7E0B1B) - _slot_word(h, slot, 7) - (1 if low < 0 else 0)) & 0xFFFF
	if (high & 0x8000) == 0:
		_vm_run(h, slot)


## 8C:D42F — the flag wait: the bits of the slot's +5 word found in its +9 word are cleared from +9, then it runs;
## none found, it keeps waiting.
static func _vm_wait_flags(h, slot: int) -> void:
	var flags: int = _slot_word(h, slot, 9)
	var found: int = _slot_word(h, slot, 5) & flags
	if found == 0:
		return
	h.store(0x7E0000 + slot + 9, found ^ flags, 2)
	_vm_run(h, slot)


## 8C:D441 — the $2429 wait: runs once $2429 differs from the slot's +5 word.
static func _vm_wait_2429(h, slot: int) -> void:
	if h.rd16(0x7E2429) != _slot_word(h, slot, 5):
		_vm_run(h, slot)


## 8C:D44A — the camera wait: runs when the camera bytes $BF / $C1 equal the slot's +5 / +6 bytes; otherwise they
## are copied there and it keeps waiting.
static func _vm_wait_camera(h, slot: int) -> void:
	var camera_x: int = h.rd8(0x7E00BF)
	var camera_y: int = h.rd8(0x7E00C1)
	if camera_x == h.rd8(0x7E0005 + slot) and camera_y == h.rd8(0x7E0006 + slot):
		_vm_run(h, slot)
		return
	h.store(0x7E0005 + slot, camera_x, 1)
	h.store(0x7E0006 + slot, camera_y, 1)


## 8C:D46B — the pair wait: runs when the bytes $1080 + n and $10D0 + n are equal (n = the slot's +5 word).
static func _vm_wait_pair(h, slot: int) -> void:
	var n: int = _slot_word(h, slot, 5)
	if h.rd8(0x7E1080 + n) == h.rd8(0x7E10D0 + n):
		_vm_run(h, slot)
