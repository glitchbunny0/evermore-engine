## scene_change.gd — the scene change (event-VM opcode 22, incoming side) as an engine system (mission port-035).
##
## Transcribed from the disassembly (the handler 8C:DF5A and everything it calls) as logic over the original cells:
## the WRAM image `ram` (128 KiB, $7E:0000..$7F:FFFF) is the engine state the rest of the port reads. Graphics stay
## native: VRAM uploads, CGRAM uploads and the PPU registers the code writes are not modelled (named events); the
## decoded zone grid and record table at $7F:0000.. come from port-027's importer (scene_import.py, zones/<z>.bin);
## the ROM data the code reads comes from the gen resource scene_rom.bin (never from the repository).
##
## Frame waits (80:858C, 80:85D8) are the port's own frame scheduling: the host advances frames; the waits keep only
## their logic stores (the per-frame work 80:8F84 runs at the wait). An untranscribed path stops the run by name
## (`stopped`), never guessed.
class_name SceneChange
extends RefCounted

const Rows = preload("res://engine/chain/rows.gd")   # port-051: the provider's rows (off unless the job sets them)

const ZoneLoader = preload("res://engine/scene/scene_zone.gd")

var ram := PackedByteArray()        # WRAM $7E:0000..$7F:FFFF
var rom := PackedByteArray()        # the banks of scene_rom.bin, 64 KiB each
var rom_banks := {}                 # bank -> index into rom
var zone_images := {}               # zone -> PackedByteArray: grid + record table ($7F:0000..)
var prog := {}                      # 24-bit address -> byte: the VM program image (operands of opcode 22)
var stopped := ""
var events: Array = []              # [name, args] presentation and engine events (VRAM/CGRAM uploads, PPU)
var todo_hits := {}                 # untranscribed routine -> calls (development aid; a stop when non-empty)

# hardware arithmetic ($4202/$4203 multiply, $4204..$4206 divide) and the WRAM port address ($2181..$2183)
var hw_mul_a := 0
var hw_div_a := 0
var hw_q := 0
var hw_r := 0
var wmadd := 0


func setup(entry_image: PackedByteArray, rom_blob: PackedByteArray, banks: Array) -> void:
	ram = entry_image.duplicate()
	if ram.size() < 0x20000:
		ram.resize(0x20000)
	rom = rom_blob
	rom_banks = {}
	for i in range(banks.size()):
		rom_banks[int(banks[i]) & 0x3F] = i


# ---- memory --------------------------------------------------------------------------------------------------------
func r8(o: int) -> int:
	return ram[o & 0x1FFFF]


func r16(o: int) -> int:
	return ram[o & 0x1FFFF] | (ram[(o + 1) & 0x1FFFF] << 8)


func w8(o: int, v: int) -> void:
	ram[o & 0x1FFFF] = v & 0xFF


func w16(o: int, v: int) -> void:
	ram[o & 0x1FFFF] = v & 0xFF
	ram[(o + 1) & 0x1FFFF] = (v >> 8) & 0xFF


func rom8(a24: int) -> int:
	var fb: int = (a24 >> 16) & 0x3F                 # HiROM: banks $80+n and $C0+n are file bank n
	if not rom_banks.has(fb):
		_stop("ROM bank %02X not in the scene resource (read %06X)" % [fb, a24])
		return 0
	return rom[int(rom_banks[fb]) * 0x10000 + (a24 & 0xFFFF)]


func rom16(a24: int) -> int:
	return rom8(a24) | (rom8((a24 & 0xFF0000) | ((a24 + 1) & 0xFFFF)) << 8)


## one byte of the bus: WRAM banks $7E/$7F, the low-WRAM mirror of the system banks, else ROM
func bus8(a24: int) -> int:
	var bank: int = (a24 >> 16) & 0xFF
	var off: int = a24 & 0xFFFF
	if bank == 0x7E or bank == 0x7F:
		return ram[((bank - 0x7E) << 16) | off]
	if (bank & 0x40) == 0 and off < 0x2000:
		return ram[off]
	return rom8(a24)


func bus16(a24: int) -> int:
	return bus8(a24) | (bus8((a24 & 0xFF0000) | ((a24 + 1) & 0xFFFF)) << 8)


## [dp],Y long-indirect read through the 24-bit pointer at direct-page cell `dp`
func ind_long_y8(dp: int, yy: int) -> int:
	var p: int = r8(dp) | (r8(dp + 1) << 8) | (r8(dp + 2) << 16)
	return bus8((p + yy) & 0xFFFFFF)


func ind_long_y16(dp: int, yy: int) -> int:
	var p: int = r8(dp) | (r8(dp + 1) << 8) | (r8(dp + 2) << 16)
	return bus8((p + yy) & 0xFFFFFF) | (bus8((p + yy + 1) & 0xFFFFFF) << 8)


func bus_w8(a24: int, v: int) -> void:
	var bank: int = (a24 >> 16) & 0xFF
	var off: int = a24 & 0xFFFF
	if bank == 0x7E or bank == 0x7F:
		ram[((bank - 0x7E) << 16) | off] = v & 0xFF
	elif (bank & 0x40) == 0 and off < 0x2000:
		ram[off] = v & 0xFF
	else:
		_stop("store outside WRAM at %06X" % a24)


func _stop(why: String) -> void:
	if stopped == "":
		stopped = why


func todo(name: String) -> void:
	todo_hits[name] = int(todo_hits.get(name, 0)) + 1


## The original's 16-bit ADC: p + q + the carry in; returns [the sum's low word, the carry out].
static func add16(p: int, q: int, carry_in: int) -> Array:
	var s: int = p + q + carry_in
	return [s & 0xFFFF, 1 if s > 0xFFFF else 0]


## The original's 16-bit SBC: p - q - (1 - the carry in); returns [the difference's low word, the carry out (set: no
## borrow)].
static func sub16(p: int, q: int, carry_in: int) -> Array:
	var s: int = p - q - (1 - carry_in)
	return [s & 0xFFFF, 0 if s < 0 else 1]


# ---- the scene change: 8C:DF5A -------------------------------------------------------------------------------------
## Runs opcode 22's handler from its dispatch: the VM's script pointer is at dp $82..$84 (after the opcode byte).
## Returns the carry the handler leaves (clear: the VM leaves the slot).
func op22() -> int:
	wait_frame_reset()                           # 80:85D8
	vm_queue_reset()                             # 8C:D2CE
	if stopped != "":
		return 0                                 # port-114: a stop by name at 8C:D2CE ends the change here
	entities_park()                              # 8F:B33F
	var px: int = (_operand8() << 3) & 0xFFFF    # x in pixels (x8), pushed
	var py: int = (_operand8() << 3) & 0xFFFF    # y in pixels (x8), pushed
	var scene: int = _operand8() | (_operand8() << 8)
	w16(0x0ADB, scene)                           # the scene (zone) index
	zone_load()                                  # 90:8E95
	w16(0x48, py)
	w16(0x46, px)
	w16(0x44, 0)
	entities_place()                             # 8F:B3E5
	zone_thread_start()                          # 8C:D27E
	w8(0x83, 0)                                  # STZ $83 (16-bit: $83..$84)
	w8(0x84, 0)
	w16(0x80, 0xFFFE)
	return 0


## LDA [$82]; INC $82 (the INC is 16-bit: the bank byte $84 does not carry)
func _operand8() -> int:
	var p: int = r8(0x82) | (r8(0x83) << 8) | (r8(0x84) << 16)
	var v: int
	if prog.has(p):
		v = int(prog[p])
	else:
		v = bus8(p)
	w16(0x82, (r16(0x82) + 1) & 0xFFFF)
	return v


# ---- frame waits (80:858C, 80:85D8, 80:857F) -----------------------------------------------------------------------
func wait_frame_reset() -> void:                 # 80:85D8
	wait_frame()                                 # 80:858C
	wait_hook_reset()                            # 80:857F
	w8(0x0106, 0x8F)                             # 8-bit store of A = $008F (m16: a word)
	w8(0x0107, 0x00)
	wait_frame()
	w16(0x72, 0)


func wait_hook_reset() -> void:                  # 80:857F: the NMI hook pointer $0128 := 80:858B
	w16(0x0129, 0x8085)
	w16(0x0128, 0x858B)


## 80:858C: wait for the next NMI (the host's frame), then the per-frame work 80:8F84
func wait_frame() -> void:
	frame_work()


func frame_work() -> void:                       # 80:8F84
	if r16(0xD9) == 0:
		return
	todo("80:8F84 frame work with $D9 set")


# ---- 8C:D2CE: the VM queue reset ------------------------------------------------------------------------------------
func vm_queue_reset() -> void:
	w16(0x22EE, r16(0x22EE) & 0xFFFE)
	w16(0x4EC7, 0x4000)
	w16(0x4F75, 0x4000)
	var cell := 0x28FC
	while cell < 0x2F28:
		w16(cell + 3, 0)                         # slot state := free
		cell += 0x4F
	w16(0x86, 0)
	w16(0x2F28, 0)


# ---- 8F:B33F / 8F:B3E5: entities parked before the load and placed after it -----------------------------------------
## Entity records: $3DE5 + n x $8E (the pool), the players at $4E89 and $4F37. Named fields used here:
##   +$00/+$03 script pointer, +$02 bank, +$05 tick, +$0E, +$10/+$12/+$14 flags, +$18/+$1A/+$1C position words,
##   +$3A grid offset, +$3C cell word, +$5E list link, +$60 definition, +$62 cell index, +$6A/+$6C/+$98 sub-record
##   handles (free list $3BC7, records $3BC9 + n x $59), +$66, +$86.
const PLAYER_A := 0x4E89
const PLAYER_B := 0x4F37
const POOL_FIRST := 0x3DE5
const ENTITY_SIZE := 0x8E


