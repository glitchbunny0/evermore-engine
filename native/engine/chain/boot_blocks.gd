## Power-on logic. Addresses name persistent game state, not a processor dispatch.
## The private block-form reference is never loaded by the engine.
extends "res://engine/chain/mode_host.gd"

const boot_wram_main := 0x7E0000
const boot_wram_expansion := 0x7F0000
const boot_dictionary_start := 0xA000
const boot_dictionary_end := 0xB000
const boot_save_bank := 0x300000

const boot_cell := {
	"frame": 0x0100, "pressed": 0x0104, "display": 0x0106, "mode": 0x010C,
	"bg1_h": 0x010E, "bg1_v": 0x0110, "bg2_h": 0x0112, "bg2_v": 0x0114,
	"bg3_h": 0x0116, "bg3_v": 0x0118, "bg4_h": 0x011C, "bg4_v": 0x011E,
	"unused_scroll": 0x0120, "window": 0x0122, "hook": 0x0128, "hook_hi": 0x0129,
	"seed": 0x0133, "vram_edit": 0x11F6, "seed_ready": 0x1276,
	"hdma_enable": 0x72, "nmi_enable": 0x0E6D, "boot_busy": 0x0E67, "skip": 0x0E69, "skip_mask": 0x0E6B,
	"fade_time": 0x12, "curve": 0x0A, "glow_time": 0x0E,
	"position1": 0x02, "scroll1": 0x04, "position2": 0x06, "scroll2": 0x08,
	"palette_busy": 0x0F3E, "tiles_busy": 0x0F3C,
	"transfer_src": 0x26, "transfer_bank": 0x28, "transfer_dest": 0x2E, "transfer_extra": 0x30,
	"packed_src": 0x36, "packed_bank": 0x38, "unpacked_dest": 0x3A, "unpacked_bank": 0x3C,
	"packed_size": 0x34, "stream": 0x2A, "stream_bank": 0x2C,
	"output": 0x02, "output_bank": 0x04, "ring": 0x08, "bits": 0x0A,
	"ring_end": 0x0C, "mask": 0x0E, "reference_high": 0x12,
	"save_slot": 0x0B37, "save_valid": 0x0B39, "save_bit": 0x0B33, "save_options": 0x0B3B,
	"sound_busy": 0x0E53, "current_song": 0x0E4D, "apu_source": 0x9C, "apu_bank": 0x9E, "apu_counter": 0x9F,
	"sprite_work": 0xD9, "small_queue": 0xDB, "large_queue": 0xDD, "sprite_pending": 0xD3,
	"sprite_none": 0xD5, "sprite_budget": 0xD7, "small_head": 0xCB, "small_tail": 0xCD,
	"large_head": 0xCF, "large_tail": 0xD1, "oam_empty": 0x143A,
	"small_ids": 0x95AE, "large_ids": 0xAABC, "oam": 0xAC42,
	"small_prev": 0x96AE, "small_next": 0x9730, "small_used": 0x972F, "small_last": 0x97B1,
	"large_prev": 0xAB7C, "large_next": 0xABDE, "large_used": 0xABDD, "large_last": 0xAC3F,
	"save_header": 0x306000, "save_option_source": 0x306001, "zone": 0x0ADB,
	"game_flags": 0x7E22EA
}
const boot_table := {
	"title_mode": 0x938006, "zero": 0x808000, "sprite_invalid": 0x808DB1, "oam_hidden": 0x808DB2,
	"sound_program": 0x819903, "sound_program_bank": 0x819905, "sound_options": 0xC50008,
	"scroll1": 0x80B567, "scroll2": 0x80B587, "bit_masks": 0x8C9DDB,
	"splash_palette": 0xC70000, "splash_chr": 0xC70100, "splash_map": 0xC713A0,
	"splash_chr2": 0xC7163B, "splash_palette2": 0xC71633, "splash_strip": 0xC71B2D
}
const boot_port := {
	"sprite_layout":0x2101, "oam_address":0x2102, "bg_mode":0x2105, "mosaic":0x2106,
	"bg1_map":0x2107, "bg2_map":0x2108, "bg3_map":0x2109, "bg4_map":0x210A,
	"bg12_chr":0x210B, "bg34_chr":0x210C, "bg1_h":0x210D, "bg1_v":0x210E,
	"bg2_h":0x210F, "bg2_v":0x2110, "bg3_h":0x2111, "bg3_v":0x2112,
	"bg4_h":0x2113, "bg4_v":0x2114, "vram_step":0x2115, "vram_address":0x2116,
	"vram_data":0x2118, "affine_mode":0x211A, "affine_a":0x211B, "affine_b":0x211C,
	"affine_c":0x211D, "affine_d":0x211E, "affine_x":0x211F, "affine_y":0x2120,
	"palette_address":0x2121, "palette_data":0x2122, "window1":0x2123, "window2":0x2124,
	"window3":0x2125, "window_left":0x2126, "window_right":0x2127, "window2_left":0x2128,
	"window2_right":0x2129, "window_logic":0x212A, "window_sprite_logic":0x212B,
	"main":0x212C, "sub":0x212D, "main_window":0x212E, "sub_window":0x212F,
	"colour_select":0x2130, "colour_math":0x2131, "fixed_colour":0x2132, "screen":0x2133,
	"display":0x2100, "nmi":0x4200, "joy_output":0x4201, "irq_h":0x4207, "irq_h_hi":0x4208,
	"irq_v":0x4209, "irq_v_hi":0x420A, "dma":0x420B, "hdma":0x420C, "fast_rom":0x420D,
	"wram_address":0x2181, "wram_bank":0x2183,
	"dma0_mode":0x4300, "dma0_port":0x4301, "dma0_source":0x4302, "dma0_bank":0x4304, "dma0_size":0x4305,
	"dma1_mode":0x4310, "dma1_port":0x4311, "dma1_source":0x4312, "dma1_bank":0x4314, "dma1_size":0x4315
}

var boot_timing: Array = []
var boot_timing_index := 0
var boot_timing_runs := 0
var boot_occurrences: Dictionary = {}
var boot_checkpoints := 0
var boot_draw: Array = []
var boot_draw_count := 0

# Existing host event seams, intentionally overridden in boot_host.
func be_sound(site: int, _target: int, _command: int = 0, _argument: int = 0) -> void:
	stop("sound sender at %06X: no host" % site)
func be_mode(site: int) -> void:
	stop("mode entry at %06X: no host" % site)

func boot_store_word(address: int, value: int) -> void:
	wr8(address,value & 0xFF)
	wr8(address+1,(value >> 8) & 0xFF)

func boot_word(name: String, value: int) -> void:
	boot_store_word(int(boot_cell[name]), value & 0xFFFF)

func boot_read(name: String) -> int:
	return rd16(int(boot_cell[name]))

func boot_byte(name: String, value: int) -> void:
	wr8(int(boot_cell[name]), value & 0xFF)

## Named progress events retain the old timing file's attachment keys. They do not choose execution.
func boot_event(at: int) -> void:
	boot_checkpoints += 1
	var occurrence := int(boot_occurrences.get(at, 0)) + 1
	boot_occurrences[at] = occurrence
	while boot_timing_index < boot_timing.size() and int(boot_timing[boot_timing_index][0]) == at and int(boot_timing[boot_timing_index][1]) == occurrence:
		boot_timing_index += 1
		boot_timing_runs += 1
		run_nmis(1, "boot")

# seam: provider row ABI. The row carries the stored value and width, never an incidental working value.
func boot_io(at: int, name: String, value: int, width: int = 1) -> void:
	var address := 0x800000 | int(boot_port[name])
	Rows.pc = at
	if Rows.on:
		Rows.io(self, address, "sta", value, width)
	store(address, value, width)

## 80:857F - the idle NMI hook: the frame hook pointer ($0128, bank byte $012A) set to the bare return 80:858B.
func boot_idle_hook() -> void:
	boot_word("hook_hi", 0x8085)
	boot_word("hook", 0x858B)

func boot_wait_frame() -> void:
	var before := boot_read("frame")
	if before == boot_read("frame"):
		var gw := mode_clock_gate("wait")      # port-091: a rule clock's test switches (0 without one)
		if gw == 2:
			stop("clock: NMI withheld at a boot frame wait: no NMI ends the frame")
			return
		if gw == 0:
			run_nmis(1, "wait")
			me_wait_n += 1
			if before == boot_read("frame"):
				stop("boot frame wait: NMI did not advance the frame")
	if boot_read("sprite_work") != 0:
		stop("boot sprite queue: 808F89 not transcribed")

## 80:8597 - acknowledge pending bits: the bits of `bits` cleared in the pressed word $0104 (a word-wide TRB).
func boot_acknowledge(bits: int) -> void:
	boot_word("pressed", boot_read("pressed") & ~bits)

func boot_blank_and_wait() -> void:
	boot_wait_frame()
	boot_idle_hook()
	boot_word("display", 0x008F)
	boot_wait_frame()
	boot_word("hdma_enable",0)

func boot_hardware_setup() -> void:
	for name in ["sprite_layout","bg_mode","mosaic","bg1_map","bg2_map","bg3_map","bg4_map","bg12_chr","bg34_chr"]:
		boot_io(0x808034, name, 0)
	for layer in range(1, 5):
		for repeat in range(2):
			boot_io(0x808034, "bg%d_h" % layer, 0)
		for repeat in range(2):
			boot_io(0x808034, "bg%d_v" % layer, 0xFF)
	boot_io(0x808034, "vram_step", 0x80)
	boot_io(0x808034, "affine_mode", 0)
	for name in ["affine_a", "affine_b", "affine_c", "affine_d", "affine_x", "affine_y"]:
		boot_io(0x808034, name, 0)
		boot_io(0x808034, name, 1 if name == "affine_a" or name == "affine_d" else 0)
	for name in ["window1","window2","window3","window_left","window_right","window2_left","window2_right","window_logic","window_sprite_logic","main","sub","main_window","sub_window"]:
		boot_io(0x808034, name, 0)
	boot_io(0x808034,"colour_select",0x30)
	boot_io(0x808034,"colour_math",0)
	boot_io(0x808034,"fixed_colour",0xE0)
	boot_io(0x808034,"screen",0)
	boot_io(0x808034,"nmi",0)
	boot_io(0x808034,"joy_output",0xFF)
	for name in ["irq_h","irq_h_hi","irq_v","irq_v_hi","dma","hdma"]:
		boot_io(0x808034,name,0)
	boot_io(0x808034,"fast_rom",1)
	# Fixed-source DMA initializes VRAM, then each WRAM bank. Its source remains the gated ROM.
	boot_io(0x808034,"dma0_size",0,2)
	boot_io(0x808034,"dma0_mode",0x1809,2)
	boot_io(0x808034,"dma0_source",int(boot_table.zero) & 0xFFFF,2)
	boot_io(0x808034,"dma0_bank",int(boot_table.zero) >> 16)
	boot_io(0x808034,"vram_address",0,2)
	boot_io(0x808034,"dma",1)
	for bank in [0x7E,0x7F]:
		boot_io(0x808034,"dma0_size",0,2)
		boot_io(0x808034,"dma0_mode",0x8008,2)
		boot_io(0x808034,"dma0_source",int(boot_table.zero) & 0xFFFF,2)
		boot_io(0x808034,"dma0_bank",int(boot_table.zero) >> 16)
		boot_io(0x808034,"wram_address",0,2)
		boot_io(0x808034,"wram_bank",bank)
		boot_io(0x808034,"dma",1)
	boot_word("display",0x008F)
	for name in ["bg1_v","bg2_v","bg3_v","unused_scroll","bg4_v","bg4_h"]:
		boot_word(name,0x00FF)
	boot_word("vram_edit",0xFFFF)
	boot_idle_hook()

func boot_seed_state() -> void:
	if boot_draw.size() != 2:
		stop("80:81C2 the RNG seed's draw: the tape has none")
		return
	boot_draw_count += 1
	var seed := int(boot_draw[0]) & 0xFFFF
	var offset := int(boot_cell.seed)
	for pair in [[0xDEAD,0x63C7],[0xBABE,0xE294],[0xBEEF,0x5A0D],[0xFACE,0x18BF]]:
		seed = seed ^ int(pair[0]) ^ int(pair[1])
		boot_store_word(offset,seed)
		offset += 2
	boot_word("seed_ready",0xFFFF)

func boot_nmi_enable(value: int, at: int) -> void:
	boot_io(at,"nmi",value)
	boot_byte("nmi_enable",value)

func boot_sprite_cache_reset() -> void:
	boot_sprite_lists_reset()

## 80:8E99 - the sprite lists reset: boot_sprite_cache_fill (up to the jump), then 80:8F8B: the list heads and tails
## cleared, a used list (when its head is not the empty marker) spliced back after the free list's last node, the used
## and last markers set ($81 small, $61 large) and the budget's high byte $96.
func boot_sprite_lists_reset() -> void:
	boot_sprite_cache_fill()
	for name in ["small_head","small_tail","large_head","large_tail"]:
		boot_word(name,0)
	for pool in [["small_used","small_prev","small_next","small_last",0x81],["large_used","large_prev","large_next","large_last",0x61]]:
		var empty := int(pool[4])
		var used := rd8(boot_wram_main+int(boot_cell[pool[0]]))
		if used != empty:
			var tail := rd8(boot_wram_main+int(boot_cell[pool[2]])+empty-1)
			wr8(boot_wram_main+int(boot_cell[pool[1]])+tail,used)
			wr8(boot_wram_main+int(boot_cell[pool[2]])+used,tail)
			var last := rd8(boot_wram_main+int(boot_cell[pool[3]]))
			wr8(boot_wram_main+int(boot_cell[pool[1]])+last,empty-1)
			wr8(boot_wram_main+int(boot_cell[pool[2]])+empty-1,last)
		wr8(boot_wram_main+int(boot_cell[pool[0]]),empty)
		wr8(boot_wram_main+int(boot_cell[pool[3]]),empty)
	wr8(int(boot_cell.sprite_budget)+1,0x96)

