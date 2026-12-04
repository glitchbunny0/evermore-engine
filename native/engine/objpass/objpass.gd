## objpass.gd — the object pass, object lifecycle, and object-script interpreter in readable native form.
## Game state keeps the original WRAM layout. The script bytes and all tables remain ROM data; opcode dispatch is
## table-driven. Animation, entity movement, and sound keep their landed legacy entry points behind declared seams.
extends "res://engine/objpass/anim.gd"

const RngStep = preload("res://engine/objpass/rng_step.gd")
const Sound = preload("res://engine/objpass/sound.gd")
const SpriteSys = preload("res://engine/sprites/system.gd")
const MapSys = preload("res://engine/mappass/system.gd")

const GRID := 0x7F0000
const SLOT := 0x004C
const SCRATCH := 0x0012
const SCRATCH2 := 0x0014
const PROBE_X := 0x0046
const PROBE_Y := 0x0048
const SCRIPT_PTR := 0x005D
const FRAME_CLOCK := 0x0100
const FRAME_RATE := 0x0F38
# the object lists: a head cell per list, and its node (the cell whose +$5E link is the head) for the list walks
const ACTIVE_HEAD := 0x3DDF
const INACTIVE_HEAD := 0x3DE1
const FREE_HEAD := 0x3DE3
const ACTIVE_NODE := 0x3D81
const INACTIVE_NODE := 0x3D83
const FREE_NODE := 0x3D85
const POOL_FIRST := 0x3DE5
const POOL_END := 0x4E89
const LEADER_SLOT := 0x0F44
const CAMERA_X := 0x0059
const CAMERA_Y := 0x005B
const SPAWN_CURSOR := 0x0EC0
const SPAWN_CLOCK := 0x6185
const SPAWN_WRAP := 0x6183
const SPAWN_FIRST := 0x5DC3
const ACTIVE_BUDGET := 0x1072
const ACTIVE_COUNT := 0x1074
const ACTIVE_TOTAL := 0x1076
const ACTIVITY_LEVEL := 0x1078
const IDLE_STAMP := 0x107A
const IDLE_TICKS := 0x107C
const IDLE_SECONDS := 0x107E
const AMBIENT_WAIT := 0x0E98
const SWEEP_WAIT := 0x0E9A
const SWEEP_CURSOR := 0x0EBE
const AMBIENT_X := 0x1455
const AMBIENT_Y := 0x1457
const AMBIENT_CLASS := 0x1459
const AMBIENT_ARMED := 0x145B
const AMBIENT_CELL := 0x145D
const GRID_WIDTH := 0x08EE
const GRID_HEIGHT := 0x08F0
const LEADER_GRID_X := 0x4F99
const LEADER_GRID_Y := 0x4F9A
const LEADER_X := 0x4F51
const LEADER_Y := 0x4F53
const LEADER_KIND := 0x4FAF
const BOY_RECORD := 0x0ABA
const DOG_RECORD := 0x2363
const LEVEL_CAP := 0x0B0B
const DAMAGE_SOUND := 0x0EBA
const PART_LISTS_FIRST := 0x58AF
const PART_LISTS_END := 0x5DC3
const PART_LIST_SIZE := 0x0082
const OBJ_PART_LIST := 0x0086
const PART_EASE_WEIGHTS := 0x8FCAAD    # port-172: 8F:C89A's word per remaining count, the distance's weight
const PART_SPEED_DECAYS := 0x8FC9E5    # port-172: 8F:C89A's word per remaining count, the speed's decay
const PART_ENTRY_SIZE := 0x000E
const EFFECT_FIRST := 0x6387
const EFFECT_END := 0x64E7
const EFFECT_CURSOR := 0x0EC4
const TASK_CURSOR := 0x0F36
const MAP_WORD := 0x003C
const OBJ_FLAGS := 0x0010
const OBJ_STATE := 0x0012
const OBJ_AUX := 0x0014
const OBJ_LINK := 0x005E
const OBJ_MAP_INDEX := 0x003A
const OBJ_HEALTH := 0x002A
const OBJ_DAMAGE := 0x0076
const OBJ_DEFINITION := 0x0060
const OBJ_PATH := 0x006A
const OBJ_TRACK := 0x006C
const OBJ_SPAWN_LINK := 0x008C
const OBJ_CURSOR := 0x0000
const PARTY_FIRST_SLOT := 0x4E89              # port-110: the party's slots start here (enemies sit below)
const PALETTE_RECORD_WORDS := 0x127A          # port-110: the palette cache's record word per line (byte offsets)
const SCENE_STATE := 0x143E                   # port-157: the pass's scene state (a fallen member's slot)
const PARTY_SECOND_CHANCE := 0x00AC           # port-157: a party member's second-chance word
const STATUS_EFFECT_WORDS := [0x0046, 0x004C, 0x0052, 0x0058]   # port-157: an object's status-effect words
const BOY_PALETTE_LINE := 0x000C
const DOG_PALETTE_LINE := 0x000E
const BOY_PALETTE_RECORD := 0x0A2F
const DOG_PALETTE_RECORD := 0x0A79
const PARTY_SLOT_A := 0x0F40                  # port-201: the party words naming the boy's / the dog's slot
const PARTY_SLOT_B := 0x0F42
const BOY_PALETTE_STAGE := 0x088A             # port-201: the staged colours of the boy's / the dog's line
const DOG_PALETTE_STAGE := 0x08AA
const STATUS_EFFECT_TABLE := 0x91AE13         # port-201: per status effect id: its end arm, +2 its palette bits
const STATUS_END_RUNNING := 0x15D4            # port-201: $FFFF while a status effect's end arm runs
const FIXED_LINE_A := 0x0006
const FIXED_LINE_B := 0x0004
const OBJ_BANK := 0x0002
const OBJ_RESTART := 0x0003
const OBJ_DURATION := 0x0005
const OBJ_TICKS := 0x000E
const OBJ_DIRECTION := 0x0022
const OBJ_WALK_LOW := 0x001E
const OBJ_WALK_HIGH := 0x0020
const OBJ_TIMER := 0x0036
const OBJ_TIMER_LOW := 0x0038

const FRAME_RATE_TABLE := 0x8FB041
const SET_REQUEST_TABLE := 0x8CBF91
const SET_MASK_TABLE := 0x8CBFB9
const BAZOOKA_RECORD_POINTERS := 0xC43ECE      # port-108: record $1A's pointers (by 7E:2349's low byte)
const RECORD_POINTERS := 0xC43EB4
const SECOND_RECORD_TABLE := 0x8F9433
const EFFECT_ARMS := 0x90D98A
const ANIM_SET_RECORDS := 0xC40000           # port-108: animation sets (script word, bank byte, selector bits)
const EFFECT_DIRECTION_OFFSETS := 0x90815B   # port-108: per direction, the offset of a bit-14 set's entry
const EFFECT_DIRECTION_OFFSETS_8 := 0x90816B # port-110: per direction, the offset of a bit-15 set's entry (8 ways)
const CAMERA_MODES := 0x908E6D
const SCRIPT_HANDLERS := 0x908000
const SOUND_IDS := 0x8C8700
const DIRECTION_TABLE := 0x808B25
const EFFECT_FRAME_ARM := 0x0014        # the bolt entry's arm index (90:D98A table: 90:DFCC)
const EFFECT_FALLING_ARM := 0x000E      # port-110: the falling path's arm index (90:D98A table: 90:DEBF)
const ATTACK_CLASS_ANY := 0x0040        # port-110: an attack class that meets every walk class (8F:B5A3)
const SINE_TABLE := 0x8088A3            # port-110: the circle's sine words (256 steps, 0 = +x)
const COSINE_TABLE := 0x808923          # port-110: the same a quarter turn on
const RELEASE_FREED := 0
const RELEASE_SLEPT := 1
const RELEASE_KEPT := 2

var fed: Dictionary = {}
var fed_used: Dictionary = {}
var absent_hit: Dictionary = {}
var m7_a := 0
var m7_w := 0
var m7_b := 0
var dividend := 0xFFFF
var quotient := 0
var dma_regs := PackedInt32Array()
var wmadd := 0
var draws: Array = []
var draw_i := 0
var rng_drawn := false
var rng_w0 := 0
var rng_state: Array = []
var rng_native: Dictionary = {}
var creation_condition := false      # 8F:B045's exit condition bit (its palette request's); the spawn returns it
var replay_named := false
var sound_replay := false

func _init() -> void:
	dma_regs.resize(0x80)

static func w16(value: int) -> int:
	return value & 0xFFFF

static func below(value: int, limit: int) -> bool:
	# "value is below limit" is the top bit of their 16-bit difference; overflow is ignored.
	return ((value - limit) & 0x8000) != 0

static func signed_byte(value: int) -> int:
	return value | 0xFF00 if value & 0x80 else value & 0xFF

func get8(cell: int) -> int:
	return rd8(WRAM + cell)

func get16(cell: int) -> int:
	return rd16(WRAM + cell)

func put8(cell: int, value: int) -> void:
	store(WRAM + cell, value, 1)

func put16(cell: int, value: int) -> void:
	store(WRAM + cell, value, 2)

func slot16(slot: int, field: int) -> int:
	return get16(slot + field)

func put_slot16(slot: int, field: int, value: int) -> void:
	put16(slot + field, value)

func bump16(cell: int, amount: int) -> int:
	var value := w16(get16(cell) + amount)
	put16(cell, value)
	return value

## An I/O port store at its original bus address (the bank the original's DB gave it): the io list gets the stored
## value and width; for the ports the picture provider follows (chain/rows.gd PORTS, the DMA registers) the row
## carries the same value and width. `row_pc` is the block the original store sits in (the row's pc field).
func port_store(bus: int, value: int, width: int, row_pc: int) -> void:
	if Rows.on:
		port_row(bus, value, width, row_pc)
	store(bus, value, width)

func port_row(bus: int, value: int, width: int, row_pc: int) -> void:
	var port := bus & 0xFFFF
	if port >= 0x4300 and port < 0x4380:
		Rows.dma[port - 0x4300] = value & 0xFF
		if width == 2 and port + 1 < 0x4380:
			Rows.dma[port + 1 - 0x4300] = (value >> 8) & 0xFF
		return
	if not Rows.PORTS.has(port):
		return
	Rows.pc = row_pc
	Rows.store_row(self, row_pc, port, "sta", value & 0xFFFF, 0, 0, 1 if width == 1 else 0, 0)

## The hardware divider (DB $80): dividend at $4204 (word), divisor at $4206 (byte); quotient $4214, remainder $4216.
func divide(dividend_value: int, divisor: int) -> void:
	port_store(0x804204, dividend_value, 2, 0)
	port_store(0x804206, divisor, 1, 0)

func script_cursor() -> int:
	return get16(SCRIPT_PTR) | (get8(SCRIPT_PTR + 2) << 16)

func script_byte() -> int:
	return rd8(script_cursor())

func script_word() -> int:
	return rd16(script_cursor())

func advance_script(amount: int) -> void:
	put16(SCRIPT_PTR, w16(get16(SCRIPT_PTR) + amount))   # the cursor word only: the bank byte never carries

func save_cursor(slot: int) -> void:
	put_slot16(slot, OBJ_CURSOR, get16(SCRIPT_PTR))

## A routine no transcription covers, called at `site`: a composed check may feed its recorded outcome by name
## (`fed`, test side: the recorded writes, I/O stores and events); otherwise the run stops by name.
func absent(site: int, addr: int) -> void:
	if fed.has(addr):
		fed_used[addr] = int(fed_used.get(addr, 0)) + 1; fed[addr].call(site)
	else:
		absent_hit[addr] = int(absent_hit.get(addr, 0)) + 1
		stop("routine %06X (called at %06X) is not transcribed" % [addr, site])

## 90:CD19 for a new object (8F:B156): its palette request. The pass's VM host (pass/vm_hosts.gd) overrides it for
## the scene-start objects. Returns the request's exit condition bit.
func new_object_palette(slot: int) -> bool:
	return palette_init(slot)



## A new call: the memory host's reset and the object pass's RNG event state.
func reset(entry: Dictionary = {}) -> void:
	super.reset(entry)
	rng_drawn = false
	rng_w0 = 0
	rng_state = []
	creation_condition = false
	cgram = PackedInt32Array()
	cgram.resize(256)
	cgram.fill(-1)
	cg_address = 0
	cg_latch = 0

## port-112: the colour memory as this pass's own stores wrote it, readable back through $213B (the escape flight's
## 80:BE30 copies it into the shadow 7E:6187): -1 = a word no store of this pass wrote. The write latch and the read
## latch are the PPU's: a write pair lands on the second byte; a read returns the low byte, then the high byte whose
## bit 7 is the PPU2 data bus (the low byte's bit 7 just read).
var cgram := PackedInt32Array()
var cg_address := 0
var cg_latch := 0
var cg_low := 0
var cg_bus := -1

func _cg_write(v: int) -> void:
	if cgram.size() != 256:
		cgram.resize(256)
		cgram.fill(-1)
	if cg_latch == 0:
		cg_low = v & 0xFF
	else:
		cgram[cg_address] = ((v & 0x7F) << 8) | cg_low
		cg_address = (cg_address + 1) & 0xFF
	cg_latch ^= 1

func _cg_read() -> int:
	var word: int = cgram[cg_address] if cgram.size() == 256 else -1
	if word < 0:
		stop("CGRAM word %d read back ($213B) before this pass wrote it" % cg_address)
		return 0
	if cg_latch == 0:
		cg_bus = word & 0xFF
	else:
		if cg_bus < 0:
			stop("CGRAM high byte read back ($213B) without the low byte before it")
			return 0
		cg_bus = (cg_bus & 0x80) | ((word >> 8) & 0x7F)
		cg_address = (cg_address + 1) & 0xFF
	cg_latch ^= 1
	return cg_bus

# seam: a recorded named-event outcome for the standalone unit replays (they hold no RNG or sender inputs): the
# recorded word and the outcome bits of the event's return, as values.
func recorded_outcome(site: int) -> Dictionary:
	if draw_i >= draws.size():
		errors.append("named event at %06X without a recorded return" % site)
		return {"value": 0, "add_one": false, "overflow": false, "state": []}
	var d: Array = draws[draw_i]
	draw_i += 1
	var bits := int(d[1])
	return {"value": int(d[0]) & 0xFFFF, "add_one": (bits & 1) != 0, "overflow": (bits & 0x40) != 0,
			"state": d[5] if d.size() > 5 else []}

## The RNG step 80:859B (a named event): it rotates one bit into its state; the original hands it the condition
## bit its caller's last comparison or sum left, readable callers name that bit (`rotate_in`). Runs natively on
## the state cells (objpass/rng_step.gd); a standalone unit replay serves the recorded outcome instead.
func random_draw(site: int, rotate_in: bool) -> Dictionary:
	events.append(["rng_step", "%06X" % site])
	var drawn: Dictionary
	if replay_named:
		drawn = recorded_outcome(site)
		rng_drawn = true
		rng_w0 = int(drawn.value)
		rng_state = drawn.state
	else:
		drawn = RngStep.step(self, rotate_in)
	rng_native[site] = int(rng_native.get(site, 0)) + 1
	# port-108: a draw is a position of the object pass's in-call NMIs (the chain runner fires one due after it)
	if has_method("interrupt_point"):
		call("interrupt_point", "draw", 0)
	return drawn

## A sound sender call by value (objpass/sound.gd `sender`): the named event, then the sender's stores. Returns
## the word the sender hands back (the handshake). `byte_caller`: the caller works on bytes (8C:84F1 counts the
## send at its caller's width).
func emit_sound(site: int, target: int, command: int, argument: int, byte_caller: bool = false) -> int:
	events.append(["sound", "%06X" % target, "%06X" % site, command & 0xFFFF])
	if sound_replay:
		return int(recorded_outcome(site).value)
	return int(Sound.sender(self, target, command, argument, byte_caller).get("handshake", 0))

## The footprint's sound request (b885.gd), sent by value: the effect `command` to 8C:8662.
func footprint_sound(command: int, record_offset: int) -> void:
	emit_sound(OPEN_SOUND_SITE, SOUND_SENDER, command, record_offset)