func entities_park() -> void:                    # 8F:B33F
	w16(0x0F46, 0)
	player_reset(PLAYER_A, r16(0x0A58))
	player_reset(PLAYER_B, r16(0x0AA2))
	var yy := POOL_FIRST
	while true:
		w16(0x4C, yy)
		if (r16(yy + 0x10) & 0x0300) != 0:
			entity_release()                     # 8F:B2CF
		yy = (r16(0x4C) + ENTITY_SIZE) & 0xFFFF
		if yy >= PLAYER_A:
			break
	w16(0x0F36, 0)                               # 90:D7EE
	var xx := 0x51
	while xx >= 0:
		w16(0x0ECC + xx, 0)
		xx -= 0x1B
	w16(0x2433, 0x0001)                          # 8F:DEBE
	w16(0x2431, 0x0258)
	w16(0x6183, 0)
	w16(0x6185, 0)
	w16(0x0EC0, 0x5DC3)
	w16(0x0EC2, 0x5DC3)
	xx = 0x5DC3
	for k in range(0x3C):
		w16(xx + 0x0C, 0)
		xx += 0x10
	w16(0x0EC4, 0x6387)                          # 90:DC44
	var aa := 0x6387
	while aa < 0x64E7:
		w16(aa + 0x10, 0)
		aa += 0x2C


func player_reset(yy: int, rec: int) -> void:    # 8F:B385
	obj_record_init(yy, rec)                     # 90:817B
	w16(yy + 0x10, (r16(yy + 0x10) & 0xAFBE) | 0x0020)
	w16(yy + 0x12, r16(yy + 0x12) & 0x2886)
	w16(yy + 0x14, r16(yy + 0x14) & 0xF6DF)
	for o in [0x24, 0x80, 0x36, 0x38, 0x88, 0x8A, 0x68, 0x1E, 0x20, 0x76]:
		w16(yy + o, 0)
	w16(yy + 0x66, 0xFFFF)
	for o in [0x6A, 0x6C]:
		var h: int = r16(yy + o)
		if h < 0x8000:
			w16(yy + o, sub_free(h))


func obj_record_init(yy: int, rec: int) -> void: # 90:817B: the entity's script start from the C4 record at rec
	var w: int = rom16(0xC40000 + rec)
	w16(yy + 3, w)
	w16(yy + 0, w)
	w16(yy + 0x0E, 0)
	w8(yy + 2, rom8(0xC40002 + rec))
	w8(yy + 5, 0x01)


func sub_free(h: int) -> int:                    # 8F:98C7: sub-record h back on the free list $3BC7
	w16(0x3C14 + h, 0)
	w16(0x3BC9 + h, r16(0x3BC7))
	w16(0x3BC7, h)
	return 0xFFFF


func entity_release() -> void:                   # 8F:B2CF (dp $4C = the entity)
	var yy: int = r16(0x4C)
	var h: int = r16(yy + 0x6C)
	if h < 0x8000:
		w16(yy + 0x6C, sub_free(h))
	if (r16(yy + 0x10) & 0x0100) != 0:
		entity_deactivate()                      # 8F:C4A9
	w16(0x1074, (r16(0x1074) - 1) & 0xFFFF)
	w16(0x1076, (r16(0x1076) - 1) & 0xFFFF)
	for o in [0x10, 0x12, 0x14, 0x16, 0x24, 0x80, 0x36, 0x38, 0x2A]:
		w16(yy + o, 0)
	# unlink from the list at $3DE1 ...
	var xx := 0x3D83
	var cur: int = r16(0x3DE1)
	while cur != r16(0x4C):
		xx = cur
		cur = r16(xx + 0x5E)
	w16(xx + 0x5E, r16(cur + 0x5E))
	# ... and append it to the free list at $3DE3
	xx = 0x3D85
	cur = r16(0x3DE3)
	while cur != 0:
		xx = cur
		cur = r16(xx + 0x5E)
	w16(xx + 0x5E, r16(0x4C))
	w16(r16(0x4C) + 0x5E, 0)


func entity_deactivate() -> void:                # 8F:C4A9
	w16(0x1072, (r16(0x1072) - 1) & 0xFFFF)
	w16(0x1074, (r16(0x1074) + 1) & 0xFFFF)
	var yy: int = r16(0x4C)
	var xx: int = r16(yy + 0x86)
	if xx != 0:
		w16(xx, 0)
		w16(yy + 0x86, 0)
	var h: int = r16(yy + 0x6A)
	if h < 0x8000:
		w16(yy + 0x6A, sub_free(h))
	for o in [0x78, 0x16, 0x1E, 0x20]:
		w16(yy + o, 0)
	w16(yy + 0x10, r16(yy + 0x10) ^ 0x0300)
	list_move(0x3D81, 0x3D83)                    # 8F:B24C


func list_move(xx: int, dst: int) -> void:      # 8F:B24C: dp $4C out of the list at [X+$5E] onto the head of [dst+$5E]
	var cur: int = r16(xx + 0x5E)
	while cur != r16(0x4C):
		if cur == 0:
			_stop("8F:B24C: entity %04X not in the list (BRK)" % r16(0x4C))
			return
		xx = cur
		cur = r16(xx + 0x5E)
	w16(xx + 0x5E, r16(cur + 0x5E))
	w16(cur + 0x5E, r16(dst + 0x5E))
	w16(dst + 0x5E, cur)


## 90:981A: the grid cell word of pixel (x, y): $7F:[$7F:(2 x (y/16 x stride/2 + x/16))] + 4 (dp $56 the cell)
func cell_word(px: int, py: int) -> int:
	var v: int = ((py & 0x0FF0) >> 3) & 0xFFFF
	var sw: int = (((v & 0xFF) << 8) | (v >> 8)) | r16(0x08EE)
	var prod: int = (sw & 0xFF) * ((sw >> 8) & 0xFF)
	var cell: int = (((px & 0x0FF0) >> 3) + prod) & 0xFFFF
	w16(0x56, cell)
	var g: int = bus16((r8(0x58) << 16) | cell)    # LDA [$56]
	return r16(0x10000 + ((g + 4) & 0xFFFF))


## 8F:AD02: the entity dp $4C steps dp $02 pixels (at most its +$64) in direction dp $04 (the step vector dp $1A/$1C
## from the table $AEC9), the walk checks of its cell class (8F:AEF9), then its position is set (8F:C279)
func walk_step() -> void:
	var yy: int = r16(0x4C)
	var aa: int = r16(0x02)
	if aa >= r16(yy + 0x64):
		aa = r16(yy + 0x64)
	w16(0x02, aa)
	var neg: int = (-aa) & 0xFFFF
	match r16(0x04):
		0x00:
			w16(0x1C, neg)
			w16(0x1A, 0)
		0x02:
			w16(0x1A, aa)
			w16(0x1C, neg)
		0x04:
			w16(0x1A, aa)
			w16(0x1C, 0)
		0x06:
			w16(0x1A, aa)
			w16(0x1C, aa)
		0x08:
			w16(0x1C, aa)
			w16(0x1A, 0)
		0x0A:
			w16(0x1C, aa)
			w16(0x1A, neg)
		0x0C:
			w16(0x1A, neg)
			w16(0x1C, 0)
		0x0E:
			w16(0x1A, neg)
			w16(0x1C, neg)
		_:
			if r16(0x04) > 0x1E or (r16(0x04) & 1) != 0:
				_stop("8F:AD12 direction %04X" % r16(0x04))
				return
			_walk_tail()
			return
	if (r16(yy + 0x12) & 0x0004) != 0:           # 8F:AD45
		_walk_tail()
		return
	var cw: int = r16(yy + 0x3C)
	if (cw & 0x2000) == 0:                       # 8F:AD58
		_walk_tail()
		return
	var k: int = (cw & 0x0F) << 1                # 8F:AD5B JMP ($AED9,X): the slope classes
	match k:
		0x02, 0x04:                              # 8F:AD63 / 8F:AD82
			if ((r16(yy + 0x1A) ^ r16(yy + 0x1C)) & 0x0004) == 0:
				_walk_tail()
				return
			var s1a: int = r16(0x1A)
			var up: bool
			if k == 0x02:
				if (s1a & 0x8000) != 0:
					up = false
				elif s1a != 0:
					up = true
				else:
					_walk_tail()
					return
			else:
				if (s1a & 0x8000) != 0:
					up = true
				elif s1a == 0:
					_walk_tail()
					return
				else:
					up = false
			w16(0x1C, 0xFFFE if up else 0x0002)  # 8F:AD7A / 8F:AD93
			w16(0x46, r16(yy + 0x1A))            # 8F:AD98
			w16(0x48, add16(r16(yy + 0x1C), r16(0x1C), 0)[0])
			if walk_check():
				entity_position()
				return
			if stopped != "":
				return
			w16(0x46, add16(r16(yy + 0x1A), r16(0x1A), 0)[0])
			w16(0x48, r16(yy + 0x1C))
			if walk_check():
				entity_position()
				return
			if stopped != "":
				return
			_walk_blocked()
			return
		0x10:
			w16(0x1C, r16(0x1C) - 2)
		0x12:
			w16(0x1A, r16(0x1A) + 1)
			w16(0x1C, r16(0x1C) - 1)
		0x14:
			w16(0x1A, r16(0x1A) + 2)
		0x16:
			w16(0x1A, r16(0x1A) + 1)
			w16(0x1C, r16(0x1C) + 1)
		0x18:
			w16(0x1A, r16(0x1A) - 1)
			w16(0x1C, r16(0x1C) - 1)
		0x1A:
			w16(0x1A, r16(0x1A) - 2)
		0x1C:
			w16(0x1A, r16(0x1A) - 1)
			w16(0x1C, r16(0x1C) + 1)
		0x1E:
			w16(0x1C, r16(0x1C) + 2)
	_walk_tail()


func _walk_blocked() -> void:                    # 8F:AEBF
	var yy: int = r16(0x4C)
	w16(yy + 0x12, r16(yy + 0x12) | 0x0001)


func _walk_slid() -> void:                       # 8F:AE8F
	var yy: int = r16(0x4C)
	w16(yy + 0x12, r16(yy + 0x12) | 0x0002)
	entity_position()