## port-114: the fills of 80:8E99 up to its jump into 80:8F8B (the sprite id fills, the hidden OAM, the sprite counters and both
## free lists linked in order); op 99's tail runs it on the pass host, then 80:8F8B (flight.gd reset_free_lists)
func boot_sprite_cache_fill() -> void:
	boot_word("sprite_work",0)
	for transfer in [["small_ids","sprite_invalid",0x100],["large_ids","sprite_invalid",0xC0],["oam","oam_hidden",0x220]]:
		var source := int(boot_table[transfer[1]])
		if transfer[0] != "large_ids":
			boot_io(0x808E99,"dma1_source",source & 0xFFFF,2)
			boot_io(0x808E99,"dma1_bank",source >> 16)
		boot_io(0x808E99,"wram_address",int(boot_cell[transfer[0]]),2)
		boot_io(0x808E99,"wram_bank",0x7E)
		if transfer[0] != "large_ids":
			boot_io(0x808E99,"dma1_port",0x80)
		boot_io(0x808E99,"dma1_size",int(transfer[2]),2)
		boot_io(0x808E99,"dma1_mode",8)
		boot_io(0x808E99,"dma",2)
	boot_word("oam_empty",0)
	boot_io(0x808E99,"oam_address",0,2)
	if Rows.on:
		Rows.oam_clear()
	boot_io(0x808E99,"dma1_port",4)
	boot_io(0x808E99,"dma1_size",0x220,2)
	boot_io(0x808E99,"dma1_mode",8)
	boot_io(0x808E99,"dma",2)
	for name in ["small_queue","large_queue","sprite_work","sprite_pending"]:
		boot_word(name,0)
	boot_word("sprite_none",0xFFFF)
	boot_word("sprite_budget",0x40)
	for pool in [["small_prev","small_next",0x80],["large_prev","large_next",0x60]]:
		var previous := int(pool[2])
		for slot in range(int(pool[2])+1):
			wr8(boot_wram_main+int(boot_cell[pool[1]])+slot,previous)
			wr8(boot_wram_main+int(boot_cell[pool[0]])+previous,slot)
			previous = slot
		wr8(boot_wram_main+int(boot_cell[pool[1]])+previous+1,previous+1)
		wr8(boot_wram_main+int(boot_cell[pool[0]])+previous+1,previous+1)

## The save checksum rotates the whole word, then adds a byte only to its low half.
## Overflow out of that low half is discarded before the next whole-word rotation.
func boot_save_checksum(source: int, length: int) -> int:
	var digest := 0x1600 | ((0xFF+rd8(source)) & 0xFF)
	for index in range(length):
		boot_event(0x8DB238) # checksum byte retired, including the final byte
		if index+1 == length:
			break
		var rotated := (digest << 1) & 0xFFFF
		digest = (rotated & 0xFF00) | (((rotated & 0xFF)+rd8(source+index+1)+(digest >> 15)) & 0xFF)
	return digest

func boot_check_saves() -> void:
	boot_word("save_slot",0x6002)
	boot_word("save_valid",0)
	boot_word("save_bit",1)
	while true:
		var slot := boot_read("save_slot")
		var digest := boot_save_checksum(boot_save_bank+slot+2,0x032F)
		if digest == rd16(boot_save_bank+slot):
			boot_word("save_valid",boot_read("save_valid") | boot_read("save_bit"))
		var next_bit := (boot_read("save_bit") << 1) & 0xFFFF
		if next_bit == 0x10:
			break
		boot_word("save_bit",next_bit)
		boot_word("save_slot",boot_read("save_slot")+0x0331)

## 80:B3E6 - the splash screen's PPU configuration: sprite layout, map and tile bases, BG mode 6 (shadow $010C),
## main and sub screens, the windows cleared and the colour math.
func boot_configure_splash() -> void:
	for pair in [["sprite_layout",3],["bg1_map",0],["bg2_map",0],["bg3_map",8],["bg12_chr",0x44],["bg34_chr",2],["bg_mode",0x79]]:
		boot_io(0x80B3E6,pair[0],int(pair[1]))
	boot_byte("mode",6)
	boot_io(0x80B3E6,"main",5)
	boot_io(0x80B3E6,"sub",2)
	for name in ["main_window","sub_window","window1"]:
		boot_io(0x80B3E6,name,0)
	boot_byte("window",0)
	boot_io(0x80B3E6,"window2",0)
	boot_byte("window",0)
	boot_io(0x80B3E6,"window3",0)
	boot_io(0x80B3E6,"colour_math",0x63)
	boot_io(0x80B3E6,"colour_select",2)

func boot_stage_transfer(source: int, destination: int) -> void:
	boot_word("transfer_src",source & 0xFFFF)
	boot_word("transfer_bank",source >> 16)
	boot_word("transfer_dest",destination)
	boot_word("transfer_extra",0)

func boot_direct_tiles(length: int) -> void:
	if (rd8(int(boot_cell.display)) & 0x80) == 0:
		stop("boot queued VRAM transfer: 808686 not transcribed")
		return
	boot_byte("tiles_busy",rd8(int(boot_cell.tiles_busy))+1)
	boot_io(0x808657,"vram_step",0x80)
	boot_io(0x808657,"dma1_size",length,2)
	boot_io(0x808657,"vram_address",boot_read("transfer_dest"),2)
	boot_io(0x808657,"dma1_source",boot_read("transfer_src"),2)
	boot_io(0x808657,"dma1_bank",rd8(int(boot_cell.transfer_bank)))
	boot_io(0x808657,"dma1_mode",0x1801,2)
	boot_io(0x808657,"dma",2)
	boot_byte("tiles_busy",rd8(int(boot_cell.tiles_busy))-1)

func boot_direct_palette(length: int) -> void:
	if (rd8(int(boot_cell.display)) & 0x80) == 0:
		stop("boot queued palette transfer: 808627 not transcribed")
		return
	boot_byte("palette_busy",rd8(int(boot_cell.palette_busy))+1)
	boot_io(0x808601,"palette_address",rd8(int(boot_cell.transfer_dest)))
	boot_io(0x808601,"dma1_size",length,2)
	boot_io(0x808601,"dma1_source",boot_read("transfer_src"),2)
	boot_io(0x808601,"dma1_bank",rd8(int(boot_cell.transfer_bank)))
	boot_io(0x808601,"dma1_mode",0x2200,2)
	boot_io(0x808601,"dma",2)
	boot_byte("palette_busy",rd8(int(boot_cell.palette_busy))-1)

func boot_load_splash() -> void:
	for asset in [["splash_chr",0x4000,0x1800],["splash_map",0,0x800],["splash_chr2",0x2000,0x1400]]:
		var source := int(boot_table[asset[0]])
		boot_word("packed_src",source & 0xFFFF)
		boot_word("packed_bank",source >> 16)
		boot_word("unpacked_dest",0)
		boot_word("unpacked_bank",0x7F)
		boot_decompress()
		boot_stage_transfer(0x7F0000,int(asset[1]))
		boot_direct_tiles(int(asset[2]))
	boot_io(0x80B4D5,"vram_address",0x800,2)
	for word in range(0x240):
		boot_io(0x80B4E1,"vram_data",0x2000,2)
	boot_stage_transfer(int(boot_table.splash_strip),0x08A0)
	boot_upload_strips(0x10,3)
	for asset in [["splash_palette",0x200],["splash_palette2",8]]:
		boot_stage_transfer(int(boot_table[asset[0]]),0)
		boot_direct_palette(int(asset[1]))

## 80:8860 - VRAM strips by DMA channel 0: `strips` transfers (a zero count wraps to 65536) of twice `words` bytes, the
## doubled count kept to its low byte, from the staged source (dp $26, bank $28) to the staged VRAM word address (dp
## $2E); per strip the source moves on by the byte count and the VRAM address by $20 words.
func boot_upload_strips(words: int, strips: int) -> void:
	var size := (words << 1) & 0xFF
	boot_io(0x808860,"dma0_bank",rd8(int(boot_cell.transfer_bank)))
	boot_io(0x808860,"dma0_mode",1)
	boot_io(0x808860,"vram_step",0x80)
	boot_io(0x808860,"dma0_port",0x18)
	for strip in range(strips if strips != 0 else 0x10000):
		boot_io(0x80887B,"dma0_size",size,2)
		boot_io(0x80887B,"vram_address",boot_read("transfer_dest"),2)
		boot_io(0x80887B,"dma0_source",boot_read("transfer_src"),2)
		boot_io(0x80887B,"dma",1)
		boot_word("transfer_src",boot_read("transfer_src")+size)
		boot_word("transfer_dest",boot_read("transfer_dest")+0x20)

func boot_check_skip() -> void:
	boot_wait_frame()
	if (boot_read("pressed") & boot_read("skip_mask")) != 0:
		boot_word("skip",1)

static func boot_below(left: int, right: int) -> bool:
	# The original compares by the high bit of the wrapped difference, without signed overflow correction.
	return ((left-right) & 0x8000) != 0

func boot_splash(skip_mask: int) -> void:
	boot_nmi_enable(0x81,0x80B5EC if skip_mask == 0 else 0x80B5E7)
	boot_event(0x80B5EC if skip_mask == 0 else 0x80B5E7) # NMI-enabled before the first frame wait
	boot_blank_and_wait()
	boot_check_skip()
	boot_word("display",0x80)
	if skip_mask != 0:
		boot_word("pressed",boot_read("pressed") & ~boot_read("pressed"))
	boot_word("skip",0)
	boot_word("skip_mask",skip_mask)
	boot_configure_splash()
	boot_word("display",0x80)
	boot_check_skip()
	boot_load_splash()
	for pair in [["bg1_h",0x0128],["bg1_v",0xFFBF],["bg2_h",0x0120],["bg2_v",0xFFC7],["bg3_h",0],["bg3_v",0xF]]:
		boot_word(pair[0],int(pair[1]))
	boot_io(0x80B633,"palette_address",2)
	for colour_byte in range(4):
		boot_io(0x80B633,"palette_data",0)
	boot_word("display",0xF)
	boot_word("fade_time",0x18)
	while true:
		boot_check_skip()
		if boot_read("skip") != 0:
			break
		boot_word("fade_time",boot_read("fade_time")-1)
		if boot_read("fade_time") == 0:
			break
	if boot_read("skip") == 0:
		boot_word("display",boot_read("display"))
		for pair in [["position1","bg1_h"],["scroll1","bg1_v"],["position2","bg2_h"],["scroll2","bg2_v"]]:
			boot_word(pair[0],boot_read(pair[1]))
		boot_word("curve",0)
		boot_word("glow_time",0xFFF5)
		while true:
			var curve := boot_read("curve")
			boot_word("position1",boot_read("position1")-1)
			boot_word("bg1_h",boot_read("position1")+rom16(int(boot_table.scroll1)+curve))
			boot_word("scroll1",boot_read("scroll1")+2)
			boot_word("bg1_v",boot_read("scroll1"))
			boot_word("position2",boot_read("position2")-1)
			boot_word("bg2_h",boot_read("position2")+rom16(int(boot_table.scroll2)+curve))
			boot_word("scroll2",boot_read("scroll2")+2)
			boot_word("bg2_v",boot_read("scroll2"))
			boot_word("curve",(curve+4) & 0x3F)
			boot_check_skip()
			if boot_read("skip") != 0:
				if (boot_read("display") & 0xF) != 0:
					boot_setaside("splash fade",0x8EE53B)
				break
			var glow := boot_read("glow_time")
			if boot_below(glow,0x51):
				glow = (glow+1) & 0xFFFF
				boot_word("glow_time",glow)
				if (glow & 0x8000) == 0:
					boot_glow_palette(glow >> 2)
			else:
				boot_word("glow_time",glow+1)
				if boot_below(glow,0xF1):
					boot_glow_palette(((((~(glow-1)) & 0xFFFF)+0xF0) & 0xFFFF) >> 3)
			if not boot_below(boot_read("scroll1"),0x1BD):
				break
	boot_blank_and_wait()
	boot_wait_frame()
	boot_nmi_enable(0,0x80B756)

func boot_glow_palette(value: int) -> void:
	boot_io(0x80B6FB,"display",0x80)
	boot_io(0x80B6FB,"palette_address",2)
	boot_io(0x80B6FB,"palette_data",value & 0xFF)
	boot_io(0x80B6FB,"palette_data",0)
	boot_io(0x80B6FB,"palette_data",(value & 0xFF) >> 1)
	boot_io(0x80B6FB,"palette_data",0)
	boot_io(0x80B6FB,"display",rd8(int(boot_cell.display)))

func boot_setaside(name: String, address: int) -> void:
	stop("set aside: %s %06X" % [name,address])

## Continuation after the title mode call. The chain normally resumes this in the mode file.
## Kept here as the original routine's unrecorded continuation, including its call into an unrun copy.
func boot_title_mode_continuation() -> void:
	boot_word("zone",rom16(int(boot_table.title_mode)))
	boot_setaside_8ee4b3()

## 8C:9C46: format 0 of the decompressor: (size + 1) / 2 words (a zero count wraps to 65536) from source + 3 to the
## output (dp $3A, bank $3C), word by word with a shared index over the long pointers; dp $36 is left at source + 3.
func boot_stored_copy(source: int) -> void:
	var words := ((boot_read("packed_size")+1) & 0xFFFF) >> 1
	boot_word("packed_src",boot_read("packed_src")+3)
	var from := (source & 0xFF0000) | ((source+3) & 0xFFFF)
	var to := boot_read("unpacked_dest") | (rd8(int(boot_cell.unpacked_bank)) << 16)
	var index := 0
	for word in range(words if words != 0 else 0x10000):
		var value := rd16((from+index) & 0xFFFFFF)
		wr8((to+index) & 0xFFFFFF,value & 0xFF)
		wr8((to+index+1) & 0xFFFFFF,value >> 8)
		index = (index+2) & 0xFFFF

## A stream word in the bit order used by the packed splash assets. Reads are lazy: no look-ahead cache.
func boot_packed_word(cursor: int) -> int:
	var base := boot_read("stream") | (boot_read("stream_bank") << 16)
	var word := rd16((base+cursor) & 0xFFFFFF)
	return ((word & 0xFF) << 8) | (word >> 8)