func wr8(bus: int, v: int) -> void:
	var b := bus & 0xFFFFFF
	if wram_off(b) < 0 and ((b >> 16) & 0x40) == 0:
		var off := b & 0xFFFF
		if off == 0x211B:
			m7_a = ((m7_a >> 8) & 0xFF) | ((v & 0xFF) << 8)
			m7_w += 1
			return
		if off == 0x211C:
			m7_b = v & 0xFF
			return
		if off == 0x2121:
			cg_address = v & 0xFF
			cg_latch = 0
		elif off == 0x2122:
			_cg_write(v)
		if off == 0x4204:
			dividend = (dividend & 0xFF00) | (v & 0xFF)
			return
		if off == 0x4205:
			dividend = (dividend & 0x00FF) | ((v & 0xFF) << 8)
			return
		if off == 0x4206:
			var divisor := v & 0xFF
			quotient = 0xFFFF if divisor == 0 else dividend / divisor
			product = dividend if divisor == 0 else dividend % divisor
			return
		if off >= 0x4300 and off < 0x4380:
			dma_regs[off - 0x4300] = v & 0xFF
		if off == 0x2180:
			wr8(WRAM + wmadd, v & 0xFF)
			wmadd = (wmadd + 1) & 0x1FFFF
			return
		if off >= 0x2181 and off <= 0x2183:
			var shift := 8 * (off - 0x2181)
			wmadd = ((wmadd & ~(0xFF << shift)) | ((v & 0xFF) << shift)) & 0x1FFFF
		if off == 0x420B:
			for channel in 8:
				if v & (1 << channel):
					_dma_to_wram(channel)
	super.wr8(bus, v)

func _dma_wmdata(r: int) -> void:
	var source: int = dma_regs[r + 2] | (dma_regs[r + 3] << 8)
	var bank: int = dma_regs[r + 4]
	var count: int = dma_regs[r + 5] | (dma_regs[r + 6] << 8)
	if count == 0:
		count = 0x10000
	var control: int = dma_regs[r]
	if (control & 7) != 0:
		stop("DMA to $2180 in mode %d not transcribed" % (control & 7))
		return
	var step := 0 if control & 0x08 else (-1 if control & 0x10 else 1)
	for i in count:
		wr8(WRAM + wmadd, rd8((bank << 16) | source))
		wmadd = (wmadd + 1) & 0x1FFFF
		source = w16(source + step)
	dma_regs[r + 2] = source & 0xFF
	dma_regs[r + 3] = source >> 8
	dma_regs[r + 5] = 0
	dma_regs[r + 6] = 0

## port-112: an A -> B transfer to CGDATA (modes 0 and 2: every byte to $2122), source fixed or stepping
func _dma_cgdata(r: int) -> void:
	var source: int = dma_regs[r + 2] | (dma_regs[r + 3] << 8)
	var bank: int = dma_regs[r + 4]
	var count: int = dma_regs[r + 5] | (dma_regs[r + 6] << 8)
	if count == 0:
		count = 0x10000
	var control: int = dma_regs[r]
	if (control & 7) != 0 and (control & 7) != 2:
		stop("DMA to $2122 in mode %d not transcribed" % (control & 7))
		return
	var step := 0 if control & 0x08 else (-1 if control & 0x10 else 1)
	for i in count:
		_cg_write(rd8((bank << 16) | source))
		source = w16(source + step)
	dma_regs[r + 2] = source & 0xFF
	dma_regs[r + 3] = source >> 8
	dma_regs[r + 5] = 0
	dma_regs[r + 6] = 0

func _dma_to_wram(channel: int) -> void:
	if dma_regs.size() < 0x80:
		dma_regs.resize(0x80)
	var r := channel * 16
	var control: int = dma_regs[r]
	var port: int = dma_regs[r + 1]
	if (control & 0x80) == 0:
		if port == 0x80:
			_dma_wmdata(r)
		elif port == 0x22:
			_dma_cgdata(r)
		return
	var source: int = dma_regs[r + 2] | (dma_regs[r + 3] << 8)
	var bank: int = dma_regs[r + 4]
	var count: int = dma_regs[r + 5] | (dma_regs[r + 6] << 8)
	if count == 0:
		count = 0x10000
	var pattern: Array = [[0], [0, 1], [0, 0], [0, 0, 1, 1], [0, 1, 2, 3], [0, 1, 0, 1], [0, 0], [0, 0, 1, 1]][control & 7]
	var step := 0 if control & 0x08 else (-1 if control & 0x10 else 1)
	for i in count:
		var port_index: int = (port + int(pattern[i % pattern.size()])) & 0xFF
		if port_index == 0x3B:
			wr8((bank << 16) | source, _cg_read())
			source = w16(source + step)
			continue
		if port_index < 0x34 or port_index > 0x36:
			stop("DMA channel %d B -> A from $21%02X not transcribed" % [channel, port_index])
			return
		wr8((bank << 16) | source, rd8(0x002100 + port_index))
		source = w16(source + step)
	dma_regs[r + 2] = source & 0xFF
	dma_regs[r + 3] = source >> 8
	dma_regs[r + 5] = 0
	dma_regs[r + 6] = 0

func rd8(bus: int) -> int:
	var b := bus & 0xFFFFFF
	var off := wram_off(b)
	if rng_drawn and off >= 0x0133 and off <= 0x013A and not own.has(off):
		if rng_state.size() == 8:
			return int(rng_state[off - 0x0133]) & 0xFF
		if off == 0x0133:
			return rng_w0 & 0xFF
		if off == 0x0134:
			return rng_w0 >> 8
		errors.append("RNG state $%04X read after a draw without its recorded state" % off)
		return 0
	if off < 0 and ((b >> 16) & 0x40) == 0 and (b & 0xFFFF) >= 0x2134 and (b & 0xFFFF) <= 0x2136:
		var left := m7_a - 0x10000 if m7_a & 0x8000 else m7_a
		var right := m7_b - 0x100 if m7_b & 0x80 else m7_b
		return ((left * right) >> (8 * ((b & 0xFFFF) - 0x2134))) & 0xFF
	if off < 0 and ((b >> 16) & 0x40) == 0 and (b & 0xFFFF) in [0x4214, 0x4215]:
		return (quotient >> (8 * ((b & 0xFFFF) - 0x4214))) & 0xFF
	return super.rd8(bus)

## The jungle hand-over uses the same range, pursuit and strike rules as other rooms.
## Keep its event diagnostic separate from the unknown-routine stop mechanism.
func anim_attack_or_settle(slot: int, target: int, dog_cap: bool) -> void:
	if has_meta("jungle_scene_started") and target != 0 and not has_meta("jungle_handover"):
		var calm := anim_below(anim_field(slot, anim_F_ALERT), rd16(anim_ALERT_CAPS + anim_word(anim_DOG_LEVEL))) if dog_cap else anim_field(slot, anim_F_ALERT) < anim_ALERT_LEVEL
		if not calm:
			set_meta("jungle_handover", true)
			print("JUNGLE-HANDOVER entry=8F:D97B frame=%d slot=%04X target=%04X zone=%d" % [int(get_meta("logic_frame", -1)), slot, target, get16(0x0ADB)])
	super.anim_attack_or_settle(slot, target, dog_cap)


# ---- per-frame object pass -------------------------------------------------------------------------
func object_pass() -> void:
	leader_record()
	second_record()
	activity_sweep(spawn_tick())
	# 8F:AC34 is an empty hook; 90:A655 currently has no live request.
	if get16(0x0FCC) != 0:
		stop("90:A658 $0FCC nonzero arm not transcribed")
	put16(FRAME_RATE, rom8(FRAME_RATE_TABLE + get16(FRAME_RATE)))
	var slot := get16(ACTIVE_HEAD)
	if slot == 0:
		stop("8F:AF8B empty active list arm not transcribed")
	while slot != 0:
		put16(SLOT, slot)
		var next := slot16(slot, OBJ_LINK)
		var map_index := slot16(slot, OBJ_MAP_INDEX)
		put_slot16(slot, MAP_WORD, rd16(GRID + 4 + rd16(GRID + map_index)))
		var high := slot16(slot, OBJ_WALK_HIGH)
		var walk_sum := w16(high - 1) + slot16(slot, OBJ_WALK_LOW)
		# the bit this sum carries out is the one the animation step is entered with (the state hook's, if it runs)
		var condition_bit := walk_sum > 0xFFFF
		var low := w16(walk_sum)
		if low == 0 or below(low, 0):
			put_slot16(slot, OBJ_WALK_HIGH, 0)
			put_slot16(slot, OBJ_WALK_LOW, 0)
		else:
			put_slot16(slot, OBJ_WALK_LOW, low)
			put_slot16(slot, OBJ_WALK_HIGH, w16(high - 1))
		if slot16(slot, OBJ_TIMER) != 0:
			var timer_low := w16(slot16(slot, OBJ_TIMER_LOW) - 1)
			put_slot16(slot, OBJ_TIMER_LOW, timer_low)
			if below(timer_low, 0):
				put_slot16(slot, OBJ_TIMER, 0)
				put_slot16(slot, OBJ_TIMER_LOW, 0)
		var flags := slot16(slot, OBJ_FLAGS)
		if (flags & 0x1000) == 0:
			if slot16(slot, OBJ_STATE) & 0x0008:
				condition_bit = state_hook(slot, condition_bit)
			if slot16(slot, OBJ_STATE) & 0x0040:
				condition_bit = miss_hook(slot, condition_bit)
				if not errors.is_empty():
					break
			flags = slot16(slot, OBJ_FLAGS)
			var run := true
			if flags & 0x0001:
				run = false
			elif flags & 0x2000:
				flags = (flags | 0x0001) & 0xDFFF
				put_slot16(slot, OBJ_FLAGS, flags)
			if run:
				anim_step(slot)
				if has_meta("stop_at_name"):
					return
				run_scripts(slot)
		if not errors.is_empty():
			break
		slot = next
	effect_scan()
	var leader := get16(LEADER_SLOT)
	if (slot16(leader, OBJ_FLAGS) & 0x0021) == 0:
		# 8F:B029 (port-108): a leader under the player's control on a trigger tile (map word bit 14) probes the
		# zone's step triggers (8F:AC62); off one, the last trigger is forgotten (7E:2429)
		if slot16(leader, MAP_WORD) & 0x4000:
			put16(DP_CURRENT_SLOT, leader)
			anim_probe_step_triggers()
		else:
			put16(0x2429, 0xFFFF)


# ---- party records and derived statistics ----------------------------------------------------------
func redraw_party() -> void:
	leader_stats()
	second_stats()
	anim_draw_counter(0x4E89)
	anim_draw_counter(0x4F37)

func leader_record() -> void:
	var request := get16(0x243D)
	if not below(request, 0):
		var cell := rom16(SET_REQUEST_TABLE + request)
		put16(cell, get16(cell) | rom16(SET_MASK_TABLE + request))
		put16(0x243D, 0xFFFF)
		redraw_party()
	request = get16(0x243F)
	if not below(request, 0):
		var cell := rom16(SET_REQUEST_TABLE + request)
		put16(cell, get16(cell) & ~rom16(SET_MASK_TABLE + request))
		put16(0x243F, 0xFFFF)
		redraw_party()
	request = get16(0x2441)
	if request != 0:
		if below(request, 0):
			# 8F:9250 (port-106): the bits of every party record request (the table pairs X = 2..$1A) cleared, the
			# selection bytes $235F/$2360 zero, $23BF = 1, the request and $0ABA zero, then the leader's statistics
			for x in range(2, 0x1C, 2):
				var bits_cell := rom16(0xC5000A + x)
				var mask := rom16(0xC50026 + x)
				put16(bits_cell, (get16(bits_cell) | mask) ^ mask)
			put8(0x235F, 0)
			put8(0x2360, 0)
			put8(0x23BF, 1)
			put16(0x2441, 0)
			put16(0x0ABA, 0)
			leader_stats()
		else:
			put16(0x1436, 0xFFFF)
			put16(0x145F, 0x0165)
			put16(0x1460, 0xCB01)
			put8(0x2360, rom8(0xC50042 + request))
			put16(0x0ABA, request)
			put8(0x235F, request)
			var cell := rom16(0xC5000A + request)
			put16(cell, get16(cell) | rom16(0xC50026 + request))
			put16(0x2441, 0)
			leader_stats()
	if get16(0x23BF) == 0:
		var record := get16(BOY_RECORD)
		if record == get16(0x1436):
			return
		put16(0x1436, record)
		load_plain_record(record)
		return
	if get16(0x1436) == 0:
		return
	put16(0x1436, 0)
	load_fixed_record()

func load_fixed_record() -> void:
	for pair in [[0x0A58, 0x453E], [0x0A5A, 0x454E], [0x0A5C, 0x455E], [0x0A66, 0x456E],
			[0x0A6C, 0x478E], [0x1462, 0x44EE], [0x1464, 0x44EE], [0x4EB7, 0x0400],
			[0x4F65, 0x0400], [0x4EFD, 0x0C0C], [0x4E95, 0x000C]]:
		put16(pair[0], pair[1])
	put16(0x4E9B, get16(0x4E9B) & ~0x0800)
	put16(0x4F49, get16(0x4F49) & ~0x0800)
	if get16(0x23CD) != 0:
		stop("8F:931B $23CD nonzero arm not transcribed")
		return
	put16(0x0A2F, 0xAD10)
	put16(0x1286, 0xAD10)
	copy_palette_record(0xAD10, 0x000C)

func load_plain_record(record: int) -> void:
	var pointer := rom16(RECORD_POINTERS + record)
	if record == 0x001A:
		# 8F:81CE (port-108): record $1A (the bazooka) takes its record by the set budget index's low byte
		pointer = rom16(BAZOOKA_RECORD_POINTERS + (get16(0x2349) & 0x00FF))
	for pair in [[0x06, 0x0A39], [0x08, 0x0A58], [0x0A, 0x0A5A], [0x0C, 0x0A5C],
			[0x0E, 0x0A5E], [0x10, 0x0A60], [0x12, 0x0A62], [0x14, 0x0A64],
			[0x16, 0x0A6E], [0x18, 0x0A66], [0x1A, 0x1462], [0x1C, 0x1464]]:
		put16(pair[1], rom16(0xC40000 + pointer + pair[0]))
	put16(0x0A6C, 0x478E)
	put16(0x4EFD, 0x0C0C)
	put16(0x4E95, 0x000C)
	if get16(0x23CD) != 0:
		stop("8F:8249 $23CD nonzero arm not transcribed")
		return
	var palette_word := rom16(0xC40004 + pointer)
	put16(0x0A2F, palette_word)
	put16(0x1286, palette_word)
	copy_palette_record(palette_word, 0x000C)
	var level := (get8(0x0ADE + get16(BOY_RECORD)) * 2) & 0xFFFF
	if below(level, get16(LEVEL_CAP)):
		put16(LEVEL_CAP, level)                      # 8F:8271 (port-108): a lower level lowers the cap
	put16(0x0A52, w16((((level & 0xFF) << 8) | (level >> 8)) << 1))

func leader_stats() -> void:
	var level_index := w16(get16(0x0A50) * 2)
	if get16(0x2261) & 0x0040:
		stop("8F:839A $2261 bit $40 arm not transcribed")
		return
	var health := rom16(0x8C9532 + level_index)
	if not below(health, 0x03E7):
		stop("8F:83A9 cap arm not transcribed")
		return
	put16(0x0A35, health)
	if below(health, get16(0x4EB3)):
		put16(0x4EB3, health)
	if get16(0x2263) & 0x0001:
		stop("8F:83C0 $2263 bit 0 arm not transcribed")
		return
	put16(0x0A3F, w16(rom16(0x8C96EE + level_index) + get16(0x4F29)))
	if get16(0x2262) & 0x0080:
		stop("8F:83DA $2262 bit $80 arm not transcribed")
		return
	put16(0x0A41, w16(rom16(0x8C9610 + level_index) + get16(0x4F2B)))
	if get16(0x2263) & 0x0004:
		stop("8F:83F4 $2263 bit 2 arm not transcribed")
		return
	put16(0x0A43, w16(rom16(0x8C97CC + level_index) + get16(0x4F31)))
	if get16(0x2262) & 0x0001:
		stop("8F:840E $2262 bit 0 arm not transcribed")
		return
	var stat := w16(rom16(0x8C9298 + level_index) + get16(0x4F2F))
	if not below(stat, 0x0063):
		stop("8F:8421 cap arm not transcribed")
		return
	put16(0x0A47, stat)
	if get16(0x2263) & 0x0002:
		stop("8F:8430 $2263 bit 1 arm not transcribed")
		return
	stat = w16(rom16(0x8C91BA + level_index) + get16(0x4F2D))
	if not below(stat, 0x0063):
		stop("8F:8443 cap arm not transcribed")
		return
	put16(0x0A45, stat)
	var record := get16(BOY_RECORD)
	if record != 0:
		if record == 0x001A:
			put16(0x146A, w16(get16(0x0A3F) + 0x0012))
			var ptr := rom16(0xC43ECE + get8(0x2349))
			put16(0x0A3F, rom16(0xC40000 + ptr))
		else:
			put16(SCRATCH, record)
			var ptr := rom16(RECORD_POINTERS + record)
			put16(0x0A3F, w16(get16(0x0A3F) + rom16(0xC40000 + ptr)))
			if rom16(0xC50042 + record) == 0:
				put16(0x0A3F, w16(get16(0x0A3F) + (rom16(0xC40000 + ptr) >> 2)))
	for cell in [0x0AC0, 0x0AC2, 0x0AC4]:
		if get16(cell) != 0:
			stop("8F:84A7 equipment cell %04X nonzero arm not transcribed" % cell)
			return
	# the equipment bonus (all three cells zero here) is kept in dp $12 and added to the defense; with $2261 bit
	# $20 it adds a sixteenth of itself first
	var bonus := 0
	put16(SCRATCH, bonus)
	if get16(0x2261) & 0x0020:
		bonus += bonus >> 4
	put16(0x0A41, w16(get16(0x0A41) + bonus))