## AE9B..AEB4: x + the sign of a step (A = swap(s)|s, minus 1: negative keeps it, else 0; then SEC ADC)
func _sign_step(pos: int, st: int) -> int:
	var aa: int = ((((st & 0xFF) << 8) | (st >> 8)) | st) & 0xFFFF
	aa = (aa - 1) & 0xFFFF
	if (aa & 0x8000) == 0:
		aa = 0                                   # TDA (the direct page is $0000)
	return (aa + pos + 1) & 0xFFFF


func _walk_tail() -> void:                       # 8F:ADF7
	var yy: int = r16(0x4C)
	if (r16(0x1A) | r16(0x1C)) == 0 and r16(0x02) != 0:
		_walk_blocked()                          # 8F:AE01
		return
	w16(0x46, add16(r16(yy + 0x1A), r16(0x1A), 0)[0])
	w16(0x48, add16(r16(yy + 0x1C), r16(0x1C), 0)[0])
	if walk_check():                             # 8F:AEF9
		entity_position()                        # 8F:AE98 JMP 8F:C279
		return
	if stopped != "":
		return
	if (r16(yy + 0x16) & 0x0001) != 0 or (r16(yy + 0x12) & 0x0004) != 0:     # 8F:AE1A
		_walk_blocked()
		return
	if r16(0x1A) == 0:                           # 8F:AE34: slide sideways
		w16(0x46, (r16(yy + 0x1A) + r16(0x1C)) & 0xFFFF)
		if walk_check():
			_walk_slid()
			return
		if stopped != "":
			return
		w16(0x46, (r16(yy + 0x1A) - r16(0x1C)) & 0xFFFF)
		if walk_check():
			_walk_slid()
			return
	elif r16(0x1C) == 0:                         # 8F:AE55
		w16(0x48, (r16(yy + 0x1C) - r16(0x1A)) & 0xFFFF)
		if walk_check():
			_walk_slid()
			return
		if stopped != "":
			return
		w16(0x48, (r16(yy + 0x1C) + r16(0x1A)) & 0xFFFF)
		if walk_check():
			_walk_slid()
			return
	else:                                        # 8F:AE72: one axis at a time
		w16(0x48, r16(yy + 0x1C))
		if walk_check():
			_walk_slid()
			return
		if stopped != "":
			return
		w16(0x46, r16(yy + 0x1A))
		w16(0x48, (r16(yy + 0x1C) + r16(0x1C)) & 0xFFFF)
		if walk_check():
			_walk_slid()
			return
	if stopped != "":
		return
	w16(0x46, _sign_step(r16(yy + 0x1A), r16(0x1A)))     # 8F:AE9B
	w16(0x48, _sign_step(r16(yy + 0x1C), r16(0x1C)))
	if walk_check():
		_walk_slid()
		return
	if stopped != "":
		return
	_walk_blocked()


func walk_check() -> bool:                       # 8F:AEF9: carry set = the step is taken
	var yy: int = r16(0x4C)
	w16(0x44, r16(yy + 0x18))
	var f: int = r16(yy + 0x10)
	if (f & 0x0800) == 0 and (f & 0x0480) != 0:
		if (f & 0x0400) == 0:                    # 8F:AF28
			if not layer_check(cell_word(r16(0x46), r16(0x48))):
				return false
			return area_check()
		if not rect_check():                     # 8F:AF10 JSL 90:954A, BCC 8F:AF5C
			return false
		layer_from(cell_word(r16(0x46), r16(0x48)))  # 8F:AF18 (the BRA joins the $0800 arm)
		return true
	if (f & 0x0800) != 0:                        # 8F:AF18
		layer_from(cell_word(r16(0x46), r16(0x48)))
		return true
	if not layer_check(cell_word(r16(0x46), r16(0x48))):  # 8F:AF3F
		return false
	if not area_check():                         # 90:9566
		return false
	return walk_hook()                           # 8F:B41E


## port-116: 90:954A, the area's rectangle: carry set when dp $48 lies in [$0F4C, $0F50) and dp $46 in [$0F4A, $0F4E)
## (each CMP's N flag, as area_check reads it)
func rect_check() -> bool:                       # 90:954A
	var y48: int = r16(0x48)
	if ((y48 - r16(0x0F4C)) & 0x8000) != 0 or ((y48 - r16(0x0F50)) & 0x8000) == 0:
		return false
	var x46: int = r16(0x46)
	if ((x46 - r16(0x0F4A)) & 0x8000) != 0 or ((x46 - r16(0x0F4E)) & 0x8000) == 0:
		return false
	return true


func layer_check(aa: int) -> bool:               # 8F:A8F7
	if (aa & 0x2040) != 0:
		layer_from(aa)
		return true
	var t: int = aa ^ r16(0x44)                  # 8F:A8FD
	if (t & 0x0040) != 0:
		w16(0x44, aa & 0x0030)
		return true
	return (t & 0x0030) == 0


func area_check() -> bool:                       # 90:9566
	var yy: int = r16(0x4C)
	var y48: int = r16(0x48)
	if ((y48 - r16(0x0F4C)) & 0x8000) != 0 or ((y48 - r16(0x0F50)) & 0x8000) == 0:
		return false
	var v: int = (((y48 - 3) & 0xFFFF) >> 3) & 0x00FE
	var m: int = ((v << 8) & 0xFFFF) | r16(0x08EE)
	var prod: int = (m & 0xFF) * ((m >> 8) & 0xFF)
	var x46: int = r16(0x46)
	if ((x46 - r16(0x0F4A)) & 0x8000) != 0 or ((x46 - r16(0x0F4E)) & 0x8000) == 0:
		return false
	w16(0x56, (((((x46 >> 3) - 1) & 0x00FE) + prod) & 0xFFFF))
	w16(0x68, (((y48 - 3) & 0x0F) + 6) & 0xFFFF)
	w16(0x66, (((x46 - 8) & 0x0F) + 0x10) & 0xFFFF)
	while true:
		var g: int = bus16((r8(0x58) << 16) | r16(0x56))
		w16(0x50, r16(0x10000 + ((g + 4) & 0xFFFF)))
		var k: int = tile_class()
		if stopped != "":
			return false
		var next_row := false
		if k != 0:                               # 90:95D3: the class's edge rows
			var e: int = _area_edge(0x9097DA, k, false)
			if e >= 0:
				next_row = true
			else:
				e = _area_edge(0x9097FA, k, false)
				if e >= 0:
					return false
		if not next_row:
			g = bus16((r8(0x58) << 16) | ((r16(0x56) + 2) & 0xFFFF))
			w16(0x50, r16(0x10000 + ((g + 4) & 0xFFFF)))
			k = tile_class()
			if stopped != "":
				return false
			if k != 0:                           # 90:9609 (the ADC #$10 keeps the address sum's carry)
				var e2: int = _area_edge(0x9097DA, k, true)
				if e2 < 0:
					e2 = _area_edge(0x9097FA, k, true)
					if e2 >= 0:
						return false
		var t: int = (r16(0x68) - 0x10) & 0xFFFF
		if (t & 0x8000) != 0:
			return true
		w16(0x68, t)
		w16(0x56, (r16(0x56) + r16(0x0F48)) & 0xFFFF)
	return true


## the edge byte at 90:($68 + W(table + 2k)) against dp $66 (signed): >= 0 returns 0, else -1; `wide` adds $10 + carry
func _area_edge(table: int, k: int, wide: bool) -> int:
	var sum: int = r16(0x68) + bus16((table & 0xFF0000) | (((table & 0xFFFF) + (k << 1)) & 0xFFFF))
	var cy: int = 1 if sum > 0xFFFF else 0
	var v: int = bus8(0x900000 | (sum & 0xFFFF)) & 0xFF
	if wide:
		v = (v + 0x10 + cy) & 0xFFFF
	return 0 if ((v - r16(0x66)) & 0x8000) == 0 else -1


func walk_hook() -> bool:                        # 8F:B41E
	var yy: int = r16(0x4C)
	var aa: int = bus16(0x8E000D + r16(yy + 0x60))      # below $8000: the low-WRAM mirror
	if aa == 0:
		return true
	w16(0x16, aa)
	if yy < PLAYER_A:
		_stop("8F:B434 is not transcribed")
		return false
	yy = r16(0x3DDF)
	while true:
		if yy < PLAYER_A:
			_stop("8F:B45C is not transcribed")
			return false
		yy = r16(yy + 0x5E)
		if yy == 0:
			break
	return true


func entities_place() -> void:                   # 8F:B3E5
	var aa: int = cell_word(r16(0x46), r16(0x48))
	if (aa & 0x2000) != 0:                       # 8F:A8EC
		w16(0x44, (aa & 0x0030) | 0x0040)
	else:
		w16(0x44, aa & 0x0030)
	for cell in [0x0F40, 0x0F42]:
		var yy: int = r16(cell)
		if yy != 0:
			w16(0x4C, yy)                        # 8F:B409
			entity_position()                    # 8F:C279
			yy = r16(0x4C)
			var d: int = bus16(0x8E0032 + r16(yy + 0x60))      # 8E:0032+X below $8000 is the low-WRAM mirror
			object_script_start(yy, d)           # 90:80CE


func entity_position() -> void:                  # 8F:C279
	var yy: int = r16(0x4C)
	w16(yy + 0x18, r16(0x44))
	w16(yy + 0x1A, r16(0x46))
	var col: int = (r16(0x46) >> 4) & 0x00FF
	w16(0x12, col)
	w16(yy + 0x1C, r16(0x48))
	var rowhi: int = (r16(0x48) << 4) & 0xFF00
	if col < r16(0x08EE) and rowhi < r16(0x08EF):
		var aa: int = rowhi | col
		w16(yy + 0x62, aa)
		var m: int = (aa & 0xFF00) | r16(0x08EE)
		var prod: int = (m & 0xFF) * ((m >> 8) & 0xFF)
		var off: int = ((col + prod) << 1) & 0xFFFF
		w16(yy + 0x3A, off)
		var g: int = r16(0x10000 + off)
		w16(yy + 0x3C, r16(0x10000 + ((g + 4) & 0xFFFF)))
	else:
		w16(yy + 0x62, rowhi | col)
	for o in [0x6A, 0x6C]:
		var h: int = r16(yy + o)
		if h < 0x8000:
			w16(0x4E, h)
			track_retarget()                     # 8F:A784
			yy = r16(0x4C)
	if yy >= PLAYER_A:
		var h2: int = r16(yy + 0x98)
		if h2 < 0x8000:
			w16(0x4E, h2)
			track_retarget()
			yy = r16(0x4C)


