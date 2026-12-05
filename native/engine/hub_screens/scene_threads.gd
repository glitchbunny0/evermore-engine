## scene_threads.gd — the scene start's thread setup and work-RAM clears under the scene hubs (mission port-211).
##
## A scene start (the scene-change opcode 8C:DF5A, the title exit 8E:E4B3) clears the script-thread arena with a
## fixed-source work-RAM transfer, starts the scene's root thread (the scene number picks its directory entry) and
## files the new thread in the scene's saved-word list; the zone loader clears the object tables the same way. The
## transfers go through the engine's hardware seam: the channel registers, the work-RAM port address and the trigger
## are port stores (mode_blocks.gd mode_io), and the object-pass host this chain extends makes a transfer to the
## work-RAM data port byte by byte. The multiply that turns the scene number into a directory offset goes through the
## host's multiplier.
##
## The lower routines are the engine's readable ones: the thread arena clear's register writes (mode_blocks.gd
## mode_clear_thread_arena), the thread slot allocator 8C:D2FD (mode_blocks.gd mode_allocate_script_slot) and the
## saved-word push 8C:D26B (hub/helpers.gd push_saved_word, run over this host's memory).
##
## Nothing here is wired into the engine's dispatch: the playthrough never reaches these entries (the set-aside ones
## keep their engine stops). They run over the mode host on their own.
extends "res://engine/chain/mode_host.gd"

const HubHelpers = preload("res://engine/hub/helpers.gd")

const SYSTEM_BANK := 0x80
const SCENE_NUMBER := 0x0ADB                # the scene to start
const SCENE_TABLE := 0x93801B               # per scene: five bytes, the first three the root thread's pointer
const SCENE_ENTRY_BYTES := 5
const SCENE_OWNER := 0x0F44                 # the object the new thread belongs to
const THREAD_OWNER_FIELD := 0x0D
const SCENE_FLAGS_CLEARED := [0x7E23D3, 0x7E2461]
const SCENE_FLAGS_SET := [0x7E2393, 0x7E23A7, 0x7E23A9, 0x7E23AB]
const MULTIPLY_OPERANDS := 0x4202
const MULTIPLY_PRODUCT := 0x4216

const OBJECT_CELLS_CLEARED := [0x0FB2, 0x1172, 0x1174]
const OBJECT_DP_CLEARED := 0xB0
const OBJECT_TABLES := 0x1080               # work RAM: $A0 bytes, then $50 bytes of a second fill
const FILL_SOURCE := 0x8000                 # the fixed source bytes (bank $80) of the two fills
const SECOND_FILL_SOURCE := 0x8DB1
const DMA_CONTROL_AND_PORT := 0x4310        # channel 1: control byte, then B-bus port
const DMA_FIXED_TO_WRAM := 0x8008           # control $08 (fixed source, one register), port $80 (the WRAM data port)


## 80:8D81 - clear the script-thread arena ($7E:2834, $C8 bytes) with a fixed-source transfer of the byte at
## $80:8000 through channel 1. The port stores address the caller's data bank (`bank`).
func scene_clear_thread_arena(bank: int = SYSTEM_BANK) -> void:
	mode_clear_thread_arena(bank)


## 90:A325 - clear the object tables: the cells $0FB2, $1172, $1174 and direct-page $B0, then two fixed-source
## transfers through channel 1 into work RAM from $1080 on: $A0 bytes of the byte at $80:8000, then $50 bytes of the
## byte at $80:8DB1 (the second continues where the first ended). The port stores address the caller's data bank.
func scene_clear_object_tables(bank: int = SYSTEM_BANK) -> void:
	for cell in OBJECT_CELLS_CLEARED:
		store(cell, 0, 2)
	store(OBJECT_DP_CLEARED, 0, 2)
	mode_io(bank, mode_DMA_SIZE, 0x00A0, 2, 0x90A325)
	mode_io(bank, DMA_CONTROL_AND_PORT, DMA_FIXED_TO_WRAM, 2, 0x90A325)
	mode_io(bank, mode_DMA_SOURCE, FILL_SOURCE, 2, 0x90A325)
	mode_io(bank, mode_DMA_BANK, SYSTEM_BANK, 1, 0x90A325)
	mode_io(bank, mode_WM_ADDRESS, OBJECT_TABLES, 2, 0x90A325)
	mode_io(bank, mode_WM_BANK, 0x00, 1, 0x90A325)
	mode_io(bank, mode_DMA_START, 2, 1, 0x90A325)
	mode_io(bank, mode_DMA_SIZE, 0x0050, 2, 0x90A325)
	mode_io(bank, mode_DMA_SOURCE, SECOND_FILL_SOURCE, 2, 0x90A325)
	mode_io(bank, mode_DMA_BANK, SYSTEM_BANK, 1, 0x90A325)
	mode_io(bank, mode_DMA_START, 2, 1, 0x90A325)


## 8C:D27E - start the scene's root thread: clear the thread arena (80:8D81, ports in bank $8C), clear and set the
## scene's state flags, take the scene's entry (scene number times five, by the multiplier) of the scene table, its
## first three bytes the thread directory, start the thread in the first free slot (8C:D2FD), make the scene's owner
## object (+$0D) its owner and push the slot onto the saved-word list (8C:D26B).
func scene_start_thread() -> void:
	scene_clear_thread_arena(0x8C)
	for cell in SCENE_FLAGS_CLEARED:
		store(cell, 0, 2)
	for cell in SCENE_FLAGS_SET:
		store(cell, 1, 2)
	store((0x8C << 16) | MULTIPLY_OPERANDS, rd16(SCENE_NUMBER) | (SCENE_ENTRY_BYTES << 8), 2)
	var entry := rd16((0x8C << 16) | MULTIPLY_PRODUCT)
	store(mode_THREAD_DIRECTORY, rd16(SCENE_TABLE + entry), 2)
	store(mode_THREAD_DIRECTORY + 1, rd16(SCENE_TABLE + 1 + entry), 2)
	var slot := mode_allocate_script_slot()
	store(0x7E0000 | (slot + THREAD_OWNER_FIELD), rd16(SCENE_OWNER), 2)
	var helpers = HubHelpers.new()
	helpers.adopt(self)
	helpers.push_saved_word(slot)