func second_record() -> void:
	var request := get16(0x2443)
	if request == 0:
		return
	put16(DOG_RECORD, request)
	put16(0x2443, 0)
	var pointer := rom16(SECOND_RECORD_TABLE + request)
	for pair in [[0x00, 0x1440], [0x01, 0x1441], [0x03, 0x4FA5], [0x04, 0x4FA6],
			[0x08, 0x0A83], [0x0A, 0x0AA2], [0x0C, 0x0AA4], [0x0E, 0x0AA6],
			[0x10, 0x0AB8], [0x12, 0x0AB0], [0x14, 0x0AA8], [0x16, 0x0AAA],
			[0x18, 0x0AAC], [0x1A, 0x0AAE], [0x1C, 0x1445], [0x1E, 0x1447],
			[0x20, 0x1449], [0x22, 0x144B], [0x24, 0x144D], [0x26, 0x144F]]:
		put16(pair[1], rom16(0x8F0000 + pointer + pair[0]))
	put16(0x4FAB, 0x0E0E)
	put16(0x4F43, 0x000E)
	if get16(0x23CF) != 0:
		stop("8F:94ED $23CF nonzero arm not transcribed")
		return
	var palette_word := rom16(0x8F0006 + pointer)
	put16(0x0A79, palette_word)
	put16(0x1288, palette_word)
	copy_palette_record(palette_word, 0x000E)
	second_stats()

func second_stats() -> void:
	var level_index := w16(get16(0x0A9A) * 2)
	if get16(0x2261) & 0x0040:
		stop("8F:856F $2261 bit $40 arm not transcribed")
		return
	var health := rom16(0x8C98AA + level_index)
	if not below(health, 0x03E7):
		stop("8F:857E cap arm not transcribed")
		return
	put16(0x0A7F, health)
	if below(health, get16(0x4F61)):
		put16(0x4F61, health)
	var checks := [[0x2263, 0x0001, "8F:8595"], [0x2262, 0x0080, "8F:85AF"],
		[0x2263, 0x0004, "8F:85C9"], [0x2262, 0x0001, "8F:85E3"], [0x2263, 0x0002, "8F:8605"]]
	for check in checks:
		if get16(check[0]) & check[1]:
			stop("%s arm not transcribed" % check[2])
			return
	put16(0x0A89, w16(rom16(0x8C9A66 + level_index) + get16(0x4FD7)))
	put16(0x0A8B, w16(rom16(0x8C9988 + level_index) + get16(0x4FD9)))
	put16(0x0A8D, w16(rom16(0x8C9B44 + level_index) + get16(0x4FDF)))
	var attack := w16(rom16(0x8C9454 + level_index) + get16(0x4FDD))
	var defense := w16(rom16(0x8C9376 + level_index) + get16(0x4FDB))
	if not below(attack, 0x0063) or not below(defense, 0x0063):
		stop("8F:85F6 or 8F:8618 cap arm not transcribed")
		return
	put16(0x0A91, attack)
	put16(0x0A8F, defense)
	if get16(0x0ABE) != 0:
		stop("8F:8626 $0ABE nonzero arm not transcribed")
		return
	put16(0x0A8B, get16(0x0A8B))       # the second record's equipment add-on (zero here) into $0A8B
	if get16(DOG_RECORD) == 0x000C:
		put16(0x0A89, w16(get16(0x0A89) + 0x0050))
		put16(0x0A8B, w16(get16(0x0A8B) + 0x00FA))

# ---- spawning and ambient activity -----------------------------------------------------------------
## 8F:DD65: the spawner tick. Ten records of the spawn table ($5DC3, 16 bytes each, cursor $0EC0, wrapping at
## $6183) are visited per frame; a record with spawns left (+$0C) spawns when the active budget has room, the
## total count is under its cap and its point is in the camera's outer window but outside the inner one.
## Returns the condition bit (carry) the spawner leaves: its last unsigned test, or the creation's when it spawned.
func spawn_tick() -> bool:
	bump16(SPAWN_CLOCK, 1)
	var test_bit := false
	for attempt in 10:
		var record := w16(get16(SPAWN_CURSOR) + 0x0010)
		test_bit = record >= SPAWN_WRAP
		if test_bit:
			put16(SPAWN_WRAP, get16(SPAWN_CLOCK))
			put16(SPAWN_CLOCK, 0)
			record = SPAWN_FIRST
		put16(SPAWN_CURSOR, record)
		if get16(record + 0x000C) == 0:
			continue
		var timer := get16(record + 0x0008)
		if timer != 0:
			# 8F:DD92: the record's timer runs: each visit counts it down by the clock period (SPAWN_WRAP, the
			# wrap's stored clock); a difference that stays non-negative leaves the record for a later visit
			# (8F:DD99 BPL to 8F:DDE5), one that runs past zero clears the timer (8F:DD9B) and the spawn checks
			# run this visit. The subtraction's borrow is the spawner's exit bit while the record waits.
			var remaining := w16(timer - get16(SPAWN_WRAP))
			put16(record + 0x0008, remaining)
			test_bit = timer >= get16(SPAWN_WRAP)
			if remaining < 0x8000:
				continue
			put16(record + 0x0008, 0)
		test_bit = get16(ACTIVE_BUDGET) >= get16(ACTIVITY_LEVEL)
		if test_bit:
			continue
		var total := get16(ACTIVE_TOTAL)
		var cap := get16(0x2435)
		test_bit = total >= cap
		if not below(total, cap):
			continue
		var dx := w16(get16(record + 0x0002) - get16(CAMERA_X))
		test_bit = dx >= 0xFFD0
		if below(dx, 0xFFD0):
			continue
		test_bit = dx >= 0x0130
		if not below(dx, 0x0130):
			continue
		var dy := w16(get16(record + 0x0004) - get16(CAMERA_Y))
		test_bit = dy >= 0xFFD0
		if below(dy, 0xFFD0):
			continue
		test_bit = dy >= 0x0130
		if not below(dy, 0x0130):
			continue
		put16(PROBE_Y, dy)
		test_bit = dy >= 0xFFF0
		if not below(dy, 0xFFF0):
			test_bit = dy >= 0x0110
			if below(dy, 0x0110):
				# 8F:DDDB: the point's row is inside the inner view, so its column decides: a column inside the
				# inner view too leaves the record for a later visit (8F:DDE5), one outside it spawns
				test_bit = dx >= 0xFFF0
				if not below(dx, 0xFFF0):
					test_bit = dx >= 0x0110
					if below(dx, 0x0110):
						continue
		return spawn_record(record, test_bit)
	return test_bit

## 8F:DDED: one spawn from the record: its next timer from a draw (through the PPU multiplier), the definition
## (+$00), flags (+$06 less bit $0100) and point (+$02/+$04) into the creation inputs; the new object links back to
## the record (+$8C) and takes the record's +$0E into its +$40. Returns the creation's exit condition bit (the
## palette request's): the sweep's first draw rotates it into the RNG state, so its truth is content.
func spawn_record(record: int, test_bit: bool) -> bool:
	put16(record + 0x000C, w16(get16(record + 0x000C) - 1))
	var draw: int = random_draw(0x8FDDF1, test_bit).value
	store(0x00211C, draw & 0x7F, 1)
	store(0x00211B, get8(record + 0x000A), 1)
	store(0x00211B, get8(record + 0x000B), 1)
	# (product >> 8) * 4 + the record's period, the second shift's carry added, halved
	var middle := rd16(0x002135)
	var sum := w16(middle << 2) + get16(record + 0x000A) + ((middle >> 14) & 1)
	put16(record + 0x0008, (sum & 0xFFFF) >> 1)
	put16(0x0002, get16(record + 0x0000))
	put16(0x0008, get16(record + 0x0006) & 0xFEFF)
	put16(PROBE_X, get16(record + 0x0002))
	put16(PROBE_Y, get16(record + 0x0004))
	var slot := create_object()
	put_slot16(slot, OBJ_SPAWN_LINK, record)
	put_slot16(slot, 0x0040, get16(record + 0x000E))
	return creation_condition   # 8F:DE41's RTL: the tail stores nothing more, the creation's bit carries

## 8F:DBDE: two RNG waits when the sweep wait runs out (the first draw rotates in the spawner's bit, the second the
## clear bit of the wait sum), the idle counters and the activity level, the ambient point, six activation tests.
func activity_sweep(spawner_bit: bool) -> void:
	var wait := w16(get16(SWEEP_WAIT) - 1)
	put16(SWEEP_WAIT, wait)
	if below(wait, 0):
		var first := random_draw(0x8FDBE3, spawner_bit)
		put16(SWEEP_WAIT, w16((first.value & 0x00FF) + 0x003C + (1 if first.add_one else 0)))
		var second := random_draw(0x8FDBF0, false)
		put16(AMBIENT_WAIT, w16((second.value & 0x01F0) + 0x0100 + (1 if second.add_one else 0)))
	# test_bit: the last unsigned test made here, the bit the ambient point's draw may rotate in
	var test_bit := false
	var previous_frame := w16(get16(FRAME_CLOCK) - 1)
	if previous_frame == get16(IDLE_STAMP):
		put16(IDLE_TICKS, 0)
		var seconds := bump16(IDLE_SECONDS, 1)
		test_bit = seconds >= 0x0708
		if test_bit:
			var level := get16(ACTIVITY_LEVEL)
			test_bit = level >= 6
			if not test_bit:
				put16(ACTIVITY_LEVEL, w16(level + 1))
	else:
		var ticks := bump16(IDLE_TICKS, 1)
		test_bit = ticks >= 3
		if test_bit:
			put16(IDLE_SECONDS, 0)
			put16(IDLE_TICKS, 0)
			var budget := get16(ACTIVE_BUDGET)
			test_bit = budget >= get16(ACTIVITY_LEVEL)
			if not test_bit:
				test_bit = budget >= 5
				if test_bit:
					put16(ACTIVITY_LEVEL, budget)
	put16(IDLE_STAMP, get16(FRAME_CLOCK))
	ambient_point(test_bit)
	var slot := get16(SWEEP_CURSOR)
	for attempt in 6:
		put16(SLOT, slot)
		if slot16(slot, OBJ_FLAGS) & 0x0300:
			activation_test(slot)
		slot = w16(slot + 0x008E)
		if slot >= 0x4E89:
			slot = POOL_FIRST
	put16(SWEEP_CURSOR, slot)

## 8F:DC7A: the ambient point. An armed point is dropped when its tile lost bit $8000 or the leader is $80 or more
## away on an axis (kept, and the pick skipped, while the leader kind is 9); then a draw picks a grid cell near the
## leader: kept when its tile qualifies, its centre and walk class stored. `entry_bit` is the caller's last test; the
## draw rotates in the last unsigned test made before it.
func ambient_point(entry_bit: bool) -> void:
	var test_bit := entry_bit
	if get16(AMBIENT_ARMED) != 0:
		var cell := get16(AMBIENT_CELL)
		var tile := rd16(GRID + 4 + rd16(GRID + cell))
		# 8F:DC8B: a tile with $0F00 bits keeps the point only when they are exactly $0200 (8F:DC90), and then the
		# $8000 test is skipped; any other $0F00 value drops it with the caller's bit (8F:DC98)
		var drop: bool
		if tile & 0x0F00:
			drop = ((tile ^ 0x0200) & 0x0F00) != 0
		else:
			drop = (tile & 0x8000) == 0
		if not drop:
			var dx := w16(get16(LEADER_X) - get16(AMBIENT_X))
			if below(dx, 0):
				dx = w16(-dx)
			test_bit = dx >= 0x0080
			if not below(dx, 0x0080):
				drop = true
			else:
				var dy := w16(get16(LEADER_Y) - get16(AMBIENT_Y))
				if below(dy, 0):
					dy = w16(-dy)
				test_bit = dy >= 0x0080
				if not below(dy, 0x0080):
					drop = true
				else:
					var kind := get16(LEADER_KIND)
					if kind == 9:
						return
					test_bit = kind >= 9
		if drop:
			put16(AMBIENT_ARMED, 0)
	var random := random_draw(0x8FDCCF, test_bit)
	var jitter: int = random.value & 0x1F0F
	put16(SCRATCH, jitter)
	var x_sum := get8(LEADER_GRID_X) + (jitter & 0xFF) + (1 if random.add_one else 0)
	var grid_x: int = (x_sum + 0xF8 + (1 if x_sum > 0xFF else 0)) & 0xFF
	if grid_x >= get8(GRID_WIDTH):
		return
	put8(SCRATCH, grid_x)
	var y_sum := get8(LEADER_GRID_Y) + (jitter >> 9) + ((jitter >> 8) & 1)
	var grid_y: int = (y_sum + 0xF8 + (1 if y_sum > 0xFF else 0)) & 0xFF
	if grid_y >= get8(GRID_HEIGHT):
		return
	put8(SCRATCH + 1, grid_y)
	store(0x004202, (grid_y << 8) | get8(GRID_WIDTH), 2)
	var cell := w16(2 * (grid_x + rd16(0x004216)))
	var tile := rd16(GRID + 4 + rd16(GRID + cell))
	if tile & 0x0F00:
		if (tile ^ 0x0200) & 0x0F00:
			return
	elif (tile & 0x8000) == 0:
		return
	put16(AMBIENT_CELL, cell)
	put16(AMBIENT_X, (grid_x * 16 + 8) & 0xFFFF)
	put16(AMBIENT_Y, (grid_y * 16 + 8) & 0xFFFF)
	# the class probe 8F:A8E4 reads the probe point dp $46/$48 as it stands (the new point is not stored there)
	put16(AMBIENT_CLASS, walk_class_at(get16(PROBE_X), get16(PROBE_Y)))
	put16(AMBIENT_ARMED, 1)

func walk_class_at(x: int, y: int) -> int:
	var tile_class := walk_class_for_tile(map_tile_at(x, y, 0))
	put16(WALK_CLASS, tile_class)
	return tile_class

func walk_class_for_tile(tile: int) -> int:
	return (tile & 0x0030) | (0x0040 if tile & 0x2000 else 0)

## 8F:A8E4: the walk class of the probe point dp $46/$48 into dp $44 (anim.gd's 8F:DA9C).
func obj_classify_probe_point() -> void:
	walk_class_at(get16(PROBE_X), get16(PROBE_Y))

# ---- activation, lists, and script pointers --------------------------------------------------------
func activation_test(slot: int) -> void:
	var flags := slot16(slot, OBJ_FLAGS)
	if flags & 0x0100:
		if flags & 0x0030 or slot16(slot, OBJ_HEALTH) == 0:
			return
		if get16(ACTIVE_BUDGET) < get16(ACTIVITY_LEVEL) or not below(slot16(slot, OBJ_TRACK), 0):
			return
		if in_camera_window(slot, 0xFFD0, 0x0130):
			return
		if slot16(slot, OBJ_SPAWN_LINK) != 0:
			release_spawned(slot)
		else:
			sleep_object(slot)
		return
	if slot16(slot, OBJ_HEALTH) == 0:
		# 8F:C3F8 (port-110): a sleeping object with no health is freed (8F:B2CF) once no lives (+$3E) are left
		if slot16(slot, 0x003E) == 0:
			free_object(slot)
		return
	if flags & 0x0008:
		return
	var wake := (flags & 0x0070) != 0 or not below(slot16(slot, OBJ_TRACK), 0)
	if not wake:
		if w16(get16(ACTIVE_BUDGET) + 2) < get16(ACTIVITY_LEVEL) or slot16(slot, OBJ_SPAWN_LINK) != 0:
			wake = true
		else:
			wake = in_camera_window(slot, 0xFFF0, 0x0110)
	if not wake:
		return
	wake_object(slot)