## Track records (sub-records at $3BC9 + h, $59 bytes; dp $4E = h, $4C = the entity): +$3BC9 cell word, +$3BCC,
## +$3BF9 target cell, +$3BFB target layer, +$3BFF end pointer, +$3C01, +$3C10, +$3C12 flags.
## 8F:A784: the entity's track retargeted to its current cell.
func track_retarget() -> void:
	var h: int = r16(0x4E)
	var e: int = r16(0x4C)
	if (r16(h + 0x3C12) & 0x0200) != 0:
		_stop("8F:A784 with track flag $0200 is not transcribed")
		return
	w16(0x66, r16(e + 0x62))
	w8(0x68, r8(e + 0x18))
	if r8(0x68) == r8(h + 0x3BFB) and r16(0x66) == r16(h + 0x3BF9):
		_stop("8F:A784 -> 8F:A871 (target reached) is not transcribed")
		return
	if ((h + 3) & 0xFFFF) >= r16(h + 0x3BFF):
		track_restart()                          # 8F:98E8
		return
	var cw: int = r16(0x66)
	if cw == r16(h + 0x3BC9):
		return
	if cw == r16(h + 0x3BCC):
		_stop("8F:A7DB (track step back) is not transcribed")
		return
	var lo: int = _toward(r8(h + 0x3BC9), r8(h + 0x3BCC))
	var hi: int = _toward(r8(h + 0x3BCA), r8(h + 0x3BCD))
	if ((hi << 8) | lo) == cw:
		_stop("8F:A811 (track joins) is not transcribed")
		return
	var dy: int = (r8(h + 0x3BCA) - r8(0x67)) & 0xFF
	var dx: int = (r8(h + 0x3BC9) - r8(0x66)) & 0xFF
	var d: int = direction(dx, dy)               # 8F:AA02
	if probe(d):                                 # 8F:9E74
		if stopped != "":
			return
		if r16(0x66) == r16(r16(0x4E) + 0x3BC9):
			_stop("8F:A842 (probe reached the track) is not transcribed")
			return
	if stopped != "":
		return
	track_restart()


## a byte moved one step toward t (8F:A7F3..A809: equal stays, below +1, above -1)
func _toward(v: int, t: int) -> int:
	if v == t:
		return v
	if v < t:
		return (v + 1) & 0xFF
	return (v - 1) & 0xFF


func track_restart() -> void:                    # 8F:98E8 then 8F:A6D4
	var xx: int = r16(0x4E)
	var yy: int = r16(0x4C)
	w16(0x3C01 + xx, xx)
	w16(0x3BFF + xx, (xx + 3) & 0xFFFF)
	w16(0x3C10 + xx, 0)
	w16(0x3BCA + xx, r16(yy + 0x17))
	w16(0x3BC9 + xx, r16(yy + 0x62))
	w16(0x3BFC + xx, 0xFFFF)
	w16(0x3C12 + xx, r16(0x3C12 + xx) & 0x1000)
	var y2: int = r16(xx + 0x3BFF)
	var arrived: bool
	if (r16(xx + 0x3C12) & 0x1000) != 0:
		# 8F:A6FF: a near-goal track accepts adjacent cells, byte-wrapped per axis.
		arrived = ((r8(y2 + 0x3BC6) - r8(xx + 0x3BF9) + 1) & 0xFF) < 3
		if arrived:
			arrived = ((r8(y2 + 0x3BC7) - r8(xx + 0x3BFA) + 1) & 0xFF) < 3
	else:
		arrived = r16(y2 + 0x3BC6) == r16(xx + 0x3BF9)
		if arrived:
			arrived = r16(y2 + 0x3BC7) == r16(xx + 0x3BFA)
	w16(0x3C12 + xx, (r16(0x3C12 + xx) | 0x0030) if arrived else (r16(0x3C12 + xx) & 0xFFEF))


## 8F:AA02: the direction code of (dx, dy) (A = dx, B = dy, signed bytes): 0 N, 2 NE, 4 E, 6 SE, 8 S, A SW, C W, E NW
func direction(dx: int, dy: int) -> int:
	var sx: int = 0 if dx == 0 else (-1 if (dx & 0x80) != 0 else 1)
	if (dy & 0x80) != 0:
		return [0x0E, 0x00, 0x02][sx + 1]
	if dy == 0:
		return [0x0C, 0x00, 0x04][sx + 1]
	return [0x0A, 0x08, 0x06][sx + 1]


## 8F:9E74: one step of the walk probe from cell word dp $66 (column $66, row $67, layer $68) in direction d:
## true (carry set) when the step is open; the cells and classes it reads leave dp $02/$04/$06/$08/$44/$50/$52/$54/$56.
func probe(d: int) -> bool:
	var lo: int = r8(0x66)
	var hi: int = r8(0x67)
	var edge := false                            # 8F:9E7E..9EA9 (the border pre-checks, 8-bit)
	match d:
		0x00: edge = hi == 0
		0x02: edge = hi == 0 or ((lo + 1) & 0xFF) == 0
		0x04: edge = ((lo + 1) & 0xFF) == 0
		0x06: edge = ((lo + 1) & 0xFF) == 0 or ((hi + 1) & 0xFF) == 0
		0x08: edge = ((hi + 1) & 0xFF) == 0
		0x0A: edge = ((hi + 1) & 0xFF) == 0 or lo == 0
		0x0C: edge = lo == 0
		0x0E: edge = lo == 0 or hi == 0
		_:
			_stop("8F:9E74 direction %02X" % d)
			return false
	if edge:
		return false
	var m: int = ((r16(0x66) & 0xFF00) | r16(0x08EE))      # 8F:9EC5
	var prod: int = (m & 0xFF) * ((m >> 8) & 0xFF)
	w16(0x56, (((r16(0x66) & 0x00FF) + prod) << 1) & 0xFFFF)
	w16(0x44, r16(0x68) & 0x00FF)
	w16(0x50, _cell_word_at(r16(0x56)))
	w16(0x52, tile_class())
	var count := 1
	while true:
		var code: int = _probe_dir(d)            # 8F:9EF4 JMP ($A389,X)
		if code < 0:
			return false
		w16(0x08, code)                          # 8F:A362
		w16(0x52, r16(0x54))
		w16(0x50, r16(0x06))
		layer_from(r16(0x50))                    # 8F:A8C5
		w8(0x68, r8(0x44))
		count -= 1
		if count == 0:
			return true
	return true


## W($7F:W($7F:c) + 4): the record word of grid cell offset c
func _cell_word_at(cc: int) -> int:
	var g: int = r16(0x10000 + (cc & 0xFFFF))
	return r16(0x10000 + ((g + 4) & 0xFFFF))


func _probe_dir(d: int) -> int:
	if d == 0x02 or d == 0x06 or d == 0x0A or d == 0x0E:
		var mk: int = {0x02: 0x02, 0x06: 0x08, 0x0A: 0x20, 0x0E: 0x80}[d]
		var side: int = 2 if (d == 0x02 or d == 0x06) else -2
		var vert: int = -r16(0x0F48) if (d == 0x02 or d == 0x0E) else r16(0x0F48)
		var code: int = {0x02: 1, 0x06: 3, 0x0A: 5, 0x0E: 7}[d]
		if (rom16(0x8FA3A9 + r16(0x52)) & mk) == 0:
			return -1
		w16(0x50, _cell_word_at(r16(0x56) + side))
		if (rom16(0x8FA3D9 + tile_class()) & mk) == 0:
			return -1
		w16(0x04, (r16(0x56) + vert) & 0xFFFF)
		w16(0x50, _cell_word_at(r16(0x04)))
		if (rom16(0x8FA3E9 + tile_class()) & mk) == 0:
			return -1
		var cw: int = _cell_word_at(r16(0x04) + side)
		w16(0x50, cw)
		w16(0x06, cw)
		var k: int = tile_class()
		w16(0x54, k)
		if (rom16(0x8FA3F9 + k) & mk) == 0:
			return -1
		if d == 0x02:
			w16(0x66, r16(0x66) + 1)
			w16(0x67, r16(0x67) - 1)
		elif d == 0x06:
			w16(0x66, r16(0x66) + 1)
			w16(0x67, r16(0x67) + 1)
		elif d == 0x0A:
			w16(0x66, r16(0x66) - 1)
			w16(0x67, r16(0x67) + 1)
		else:
			w16(0x66, r16(0x66) - 1)
			w16(0x67, r16(0x67) - 1)
		w16(0x56, (r16(0x04) + side) & 0xFFFF)
		return code
	if d == 0x00 or d == 0x08:                   # 8F:9EFA (N) / 8F:9FD3 (S)
		var north: bool = d == 0x00
		var m2: int = rom16(0x8FA3A9 + r16(0x52)) & (0x83 if north else 0x38)
		if m2 == 0:
			return -1
		w16(0x02, m2)
		w16(0x04, (r16(0x56) - r16(0x0F48) if north else r16(0x56) + r16(0x0F48)) & 0xFFFF)
		var cw: int = _cell_word_at(r16(0x04))
		w16(0x50, cw)
		w16(0x06, cw)
		var k: int = tile_class()
		w16(0x54, k)
		var aa: int = rom16(0x8FA3C9 + k) & r16(0x02)
		if aa == 0:
			return -1
		var straight: int = 0x01 if north else 0x10
		var left: int = 0x80 if north else 0x20     # the west-side diagonal
		var right: int = 0x02 if north else 0x08    # the east-side diagonal
		var code := -1
		if (aa & straight) != 0:
			code = 0 if north else 4
		elif (aa & left) != 0:                   # 8F:9F45 / 8F:A01E: through the cell west of both rows
			if not _probe_side(r16(0x56), -2, 0x02 if north else 0x08, true):
				return -1
			if not _probe_side(r16(0x04), -2, r16(0x02), false):
				return -1
			code = 1 if north else 3
		elif (aa & right) != 0:                  # 8F:9F8D / 8F:A066: through the cell east of both rows
			if not _probe_side(r16(0x56), 2, 0x80 if north else 0x20, true):
				return -1
			if not _probe_side(r16(0x04), 2, r16(0x02), false):
				return -1
			code = 7 if north else 5
		else:
			return -1
		w16(0x67, (r16(0x67) + (-1 if north else 1)) & 0xFFFF)
		w16(0x56, r16(0x04))
		return code
	if d == 0x04 or d == 0x0C:                   # 8F:A0AC (E) / 8F:A113 (W)
		var east: bool = d == 0x04
		var m3: int = rom16(0x8FA3A9 + r16(0x52)) & (0x0E if east else 0xE0)
		if m3 == 0:
			return -1
		w16(0x02, m3)
		var cw2: int = _cell_word_at(r16(0x56) + (2 if east else -2))
		w16(0x50, cw2)
		w16(0x06, cw2)
		var k2: int = tile_class()
		w16(0x54, k2)
		var a2: int = rom16(0x8FA3B9 + k2) & r16(0x02)
		if a2 == 0:
			return -1
		var code2 := -1
		var bits: Array = [[0x04, 2], [0x02, 8], [0x08, 9]] if east else [[0x40, 6], [0x80, 0x0B], [0x20, 0x0A]]
		for bc in bits:
			if (a2 & int(bc[0])) != 0:
				code2 = int(bc[1])
				break
		if code2 < 0:
			return -1
		w16(0x56, (r16(0x56) + (2 if east else -2)) & 0xFFFF)
		w16(0x66, (r16(0x66) + (1 if east else -1)) & 0xFFFF)
		return code2
	_stop("8F:9E74 direction %02X" % d)
	return -1


