## wram_vm.gd — the event VM seated on an engine host's memory (mission port-205).
##
## vm.gd keeps the VM in its own sparse image and holds the direct-page cells it runs on in members (dp7e, ptr_lo,
## ptr_bank ...). This is the same VM over an engine host's WRAM instead: every cell read and store goes to the host
## (bank $7E), the program stream is read from the bus at the program pointer, and the direct-page cells are seated
## from the host at the start ($7E the slot, $80 / $86 the queue indices, $82..$84 the program pointer) and put back
## after a handler ran. A handler of handlers.gd then runs on the engine's own memory, which is how a single handler
## entry is entered on its own (one function per handler entry below, each the handler of handlers.gd it names).
extends "res://engine/vm/vm.gd"

const DP_SLOT := 0x7E
const DP_QUEUE_INDEX := 0x80
const DP_PROGRAM := 0x82
const DP_PROGRAM_BANK := 0x84
const DP_QUEUE_END := 0x86
const WRAM_BANK := 0x7E0000

var on = null   # the engine host whose memory this VM runs on


func _init(host = null) -> void:
	on = host
	if on == null:
		return
	dp7e = rd16(DP_SLOT)
	dp80 = rd16(DP_QUEUE_INDEX)
	dp86 = rd16(DP_QUEUE_END)
	ptr_lo = rd16(DP_PROGRAM)
	ptr_bank = rd8(DP_PROGRAM_BANK)


func rd8(addr: int) -> int:
	if on == null:
		return super.rd8(addr)
	return on.rd8(WRAM_BANK | (addr & 0xFFFF))


func wr8(addr: int, v: int) -> void:
	if on == null:
		super.wr8(addr, v)
		return
	on.wr8(WRAM_BANK | (addr & 0xFFFF), v & 0xFF)


func rom8(a24: int) -> int:
	if on == null:
		return super.rom8(a24)
	return on.rom8(a24 & 0xFFFFFF)


## The program stream: the byte at the program pointer from the bus, the pointer's low word stepped (the bank stays).
func rb() -> int:
	if on == null:
		return super.rb()
	var a := (ptr_bank << 16) | ptr_lo
	ptr_lo = (ptr_lo + 1) & 0xFFFF
	return on.rd8(a)


## The members the handler moved go back to their direct-page cells; a VM stop becomes the host's stop.
func _put_back() -> void:
	if rd16(DP_PROGRAM) != ptr_lo:
		wr16(DP_PROGRAM, ptr_lo)
	if rd8(DP_PROGRAM_BANK) != ptr_bank:
		wr8(DP_PROGRAM_BANK, ptr_bank)
	if rd16(DP_SLOT) != dp7e:
		wr16(DP_SLOT, dp7e)
	if not stopped.is_empty():
		on.stop("event VM: %s" % str(stopped.get("reason", "")))


## 8C:D600: the wait whose count is the next program byte (handlers.gd _wait). Returns the handler's carry: set when
## the slot goes on (a zero count), clear when it waits.
func entry_wait_byte() -> bool:
	vmx_continue_slot = true
	Handlers._wait(self, rb())
	_put_back()
	return vmx_continue_slot


## 8C:D81D: the jump by the 16-bit offset that follows in the program (handlers.gd _jump16). Returns the carry, set.
func entry_jump16() -> bool:
	Handlers._jump16(self)
	_put_back()
	return true


## 8C:F08F: an expression from the program (the fetch evaluator) becomes the selected object, dp $4C (handlers.gd
## _fetch_obj). Returns the value (the original leaves it in A and Y).
func entry_fetch_obj() -> int:
	var v: int = Handlers._fetch_obj(self)
	_put_back()
	return v & 0xFFFF


## 8C:E334: the object in X turns toward the object in Y (handlers.gd _face_toward). Returns the direction (A).
func entry_face_toward(first: int, second: int) -> int:
	var direction: int = Handlers._face_toward(self, first & 0xFFFF, second & 0xFFFF)
	_put_back()
	return direction