## The object's offset from the camera (dp $59/$5B) inside [low, high) on both axes, the y offset read only when
## x is inside (signed compares: "below" is the top bit of the difference).
func in_camera_window(slot: int, low: int, high: int) -> bool:
	var dx := w16(slot16(slot, 0x001A) - get16(CAMERA_X))
	if below(dx, low) or not below(dx, high):
		return false
	var dy := w16(slot16(slot, 0x001C) - get16(CAMERA_Y))
	return not (below(dy, low) or not below(dy, high))

func wake_object(slot: int) -> void:
	bump16(ACTIVE_BUDGET, 1)
	bump16(ACTIVE_COUNT, -1)
	var definition := slot16(slot, OBJ_DEFINITION)
	if rom8(0x8E0007 + definition) & 1:
		# 8F:C458: a definition with bit 0 set wakes only with a free part-list record ($58AF.. in steps of $82,
		# a record is free while its first word is 0); none free, the object stays asleep this time (8F:C46B,
		# the counts keep their bumps). The record is cleared (8F:C4E9), names its object, and the object +$86
		# names the record (the sprite requests read the record as the object's part list). The sleep releases
		# it again (8F:C4B6, `release_part_list`).
		var record := PART_LISTS_FIRST
		while get16(record) != 0:
			record += PART_LIST_SIZE
			if record == PART_LISTS_END:
				return
		clear_part_list(record)
		put16(record, slot)
		put_slot16(slot, OBJ_PART_LIST, record)
	put_slot16(slot, OBJ_FLAGS, slot16(slot, OBJ_FLAGS) ^ 0x0300)
	move_list(slot, INACTIVE_NODE, ACTIVE_NODE)
	for field in [0x0016, 0x0078, 0x0006, 0x0008, 0x000A]:
		put_slot16(slot, field, 0)
	var pointer := rom16(0x8E0032 + slot16(slot, OBJ_DEFINITION))
	write_script_pointer(slot, pointer)

func sleep_object(slot: int) -> void:
	bump16(ACTIVE_BUDGET, -1)
	bump16(ACTIVE_COUNT, 1)
	if slot16(slot, OBJ_PART_LIST) != 0:
		release_part_list(slot)
	var path := slot16(slot, OBJ_PATH)
	if not below(path, 0):
		release_track(path)
		put_slot16(slot, OBJ_PATH, NO_VALUE)
	for field in [0x0078, 0x0016, OBJ_WALK_LOW, OBJ_WALK_HIGH]:
		put_slot16(slot, field, 0)
	put_slot16(slot, OBJ_FLAGS, slot16(slot, OBJ_FLAGS) ^ 0x0300)
	move_list(slot, ACTIVE_NODE, INACTIVE_NODE)

## 8F:C4B6: the sleep's release of the object's part-list record: the record's first word (the word the wake's
## free scan reads, the owning slot while held) is zeroed and the object's +$86 link is cleared. The record's
## other words keep their values; a wake that takes the record again clears the whole $82 bytes itself (8F:C4E9).
func release_part_list(slot: int) -> void:
	put16(slot16(slot, OBJ_PART_LIST), 0)
	put_slot16(slot, OBJ_PART_LIST, 0)

## 8F:C4E9: a part-list record's $82 bytes cleared.
func clear_part_list(record: int) -> void:
	for offset in range(0, PART_LIST_SIZE, 2):
		put16(record + offset, 0)

func move_list(slot: int, source_node: int, dest_node: int) -> void:
	var previous := source_node
	var current := get16(source_node + OBJ_LINK)
	if current == 0:
		stop("8F:B250 empty source list arm not transcribed")
		return
	while current != slot:
		previous = current
		current = slot16(current, OBJ_LINK)
		if current == 0:
			stop("8F:B25A handle not on the source list")
			return
	put16(previous + OBJ_LINK, slot16(slot, OBJ_LINK))
	put_slot16(slot, OBJ_LINK, get16(dest_node + OBJ_LINK))
	put16(dest_node + OBJ_LINK, slot)

func write_script_pointer(slot: int, pointer: int) -> void:
	put_slot16(slot, OBJ_RESTART, rom16(0xC40000 + pointer))
	put_slot16(slot, OBJ_CURSOR, rom16(0xC40000 + pointer))
	put_slot16(slot, OBJ_TICKS, 0)
	put8(slot + OBJ_BANK, rom8(0xC40002 + pointer))
	put8(slot + OBJ_DURATION, 1)

func effect_scan() -> void:
	var entry := EFFECT_FIRST
	while entry < EFFECT_END:
		if get16(entry + OBJ_FLAGS) != 0:
			put16(SLOT, get16(entry + OBJ_FLAGS))
			var arm := rom16(EFFECT_ARMS + get16(entry + 0x0026))
			match arm:
				0xDFCC:
					bolt_effect(entry)
				0xDEAB:
					timed_effect_any_class(entry)
				0xDEA3:
					timed_effect(entry, slot16(get16(SLOT), 0x0018))
				0xDEBF:
					falling_effect(entry)
				0xDF67:
					circling_effect(entry)
				_:
					stop("90:DE90 effect arm %04X not transcribed" % arm)
			if not errors.is_empty():
				return
		entry += 0x002C

## 90:DEAB (port-108): the timed effect `entry` (Y) moving with the attack class $40 (the entry pushes it before
## the shared body, timed_effect).
func timed_effect_any_class(entry: int) -> void:
	timed_effect(entry, ATTACK_CLASS_ANY)

## The shared body of the timed-effect arms (90:DEAB pushes the attack class $40, 90:DEA3 the current object's
## +$18, dp $4C): an effect with a timer (+$1E): spent, the record is freed (90:DE9E); else its animation script
## runs (90:80D2), its height (+$18) and its move (90:DED8) with that attack class.
func timed_effect(entry: int, attack_class: int) -> void:
	var timer := w16(get16(entry + 0x001E) - 1)
	put16(entry + 0x001E, timer)
	if below(timer, 0):
		put16(entry + OBJ_FLAGS, 0)
		return
	run_scripts(entry)
	if not errors.is_empty():
		return
	put16(0x004A, get16(entry + 0x0018))
	move_effect(entry, attack_class)


## 90:DEBF (port-110): an effect on a falling or rising path: its script runs, its height step (+$24) counts down
## by one per frame and adds into its height (+$18); below the ground the record is freed, else it moves (90:DED8).
func falling_effect(entry: int) -> void:
	run_scripts(entry)
	if not errors.is_empty():
		return
	var step := w16(get16(entry + 0x0024) - 1)
	put16(entry + 0x0024, step)
	var height := w16(step + get16(entry + 0x0018))
	if below(height, 0):
		put16(entry + OBJ_FLAGS, 0)
		return
	put16(entry + 0x0018, height)
	put16(0x004A, height)
	move_effect(entry, ATTACK_CLASS_ANY)


## 90:DF67 (port-110): an effect circling its centre (+$20 x, +$22 y, 1/16 pixels) for a time (+$1E): its script
## runs, its angle (+$1A) steps by one table word, its point is the centre plus 8 x the cosine and 4 x the sine
## (the circle's tables 80:8923 / 80:88A3), then a 16 x 16 box there attacks (8F:B5A3) with the record's power.
func circling_effect(entry: int) -> void:
	var time := w16(get16(entry + 0x001E) - 1)
	put16(entry + 0x001E, time)
	if below(time, 0):
		put16(entry + OBJ_FLAGS, 0)
		return
	run_scripts(entry)
	if not errors.is_empty():
		return
	var angle := (get16(entry + 0x001A) + 2) & 0x01FE
	put16(entry + 0x001A, angle)
	var x := w16(w16(rom16(COSINE_TABLE + angle) << 3) + get16(entry + 0x0020))
	put16(entry + 0x0014, x)
	put16(PROBE_X, x >> 4)
	var y := w16(w16(rom16(SINE_TABLE + angle) << 2) + get16(entry + 0x0022))
	put16(entry + 0x0016, y)
	put16(PROBE_Y, y >> 4)
	put16(0x004A, get16(entry + 0x0018))
	put16(0x003E, 0x0010)
	put16(0x0040, 0x0010)
	put16(0x0044, ATTACK_CLASS_ANY)
	put16(0x0E9E, get16(entry + 0x0028))
	put16(0x0E9C, get16(entry + 0x002A))
	put16(0x0EA0, entry)
	run_effect_attack(get16(SLOT))


# ---- effect spawn arms (90:D98A by definition +$08 / +$0A; port-110) ---------------------------------------------
## The spawn arm the definition names for a new effect record.
func run_spawn_arm(entry: int, arm: int, definition: int) -> void:
	match arm:
		0xDD49:
			put16(entry + 0x0026, EFFECT_FRAME_ARM)
		0xDD7B:
			put16(entry + 0x0028, get16(0x0A3F))       # 90:DD7B: the power from 7E:0A3F, then the launch (90:DD84)
			launch_effect(entry, definition)
		0xDD84:
			launch_effect(entry, definition)
		0xDD0A:
			launch_to_end_point(entry)
		0xDD50:
			strike_at_point(entry)
		0xDDED:
			launch_at_leader_in_steps(entry, definition)
		0xDE34:
			launch_at_leader(entry, definition)
		0xDF1A:
			start_circling(entry)
		_:
			stop("90:D98A spawn arm %04X not transcribed" % arm)


## 90:DD0A: the effect falls (frame arm 90:DEBF) from its start to its end point (+$20/+$22, pixels) in its life
## (+$24) times two frames: the per-frame step is the distance over that time (90:E002), in 1/16 pixels.
func launch_to_end_point(entry: int) -> void:
	put16(entry + 0x0026, EFFECT_FALLING_ARM)
	put16(0x0002, w16(get16(entry + 0x0020) - get16(entry + 0x0014)))
	put16(0x0004, w16(get16(entry + 0x0022) - get16(entry + 0x0016)))
	steps_over(w16(get16(entry + 0x0024) << 1))
	put16(entry + 0x0014, w16(get16(entry + 0x0014) << 4))
	put16(entry + 0x0016, w16(get16(entry + 0x0016) << 4))
	put16(entry + 0x0020, get16(0x0002))
	put16(entry + 0x0022, get16(0x0004))


## 90:DD50: the effect strikes at once: a box of dp $02 x $04 at the start point attacks (8F:B5A3) with the
## record's power and effect, then the record is freed and becomes the ring's next.
func strike_at_point(entry: int) -> void:
	put16(0x0E9E, get16(entry + 0x0028))
	put16(0x0E9C, get16(entry + 0x002A))
	put16(0x0EA0, entry)
	put16(0x003E, get16(0x0002))
	put16(0x0040, get16(0x0004))
	put16(0x0044, ATTACK_CLASS_ANY)
	run_effect_attack(get16(SLOT))
	var record := get16(0x0EA0)
	put16(record + OBJ_FLAGS, 0)
	put16(EFFECT_CURSOR, record)


## 90:DDED: the effect flies at the leader: its life from the definition (+$12); the distance to the leader over
## the definition's speed (+$0E) as steps (90:E002) is its velocity.
func launch_at_leader_in_steps(entry: int, definition: int) -> void:
	put16(entry + 0x0024, rom16(0x900012 + definition))
	var speed := rom16(0x90000E + definition)
	leader_offset(entry)
	steps_over(speed)
	put16(entry + 0x0020, get16(0x0002))
	put16(entry + 0x0022, get16(0x0004))


## 90:DE34: the effect flies at the leader at the definition's speed (+$0E, kept in dp $06): the direction of
## the offset (80:AEAB) and the speed along it (80:B01C) are its velocity.
func launch_at_leader(entry: int, definition: int) -> void:
	put16(entry + 0x0024, rom16(0x900012 + definition))
	put16(0x0006, rom16(0x90000E + definition))
	leader_offset(entry)
	var direction := direction_of(get16(0x0002), get16(0x0004))
	polar_step(direction)
	put16(entry + 0x0020, get16(0x0002))
	put16(entry + 0x0022, get16(0x0004))


## The leader's point less the effect's start (dp $02 x, $04 y), then the start to 1/16 pixels.
func leader_offset(entry: int) -> void:
	var leader := get16(LEADER_SLOT)
	put16(0x0002, w16(slot16(leader, 0x001A) - get16(entry + 0x0014)))
	put16(0x0004, w16(slot16(leader, 0x001C) - get16(entry + 0x0016)))
	put16(entry + 0x0014, w16(get16(entry + 0x0014) << 4))
	put16(entry + 0x0016, w16(get16(entry + 0x0016) << 4))


## 90:DF1A: a circling effect (frame arm 90:DF67) starts on the circle: its time is $100 frames, its angle the
## opposite of its direction (+$1A, as a table offset), and its centre lies 8 x the cosine and 4 x the sine back.
func start_circling(entry: int) -> void:
	put16(entry + 0x0014, w16(get16(entry + 0x0014) << 4))
	put16(entry + 0x0016, w16(get16(entry + 0x0016) << 4))
	put16(entry + 0x001E, 0x0100)
	var angle := w16((get16(entry + 0x001A) ^ 0x0008) << 5)
	put16(entry + 0x001A, angle)
	put16(entry + 0x0020, w16(w16(w16(-rom16(COSINE_TABLE + angle)) << 3) + get16(entry + 0x0014)))
	put16(entry + 0x0022, w16(w16(w16(-rom16(SINE_TABLE + angle)) << 2) + get16(entry + 0x0016)))


## 90:E002: dp $02 / $04 (pixels) become per-frame steps in 1/16 pixels over `span` frames: span clamped to
## 4 .. $3FF and quartered (dp $12), each leg times four divided by it on the hardware divider (the sign kept apart).
func steps_over(span: int) -> void:
	var frames := span
	if frames < 0x0004:
		frames = 0x0004
	if frames >= 0x03FF:
		frames = 0x03FF
	frames >>= 2
	put16(SCRATCH, frames)
	for cell in [0x0002, 0x0004]:
		var leg := w16(get16(cell) << 2)
		if leg & 0x8000:
			divide(w16(-leg), frames & 0xFF)
			put16(cell, w16(-rd16(0x804214)))
		else:
			divide(leg, frames & 0xFF)
			put16(cell, rd16(0x804214))


## 80:B01C: the step of length dp $06 along `direction` (0..255 around the circle, 0 = +x): dp $04 = the sine
## leg, dp $02 = the cosine leg (the sine table 80:88A3 a quarter turn on), each the table's half times the length
## on the hardware multiplier, doubled, its high byte signed; an odd length adds (or takes) itself once more.
func polar_step(direction: int) -> void:
	var index := (direction & 0x00FF) << 1
	var length := get16(0x0006)
	put16(0x0004, polar_leg(index, length))
	put16(0x0002, polar_leg((index + 0x0080) & 0x01FF, length))


func polar_leg(index: int, length: int) -> int:
	var sine := rom16(SINE_TABLE + index)
	var odd := (length & 1) != 0
	if sine & 0x8000:
		store(0x804202, (((w16(-sine) >> 1) & 0x00FF) << 8) | length, 2)
		var product := w16(w16(-rd16(0x804216)) << 1)
		if odd:
			product = w16(product - length)
		return ((product >> 8) & 0x00FF) | 0xFF00
	store(0x804202, (((sine >> 1) & 0x00FF) << 8) | length, 2)
	var product := w16(rd16(0x804216) << 1)
	if odd:
		product = w16(product + length)
	return (product >> 8) & 0x00FF