## a side cell of the N/S probe: the class of W($7F:W($7F:cell+side)+4); `first` tests $8F:A3A9 and keeps the masked
## value in dp $02 (8F:9F57..9F60), else $8F:A3C9 against dp $02 (8F:9F74..9F7A)
func _probe_side(cell: int, side: int, mask: int, first: bool) -> bool:
	var cw: int = bus16(0x7F0000 + ((cell + side) & 0xFFFF)) if side > 0 else bus16(0x7EFFFE + cell)
	w16(0x50, r16(0x10000 + ((cw + 4) & 0xFFFF)))
	var k: int = tile_class()
	if first:
		var v: int = rom16(0x8FA3A9 + k) & mask
		if v == 0:
			return false
		w16(0x02, v)
		return true
	return (rom16(0x8FA3C9 + k) & mask) != 0


## 90:9DED: the walk class of the record word dp $50 for the entity dp $4C on layer dp $44 (0 = open, $0F = solid).
## The same logic as entity/movement.gd's tile_shape_index / _class_shape, over the scene's own memory. Bit $0100
## is the door ladder: the word EOR $0300, then $0600, then $0200 over bits $0F00 (90:9DFC) picks the rung whose
## slot rule makes the door solid (below the boy's slot, the dog's slot, at or above the boy's slot); a word past
## the ladder takes the class arm with the ladder's word.
func tile_class() -> int:
	var aa: int = r16(0x50)
	if (aa & 0x0100) != 0:
		var shut := false
		var dc: int = aa ^ 0x0300
		if (dc & 0x0F00) == 0:
			shut = r16(0x4C) < PLAYER_A
		else:
			dc ^= 0x0600
			if (dc & 0x0F00) == 0:
				shut = r16(0x4C) == PLAYER_B
			else:
				dc ^= 0x0200
				if (dc & 0x0F00) != 0:
					return _class_of(dc)
				shut = r16(0x4C) >= PLAYER_A
		if shut:
			return 0x0F
		aa = r16(0x50)
	return _class_of(aa)


## 90:9E27: the class arm. Bit $0040 (90:9E49): the word XOR the layer word dp $44 over bits $0030, a mismatch is
## class 0, a match the record word's low nibble. Otherwise the word less dp $44 over bits $0030; a nonzero
## result is the other layer (90:9E58): bit $20 without $10, or a layer word without $40, is solid; bit $10
## alone reads the $2000 class table (90:9E78) or is solid. A zero result: the table class or the low nibble.
func _class_of(aa: int) -> int:
	var wc: int = r16(0x44)
	if (aa & 0x0040) != 0:
		if ((aa ^ wc) & 0x0030) != 0:
			return 0
		return r16(0x50) & 0x000F
	var t: int = int(sub16(aa, wc, 1)[0]) & 0x0030
	if t != 0:
		if (t & 0x0020) != 0:
			if (t & 0x0010) == 0 or (wc & 0x0040) == 0:
				return 0x0F
		else:
			if (r16(0x50) & 0x2000) == 0:
				return 0x0F
			return rom16(0x909E78 + ((r16(0x50) & 0x000F) << 1))
	var tw: int = r16(0x50)
	if (tw & 0x2000) == 0:
		return tw & 0x000F
	return rom16(0x909E78 + ((tw & 0x000F) << 1))


func layer_from(aa: int) -> void:                # 8F:A8C5
	if (aa & 0x2040) == 0:
		w16(0x44, aa & 0x0030)
	elif (aa & 0x0040) == 0:
		w16(0x44, (aa & 0x0030) | 0x0040)
	else:
		w16(0x44, r16(0x44) & ~0x0040 & 0xFFFF)


## 90:80CE: the entity's object script from the C4 record `rec`, run to its first tick end. The cursor is dp $5D..$5F;
## each byte is an opcode (bit 7: the tick-ending one) dispatched through the handler table $90:8000. The handlers
## the scene change meets are transcribed (object_op); any other stops by name.
func object_script_start(yy: int, rec: int) -> void:
	obj_record_init(yy, rec)
	w16(yy + 0x0E, (r16(yy + 0x0E) + 1) & 0xFFFF)
	w16(0x5D, r16(yy + 0))
	w8(0x5F, r8(yy + 2))
	var b: int = bus8(_cursor())
	w16(0x5D, (r16(0x5D) + 1) & 0xFFFF)
	while (b & 0x80) == 0:
		if not object_op(yy, b & 0x7F):
			return
		b = bus8(_cursor())
		w8(0x5D, (r8(0x5D) + 1) & 0xFF)
		if r8(0x5D) == 0:
			w8(0x5E, (r8(0x5E) + 1) & 0xFF)
	if not object_op(yy, b & 0x7F):
		return
	var t: int = (r8(yy + 5) - 1) & 0xFF                # 90:8100 DEC $05,X (8-bit)
	w8(yy + 5, t)
	if t == 0:
		w8(yy + 5, 0x01)
		w16(yy + 0, r16(0x5D))


func _cursor() -> int:
	return r8(0x5D) | (r8(0x5E) << 8) | (r8(0x5F) << 16)


func object_op(yy: int, op: int) -> bool:
	if op >= 0x01 and op <= 0x1E:                # 90:8371: tick end after op frames, cursor saved
		w8(yy + 5, op)
		w8(yy + 0, r8(0x5D))
		w8(yy + 1, r8(0x5E))
	elif op >= 0x22 and op <= 0x2B:              # 90:841D: frame selector op + $A9, frame word
		w8(yy + 8, op + 0xA9)
		w16(yy + 6, bus16(_cursor()))
		w16(0x5D, (r16(0x5D) + 2) & 0xFFFF)
	elif op == 0x2C:                             # 90:8434: byte to +$09, word to +$0A
		w8(yy + 9, bus8(_cursor()))
		w16(0x5D, (r16(0x5D) + 1) & 0xFFFF)
		w16(yy + 0x0A, bus16(_cursor()))
		w16(0x5D, (r16(0x5D) + 2) & 0xFFFF)
	elif op == 0x52:                             # 90:8458: motion and frame fields reset
		w16(yy + 0x82, 0)
		if (r16(yy + 0x16) & 0x0010) != 0:
			w16(yy + 0x2E, 0)
			w16(yy + 0x14, r16(yy + 0x14) & 0xFDFF)
		w16(yy + 0x16, 0)
		w16(yy + 0x42, 0)
		w16(yy + 0x44, 0xFFF0)
		w16(yy + 0x06, 0)
		w16(yy + 0x08, 0)
		w16(yy + 0x0A, 0)
	elif op == 0x41:                             # 90:86AE: the cell's bit $2000 starts 8F:AD02
		if (r16(yy + 0x3C) & 0x2000) != 0:
			w16(0x02, 0)
			w16(0x04, r16(yy + 0x22))
			walk_step()                          # 8F:AD02
			if stopped != "":
				return false
	elif op == 0x53:                             # 90:83B1: the object's state word +$12 (port-104)
		if r16(yy + 0x88) != 0:
			_stop("90:83B8 (object thread +$88) is not transcribed")
			return false
		var state: int = r16(yy + 0x12)
		if (state & 0x0100) != 0:                # 90:8412: the script restarts at +$03
			w16(yy + 0, r16(yy + 3))
			w16(0x5D, r16(yy + 3))
		elif (state & 0x0200) != 0:              # 90:8406: the flag word takes bit 0
			w16(yy + 0x10, r16(yy + 0x10) | 0x0001)
		elif r16(yy + 0x2A) == 0:
			_stop("90:83D8 (object release) is not transcribed")
			return false
		else:                                    # 90:83FA: flag bit $40 cleared
			w16(yy + 0x10, r16(yy + 0x10) & 0xFFBF)
	else:
		_stop("object-script opcode %02X at %06X is not transcribed" % [op, _cursor()])
		return false
	return true


