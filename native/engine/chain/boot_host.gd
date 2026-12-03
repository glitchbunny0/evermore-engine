## Power-on host: SRAM surface and the ABI boundary to the existing mode chain.
extends "res://engine/chain/boot_blocks.gd"

var be_on := false
var be_done := false
var be_nmi_i := 0
var be_nmi_run := 0
var be_blocks := 0
var be_seed_used := 0
var sram := PackedByteArray()

func boot_sram_offset(bus: int) -> int:
	var bank := (bus >> 16) & 0x7F
	var offset := bus & 0xFFFF
	if bank >= 0x30 and bank < 0x40 and offset >= 0x6000 and offset < 0x8000:
		if sram.size() != 0x2000:
			sram.resize(0x2000)
			sram.fill(0xFF)
		return offset & 0x1FFF
	return -1

# seam: memory surface inherited by all downstream users; SRAM has the session's no-save power-on value.
func rd8(bus: int) -> int:
	var offset := boot_sram_offset(bus & 0xFFFFFF)
	return sram[offset] if offset >= 0 else super.rd8(bus)

# seam: memory surface, including SRAM persisting across soft resets.
func wr8(bus: int, value: int) -> void:
	var offset := boot_sram_offset(bus & 0xFFFFFF)
	if offset >= 0:
		sram[offset] = value & 0xFF
	else:
		super.wr8(bus,value)

## A sound call of the boot: the driver's initialization (8C:830C) or a sender with its command and argument.
func be_sound(site: int, target: int, command: int = 0, argument: int = 0) -> void:
	if target == 0x8C830C:
		boot_sound_init()
		_count("boot.sound_init_native")
	else:
		_count("boot.sound_native")
		if Sound.sender(self, target, command, argument, false).is_empty():
			stop("sound sender %06X at %06X: native sender failed" % [target,site])

# seam: the unchanged mode-entry event name.
func be_mode(_site: int) -> void:
	be_done = true

## The reset entry's saved mode marker: 0 at power-on; the soft reset reads the word the attract cycle's exit left at
## the top of the reset stack (vmhost/host.gd h_8084C9, SOFT_RESET_MARKER_CELL).
const boot_SOFT_RESET_MARKER_CELL := 0x001FFE
func boot_entry_marker(entry: int) -> int:
	if entry == 0x80802D:
		return 0
	return rd16(boot_SOFT_RESET_MARKER_CELL)

## The mode entry's call from the boot (80:B3D6 JSL 80:8CC1): the return points of the boot's two open calls
## (80:8BB1 JSL 80:B3CA, then the mode call itself; each kept as the return address minus one) stay on the stack page
## where the original's JSLs leave them, from its power-on top down (mode_store_return: three bytes each). The mode
## setup returns into the second (chain_BOOT_SETUP_CALLER, the mode entry's caller).
const chain_BOOT_FRAME_TOPS := [0x1FFF, 0x1FFC]
const chain_BOOT_CALL_RETURNS := [0x808BB4, 0x80B3D9]
const chain_BOOT_SETUP_CALLER := 0x80B3D9

func boot_mode_call() -> void:
	for i in chain_BOOT_CALL_RETURNS.size():
		mode_store_return(int(chain_BOOT_FRAME_TOPS[i]), int(chain_BOOT_CALL_RETURNS[i]))
	be_mode(0x80B3D6)

func boot_run(nmi: Array, seed: Array, entry: int = 0x80802D) -> String:
	if entry != 0x80802D and entry != 0x808034:
		boot_setaside("power-on entry",entry)
		return str(errors.back())
	boot_timing = nmi
	boot_timing_index = 0
	boot_timing_runs = 0
	boot_occurrences = {}
	boot_checkpoints = 0
	boot_draw = seed
	boot_draw_count = 0
	be_done = false
	be_on = true
	me_wait_nmi = true
	me_wait_n = 0
	me_io_on = true
	var marker := boot_entry_marker(entry)
	boot_poweron(marker)
	if errors.is_empty():
		boot_mode_call()
	be_on = false
	me_io_on = false
	me_wait_nmi = false
	be_nmi_i = boot_timing_index
	be_nmi_run = boot_timing_runs
	be_blocks = boot_checkpoints
	be_seed_used = boot_draw_count
	if not errors.is_empty():
		return str(errors[0])
	if not be_done:
		return "power-on path ended without the mode entry's call"
	if be_nmi_i != nmi.size():
		return "timing boot NMIs %d placed %d" % [nmi.size(),be_nmi_i]
	return ""