## 90:DED8 (port-108): the effect moves by its velocity (+$20 x, +$22 y, 1/16 pixels) and tests a 16 x 16 box at its
## new point against the objects (8F:B5A3) with its power (+$28) and its effect (+$2A).
func move_effect(entry: int, attack_class: int) -> void:
	var x := w16(get16(entry + 0x0020) + get16(entry + 0x0014))
	put16(entry + 0x0014, x)
	put16(PROBE_X, x >> 4)
	var y := w16(get16(entry + 0x0022) + get16(entry + 0x0016))
	put16(entry + 0x0016, y)
	put16(PROBE_Y, y >> 4)
	put16(0x003E, 0x0010)
	put16(0x0040, 0x0010)
	put16(0x0044, attack_class)
	put16(0x0E9E, get16(entry + 0x0028))
	put16(0x0E9C, get16(entry + 0x002A))
	put16(0x0EA0, entry)
	run_effect_attack(get16(SLOT))

# ---- pause camera and map redraw -------------------------------------------------------------------
## 90:94B0 (the VM's opcode 26): the pause camera on the target point and the redraw of both BG maps; returns the
## last grid cursor and map word the redraw read.
func pause_camera() -> Array:
	var target := get16(0x242B)
	var x := 0
	var y := 0
	if below(target, 0):
		var leader := get16(LEADER_SLOT)
		x = slot16(leader, 0x001A)
		y = slot16(leader, 0x001C)
	else:
		x = w16(target + 0x0080)
		y = w16(get16(0x242D) + 0x0070)
	bump16(0x0F3C, 1)
	var shown_x := w16(x - 0x0080)
	put16(0x00BF, shown_x)
	put16(CAMERA_X, shown_x)
	var left := get16(0x23E9)
	if below(shown_x, left):
		put16(0x00BF, left)
		put16(CAMERA_X, left)
	else:
		var right := get16(0x23ED)
		if not below(w16(shown_x + 0x0100), right):
			put16(0x00BF, w16(right - 0x0100))
			put16(CAMERA_X, w16(right - 0x0100))
	var shown_y := w16(y - 0x0070)
	put16(0x00C1, shown_y)
	put16(CAMERA_Y, shown_y)
	var top := get16(0x23EB)
	if below(shown_y, top):
		put16(0x00C1, top)
		put16(CAMERA_Y, top)
	else:
		var bottom := get16(0x23EF)
		if not below(w16(shown_y + 0x00E0), bottom):
			put16(0x00C1, w16(bottom - 0x00E0))
			put16(CAMERA_Y, w16(bottom - 0x00E0))
	var mode := rom16(CAMERA_MODES + w16(get16(0x241F) * 2))
	if not [0x9A9D, 0x9B7A, 0x9B93].has(mode):
		stop("90:953C camera mode arm %04X not transcribed" % mode)
		return [0, 0]
	MapSys.run(self, 0x900000 | mode)       # 90:953C: the map system's camera mode (port-104: the parallax modes too)
	redraw_map(true)
	var last := redraw_map(false)
	bump16(0x0F3C, -1)
	return last

func redraw_map(first: bool) -> Array:
	var scroll_x := get16(0x010E if first else 0x0112)
	var scroll_y := get16(0x0110 if first else 0x0114)
	var row_cell := 0x0F92 if first else 0x0F9A
	var row_end := 0x0F94 if first else 0x0F9C
	var col_cell := 0x0F8E if first else 0x0F96
	var col_end := 0x0F90 if first else 0x0F98
	put16(0x0002, 0 if first else 0x0400)
	put16(0x0026, 0 if first else 2)
	var column := (scroll_x & 0x0FF0) >> 4
	put16(PROBE_X, column)
	put16(row_cell, column)
	put16(row_end, w16(column + get16(0x0FAE)))
	var row := w16(scroll_y + 1) & 0x0FF0
	row >>= 4
	put16(PROBE_Y, row)
	put16(col_cell, row)
	put16(col_end, w16(row + 0x000F))
	return redraw_map_rows()

## 90:93E4 (DB $90): the BG map rows of the redraw: the VRAM base dp $02 cleared by a fixed-source DMA, then 15 rows
## of map words from the zone grid (7F:dp $0A per row, the row stride $0F48) through the tile table 7F:[dp $26];
## a row that crosses the 32-column edge wraps to the row's start (dp $08 words after the edge).
func redraw_map_rows() -> Array:
	port_store(0x902116, get16(0x0002), 2, 0x9093E4)
	port_store(0x904310, 0x1809, 2, 0x9093E4)
	port_store(0x904315, 0x0800, 2, 0x9093E4)
	port_store(0x904312, 0x8000, 2, 0x9093E4)
	port_store(0x904314, 0x80, 1, 0x9093E4)
	port_store(0x90420B, 0x02, 1, 0x9093E4)
	port_store(0x904202, get16(0x0047) | get16(GRID_WIDTH), 2, 0x9093E4)
	var column := get16(PROBE_X)
	put16(0x000A, w16(2 * w16(column + rd16(0x904216))))
	put16(0x000C, w16(((get16(0x0047) & 0x1F00) >> 3) + get16(0x0002)))
	put16(0x000C, get16(0x000C) | (column & 0x001F))
	var after_edge := w16((column & 0x001F) - 0x0020 + get16(0x0FAE))
	if below(after_edge, 0):
		after_edge = 0
	put16(0x0008, after_edge)
	put16(PROBE_X, w16(get16(0x0FAE) - get16(0x0008)))
	put16(0x0014, 0x000F)
	var rows_left := 0x000F
	var last := [0, 0]
	while rows_left != 0:
		port_store(0x002115, 0x80, 1, 0x909459)
		put16(SCRATCH, get16(PROBE_X))
		port_store(0x002116, get16(0x000C), 2, 0x909459)
		last = copy_map_words(get16(0x000A))
		if get16(0x0008) != 0:
			put16(SCRATCH, get16(0x0008))
			port_store(0x002116, get16(0x000C) & 0xFFE0, 2, 0x909459)
			last = copy_map_words(last[0])
		var next_row := get16(0x000C) + 0x0020
		put16(0x000C, (next_row & 0x03FF) | get16(0x0002))
		# the row stride add takes the carry out of the row-address add above
		put16(0x000A, w16(get16(0x000A) + get16(0x0F48) + (1 if next_row > 0xFFFF else 0)))
		rows_left = w16(get16(0x0014) - 1)
		put16(0x0014, rows_left)
	return last

## The inner copy of 90:93E4: dp $12 map words from the grid at cursor, each through the tile table 7F:[dp $26]
## into the VRAM data port; dp $12 counts down to zero (a zero count runs 65536 words, as the original's DEC loop).
func copy_map_words(cursor: int) -> Array:
	var left := get16(SCRATCH)
	var tile := 0
	while true:
		tile = rd16(GRID + cursor)
		port_store(0x002118, rd16((GRID + get16(0x0026) + tile) & 0xFFFFFF), 2, 0x909459)
		cursor = w16(cursor + 2)
		left = w16(left - 1)
		put16(SCRATCH, left)
		if left == 0:
			break
	return [cursor, tile]


# ---- object release and bolt effects ---------------------------------------------------------------
## 8F:B28F (the VM's opcode 9B): the object's pending release word (+$88, its bits into the owner +$8A) is
## applied, its track released, its health cleared; with no lives left (+$3E zero) it is freed, else an active
## object is marked (+$10 bit 3) and put to sleep. From the track release on, the object is the one at dp $4C.
## Returns how it ended (RELEASE_FREED / RELEASE_SLEPT / RELEASE_KEPT).
func release_object(slot: int) -> int:
	var pending := slot16(slot, 0x0088)
	if pending != 0:
		set_link_bits(pending, slot16(slot, 0x008A))
		put_slot16(slot, 0x0088, 0)
		put_slot16(slot, 0x008A, 0)
	var current := get16(SLOT)
	release_object_track(current)
	put_slot16(current, OBJ_HEALTH, 0)
	if slot16(current, 0x003E) == 0:
		free_object(current)
		return RELEASE_FREED
	if slot16(current, OBJ_FLAGS) & 0x0100:
		put_slot16(current, OBJ_FLAGS, slot16(current, OBJ_FLAGS) | 0x0008)
		sleep_object(current)
		return RELEASE_SLEPT
	return RELEASE_KEPT

func release_object_track(slot: int) -> void:
	var track := slot16(slot, OBJ_TRACK)
	if not below(track, 0):
		var pending := get16(track + 0x3C1A)
		if pending != 0:
			set_link_bits(get16(track + 0x3C18), pending)
		release_track(track)
		put_slot16(slot, OBJ_TRACK, NO_VALUE)
	put_slot16(slot, OBJ_AUX, slot16(slot, OBJ_AUX) & 0xF7FF)

## 90:DCE3: an effect from the definition dp $06 (90:DC58's record), its end point (dp $02/$04), life (dp $08), a
## pending power (7E:23D1), then its spawn arm by +$0A (90:D98A).
func spawn_effect() -> int:
	var entry := spawn_effect_record()
	if entry < 0:
		return -entry
	put16(entry + 0x0020, get16(0x0002))
	put16(entry + 0x0022, get16(0x0004))
	put16(entry + 0x0024, get16(0x0008))
	var pending := get16(0x23D1)
	if pending != 0:
		put16(entry + 0x0028, pending)
		put16(0x23D1, 0)
	var definition := get16(0x0006)
	run_spawn_arm(entry, rom16(EFFECT_ARMS + rom16(0x90000A + definition)), definition)
	return entry

## 90:DCC7 (port-108): an effect from the definition dp $06 (90:DC58's record) with its height (+$1E, definition
## +$10) and frame arm (+$26, definition +$0C), then its spawn arm by +$08 (90:D98A).
func spawn_effect_at() -> int:
	var entry := spawn_effect_record()
	if entry < 0:
		return -entry
	var definition := get16(0x0006)
	put16(entry + 0x001E, rom16(0x900010 + definition))
	put16(entry + 0x0026, rom16(0x90000C + definition))
	run_spawn_arm(entry, rom16(EFFECT_ARMS + rom16(0x900008 + definition)), definition)
	return entry

## 90:DD84 (port-108): the effect's start point to 1/16 pixels, its life (+$24, definition +$12) and its velocity
## (+$20 x, +$22 y) of the definition's speed (+$0E) along its direction (+$1A: the eight directions from up,
## clockwise; 90:DDAB).
func launch_effect(entry: int, definition: int) -> void:
	put16(entry + 0x0014, w16(get16(entry + 0x0014) << 4))
	put16(entry + 0x0016, w16(get16(entry + 0x0016) << 4))
	put16(entry + 0x0024, rom16(0x900012 + definition))
	var speed := rom16(0x90000E + definition)
	var back := w16(-speed)
	var step: Array = EFFECT_DIRECTION_STEPS[(get16(entry + 0x001A) >> 1) & 7]
	put16(entry + 0x0020, [0, speed, back][int(step[0])])
	put16(entry + 0x0022, [0, speed, back][int(step[1])])

## Per direction (up, up-right, right, down-right, down, down-left, left, up-left): the x and y velocity as
## 0 (none), 1 (the speed) or 2 (its negative).
const EFFECT_DIRECTION_STEPS := [[0, 2], [1, 2], [1, 0], [1, 1], [0, 1], [2, 1], [2, 0], [2, 2]]

## 90:819A (port-108): the effect record `entry` starts the animation script of the set `record` (C4:record: the
## script word, its bank byte and the selector bits): selector bit 15 offsets the set by the direction in eight
## ways (90:81B3, table 90:816B), else bit 14 in the coarse four-way form (90:815B); the script restarts (90:817B:
## cursor and script word, frame timer 0, delay 1).
func set_effect_animation(entry: int, record: int, direction: int) -> void:
	var selector := rom16(ANIM_SET_RECORDS + 2 + record)
	if selector & 0x8000:
		record = w16(record + rom16(EFFECT_DIRECTION_OFFSETS_8 + direction))
	elif selector & 0x4000:
		record = w16(record + rom16(EFFECT_DIRECTION_OFFSETS + direction))
	var script := rom16(ANIM_SET_RECORDS + record)
	put16(entry + 0x0003, script)
	put16(entry + 0x0000, script)
	put16(entry + 0x000E, 0)
	put8(entry + 0x0002, rom8(ANIM_SET_RECORDS + 2 + record))
	put8(entry + 0x0005, 1)

## 90:DC58: the next effect record from the ring (7E cursor), owned by the current object: its direction, palette
## line, the start point (dp $46/$48/$4A), its power (definition +$16, else the owner's) and +$2A, and a palette by
## definition +$02. Returns the record (negative when the run stopped).
func spawn_effect_record() -> int:
	var entry := get16(EFFECT_CURSOR)
	put16(EFFECT_CURSOR, EFFECT_FIRST if w16(entry + 0x002C) >= EFFECT_END else w16(entry + 0x002C))
	var owner := get16(SLOT)
	put16(entry + OBJ_FLAGS, owner)
	put16(entry + 0x001A, slot16(owner, OBJ_DIRECTION))
	put16(entry + 0x000C, slot16(owner, 0x000C))
	put16(entry + 0x0014, get16(PROBE_X))
	put16(entry + 0x0016, get16(PROBE_Y))
	put16(entry + 0x0018, get16(0x004A))
	var definition := get16(0x0006)
	var value := rom16(0x900016 + definition)
	if value == 0:
		value = entity_power(owner)
	put16(entry + 0x0028, value)
	put16(entry + 0x002A, rom16(0x900014 + definition))
	var animation := rom16(0x900000 + definition)
	if animation != 0:
		set_effect_animation(entry, animation, get16(entry + 0x001A))
		if not errors.is_empty():
			return -entry
	var palette := rom16(0x900002 + definition)
	if palette != 0:
		put16(entry + 0x000C, find_palette_line(palette))
	return entry

func bolt_effect(entry: int) -> void:
	var life := w16(get16(entry + 0x0024) - 1)
	put16(entry + 0x0024, life)
	if below(life, 0):
		put16(entry + OBJ_FLAGS, 0)
		return
	put16(PROBE_X, w16(get16(entry + 0x0014) - get16(CAMERA_X)))
	put16(PROBE_Y, w16(get16(entry + 0x0016) - get16(CAMERA_Y)))
	put16(0x003E, w16(get16(entry + 0x0020) - get16(CAMERA_X)))
	put16(0x0040, w16(get16(entry + 0x0022) - get16(CAMERA_Y)))
	put16(0x0006, get16(entry + 0x000C) | 0x0030)
	bolt_walk()

## 91:CA79: the bolt walk from the start (dp $46/$48) to the end (dp $3E/$40), a sprite per segment; the
## segment records are the frame table C9:060A (dp $2E/$30).
func bolt_walk() -> void:
	put16(0x002E, 0x060A)
	put16(0x0030, 0x00C9)
	while bolt_step():
		SpriteSys.run(self, 0x809032)          # 91:CA89: the single-frame emit (80:9032)

## 91:CA90: one segment toward the end point; false when the larger leg left is under 12 pixels.
func bolt_step() -> bool:
	put16(0x0002, w16(get16(0x003E) - get16(PROBE_X)))
	put16(0x0004, w16(get16(0x0040) - get16(PROBE_Y)))
	var direction := direction_of(get16(0x0002), get16(0x0004))
	put16(0x0002, direction)
	var leg := get16(SCRATCH)
	var other := get16(SCRATCH2)
	if leg < other:
		leg = other
	if leg < 0x000C:
		return false
	# the jitter: half the low 7 bits of a draw, less $20 with the shifted-out bit as the carry, plus the
	# direction with that subtraction's no-borrow as the carry, rounded down to a multiple of 8
	var draw7: int = random_draw(0x91CAB3, true).value & 0x007F   # the leg test above passed: its bit is set
	var spread := (draw7 >> 1) - 0x0020 - (1 - (draw7 & 1))
	var jitter := (w16(spread) + direction + (1 if spread >= 0 else 0)) & 0x00F8
	put16(0x0002, jitter)
	var record := (get8(0x0030) << 16) + get16(0x002E) + w16(jitter - (jitter >> 3))
	put16(0x0002, get16(PROBE_X))
	put16(0x0004, get16(PROBE_Y))
	put16(0x0026, rd16(record))
	put16(0x0028, rd16(record + 2))
	put16(PROBE_X, w16(rd16(record + 3) + get16(PROBE_X)))
	put16(PROBE_Y, w16(rd16(record + 5) + get16(PROBE_Y)))
	return true