# ---- 8C:D27E: the zone thread -----------------------------------------------------------------------------------------
func zone_thread_start() -> void:
	var fill: int = rom8(0x808000)                # 80:8D81: fixed-source DMA fill of the variable page $2834 (200 B)
	for k in range(0xC8):
		w8(0x2834 + k, fill)
	w16(0x23D3, 0)
	w16(0x2461, 0)
	for cell in [0x2393, 0x23A7, 0x23A9, 0x23AB]:
		w16(cell, 0x0001)
	var xx: int = (r16(0x0ADB) & 0xFF) * 5         # $4202/$4203 = scene x 5: the 5-byte zone-thread directory entry
	w16(0x26, rom16(0x93801B + xx))
	w16(0x27, rom16(0x93801C + xx))
	var slot: int = slot_alloc()                 # 8C:D2FD
	w16(slot + 0x0D, r16(0x0F44))
	queue_append(slot)                           # 8C:D26B


## 8C:D2FD: the first free VM slot ($28FC + n x $4F, state word +3 = 0) takes the thread at (dp $26 word, $28 byte)
## (the law of native/engine/vm/vm.gd slot_alloc_dp, over this image)
func slot_alloc() -> int:
	var xx := 0x28FC
	while r16(xx + 3) != 0:
		xx += 0x4F
		if xx >= 0x2F28:
			_stop("no free VM slot")
			return 0
	var w: int = r16(0x26)
	var c1: int = (w >> 15) & 1
	var b8: int = r8(0x28)
	var rl: int = ((b8 << 1) | c1) & 0xFF
	var c2: int = (b8 >> 7) & 1
	w8(xx + 2, (rl + 0x93 + c2) & 0xFF)
	w16(xx, (((w << 1) & 0xFFFF) >> 1) | 0x8000)
	w16(xx + 3, 2)
	w16(xx + 5, 0)
	w16(xx + 9, 0)
	w16(xx + 0x0B, 0)
	w16(xx + 0x0D, 0)
	for i in range(10):
		w16(xx + 0x0F + 2 * i, r16(0x0E82 + 2 * i))
	for i in range(10):
		w16(0x0E82 + 2 * i, 0)
	for o in range(0x23, 0x4F, 2):
		w16(xx + o, 0)
	return xx


func queue_append(slot: int) -> void:            # 8C:D26B
	var q: int = r16(0x86)
	w16(0x2F28 + q, slot)
	q += 2
	w16(0x2F28 + q, 0)
	w16(0x86, q)


# ---- 90:8E95: the zone loader (scene_zone.gd) ------------------------------------------------------------------------
func zone_load() -> void:
	zone_images_of(r16(0x0ADB))
	ZoneLoader.new(self).zone_load()


## the zone's decoded images: port-027's importer outputs when the gen root lists the zone, else empty, and the
## decompressor and the table rows then decode the zone block's streams from the ROM at run time (port-104)
func zone_images_of(zone: int) -> void:
	var zi: Dictionary = zone_images.get(zone, {})
	zone_grid = zi.get("grid", PackedByteArray())
	zone_table = zi.get("table", PackedByteArray())
	zone_alpha = zi.get("alpha", PackedByteArray())
	zone_gamma = zi.get("gamma", PackedByteArray())


var zone_grid := PackedByteArray()      # the decoded grid ($7F:0000..$0FAA), port-027's importer
var zone_table := PackedByteArray()     # the record table rows ($7F:$0FAA..), port-027's importer
var zone_alpha := PackedByteArray()     # the ALPHA stream's format-3 output (the tile list words)
var zone_gamma := PackedByteArray()     # the GAMMA stream's format-3 output (the record payload)


## 8C:9C22: the decompressor dispatch on the stream header byte at [$36]: format 3 (LZ with the 4 KiB window ring at
## $7F:A000) or format 7 (the grid). The outputs come from port-027's importer decode; the ring holds the output in
## write order (8C:9CBD/9CBF and 8C:9D7D/9D7F store each output byte to [$02] and to the ring [$08], $08 wrapping at
## $B000), and the format-7 path's identity init of the record area (8C:9F18..9F2D) runs as transcribed.
func decompress() -> void:
	var src: int = r8(0x36) | (r8(0x37) << 8) | (r8(0x38) << 16)
	var fmt: int = bus8(src)
	w16(0x34, bus16((src & 0xFF0000) | ((src + 1) & 0xFFFF)))
	if fmt == 3:
		var dest: int = r8(0x3A) | (r8(0x3B) << 8) | (r8(0x3C) << 16)
		var out: PackedByteArray = zone_alpha if dest == 0x7FC300 else zone_gamma
		if out.is_empty():                       # a zone without imported images: the stream from the ROM
			out = ZoneLoader.fmt3_decode(func(k: int) -> int: return rom8(0xC00000 | (((src & 0x3FFFFF) + k) & 0x3FFFFF)))
			if out.is_empty():
				_stop("format-3 stream at %06X refused by the decoder" % src)
				return
			if dest == 0x7FC300:
				zone_alpha = out
			else:
				zone_gamma = out
		w16(0x2C, r16(0x38))
		w16(0x2A, (r16(0x36) + 3) & 0xFFFF)
		w16(0x02, r16(0x3A))
		w16(0x04, r16(0x3C))
		for k in range(out.size()):
			bus_w8((dest & 0xFF0000) | ((dest + k) & 0xFFFF), out[k])
			ram[0x1A000 + (k & 0x0FFF)] = out[k]
		w16(0x02, (r16(0x3A) + out.size()) & 0xFFFF)
		w16(0x08, 0xA000 + (out.size() & 0x0FFF))
		w16(0x0C, 0xB000)
	elif fmt == 7:
		w16(0x36, (r16(0x36) + 3) & 0xFFFF)
		var base: int = r16(0x0FAA)
		w16(0x26, base)
		w16(0x12, base)
		w16(0x06, base)
		var groups: int = (r16(0x0FAC) >> 3) + 1
		var v: int = base
		for g in range(groups):
			var o: int = (base + 8 * g) & 0xFFFF
			for k in range(4):
				w16(0x10000 + o + 2 * k, v)
			v = (v + 8) & 0xFFFF
		if zone_grid.is_empty():                 # a zone without imported images: the grid stream from the ROM
			var at: int = (src + 3) & 0xFFFF
			zone_grid = ZoneLoader.fmt7_decode(func(k: int) -> int: return rom8((src & 0xFF0000) | ((at + k) & 0xFFFF)),
					base, r16(0x0F48), r16(0x0FAC) >> 3, r16(0x0FC6))
			if zone_grid.size() != base:
				_stop("format-7 stream at %06X refused by the decoder" % src)
				return
		for k in range(zone_grid.size()):
			ram[0x10000 + k] = zone_grid[k]
	elif fmt == 0:
		# port-112: 8C:9C46, a stored stream: (length + 1) / 2 words copied as they are from the header's end to
		# [$3A] (the escape flight's terrain colours); dp $36 steps past the header within its bank
		var words: int = ((r16(0x34) + 1) & 0xFFFF) >> 1
		w16(0x36, (r16(0x36) + 3) & 0xFFFF)
		var from: int = (r8(0x38) << 16) | r16(0x36)
		var dest0: int = r8(0x3A) | (r8(0x3B) << 8) | (r8(0x3C) << 16)
		for k in range(words * 2):
			bus_w8((dest0 + k) & 0xFFFFFF, bus8((from + k) & 0xFFFFFF))
	else:
		_stop("decompressor format %d at %06X is not transcribed" % [fmt, src])


## 8C:CC4F: one tile of the zone's tile set to VRAM at dp $2E. The VRAM words are presentation (an event); the
## decoder's own cells are logic state the rest of the frame keeps: the stream pointer dp $12 (3 x t into $EF:0000),
## dp $14, and for a scheme-A stream (header bit 7) its state machine (8C:CD83..8C:D000) with the control-bit
## reader dp $0E/$10, the nibble reader dp $06/$0A/$0C, the last word dp $08 and the word countdown dp $04.
## It leaves dp $2E = dest | $0100.
func tile_load(t: int) -> void:
	events.append(["tile_load", [t, r16(0x2E)]])
	if Rows.on and Rows.tiles:
		# port-106: the provider decodes the tile from the ROM to VRAM at dp $2E (and its second half at | $0100)
		var dest := PackedByteArray([r16(0x2E) & 0xFF, r16(0x2E) >> 8])
		Rows.event("tile_load", 0x8CCC4F, t, dest)
	w16(0x14, t)
	var p: int = (t * 3) & 0xFFFF
	w16(0x12, rom16(0xEF0000 + p))
	var bank: int = rom8(0xEF0002 + p)
	w8(0x14, bank)
	var h: int = bus8((bank << 16) | r16(0x12))
	if (h & 0x80) != 0:
		_tile_scheme_a(bank, h)
	w16(0x2E, r16(0x2E) | 0x0100)