## Publish a decoded byte into the output and the decompressor's sliding dictionary.
func boot_unpacked_byte(value: int, literal: bool, wrapping: bool) -> void:
	wr8(boot_wram_expansion | boot_read("output"),value)
	wr8(boot_wram_expansion | boot_read("ring"),value)
	boot_word("output",boot_read("output")+1)
	boot_word("ring",boot_read("ring")+1)
	var at_end := boot_read("ring") == boot_read("ring_end")
	boot_event(0x8C9CB7 if literal else (0x8C9DB2 if wrapping else 0x8C9D78))
	if at_end:
		boot_word("ring",boot_dictionary_start)
		boot_event(0x8C9CCD if literal else (0x8C9DC7 if wrapping else 0x8C9D8D))

## 8C:9C22 - the asset decompressor: a format byte and a size word ($34), then format 0 (stored: the size rounded up
## to whole words copied from after the header to the output, dp $36 left past the header) or format 3 (bit stream, 4
## KiB ring); the formats between them are stops in the original.
func boot_decompress() -> void:
	var source := boot_read("packed_src") | (boot_read("packed_bank") << 16)
	var format := rd16(source) & 0xFF
	boot_word("packed_size",rd16(source+1))
	if format == 0:
		boot_stored_copy(source)
		return
	if format != 3:
		stop("boot decompressor format %d not transcribed" % format)
		return
	boot_word("stream",boot_read("packed_src"))
	boot_word("stream_bank",boot_read("packed_bank"))
	boot_word("stream",boot_read("stream")+3)
	boot_word("output",boot_read("unpacked_dest"))
	boot_word("output_bank",boot_read("unpacked_bank"))
	boot_word("ring",boot_dictionary_start)
	boot_word("ring_end",boot_dictionary_end)
	boot_word("bits",0)
	var cursor := 0
	while errors.is_empty():
		var bit := boot_read("bits")
		boot_word("mask",rom16(int(boot_table.bit_masks)+bit*2))
		var word := boot_packed_word(cursor)
		var literal := (word & boot_read("mask")) != 0
		boot_event(0x8C9C92) # control-bit decision is complete
		if literal:
			boot_event(0x8C9CA5)
			if bit >= 8:
				bit &= 7
				boot_word("bits",bit)
				cursor = (cursor+1) & 0xFFFF
				boot_event(0x8C9CAC)
			# The next eight bits may straddle a byte. The ring advances by the literal's width.
			word = boot_packed_word(cursor)
			var value := (word >> (7-bit)) & 0xFF
			boot_event(0x8C9CB2)
			boot_event([0x8C9EB7,0x8C9EBE,0x8C9EC6,0x8C9ECF,0x8C9ED9,0x8C9EE3,0x8C9EEC,0x8C9EF4][bit])
			boot_word("bits",boot_read("bits")+1)
			cursor = (cursor+1) & 0xFFFF
			boot_unpacked_byte(value,true,false)
			boot_event(0x8C9CD2)
			continue
		boot_event(0x8C9CD5)
		var token := 0
		if bit == 7:
			boot_event(0x8C9CDC)
			boot_word("reference_high",(boot_packed_word(cursor) << 8) & 0xFF00)
			boot_word("bits",boot_read("bits")+1)
			cursor = (cursor+1) & 0xFFFF
			boot_event(0x8C9D16)
			var next_word := boot_packed_word(cursor)
			boot_event(0x8C9D38)
			for attachment in [0x8C9D3E,0x8C9D42,0x8C9D46,0x8C9D4A,0x8C9D4E,0x8C9D52,0x8C9D56,0x8C9D5A]:
				boot_event(attachment)
			cursor = (cursor+1) & 0xFFFF
			boot_word("bits",boot_read("bits") & 7)
			token = (next_word & 0xFF) | boot_read("reference_high")
			cursor = (cursor+1) & 0xFFFF
		else:
			if bit >= 7:
				boot_event(0x8C9CDC)
				bit &= 7
				boot_word("bits",bit)
				cursor = (cursor+1) & 0xFFFF
				boot_event(0x8C9CDE)
			word = boot_packed_word(cursor)
			boot_event(0x8C9CE4)
			boot_event([0x8C9E0B,0x8C9E12,0x8C9E1A,0x8C9E23,0x8C9E2D,0x8C9E37,0x8C9E40][bit])
			boot_word("reference_high",(word << (bit+1)) & 0xFF00)
			boot_word("bits",boot_read("bits")+1)
			cursor = (cursor+1) & 0xFFFF
			boot_event(0x8C9CE9)
			if boot_read("bits") >= 9:
				boot_word("bits",boot_read("bits") & 7)
				cursor = (cursor+1) & 0xFFFF
				boot_event(0x8C9CF8)
			var low_bit := boot_read("bits")
			word = boot_packed_word(cursor)
			boot_event(0x8C9CFE)
			boot_event([0x8C9D38,0x8C9E65,0x8C9E6C,0x8C9E74,0x8C9E7D,0x8C9E87,0x8C9E91,0x8C9E9A][low_bit])
			boot_word("bits",boot_read("bits") & 7)
			token = ((word >> (8-low_bit)) & 0xFF) | boot_read("reference_high")
			cursor = (cursor+1) & 0xFFFF
		boot_event(0x8C9D03)
		var wrapping := token >= 0xFEE0
		boot_event(0x8C9D5E)
		if (token >> 4) == 0:
			boot_event(0x8C9D65)
			boot_event(0x8C9D99)
			break
		var dictionary := boot_dictionary_start-1+(token >> 4)
		var length := (token & 0xF)+2
		boot_event(0x8C9D9F if wrapping else 0x8C9D65)
		boot_event(0x8C9DA5 if wrapping else 0x8C9D6B)
		for index in range(length):
			boot_unpacked_byte(rd8(boot_wram_expansion | dictionary),false,wrapping)
			dictionary = (dictionary+1) & 0xFFFF
			if wrapping:
				boot_event(0x8C9DCC)
				if dictionary == boot_read("ring_end"):
					dictionary = boot_dictionary_start
					boot_event(0x8C9DD1)
				boot_event(0x8C9DD4)
			else:
				boot_event(0x8C9D92)
		if not wrapping:
			boot_event(0x8C9D96)
		boot_event(0x8C9DD7)

## A send to the sound driver (8C:84F1 at `site`): the command byte and its argument word.
func boot_send(command: int, argument: int, site: int) -> void:
	be_sound(site, 0x8C84F1, command, argument)

## The IPL upload of a song program (8C:835A) whose block list starts at `source` in ROM bank `bank`, then the
## echo wait (8C:84D3). Returns the list position the upload reached (the next command's argument).
func boot_upload_program(source: int, bank: int) -> int:
	var upload := Sound.upload_program(self, bank & 0xFF, source & 0xFFFF)
	Sound.echo_wait(self)
	return int(upload.position)

## The driver's send without the timeout (8C:8527: the same stores as 8C:84F1 under the echo) during the driver's
## initialization, then the echo wait (8C:84D3).
func boot_init_command(command: int, argument: int) -> void:
	Sound.send(self, command & 0xFF, argument & 0xFFFF, false)
	Sound.echo_wait(self)

## The driver program's block lists (8C:8320 / 8C:8329) in ROM bank $81.
const boot_DRIVER_LISTS := [0x8000, 0x80DC]
const boot_DRIVER_BANK := 0x81

func boot_sound_init() -> void:
	boot_io(0x8C830C,"nmi",0)
	boot_io(0x8C830C,"hdma",0)
	boot_word("sound_busy",0)
	boot_word("current_song",0)
	# the driver's two transfers (8C:8417) from bank $81; the upload command's parameter is the second transfer's
	# final list position (the read position 8C:8417 leaves behind, sent as 8C:8527's parameter)
	var final_list_position := 0
	for list in boot_DRIVER_LISTS:
		final_list_position = Sound.transfer_driver(self, boot_DRIVER_BANK, list)
	boot_init_command(0xE,final_list_position)
	var argument := boot_upload_program(rom16(int(boot_table.sound_program)),rom16(int(boot_table.sound_program_bank)) & 0xFF)
	boot_init_command(2,argument)

## 8C:8300 - interrupts off: SEI, then the NMI and joypad enable ($4200) and the HDMA enable ($420C) cleared.
func boot_interrupts_off() -> void:
	iflag(false)
	boot_io(0x8C8300,"nmi",0)
	boot_io(0x8C8300,"hdma",0)

func boot_poweron(reset_marker: int) -> void:
	boot_hardware_setup()
	boot_seed_state()
	if reset_marker == 0:
		boot_interrupts_off()
	else:
		boot_send(0x1A,0,0x808207)
		boot_send(0x1C,0x8000,0x808211)
		boot_send(0x48,0,0x80821B)
	boot_splash(0 if reset_marker == 0 else 0xF0F0)
	if reset_marker == 0:
		be_sound(0x8081F7,0x8C830C)
	boot_nmi_enable(0x81,0x808227)
	boot_word("boot_busy",boot_read("boot_busy")-1)
	boot_sprite_cache_reset()
	boot_word("save_options",rd16(int(boot_cell.save_option_source)) & 7)
	boot_check_saves()
	if boot_read("save_valid") == 0:
		boot_word("game_flags",boot_read("game_flags") | 4)
		store(int(boot_cell.save_header),1,2)
		boot_send(0x16,rd16(int(boot_table.sound_options)+1) & 0xFF,0x808B9A)

## These methods expose named stops for the unrun routine copies, never an execution fallback.
func boot_setaside_800000() -> void:
	boot_setaside("unidentified block copy",0x800000)

func boot_setaside_808020() -> void:
	boot_setaside("reset vector copy",0x808020)

func boot_setaside_808507() -> void:
	boot_setaside("NMI hook installer copy",0x808507)

func boot_setaside_80858c() -> void:
	boot_setaside("frame wait block copy",0x80858C)

func boot_setaside_8c8530() -> void:
	boot_setaside("sound echo helper copy",0x8C8530)

func boot_setaside_8ccc4f() -> void:
	boot_setaside("zone tile loader copy",0x8CCC4F)

func boot_setaside_8cd025() -> void:
	boot_setaside("tile repeat writer copy",0x8CD025)

func boot_setaside_8ee4b3() -> void:
	boot_setaside("mode entry setup copy",0x8EE4B3)

func boot_setaside_8ee53b() -> void:
	boot_setaside("splash fade",0x8EE53B)

func boot_setaside_8fb1da() -> void:
	boot_setaside("object pool initializer copy",0x8FB1DA)

func boot_setaside_908e85() -> void:
	boot_setaside("grid adjustment copy",0x908E85)

func boot_setaside_908e95() -> void:
	boot_setaside("zone loader copy",0x908E95)

func boot_setaside_909350() -> void:
	boot_setaside("zone tile staging copy",0x909350)

func boot_setaside_90a325() -> void:
	boot_setaside("zone queue initializer copy",0x90A325)

func boot_setaside_90cbcd() -> void:
	boot_setaside("zone palette initializer copy",0x90CBCD)

func boot_setaside_90d043() -> void:
	boot_setaside("zone colour initializer copy",0x90D043)

func boot_setaside_90d532() -> void:
	boot_setaside("palette interpolation copy",0x90D532)

func boot_setaside_919795() -> void:
	boot_setaside("scene slot initializer copy",0x919795)