## 80:AEAB: the direction (0..255 around the circle, 0 = +x) of the offset (dx, dy): the octant from the signs and
## the larger leg, the tangent table at the smaller leg over the larger; the legs stay in dp $12 (x) and $14 (y).
func direction_of(dx: int, dy: int) -> int:
	var x_negative := below(dx, 0)
	var ax := w16(-dx) if x_negative else dx
	put16(SCRATCH, ax)
	var y_negative := below(dy, 0)
	var ay := w16(-dy) if y_negative else dy
	put16(SCRATCH2, ay)
	if below(ay, ax):
		var t := tangent(ay, SCRATCH)
		if not x_negative:
			return w16(-t) if y_negative else t
		return w16(t - 0x0080) if y_negative else w16(0x0080 - t)
	var t := tangent(ax, SCRATCH2)
	if not x_negative:
		return w16(t - 0x0040) if y_negative else w16(0x0040 - t)
	return w16(0xFFC0 - t) if y_negative else w16(t + 0x0040)

## The tangent step of 80:AEAB: (the low byte of the smaller leg << 6) divided by the low byte of the larger leg's
## cell, looked up in the 80:8B25 table (a byte per quotient).
func tangent(smaller: int, larger_cell: int) -> int:
	divide(((smaller & 0xFF) << 6) & 0x3FC0, get8(larger_cell))
	return rom16(DIRECTION_TABLE + rd16(0x804214)) & 0x00FF


# ---- object-script interpreter ---------------------------------------------------------------------
func run_scripts(slot: int) -> void:
	put_slot16(slot, OBJ_TICKS, w16(slot16(slot, OBJ_TICKS) + 1))
	put16(SCRIPT_PTR, slot16(slot, OBJ_CURSOR))
	put8(SCRIPT_PTR + 2, get8(slot + OBJ_BANK))
	var tick_end := false
	var exhausted := true
	for budget in 4096:
		var raw := script_byte()
		advance_script(1)
		var target := 0x900000 | rom16(SCRIPT_HANDLERS + (raw & 0x7F) * 2)
		run_handler(target, raw & 0x7F, slot, (raw & 0x80) != 0)
		if not errors.is_empty():
			return
		if raw & 0x80:
			tick_end = true
			exhausted = false
			break
	if exhausted:
		stop("90:80D2 opcode budget exhausted")
		return
	var duration := (get8(slot + OBJ_DURATION) - 1) & 0xFF
	put8(slot + OBJ_DURATION, duration)
	if duration == 0:
		put8(slot + OBJ_DURATION, 1)
		save_cursor(slot)

## 90:8CF3: the window pattern's sprite, from the script's long-pointer table.
func shop_style_icon(slot: int) -> void:
	put16(0x06, get16(slot + 0x0C) | 0x0030)
	var pattern := w16(get16(0x0B15) - 0x1F64) >> 3
	put16(0x12, pattern)
	var index := (pattern >> 1) + pattern
	var source := script_cursor()
	put16(0x26, rd16((source & 0xFF0000) | ((source + index) & 0xFFFF)))
	put16(0x27, rd16((source & 0xFF0000) | ((source + index + 1) & 0xFFFF)))
	advance_script(0x001B)
	put16(0x02, 0x00E0)
	put16(0x04, 0x0010)
	SpriteSys.run(self, 0x809032)


## 90:8D32: the active currency's sprite from the script's long-pointer table; a second icon for the shop.
## The table itself stays in the imported ROM. This handler consumes its table, not another opcode.
func shop_currency_icons(slot: int) -> void:
	put16(0x06, get16(slot + 0x0C) | 0x0030)
	var source := script_cursor()
	var index := get8(0x2348)
	var at := (source & 0xFF0000) | ((source + index) & 0xFFFF)
	put16(0x26, rd16(at))
	put16(0x27, rd16((source & 0xFF0000) | ((source + index + 1) & 0xFFFF)))
	advance_script(0x000C)
	if get16(0x05AB) & 0x0001:
		put16(0x02, 0x00E8)
		put16(0x04, 0x0014)
		SpriteSys.run(self, 0x809032)
		if not errors.is_empty():
			return
	put16(0x02, 0x0060)
	put16(0x04, 0x00A2)
	SpriteSys.run(self, 0x809032)


## 90:8872 (port-172): the part-list opcode fills the object's part-list record (+$86) from the script stream
## (8F:C997): a part count (into the record +2), then runs of a repeat count and a three-byte frame pointer, the
## run's pointer written into that many 14-byte part entries (from the record +4, the pointer at +0..+2) until the
## count is used up; the cursor ends past the last run. dp $16 / $18 / $1A..$1C hold the count, the run and the
## pointer as the original leaves them.
func handler_part_list(slot: int) -> void:
	var record := slot16(slot, OBJ_PART_LIST)
	var bank := get8(SCRIPT_PTR + 2) << 16
	var at := get16(SCRIPT_PTR)
	put16(SCRIPT_PTR, 0)
	var parts := rd8(bank + at)
	at = w16(at + 1)
	put16(record + 0x0002, parts)
	put16(0x0016, parts)
	var entry := w16(record + 0x0004)
	var reading := true
	while true:
		if reading:
			put16(0x0018, rd8(bank + at))
			at = w16(at + 1)
			put16(0x001A, rd16(bank + at))
			put16(entry, get16(0x001A))
			at = w16(at + 1)
			put16(0x001B, rd16(bank + at))
			put16(entry + 1, get16(0x001B))
			at = w16(at + 2)
		else:
			put16(entry, get16(0x001A))
			put16(entry + 1, get16(0x001B))
		put16(0x0016, w16(get16(0x0016) - 1))
		if get16(0x0016) == 0:
			break
		entry = w16(entry + 0x000E)
		put16(0x0018, w16(get16(0x0018) - 1))
		reading = get16(0x0018) == 0
	put16(SCRIPT_PTR, at)


## 90:88B3 (port-172): one part entry of the object's part-list record from the script stream (8F:C873): a byte
## offset into the record picks the entry, then a word into its +3, a word into +4 (over the first word's upper
## byte) and a word into +$C; the cursor ends six bytes on. dp $12 keeps the record.
func handler_part_entry(slot: int) -> void:
	var record := slot16(slot, OBJ_PART_LIST)
	put16(0x0012, record)
	var bank := get8(SCRIPT_PTR + 2) << 16
	var at := get16(SCRIPT_PTR)
	var entry := w16(record + rd8(bank + at))
	at = w16(at + 1)
	put16(SCRIPT_PTR, 0)
	put16(entry + 0x0003, rd16(bank + at))
	at = w16(at + 1)
	put16(entry + 0x0004, rd16(bank + at))
	at = w16(at + 2)
	put16(entry + 0x000C, rd16(bank + at))
	at = w16(at + 2)
	put16(SCRIPT_PTR, at)


## 90:8880 (port-172): the part-list frame opcode: the object's part-list record (+$86) takes its frame step
## (8F:C89A, part_list_step), then the record's first entry's positions (+$0B and +$0D: x and y of the entry at +4),
## each sign-extended, into the object's +$42 and +$44 (the object reread from dp $4C after the step).
func handler_part_list_frame(slot: int) -> void:
	part_list_step(slot16(slot, OBJ_PART_LIST))
	if not errors.is_empty():
		return
	var current := rd16(DP_CURRENT_SLOT)
	var record := slot16(current, OBJ_PART_LIST)
	put_slot16(current, 0x0042, signed_byte(get8(record + 0x000B)))
	put_slot16(current, 0x0044, signed_byte(get8(record + 0x000D)))


## 8F:C89A (port-172): one frame of a part-list record: each of its parts (the count word at +2; 14-byte entries
## from +4) eases both axes toward their targets. Per axis the entry holds a step counter, a position word (fraction
## byte, then the position byte), a speed byte and a target byte: x at +4, +6/+7, +$A, +$C; y at +5, +8/+9, +$B, +$D.
## dp $42 counts the parts down (0 at the end).
func part_list_step(record: int) -> void:
	var parts := get16(record + 0x0002)
	if parts == 0:
		stop("8F:C89A part-list record with no parts (the count wraps) not transcribed")
		return
	put16(0x0042, parts)
	var entry := w16(record + 0x0004)
	for part in parts:
		part_axis_step(entry, 0x0004, 0x0006, 0x000A, 0x000C)
		part_axis_step(entry, 0x0005, 0x0008, 0x000B, 0x000D)
		entry = w16(entry + PART_ENTRY_SIZE)
		put16(0x0042, w16(parts - part - 1))


## One axis of one part entry (8F:C8AE for x, 8F:C918 for y; the original runs it with D = $2100, so its direct-page
## operands are the PPU multiplier's ports). A counter below 3 lands the position on the target (fraction and speed
## cleared). Otherwise the counter counts down, and the step is, on the PPU multiplier, the middle word of the
## distance left (target less position, a signed byte) times the new count's weight plus the middle word of the
## speed times the new count's decay; the step adds onto the position word and the speed becomes the step / 16,
## rounded. dp $16 keeps the distance's term.
func part_axis_step(entry: int, counter: int, position: int, speed: int, target: int) -> void:
	var count := get8(entry + counter)
	if count < 3:
		put8(entry + position + 1, get8(entry + target))
		put8(entry + position, 0)
		put8(entry + speed, 0)
		return
	count -= 1
	put8(entry + counter, count)
	ppu_multiply(rom16(PART_EASE_WEIGHTS + 2 * count), get8(entry + target) - get8(entry + position + 1))
	put16(0x0016, rd16(0x002135))
	ppu_multiply(rom16(PART_SPEED_DECAYS + 2 * count), get8(entry + speed))
	var step := w16(rd16(0x002135) + get16(0x0016))
	put16(entry + position, w16(get16(entry + position) + step))
	put8(entry + speed, (((step >> 3) + 1) >> 1) & 0xFF)


## The PPU multiplier as 8F:C89A works it: the signed word into $211B (low byte, then high byte), then the signed
## byte into $211C; the product reads back at $2134..$2136.
func ppu_multiply(word: int, byte: int) -> void:
	store(0x00211B, word & 0xFF, 1)
	store(0x00211B, (word >> 8) & 0xFF, 1)
	store(0x00211C, byte & 0xFF, 1)


## One opcode: `tick_end` is the opcode's bit 7 (the original's dispatch shifts it into the carry the handler sees).
func run_handler(target: int, opcode: int, slot: int, tick_end: bool) -> void:
	match target:
		0x908872:
			handler_part_list(slot)
		0x908880:
			handler_part_list_frame(slot)
		0x9088B3:
			handler_part_entry(slot)
		0x908CF3:
			shop_style_icon(slot)
		0x908D32:
			shop_currency_icons(slot)
		0x90835F:
			# port-104: the wait's duration from the script byte after the opcode
			put8(slot + OBJ_DURATION, script_byte())
			advance_script(1)
			save_cursor(slot)
		0x908371:
			put8(slot + OBJ_DURATION, opcode)
			save_cursor(slot)
		0x908381:
			handler_random_wait(slot, tick_end)
		0x9083B1:
			handler_state(slot)
		0x90841D:
			put8(slot + 0x0008, opcode + 0xA9)
			put_slot16(slot, 0x0006, script_word())
			advance_script(2)
		0x908434:
			put8(slot + 0x0009, script_byte())
			advance_script(1)
			put_slot16(slot, 0x000A, script_word())
			advance_script(2)
		0x908458:
			handler_reset(slot)
		0x908AE5:
			# port-165: the script's restart point := the cursor after this opcode (two byte stores)
			put8(slot + 0x0003, get8(SCRIPT_PTR))
			put8(slot + 0x0004, get8(SCRIPT_PTR + 1))
		0x908791:
			# port-165: a word operand (an icon's colour record); while the formula screen is open ($0B27 not 0) the
			# opcode only steps over it. Outside the screen the colours load (91:CD0B, 90:CF10): set aside by name.
			advance_script(2)
			if get16(0x0B27) == 0:
				stop("90:87A0 (the object's colour record outside the formula screen: 91:CD0B, 90:CF10) is not transcribed")
		0x90844C:
			# port-107: the object's +$82 byte := the script byte
			put8(slot + 0x0082, script_byte())
			advance_script(1)
		0x908B05:
			# port-107: the object's word at the script byte's offset := the script word after it
			put16(0x0012, slot)
			var field := script_byte()
			advance_script(1)
			put16(w16(slot + field), script_word())
			advance_script(2)
		0x908B71:
			# port-110: three bytes of the object from the script byte's offset := 0 (dp $12 the object)
			put16(0x0012, slot)
			var cleared := w16(slot + script_byte())
			put8(cleared, 0)
			put16(w16(cleared + 1), 0)
			advance_script(1)
		0x908B86:
			# port-110: the object's byte at the script byte's offset += the next script byte
			put16(0x0012, slot)
			var byte_field := w16(slot + script_byte())
			advance_script(1)
			put8(byte_field, (get8(byte_field) + script_byte()) & 0xFF)
			advance_script(1)
		0x908B9E:
			# port-110: the object's word at the script byte's offset += the script word after it
			put16(0x0012, slot)
			var word_field := w16(slot + script_byte())
			advance_script(1)
			put16(word_field, w16(get16(word_field) + script_word()))
			advance_script(2)
		0x908BBA:
			# port-110: the script jumps to the script word (inside its bank)
			put16(SCRIPT_PTR, script_word())
		0x908832:
			# port-110: the palette record (script word) into the fixed line 6 (90:CE9B); the object's +$0C word := 6
			put_slot16(slot, 0x000C, fixed_palette_line_6(script_word()))
			advance_script(2)
		0x908848:
			# port-110: the palette record (script word) into the fixed line 4 (90:CEB5), the object's +$0C and +$74
			# bytes := 4 (90:CE38)
			var line := fixed_palette_line_4(script_word())
			put8(slot + 0x000C, line)
			put8(slot + 0x0074, line)
			advance_script(2)
		0x90885F:
			# port-110: the palette record (script word) in the cache (90:CD7F -> 90:CDA3): +$74 := $0404 first, then
			# the line into the object's +$0C, +$74 and +$75 bytes
			var record := script_word()
			put_slot16(slot, 0x0074, 0x0404)
			var cached := int(palette_line_of(record).line)
			put8(slot + 0x000C, cached)
			put8(slot + 0x0074, cached)
			put8(slot + 0x0075, cached)
			advance_script(2)
		0x908C83:
			handler_four_frames(slot)
		0x908BC3:
			handler_count_down(slot)
		0x908C0E:
			handler_linked_gate(slot)
		0x90848A:
			put_slot16(slot, 0x0016, script_word())
			advance_script(2)
		0x90849A:
			put_slot16(slot, 0x002E, 0)
			put_slot16(slot, OBJ_AUX, slot16(slot, OBJ_AUX) & 0xFDFF)
		0x9084AC:
			if slot16(slot, OBJ_HEALTH) == 0:
				object_defeated(slot)
			elif slot16(slot, OBJ_DAMAGE) == 0:
				put_slot16(slot, OBJ_STATE, slot16(slot, OBJ_STATE) & 0xFB87)
		0x9085AD:
			put_slot16(slot, 0x0042, script_word())
			advance_script(2)
			put_slot16(slot, 0x0044, script_word())
			advance_script(2)
		0x908671:
			handler_step(slot)
		0x9086AE:
			if slot16(slot, MAP_WORD) & 0x2000:
				put16(0x0002, 0)
				var direction := slot16(slot, OBJ_DIRECTION)
				put16(0x0004, direction)
				move_entity(rd16(DP_CURRENT_SLOT))
		0x90872A:
			# port-108: an effect at an offset from the object: the definition word (dp $06), signed byte offsets to
			# x and y (dp $46/$48) and a signed byte times 16 onto +$1E (dp $4A), then 90:DCC7
			put16(0x0006, script_word())
			advance_script(2)
			put16(PROBE_X, w16(slot16(slot, 0x001A) + signed_byte(script_byte())))
			advance_script(1)
			put16(PROBE_Y, w16(slot16(slot, 0x001C) + signed_byte(script_byte())))
			advance_script(1)
			put16(0x004A, w16((signed_byte(script_byte()) << 4) + slot16(slot, OBJ_WALK_LOW)))
			advance_script(1)
			spawn_effect_at()
		0x908C6C:
			# port-108: the boy's idle countdown drawn anew (8F:B23E: 1200 + a random 0..2047 + the draw's add-one
			# bit) when the object is the boy (the compare that selects him leaves the carry set for the draw)
			if slot == anim_BOY_RECORD:
				var timer: Array = anim_random_draw(0x8FB23E, true)
				anim_put_word(anim_IDLE_COUNTDOWN, (int(timer[0]) & 0x07FF) + 0x04B0 + (1 if timer[1] else 0))
		0x9086C8:
			# port-108: while either walk word is nonzero, the duration word (+$05) counts up
			if slot16(slot, OBJ_WALK_LOW) | slot16(slot, OBJ_WALK_HIGH):
				put16(slot + OBJ_DURATION, w16(get16(slot + OBJ_DURATION) + 1))
		0x9086D9:
			if slot16(slot, OBJ_WALK_LOW) >= get16(AMBIENT_WAIT):
				# a word increment: the duration byte and the byte after it (+$06) as one 16-bit cell
				put16(slot + OBJ_DURATION, w16(get16(slot + OBJ_DURATION) + 1))
		0x9086EA:
			var value := script_word()
			put_slot16(slot, OBJ_WALK_HIGH, value if below(slot16(slot, OBJ_WALK_LOW), 0x0640) else 0)
			advance_script(2)
		0x908782:
			put_slot16(slot, OBJ_CURSOR, slot16(slot, OBJ_RESTART))
			put16(SCRIPT_PTR, slot16(slot, OBJ_RESTART))
		0x9087BF:
			handler_area_step(slot)
		0x908815:
			if not footprint_is_blocked(rd16(DP_CURRENT_SLOT)):
				# 90:881D: select the type's default set, then resume from the object's
				# resulting cursor and bank (the set may have kept the existing script).
				anim_set_stand_animation()
				var current := get16(SLOT)
				put16(SCRIPT_PTR, slot16(current, OBJ_CURSOR))
				put16(SCRIPT_PTR + 1, get16(current + 1))
		0x90885F:
			request_palette(script_word(), rd16(DP_CURRENT_SLOT))
			advance_script(2)
		0x9088C1, 0x9088F8:
			handler_sound_word(slot, target == 0x9088C1)
		0x908926, 0x908953:
			handler_sound_id(slot, target == 0x908953)
		0x90878F, 0x908790:
			pass
		_:
			absent(0x9080EC, target)