func _tile_scheme_a(bank: int, h: int) -> void:
	w16(0x06, (r16(0x12) + 1) & 0xFFFF)
	var yy: int = ((h & 0x7F) + r16(0x12)) & 0xFFFF
	w16(0x04, 0x001F)
	w16(0x08, 0)
	w16(0x0C, 0)
	w16(0x10, 0)
	var guard := 0
	while guard < 4096:
		guard += 1
		var t10: int = (r8(0x10) - 1) & 0xFF                 # 8C:CD9D: the control-bit reader
		w8(0x10, t10)
		if (t10 & 0x80) != 0:
			w8(0x10, 0x07)
			w8(0x0E, bus8((bank << 16) | yy))
			yy = (yy + 1) & 0xFFFF
		var cb: int = (r8(0x0E) >> 7) & 1
		w8(0x0E, (r8(0x0E) << 1) & 0xFF)
		var words := 1
		if cb == 0:                                          # a literal word from the control stream
			w16(0x08, bus16((bank << 16) | yy))
			yy = (yy + 2) & 0xFFFF
		else:                                                # a nibble selects one of 16 word forms
			var nib: int
			if r8(0x0C) != 0:
				w8(0x0C, 0)
				nib = r8(0x0A) & 0x0F
			else:
				w8(0x0C, 1)
				var nb: int = bus8((bank << 16) | r16(0x06))
				w8(0x06, (r8(0x06) + 1) & 0xFF)
				if r8(0x06) == 0:
					w8(0x07, (r8(0x07) + 1) & 0xFF)
				w8(0x0A, nb)
				nib = nb >> 4
			match nib:
				0x0: w16(0x08, 0)
				0x1: w16(0x08, 0x00FF)
				0x2: w16(0x08, 0xFF00)
				0x3: w16(0x08, 0xFFFF)
				0x4:
					w16(0x08, bus8((bank << 16) | yy))
					yy = (yy + 1) & 0xFFFF
				0x5:
					w16(0x08, bus8((bank << 16) | yy) | 0xFF00)
					yy = (yy + 1) & 0xFFFF
				0x6:
					w16(0x08, bus8((bank << 16) | yy) << 8)
					yy = (yy + 1) & 0xFFFF
				0x7:
					w16(0x08, (bus8((bank << 16) | yy) << 8) | 0x00FF)
					yy = (yy + 1) & 0xFFFF
				0x8:
					var b8: int = bus8((bank << 16) | yy)
					yy = (yy + 1) & 0xFFFF
					w8(0x08, b8)
					w8(0x09, b8)
				0x9: words = 1
				0xA: words = 2
				0xB: words = 3
				0xC:                                         # 8C:CF29: a run of nibble + 4 copies of dp $08
					var n: int
					if r8(0x0C) != 0:
						w8(0x0C, 0)
						n = r8(0x0A) & 0x0F
					else:
						w8(0x0C, 1)
						var nb2: int = bus8((bank << 16) | r16(0x06))
						w8(0x06, (r8(0x06) + 1) & 0xFF)
						if r8(0x06) == 0:
							w8(0x07, (r8(0x07) + 1) & 0xFF)
						w8(0x0A, nb2)
						n = nb2 >> 4
					w8(0x14, n + 4)
					var left: int = (r8(0x04) - r8(0x14)) & 0xFF
					if (left & 0x80) == 0:
						w8(0x04, left)
						continue
					if not _tile_half_end():
						return
					continue
				0xD:
					w8(0x09, bus8((bank << 16) | yy))
					yy = (yy + 1) & 0xFFFF
				0xE:
					w8(0x08, bus8((bank << 16) | yy))
					yy = (yy + 1) & 0xFFFF
				0xF:
					var b9: int = bus8((bank << 16) | yy)
					yy = (yy + 1) & 0xFFFF
					w8(0x08, b9)
					w8(0x09, b9 ^ 0xFF)
		var c4: int = (r8(0x04) - words) & 0xFF
		w8(0x04, c4)
		if (c4 & 0x80) != 0:
			if not _tile_half_end():
				return
	_stop("8C:CD83 scheme-A stream did not end")


## 8C:CDC2 / 8C:CEA7 / 8C:CFA7: the end of 32 words; the first half continues at dest | $0100, the second ends
func _tile_half_end() -> bool:
	if (r16(0x2E) & 0x0100) != 0:
		return false
	w16(0x2E, r16(0x2E) | 0x0100)
	w16(0x04, 0x001F)
	return true


func call_919795() -> void:                      # 91:9795: two record tables cleared
	var xx := 0x3364
	while xx != 0x3564:
		w16(xx + 0x14, 0)
		xx += 0x40
	xx = 0x3564
	while xx != 0x3914:
		w16(xx + 0x14, 0)
		xx += 0x76


func pool_boot() -> void:                        # 8F:B1DA: the entity pool and the list heads
	w16(0x1076, 0x0002)
	w16(0x1072, 0x0002)
	w16(0x1074, 0)
	w16(0x3DDF, 0x4F37)
	w16(0x4F95, 0x4E89)
	w16(0x4EE7, 0)
	w16(0x3DE1, 0)
	w16(0x4E59, 0)
	w16(0x4E0B, 0)
	w16(0x3DE3, 0x3DE5)
	var aa := 0x3DE5
	for k in range(0x1D):
		var xx: int = aa
		aa = (aa + 0x8E) & 0xFFFF
		w16(xx + 0x5E, aa)
		w16(xx + 0x10, 0)
	aa = 0x0059
	w16(0x3BC7, aa)
	var xx2 := 0
	for k in range(4):
		xx2 = aa
		aa = (aa + 0x59) & 0xFFFF
		w16(xx2 + 0x3BC9, aa)
		w16(xx2 + 0x3C14, 0)
	xx2 = aa
	w16(xx2 + 0x3BC9, 0xFFFF)
	w16(xx2 + 0x3C14, 0)


## 80:8E99: the sprite lists reset (fixed-source fills, the two linked lists), then the frame work body 80:8F8B
func call_808E99() -> void:
	w16(0xD9, 0)
	var f1: int = rom8(0x808DB1)
	for k in range(0x100):
		w8(0x95AE + k, f1)
	for k in range(0xC0):
		w8(0xAABC + k, f1)
	var f2: int = rom8(0x808DB2)
	for k in range(0x220):
		w8(0xAC42 + k, f2)
	w16(0x143A, 0)
	events.append(["oam_fill", [f2, 0x220]])
	if Rows.on:
		Rows.oam_clear()                         # port-051: 80:8F11 (the PPU table cleared after the shadow)
	for cell in [0xDB, 0xDD, 0xD9, 0xD3]:
		w16(cell, 0)
	w16(0xD5, 0xFFFF)
	w8(0xD7, 0x40)
	var xx := 0x80
	var yy := 0
	while yy != 0x81:
		w8(0x9730 + yy, xx)
		w8(0x96AE + xx, yy)
		xx = yy
		yy += 1
	while yy != 0x82:
		w8(0x9730 + yy, yy)
		w8(0x96AE + yy, yy)
		yy += 1
	xx = 0x60
	yy = 0
	while yy != 0x61:
		w8(0xABDE + yy, xx)
		w8(0xAB7C + xx, yy)
		xx = yy
		yy += 1
	while yy != 0x62:
		w8(0xABDE + yy, yy)
		w8(0xAB7C + yy, yy)
		yy += 1
	frame_lists()


func frame_lists() -> void:                      # 80:8F8B
	for cell in [0xCB, 0xCD, 0xCF, 0xD1]:
		w16(cell, 0)
	if r8(0x972F) != 0x81 or r8(0xABDD) != 0x61:
		todo("80:8F8B list walk")
		return
	w8(0x972F, 0x81)
	w8(0x97B1, 0x81)
	w8(0xABDD, 0x61)
	w8(0xAC3F, 0x61)
	w8(0xD8, 0x96)


## 8C:AED7: the HUD layer's state and its uploads (VRAM/CGRAM are events)
func call_8CAED7() -> void:
	w16(0x0B2F, 0)
	w16(0x0B31, 0)
	w16(0x0B2B, 0)
	var hi := [0xA000, 0xA500, 0xAA00, 0xAF00, 0xB400, 0xB900, 0xBE00, 0xC300]
	var lo := [0x0C00, 0x0E80, 0x1100, 0x1380, 0x1600, 0x1880, 0x1B00, 0x1D80]
	var cells := [0x0365, 0x0391, 0x03BD, 0x03F5, 0x0421, 0x044D, 0x0485, 0x04B1]
	for k in range(8):
		w16(cells[k], hi[k])
	for k in range(8):
		w16(cells[k] + 2, lo[k])
	for k in range(8):
		w16(cells[k] + 0x12, 0)
	events.append(["vram_fill", [0x1FF8, 0x8CAFD9]])
	events.append(["vram_fill", [0x1FF0, 0x8CAFDB]])
	w16(0x26, 0x24E4)
	w16(0x28, 0x00C4)
	w16(0x2E, 0x0000)
	zl().cgram_upload(0x0008)
	var xx: int = r16(0x0B17)
	w16(0x26, rom16(0x8CB03B + xx))
	w16(0x28, 0x00C4)
	w16(0x2E, 0x0004)
	zl().cgram_upload(0x0008)
	xx = r16(0x0B17)
	w16(0x26, rom16(0x8CB025 + xx))
	w16(0x2E, 0x0B80)
	zl().vram_upload(0x00A0)
	xx = r16(0x0B17)
	w16(0x26, add16(rom16(0x8CB025 + xx), 0x0060, 0)[0])
	w16(0x2E, 0x1F40)
	zl().vram_upload(0x0010)
	w16(0x02, 0)
	w16(0x04, 0)
	w16(0x06, 0x0020)
	w16(0x08, 0x0020)
	map_fill(0x0FFF)                             # 8C:B3B2
	map_upload()                                 # 8C:B397


## 8C:B3C3..B415: the map staging $7F:C800.. filled through the PPU multiplier (presentation); dp $0A is the start
func map_fill(word: int) -> void:
	var prod: int = (r16(0x04) & 0xFF) * 0x20
	w16(0x0A, add16(r16(0x02), prod, 0)[0])
	events.append(["map_fill", [word, r16(0x0A), r16(0x06), r16(0x08)]])


func map_upload() -> void:                       # 8C:B397
	w16(0x26, 0xC800)
	w16(0x28, 0x007F)
	w16(0x2E, 0x0800)
	zl().vram_upload(0x0700)


func zl():
	return ZoneLoader.new(self)