## Textual input seam for unchanged checks/chain_check.py boot_timing().
## This is an inert source index: instruction position -> named timing attachment.
## The apparent signatures inside this string are the recorder parser's delimiters, not methods.
## No dispatcher or runtime loader reads this index.
const boot_recording_attachment_index := """
# 800000 timing attachment
func _b_800000()
# 808020 timing attachment
# 808022 timing attachment
# 808025 timing attachment
# 808026 timing attachment
func _b_808020()
# 80802D timing attachment
# 808030 timing attachment
# 808031 timing attachment
func _b_80802D()
# 808034 timing attachment
# 808037 timing attachment
# 808038 timing attachment
# 808039 timing attachment
# 80803A timing attachment
# 80803C timing attachment
# 80803F timing attachment
# 808042 timing attachment
# 808045 timing attachment
# 808048 timing attachment
# 80804B timing attachment
# 80804E timing attachment
# 808051 timing attachment
# 808054 timing attachment
# 808057 timing attachment
# 808059 timing attachment
# 80805C timing attachment
# 80805F timing attachment
# 808062 timing attachment
# 808065 timing attachment
# 808068 timing attachment
# 80806B timing attachment
# 80806E timing attachment
# 808071 timing attachment
# 808074 timing attachment
# 808077 timing attachment
# 80807A timing attachment
# 80807D timing attachment
# 808080 timing attachment
# 808083 timing attachment
# 808086 timing attachment
# 808089 timing attachment
# 80808B timing attachment
# 80808E timing attachment
# 808091 timing attachment
# 808094 timing attachment
# 808096 timing attachment
# 808099 timing attachment
# 80809C timing attachment
# 80809F timing attachment
# 8080A2 timing attachment
# 8080A5 timing attachment
# 8080A8 timing attachment
# 8080AA timing attachment
# 8080AD timing attachment
# 8080B0 timing attachment
# 8080B3 timing attachment
# 8080B6 timing attachment
# 8080B9 timing attachment
# 8080BC timing attachment
# 8080BF timing attachment
# 8080C2 timing attachment
# 8080C5 timing attachment
# 8080C8 timing attachment
# 8080CB timing attachment
# 8080CE timing attachment
# 8080D1 timing attachment
# 8080D4 timing attachment
# 8080D7 timing attachment
# 8080DA timing attachment
# 8080DD timing attachment
# 8080E0 timing attachment
# 8080E2 timing attachment
# 8080E5 timing attachment
# 8080E8 timing attachment
# 8080EA timing attachment
# 8080ED timing attachment
# 8080F0 timing attachment
# 8080F3 timing attachment
# 8080F5 timing attachment
# 8080F8 timing attachment
# 8080FB timing attachment
# 8080FE timing attachment
# 808101 timing attachment
# 808104 timing attachment
# 808107 timing attachment
# 80810A timing attachment
# 80810C timing attachment
# 80810F timing attachment
# 808111 timing attachment
# 808112 timing attachment
# 808114 timing attachment
# 808117 timing attachment
# 80811A timing attachment
# 80811D timing attachment
# 808120 timing attachment
# 808123 timing attachment
# 808125 timing attachment
# 808128 timing attachment
# 80812B timing attachment
# 80812D timing attachment
# 808130 timing attachment
# 808133 timing attachment
# 808136 timing attachment
# 808139 timing attachment
# 80813C timing attachment
# 80813F timing attachment
# 808141 timing attachment
# 808144 timing attachment
# 808147 timing attachment
# 808149 timing attachment
# 80814C timing attachment
# 80814E timing attachment
# 808151 timing attachment
# 808154 timing attachment
# 808157 timing attachment
# 80815A timing attachment
# 80815D timing attachment
# 808160 timing attachment
# 808162 timing attachment
# 808165 timing attachment
# 808168 timing attachment
# 80816A timing attachment
# 80816D timing attachment
# 80816F timing attachment
# 808172 timing attachment
# 808174 timing attachment
# 808175 timing attachment
# 808178 timing attachment
# 80817B timing attachment
# 80817E timing attachment
# 808181 timing attachment
# 808184 timing attachment
# 808187 timing attachment
# 80818A timing attachment
# 80818D timing attachment
# 808190 timing attachment
# 808193 timing attachment
# 808196 timing attachment
func _b_808034()
# 80819A timing attachment
# 80819D timing attachment
# 80819F timing attachment
# 8081A1 timing attachment
# 8081A4 timing attachment
# 8081A7 timing attachment
# 8081AA timing attachment
func _b_80819A()
# 8081AC timing attachment
# 8081AF timing attachment
# 8081B1 timing attachment
func _b_8081AC()
# 8081B2 timing attachment
# 8081B5 timing attachment
func _b_8081B2()
# 8081BD timing attachment
# 8081C0 timing attachment
# 8081C2 timing attachment
# 8081C5 timing attachment
# 8081C8 timing attachment
# 8081CB timing attachment
# 8081CE timing attachment
# 8081D1 timing attachment
# 8081D4 timing attachment
# 8081D7 timing attachment
# 8081DA timing attachment
# 8081DD timing attachment
# 8081E0 timing attachment
# 8081E3 timing attachment
# 8081E6 timing attachment
# 8081E9 timing attachment
# 8081EC timing attachment
# 8081ED timing attachment
func _b_8081BD()
# 8081EF timing attachment
func _b_8081EF()
# 8081F3 timing attachment
func _b_8081F3()
# 8081F7 timing attachment
func _b_8081F7()
# 8081FB timing attachment
func _b_8081FB()
# 8081FF timing attachment
func _b_8081FF()
# 808227 timing attachment
# 808229 timing attachment
# 80822B timing attachment
# 80822E timing attachment
# 808231 timing attachment
# 808233 timing attachment
# 808236 timing attachment
func _b_808227()
# 808507 timing attachment
# 808508 timing attachment
# 808509 timing attachment
# 80850B timing attachment
# 80850D timing attachment
# 808510 timing attachment
# 808513 timing attachment
# 808515 timing attachment
# 808518 timing attachment
# 80851B timing attachment
# 80851E timing attachment
# 808521 timing attachment
func _b_808507()
# 80857F timing attachment
# 808582 timing attachment
# 808585 timing attachment
# 808588 timing attachment
# 80858B timing attachment
func _b_80857F()
# 80858C timing attachment
# 80858F timing attachment
func _b_80858C()
# 808594 timing attachment
func _b_808594()
# 808597 timing attachment
# 80859A timing attachment
func _b_808597()
# 8085D8 timing attachment
func _b_8085D8()
# 8085DC timing attachment
func _b_8085DC()
# 8085E0 timing attachment
# 8085E3 timing attachment
# 8085E6 timing attachment
func _b_8085E0()
# 8085EA timing attachment
# 8085EC timing attachment
func _b_8085EA()
# 8085FA timing attachment
# 8085FC timing attachment
# 8085FF timing attachment
func _b_8085FA()
# 808601 timing attachment
# 808604 timing attachment
# 808606 timing attachment
# 808609 timing attachment
# 80860C timing attachment
# 80860E timing attachment
# 808611 timing attachment
# 808613 timing attachment
# 808616 timing attachment
# 808619 timing attachment
# 80861C timing attachment
# 80861E timing attachment
# 808621 timing attachment
# 808624 timing attachment
# 808626 timing attachment
func _b_808601()
# 808650 timing attachment
# 808652 timing attachment
# 808655 timing attachment
func _b_808650()
# 808657 timing attachment
# 808658 timing attachment
# 808659 timing attachment
# 80865A timing attachment
# 80865D timing attachment
# 80865F timing attachment
# 808662 timing attachment
# 808665 timing attachment
# 808667 timing attachment
# 80866A timing attachment
# 80866C timing attachment
# 80866F timing attachment
# 808671 timing attachment
# 808674 timing attachment
# 808677 timing attachment
# 80867A timing attachment
# 80867C timing attachment
# 80867F timing attachment
# 808682 timing attachment
# 808683 timing attachment
# 808685 timing attachment
func _b_808657()
# 808860 timing attachment
# 808861 timing attachment
# 808862 timing attachment
# 808863 timing attachment
# 808865 timing attachment
# 808867 timing attachment
# 80886A timing attachment
# 80886C timing attachment
# 80886F timing attachment
# 808871 timing attachment
# 808874 timing attachment
# 808876 timing attachment
# 808879 timing attachment
func _b_808860()
# 80887B timing attachment
# 80887E timing attachment
# 808880 timing attachment
# 808883 timing attachment
# 808885 timing attachment
# 808888 timing attachment
# 80888A timing attachment
# 80888C timing attachment
# 80888F timing attachment
# 808891 timing attachment
# 808892 timing attachment
# 808893 timing attachment
# 808895 timing attachment
# 808897 timing attachment
# 80889A timing attachment
# 80889B timing attachment
# 80889D timing attachment
# 80889F timing attachment
# 8088A0 timing attachment
func _b_80887B()
# 8088A2 timing attachment
func _b_8088A2()
# 808B66 timing attachment
# 808B68 timing attachment
func _b_808B66()
# 808B6C timing attachment
# 808B70 timing attachment
# 808B73 timing attachment
# 808B76 timing attachment
func _b_808B6C()
# 808B7A timing attachment
func _b_808B7A()
# 808B7C timing attachment
# 808B7F timing attachment
# 808B83 timing attachment
# 808B87 timing attachment
# 808B8A timing attachment
# 808B8E timing attachment
# 808B8F timing attachment
# 808B93 timing attachment
# 808B96 timing attachment
# 808B97 timing attachment
# 808B9A timing attachment
func _b_808B7C()
# 808B9E timing attachment
func _b_808B9E()
# 808BB1 timing attachment
func _b_808BB1()
# 808E99 timing attachment
# 808E9B timing attachment
# 808E9D timing attachment
# 808EA0 timing attachment
# 808EA3 timing attachment
# 808EA5 timing attachment
# 808EA8 timing attachment
# 808EAB timing attachment
# 808EAE timing attachment
# 808EB0 timing attachment
# 808EB3 timing attachment
# 808EB5 timing attachment
# 808EB8 timing attachment
# 808EBB timing attachment
# 808EBE timing attachment
# 808EC0 timing attachment
# 808EC3 timing attachment
# 808EC5 timing attachment
# 808EC8 timing attachment
# 808ECB timing attachment
# 808ECE timing attachment
# 808ED0 timing attachment
# 808ED3 timing attachment
# 808ED6 timing attachment
# 808ED9 timing attachment
# 808EDB timing attachment
# 808EDE timing attachment
# 808EE0 timing attachment
# 808EE3 timing attachment
# 808EE6 timing attachment
# 808EE9 timing attachment
# 808EEB timing attachment
# 808EEE timing attachment
# 808EF1 timing attachment
# 808EF4 timing attachment
# 808EF6 timing attachment
# 808EF9 timing attachment
# 808EFB timing attachment
# 808EFE timing attachment
# 808F01 timing attachment
# 808F04 timing attachment
# 808F06 timing attachment
# 808F09 timing attachment
# 808F0B timing attachment
# 808F0E timing attachment
# 808F11 timing attachment
# 808F14 timing attachment
# 808F16 timing attachment
# 808F19 timing attachment
# 808F1C timing attachment
# 808F1F timing attachment
# 808F21 timing attachment
# 808F24 timing attachment
# 808F26 timing attachment
# 808F29 timing attachment
# 808F2A timing attachment
# 808F2D timing attachment
# 808F2E timing attachment
# 808F2F timing attachment
# 808F31 timing attachment
# 808F33 timing attachment
# 808F35 timing attachment
# 808F37 timing attachment
# 808F3A timing attachment
# 808F3C timing attachment
# 808F3E timing attachment
# 808F40 timing attachment
# 808F42 timing attachment
# 808F44 timing attachment
# 808F46 timing attachment
func _b_808E99()
# 808F47 timing attachment
# 808F4A timing attachment
# 808F4B timing attachment
# 808F4E timing attachment
# 808F4F timing attachment
# 808F50 timing attachment
# 808F52 timing attachment
func _b_808F47()
# 808F54 timing attachment
# 808F55 timing attachment
# 808F58 timing attachment
# 808F5B timing attachment
# 808F5C timing attachment
# 808F5E timing attachment
func _b_808F54()
# 808F60 timing attachment
# 808F62 timing attachment
# 808F64 timing attachment
func _b_808F60()
# 808F65 timing attachment
# 808F68 timing attachment
# 808F69 timing attachment
# 808F6C timing attachment
# 808F6D timing attachment
# 808F6E timing attachment
# 808F70 timing attachment
func _b_808F65()
# 808F72 timing attachment
# 808F73 timing attachment
# 808F76 timing attachment
# 808F79 timing attachment
# 808F7A timing attachment
# 808F7C timing attachment
func _b_808F72()
# 808F7E timing attachment
# 808F80 timing attachment
# 808F81 timing attachment
func _b_808F7E()
# 808F84 timing attachment
# 808F86 timing attachment
func _b_808F84()
# 808F88 timing attachment
func _b_808F88()
# 808F8B timing attachment
# 808F8C timing attachment
# 808F8F timing attachment
# 808F90 timing attachment
# 808F91 timing attachment
# 808F93 timing attachment
# 808F95 timing attachment
# 808F97 timing attachment
# 808F99 timing attachment
# 808F9B timing attachment
# 808F9E timing attachment
# 808FA0 timing attachment
func _b_808F8B()
# 808FB8 timing attachment
# 808FBB timing attachment
# 808FBD timing attachment
func _b_808FB8()
# 808FD5 timing attachment
# 808FD7 timing attachment
# 808FDA timing attachment
# 808FDD timing attachment
# 808FDF timing attachment
# 808FE2 timing attachment
# 808FE5 timing attachment
# 808FE7 timing attachment
# 808FE9 timing attachment
# 808FEB timing attachment
# 808FEC timing attachment
func _b_808FD5()
# 80B3CA timing attachment
# 80B3CD timing attachment
# 80B3D0 timing attachment
# 80B3D3 timing attachment
# 80B3D6 timing attachment
func _b_80B3CA()
# 80B3DA timing attachment
# 80B3DE timing attachment
# 80B3E1 timing attachment
func _b_80B3DA()
# 80B3E6 timing attachment
# 80B3E8 timing attachment
# 80B3EA timing attachment
# 80B3ED timing attachment
# 80B3EF timing attachment
# 80B3F2 timing attachment
# 80B3F4 timing attachment
# 80B3F7 timing attachment
# 80B3F9 timing attachment
# 80B3FC timing attachment
# 80B3FE timing attachment
# 80B401 timing attachment
# 80B403 timing attachment
# 80B406 timing attachment
# 80B408 timing attachment
# 80B40B timing attachment
# 80B40D timing attachment
# 80B410 timing attachment
# 80B412 timing attachment
# 80B415 timing attachment
# 80B417 timing attachment
# 80B41A timing attachment
# 80B41D timing attachment
# 80B420 timing attachment
# 80B423 timing attachment
# 80B426 timing attachment
# 80B429 timing attachment
# 80B42C timing attachment
# 80B42F timing attachment
# 80B431 timing attachment
# 80B434 timing attachment
# 80B436 timing attachment
# 80B439 timing attachment
# 80B43B timing attachment
func _b_80B3E6()
# 80B43C timing attachment
# 80B43F timing attachment
# 80B441 timing attachment
# 80B444 timing attachment
# 80B446 timing attachment
# 80B449 timing attachment
# 80B44B timing attachment
# 80B44E timing attachment
# 80B450 timing attachment
func _b_80B43C()
# 80B454 timing attachment
# 80B457 timing attachment
# 80B459 timing attachment
# 80B45C timing attachment
# 80B45E timing attachment
# 80B461 timing attachment
# 80B463 timing attachment
# 80B466 timing attachment
# 80B468 timing attachment
# 80B46B timing attachment
func _b_80B454()
# 80B46F timing attachment
# 80B472 timing attachment
# 80B474 timing attachment
# 80B477 timing attachment
# 80B479 timing attachment
# 80B47C timing attachment
# 80B47E timing attachment
# 80B481 timing attachment
# 80B483 timing attachment
func _b_80B46F()
# 80B487 timing attachment
# 80B48A timing attachment
# 80B48C timing attachment
# 80B48F timing attachment
# 80B491 timing attachment
# 80B494 timing attachment
# 80B496 timing attachment
# 80B499 timing attachment
# 80B49B timing attachment
# 80B49E timing attachment
func _b_80B487()
# 80B4A2 timing attachment
# 80B4A5 timing attachment
# 80B4A7 timing attachment
# 80B4AA timing attachment
# 80B4AC timing attachment
# 80B4AF timing attachment
# 80B4B1 timing attachment
# 80B4B4 timing attachment
# 80B4B6 timing attachment
func _b_80B4A2()
# 80B4BA timing attachment
# 80B4BD timing attachment
# 80B4BF timing attachment
# 80B4C2 timing attachment
# 80B4C4 timing attachment
# 80B4C7 timing attachment
# 80B4C9 timing attachment
# 80B4CC timing attachment
# 80B4CE timing attachment
# 80B4D1 timing attachment
func _b_80B4BA()
# 80B4D5 timing attachment
# 80B4D8 timing attachment
# 80B4DB timing attachment
# 80B4DE timing attachment
func _b_80B4D5()
# 80B4E1 timing attachment
# 80B4E4 timing attachment
# 80B4E5 timing attachment
func _b_80B4E1()
# 80B4E7 timing attachment
# 80B4EA timing attachment
# 80B4EC timing attachment
# 80B4EF timing attachment
# 80B4F1 timing attachment
# 80B4F4 timing attachment
# 80B4F6 timing attachment
# 80B4F9 timing attachment
# 80B4FB timing attachment
# 80B4FE timing attachment
# 80B501 timing attachment
func _b_80B4E7()
# 80B505 timing attachment
# 80B508 timing attachment
# 80B50A timing attachment
# 80B50D timing attachment
# 80B50F timing attachment
# 80B512 timing attachment
# 80B514 timing attachment
# 80B517 timing attachment
# 80B519 timing attachment
# 80B51C timing attachment
func _b_80B505()
# 80B520 timing attachment
# 80B523 timing attachment
# 80B525 timing attachment
# 80B528 timing attachment
# 80B52A timing attachment
# 80B52D timing attachment
# 80B52F timing attachment
# 80B532 timing attachment
# 80B534 timing attachment
# 80B537 timing attachment
func _b_80B520()
# 80B53B timing attachment
func _b_80B53B()
# 80B53C timing attachment
func _b_80B53C()
# 80B540 timing attachment
# 80B543 timing attachment
# 80B546 timing attachment
func _b_80B540()
# 80B548 timing attachment
func _b_80B548()
# 80B549 timing attachment
# 80B54C timing attachment
# 80B54F timing attachment
func _b_80B549()
# 80B559 timing attachment
func _b_80B559()
# 80B55D timing attachment
# 80B560 timing attachment
func _b_80B55D()
# 80B562 timing attachment
# 80B564 timing attachment
func _b_80B562()
# 80B566 timing attachment
func _b_80B566()
# 80B5EC timing attachment
# 80B5EF timing attachment
# 80B5F1 timing attachment
# 80B5F3 timing attachment
# 80B5F6 timing attachment
# 80B5F9 timing attachment
# 80B5FB timing attachment
func _b_80B5EC()
# 80B5FF timing attachment
func _b_80B5FF()
# 80B603 timing attachment
# 80B606 timing attachment
# 80B609 timing attachment
# 80B60A timing attachment
# 80B60B timing attachment
func _b_80B603()
# 80B60D timing attachment
# 80B610 timing attachment
func _b_80B60D()
# 80B614 timing attachment
# 80B617 timing attachment
# 80B61A timing attachment
# 80B61D timing attachment
# 80B61E timing attachment
# 80B621 timing attachment
func _b_80B614()
# 80B625 timing attachment
# 80B628 timing attachment
# 80B62B timing attachment
func _b_80B625()
# 80B62F timing attachment
func _b_80B62F()
# 80B633 timing attachment
# 80B636 timing attachment
# 80B639 timing attachment
# 80B63C timing attachment
# 80B63F timing attachment
# 80B642 timing attachment
# 80B645 timing attachment
# 80B648 timing attachment
# 80B64B timing attachment
# 80B64E timing attachment
# 80B651 timing attachment
# 80B654 timing attachment
# 80B656 timing attachment
# 80B658 timing attachment
# 80B65B timing attachment
# 80B65E timing attachment
# 80B661 timing attachment
# 80B664 timing attachment
# 80B667 timing attachment
# 80B669 timing attachment
# 80B66C timing attachment
# 80B66F timing attachment
# 80B672 timing attachment
# 80B674 timing attachment
func _b_80B633()
# 80B678 timing attachment
# 80B67B timing attachment
func _b_80B678()
# 80B67D timing attachment
func _b_80B67D()
# 80B680 timing attachment
# 80B683 timing attachment
# 80B686 timing attachment
# 80B689 timing attachment
# 80B68B timing attachment
# 80B68E timing attachment
# 80B690 timing attachment
# 80B693 timing attachment
# 80B695 timing attachment
# 80B698 timing attachment
# 80B69A timing attachment
# 80B69C timing attachment
# 80B69F timing attachment
func _b_80B680()
# 80B6A1 timing attachment
# 80B6A3 timing attachment
# 80B6A5 timing attachment
# 80B6A6 timing attachment
# 80B6A9 timing attachment
# 80B6AB timing attachment
# 80B6AC timing attachment
# 80B6B0 timing attachment
# 80B6B3 timing attachment
# 80B6B5 timing attachment
# 80B6B6 timing attachment
# 80B6B9 timing attachment
# 80B6BB timing attachment
# 80B6BE timing attachment
# 80B6C0 timing attachment
# 80B6C1 timing attachment
# 80B6C4 timing attachment
# 80B6C6 timing attachment
# 80B6C7 timing attachment
# 80B6CB timing attachment
# 80B6CE timing attachment
# 80B6D0 timing attachment
# 80B6D1 timing attachment
# 80B6D4 timing attachment
# 80B6D6 timing attachment
# 80B6D9 timing attachment
# 80B6DA timing attachment
# 80B6DB timing attachment
# 80B6DE timing attachment
# 80B6E1 timing attachment
# 80B6E3 timing attachment
func _b_80B6A1()
# 80B6E7 timing attachment
# 80B6EA timing attachment
func _b_80B6E7()
# 80B6EC timing attachment
func _b_80B6EC()
# 80B6EF timing attachment
# 80B6F1 timing attachment
# 80B6F4 timing attachment
func _b_80B6EF()
# 80B6F6 timing attachment
# 80B6F7 timing attachment
# 80B6F9 timing attachment
func _b_80B6F6()
# 80B6FB timing attachment
# 80B6FC timing attachment
# 80B6FD timing attachment
# 80B6FE timing attachment
# 80B700 timing attachment
# 80B702 timing attachment
# 80B705 timing attachment
# 80B707 timing attachment
# 80B70A timing attachment
# 80B70B timing attachment
# 80B70E timing attachment
# 80B711 timing attachment
# 80B712 timing attachment
# 80B715 timing attachment
# 80B718 timing attachment
# 80B71B timing attachment
# 80B71E timing attachment
# 80B720 timing attachment
func _b_80B6FB()
# 80B722 timing attachment
# 80B724 timing attachment
# 80B727 timing attachment
func _b_80B722()
# 80B729 timing attachment
# 80B72A timing attachment
# 80B72D timing attachment
# 80B72E timing attachment
# 80B731 timing attachment
# 80B732 timing attachment
func _b_80B729()
# 80B734 timing attachment
# 80B736 timing attachment
# 80B739 timing attachment
func _b_80B734()
# 80B73B timing attachment
func _b_80B73B()
# 80B73E timing attachment
func _b_80B73E()
# 80B742 timing attachment
# 80B745 timing attachment
# 80B748 timing attachment
func _b_80B742()
# 80B74A timing attachment
func _b_80B74A()
# 80B74E timing attachment
func _b_80B74E()
# 80B752 timing attachment
func _b_80B752()
# 80B756 timing attachment
# 80B758 timing attachment
# 80B75B timing attachment
# 80B75E timing attachment
# 80B760 timing attachment
func _b_80B756()
# 80B761 timing attachment
func _b_80B761()
# 8C8300 timing attachment
# 8C8302 timing attachment
# 8C8303 timing attachment
# 8C8306 timing attachment
# 8C8309 timing attachment
# 8C830B timing attachment
func _b_8C8300()
# 8C8530 timing attachment
func _b_8C8530()
# 8C8532 timing attachment
# 8C8535 timing attachment
func _b_8C8532()
# 8C8537 timing attachment
# 8C8538 timing attachment
func _b_8C8537()
# 8C853A timing attachment
# 8C853C timing attachment
# 8C853E timing attachment
# 8C853F timing attachment
# 8C8540 timing attachment
# 8C8542 timing attachment
# 8C8545 timing attachment
# 8C8546 timing attachment
# 8C8549 timing attachment
# 8C854B timing attachment
# 8C854C timing attachment
# 8C854F timing attachment
# 8C8552 timing attachment
# 8C8553 timing attachment
func _b_8C853A()
# 8C9C22 timing attachment
# 8C9C25 timing attachment
# 8C9C27 timing attachment
# 8C9C28 timing attachment
# 8C9C2B timing attachment
# 8C9C2C timing attachment
# 8C9C2D timing attachment
# 8C9C2F timing attachment
# 8C9C30 timing attachment
# 8C9C31 timing attachment
# 8C9C33 timing attachment
func _b_8C9C22()
# 8C9C5E timing attachment
# 8C9C60 timing attachment
# 8C9C62 timing attachment
# 8C9C64 timing attachment
# 8C9C66 timing attachment
# 8C9C68 timing attachment
# 8C9C6A timing attachment
# 8C9C6C timing attachment
# 8C9C6E timing attachment
# 8C9C70 timing attachment
# 8C9C72 timing attachment
# 8C9C74 timing attachment
# 8C9C75 timing attachment
# 8C9C78 timing attachment
# 8C9C79 timing attachment
# 8C9C7A timing attachment
func _b_8C9C5E()
# 8C9C7D timing attachment
# 8C9C7E timing attachment
func _b_8C9C7D()
# 8C9C7F timing attachment
# 8C9C82 timing attachment
# 8C9C84 timing attachment
# 8C9C87 timing attachment
# 8C9C88 timing attachment
# 8C9C8B timing attachment
# 8C9C8D timing attachment
# 8C9C8F timing attachment
func _b_8C9C7F()
# 8C9C92 timing attachment
# 8C9C94 timing attachment
# 8C9C96 timing attachment
# 8C9C97 timing attachment
# 8C9C98 timing attachment
# 8C9C9C timing attachment
# 8C9C9E timing attachment
# 8C9CA0 timing attachment
# 8C9CA1 timing attachment
# 8C9CA3 timing attachment
func _b_8C9C92()
# 8C9CA5 timing attachment
# 8C9CA7 timing attachment
# 8C9CAA timing attachment
func _b_8C9CA5()
# 8C9CAC timing attachment
# 8C9CAF timing attachment
# 8C9CB1 timing attachment
func _b_8C9CAC()
# 8C9CB2 timing attachment
# 8C9CB3 timing attachment
# 8C9CB4 timing attachment
func _b_8C9CB2()
# 8C9CB7 timing attachment
# 8C9CB9 timing attachment
# 8C9CBA timing attachment
# 8C9CBC timing attachment
# 8C9CBD timing attachment
# 8C9CBF timing attachment
# 8C9CC1 timing attachment
# 8C9CC3 timing attachment
# 8C9CC5 timing attachment
# 8C9CC7 timing attachment
# 8C9CC9 timing attachment
# 8C9CCB timing attachment
func _b_8C9CB7()
# 8C9CCD timing attachment
# 8C9CD0 timing attachment
func _b_8C9CCD()
# 8C9CD2 timing attachment
func _b_8C9CD2()
# 8C9CD5 timing attachment
# 8C9CD7 timing attachment
# 8C9CDA timing attachment
func _b_8C9CD5()
# 8C9CDC timing attachment
func _b_8C9CDC()
# 8C9CDE timing attachment
# 8C9CE1 timing attachment
# 8C9CE3 timing attachment
func _b_8C9CDE()
# 8C9CE4 timing attachment
# 8C9CE5 timing attachment
# 8C9CE6 timing attachment
func _b_8C9CE4()
# 8C9CE9 timing attachment
# 8C9CEC timing attachment
# 8C9CEE timing attachment
# 8C9CF0 timing attachment
# 8C9CF1 timing attachment
# 8C9CF3 timing attachment
# 8C9CF6 timing attachment
func _b_8C9CE9()
# 8C9CF8 timing attachment
# 8C9CFB timing attachment
# 8C9CFD timing attachment
func _b_8C9CF8()
# 8C9CFE timing attachment
# 8C9CFF timing attachment
# 8C9D00 timing attachment
func _b_8C9CFE()
# 8C9D03 timing attachment
# 8C9D04 timing attachment
# 8C9D06 timing attachment
# 8C9D09 timing attachment
# 8C9D0B timing attachment
# 8C9D0C timing attachment
# 8C9D0D timing attachment
# 8C9D0E timing attachment
# 8C9D11 timing attachment
# 8C9D13 timing attachment
func _b_8C9D03()
# 8C9D16 timing attachment
# 8C9D18 timing attachment
# 8C9D19 timing attachment
# 8C9D1A timing attachment
# 8C9D1B timing attachment
# 8C9D1C timing attachment
# 8C9D1D timing attachment
# 8C9D1E timing attachment
# 8C9D1F timing attachment
# 8C9D20 timing attachment
# 8C9D21 timing attachment
# 8C9D24 timing attachment
# 8C9D26 timing attachment
# 8C9D28 timing attachment
# 8C9D29 timing attachment
# 8C9D2B timing attachment
# 8C9D2E timing attachment
func _b_8C9D16()
# 8C9D30 timing attachment
# 8C9D31 timing attachment
# 8C9D34 timing attachment
# 8C9D36 timing attachment
# 8C9D37 timing attachment
func _b_8C9D30()
# 8C9D38 timing attachment
# 8C9D3A timing attachment
# 8C9D3B timing attachment
# 8C9D3C timing attachment
func _b_8C9D38()
# 8C9D3E timing attachment
# 8C9D3F timing attachment
# 8C9D40 timing attachment
func _b_8C9D3E()
# 8C9D42 timing attachment
# 8C9D43 timing attachment
# 8C9D44 timing attachment
func _b_8C9D42()
# 8C9D46 timing attachment
# 8C9D47 timing attachment
# 8C9D48 timing attachment
func _b_8C9D46()
# 8C9D4A timing attachment
# 8C9D4B timing attachment
# 8C9D4C timing attachment
func _b_8C9D4A()
# 8C9D4E timing attachment
# 8C9D4F timing attachment
# 8C9D50 timing attachment
func _b_8C9D4E()
# 8C9D52 timing attachment
# 8C9D53 timing attachment
# 8C9D54 timing attachment
func _b_8C9D52()
# 8C9D56 timing attachment
# 8C9D57 timing attachment
# 8C9D58 timing attachment
func _b_8C9D56()
# 8C9D5A timing attachment
# 8C9D5B timing attachment
# 8C9D5C timing attachment
func _b_8C9D5A()
# 8C9D5E timing attachment
# 8C9D5F timing attachment
# 8C9D60 timing attachment
# 8C9D63 timing attachment
func _b_8C9D5E()
# 8C9D65 timing attachment
# 8C9D66 timing attachment
# 8C9D67 timing attachment
# 8C9D68 timing attachment
# 8C9D69 timing attachment
func _b_8C9D65()
# 8C9D6B timing attachment
# 8C9D6C timing attachment
# 8C9D6F timing attachment
# 8C9D70 timing attachment
# 8C9D71 timing attachment
# 8C9D74 timing attachment
# 8C9D77 timing attachment
func _b_8C9D6B()
# 8C9D78 timing attachment
# 8C9D7A timing attachment
# 8C9D7D timing attachment
# 8C9D7F timing attachment
# 8C9D81 timing attachment
# 8C9D83 timing attachment
# 8C9D85 timing attachment
# 8C9D87 timing attachment
# 8C9D89 timing attachment
# 8C9D8B timing attachment
func _b_8C9D78()
# 8C9D8D timing attachment
# 8C9D90 timing attachment
func _b_8C9D8D()
# 8C9D92 timing attachment
# 8C9D93 timing attachment
# 8C9D94 timing attachment
func _b_8C9D92()
# 8C9D96 timing attachment
func _b_8C9D96()
# 8C9D99 timing attachment
# 8C9D9A timing attachment
# 8C9D9D timing attachment
# 8C9D9E timing attachment
func _b_8C9D99()
# 8C9D9F timing attachment
# 8C9DA0 timing attachment
# 8C9DA1 timing attachment
# 8C9DA2 timing attachment
# 8C9DA3 timing attachment
func _b_8C9D9F()
# 8C9DA5 timing attachment
# 8C9DA6 timing attachment
# 8C9DA9 timing attachment
# 8C9DAA timing attachment
# 8C9DAB timing attachment
# 8C9DAE timing attachment
# 8C9DB1 timing attachment
func _b_8C9DA5()
# 8C9DB2 timing attachment
# 8C9DB4 timing attachment
# 8C9DB7 timing attachment
# 8C9DB9 timing attachment
# 8C9DBB timing attachment
# 8C9DBD timing attachment
# 8C9DBF timing attachment
# 8C9DC1 timing attachment
# 8C9DC3 timing attachment
# 8C9DC5 timing attachment
func _b_8C9DB2()
# 8C9DC7 timing attachment
# 8C9DCA timing attachment
func _b_8C9DC7()
# 8C9DCC timing attachment
# 8C9DCD timing attachment
# 8C9DCF timing attachment
func _b_8C9DCC()
# 8C9DD1 timing attachment
func _b_8C9DD1()
# 8C9DD4 timing attachment
# 8C9DD5 timing attachment
func _b_8C9DD4()
# 8C9DD7 timing attachment
# 8C9DD8 timing attachment
func _b_8C9DD7()
# 8C9E0B timing attachment
# 8C9E0D timing attachment
# 8C9E0E timing attachment
# 8C9E0F timing attachment
func _b_8C9E0B()
# 8C9E12 timing attachment
# 8C9E14 timing attachment
# 8C9E15 timing attachment
# 8C9E16 timing attachment
# 8C9E17 timing attachment
func _b_8C9E12()
# 8C9E1A timing attachment
# 8C9E1C timing attachment
# 8C9E1D timing attachment
# 8C9E1E timing attachment
# 8C9E1F timing attachment
# 8C9E20 timing attachment
func _b_8C9E1A()
# 8C9E23 timing attachment
# 8C9E25 timing attachment
# 8C9E26 timing attachment
# 8C9E27 timing attachment
# 8C9E28 timing attachment
# 8C9E29 timing attachment
# 8C9E2A timing attachment
func _b_8C9E23()
# 8C9E2D timing attachment
# 8C9E2F timing attachment
# 8C9E30 timing attachment
# 8C9E31 timing attachment
# 8C9E32 timing attachment
# 8C9E33 timing attachment
# 8C9E34 timing attachment
func _b_8C9E2D()
# 8C9E37 timing attachment
# 8C9E39 timing attachment
# 8C9E3A timing attachment
# 8C9E3B timing attachment
# 8C9E3C timing attachment
# 8C9E3D timing attachment
func _b_8C9E37()
# 8C9E40 timing attachment
# 8C9E42 timing attachment
# 8C9E43 timing attachment
# 8C9E44 timing attachment
# 8C9E45 timing attachment
func _b_8C9E40()
# 8C9E65 timing attachment
# 8C9E67 timing attachment
# 8C9E68 timing attachment
# 8C9E69 timing attachment
func _b_8C9E65()
# 8C9E6C timing attachment
# 8C9E6E timing attachment
# 8C9E6F timing attachment
# 8C9E70 timing attachment
# 8C9E71 timing attachment
func _b_8C9E6C()
# 8C9E74 timing attachment
# 8C9E76 timing attachment
# 8C9E77 timing attachment
# 8C9E78 timing attachment
# 8C9E79 timing attachment
# 8C9E7A timing attachment
func _b_8C9E74()
# 8C9E7D timing attachment
# 8C9E7F timing attachment
# 8C9E80 timing attachment
# 8C9E81 timing attachment
# 8C9E82 timing attachment
# 8C9E83 timing attachment
# 8C9E84 timing attachment
func _b_8C9E7D()
# 8C9E87 timing attachment
# 8C9E89 timing attachment
# 8C9E8A timing attachment
# 8C9E8B timing attachment
# 8C9E8C timing attachment
# 8C9E8D timing attachment
# 8C9E8E timing attachment
func _b_8C9E87()
# 8C9E91 timing attachment
# 8C9E93 timing attachment
# 8C9E94 timing attachment
# 8C9E95 timing attachment
# 8C9E96 timing attachment
# 8C9E97 timing attachment
func _b_8C9E91()
# 8C9E9A timing attachment
# 8C9E9C timing attachment
# 8C9E9D timing attachment
# 8C9E9E timing attachment
# 8C9E9F timing attachment
func _b_8C9E9A()
# 8C9EB7 timing attachment
# 8C9EB9 timing attachment
# 8C9EBA timing attachment
# 8C9EBB timing attachment
func _b_8C9EB7()
# 8C9EBE timing attachment
# 8C9EC0 timing attachment
# 8C9EC1 timing attachment
# 8C9EC2 timing attachment
# 8C9EC3 timing attachment
func _b_8C9EBE()
# 8C9EC6 timing attachment
# 8C9EC8 timing attachment
# 8C9EC9 timing attachment
# 8C9ECA timing attachment
# 8C9ECB timing attachment
# 8C9ECC timing attachment
func _b_8C9EC6()
# 8C9ECF timing attachment
# 8C9ED1 timing attachment
# 8C9ED2 timing attachment
# 8C9ED3 timing attachment
# 8C9ED4 timing attachment
# 8C9ED5 timing attachment
# 8C9ED6 timing attachment
func _b_8C9ECF()
# 8C9ED9 timing attachment
# 8C9EDB timing attachment
# 8C9EDC timing attachment
# 8C9EDD timing attachment
# 8C9EDE timing attachment
# 8C9EDF timing attachment
# 8C9EE0 timing attachment
func _b_8C9ED9()
# 8C9EE3 timing attachment
# 8C9EE5 timing attachment
# 8C9EE6 timing attachment
# 8C9EE7 timing attachment
# 8C9EE8 timing attachment
# 8C9EE9 timing attachment
func _b_8C9EE3()
# 8C9EEC timing attachment
# 8C9EEE timing attachment
# 8C9EEF timing attachment
# 8C9EF0 timing attachment
# 8C9EF1 timing attachment
func _b_8C9EEC()
# 8C9EF4 timing attachment
# 8C9EF6 timing attachment
func _b_8C9EF4()
# 8CCC4F timing attachment
# 8CCC50 timing attachment
# 8CCC52 timing attachment
# 8CCC55 timing attachment
# 8CCC57 timing attachment
# 8CCC58 timing attachment
# 8CCC5A timing attachment
# 8CCC5B timing attachment
# 8CCC5F timing attachment
# 8CCC61 timing attachment
# 8CCC62 timing attachment
# 8CCC64 timing attachment
# 8CCC68 timing attachment
# 8CCC69 timing attachment
# 8CCC6A timing attachment
# 8CCC6C timing attachment
# 8CCC6E timing attachment
func _b_8CCC4F()
# 8CCC70 timing attachment
func _b_8CCC70()
# 8CCC73 timing attachment
# 8CCC74 timing attachment
# 8CCC75 timing attachment
# 8CCC77 timing attachment
# 8CCC79 timing attachment
# 8CCC7B timing attachment
func _b_8CCC73()
# 8CCC7D timing attachment
# 8CCC7E timing attachment
# 8CCC7F timing attachment
# 8CCC81 timing attachment
func _b_8CCC7D()
# 8CCC83 timing attachment
# 8CCC85 timing attachment
# 8CCC87 timing attachment
# 8CCC89 timing attachment
# 8CCC8C timing attachment
# 8CCC8E timing attachment
# 8CCC90 timing attachment
func _b_8CCC83()
# 8CCC92 timing attachment
# 8CCC94 timing attachment
# 8CCC96 timing attachment
# 8CCC98 timing attachment
# 8CCC99 timing attachment
# 8CCC9B timing attachment
# 8CCC9C timing attachment
# 8CCC9E timing attachment
func _b_8CCC92()
# 8CCCA1 timing attachment
# 8CCCA3 timing attachment
# 8CCCA4 timing attachment
# 8CCCA7 timing attachment
# 8CCCA9 timing attachment
# 8CCCAA timing attachment
# 8CCCAC timing attachment
# 8CCCAE timing attachment
# 8CCCB0 timing attachment
func _b_8CCCA1()
# 8CCCB2 timing attachment
# 8CCCB4 timing attachment
# 8CCCB5 timing attachment
# 8CCCB8 timing attachment
# 8CCCBB timing attachment
# 8CCCBE timing attachment
# 8CCCC1 timing attachment
# 8CCCC3 timing attachment
# 8CCCC6 timing attachment
# 8CCCC9 timing attachment
# 8CCCCC timing attachment
# 8CCCCE timing attachment
func _b_8CCCB2()
# 8CCCD1 timing attachment
# 8CCCD3 timing attachment
# 8CCCD4 timing attachment
# 8CCCD5 timing attachment
# 8CCCD6 timing attachment
func _b_8CCCD1()
# 8CCCD8 timing attachment
# 8CCCDA timing attachment
func _b_8CCCD8()
# 8CCCDC timing attachment
# 8CCCDE timing attachment
# 8CCCE0 timing attachment
# 8CCCE1 timing attachment
# 8CCCE3 timing attachment
func _b_8CCCDC()
# 8CCCE5 timing attachment
# 8CCCE6 timing attachment
# 8CCCE9 timing attachment
# 8CCCEC timing attachment
# 8CCCED timing attachment
# 8CCCEF timing attachment
# 8CCCF1 timing attachment
# 8CCCF3 timing attachment
# 8CCCF4 timing attachment
# 8CCCF7 timing attachment
# 8CCCF9 timing attachment
# 8CCCFC timing attachment
# 8CCCFF timing attachment
# 8CCD02 timing attachment
# 8CCD04 timing attachment
func _b_8CCCE5()
# 8CCD07 timing attachment
# 8CCD09 timing attachment
# 8CCD0B timing attachment
# 8CCD0E timing attachment
# 8CCD10 timing attachment
# 8CCD12 timing attachment
# 8CCD13 timing attachment
# 8CCD15 timing attachment
func _b_8CCD07()
# 8CCD17 timing attachment
# 8CCD19 timing attachment
func _b_8CCD17()
# 8CCD1A timing attachment
# 8CCD1B timing attachment
# 8CCD1E timing attachment
# 8CCD21 timing attachment
# 8CCD22 timing attachment
# 8CCD24 timing attachment
# 8CCD26 timing attachment
# 8CCD29 timing attachment
# 8CCD2A timing attachment
# 8CCD2C timing attachment
# 8CCD2F timing attachment
# 8CCD31 timing attachment
# 8CCD32 timing attachment
# 8CCD33 timing attachment
# 8CCD35 timing attachment
# 8CCD37 timing attachment
# 8CCD39 timing attachment
# 8CCD3C timing attachment
# 8CCD3F timing attachment
# 8CCD42 timing attachment
# 8CCD44 timing attachment
# 8CCD47 timing attachment
# 8CCD49 timing attachment
# 8CCD4A timing attachment
# 8CCD4C timing attachment
func _b_8CCD1A()
# 8CCD4E timing attachment
# 8CCD50 timing attachment
# 8CCD51 timing attachment
func _b_8CCD4E()
# 8CCD52 timing attachment
# 8CCD54 timing attachment
# 8CCD56 timing attachment
# 8CCD58 timing attachment
# 8CCD59 timing attachment
# 8CCD5B timing attachment
# 8CCD5C timing attachment
# 8CCD5E timing attachment
# 8CCD61 timing attachment
# 8CCD64 timing attachment
func _b_8CCD52()
# 8CCD66 timing attachment
# 8CCD67 timing attachment
# 8CCD6A timing attachment
func _b_8CCD66()
# 8CCD6D timing attachment
# 8CCD6F timing attachment
# 8CCD71 timing attachment
# 8CCD74 timing attachment
func _b_8CCD6D()
# 8CCD77 timing attachment
func _b_8CCD77()
# 8CCD7A timing attachment
# 8CCD7B timing attachment
func _b_8CCD7A()
# 8CCD7C timing attachment
# 8CCD7F timing attachment
func _b_8CCD7C()
# 8CCD81 timing attachment
func _b_8CCD81()
# 8CCD83 timing attachment
# 8CCD85 timing attachment
# 8CCD86 timing attachment
# 8CCD88 timing attachment
# 8CCD8A timing attachment
# 8CCD8D timing attachment
# 8CCD8F timing attachment
# 8CCD90 timing attachment
# 8CCD93 timing attachment
# 8CCD95 timing attachment
# 8CCD97 timing attachment
# 8CCD99 timing attachment
func _b_8CCD83()
# 8CCD9B timing attachment
func _b_8CCD9B()
# 8CCD9D timing attachment
# 8CCD9F timing attachment
func _b_8CCD9D()
# 8CCDA1 timing attachment
# 8CCDA3 timing attachment
# 8CCDA5 timing attachment
# 8CCDA8 timing attachment
# 8CCDA9 timing attachment
func _b_8CCDA1()
# 8CCDAB timing attachment
# 8CCDAD timing attachment
func _b_8CCDAB()
# 8CCDAF timing attachment
# 8CCDB1 timing attachment
# 8CCDB4 timing attachment
# 8CCDB5 timing attachment
# 8CCDB6 timing attachment
# 8CCDB8 timing attachment
# 8CCDBC timing attachment
# 8CCDBE timing attachment
# 8CCDC0 timing attachment
func _b_8CCDAF()
# 8CCDC2 timing attachment
# 8CCDC4 timing attachment
# 8CCDC6 timing attachment
# 8CCDC9 timing attachment
func _b_8CCDC2()
# 8CCDCB timing attachment
# 8CCDCE timing attachment
# 8CCDD2 timing attachment
# 8CCDD4 timing attachment
# 8CCDD7 timing attachment
# 8CCDD9 timing attachment
func _b_8CCDCB()
# 8CCDDB timing attachment
# 8CCDDC timing attachment
func _b_8CCDDB()
# 8CCDDD timing attachment
# 8CCDDF timing attachment
func _b_8CCDDD()
# 8CCDE1 timing attachment
# 8CCDE3 timing attachment
# 8CCDE5 timing attachment
# 8CCDE7 timing attachment
func _b_8CCDE1()
# 8CCDE9 timing attachment
func _b_8CCDE9()
# 8CCDEB timing attachment
# 8CCDED timing attachment
# 8CCDEE timing attachment
# 8CCDEF timing attachment
# 8CCDF0 timing attachment
# 8CCDF2 timing attachment
# 8CCDF5 timing attachment
# 8CCDF6 timing attachment
func _b_8CCDEB()
# 8CCDF9 timing attachment
# 8CCDFB timing attachment
# 8CCDFD timing attachment
# 8CCDFE timing attachment
# 8CCE00 timing attachment
# 8CCE03 timing attachment
# 8CCE04 timing attachment
func _b_8CCDF9()
# 8CD025 timing attachment
# 8CD026 timing attachment
# 8CD029 timing attachment
# 8CD02A timing attachment
# 8CD02D timing attachment
# 8CD02E timing attachment
# 8CD02F timing attachment
# 8CD030 timing attachment
# 8CD033 timing attachment
# 8CD034 timing attachment
func _b_8CD025()
# 8DB22F timing attachment
# 8DB232 timing attachment
# 8DB234 timing attachment
# 8DB235 timing attachment
func _b_8DB22F()
# 8DB238 timing attachment
# 8DB239 timing attachment
func _b_8DB238()
# 8DB23B timing attachment
# 8DB23C timing attachment
# 8DB23E timing attachment
# 8DB23F timing attachment
# 8DB241 timing attachment
# 8DB244 timing attachment
func _b_8DB23B()
# 8DB246 timing attachment
# 8DB248 timing attachment
func _b_8DB246()
# 8DC663 timing attachment
# 8DC666 timing attachment
# 8DC669 timing attachment
# 8DC66C timing attachment
# 8DC66F timing attachment
func _b_8DC663()
# 8DC672 timing attachment
# 8DC675 timing attachment
# 8DC676 timing attachment
# 8DC677 timing attachment
# 8DC67A timing attachment
# 8DC67B timing attachment
# 8DC67E timing attachment
# 8DC67F timing attachment
# 8DC680 timing attachment
func _b_8DC672()
# 8DC684 timing attachment
# 8DC685 timing attachment
# 8DC688 timing attachment
# 8DC68C timing attachment
func _b_8DC684()
# 8DC68E timing attachment
# 8DC691 timing attachment
func _b_8DC68E()
# 8DC694 timing attachment
# 8DC697 timing attachment
# 8DC698 timing attachment
# 8DC69B timing attachment
func _b_8DC694()
# 8DC69D timing attachment
# 8DC6A0 timing attachment
# 8DC6A3 timing attachment
# 8DC6A4 timing attachment
# 8DC6A7 timing attachment
# 8DC6AA timing attachment
func _b_8DC69D()
# 8DC6AD timing attachment
# 8DC6B0 timing attachment
func _b_8DC6AD()
# 8EE4B3 timing attachment
# 8EE4B4 timing attachment
# 8EE4B7 timing attachment
# 8EE4BA timing attachment
func _b_8EE4B3()
# 8EE4BE timing attachment
# 8EE4C1 timing attachment
# 8EE4C4 timing attachment
func _b_8EE4BE()
# 8EE4C8 timing attachment
func _b_8EE4C8()
# 8EE53B timing attachment
# 8EE53E timing attachment
# 8EE541 timing attachment
func _b_8EE53B()
# 8EE544 timing attachment
func _b_8EE544()
# 8EE548 timing attachment
# 8EE54B timing attachment
# 8EE54E timing attachment
# 8EE551 timing attachment
# 8EE554 timing attachment
func _b_8EE548()
# 8EE556 timing attachment
# 8EE559 timing attachment
func _b_8EE556()
# 8EE55B timing attachment
# 8EE55E timing attachment
func _b_8EE55B()
# 8EE562 timing attachment
func _b_8EE562()
# 8FB1DA timing attachment
# 8FB1DB timing attachment
# 8FB1DE timing attachment
# 8FB1DF timing attachment
# 8FB1E0 timing attachment
# 8FB1E3 timing attachment
# 8FB1E6 timing attachment
# 8FB1E9 timing attachment
# 8FB1EC timing attachment
# 8FB1EF timing attachment
# 8FB1F2 timing attachment
# 8FB1F5 timing attachment
# 8FB1F8 timing attachment
# 8FB1FB timing attachment
# 8FB1FE timing attachment
# 8FB201 timing attachment
# 8FB204 timing attachment
# 8FB207 timing attachment
# 8FB20A timing attachment
# 8FB20D timing attachment
func _b_8FB1DA()
# 8FB20E timing attachment
# 8FB20F timing attachment
# 8FB212 timing attachment
# 8FB215 timing attachment
# 8FB218 timing attachment
# 8FB219 timing attachment
func _b_8FB20E()
# 8FB21B timing attachment
# 8FB21E timing attachment
# 8FB221 timing attachment
# 8FB224 timing attachment
func _b_8FB21B()
# 8FB225 timing attachment
# 8FB226 timing attachment
# 8FB229 timing attachment
# 8FB22C timing attachment
# 8FB22F timing attachment
# 8FB230 timing attachment
func _b_8FB225()
# 8FB232 timing attachment
# 8FB233 timing attachment
# 8FB236 timing attachment
# 8FB239 timing attachment
# 8FB23C timing attachment
# 8FB23D timing attachment
func _b_8FB232()
# 908E85 timing attachment
# 908E86 timing attachment
# 908E87 timing attachment
# 908E88 timing attachment
func _b_908E85()
# 908E8A timing attachment
# 908E8B timing attachment
# 908E8D timing attachment
# 908E8F timing attachment
# 908E90 timing attachment
func _b_908E8A()
# 908E91 timing attachment
# 908E92 timing attachment
func _b_908E91()
# 908E94 timing attachment
func _b_908E94()
# 908E95 timing attachment
# 908E96 timing attachment
# 908E97 timing attachment
# 908E98 timing attachment
func _b_908E95()
# 908E9C timing attachment
func _b_908E9C()
# 908EA0 timing attachment
func _b_908EA0()
# 908EA4 timing attachment
# 908EA7 timing attachment
# 908EAA timing attachment
# 908EAC timing attachment
# 908EAE timing attachment
# 908EB0 timing attachment
# 908EB2 timing attachment
# 908EB5 timing attachment
# 908EB8 timing attachment
# 908EBB timing attachment
# 908EBE timing attachment
# 908EC1 timing attachment
# 908EC4 timing attachment
# 908EC7 timing attachment
# 908ECB timing attachment
# 908ECE timing attachment
# 908ED2 timing attachment
# 908ED5 timing attachment
# 908ED9 timing attachment
# 908EDC timing attachment
# 908EE0 timing attachment
# 908EE3 timing attachment
# 908EE7 timing attachment
# 908EEA timing attachment
# 908EEE timing attachment
# 908EF1 timing attachment
# 908EF5 timing attachment
# 908EF6 timing attachment
# 908EFA timing attachment
# 908EFE timing attachment
# 908F02 timing attachment
# 908F06 timing attachment
# 908F0A timing attachment
# 908F0E timing attachment
# 908F12 timing attachment
# 908F15 timing attachment
# 908F19 timing attachment
# 908F1C timing attachment
# 908F20 timing attachment
# 908F24 timing attachment
# 908F28 timing attachment
# 908F2C timing attachment
# 908F2F timing attachment
# 908F32 timing attachment
# 908F35 timing attachment
# 908F38 timing attachment
# 908F3B timing attachment
# 908F3E timing attachment
# 908F41 timing attachment
# 908F45 timing attachment
# 908F49 timing attachment
func _b_908EA4()
# 908F4B timing attachment
# 908F4F timing attachment
# 908F52 timing attachment
func _b_908F4B()
# 908F56 timing attachment
# 908F5A timing attachment
func _b_908F56()
# 908F5C timing attachment
# 908F60 timing attachment
func _b_908F5C()
# 908F64 timing attachment
func _b_908F64()
# 908F68 timing attachment
# 908F6B timing attachment
# 908F6C timing attachment
# 908F6D timing attachment
# 908F6E timing attachment
# 908F72 timing attachment
# 908F74 timing attachment
# 908F78 timing attachment
# 908F7A timing attachment
# 908F7C timing attachment
# 908F7E timing attachment
# 908F80 timing attachment
# 908F82 timing attachment
# 908F85 timing attachment
# 908F87 timing attachment
# 908F88 timing attachment
# 908F8B timing attachment
# 908F8E timing attachment
# 908F90 timing attachment
# 908F91 timing attachment
# 908F94 timing attachment
# 908F97 timing attachment
# 908F99 timing attachment
# 908F9A timing attachment
# 908F9D timing attachment
# 908FA0 timing attachment
# 908FA1 timing attachment
# 908FA4 timing attachment
# 908FA5 timing attachment
# 908FA6 timing attachment
# 908FA7 timing attachment
# 908FAB timing attachment
# 908FAE timing attachment
# 908FAF timing attachment
# 908FB2 timing attachment
# 908FB5 timing attachment
# 908FB6 timing attachment
# 908FBA timing attachment
# 908FBC timing attachment
# 908FBD timing attachment
# 908FC0 timing attachment
# 908FC3 timing attachment
# 908FC4 timing attachment
# 908FC5 timing attachment
# 908FC6 timing attachment
# 908FC7 timing attachment
# 908FCB timing attachment
# 908FCE timing attachment
# 908FCF timing attachment
# 908FD2 timing attachment
# 908FD5 timing attachment
# 908FD6 timing attachment
# 908FDA timing attachment
# 908FDD timing attachment
# 908FE0 timing attachment
# 908FE3 timing attachment
# 908FE6 timing attachment
# 908FE9 timing attachment
# 908FEA timing attachment
# 908FED timing attachment
# 908FF0 timing attachment
# 908FF3 timing attachment
# 908FF4 timing attachment
# 908FF7 timing attachment
# 908FFA timing attachment
# 908FFB timing attachment
# 908FFF timing attachment
# 909003 timing attachment
# 909007 timing attachment
# 90900B timing attachment
# 90900D timing attachment
# 909010 timing attachment
# 909013 timing attachment
# 909017 timing attachment
# 90901B timing attachment
# 90901E timing attachment
# 909020 timing attachment
# 909021 timing attachment
# 909024 timing attachment
# 909027 timing attachment
# 909029 timing attachment
# 90902A timing attachment
# 90902D timing attachment
# 909030 timing attachment
# 909032 timing attachment
# 909033 timing attachment
# 909036 timing attachment
# 909039 timing attachment
# 90903B timing attachment
# 90903C timing attachment
# 90903F timing attachment
# 909042 timing attachment
# 909044 timing attachment
# 909045 timing attachment
# 909049 timing attachment
# 90904B timing attachment
# 90904D timing attachment
# 90904E timing attachment
# 90904F timing attachment
# 909052 timing attachment
# 909053 timing attachment
# 909054 timing attachment
# 909056 timing attachment
# 909059 timing attachment
# 90905A timing attachment
# 90905B timing attachment
# 90905D timing attachment
# 909060 timing attachment
# 909061 timing attachment
# 909063 timing attachment
# 909066 timing attachment
# 909067 timing attachment
# 90906A timing attachment
# 90906B timing attachment
# 90906D timing attachment
# 909070 timing attachment
# 909071 timing attachment
# 909072 timing attachment
# 909074 timing attachment
# 909077 timing attachment
# 909078 timing attachment
# 90907A timing attachment
# 90907D timing attachment
# 90907E timing attachment
# 909081 timing attachment
# 909082 timing attachment
# 909083 timing attachment
# 909087 timing attachment
# 90908A timing attachment
# 90908D timing attachment
func _b_908F68()
# 909091 timing attachment
# 909094 timing attachment
# 909096 timing attachment
# 909099 timing attachment
# 90909A timing attachment
# 90909B timing attachment
# 90909E timing attachment
# 90909F timing attachment
# 9090A2 timing attachment
# 9090A4 timing attachment
# 9090A5 timing attachment
# 9090A8 timing attachment
func _b_909091()
# 9090AA timing attachment
func _b_9090AA()
# 9090AB timing attachment
# 9090AD timing attachment
# 9090AE timing attachment
# 9090B0 timing attachment
# 9090B3 timing attachment
# 9090B4 timing attachment
# 9090B5 timing attachment
# 9090B6 timing attachment
# 9090B8 timing attachment
# 9090BB timing attachment
# 9090BD timing attachment
# 9090BF timing attachment
# 9090C0 timing attachment
# 9090C3 timing attachment
# 9090C5 timing attachment
# 9090C7 timing attachment
# 9090C8 timing attachment
# 9090CB timing attachment
# 9090CD timing attachment
func _b_9090AB()
# 9090D1 timing attachment
# 9090D2 timing attachment
func _b_9090D1()
# 9090D4 timing attachment
# 9090D5 timing attachment
# 9090D6 timing attachment
# 9090D9 timing attachment
# 9090DC timing attachment
# 9090DE timing attachment
# 9090DF timing attachment
# 9090E0 timing attachment
# 9090E1 timing attachment
# 9090E3 timing attachment
# 9090E5 timing attachment
# 9090E6 timing attachment
# 9090E8 timing attachment
# 9090EA timing attachment
# 9090EB timing attachment
# 9090ED timing attachment
# 9090EE timing attachment
# 9090EF timing attachment
# 9090F2 timing attachment
# 9090F4 timing attachment
# 9090F7 timing attachment
# 9090F9 timing attachment
func _b_9090D4()
# 9090FD timing attachment
# 9090FE timing attachment
# 9090FF timing attachment
# 909100 timing attachment
func _b_9090FD()
# 909103 timing attachment
# 909104 timing attachment
# 909105 timing attachment
# 909106 timing attachment
# 909107 timing attachment
# 909109 timing attachment
# 90910A timing attachment
# 90910D timing attachment
# 909110 timing attachment
# 909112 timing attachment
# 909114 timing attachment
# 909115 timing attachment
# 909116 timing attachment
# 909119 timing attachment
# 90911B timing attachment
# 90911D timing attachment
# 90911E timing attachment
# 90911F timing attachment
# 909122 timing attachment
# 909124 timing attachment
# 909125 timing attachment
# 909127 timing attachment
# 909128 timing attachment
# 90912B timing attachment
# 90912E timing attachment
# 909131 timing attachment
# 909132 timing attachment
# 909134 timing attachment
# 909136 timing attachment
# 909137 timing attachment
# 909138 timing attachment
# 909139 timing attachment
# 90913C timing attachment
# 90913D timing attachment
# 90913F timing attachment
# 909140 timing attachment
# 909141 timing attachment
# 909142 timing attachment
# 909145 timing attachment
# 909146 timing attachment
# 909148 timing attachment
# 909149 timing attachment
# 90914A timing attachment
# 90914D timing attachment
# 909150 timing attachment
# 909152 timing attachment
# 909155 timing attachment
# 909158 timing attachment
# 90915B timing attachment
# 90915C timing attachment
# 90915D timing attachment
# 90915F timing attachment
# 909162 timing attachment
# 909164 timing attachment
# 909166 timing attachment
# 909169 timing attachment
# 90916B timing attachment
# 90916C timing attachment
# 90916D timing attachment
# 90916E timing attachment
# 90916F timing attachment
# 909170 timing attachment
# 909173 timing attachment
# 909174 timing attachment
# 909175 timing attachment
# 909178 timing attachment
# 90917A timing attachment
# 90917C timing attachment
# 90917F timing attachment
# 909181 timing attachment
# 909184 timing attachment
# 909185 timing attachment
# 909186 timing attachment
# 909188 timing attachment
# 90918A timing attachment
# 90918C timing attachment
# 90918D timing attachment
# 90918F timing attachment
# 909192 timing attachment
func _b_909103()
# 909196 timing attachment
# 909198 timing attachment
# 909199 timing attachment
# 90919C timing attachment
# 90919E timing attachment
# 9091A1 timing attachment
# 9091A3 timing attachment
func _b_909196()
# 9091A7 timing attachment
# 9091A9 timing attachment
# 9091AC timing attachment
# 9091AD timing attachment
# 9091B0 timing attachment
# 9091B3 timing attachment
# 9091B5 timing attachment
# 9091B8 timing attachment
# 9091B9 timing attachment
# 9091BB timing attachment
# 9091BE timing attachment
# 9091C1 timing attachment
# 9091C4 timing attachment
# 9091C7 timing attachment
# 9091CA timing attachment
# 9091CD timing attachment
# 9091D0 timing attachment
# 9091D3 timing attachment
# 9091D5 timing attachment
# 9091D7 timing attachment
# 9091DB timing attachment
# 9091DD timing attachment
# 9091E0 timing attachment
# 9091E2 timing attachment
# 9091E5 timing attachment
# 9091E7 timing attachment
# 9091EA timing attachment
# 9091EC timing attachment
# 9091ED timing attachment
# 9091EE timing attachment
# 9091EF timing attachment
# 9091F0 timing attachment
# 9091F1 timing attachment
# 9091F4 timing attachment
# 9091F6 timing attachment
# 9091F7 timing attachment
# 9091FA timing attachment
# 9091FC timing attachment
# 9091FF timing attachment
# 909202 timing attachment
# 909205 timing attachment
# 909206 timing attachment
# 909207 timing attachment
# 90920A timing attachment
# 90920B timing attachment
func _b_9091A7()
# 90920D timing attachment
func _b_90920D()
# 90920E timing attachment
# 909210 timing attachment
# 909213 timing attachment
# 909214 timing attachment
# 909217 timing attachment
# 909218 timing attachment
# 909219 timing attachment
func _b_90920E()
# 90921B timing attachment
# 90921F timing attachment
# 909220 timing attachment
# 909221 timing attachment
# 909224 timing attachment
func _b_90921B()
# 909226 timing attachment
# 90922A timing attachment
# 90922B timing attachment
# 90922F timing attachment
# 909230 timing attachment
# 909234 timing attachment
# 909235 timing attachment
func _b_909226()
# 909237 timing attachment
# 909238 timing attachment
# 90923C timing attachment
# 90923D timing attachment
# 909241 timing attachment
func _b_909237()
# 909242 timing attachment
# 909245 timing attachment
# 909246 timing attachment
# 909249 timing attachment
# 90924A timing attachment
# 90924B timing attachment
func _b_909242()
# 90924D timing attachment
# 909250 timing attachment
# 909251 timing attachment
# 909252 timing attachment
# 909253 timing attachment
# 909255 timing attachment
# 909256 timing attachment
# 909259 timing attachment
# 90925C timing attachment
# 90925E timing attachment
# 909260 timing attachment
# 909262 timing attachment
# 909265 timing attachment
# 909266 timing attachment
# 909267 timing attachment
# 909268 timing attachment
# 909269 timing attachment
# 90926B timing attachment
# 90926C timing attachment
# 90926E timing attachment
# 909270 timing attachment
func _b_90924D()
# 909274 timing attachment
# 909277 timing attachment
# 909279 timing attachment
# 90927C timing attachment
# 90927E timing attachment
# 909281 timing attachment
# 909283 timing attachment
# 909284 timing attachment
func _b_909274()
# 909350 timing attachment
# 909351 timing attachment
# 909354 timing attachment
# 909355 timing attachment
# 909356 timing attachment
# 909359 timing attachment
# 90935A timing attachment
func _b_909350()
# 90935C timing attachment
# 90935E timing attachment
# 90935F timing attachment
# 909360 timing attachment
func _b_90935C()
# 909364 timing attachment
# 909366 timing attachment
# 909367 timing attachment
# 90936A timing attachment
# 90936D timing attachment
func _b_909364()
# 90936F timing attachment
# 909370 timing attachment
func _b_90936F()
# 909373 timing attachment
# 909375 timing attachment
func _b_909373()
# 90A325 timing attachment
# 90A328 timing attachment
# 90A32A timing attachment
# 90A32D timing attachment
# 90A330 timing attachment
# 90A332 timing attachment
# 90A335 timing attachment
# 90A338 timing attachment
# 90A33B timing attachment
# 90A33E timing attachment
# 90A341 timing attachment
# 90A344 timing attachment
# 90A346 timing attachment
# 90A349 timing attachment
# 90A34C timing attachment
# 90A34F timing attachment
# 90A351 timing attachment
# 90A354 timing attachment
# 90A356 timing attachment
# 90A359 timing attachment
# 90A35C timing attachment
# 90A35F timing attachment
# 90A362 timing attachment
# 90A365 timing attachment
# 90A367 timing attachment
# 90A36A timing attachment
# 90A36C timing attachment
# 90A36F timing attachment
# 90A371 timing attachment
func _b_90A325()
# 90CBCD timing attachment
# 90CBCF timing attachment
# 90CBD2 timing attachment
# 90CBD5 timing attachment
# 90CBD7 timing attachment
# 90CBDA timing attachment
# 90CBDC timing attachment
# 90CBDF timing attachment
# 90CBE1 timing attachment
# 90CBE4 timing attachment
# 90CBE7 timing attachment
# 90CBEA timing attachment
# 90CBEC timing attachment
# 90CBEF timing attachment
# 90CBF1 timing attachment
# 90CBF4 timing attachment
# 90CBF6 timing attachment
# 90CBF9 timing attachment
# 90CBFC timing attachment
# 90CBFF timing attachment
# 90CC02 timing attachment
# 90CC05 timing attachment
# 90CC08 timing attachment
# 90CC0B timing attachment
# 90CC0E timing attachment
# 90CC11 timing attachment
# 90CC14 timing attachment
func _b_90CBCD()
# 90CC17 timing attachment
# 90CC1A timing attachment
# 90CC1B timing attachment
# 90CC1C timing attachment
func _b_90CC17()
# 90CC1E timing attachment
func _b_90CC1E()
# 90D043 timing attachment
# 90D047 timing attachment
# 90D04A timing attachment
# 90D04D timing attachment
# 90D04F timing attachment
# 90D052 timing attachment
# 90D053 timing attachment
# 90D056 timing attachment
func _b_90D043()
# 90D058 timing attachment
func _b_90D058()
# 90D05A timing attachment
# 90D05D timing attachment
func _b_90D05A()
# 90D05F timing attachment
func _b_90D05F()
# 90D062 timing attachment
# 90D063 timing attachment
# 90D066 timing attachment
# 90D067 timing attachment
# 90D068 timing attachment
# 90D06B timing attachment
# 90D06C timing attachment
# 90D06F timing attachment
# 90D072 timing attachment
# 90D074 timing attachment
# 90D076 timing attachment
# 90D078 timing attachment
# 90D07B timing attachment
# 90D07D timing attachment
func _b_90D062()
# 90D07F timing attachment
# 90D081 timing attachment
# 90D082 timing attachment
# 90D083 timing attachment
# 90D084 timing attachment
# 90D085 timing attachment
# 90D086 timing attachment
# 90D087 timing attachment
# 90D088 timing attachment
# 90D08B timing attachment
# 90D08E timing attachment
# 90D091 timing attachment
# 90D094 timing attachment
# 90D097 timing attachment
# 90D09A timing attachment
# 90D09C timing attachment
# 90D09E timing attachment
# 90D0A1 timing attachment
# 90D0A3 timing attachment
# 90D0A6 timing attachment
# 90D0A8 timing attachment
# 90D0A9 timing attachment
func _b_90D07F()
# 90D0AB timing attachment
# 90D0AC timing attachment
# 90D0AF timing attachment
# 90D0B1 timing attachment
# 90D0B4 timing attachment
# 90D0B5 timing attachment
# 90D0B6 timing attachment
# 90D0B7 timing attachment
# 90D0B8 timing attachment
# 90D0B9 timing attachment
# 90D0BA timing attachment
# 90D0BB timing attachment
# 90D0BC timing attachment
# 90D0BF timing attachment
# 90D0C1 timing attachment
func _b_90D0AB()
# 90D0C5 timing attachment
func _b_90D0C5()
# 90D0C6 timing attachment
func _b_90D0C6()
# 90D532 timing attachment
# 90D533 timing attachment
# 90D534 timing attachment
# 90D536 timing attachment
# 90D538 timing attachment
# 90D539 timing attachment
# 90D53A timing attachment
# 90D53B timing attachment
# 90D53C timing attachment
# 90D53E timing attachment
# 90D53F timing attachment
# 90D542 timing attachment
func _b_90D532()
# 90D544 timing attachment
# 90D545 timing attachment
# 90D548 timing attachment
func _b_90D544()
# 90D54A timing attachment
# 90D54B timing attachment
# 90D54E timing attachment
func _b_90D54A()
# 90D550 timing attachment
# 90D553 timing attachment
func _b_90D550()
# 90D555 timing attachment
# 90D556 timing attachment
func _b_90D555()
# 90D557 timing attachment
# 90D558 timing attachment
# 90D55B timing attachment
# 90D55D timing attachment
# 90D560 timing attachment
func _b_90D557()
# 90D562 timing attachment
# 90D565 timing attachment
# 90D567 timing attachment
# 90D56A timing attachment
# 90D56D timing attachment
func _b_90D562()
# 90D56F timing attachment
# 90D570 timing attachment
# 90D572 timing attachment
# 90D575 timing attachment
# 90D577 timing attachment
# 90D57A timing attachment
func _b_90D56F()
# 90D57D timing attachment
# 90D57F timing attachment
# 90D580 timing attachment
# 90D581 timing attachment
func _b_90D57D()
# 919795 timing attachment
# 919796 timing attachment
# 919799 timing attachment
# 91979A timing attachment
# 91979B timing attachment
func _b_919795()
# 91979E timing attachment
# 91979F timing attachment
# 9197A2 timing attachment
# 9197A3 timing attachment
# 9197A6 timing attachment
# 9197A9 timing attachment
func _b_91979E()
# 9197AB timing attachment
func _b_9197AB()
# 9197AE timing attachment
# 9197AF timing attachment
# 9197B2 timing attachment
# 9197B3 timing attachment
# 9197B6 timing attachment
# 9197B9 timing attachment
func _b_9197AE()
# 9197BB timing attachment
# 9197BC timing attachment
func _b_9197BB()
"""