## 90:84C4 (port-110): an object whose health reached 0. A pending defeat thread (+$68 bit 9) starts first: the
## thread +$66 owned by the object (8C:D232 -> 8C:D241), its +9 word $0200. An enemy (a slot below the party's,
## 7E:4E89) then gives its experience and money and swaps to its defeat script (90:855F). A party member (port-157)
## whose defeat thread started leaves the rest to that thread; one without falls (90:84E9). The party then takes the
## step's common tail (90:84B1): with no damage pending (+$76) the state word drops its hit bits.
func object_defeated(slot: int) -> void:
	var thread_pending := (slot16(slot, 0x0068) & 0x0200) != 0
	start_defeat_thread(slot)
	if slot < PARTY_FIRST_SLOT:
		enemy_defeated(slot)
		return
	if not thread_pending:
		party_member_falls(slot)
		if not errors.is_empty():
			return
	if slot16(slot, OBJ_DAMAGE) == 0:
		put_slot16(slot, OBJ_STATE, slot16(slot, OBJ_STATE) & 0xFB87)

## 90:84E9 (port-157): a party member falls with no defeat thread of its own. Its status effects end (91:BA16), and
## the boy (any member but the dog, 7E:4F37) hands his slot to the pass's scene state 7E:143E: the next frame-logic
## pass runs the party's fall scene (8E:E124) before the VM. A member whose second-chance word (+$AC) is set gets
## up again with health 1 instead (90:84F0); no recording reaches that arm yet (a named stop).
func party_member_falls(slot: int) -> void:
	if slot16(slot, PARTY_SECOND_CHANCE) != 0:
		stop("90:84F0 a party member's second chance (+$AC) not transcribed")
		return
	end_status_effects(slot)
	if not errors.is_empty():
		return
	if slot != DOG_SLOT:
		put16(SCENE_STATE, slot)

## 91:BA16 (port-157, port-201): the object takes its own palette line back (90:CDFF), then each of its
## status-effect words (+$46, +$4C, +$52, +$58; $FFFF: none) in turn: a running effect ends (91:BA61) and the word
## empties.
func end_status_effects(slot: int) -> void:
	restore_own_palette_line(slot)
	for effect in STATUS_EFFECT_WORDS:
		var word := slot16(slot, effect)
		if word != 0xFFFF:
			end_status_effect(slot, word)
			if not errors.is_empty():
				return
			put_slot16(slot, effect, 0xFFFF)

## 91:BA61 (port-201): the status effect `word` of the object ends: dp $60 / $62 point at the object's +$48 / +$4A,
## 7E:15D4 is $FFFF while the effect's end arm runs (the arm table 91:AE13, 4 bytes per effect id = word & $7FFF),
## then the effect's palette bits come off the object (91:B9F0). Arms no recording reaches are named stops.
func end_status_effect(slot: int, word: int) -> void:
	var id := word & 0x7FFF
	put16(0x0060, w16(slot + 0x0048))
	put16(0x0062, w16(slot + 0x004A))
	put16(STATUS_END_RUNNING, 0xFFFF)
	var arm := rom16(STATUS_EFFECT_TABLE + id)
	match arm:
		0xB3A9:
			end_arm_unbind(slot)
		0xB287:
			pass        # an arm that only returns
		_:
			stop("91:BA61 status effect end arm %04X not transcribed" % arm)
			return
	put16(STATUS_END_RUNNING, 0)
	drop_status_palette(slot, id)

## 91:B3A9 (port-201): an end arm: the object's +$14 drops bit 14 and the status effect $60 comes off its words
## (91:B896 with the carry clear).
func end_arm_unbind(slot: int) -> void:
	put_slot16(slot, 0x0014, slot16(slot, 0x0014) & 0xBFFF)
	remove_status_effect(slot, 0x0060)

## The carry-clear arm of 91:B896 (port-201): the status effect `id` comes off the object. dp $12 := id, dp $02 := 0;
## its palette bits come off first (91:B9F0); the first status-effect word holding the effect (bit 15 ignored)
## empties ($FFFF, its two data words 0) and dp $02 counts it. Returns the carry the original leaves: set when a word
## held it, else clear after the object takes its own palette line back (90:CDFF). The carry-set arm (91:B93C) is
## not transcribed (no recording reaches it).
func remove_status_effect(slot: int, id: int) -> bool:
	put16(0x0012, id)
	put16(0x0002, 0)
	drop_status_palette(slot, id)
	for effect in STATUS_EFFECT_WORDS:
		var word := slot16(slot, effect)
		if word != 0xFFFF and (word & 0x7FFF) == get16(0x0012):
			put16(0x0002, w16(get16(0x0002) + 1))
			put_slot16(slot, effect, 0xFFFF)
			put_slot16(slot, effect + 2, 0)
			put_slot16(slot, effect + 4, 0)
			return true
	restore_own_palette_line(slot)
	return false

## 91:B9F0 (port-201): a party member's palette after a status effect `id`: only for the slots the party words
## 7E:0F40 / 7E:0F42 name, and only when the effect's palette bits (91:AE15 + id) are not 0: the bits come off the
## member (90:C9B7), then the member takes its own palette line back (90:CDFF; dp $12 kept across it).
func drop_status_palette(slot: int, id: int) -> void:
	if slot != get16(PARTY_SLOT_A) and slot != get16(PARTY_SLOT_B):
		return
	var bits := rom16(STATUS_EFFECT_TABLE + 2 + id)
	if bits == 0:
		return
	clear_palette_bits(slot, bits)
	var kept := get16(0x0012)
	restore_own_palette_line(slot)
	put16(0x0012, kept)

## 90:C9B7 (port-201): the palette bits `bits` come off the member's +$9A (dp $16 holds the inverted mask); when
## none is left, +$9E clears and the member's base colours (16 words of bank $90 at its palette record word, the boy
## 7E:0A2F for the slot 7E:0F40 names, else the dog 7E:0A79) go back into its staged palette line.
func clear_palette_bits(slot: int, bits: int) -> void:
	var mask := bits ^ 0xFFFF
	put16(0x0016, mask)
	var left := slot16(slot, 0x009A) & mask
	put_slot16(slot, 0x009A, left)
	if left != 0:
		return
	put_slot16(slot, 0x009E, 0)
	var boy := slot == get16(PARTY_SLOT_A)
	var source := 0x900000 + get16(BOY_PALETTE_RECORD if boy else DOG_PALETTE_RECORD)
	var stage := BOY_PALETTE_STAGE if boy else DOG_PALETTE_STAGE
	for k in range(0, 0x20, 2):
		put16(stage + k, rom16(source + k))

## 90:CDFF (port-157): the object's line +$75 goes back into +$0C and +$74; a party member's own line ($0C the boy,
## $0E the dog) reloads the member's palette record (7E:0A2F / 7E:0A79) into the cache (90:CF5D).
func restore_own_palette_line(slot: int) -> void:
	var line := get8(slot + 0x0075)
	put8(slot + 0x000C, line)
	put8(slot + 0x0074, line)
	if line == BOY_PALETTE_LINE or line == DOG_PALETTE_LINE:
		var record := get16(BOY_PALETTE_RECORD if line == BOY_PALETTE_LINE else DOG_PALETTE_RECORD)
		put16(PALETTE_RECORD_WORDS + line, record)
		copy_palette_record(record, line)

## The pending defeat thread of an object (+$68 bit 9): the bit clears and the thread +$66 starts owned by the object
## (8C:D232 -> 8C:D241) with its +9 word $0200.
func start_defeat_thread(slot: int) -> void:
	if slot16(slot, 0x0068) & 0x0200:
		put_slot16(slot, 0x0068, slot16(slot, 0x0068) & 0xFDFF)
		var thread := anim_start_thread(slot16(slot, 0x0066), slot)
		put16(w16(thread + 0x0009), 0x0200)

## 90:855F (port-110): a defeated enemy: experience (8F:827A) and money (8F:8669), then a random draw against the
## type's drop chance (+$29 byte, dp $12): below it the object takes the drop (+$68 := 7E:0EA4, +$66 := 7E:0EAE) and
## the type's drop set (+$44), else its plain defeat set (+$42). A set restarts the object's script there (90:8139:
## only when it differs from the running one) and the script runs on from the object's cursor.
func enemy_defeated(slot: int) -> void:
	gain_party_experience(slot)
	if not errors.is_empty():
		return
	gain_money(slot)
	if not errors.is_empty():
		return
	var enemy_type := slot16(slot, 0x0060)
	var chance := rd16(0x8E0029 + enemy_type) & 0x00FF
	put16(0x0012, chance)
	var random := random_draw(0x908575, false)
	var record: int
	if (int(random.value) & 0x007F) < chance:
		put_slot16(slot, 0x0068, get16(0x0EA4))
		put_slot16(slot, 0x0066, get16(0x0EAE))
		record = rd16(0x8E0044 + enemy_type)
	else:
		record = rd16(0x8E0042 + enemy_type)
	if record == 0:
		return
	restart_script(slot, record)
	put16(SCRIPT_PTR, slot16(slot, OBJ_CURSOR))
	put8(SCRIPT_PTR + 2, get8(slot + OBJ_BANK))

## 90:8139: the object's script := the set `record` (C4:record word and bank byte) unless it already runs it: cursor
## and script word, frame timer 0, delay 1.
func restart_script(slot: int, record: int) -> void:
	var script := rom16(ANIM_SET_RECORDS + record)
	var bank := rom8(ANIM_SET_RECORDS + 2 + record)
	if script == slot16(slot, 0x0003) and bank == get8(slot + 0x0002):
		return
	put_slot16(slot, 0x0003, script)
	put_slot16(slot, OBJ_CURSOR, script)
	put_slot16(slot, 0x000E, 0)
	put8(slot + OBJ_BANK, bank)
	put8(slot + 0x0005, 1)

## 90:CE9B (port-110): the palette record `record` (A) into the fixed cache line 6 (fixed_palette_line). Returns 6.
func fixed_palette_line_6(record: int) -> int:
	return fixed_palette_line(record, FIXED_LINE_A)

## 90:CEB5 (port-110): the palette record `record` (A) into the fixed cache line 4, the listed objects drawn with
## line 4 sent back to their own lines first (fixed_palette_line). Returns 4.
func fixed_palette_line_4(record: int) -> int:
	return fixed_palette_line(record, FIXED_LINE_B)

## The shared body of the fixed-line entries 90:CE9B (line 6) and 90:CEB5 (line 4): a palette record into a fixed
## cache line (byte offset 6 or 4 of the record words 7E:127A): loaded (90:CF5D) only when the line holds another
## record; before line 4 takes a new one, every listed object drawn with line 4 goes back to its own line +$75
## (90:CED9 / 90:CEF9). Returns the line.
func fixed_palette_line(record: int, line: int) -> int:
	if get16(PALETTE_RECORD_WORDS + line) == record:
		return line
	if line == FIXED_LINE_B:
		for head in [ACTIVE_LIST_HEAD, INACTIVE_LIST_HEAD]:
			var listed := rd16(head)
			while listed != 0:
				if get8(listed + 0x0074) == FIXED_LINE_B:
					put8(listed + 0x0074, get8(listed + 0x0075))
					put8(listed + 0x000C, get8(listed + 0x0075))
				listed = slot16(listed, 0x005E)
	put16(PALETTE_RECORD_WORDS + line, record)
	copy_palette_record(record, line)
	return line

func handler_random_wait(slot: int, tick_end: bool) -> void:
	store(0x004202, script_byte(), 1)
	var random := random_draw(0x908389, tick_end)
	store(0x004203, random.value, 1)
	advance_script(1)
	put8(slot + OBJ_DURATION, (script_byte() + rd8(0x004217)) & 0xFF)
	advance_script(1)
	save_cursor(slot)

func handler_state(slot: int) -> void:
	if slot16(slot, 0x0088) != 0:
		# 90:83B8 (port-106): the pending link word: its bits (+$8A) into the linked thread's +9 word (8C:D3D9),
		# then both words cleared (TDC: the direct page is 0)
		set_link_bits(slot16(slot, 0x0088), slot16(slot, 0x008A))
		put_slot16(slot, 0x0088, 0)
		put_slot16(slot, 0x008A, 0)
	var state := slot16(slot, OBJ_STATE)
	if state & 0x0100:
		put_slot16(slot, OBJ_CURSOR, slot16(slot, OBJ_RESTART))
		put16(SCRIPT_PTR, slot16(slot, OBJ_RESTART))
	elif state & 0x0200:
		# 90:8406 (port-104): the flag word takes bit 0 (the object leaves the pass's runs)
		put_slot16(slot, OBJ_FLAGS, slot16(slot, OBJ_FLAGS) | 0x0001)
	elif slot16(slot, OBJ_HEALTH) == 0:
		# 90:83D8 (port-110): a pending defeat thread starts; an enemy is released (8F:B28F), a party member only
		# drops +$10 bit 6 like a living object
		start_defeat_thread(slot)
		if slot < PARTY_FIRST_SLOT:
			release_object(slot)
		else:
			put_slot16(slot, OBJ_FLAGS, slot16(slot, OBJ_FLAGS) & 0xFFBF)
	else:
		put_slot16(slot, OBJ_FLAGS, slot16(slot, OBJ_FLAGS) & 0xFFBF)

## 90:8C83 (port-110): four sprite frames in a column at the fixed screen point x $16, y $5C / $67 / $72 / $7D, each
## frame pointer three script bytes (dp $26..$28), drawn by the single-frame emit 80:9032 with the object's +$0C
## attribute bits | $30 (dp $06); only the first frame sets dp $02 and $06, the later ones dp $04 alone.
func handler_four_frames(slot: int) -> void:
	for row in [0x005C, 0x0067, 0x0072, 0x007D]:
		put16(0x0026, script_word())
		advance_script(1)
		put16(0x0027, script_word())
		advance_script(2)
		if row == 0x005C:
			put16(0x0006, slot16(slot, 0x000C) | 0x0030)
			put16(0x0002, 0x0016)
		put16(0x0004, row)
		SpriteSys.run(self, 0x809032)

## 90:8BC3 (port-107): a counted loop: the object's word at the script byte's offset counts down; at one the script
## goes on past its operands (the word stays one), otherwise the word takes the count and the script jumps to the
## cursor word that follows (the jump replaces the cursor word, its bank stays).
func handler_count_down(slot: int) -> void:
	put16(0x0012, slot)
	var counter := w16(slot + script_byte())
	var left := w16(get16(counter) - 1)
	if left == 0:
		advance_script(3)
		return
	put16(counter, left)
	advance_script(1)
	put16(SCRIPT_PTR, script_word())