## 8F:8979: the HUD's per-player state ($0B29 flag bits, the HUD columns $051D/$0561) and its map rows. The map rows
## (the gauge staging $7E:3A3E/$3A7E, the numeral rows at [entity+$8E]+$28) are presentation staging: uploaded by
## 80:8650 while the screen is off. Their cells are written as the code writes them.
func call_8F8979() -> void:
	if (r16(0x0B29) & 0x0001) == 0:
		hud_off()                                # 8F:8A20
		return
	var was: int = r16(0x0B29)
	if (r16(0x2261) & 0x0002) != 0:              # 8F:8992: player A's bar hidden
		w16(0x0B29, was | 0x0004)
		if (was & 0x0004) == 0:
			w16(0x0561, 0x000B)
			w16(0x0B29, r16(0x0B29) & ~0x0002 & 0xFFFF)
	else:
		w16(0x0561, 0x0013)
		w16(0x0B29, was & ~0x0004 & 0xFFFF)
		if (was & 0x0004) != 0:                  # 8F:89B6
			w16(0x0B29, r16(0x0B29) & ~0x0002 & 0xFFFF)
	was = r16(0x0B29)
	if (r16(0x2261) & 0x0001) != 0:              # 8F:89C4: player B's bar hidden
		w16(0x0B29, was | 0x0008)
		if (was & 0x0008) == 0:
			w16(0x0B29, r16(0x0B29) & ~0x0002 & 0xFFFF)
			w16(0x051D, 0x000B)
	else:
		w16(0x051D, 0x0003)
		w16(0x0B29, was & ~0x0008 & 0xFFFF)
		if (was & 0x0008) != 0:                  # 8F:89E8
			w16(0x0B29, r16(0x0B29) & ~0x0002 & 0xFFFF)
	was = r16(0x0B29)
	w16(0x0B29, was | 0x0002)
	if (was & 0x0002) == 0:
		hud_frame()                              # 8F:87D4
		if stopped != "":
			return
	var yy: int = r16(0x0F40)
	if yy != 0 and (r16(0x2261) & 0x0002) == 0:
		hud_gauge(yy)                            # 8F:8A48
	yy = r16(0x0F42)
	if yy != 0 and (r16(0x2261) & 0x0001) == 0:
		hud_gauge(yy)


## 8F:8A20: the bars went away (bit 0 of $0B29 clear): when they were drawn (bit 1), clear bit 1 and blank the bars'
## map rectangle (the same fill as 8F:87D4's first step), then upload the map buffer
func hud_off() -> void:
	var was: int = r16(0x0B29)
	if (was & 0x0002) == 0:
		return
	w16(0x0B29, was & ~0x0002 & 0xFFFF)
	w16(0x02, 0x0003)
	w16(0x04, 0x0018)
	w16(0x06, 0x001C)
	w16(0x08, 0x0004)
	map_fill(0x23FF)                             # 8C:B3AD
	map_upload()                                 # 8C:B397


func hud_frame() -> void:                        # 8F:87D4
	w16(0x02, 0x0003)
	w16(0x04, 0x0018)
	w16(0x06, 0x001C)
	w16(0x08, 0x0004)
	map_fill(0x23FF)                             # 8C:B3AD
	map_upload()                                 # 8C:B397
	for side in [[0x0F40, 0x0002, 0x0004, 0x051D, 0x3A3E], [0x0F42, 0x0001, 0x0008, 0x0561, 0x3A7E]]:
		if r16(side[0]) == 0 or (r16(0x2261) & side[1]) != 0 or (r16(0x0B29) & side[2]) != 0:
			_stop("8F:87F9 (HUD side skipped) is not transcribed")
			return
		var col: int = r16(side[3])
		for k in range(3):
			w16(0x2E, (col + 0x0B20 + 0x20 * k) & 0xFFFF)
			w16(0x26, 0x8000 + 0x14 * k)
			w16(0x28, 0x008F)
			zl().vram_upload(0x0014)
		for k in range(8):
			w16(side[4] + 2 * k, 0x2BFF)
		w16(0x2E, (col + 0x0B41) & 0xFFFF)
		w16(0x26, side[4])
		w16(0x28, 0x007E)
		zl().vram_upload(0x0010)
		wait_frame()                             # 80:858C
	if (r16(0x0B29) & 0x0004) == 0 and r16(0x0F40) != 0:
		hud_numbers(r16(0x0F40))                 # 8F:911A
	if (r16(0x0B29) & 0x0008) == 0 and r16(0x0F42) != 0:
		hud_numbers(r16(0x0F42))
	w16(0x0B29, r16(0x0B29) | 0x0002)


## 80:870C: A in decimal digits at dp $02.. (most significant first), $FF after them; returns the digit count
func digits(v: int) -> int:
	var n := 1
	if v >= 10:
		n += 1
		if v >= 100:
			n += 1
			if v >= 1000:
				_stop("80:8726 (four digits) is not transcribed")
				return 0
	w8(0x02 + n, 0xFF)
	var q: int = v
	var k: int = n - 1
	while k >= 0:
		var r: int = q % 10
		q = int(q / 10)
		w8(0x02 + k, r)
		k -= 1
	hw_q = q
	return n


func hud_numbers(ent: int) -> void:              # 8F:911A: the numeral row at [ent+$8E]+$28
	if ent == PLAYER_A:
		if (r16(0x2261) & 0x0002) != 0:
			return
	elif (r16(0x2261) & 0x0001) != 0:
		return
	if (r16(0x0B29) & 0x0001) == 0:
		return
	var rec: int = r16(ent + 0x8E)
	w16(0x0E, rec)
	var prod: int = (r16(rec + 2) & 0xFF) * 0x20
	var sum: Array = add16(r16(rec + 0), prod, 0)
	var aa: int = int(add16(sum[0], 0x0800, sum[1])[0])
	w16(0x2E, (aa + 2) & 0xFFFF)
	var yy: int = int(add16(r16(0x0E), 0x0028, 0)[0])
	w16(0x26, yy)
	for o in [0, 2, 0x0A, 0x0C]:
		w16(yy + o, 0x2BE9)
	var n: int = digits(r16(ent + 0x2A))
	w16(0x14, n)
	var diff: Array = sub16(r16(0x26), r16(0x14), 1)
	aa = int(sub16(diff[0], r16(0x14), diff[1])[0])
	sum = add16(aa, 0x0006, 0)
	var row: Array = _numeral_row(sum[0], 0x2BF8, sum[1])
	var d: int = bus16(0x8E000F + r16(ent + 0x60))     # 8E:000F+X below $8000: the low-WRAM mirror
	digits(d)
	yy = int(_numeral_row(row[0], -1, row[1])[0])
	w16(0x28, 0)
	zl().vram_upload(r16(0x0E) & 0 | 0x000E)


## the digit loop 8F:9193..91AF / 8F:91C3..91D6: digit + $2BEC (+ the carry the caller's last add left, ADC without
## CLC) per word, the terminator word (or none) after; returns [the next row word, the carry out]
func _numeral_row(yy: int, term: int, carry_in: int) -> Array:
	var xx := 0
	var carry := carry_in
	while true:
		var v: int = r8(0x02 + xx)
		if (v & 0x80) != 0:
			if term >= 0:
				w16(yy, term)
				yy += 2
			return [yy, carry]
		var sum: Array = add16(v, 0x2BEC, carry)
		w16(yy, sum[0])
		carry = sum[1]
		yy += 2
		xx += 1
	return [yy, carry]


func hud_gauge(ent: int) -> void:                # 8F:8A48: the gauge row at [[ent+$8E]+4]
	w16(0x4C, ent)
	if ent == PLAYER_A and r16(0x70) != r16(ent + 0x2A):
		w16(0x1A, r16(ent + 0x2A))
		if r16(0x1A) <= 0x32:
			var lim: int = bus16(0x7E000F + r16(ent + 0x60)) >> 2
			if lim == r16(0x1A) or lim > r16(0x1A):
				_stop("8F:8A76 (gauge redraw) is not transcribed")
				return
	var xx: int = r16(r16(ent + 0x8E) + 4)
	for o in [0, 4, 6, 8, 0x0E]:
		w16(xx + o, 0x2BE9)
	w16(xx + 2, 0x2BF6)
	w16(xx + 0x0C, 0x2BF7)
	var aa: int = r16(ent + 0x2E)
	var yy: int = xx
	var blank := false
	if aa == 0x0400:
		var cell: int = 0x0B4D if ent == PLAYER_A else 0x0B4F
		var t: int = (r16(cell) - 1) & 0xFFFF
		if (t & 0x8000) != 0:
			blank = true

		else:
			w16(cell, t)
			if t != 0x000E:                      # 8F:8B13 / 8F:8B23: the countdown runs, no redraw
				return
			aa = 0x0064
	elif ((aa - 0x0400) & 0x8000) != 0:          # 8F:8AE7 BMI after CMP #$0400
		var m: int = ((aa >> 2) & 0xFFFF) | 0x6400
		var prod: int = (m & 0xFF) * ((m >> 8) & 0xFF)
		aa = (prod & 0xFF00) >> 8
	else:
		_stop("8F:8BC4 (gauge above $400) is not transcribed")
		return
	if blank:
		for k in range(8):
			w16(xx + 2 * k, 0x2BFF)
	else:
		if aa == 0:                              # 8F:8B4C (port-157): an empty gauge restarts its countdown at $0F
			w16(0x0B4D if r16(0x4C) == PLAYER_A else 0x0B4F, 0x000F)
		var n: int = digits(aa)
		var k: int = n - 1
		var slots := [0x0A, 0x08, 0x06]
		for j in range(3):
			if k < 0:
				break
			w16(yy + slots[j], ((r8(0x02 + k) + 0x03EC) | 0x2800) & 0xFFFF)
			k -= 1
	w16(0x28, 0x007E)
	w16(0x26, yy)
	var col: int = r16(0x051D) if r16(0x4C) == PLAYER_A else r16(0x0561)
	w16(0x2E, (col + 0x0B41) & 0xFFFF)
	zl().vram_upload(0x0010)


## JSR ($8E79,X) at 90:92C7: the zone mode's setup (X = 2 x $241F)
func zone_mode(mode: int) -> void:
	if mode == 0:                                # 90:9A86
		w8(0x22FA, 0x10)
		w8(0x22FB, 0x10)
		w16(0x2417, 0)
		w16(0x2419, 0)
	elif mode == 2 or mode == 3:                 # 90:9B40 / 90:9B5D (port-043: the attract demo's zone)
		w16(0x14E6, mode - 1)                    # LDA #1 / #2, STA $14E6
		w8(0x22FA, 0x14 if mode == 2 else 0x0C)  # SEP #$20, LDA #$14 / #$0C, STA $7E22FA, $7E22FB
		w8(0x22FB, 0x14 if mode == 2 else 0x0C)
		w16(0x2417, 0)                           # REP #$20, STZ $2417, STZ $2419, RTS
		w16(0x2419, 0)
	else:
		todo("90:8E79 zone mode %d" % mode)