## 90:8C0E (port-107): a jump on the linked object (+$80): when it is set, has its +$10 bit 8 and its +$16 bit 6, the
## script jumps to the cursor word that follows; otherwise it goes on past the word.
func handler_linked_gate(slot: int) -> void:
	var linked := slot16(slot, 0x0080)
	if linked != 0 and (get16(linked + 0x0010) & 0x0100) != 0 and (get16(linked + 0x0016) & 0x0040) != 0:
		put16(SCRIPT_PTR, script_word())
	else:
		advance_script(2)

func handler_reset(slot: int) -> void:
	put_slot16(slot, 0x0082, 0)
	if slot16(slot, 0x0016) & 0x0010:
		put_slot16(slot, 0x002E, 0)
		put_slot16(slot, OBJ_AUX, slot16(slot, OBJ_AUX) & 0xFDFF)
	for field in [0x0016, 0x0042, 0x0006, 0x0008, 0x000A]:
		put_slot16(slot, field, 0)
	put_slot16(slot, 0x0044, 0xFFF0)

func handler_step(slot: int) -> void:
	var operand := script_byte()
	var negative := (operand & 0x80) != 0
	var magnitude := ((~operand) & 0xFF) if negative else operand
	var speed := ((magnitude + get8(FRAME_RATE) + (1 if negative else 0)) & 0xFF) >> 2
	put16(0x0002, speed)
	var direction := slot16(slot, OBJ_DIRECTION) ^ (0x0008 if negative else 0)
	put16(0x0004, direction)
	move_entity(rd16(DP_CURRENT_SLOT))
	advance_script(1)

func handler_area_step(slot: int) -> void:
	var first := script_byte()
	var second := rd8(script_cursor() + 1)
	put16(PROBE_Y, w16(slot16(slot, 0x001C) + signed_byte(second)))
	put16(PROBE_X, w16(slot16(slot, 0x001A) + signed_byte(first)))
	put16(WALK_CLASS, slot16(slot, 0x0018))
	put16(0x004A, slot16(slot, OBJ_WALK_LOW))
	advance_script(2)
	put16(0x003E, script_byte() & 0xFF)
	advance_script(1)
	put16(0x0040, script_byte() & 0xFF)
	advance_script(1)
	run_attack(rd16(DP_CURRENT_SLOT))

func sound_bypass(slot: int) -> bool:
	return slot >= POOL_FIRST and slot < 0x4FE5 and (get8(slot + OBJ_AUX) & 0x20) != 0

func handler_sound_word(slot: int, leader_relative: bool) -> void:
	if sound_bypass(slot):
		return
	var value := script_word()
	if value != 0:
		var argument := w16(~(get16(0x4EB7) >> 2)) if leader_relative else value
		emit_sound(0x9088E9 if leader_relative else 0x908917, 0x8C84F1, 0x0030, argument)
	advance_script(2)

func handler_sound_id(slot: int, conditional: bool) -> void:
	if sound_bypass(slot):
		return
	var index := script_byte() * 2
	advance_script(1)
	if conditional:
		var random := random_draw(0x908971, false)            # the operand's doubling left the bit clear
		if (random.value & 0xC000) == 0:
			return
	var value := rom16(SOUND_IDS + index)
	if not below(value, 0):
		emit_sound(0x908980 if conditional else 0x90894A, 0x8C8662, value, slot)

# ---- creation, destruction, damage, and decimal digits ---------------------------------------------
func create_object() -> int:
	var slot := get16(FREE_HEAD)
	if slot == 0:
		stop("8F:B272 empty free list arm not transcribed")
		return 0
	put16(SLOT, slot)
	put16(FREE_HEAD, slot16(slot, OBJ_LINK))
	put_slot16(slot, OBJ_LINK, get16(INACTIVE_HEAD))
	put16(INACTIVE_HEAD, slot)
	put_slot16(slot, OBJ_FLAGS, 0x0200)
	bump16(ACTIVE_COUNT, 1)
	bump16(ACTIVE_TOTAL, 1)
	var map_word := map_tile_at(get16(PROBE_X), get16(PROBE_Y), 0)
	put16(WALK_CLASS, walk_class_for_tile(map_word))
	var definition := get16(0x0002)
	put_slot16(slot, OBJ_DEFINITION, definition)
	put_slot16(slot, OBJ_FLAGS, slot16(slot, OBJ_FLAGS) | get16(0x0008) | rom16(0x8E0005 + definition))
	put_slot16(slot, OBJ_DIRECTION, 0x0008)
	for field in [0x46, 0x4C, 0x52, 0x58, 0x6A, 0x6C, 0x66]:
		put_slot16(slot, field, 0xFFFF)
	for field in [0x06, 0x08, 0x0A, 0x3E, 0x12, 0x14, 0x82, 0x42, 0x44, 0x48, 0x4A,
			0x4E, 0x50, 0x54, 0x56, 0x5A, 0x5C, 0x68, 0x64, 0x76, 0x78, 0x7A, 0x7C,
			0x7E, 0x1E, 0x20, 0x80, 0x36, 0x38, 0x8C]:
		put_slot16(slot, field, 0)
	put16(0x15D4, 0)
	put16(0x08EA, 0)
	put_slot16(slot, 0x002E, 0x0400)
	put_slot16(slot, 0x0024, get16(0x2533))
	put16(0x2533, 0)
	put_slot16(slot, OBJ_HEALTH, rom16(0x8E000F + definition))
	put_slot16(slot, 0x002C, rom16(0x8E0011 + definition))
	put_slot16(slot, 0x0040, rom16(0x8E0017 + definition))
	if not below(get16(0x23DD), 0):
		stop("8F:B124 $23DD override arm not transcribed")
		return slot
	if get16(0x23DF) != 0x8000:
		stop("8F:B12F $23DF override arm not transcribed")
		return slot
	put_slot16(slot, 0x0026, get16(PROBE_X))
	put_slot16(slot, 0x0028, get16(PROBE_Y))
	set_entity_position(rd16(DP_CURRENT_SLOT))
	activation_test(slot)
	creation_condition = new_object_palette(get16(SLOT))
	return slot

## 90:CD19's transcribed arm returns its palette request's condition bit; the stop arms never return
## (the run is dead). The bit is 8F:B045's exit condition — its last call is the request, and the
## creation's tail (LDX, PLB, RTL and the spawn block's stores) compares nothing after it.
func palette_init(slot: int) -> bool:
	var definition := slot16(slot, OBJ_DEFINITION)
	if rom16(0x8E000B + definition) != 0:
		stop("90:CD28 definition +$0B arm not transcribed")
		return false
	var request := rom16(0x8E0009 + definition)
	if request == 0:
		stop("90:CD6B definition +$09 zero arm not transcribed")
		return false
	return request_palette(request, rd16(DP_CURRENT_SLOT))

func release_spawned(slot: int) -> void:
	var record := slot16(slot, OBJ_SPAWN_LINK)
	put16(record + 0x0008, 0)
	bump16(record + 0x000C, 1)
	free_object(slot)

func free_object(slot: int) -> void:
	var track := slot16(slot, OBJ_TRACK)
	if not below(track, 0):
		release_track(track)
		put_slot16(slot, OBJ_TRACK, NO_VALUE)
	if slot16(slot, OBJ_FLAGS) & 0x0100:
		sleep_object(slot)
	bump16(ACTIVE_COUNT, -1)
	bump16(ACTIVE_TOTAL, -1)
	for field in [0x10, 0x12, 0x14, 0x16, 0x24, 0x80, 0x36, 0x38, 0x2A]:
		put_slot16(slot, field, 0)
	var previous := INACTIVE_NODE
	var current := get16(INACTIVE_HEAD)
	while current != slot and current != 0:
		previous = current
		current = slot16(current, OBJ_LINK)
	if current == 0:
		stop("8F:B318 handle not on the list at $3DE1")
		return
	put16(previous + OBJ_LINK, slot16(slot, OBJ_LINK))
	var tail := FREE_NODE
	if get16(FREE_HEAD) != 0:
		tail = get16(FREE_HEAD)
		while slot16(tail, OBJ_LINK) != 0:
			tail = slot16(tail, OBJ_LINK)
	put16(tail + OBJ_LINK, slot)
	put_slot16(slot, OBJ_LINK, 0)

## 8F:C150 (port-110): a missed blow (+$12 bit 6, set by the hit roll 8F:B99B) clears its mark; a living object
## that is not passive shows it: its type's miss animation set (8E:0048 + type, a scripted set, +$78 cleared), else
## the miss text task (90:D87B with $FFFF in colour $017F). Returns the carry it leaves (the set's, or the text's).
func miss_hook(slot: int, entry_bit: bool) -> bool:
	put_slot16(slot, OBJ_STATE, slot16(slot, OBJ_STATE) & 0xFFBF)
	if slot16(slot, 0x0016) & 0x0001:
		return entry_bit
	if slot16(slot, OBJ_HEALTH) == 0:
		return entry_bit
	var record := rd16(0x8E0048 + slot16(slot, 0x0060))
	if record != 0:
		put_slot16(slot, 0x0078, 0)
		return bool(anim_set_scripted_animation(slot, record)[2])
	damage_task(slot, 0xFFFF, 0x017F)
	return true

## 8F:C185: the state hook. A dead object drops its hit bits; a pending hit (+$12 bit $0400) is consumed; else the
## damage +$76 comes off the health (floored at 0), a damage number when $0EBA bit 4 asks, the party records'
## status bar, and a knocked object re-enters its script from its definition's hit record (+$40, 90:8124).
## Returns the condition bit the original leaves for the animation step (its carry): the last unsigned test made.
func state_hook(slot: int, entry_bit: bool) -> bool:
	if slot16(slot, OBJ_HEALTH) == 0:
		put_slot16(slot, OBJ_STATE, slot16(slot, OBJ_STATE) & 0xFB87)
		put_slot16(slot, OBJ_DAMAGE, 0)
		return entry_bit
	var state := slot16(slot, OBJ_STATE)
	if state & 0x0400:
		put_slot16(slot, OBJ_STATE, state & 0xFBFF)
		if slot16(slot, 0x0068) & 0x0100:
			# 8C:D232: the object's own thread starts and takes the tested bit; the slot search leaves the bit clear
			anim_start_object_thread(slot, 0x0100)
			return false
		return entry_bit
	put16(DAMAGE_SOUND, state)
	put_slot16(slot, OBJ_STATE, state & 0xFB87)
	if (slot16(slot, 0x0016) & 1) and slot16(slot, OBJ_DAMAGE) == 0:
		return entry_bit
	var health := w16(slot16(slot, OBJ_HEALTH) - slot16(slot, OBJ_DAMAGE))
	put_slot16(slot, OBJ_HEALTH, 0 if below(health, 0) else health)
	if get16(DAMAGE_SOUND) & 0x0010:
		damage_task(slot, slot16(slot, OBJ_DAMAGE), 0x017F)
	var party_member := slot >= 0x4E89
	var condition_bit := party_member
	if party_member:
		put_slot16(slot, 0x00AA, slot16(slot, OBJ_DAMAGE))
		if slot16(slot, 0x008E) != 0:
			condition_bit = anim_draw_counter(slot)
	put_slot16(slot, OBJ_DAMAGE, 0)
	if slot16(slot, OBJ_HEALTH) != 0:
		var stay := false
		if slot16(slot, 0x0016) & 1:
			stay = (slot16(slot, OBJ_FLAGS) & 0x0040) != 0
		if not stay:
			stay = (get16(DAMAGE_SOUND) & 0x0020) == 0
		if stay:
			return condition_bit
	var timer := slot16(slot, OBJ_TIMER)
	if timer != 0:
		# the original indexes the facing it flips by the timer VALUE ($22 + timer), and stores it on the object
		put_slot16(slot, OBJ_DIRECTION, get16(timer + OBJ_DIRECTION) ^ 0x0008)
	put_slot16(slot, OBJ_FLAGS, (slot16(slot, OBJ_FLAGS) & 0xDFFE) | 0x0040)
	put_slot16(slot, OBJ_STATE, slot16(slot, OBJ_STATE) & 0xFCFF)
	if party_member:
		put_slot16(slot, OBJ_AUX, slot16(slot, OBJ_AUX) | 0x0400)
	put_slot16(slot, 0x0078, 0)
	# the hit record is read through the bus: a party member's definition lies in low WRAM (the bank-$8E mirror)
	return restart_after_hit(slot, rd16(0x8E0040 + slot16(slot, OBJ_DEFINITION)))

## 90:8124: the hit record is an animation set: it replaces the script unless that one is running (anim.gd's
## general form: one script, or one per facing). Returns the bit the set's compare leaves.
func restart_after_hit(slot: int, pointer: int) -> bool:
	return bool(anim_set_animation(slot, pointer)[2])

func damage_task(slot: int, value: int, colour: int) -> void:
	put16(SCRATCH, value)
	put16(SCRATCH2, colour)
	var task := 0x0051
	while task >= 0:
		if slot == get16(task + 0x0ECE) and colour == get16(task + 0x0EE3):
			var program := get16(task + 0x0ECC)
			if program != 0:
				# a live number task of the same object and colour takes the new value into its sum (90:D899)
				if program < 0xD68E and not below(get16(task + 0x0EE1), 0):
					if below(value, 0):
						return
					put16(task + 0x0EE1, w16(value + get16(task + 0x0EE1)))
					number_digits(task)
					return
				put16(task + 0x0ECC, 0)
		task = w16(task - 0x001B)
		if below(task, 0):
			break
	var ring := w16(get16(TASK_CURSOR) - 0x001B)
	if below(ring, 0):
		ring = 0x0051
	put16(TASK_CURSOR, ring)
	put16(ring + 0x0ECA, 0)
	put16(ring + 0x0ECE, slot)
	put16(ring + 0x0EE3, colour)
	put16(ring + 0x0EE1, value)
	if value == 0xFFFF:
		# 90:D8DD (port-110): the miss text program
		put16(ring + 0x0ECC, 0xD69E)
		put8(ring + 0x0ED0, 1)
		put8(ring + 0x0ED1, 0)
		put8(ring + 0x0EDC, 0x1E)
		put8(ring + 0x0ED2, 0)
		put8(ring + 0x0ED7, 0x14)
		return
	put16(ring + 0x0ECC, 0xD67A)
	put8(ring + 0x0ED1, 0)
	put8(ring + 0x0ED2, 0)
	put8(ring + 0x0ED7, 0x12)
	put16(ring + 0x0ED3, 0)
	put16(ring + 0x0ED8, 0x1614)
	put16(ring + 0x0ED5, 0)
	put16(ring + 0x0EDA, 0x1511)
	number_digits(ring)


## 90:D925: a number task's digits (80:870C of its value +$EE1): their count, then the digit bytes from dp $02; a
## value of 50 or more draws its digits from glyphs 10 further on, of 150 or more 20 further (and one more byte).
func number_digits(task: int) -> void:
	var digits := decimal_digits(get16(task + 0x0EE1))
	put8(task + 0x0ED0, digits[1])
	put8(task + 0x0EDC, get8(0x0002))
	put16(task + 0x0EDD, get16(0x0003))
	put16(task + 0x0EDF, get16(0x0005))
	var value := get16(task + 0x0EE1)
	if value >= 0x0096:
		put16(task + 0x0EDC, w16(0x1414 + get16(task + 0x0EDC)))
		put16(task + 0x0EDE, w16(0x1414 + get16(task + 0x0EDE)))
		put8(task + 0x0EE0, (0x14 + get8(task + 0x0EE0)) & 0xFF)
	elif value >= 0x0032:
		put16(task + 0x0EDC, w16(0x0A0A + get16(task + 0x0EDC)))
		put16(task + 0x0EDE, w16(0x0A0A + get16(task + 0x0EDE)))

## 80:870C: the decimal digits of value, lowest last, into dp $02.. (a $FF end mark after them) through the
## hardware divider; returns [the leading digit, the digit count].
func decimal_digits(value: int) -> Array:
	var count := 1
	for power in [10, 100, 1000, 10000]:
		if value >= power:
			count += 1
	put8(0x0002 + count, 0xFF)
	var remaining := value
	for index in range(count - 1, -1, -1):
		divide(remaining, 10)
		remaining = rd16(0x804214)
		put8(0x0002 + index, rd8(0x804216))
	return [remaining, count]
