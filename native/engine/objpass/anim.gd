## anim.gd — the animation step 8F:CBB3 of the object pass (port-066, port-070): readable native logic. The step,
## the routines its header lists and the object-type handlers of the 8F:CB75 table (port-070) are functions on the
## game state in the original WRAM layout (rd16/wr16 by address); ROM tables are read by address from the gated
## image. The type handlers are dispatched on the table's value (anim_type_handler). Routines no recording ran are
## set aside (native/checks/reference/setaside/objpass/anim.gd); entering one stops by name. The block-form
## transcription the rewrite replaced is the test oracle native/checks/reference/objpass/anim.gd (never loaded at
## run time). Code outside this file enters it only through the seams marked `# seam` (README.md).
extends "res://engine/entity/entity.gd"

# ==== readable ====================================================================================================

## Routines no recording ran (port-066 and port-070 coverage: anim.gd's own dispatcher, default demo + two High
## sessions), moved to native/checks/reference/setaside/objpass/anim.gd. Entering one stops by name.
const anim_SET_ASIDE := {
	0x808597: "clear_request_bits 80:8597",
	0x8CD232: "start_linked_thread 8C:D232",
	0x8CD241: "start_thread 8C:D241",
	0x8CD2FD: "queue_thread 8C:D2FD",
	0x8FA893: "release_track_of_slot 8F:A893",
	0x8FA8A7: "release_track_and_store 8F:A8A7",
	0x8FA8B0: "store_track_handle 8F:A8B0",
	0x8FAB9E: "find_object_ahead 8F:AB9E",
	0x8FAC35: "probe_walk_class_around 8F:AC35",
	0x9082A8: "turn_draining_alert 90:82A8",
}

## A call into a set-aside routine from readable code: the named stop.
func anim_enter_set_aside(entry: int) -> void:
	anim_set_aside_stop(entry)

## The one named stop for a set-aside routine.
func anim_set_aside_stop(entry: int) -> int:
	stop("set aside: %s" % anim_SET_ASIDE[entry])
	return -1


# ---- the animation step (8F:CBB3) ---------------------------------------------------------------------------------
## 8F:CBB3: one animation step of the object `slot` (dp $4C), called once per object per pass. It keeps the entry
## flags / state / status words (7E:0EB8..0EBC) and clears their per-step bits, sets the default step length (5;
## none for state bit 12), raises an alive object's alert level (+$2E, by its type's rate up to $400; the leader
## reaching it cues 7E:0B47) and the waiting party member's alert, then picks the behaviour: a script-chosen animation
## keeps running; an object on a track (+$6C) steps along it; a halted object (+$10 bits 0 and 5) stands; a party
## member, or an object without status bits 12..15, runs its type's handler (the 8F:CB75 table) on the current
## animation script byte; the others idle. Returns true when the type handler ran (its return is the step's own,
## anim_run_type_handler).
func anim_step(slot: int) -> bool:
	var flags := anim_field(slot, anim_F_FLAGS)
	anim_put_word(anim_ENTRY_FLAGS, flags)
	anim_put_field(slot, anim_F_FLAGS, flags & ~anim_BIT_WALKING & 0xFFFF)
	var state := anim_field(slot, anim_F_STATE)
	anim_put_word(anim_ENTRY_STATE, state)
	state &= 0xFFF8
	anim_put_field(slot, anim_F_STATE, state)
	anim_put_field(slot, anim_F_MOVING, 0 if state & 0x1000 else anim_DEFAULT_STEP)
	anim_raise_alert(slot)
	if slot >= anim_BOY_RECORD and slot != anim_word(anim_LEADER_SLOT):
		if slot == anim_DOG_RECORD:
			anim_raise_party_alert(anim_DOG_RECORD, anim_DOG_LEVEL, anim_DOG_ALERT_RATE)
		else:
			anim_raise_party_alert(anim_BOY_RECORD, anim_BOY_LEVEL, anim_BOY_ALERT_RATE)
	if anim_word(anim_ENTRY_FLAGS) & anim_BIT_SCRIPTED:
		return false
	var condition := anim_field(slot, anim_F_CONDITION)
	anim_put_word(anim_ENTRY_CONDITION, condition)
	anim_put_field(slot, anim_F_CONDITION, condition & 0xFBFF)
	var linked := anim_field(slot, anim_F_LINKED)
	if linked != 0 and not (anim_field(linked, anim_F_MODE) & 0x0010):
		anim_put_field(slot, anim_F_LINKED, 0)
	var path := anim_field(slot, anim_F_PATH_TRACK)
	if not anim_negative(path):
		anim_put_word(DP_TRACK, path)
		anim_follow_track(true)
		slot = anim_word(anim_CUR_SLOT)
		if anim_field(slot, anim_F_CONDITION) & 0x0800:
			anim_set_turn_animation()
		else:
			anim_set_walk_animation()
		return false
	if anim_field(slot, anim_F_FLAGS) & 0x0021:
		anim_set_stand_animation()
		return false
	if slot < anim_BOY_RECORD and (anim_field(slot, anim_F_CONDITION) & 0xF000):
		anim_idle(slot)
		return false
	var handler := rd16(anim_TYPE_DEFS | ((anim_TYPE_HANDLER + anim_field(slot, anim_F_TYPE)) & 0xFFFF))
	anim_put_word(anim_SCRIPT_CURSOR, anim_field(slot, anim_F_CURSOR))
	anim_put_word(anim_SCRIPT_CURSOR + 1, anim_field(slot, anim_F_CURSOR + 1))
	var cursor := anim_word(anim_SCRIPT_CURSOR) | (anim_byte(anim_SCRIPT_CURSOR + 2) << 16)
	anim_run_type_handler(slot, handler, rd16(cursor) & 0xFF)
	return true

## 8F:CBD9: an alive object (+$2A) not held by mode bits 3/4 grows its alert level by its type's rate until $400;
## the leader reaching it cues 7E:0B47. A dead object's level is zero.
func anim_raise_alert(slot: int) -> void:
	if anim_field(slot, anim_R_COUNTER) == 0:
		anim_put_field(slot, anim_F_ALERT, 0)
		return
	if anim_field(slot, anim_F_MODE) & 0x0018:
		return
	var level := anim_field(slot, anim_F_ALERT)
	if not anim_below(level, anim_ALERT_LEVEL):
		return
	level = (level + anim_type_word(slot, anim_TYPE_ALERT_RATE)) & 0xFFFF
	if not anim_below(level, anim_ALERT_LEVEL):
		if slot == anim_word(anim_LEADER_SLOT):
			anim_put_word(anim_ALERT_CUE, 0x000F)
		level = anim_ALERT_LEVEL
	anim_put_field(slot, anim_F_ALERT, level)

## 8F:CC1B / 8F:CC43: the waiting party member's alert level (from $400 on) grows by its rate less 3 up to the cap
## for its level setting (8F:DD5D table).
func anim_raise_party_alert(member: int, level_cell: int, rate_cell: int) -> void:
	var alert := anim_field(member, anim_F_ALERT)
	if anim_below(alert, anim_ALERT_LEVEL):
		return
	var cap := rd16(anim_ALERT_CAPS + anim_word(level_cell))
	if not anim_below(alert, cap):
		return
	var raised := (alert + anim_word(rate_cell) + 0xFFFD) & 0xFFFF
	anim_put_field(member, anim_F_ALERT, raised if anim_below(raised, cap) else cap)

## 8F:D284: an idle object (status bits 12..15): bit 12 holds the animation frame one more frame; bit 13 stands;
## else a waiting object (state $16) counts its wait down, and when it runs out (or for any other state) it turns to
## a random facing and either waits again (random 30..61 frames, the RNG's add-one bit folded in) with its type's
## walking set or stands (state 7, the type's alternative set, or standing).
func anim_idle(slot: int) -> void:
	var condition := anim_field(slot, anim_F_CONDITION)
	if condition & 0x1000:
		anim_put_byte(slot + anim_F_DELAY, anim_byte(slot + anim_F_DELAY) + 1)
		return
	if condition & 0x2000:
		anim_set_stand_animation()
		return
	var state := anim_field(slot, anim_F_STATE_ID)
	if state == anim_STATE_WAITING:
		var left := (anim_field(slot, anim_F_WAIT) - 1) & 0xFFFF
		anim_put_field(slot, anim_F_WAIT, left)
		if not anim_negative(left):
			return
	var draw: Array = anim_random_draw(0x8FD2A3, state >= anim_STATE_WAITING)
	anim_put_field(slot, anim_F_FACING, int(draw[0]) & 0x000E)
	if anim_word(RNG_STATE) & 0x0070:
		anim_put_field(slot, anim_F_WAIT, (anim_word(RNG_STATE + 1) & 0x001F) + 0x001E + (1 if draw[1] else 0))
		anim_put_field(slot, anim_F_STATE_ID, anim_STATE_WAITING)
		var walking := 0 if anim_negative(anim_word(RNG_STATE)) else anim_type_word(slot, anim_TYPE_WALK)
		if walking != 0:
			anim_set_animation(slot, walking)
		else:
			anim_set_stand_animation()
		return
	anim_put_field(slot, anim_F_STATE_ID, anim_STATE_IDLE)
	var other := anim_type_word(slot, anim_TYPE_IDLE_SET)
	if other != 0:
		anim_set_scripted_animation(slot, other)
	else:
		anim_set_stand_animation()


# ---- cells, fields and tables ------------------------------------------------------------------------------------
const anim_WRAM := 0x7E0000
const anim_CUR_SLOT := 0x004C                # dp: the object the step works on
const anim_DELTA_X := 0x0002                 # dp: a vector handed to the facing test (x, y)
const anim_DELTA_Y := 0x0004
const anim_ANIM_SETS := 0xC40000             # animation sets: script pointer word, bank byte / selector word at +2
const anim_FACING_OFFSETS := 0x90815B        # per facing: the offset of a facing-selected script inside a set
const anim_TYPE_DEFS := 0x8E0000             # per object type (the slot's +$60 word): definition words, bus bank $8E
const anim_TYPE_STAND := 0x0032              # type word: the standing animation set
const anim_TYPE_WALK := 0x0034               # type word: the walking animation set
const anim_TYPE_TURN := 0x0036               # type word: the turning animation set
# object slot fields (byte offsets from the slot address)
const anim_F_CURSOR := 0x0000                # animation cursor word (+$02 its bank byte)
const anim_F_CURSOR_BANK := 0x0002
const anim_F_SCRIPT := 0x0003                # the running animation script (word; its bank is the cursor's)
const anim_F_DELAY := 0x0005                 # frames left on the current animation frame (byte)
const anim_F_FRAME_TIMER := 0x000E
const anim_F_FLAGS := 0x0010
const anim_F_FACING := 0x0022
const anim_F_TYPE := 0x0060
const anim_F_MOVING := 0x0064                # low byte: the object moved this step
const anim_BIT_SCRIPTED := 0x0040           # flags: the animation was chosen by a script
const anim_F_TRACK := 0x006A                 # the object's track (path.gd's track records; top bit: none)
const anim_DX := 0x0012                      # dp scratch: x distance (8-bit helpers: the x byte, then the y byte)
const anim_DY := 0x0014                      # dp scratch: y distance
const anim_PROBE_X := 0x0046                 # dp: a probe point and its walk class
const anim_PROBE_Y := 0x0048
const anim_PROBE_CLASS := 0x0044
const anim_TRACK_WAIT := 0x56                # track record word cleared when the track gets a new goal
const anim_SCRATCH := 0x0016                 # dp scratch word
const anim_RANDOM_BITS := 0x0E96             # random bit reservoir (a set top bit marks its end)
const anim_WANDER_TURNS := 0x8FDAB6          # per random pick (even 0..$3E): the turn a wandering object adds
const anim_ENTRY_FLAGS := 0x0EB8             # the stepped object's +$10 / +$12 / +$14 words as the step found them
const anim_ENTRY_STATE := 0x0EBA
const anim_ENTRY_CONDITION := 0x0EBC
const anim_F_STATE := 0x0012                 # state bits (the low byte: heading bits)
const anim_STATE_HEADING := 0x04             # state byte: heading for a waypoint
const anim_BIT_WALKING := 0x0800            # flags: walking along a track
const anim_DIRECTION := 0x000E               # dp: the direction byte toward the next waypoint
const anim_STEP_OFFSET_X := 0x8F9D3D         # per step direction: the pixel offset into the target cell (x, y)
const anim_STEP_OFFSET_Y := 0x8F9D4A
const anim_SYSTEM := 0x800000                # bus bank $80 (the status-bar code's data bank: low WRAM and the I/O ports)
const anim_BOY_RECORD := 0x4E89              # the party records (object slots)
const anim_HUD_HOLD := 0x2261                # bits: hold the boy's (2) / the dog's (1) counter
const anim_HOLD_BOY := 0x0002
const anim_HOLD_DOG := 0x0001
const anim_HUD_STATE := 0x0B29               # bit 0: the status bar is shown
const anim_R_ROW_BUFFER := 0x008E            # party record: its status-bar row buffer (a low-WRAM address)
const anim_R_COUNTER := 0x002A               # party record: the counter shown (current)
const anim_TYPE_MAXIMUM := 0x000F            # type word: the counter's maximum
const anim_ROW_BUFFER := 0x000E              # dp: the row buffer being drawn
const anim_VRAM_TARGET := 0x002E             # dp: VRAM word address of a transfer
const anim_TRANSFER_SOURCE := 0x0026         # dp: source address / bank of a transfer
const anim_TRANSFER_BANK := 0x0028
const anim_DIGITS := 0x0002                  # dp: decimal digits (80:870C), a byte with bit 7 ends them
const anim_MULTIPLIER := 0x4202              # the hardware multiplier (factors $4202/$4203, product $4216)
const anim_PRODUCT := 0x4216
const anim_TILE_BLANK := 0x2BE9              # status-bar tiles: blank, the digit 0, the slash
const anim_TILE_DIGIT0 := 0x2BEC
const anim_TILE_SLASH := 0x2BF8
const anim_ROW_BYTES := 0x000E               # bytes of a counter row transfer
const anim_TRANSFER_MODE := 0x0106           # bit 7: VRAM transfers go out at once (else the NMI ring takes them)
const anim_DMA_BUSY := 0x0F3C
const anim_RING := 0x013F                    # the NMI transfer ring and its end index
const anim_RING_END := 0x013D
const anim_REACH := 0x0006                   # dp: the reach of a spotting test
const anim_ALERT_LEVEL := 0x0400             # +$2E at or above: the object is alert
const anim_F_ALERT := 0x002E
const anim_TYPE_REACH := 0x0013              # type words: reach box, spotting chance (per RNG byte), size
const anim_TYPE_SPOT_CHANCE := 0x0015
const anim_TYPE_SIZE := 0x000D
const anim_BOY_SLOT := 0x0F40                # the party's objects (0: absent) and the leader
const anim_DOG_SLOT := 0x0F42
const anim_LEADER_SLOT := 0x0F44
const anim_PARTY_PAIR := 0x01BE              # boy record xor dog record: the other member of the pair
const anim_FORCED_TARGET := 0x1451
const anim_ACTIVE_HEAD := 0x3DDF             # the active object list (linked by +$5E)
const anim_TARGET_REACH := 0x8FD7CB          # per aggression level (x 2): the reach of a target
const anim_F_TARGET := 0x0024
const anim_F_LINKED := 0x0080
const anim_F_LINK := 0x005E
const anim_F_POINT_X := 0x0042               # an object's target point offset
const anim_F_POINT_Y := 0x0044
const anim_F_CONDITION := 0x0014
const anim_F_LAYER := 0x0018
const anim_F_ALTITUDE := 0x001E
const anim_F_HEIGHT := 0x0020
const anim_F_HOME_X := 0x0026                # home position and range
const anim_F_HOME_Y := 0x0028
const anim_F_HOME_RANGE := 0x0040
const anim_F_STATE_ID := 0x0078              # the behaviour state number
const anim_STATE_RETURNING := 0x0006
const anim_BIT_ANCHORED := 0x0400
const anim_PACE_SWITCH := 0x23C3             # nonzero: the short pursuit thresholds
const anim_PURSUIT_BUDGET := 0x146C          # pursuit route-cost thresholds
const anim_PURSUIT_RUN := 0x146E
const anim_PURSUIT_CHASE := 0x1470
const anim_PURSUIT_NEAR := 0x1472
const anim_STATE_SEEKING := 0x0001
const anim_STATE_PURSUING := 0x0002
const anim_PACE_GO_ON := 0                     # the pursuit steps 8F:D1A0 decides (anim_pace_decide)
const anim_PACE_FOLLOW_TURN := 1
const anim_PACE_RESEEK := 2
const anim_PACE_RUN := 3
const anim_PACE_STEP := 4
const anim_PACE_CHASE := 5
const anim_DOG_RECORD := 0x4F37
const anim_BOY_LEVEL := 0x0B0B               # the party members' alert level settings and rates
const anim_DOG_LEVEL := 0x0B0F
const anim_BOY_ALERT_RATE := 0x0A54
const anim_DOG_ALERT_RATE := 0x0A9E
const anim_ALERT_CAPS := 0x8FDD5D            # per level setting: the alert cap
const anim_ALERT_CUE := 0x0B47
const anim_TYPE_ALERT_RATE := 0x002E
const anim_TYPE_HANDLER := 0x0003            # type word: its handler's index in the 8F:CB75 table
const anim_TYPE_IDLE_SET := 0x003A           # type word: the idle animation set
const anim_TYPE_HANDLERS := 0x8FCB75         # the object-type handlers (a word per handler index, bank $8F)
const anim_SCRIPT_CURSOR := 0x005D           # dp: the animation script cursor (24-bit)
const anim_DEFAULT_STEP := 0x0005
const anim_F_PATH_TRACK := 0x006C            # a scripted path's track (path.gd ENTITY_TRACK)
const anim_F_WAIT := 0x007E
const anim_STATE_WAITING := 0x0016
const anim_STATE_IDLE := 0x0007
const anim_F_MODE := 0x0016                  # mode bits
const anim_MODE_FREE := 0x0004               # mode: turns freely (any random facing)
const anim_NEAR := 0x000F                    # distances below 16 are "near" (the bits above them clear)


# ---- memory by original address (WRAM bank $7E for cells and slots) --------------------------------------------
func anim_word(cell: int) -> int:
	return rd16(anim_WRAM | cell)

func anim_put_word(cell: int, value: int) -> void:
	store(anim_WRAM | cell, value & 0xFFFF, 2)

func anim_byte(cell: int) -> int:
	return rd8(anim_WRAM | cell)

func anim_put_byte(cell: int, value: int) -> void:
	store(anim_WRAM | cell, value & 0xFF, 1)

func anim_field(slot: int, field: int) -> int:
	return anim_word(slot + field)

func anim_put_field(slot: int, field: int, value: int) -> void:
	anim_put_word(slot + field, value)

func anim_type_word(slot: int, field: int) -> int:
	return rd16(anim_TYPE_DEFS | ((field + anim_field(slot, anim_F_TYPE)) & 0xFFFF))

## "a is below b": the top bit of the 16-bit difference (the original's CMP + N; overflow ignored).
static func anim_below(a: int, b: int) -> bool:
	return ((a - b) & 0x8000) != 0

static func anim_negative(value: int) -> bool:
	return (value & 0x8000) != 0

## The two's complement of a 16-bit value (DEC A, EOR #$FFFF).
static func anim_negate(value: int) -> int:
	return (0 - value) & 0xFFFF


# ---- animation sets (90:811B .. 90:8298) -------------------------------------------------------------------------
## 90:8124: point the object at the animation script the set `record` names. A set either names one script, or one
## per facing: selector bit 15 = consecutive entries of 2 x facing bytes (the two additions fold the first's carry
## into the second, as the original's ADC pair), bit 14 = the offset from the facing table. The cursor restarts only
## when the chosen script differs from the running one (word, then bank byte). Returns [entry, restarted].
func anim_set_animation(slot: int, record: int) -> Array:
	var selector := rd16(anim_ANIM_SETS + 2 + record)
	var entry := record
	if anim_negative(selector):
		var facing := anim_field(slot, anim_F_FACING)
		var first := record + facing
		var spill := 1 if first > 0xFFFF else 0
		entry = (first + anim_field(slot, anim_F_FACING) + spill) & 0xFFFF
	elif selector & 0x4000:
		entry = (record + rd16(anim_FACING_OFFSETS + anim_field(slot, anim_F_FACING))) & 0xFFFF
	var script := rd16(anim_ANIM_SETS + entry)
	var running := anim_field(slot, anim_F_SCRIPT)
	var bank := rd8(anim_ANIM_SETS + 2 + entry)
	# The current bank participates only after the script-word comparison ties.
	# A different script restarts without reading that byte of the old cursor.
	var running_bank := anim_byte(slot + anim_F_CURSOR_BANK) if script == running else 0
	if script == running and bank == running_bank:
		return [entry, false, true]
	# port-110: the carry the set leaves (a caller hands it on): the unequal compare's, word first, then bank
	var carry := script >= running if script != running else bank >= running_bank
	anim_put_field(slot, anim_F_SCRIPT, script)
	anim_put_field(slot, anim_F_CURSOR, script)
	anim_put_field(slot, anim_F_FRAME_TIMER, 0)
	anim_put_byte(slot + anim_F_CURSOR_BANK, rd8(anim_ANIM_SETS + 2 + entry))
	anim_put_byte(slot + anim_F_DELAY, 1)
	return [entry, true, carry]

## 90:811B: a script-chosen animation: mark the object, then set it.
func anim_set_scripted_animation(slot: int, record: int) -> Array:
	anim_put_field(slot, anim_F_FLAGS, anim_field(slot, anim_F_FLAGS) | anim_BIT_SCRIPTED)
	return anim_set_animation(slot, record)

## 90:824B / 90:8279 / 90:828E: the current object's own animation from its type: the moving set `moving_field`
## when it moved this step (none: always standing), else the standing set.
func anim_set_type_animation(moving_field: int) -> Array:
	var slot := anim_word(anim_CUR_SLOT)
	var type := anim_field(slot, anim_F_TYPE)
	var field := anim_TYPE_STAND
	if moving_field != anim_TYPE_STAND and (anim_field(slot, anim_F_MOVING) & 0xFF) != 0:
		field = moving_field
	return anim_set_animation(slot, rd16(anim_TYPE_DEFS | ((field + type) & 0xFFFF)))

func anim_set_walk_animation() -> void:
	anim_set_type_animation(anim_TYPE_WALK)

func anim_set_turn_animation() -> void:
	anim_set_type_animation(anim_TYPE_TURN)

func anim_set_stand_animation() -> void:
	anim_set_type_animation(anim_TYPE_STAND)


# ---- tracks (8F:9828 .. 8F:98C6) --------------------------------------------------------------------------------
## 8F:9828: the current object's track into dp $4E: its own, else the head of the free list, taken (owner set, flags
## cleared) and restarted at the object's cell. Returns the track (top bit set: none was free).
func anim_acquire_track() -> int:
	var slot := anim_word(anim_CUR_SLOT)
	var track := anim_field(slot, anim_F_TRACK)
	if not anim_negative(track):
		anim_put_word(DP_TRACK, track)
		return track
	track = anim_word(TRACK_FREE)
	if anim_negative(track):
		anim_put_word(DP_TRACK, track)
		return track
	anim_put_word(TRACK_FREE, anim_word(WAYPOINTS + track))
	anim_put_word(TRACK_BASE + TRACK_SLOT + track, slot)
	anim_put_field(slot, anim_F_TRACK, track)
	anim_put_word(DP_TRACK, track)
	anim_put_word(TRACK_BASE + TRACK_FLAGS + track, 0)
	restart_track(track)
	return anim_word(DP_TRACK)

## 8F:9855: as 8F:9828, and a track it holds counts one cell from the goal as reached.
func anim_acquire_near_track() -> int:
	var track := anim_acquire_track()
	if not anim_negative(track):
		var flags := TRACK_BASE + TRACK_FLAGS + track
		anim_put_word(flags, anim_word(flags) | TRACK_NEAR_GOAL)
	return track

## 8F:98AF: give the object's track back to the free list. Returns the track it held (top bit: none).
func anim_release_slot_track(slot: int) -> int:
	var track := anim_field(slot, anim_F_TRACK)
	if anim_negative(track):
		return track
	anim_put_word(TRACK_BASE + TRACK_SLOT + track, 0)
	anim_put_word(WAYPOINTS + track, anim_word(TRACK_FREE))
	anim_put_word(TRACK_FREE, track)
	anim_put_field(slot, anim_F_TRACK, NO_VALUE)
	return track


# ---- goals (8F:A73B, 8F:A75B) ---------------------------------------------------------------------------------------
## 8F:A73B: aim the current track (dp $4E) at the object's own position and cell, then run the goal test (8F:A6D4,
## path.gd update_goal). The goal word and the class word overlap by a byte: written in the original's order.
func anim_aim_track_at_object(slot: int) -> int:
	var track := anim_word(DP_TRACK)
	anim_put_word(TRACK_BASE + TRACK_LAST_X + track, anim_field(slot, ENTITY_X))
	anim_put_word(TRACK_BASE + TRACK_LAST_Y + track, anim_field(slot, ENTITY_Y))
	anim_put_word(TRACK_BASE + TRACK_GOAL + 1 + track, anim_field(slot, ENTITY_CLASS))
	anim_put_word(TRACK_BASE + TRACK_GOAL + track, anim_field(slot, ENTITY_GRID_CELL))
	anim_put_word(TRACK_BASE + anim_TRACK_WAIT + track, 0)
	update_goal(track, false)
	return track

## 8F:A75B: aim the current track at the probe point dp $46/$48: its pixel position, its cell (pixels / 16) and the
## probe's walk class dp $44, then run the goal test.
func anim_aim_track_at_probe() -> int:
	var track := anim_word(DP_TRACK)
	var x := anim_word(anim_PROBE_X)
	anim_put_word(TRACK_BASE + TRACK_LAST_X + track, x)
	anim_put_word(TRACK_BASE + TRACK_GOAL + track, x >> 4)
	var y := anim_word(anim_PROBE_Y)
	anim_put_word(TRACK_BASE + TRACK_LAST_Y + track, y)
	anim_put_byte(TRACK_BASE + TRACK_GOAL + 1 + track, y >> 4)
	anim_put_byte(TRACK_BASE + TRACK_GOAL + 2 + track, anim_byte(anim_PROBE_CLASS))
	anim_put_word(TRACK_BASE + anim_TRACK_WAIT + track, 0)
	update_goal(track, false)
	return track


# ---- facing toward a point (8F:9D6E) -------------------------------------------------------------------------------
## 8F:9D6E: turn the object toward the point (x, y): one of the eight facings by the signs of the distances. A point
## on an axis faces straight and its distance is that axis's; a diagonal takes the smaller of the two magnitudes (the
## original's signed comparison). A distance below 16 is kept as the object's step; the object's own spot leaves
## the facing and clears the step. Returns [the distance (0 at the spot), the condition bit the original leaves
## (a diagonal: |x| not below |y| unsigned; else x not below the object's x, unsigned)].
func anim_face_point(slot: int, x: int, y: int) -> Array:
	var dy := (y - anim_field(slot, ENTITY_Y)) & 0xFFFF
	anim_put_word(anim_DY, dy)
	var own_x := anim_field(slot, ENTITY_X)
	var dx := (x - own_x) & 0xFFFF
	var x_not_below := (x & 0xFFFF) >= own_x
	anim_put_word(anim_DX, dx)
	var facing := 0
	var distance := -1               # -1: diagonal, the smaller magnitude decides
	if anim_negative(dx):
		dx = anim_negate(dx)
		anim_put_word(anim_DX, dx)
		if dy == 0:
			facing = DIR_LEFT
			distance = dx
		else:
			facing = DIR_DOWN_LEFT
			if anim_negative(dy):
				facing = DIR_UP_LEFT
	elif dx == 0:
		if dy == 0:
			anim_put_field(slot, anim_F_MOVING, 0)
			return [0, x_not_below]
		facing = DIR_DOWN
		if anim_negative(dy):
			facing = DIR_UP
		distance = dy
	else:
		if dy == 0:
			facing = DIR_RIGHT
			distance = dx
		else:
			facing = DIR_DOWN_RIGHT
			if anim_negative(dy):
				facing = DIR_UP_RIGHT
	if anim_negative(dy):
		dy = anim_negate(dy)
		anim_put_word(anim_DY, dy)
		if distance >= 0:
			distance = dy
	anim_put_field(slot, anim_F_FACING, facing)
	var bit := x_not_below
	if distance < 0:
		distance = dx if anim_below(dx, dy) else dy
		bit = dx >= dy
	if (distance & ~anim_NEAR & 0xFFFF) == 0:
		anim_put_field(slot, anim_F_MOVING, distance)
	return [distance, bit]


# ---- route cost (8F:AABC) -----------------------------------------------------------------------------------------
## 8F:AABC: the cost of the current track's route (dp $4E) against `budget` (its low byte), walked back from the end
## waypoint by waypoint: per step the larger of twice the row change and the column change, as the original's 8-bit
## signed arithmetic gives it (each change made non-positive, the smaller signed value wins, the sum kept in dp $12).
## Returns [value, within]: a track not yet arrived gives [0, true]; a sum that turns negative gives the budget,
## not within; else the cost and whether it fits (the subtraction's no-borrow). The value keeps the budget's high byte.
func anim_route_cost(budget: int) -> Array:
	anim_put_word(anim_DX, budget)
	var track := anim_word(DP_TRACK)
	if not (anim_word(TRACK_BASE + TRACK_FLAGS + track) & TRACK_ARRIVED):
		return [0, true]
	var high := budget & 0xFF00
	var limit := budget & 0xFF
	anim_put_byte(anim_DX, limit)
	anim_put_byte(anim_DY, limit)
	var at := (anim_word(TRACK_BASE + TRACK_END + track) - 5) & 0xFFFF
	while not anim_below(at, track):
		var doubled := (anim_waypoint_step(at) << 1) & 0xFF
		anim_put_byte(anim_DX + 1, doubled)
		at = (at - 1) & 0xFFFF
		var step := anim_waypoint_step(at)
		if not anim_below8(step, doubled):
			step = doubled
		var sum := (step + anim_byte(anim_DX)) & 0xFF
		if sum & 0x80:
			return [high | anim_byte(anim_DY), false]
		anim_put_byte(anim_DX, sum)
		at = (at - 2) & 0xFFFF
	var start := anim_byte(anim_DY)
	var left := anim_byte(anim_DX)
	return [high | ((start - left) & 0xFF), start >= left]

## One coordinate's change between the waypoint byte at `at` and the next waypoint's, made non-positive as the
## original's 8-bit sign test does (a positive change is negated; $80 stays).
func anim_waypoint_step(at: int) -> int:
	var change := (anim_byte(WAYPOINTS + at) - anim_byte(WAYPOINTS + 3 + at)) & 0xFF
	return change if change & 0x80 else (0x100 - change) & 0xFF

## "a is below b" on bytes: the top bit of the 8-bit difference.
static func anim_below8(a: int, b: int) -> bool:
	return ((a - b) & 0x80) != 0


# ---- facing of a vector, eight ways (8F:A9B6) -------------------------------------------------------------------
## 8F:A9B6: the facing of the vector dp $12 (x) / dp $14 (y), eight ways: equal magnitudes give a diagonal, else the
## larger axis wins (no x, or a larger y: up / down by the sign of y; a larger x: left / right by the sign of x).
## The magnitude of x is kept in dp $16. Also returns the condition bit the original leaves (its callers add it):
## the magnitude comparison's no-borrow, or `carry_in` when x is zero (no comparison is made).
func anim_facing8_of_delta(bit_in: bool) -> Array:
	var dx := anim_word(anim_DX)
	if dx == 0:
		return [DIR_UP if anim_negative(anim_word(anim_DY)) else DIR_DOWN, bit_in]
	var size_x := anim_negate(dx) if anim_negative(dx) else dx
	anim_put_word(anim_SCRATCH, size_x)
	var dy := anim_word(anim_DY)
	var size_y := anim_negate(dy) if anim_negative(dy) else dy
	var bit_out := size_y >= size_x
	if size_y == size_x:
		if anim_negative(anim_word(anim_DX)):
			return [DIR_UP_LEFT if anim_negative(anim_word(anim_DY)) else DIR_DOWN_LEFT, bit_out]
		return [DIR_UP_RIGHT if anim_negative(anim_word(anim_DY)) else DIR_DOWN_RIGHT, bit_out]
	if anim_below(size_y, size_x):
		return [DIR_LEFT if anim_negative(anim_word(anim_DX)) else DIR_RIGHT, bit_out]
	return [DIR_UP if anim_negative(anim_word(anim_DY)) else DIR_DOWN, bit_out]


# ---- following a track (8F:9BC6 .. 8F:9D6D, 8F:A914, 8F:A92E) ------------------------------------------------------
## 8F:9BC6 / 8F:9BD5: one step of the current object along its track (dp $4E); 8F:9BC6 first marks it walking.
## An inactive track turns it toward the track's last point; a track not yet arrived lets it wander about that
## point; at the route's end it stops. Otherwise it heads for the next waypoint: the direction from its cell, then a
## trial step from the first waypoint (path.gd try_step), and the facing and step length from the pixel distance
## to the target point (straight: the direction table's facing and repeat count; diagonal: eight-way by the bytes).
func anim_follow_track(mark_walking: bool) -> void:
	var track := anim_word(DP_TRACK)
	var slot := anim_word(anim_CUR_SLOT)
	if mark_walking:
		anim_put_field(slot, anim_F_FLAGS, anim_field(slot, anim_F_FLAGS) | anim_BIT_WALKING)
	var state := anim_word(TRACK_BASE + TRACK_FLAGS + track)
	if state & TRACK_INACTIVE:
		anim_face_point(slot, anim_word(TRACK_BASE + TRACK_LAST_X + track), anim_word(TRACK_BASE + TRACK_LAST_Y + track))
		if anim_field(slot, anim_F_MOVING) == 0:
			anim_enter_set_aside(0x8FA893)
		return
	if not (state & TRACK_ARRIVED):
		anim_put_field(slot, anim_F_FLAGS, anim_field(slot, anim_F_FLAGS) & ~anim_BIT_WALKING & 0xFFFF)
		anim_put_word(anim_PROBE_X, anim_word(TRACK_BASE + TRACK_LAST_X + track))
		anim_put_word(anim_PROBE_Y, anim_word(TRACK_BASE + TRACK_LAST_Y + track))
		anim_wander()
		return
	if track + 3 >= anim_word(TRACK_BASE + TRACK_END + track):
		anim_stop_walking(slot)
		return
	anim_put_word(anim_DX, anim_field(slot, ENTITY_GRID_CELL))
	var heading := anim_direction_to_waypoint(track, anim_DX)
	anim_put_byte(anim_DY, heading)
	if (heading >> 8) == 0:
		anim_stop_walking(slot)
		return
	anim_put_byte(slot + anim_F_STATE, anim_byte(slot + anim_F_STATE) | anim_STATE_HEADING)
	anim_put_word(CELL_POSITION, anim_word(WAYPOINTS + track))
	anim_put_byte(CELL_CLASS, anim_byte(WAYPOINTS + 2 + track))
	var direction := anim_direction_to_waypoint(track, CELL_POSITION)
	anim_put_byte(anim_DIRECTION, direction)
	var stepped := try_step(direction & 0x000E)
	slot = anim_word(anim_CUR_SLOT)
	var dx := 0
	var dy := 0
	if stepped:
		var step := anim_word(STEP_DIRECTION)
		dy = ((anim_byte(CELL_ROW) << 4) + rd8(anim_STEP_OFFSET_Y + step) - anim_byte(slot + ENTITY_Y)) & 0xFF
		anim_put_byte(anim_DX + 1, dy)
		dx = ((anim_byte(CELL_COLUMN) << 4) + rd8(anim_STEP_OFFSET_X + step) - anim_byte(slot + ENTITY_X)) & 0xFF
		anim_put_byte(anim_DX, dx)
	else:
		# the next waypoint's cell centre (the shifts take the condition bits along, as the original's ROL)
		var centre_y := ((anim_byte(WAYPOINTS + 4 + track) << 4) | 0x08) & 0xFF
		var own_y := anim_byte(slot + ENTITY_Y)
		dy = (centre_y - own_y) & 0xFF
		anim_put_byte(anim_DX + 1, dy)
		var centre_x := ((anim_byte(WAYPOINTS + 3 + track) << 4) | (0x08 if centre_y >= own_y else 0)) & 0xFF
		dx = (centre_x - anim_byte(slot + ENTITY_X)) & 0xFF
		anim_put_byte(anim_DX, dx)
	var facing := 0
	var length := 0
	if not (anim_byte(anim_DIRECTION) & 2):
		var straight := direction_value(dx, dy)
		facing = straight & 0xFF
		anim_put_byte(slot + anim_F_FACING, facing)
		length = anim_smaller_size() if facing & 2 else (straight >> 8) & 0xFF
	else:
		facing = anim_facing8_of_bytes(dx, dy)
		anim_put_byte(slot + anim_F_FACING, facing)
		if facing & 2:
			length = (0x100 - dx) & 0xFF if dx & 0x80 else dx
		else:
			length = anim_axis_distance()
	anim_put_byte(slot + anim_F_MOVING, length)

## The direction word (path.gd direction_value: the code and its repeat count) from the cell word at dp `cell`
## (column, row) to the track's second waypoint, as byte differences.
func anim_direction_to_waypoint(track: int, cell: int) -> int:
	var rows := (anim_byte(WAYPOINTS + 4 + track) - anim_byte(cell + 1)) & 0xFF
	var columns := (anim_byte(WAYPOINTS + 3 + track) - anim_byte(cell)) & 0xFF
	return direction_value(columns, rows)

## 8F:9C28: the object stops: no step length, not walking.
func anim_stop_walking(slot: int) -> void:
	anim_put_field(slot, anim_F_MOVING, 0)
	anim_put_field(slot, anim_F_FLAGS, anim_field(slot, anim_F_FLAGS) & ~anim_BIT_WALKING & 0xFFFF)

## 8F:9CD1: the eight-way facing of the byte distances (dx, dy): the axis facing when the other is zero, a diagonal
## when the magnitudes match, else the larger axis; the comparisons are the original's unsigned byte compares.
static func anim_facing8_of_bytes(dx: int, dy: int) -> int:
	if dx == 0:
		return DIR_UP if dy & 0x80 else DIR_DOWN
	if not (dx & 0x80):
		if dy == 0:
			return DIR_RIGHT
		if not (dy & 0x80):
			if dy == dx:
				return DIR_DOWN_RIGHT
			return DIR_DOWN if dy >= dx else DIR_RIGHT
		var up := (0x100 - dy) & 0xFF
		if up == dx:
			return DIR_UP_RIGHT
		return DIR_RIGHT if up < dx else DIR_UP
	if dy == 0:
		return DIR_LEFT
	if not (dy & 0x80):
		var down := (0x100 - dy) & 0xFF
		if down == dx:
			return DIR_DOWN_LEFT
		return DIR_LEFT if down >= dx else DIR_DOWN
	if dy < dx:
		return DIR_UP
	return DIR_UP_LEFT if dy == dx else DIR_LEFT

## 8F:A914: the smaller of the byte magnitudes of dp $12 (x) and dp $13 (y) (signed byte compare); |x| kept in $14.
func anim_smaller_size() -> int:
	var size_x := anim_byte_size(anim_byte(anim_DX))
	anim_put_byte(anim_DY, size_x)
	var size_y := anim_byte_size(anim_byte(anim_DX + 1))
	return size_y if anim_below8(size_y, anim_byte(anim_DY)) else anim_byte(anim_DY)

## 8F:A92E: the byte magnitude of x - y when x and y (dp $12, $13) share a sign, else of x + y.
func anim_axis_distance() -> int:
	var x := anim_byte(anim_DX)
	var y := anim_byte(anim_DX + 1)
	var value := (x - y) & 0xFF if ((x ^ y) & 0x80) == 0 else (x + y) & 0xFF
	return anim_byte_size(value)

## The magnitude of a signed byte ($80 stays $80).
static func anim_byte_size(value: int) -> int:
	return (0x100 - value) & 0xFF if value & 0x80 else value


# ---- the party counters on the status bar (8F:911A .. 8F:91E5, 80:8650 .. 80:86B1) ---------------------------------
## 8F:911A: redraw a party member's counter (the record at `record`: the boy or the dog) on the status bar as
## "current/maximum" tiles in its row buffer, then queue the row for VRAM. Nothing is drawn while the member's hold
## bit (7E:2261) is set or the status bar is off. Returns the condition bit the original hands back (objpass.gd
## keeps it): the record comparison's no-borrow on the early returns, else the carry the sums leave.
func anim_draw_counter(record: int) -> bool:
	var not_below := record >= anim_BOY_RECORD
	if record == anim_BOY_RECORD:
		if rd16(anim_WRAM | anim_HUD_HOLD) & anim_HOLD_BOY:
			return true
	elif rd16(anim_WRAM | anim_HUD_HOLD) & anim_HOLD_DOG:
		return not_below
	if not (rd16(anim_SYSTEM | anim_HUD_STATE) & 1):
		return not_below
	var buffer := rd16(anim_WRAM | (anim_R_ROW_BUFFER + record))
	anim_put_word(anim_ROW_BUFFER, buffer)
	anim_port_store(anim_SYSTEM | anim_MULTIPLIER, rd16(anim_SYSTEM + 2 + buffer) | 0x2000, 2, 0x8F9143)
	var sum := rd16(anim_SYSTEM + buffer) + rd16(anim_SYSTEM | anim_PRODUCT)
	anim_put_word(anim_VRAM_TARGET, ((sum & 0xFFFF) + 0x0800 + (1 if sum > 0xFFFF else 0) + 2) & 0xFFFF)
	var row := (anim_word(anim_ROW_BUFFER) + 0x28) & 0xFFFF
	anim_put_word(anim_TRANSFER_SOURCE, row)
	for tile in [0, 2, 0x0A, 0x0C]:
		store(anim_SYSTEM + tile + row, anim_TILE_BLANK, 2)
	var count := anim_decimal_digits(0x8F917E, rd16(anim_WRAM | (anim_R_COUNTER + record)))
	anim_put_word(anim_DY, count)
	# the start column: two tiles back per digit, the subtractions' borrow chained as the original's SBC pair
	var first := anim_word(anim_TRANSFER_SOURCE) - anim_word(anim_DY)
	var second := (first & 0xFFFF) - anim_word(anim_DY) - (1 if first < 0 else 0)
	var at := (second & 0xFFFF) + 6
	var spill := at > 0xFFFF
	var drawn := anim_draw_digits(at & 0xFFFF, spill)
	at = drawn[0]
	store(anim_SYSTEM + at, anim_TILE_SLASH, 2)
	at = (at + 2) & 0xFFFF
	var maximum := rd16(anim_TYPE_DEFS + anim_TYPE_MAXIMUM + rd16(anim_WRAM | (anim_F_TYPE + record)))
	anim_decimal_digits(0x8F91BB, maximum)
	drawn = anim_draw_digits(at, drawn[1])
	anim_put_word(anim_TRANSFER_BANK, 0)
	return anim_queue_vram_transfer(anim_ROW_BYTES, drawn[1])

## The digit tiles of the digits at dp $02.. (a byte with bit 7 ends them) from row address `at`; each tile is the
## digit plus the first digit tile, the carry of the previous sum folded in (the original's ADC). Returns
## [the next address, the carry out].
func anim_draw_digits(at: int, spill: bool) -> Array:
	var index := 0
	while true:
		var digit := anim_byte(anim_DIGITS + index)
		if digit & 0x80:
			return [at, spill]
		var tile := digit + anim_TILE_DIGIT0 + (1 if spill else 0)
		spill = tile > 0xFFFF
		store(anim_SYSTEM + at, tile & 0xFFFF, 2)
		at = (at + 2) & 0xFFFF
		index += 1
	return [at, spill]

## 80:8650: a VRAM transfer of `count` bytes from dp $26/$28 to VRAM word dp $2E: queued on the NMI ring (7E:013D,
## 8-byte entries: kind $80, source, bank, target, count) unless 7E:0106 bit 7 asks for an immediate DMA on channel 1
## (the busy count 7E:0F3C up for its duration). Returns the condition bit left: the ring sum's carry, or
## `carry_in` after an immediate transfer.
func anim_queue_vram_transfer(count: int, bit_in: bool) -> bool:
	if anim_byte(anim_TRANSFER_MODE) & 0x80:
		anim_put_byte(anim_DMA_BUSY, anim_byte(anim_DMA_BUSY) + 1)
		anim_port_store(anim_SYSTEM | 0x2115, 0x80, 1, 0x808657)
		anim_port_store(anim_SYSTEM | 0x4315, count, 2, 0x808657)
		anim_port_store(anim_SYSTEM | 0x2116, anim_word(anim_VRAM_TARGET), 2, 0x808657)
		anim_port_store(anim_SYSTEM | 0x4312, anim_word(anim_TRANSFER_SOURCE), 2, 0x808657)
		anim_port_store(anim_SYSTEM | 0x4314, anim_byte(anim_TRANSFER_BANK), 1, 0x808657)
		anim_port_store(anim_SYSTEM | 0x4310, 0x1801, 2, 0x808657)
		anim_port_store(anim_SYSTEM | 0x420B, 0x02, 1, 0x808657)
		anim_put_byte(anim_DMA_BUSY, anim_byte(anim_DMA_BUSY) - 1)
		return bit_in
	anim_put_word(anim_DX, count)
	var entry := anim_word(anim_RING_END)
	anim_put_byte(anim_RING + entry, 0x80)
	anim_put_byte(anim_RING + 3 + entry, anim_byte(anim_TRANSFER_BANK))
	anim_put_word(anim_RING + 1 + entry, anim_word(anim_TRANSFER_SOURCE))
	anim_put_word(anim_RING + 4 + entry, anim_word(anim_VRAM_TARGET))
	anim_put_word(anim_RING + 6 + entry, anim_word(anim_DX))
	anim_put_word(anim_RING_END, (entry + 8) & 0x01FF)
	return entry + 8 > 0xFFFF

## An I/O port store at its bus address: the io list gets the value and width; for the ports the picture provider
## follows (chain/rows.gd) the row carries the same value and width, the DMA registers its channel bytes.
## `row_pc` is the block the original store sits in.
func anim_port_store(bus: int, value: int, width: int, row_pc: int) -> void:
	if Rows.on:
		var port := bus & 0xFFFF
		if port >= 0x4300 and port < 0x4380:
			Rows.dma[port - 0x4300] = value & 0xFF
			if width == 2 and port + 1 < 0x4380:
				Rows.dma[port + 1 - 0x4300] = (value >> 8) & 0xFF
		elif Rows.PORTS.has(port):
			Rows.pc = row_pc
			Rows.store_row(self, row_pc, port, "sta", value & 0xFFFF, 0, 0, 1 if width == 1 else 0, 0)
	store(bus, value, width)


# ---- targets: spotting, choosing, reaching (8F:D645 .. 8F:DAB5) ---------------------------------------------------
## 8F:D645: does the object spot a party member? Only an alert object (+$2E at least $400) rolls (RNG, under its
## type's chance), then the boy and the dog (when present and alive) are tested against the type's reach box; the
## deltas to the one spotted stay in dp $02/$04. Returns the member spotted, 0 for none.
func anim_spot_party_member(slot: int) -> int:
	var alert := anim_field(slot, anim_F_ALERT)
	if anim_below(alert, anim_ALERT_LEVEL):
		return 0
	var roll := _draw_random(0x8FD650, 1 if alert >= anim_ALERT_LEVEL else 0) & 0xFF
	if not anim_below(roll, anim_type_word(slot, anim_TYPE_SPOT_CHANCE)):
		return 0
	anim_put_word(anim_REACH, anim_type_word(slot, anim_TYPE_REACH))
	var boy := anim_word(anim_BOY_SLOT)
	if boy != 0 and anim_member_in_reach(slot, boy):
		return boy
	var dog := anim_word(anim_DOG_SLOT)
	if dog != 0 and anim_member_in_reach(slot, dog):
		return dog
	return 0

## 8F:D678: a living party member within the reach dp $06 on both axes (deltas kept in dp $02 / $04).
func anim_member_in_reach(slot: int, member: int) -> bool:
	if anim_field(member, anim_R_COUNTER) == 0:
		return false
	var dx := anim_put_delta(anim_DELTA_X, anim_field(member, ENTITY_X) - anim_field(slot, ENTITY_X))
	if anim_size(dx) >= anim_word(anim_REACH):
		return false
	var dy := anim_put_delta(anim_DELTA_Y, anim_field(member, ENTITY_Y) - anim_field(slot, ENTITY_Y))
	return anim_size(dy) < anim_word(anim_REACH)

## 8F:D731: the object's target for the aggression level `aggression` (0: none): the forced target 7E:1451 when it
## is alive and engaged (a dead or disengaged one is dropped), else its linked object or its current target while
## within the level's reach, else the active object nearest the leader (each find narrows the reach). The deltas
## to the target stay in dp $02/$04; the target is kept in +$24 (a kept current target is not rewritten).
func anim_choose_target(slot: int, aggression: int) -> int:
	var level := (aggression << 1) & 0xFFFF
	if level == 0:
		anim_put_field(slot, anim_F_TARGET, 0)
		return 0
	anim_put_word(anim_DX, rd16(anim_TARGET_REACH + level))
	var forced := anim_word(anim_FORCED_TARGET)
	if forced != 0:
		var engaged := anim_field(forced, anim_R_COUNTER) != 0 and (anim_field(forced, anim_F_FLAGS) & 0x0300) != 0
		if not engaged:
			anim_put_word(anim_FORCED_TARGET, 0)
		elif anim_field(forced, anim_F_FLAGS) & 0x0100:
			anim_put_delta(anim_DELTA_X, anim_target_x(forced) - anim_field(slot, ENTITY_X))
			anim_put_delta(anim_DELTA_Y, anim_target_y(forced) - anim_field(slot, ENTITY_Y))
			anim_put_field(slot, anim_F_TARGET, forced)
			return forced
	var linked := anim_field(slot, anim_F_LINKED)
	if linked != 0 and anim_target_in_reach(slot, linked):
		anim_put_field(slot, anim_F_TARGET, linked)
		return linked
	var current := anim_field(slot, anim_F_TARGET)
	if current != 0 and anim_target_in_reach(slot, current):
		return current
	anim_put_word(anim_DY, 0)
	var leader := anim_word(anim_LEADER_SLOT)
	var candidate := anim_word(anim_ACTIVE_HEAD)
	while true:
		if anim_target_in_reach(leader, candidate):
			anim_put_word(anim_DX, anim_last_distance)
			anim_put_word(anim_DY, candidate)
		candidate = anim_field(candidate, anim_F_LINK)
		if candidate == 0:
			break
	slot = anim_word(anim_CUR_SLOT)
	var nearest := anim_word(anim_DY)
	if nearest != 0:
		anim_put_delta(anim_DELTA_X, anim_field(nearest, ENTITY_X) - anim_field(slot, ENTITY_X))
		anim_put_delta(anim_DELTA_Y, anim_field(nearest, ENTITY_Y) - anim_field(slot, ENTITY_Y))
	anim_put_field(slot, anim_F_TARGET, nearest)
	return nearest

var anim_last_distance := 0          # the y distance the last reach test compared (8F:D7D9 leaves it for its caller)

## 8F:D7D9: is `target` (alive, engaged, not hidden) within the reach dp $12 of `from` on both axes, measured to
## its target point? The deltas go to dp $02/$04.
func anim_target_in_reach(from: int, target: int) -> bool:
	if anim_field(target, anim_R_COUNTER) == 0:
		return false
	if ((anim_field(target, anim_F_FLAGS) ^ 0x0100) & 0x4106) != 0:
		return false
	if anim_field(target, anim_F_CONDITION) & 0x0040:
		return false
	var dx := anim_put_delta(anim_DELTA_X, anim_target_x(target) - anim_field(from, ENTITY_X))
	anim_last_distance = anim_size(dx)
	if anim_last_distance >= anim_word(anim_DX):
		return false
	var dy := anim_put_delta(anim_DELTA_Y, anim_target_y(target) - anim_field(from, ENTITY_Y))
	anim_last_distance = anim_size(dy)
	return anim_last_distance < anim_word(anim_DX)

## An object's target point: its position plus its offset (+$42, +$44; y also 16 lower, the carry of that sum
## folded into the next as the original's ADC pair).
func anim_target_x(target: int) -> int:
	return anim_field(target, ENTITY_X) + anim_field(target, anim_F_POINT_X)

func anim_target_y(target: int) -> int:
	var lowered := anim_field(target, ENTITY_Y) + 0x0010
	return (lowered & 0xFFFF) + anim_field(target, anim_F_POINT_Y) + (1 if lowered > 0xFFFF else 0)

## 8F:D823: the party member to go for: the leader, unless the other member is alive and nearer by more than 20
## (sum of the axis distances); one that is down (+$10 bit 5) or hidden (+$14 bit 8) gives none. The deltas stay in
## dp $02/$04 and the choice in +$24.
func anim_pick_party_target(slot: int) -> int:
	var leader := anim_word(anim_LEADER_SLOT)
	var dx := anim_put_delta(anim_DELTA_X, anim_field(leader, ENTITY_X) - anim_field(slot, ENTITY_X))
	anim_put_word(anim_DX, anim_size(dx))
	var dy := anim_put_delta(anim_DELTA_Y, anim_field(leader, ENTITY_Y) - anim_field(slot, ENTITY_Y))
	anim_put_word(anim_DX, anim_size(dy) + anim_word(anim_DX))
	var other := leader ^ anim_PARTY_PAIR
	var choice := leader
	if anim_field(other, anim_R_COUNTER) != 0:
		anim_put_word(anim_DY, anim_size(anim_field(other, ENTITY_X) - anim_field(slot, ENTITY_X)))
		var far := anim_size(anim_field(other, ENTITY_Y) - anim_field(slot, ENTITY_Y)) + anim_word(anim_DY) + 0x14
		if anim_below(far, anim_word(anim_DX)):
			if anim_party_member_unavailable(other):
				return anim_no_target(slot)
			anim_put_delta(anim_DELTA_X, anim_field(other, ENTITY_X) - anim_field(slot, ENTITY_X))
			anim_put_delta(anim_DELTA_Y, anim_field(other, ENTITY_Y) - anim_field(slot, ENTITY_Y))
			anim_put_field(slot, anim_F_TARGET, other)
			return other
		choice = anim_word(anim_LEADER_SLOT)
	if anim_party_member_unavailable(choice):
		return anim_no_target(slot)
	anim_put_field(slot, anim_F_TARGET, choice)
	return choice

func anim_party_member_unavailable(member: int) -> bool:
	return (anim_field(member, anim_F_FLAGS) & 0x0020) != 0 or (anim_field(member, anim_F_CONDITION) & 0x0100) != 0

func anim_no_target(slot: int) -> int:
	anim_put_field(slot, anim_F_TARGET, 0)
	return 0

## 8F:D932: an object with a track takes a step along it (walking when its entry flags say so) and walks: the step
## ends. Without one it goes on only in a state-bit-0 step whose animation frame timer has reached 20; otherwise the
## step ends here. Returns true when the caller goes on.
func anim_track_or_wait(slot: int) -> bool:
	var track := anim_field(slot, anim_F_TRACK)
	if not anim_negative(track):
		anim_put_word(DP_TRACK, track)
		anim_follow_track((anim_word(anim_ENTRY_FLAGS) & anim_BIT_WALKING) != 0)
		anim_set_walk_animation()
		return false
	if not (anim_word(anim_ENTRY_STATE) & 1):
		return false
	return anim_field(slot, anim_F_FRAME_TIMER) >= 0x14

## 8F:D97B: is the target (+$24) out of the object's striking box? Not tested (in range) in a step whose entry state
## has bits 0 and 2; a target on another layer is out unless the object's +$18 bit 6 says it reaches across; then
## the height difference (+$20 x 16 + $1E, the sums' carries folded as the original's ASL/ADC/SBC chain) must be under
## $140 and the deltas dp $02/$04 under the type's box (x against the reach, y against half the target's size + 5
## when x is under that, else the reach). Returns true when out of range (the original's set carry).
func anim_target_out_of_range(slot: int) -> bool:
	if ((anim_word(anim_ENTRY_STATE) ^ 0x0005) & 0x0005) == 0:
		return false
	var target := anim_field(slot, anim_F_TARGET)
	var layer := anim_field(slot, anim_F_LAYER)
	if not (layer & 0x0040):
		layer ^= anim_field(target, anim_F_LAYER)
		if (layer & 0x0030) != 0 and not (layer & 0x0040):
			return true
	var shifted := anim_field(target, anim_F_HEIGHT) << 4
	var up := (shifted & 0xFFFF) + anim_field(target, anim_F_ALTITUDE) + ((shifted >> 16) & 1)
	var height := (up & 0xFFFF) - anim_field(slot, anim_F_ALTITUDE) - (0 if up > 0xFFFF else 1)
	if anim_size(height) >= 0x0140:
		return true
	var size := rd16(anim_TYPE_DEFS | ((anim_TYPE_SIZE + anim_field(target, anim_F_TYPE)) & 0xFFFF))
	anim_put_word(anim_DX, (size >> 1) + 0x0005 + (size & 1))
	var reach := anim_type_word(slot, anim_TYPE_REACH)
	var across := anim_size(anim_word(anim_DELTA_X))
	if across >= reach:
		return true
	if across >= anim_word(anim_DX):
		return anim_size(anim_word(anim_DELTA_Y)) >= anim_word(anim_DX)
	return anim_size(anim_word(anim_DELTA_Y)) >= anim_type_word(slot, anim_TYPE_REACH)

## 8F:DA51: an object with a home range (+$40, halved while returning, state 6) that strays further than it from
## its home (+$26/+$28, sum of the axis distances) heads home: unless it is anchored (+$10 bit 10) it takes a track
## aimed at home (none free: it goes on), then state 6, a step along the track, walking: the step ends. Returns true
## when the caller goes on.
func anim_keep_home_range(slot: int) -> bool:
	var limit := anim_field(slot, anim_F_HOME_RANGE)
	if limit == 0:
		return true
	if anim_field(slot, anim_F_STATE_ID) == anim_STATE_RETURNING:
		limit >>= 1
	anim_put_word(anim_DY, limit)
	anim_put_word(anim_DX, anim_size(anim_field(slot, ENTITY_X) - anim_field(slot, anim_F_HOME_X)))
	var away := anim_size(anim_field(slot, ENTITY_Y) - anim_field(slot, anim_F_HOME_Y)) + anim_word(anim_DX)
	if anim_below(away, anim_word(anim_DY)):
		return true
	if not (anim_field(slot, anim_F_FLAGS) & anim_BIT_ANCHORED):
		if anim_negative(anim_acquire_track()):
			return true
		anim_put_word(anim_PROBE_X, anim_field(slot, anim_F_HOME_X))
		anim_put_word(anim_PROBE_Y, anim_field(slot, anim_F_HOME_Y))
		anim_classify_probe()
		anim_aim_track_at_probe()
		slot = anim_word(anim_CUR_SLOT)
	anim_put_field(slot, anim_F_STATE_ID, anim_STATE_RETURNING)
	anim_follow_track(true)
	anim_set_walk_animation()
	return false

## 8F:D169: the pursuit cost thresholds for the current pace (7E:23C3 set: the short ones), then 8F:D1A0.
func anim_pursue(slot: int) -> bool:
	var short := anim_word(anim_PACE_SWITCH) != 0
	anim_put_word(anim_PURSUIT_BUDGET, 0x0004 if short else 0x000A)
	anim_put_word(anim_PURSUIT_RUN, 0x0003 if short else 0x0006)
	anim_put_word(anim_PURSUIT_CHASE, 0x0003 if short else 0x0008)
	anim_put_word(anim_PURSUIT_NEAR, 0x0001 if short else 0x0003)
	return anim_pace_pursuit(slot)

## Pursuit pacing (the caller's side of 8F:D1A0, anim_pace_decide): the decided step runs. Seeking (state 1): a
## route over the near cost walks on the track with the turning animation. Otherwise a route over the budget gives
## up the track and goes back to seeking; pursuing (state 2): from the run cost on it walks, from the near cost on it
## steps without the walking mark (a step whose entry state has bit 0 goes on); any other state starts pursuing from
## the chase cost on (no target, track handle 0). Returns true when the caller goes on.
func anim_pace_pursuit(slot: int) -> bool:
	var decision := anim_pace_decide(slot)
	match int(decision["step"]):
		anim_PACE_FOLLOW_TURN:
			anim_follow_track(true)
			anim_set_turn_animation()
		anim_PACE_RESEEK:
			slot = anim_word(anim_CUR_SLOT)
			anim_release_slot_track(slot)
			anim_restart_on_track(slot, anim_STATE_SEEKING)
			anim_set_turn_animation()
		anim_PACE_RUN:
			anim_follow_track(true)
			anim_set_walk_animation()
		anim_PACE_STEP:
			anim_follow_track(false)
			anim_set_walk_animation()
		anim_PACE_CHASE:
			anim_restart_on_track(anim_word(anim_CUR_SLOT), anim_STATE_PURSUING)
			anim_set_walk_animation()
		_:
			return true
	return false

## 8F:D1A0: pace a pursuit by the cost of the route left (8F:AABC) against the thresholds 7E:146C..1472 and decide
## the step (the original's RTS goes on; the other steps drop the caller's return, PLA, and run in the caller's place,
## anim_pace_pursuit). Seeking (state 1): the near cost (7E:1472) decides: no route over it goes on (carry set), else
## follow and turn (carry clear). Otherwise the budget (7E:146C): no route over it gives up the track (carry clear);
## pursuing (state 2): from the run cost (7E:146E) on it runs, from the near cost on it steps unless the entry state
## has bit 0 (both carry set), below it goes on (carry clear); any other state chases from the chase cost (7E:1470)
## on (carry set), below it goes on (carry clear). Returns {"step": the step, "carry": the carry at the original's exit}.
func anim_pace_decide(slot: int) -> Dictionary:
	var state := anim_field(slot, anim_F_STATE_ID)
	if state == anim_STATE_SEEKING:
		var near: Array = anim_route_cost(anim_word(anim_PURSUIT_NEAR))
		if near[1]:
			return {"step": anim_PACE_GO_ON, "carry": true}
		return {"step": anim_PACE_FOLLOW_TURN, "carry": false}
	var route: Array = anim_route_cost(anim_word(anim_PURSUIT_BUDGET))
	if not route[1]:
		return {"step": anim_PACE_RESEEK, "carry": false}
	var cost: int = route[0]
	if state == anim_STATE_PURSUING:
		if cost >= anim_word(anim_PURSUIT_RUN):
			return {"step": anim_PACE_RUN, "carry": true}
		if cost >= anim_word(anim_PURSUIT_NEAR):
			if anim_word(anim_ENTRY_STATE) & 1:
				return {"step": anim_PACE_GO_ON, "carry": true}
			return {"step": anim_PACE_STEP, "carry": true}
		return {"step": anim_PACE_GO_ON, "carry": false}
	if cost >= anim_word(anim_PURSUIT_CHASE):
		return {"step": anim_PACE_CHASE, "carry": true}
	return {"step": anim_PACE_GO_ON, "carry": false}

## A new behaviour state with no target and track handle 0 in dp $4E, then a walking step along that track.
func anim_restart_on_track(slot: int, state: int) -> void:
	anim_put_field(slot, anim_F_STATE_ID, state)
	anim_put_field(slot, anim_F_TARGET, 0)
	anim_put_word(DP_TRACK, 0)
	anim_follow_track(true)

## A signed delta stored at dp `cell`; returns it as a 16-bit word.
func anim_put_delta(cell: int, delta: int) -> int:
	anim_put_word(cell, delta)
	return delta & 0xFFFF

## The magnitude of a 16-bit signed value ($8000 stays $8000).
static func anim_size(value: int) -> int:
	value &= 0xFFFF
	return anim_negate(value) if anim_negative(value) else value


# ---- wandering (8F:AB1F .. 8F:AB9D) --------------------------------------------------------------------------------
## 8F:AB1F: a random facing near the probe point dp $46/$48: the eight-way facing toward it plus a random turn from
## the turn table (the facing test's condition bit is added in, as the original's ADC). The RNG step is handed
## `rotate_in` (both readable callers branch here on a set carry).
func anim_random_facing_toward_probe(slot: int, rotate_in: bool = true) -> int:
	var pick := _draw_random(0x8FAB1F, 1 if rotate_in else 0) & 0x3E
	anim_put_word(anim_DX, anim_word(anim_PROBE_X) - anim_field(slot, ENTITY_X))
	var probe_y := anim_word(anim_PROBE_Y)
	var own_y := anim_field(slot, ENTITY_Y)
	anim_put_word(anim_DY, probe_y - own_y)
	var result := anim_facing8_of_delta(probe_y >= own_y)
	return (int(result[0]) + rd16(anim_WANDER_TURNS + pick) + (1 if result[1] else 0)) & 0xE

## 8F:AB43: the current object wanders about the probe point: every 32nd animation frame a random bit decides; on a
## set bit it takes a random facing toward the point (an object of mode bit 2 always; else only a turn of more than
## one step). Otherwise it stops moving, unless it is a mode-2 object whose entry state lacks bit 0.
func anim_wander() -> void:
	var slot := anim_word(anim_CUR_SLOT)
	if (anim_field(slot, anim_F_FRAME_TIMER) & 0x1F) == 0 and anim_random_bit():
		if anim_field(slot, anim_F_MODE) & anim_MODE_FREE:
			anim_put_field(slot, anim_F_FACING, anim_random_facing_toward_probe(slot))
			return
		var facing := anim_random_facing_toward_probe(slot)
		anim_put_word(anim_DX, facing)
		if ((facing - anim_field(slot, anim_F_FACING) + 1) & 0xE) >= 3:
			anim_put_field(slot, anim_F_FACING, facing)
		return
	if anim_field(slot, anim_F_MODE) & anim_MODE_FREE and not (anim_word(anim_ENTRY_STATE) & 1):
		return
	anim_put_field(slot, anim_F_MOVING, 0)

## One bit from the random reservoir $0E96, low bit first; when the marker bit has shifted out, the reservoir
## refills from the RNG step (handed the bit just shifted out) with fifteen fresh bits under a new marker, and the
## RNG value's low bit is the answer.
func anim_random_bit() -> bool:
	return anim_random_bit_at(0x8FAB53)

## port-116: the same reservoir bit, its refill drawn at the JSL `site`.
func anim_random_bit_at(site: int) -> bool:
	var bits := anim_word(anim_RANDOM_BITS)
	var bit := bits & 1
	bits >>= 1
	anim_put_word(anim_RANDOM_BITS, bits)
	if bits != 0:
		return bit == 1
	var value := _draw_random(site, bit)
	anim_put_word(anim_RANDOM_BITS, (value >> 1) | 0x8000)
	return (value & 1) == 1


# ---- facing (80:AE77) --------------------------------------------------------------------------------------------
## 80:AE77: the facing (0 up, 4 right, 8 down, $C left) of the vector dp $02 (x) / dp $04 (y): the axis with the
## larger magnitude wins; ties go the way the original's signed comparisons send them.
func anim_facing_of_delta() -> int:
	var dy := anim_word(anim_DELTA_Y)
	var dx := anim_word(anim_DELTA_X)
	if not anim_negative(dy):
		if not anim_negative(dx):
			return 8 if anim_below(dx, anim_word(anim_DELTA_Y)) else 4
		return 8 if anim_below(anim_negate(dx), anim_word(anim_DELTA_Y)) else 0xC
	if not anim_negative(dx):
		return 4 if anim_below(anim_negate(dx), anim_word(anim_DELTA_Y)) else 0
	return 0xC if anim_below(dx, anim_word(anim_DELTA_Y)) else 0


# ---- the object-type handlers (the 8F:CB75 table) -----------------------------------------------------------------
# The table's values (bank $8F), the dispatch key of anim_type_handler.
const anim_HANDLER_HUNTER := 0xD2F5          # type 0: home range, then goes for the party
const anim_HANDLER_STILL := 0xD714           # type 2: stands
const anim_HANDLER_DOG := 0xD03D             # type 6: the dog
const anim_HANDLER_WATCHER := 0xD6A5         # type 8: engages a party member it spots
const anim_HANDLER_ROAMER := 0xD718          # type A: rests and strolls, chases a target it was given
const anim_HANDLER_BOY := 0xCFF3             # type 4: the boy (port-107: the leader's arm is the player's control)
const anim_HANDLER_FLYER := 0xD4A5           # port-116: a flying hunter (its altitude drifts inside a band)
const anim_HANDLER_AMBUSHER := 0xD6BF        # port-172: engages the leader it spots (eight-way facing)
const anim_HANDLER_RUSHER := 0xD4D8          # port-231: rushes the party on a diagonal
const anim_HANDLER_WANDERER := 0xD33E        # port-231: wanders while the entry state asks
const anim_STATE_RUSH_READY := 0x000E        # the rusher's states (+$78)
const anim_STATE_RUSHING := 0x000F
const anim_SET_RUSH_CALM := 0x5AAA           # the rusher's animation sets
const anim_SET_RUSH := 0x540E
const anim_FLYER_LOW := 0x0050               # the band of the altitude (+$1E): [$50, $280)
const anim_FLYER_HIGH := 0x0280
const anim_FLYER_STEP := 0x0010
const anim_SCRIPT_MARK := 0x0021             # the animation script byte the handlers test ($21)
const anim_ENTRY_ROAMING := 0x0002           # entry flags: a type-0 object behaves as a roamer
const anim_F_DUE := 0x007A                   # the clock value the current behaviour state ends at
const anim_F_FOLLOW_TRACK := 0x0098          # the dog: its track toward the boy
const anim_CLOCK := 0x0B19                   # the frame clock the state timers count against
const anim_STATE_APPROACHING := 0x0003       # behaviour states (+$78)
const anim_STATE_RESTING := 0x0004
const anim_STATE_STROLLING := 0x0005
const anim_STATE_ENGAGED := 0x0007
const anim_STATE_CHASING := 0x0008
const anim_STATE_DOG_GOAL := 0x0009          # the dog's own states
const anim_STATE_DOG_DOWN := 0x000A
const anim_STATE_DOG_SITTING := 0x000B
const anim_STATE_DOG_PLAYING := 0x000C
const anim_STATE_DOG_LOOKING := 0x000D
const anim_APPROACH_TURNS := 0x8FDAF6        # per random pick (even 0..$3E): the turn an approaching object adds
const anim_TYPE_ALERT_SETS := 0x0038         # type words: the animation set per alert quarter ($38, $3A, $3C, $3E)
const anim_BIT_ALARMED := 0x0200             # +$14: set from the third alert quarter on
const anim_LIMITED_SETS := 0x480A            # sets $480A..$4839 draw on a shared budget byte
const anim_LIMITED_SETS_END := 0x483A
const anim_SET_BUDGETS := 0x2345             # the budget bytes, indexed by 7E:2349 / 2
const anim_SET_BUDGET_INDEX := 0x2349
const anim_SPENT_SET := 0x452E               # the set taken when the budget is spent
const anim_SET_SCRATCH := 0x0012             # dp: a set kept across the facing rewrite
const anim_DOG_AGGRESSION := 0x0B0D          # the dog's target level (8F:D731)
const anim_BOY_AGGRESSION := 0x0B09          # the boy's target level when he follows (8F:D731)
const anim_DOG_ORDERS := 0x0EC8              # bits 4/5: the dog is called to its goal
const anim_DOG_GOAL_ON := 0x145B             # the dog's goal point and its walk class
const anim_DOG_GOAL_X := 0x1455
const anim_DOG_GOAL_Y := 0x1457
const anim_DOG_GOAL_CLASS := 0x1459
const anim_DOG_STAND_SET := 0x1445           # the dog's animation sets
const anim_DOG_MOVE_SET := 0x1447
const anim_DOG_REST_SET := 0x1449
const anim_DOG_SIT_SET := 0x144B
const anim_DOG_PLAY_SET := 0x144D
const anim_DOG_ALERT_CAP := 0x0A9C           # the leading dog's alert cap
const anim_REQUESTS := 0x0104                # the leader's requests (bits 8..11: moving; others by mask)
const anim_PAD := 0x0105                     # its low nibble: the pad direction (0: none)
const anim_PAD_FACING := 0x8FCB93            # per pad direction: the facing (the second table for bits 14/15
const anim_PAD_FACING_ALT := 0x8FCBA3        # of +$14, or while 7E:08EA is set)
const anim_STEER_ALT := 0x08EA
const anim_CALL_SLOT := 0x05A7               # a party member's call: the member and its bit
const anim_CALL_BITS := 0x05A9
const anim_DOG_REQUEST := 0x4000             # request bits: call the dog, call the boy
const anim_BOY_REQUEST := 0x0040
const anim_SPECIAL_REQUEST := 0x0B25         # request mask: the special action (8F:AB9E, set aside)
const anim_TURN_REQUEST := 0x0B23            # request mask: the turning action (90:82A8, set aside)
const anim_EXCITE_HOLD := 0x23BF             # nonzero: the leading dog does not get excited

# port-108: the boy's control (8F:CD1D), the action probe (8F:AB9E), the trigger probe (8F:AC35), thread starts
const anim_IDLE_KEPT := 0x0010               # dp: the idle countdown as the step found it
const anim_IDLE_COUNTDOWN := 0x1466          # the boy's idle countdown (drawn anew each step he leads)
const anim_IDLE_PHASE := 0x1468              # the idle phase (negative: the first idle set)
const anim_IDLE_SET_A := 0x1462              # the zone's idle sets (zero: none)
const anim_IDLE_SET_B := 0x1464
const anim_PAD_HELD := 0x0EC8                # the pad word held this frame
const anim_BOY_ALERT_CAP := 0x0A52
const anim_F_GRID_CELL := 0x0062             # the object's map cell (low byte: column, high byte: row)
const anim_MAP_WIDTH := 0x08EE               # the map's width in cells (the multiplier's first factor)
const anim_MAP_GRID := 0x7F0000              # the map: a tile word per cell, the tile's attributes at tile + 4
const anim_PROBE_OFFSET_X := 0x8FAC14        # per facing: the action probe's offset from the object
const anim_PROBE_OFFSET_Y := 0x8FAC24
const anim_F_ACTION_FLAGS := 0x0068          # bit 6: the object answers the action probe
const anim_F_SCRIPT_ID := 0x0066             # the object's own event script (a directory offset)
const anim_F_THREADS := 0x003E               # the threads the object owns
const anim_ACTION_X := 0x2421                # the action point: position, level (layer bits 4..5), layer bit 6
const anim_ACTION_Y := 0x2423
const anim_ACTION_LEVEL := 0x2425
const anim_ACTION_HIGH := 0x2427
const anim_LAST_TRIGGER := 0x2429            # the last trigger script started by stepping
const anim_SCRATCH_12 := 0x0012              # dp scratch words
const anim_SCRATCH_14 := 0x0014
const anim_LIST_POINTER := 0x0026            # dp: a long pointer (word + bank byte)
const anim_TRIGGER_LIST := 0x106B            # the zone's action trigger boxes (long pointer) and their size in bytes
const anim_TRIGGER_LIST_SIZE := 0x1069
const anim_STEP_LIST := 0x1066               # the zone's step trigger boxes (long pointer) and their size in bytes
const anim_STEP_LIST_SIZE := 0x1064
const anim_ZONE_CELL_X := 0x0F88             # the zone's cell origin
const anim_ZONE_CELL_Y := 0x0F8A
const anim_SCRIPT_DIRECTORY := 0x938000      # the event script directory (base word, then 3-byte entries)
const anim_VM_SLOTS := 0x28FC                # the VM's thread slots, $4F bytes each, up to the queue
const anim_VM_SLOT_SIZE := 0x004F
const anim_VM_QUEUE := 0x2F28                # the VM queue (slot handles, 0 ends) and its length (dp $86)
const anim_VM_QUEUE_LENGTH := 0x0086
const anim_VM_STAGED := 0x0E82               # ten argument words staged for the next thread
const anim_STATE_EXCITED := 0x0800           # +$12 of the leading dog


## The 8F:CB75 handler named by the table value `entry` on the object `slot` (its animation script byte).
func anim_type_handler(slot: int, entry: int, script_byte: int) -> void:
	match entry:
		anim_HANDLER_HUNTER:
			anim_hunter(slot, script_byte)
		anim_HANDLER_STILL:
			anim_set_stand_animation()
		anim_HANDLER_DOG:
			anim_dog(slot)
		anim_HANDLER_WATCHER:
			anim_watcher(slot)
		anim_HANDLER_ROAMER:
			anim_roamer(slot, script_byte)
		anim_HANDLER_BOY:
			anim_boy(slot)
		anim_HANDLER_FLYER:
			anim_flyer(slot, script_byte)
		anim_HANDLER_AMBUSHER:
			anim_ambusher(slot)
		anim_HANDLER_RUSHER:
			anim_rusher(slot)
		anim_HANDLER_WANDERER:
			anim_wanderer(slot)
		_:
			stop("8F:CB75 handler %04X not transcribed" % entry)

## 8F:D4D8: an object that rushes the party on a diagonal. Below its alert level ($400 on +$2E) it stands (90:828E),
## unless it is rushing (state $0F): then it calms down (8F:D56E: alert and state cleared, the set $5AAA as a
## scripted animation, 90:811B). Alert, an object in no rush state takes state $0E with the set $5AAA (90:811B); in
## state $0E it draws its rush time (the RNG step's value & $1F, + $1E, + the step's carry, + the frame clock $0B19)
## into +$7A, picks its party target (8F:D823), faces it on the diagonal (80:AE5B on the deltas) and takes state $0F
## with the set $540E (90:811B). Rushing (state $0F): while no entry state bit 0/1 ($0EBA) is set and its time is not
## up (signed) it keeps the set $540E (90:8124). Otherwise the diagonal facing of the current deltas is compared with
## its own (+$22): with an entry state bit, a turn that keeps bit 2 calms it; with the time up, a turn that changes
## anything but bit 2 calms it; else it takes the new facing and keeps the set $540E.
func anim_rusher(slot: int) -> void:
	var state := anim_field(slot, anim_F_STATE_ID)
	if anim_below(anim_field(slot, anim_F_ALERT), anim_ALERT_LEVEL):
		if state == anim_STATE_RUSHING:
			anim_rusher_calm(slot)
		else:
			anim_set_stand_animation()
		return
	if state != anim_STATE_RUSHING:
		if state != anim_STATE_RUSH_READY:
			anim_put_field(slot, anim_F_STATE_ID, anim_STATE_RUSH_READY)
			anim_set_scripted_animation(slot, anim_SET_RUSH_CALM)
			return
		var drawn := random_draw(0x8FD509, true)
		var time: int = (int(drawn.value) & 0x1F) + 0x1E + (1 if drawn.add_one else 0) + anim_word(anim_CLOCK)
		anim_put_field(slot, anim_F_DUE, time & 0xFFFF)
		anim_pick_party_target(slot)
		anim_put_field(slot, anim_F_FACING, anim_diagonal_facing_of_delta())
		anim_put_field(slot, anim_F_STATE_ID, anim_STATE_RUSHING)
		anim_set_scripted_animation(slot, anim_SET_RUSH)
		return
	var turn: int
	if anim_word(anim_ENTRY_STATE) & 0x0003:
		turn = anim_diagonal_facing_of_delta() ^ anim_field(slot, anim_F_FACING)
		if not turn & 0x0004:
			anim_rusher_calm(slot)
			return
	elif anim_negative((anim_field(slot, anim_F_DUE) - anim_word(anim_CLOCK)) & 0xFFFF):
		turn = anim_diagonal_facing_of_delta() ^ anim_field(slot, anim_F_FACING)
		if turn != 0 and not turn & 0x0004:
			anim_rusher_calm(slot)
			return
	else:
		anim_set_animation(slot, anim_SET_RUSH)
		return
	anim_put_field(slot, anim_F_FACING, turn ^ anim_field(slot, anim_F_FACING))
	anim_set_animation(slot, anim_SET_RUSH)

## 8F:D33E: an object that wanders while the entry state ($0EBA) has bit 0 or 1 set, and otherwise only takes its
## type's moving animation (90:824B). Wandering, a reservoir bit (the bits of $0E96, refilled at 8F:D34C as at
## 8F:AB53) picks the facing: clear, the eight-way facing (80:ADEF) of the deltas from the object to the leader
## (7E:0F44) in dp $02 / dp $04; set, an even facing of the RNG step (& $E, the step handed the set bit). Then the
## moving animation.
func anim_wanderer(slot: int) -> void:
	if anim_word(anim_ENTRY_STATE) & 0x0003:
		if not anim_random_bit_at(0x8FD34C):
			var leader := anim_word(anim_LEADER_SLOT)
			anim_put_delta(anim_DELTA_X, anim_field(leader, ENTITY_X) - anim_field(slot, ENTITY_X))
			anim_put_delta(anim_DELTA_Y, anim_field(leader, ENTITY_Y) - anim_field(slot, ENTITY_Y))
			anim_put_field(slot, anim_F_FACING, anim_eight_way_facing())
		else:
			anim_put_field(slot, anim_F_FACING, int(random_draw(0x8FD378, true).value) & 0x000E)
	anim_set_walk_animation()

## 8F:D56E: the rusher calms down: alert and state cleared, the set $5AAA as a scripted animation (90:811B).
func anim_rusher_calm(slot: int) -> void:
	anim_put_field(slot, anim_F_ALERT, 0)
	anim_put_field(slot, anim_F_STATE_ID, 0)
	anim_set_scripted_animation(slot, anim_SET_RUSH_CALM)

## The diagonal facing of the deltas in dp $02 / dp $04: the readable 80:AE5B (tail_e/facing.gd, a class of this
## chain, loaded at run time) over this memory.
func anim_diagonal_facing_of_delta() -> int:
	var facing = load("res://engine/tail_e/facing.gd").new()
	facing.adopt(self)
	return facing.anim_diagonal_facing()

## 8F:D4A5 (port-116): a flying hunter. Its altitude (+$1E) moves by 16 each step: up into the band when below $50,
## down when at $280 or above, else a random bit decides (set: down, clear: up; the reservoir $0E96 refilled at
## 8F:D4BB as at 8F:AB53); then it runs as a hunter (JMP 8F:D2F5) with the same script byte.
func anim_flyer(slot: int, script_byte: int) -> void:
	var altitude := anim_field(slot, anim_F_ALTITUDE)
	var down: bool
	if altitude < anim_FLYER_LOW:
		down = false
	elif altitude >= anim_FLYER_HIGH:
		down = true
	else:
		down = anim_random_bit_at(0x8FD4BB)
	anim_put_field(slot, anim_F_ALTITUDE, (altitude + (0x10000 - anim_FLYER_STEP if down else anim_FLYER_STEP)) & 0xFFFF)
	anim_hunter(slot, script_byte)

## 8F:CFF3 (type 4): the boy. The leader (7E:0F44) runs the player's control 8F:CD1D (port-108); otherwise he
## follows the dog (8F:CFFB).
func anim_boy(slot: int) -> void:
	if slot != anim_word(anim_LEADER_SLOT):
		anim_boy_following(slot)
		return
	anim_boy_leading()

## 8F:CFFB: the boy follows the leading dog. His follow track (+$98) is aimed at the dog (8F:A73B), the pursuit
## pacing runs (8F:D169), then a target at his target level 7E:0B09 (8F:D731): below the alert cap of his level
## setting 7E:0B0B (signed) he approaches it (8F:DB76), out of his striking box he chases it (8F:DA17), else he
## strikes (8F:D9F5). With no target his track goes back (8F:98AF) and he takes state 4 and his standing set
## (90:828E).
func anim_boy_following(slot: int) -> void:
	anim_put_word(DP_TRACK, anim_field(slot, anim_F_FOLLOW_TRACK))
	anim_aim_track_at_object(anim_DOG_RECORD)
	var boy := anim_BOY_RECORD
	if not anim_pursue(boy):
		return
	var target := anim_choose_target(boy, anim_word(anim_BOY_AGGRESSION))
	if target == 0:
		anim_release_slot_track(boy)
		anim_put_field(boy, anim_F_STATE_ID, anim_STATE_RESTING)
		anim_set_stand_animation()
		return
	if anim_below(anim_field(boy, anim_F_ALERT), rd16(anim_ALERT_CAPS + anim_word(anim_BOY_LEVEL))):
		anim_approach(boy)
	elif anim_target_out_of_range(boy):
		anim_chase(boy)
	else:
		anim_strike(boy)

## 8F:CD1D (port-108): the boy leads (the player's control). The idle countdown 7E:1466 is kept in dp $10 and drawn
## anew (8F:B23E: 1200 + a random 0..2047 + the draw's add-one bit; the leader test before the jump leaves the carry
## set for the draw). In an excited step (entry state bit 11) with a special button held (7E:0EC8 & 7E:0B25), an
## alert boy (+$2E at least $400) raises his level by 7E:0A54 less 3 up to 7E:0A52. The pad direction sets his
## facing (8F:CD51); the call requests are taken from 7E:0104 (bit 14: the boy into the call cells with bit 1;
## bit 6, when the dog is not halted: the dog with bit 2). A special request runs the action probe (8F:AB9E); with
## nothing found ahead, the map cell ahead (8F:CDAF) may hold a trigger (8F:AC35). Then excitement (8F:CDEB),
## moving (8F:CE09), the idle countdown (8F:CE1E) or the alert set (8F:CE31) end the step.
func anim_boy_leading() -> void:
	var boy := anim_BOY_RECORD
	anim_put_word(anim_IDLE_KEPT, anim_word(anim_IDLE_COUNTDOWN))
	var timer: Array = anim_random_draw(0x8FB23E, true)
	anim_put_word(anim_IDLE_COUNTDOWN, (int(timer[0]) & 0x07FF) + 0x04B0 + (1 if timer[1] else 0))
	var carry := false                   # the carry the idle draw (8F:CE40) is handed: the last unsigned test's
	if (anim_word(anim_ENTRY_STATE) & 0x0800) and (anim_word(anim_SPECIAL_REQUEST) & anim_word(anim_PAD_HELD)):
		var alert := anim_field(boy, anim_F_ALERT)
		carry = alert >= anim_ALERT_LEVEL
		if not anim_below(alert, anim_ALERT_LEVEL):
			var sum := alert + anim_word(anim_BOY_ALERT_RATE)
			var raised := ((sum & 0xFFFF) + 0xFFFD) & 0xFFFF
			var cap := anim_word(anim_BOY_ALERT_CAP)
			carry = raised >= cap
			anim_put_field(boy, anim_F_ALERT, raised if raised < cap else cap)
	anim_face_pad(boy, boy + anim_F_CONDITION, 0xC000)
	if anim_clear_bits(anim_REQUESTS, anim_DOG_REQUEST):
		anim_put_word(anim_CALL_SLOT, anim_BOY_RECORD)
		anim_set_bits(anim_CALL_BITS, 0x0002)
	if not (anim_field(anim_DOG_RECORD, anim_F_FLAGS) & 0x1021) and anim_clear_bits(anim_REQUESTS, anim_BOY_REQUEST):
		anim_put_word(anim_CALL_SLOT, anim_DOG_RECORD)
		anim_set_bits(anim_CALL_BITS, 0x0004)
	if anim_clear_bits(anim_REQUESTS, anim_word(anim_SPECIAL_REQUEST)):
		if not anim_find_object_ahead():
			anim_boy_idle(false)
			return
		var attributes := anim_cell_ahead_attributes(boy, 0x8FCDAF)
		if not (attributes & 0x8000):
			anim_boy_alert(false)
			return
		carry = anim_probe_triggers_around()
		if ((attributes ^ 0x0900) & 0x0F00) == 0:
			anim_boy_alert(carry)
			return
	if anim_word(anim_ENTRY_STATE) & 0x0800 and not (anim_word(anim_PAD_HELD) & anim_word(anim_SPECIAL_REQUEST)):
		if anim_field(boy, anim_F_ALERT) >= 0x0401:
			anim_boy_alert(true)
			return
		carry = false
		anim_clear_bits(boy + anim_F_STATE, anim_STATE_EXCITED)
	anim_boy_moving_or_idle(carry)

## 8F:CE09: moving (request bits 8..11): a turning request (mask 7E:0B23) turns (90:82A8), else the walk set; not
## moving: the idle countdown (8F:CE1E).
func anim_boy_moving_or_idle(carry: bool) -> void:
	var requests := anim_word(anim_REQUESTS)
	if not (requests & 0x0F00):
		anim_boy_idle(carry)
	elif requests & anim_word(anim_TURN_REQUEST):
		anim_enter_set_aside(0x9082A8)
	else:
		anim_set_walk_animation()

## 8F:CE31: unless excitement is held (7E:23BF), the boy gets excited (state bit 11) and takes his alert set
## (90:82D8); held: as 8F:CE09 (`carry` goes on to the idle draw).
func anim_boy_alert(carry: bool) -> void:
	if anim_word(anim_EXCITE_HOLD) != 0:
		anim_boy_moving_or_idle(carry)
		return
	anim_set_bits(anim_BOY_RECORD + anim_F_STATE, anim_STATE_EXCITED)
	anim_set_alert_animation()

## 8F:CE1E: standing. Without idle sets (7E:1462 zero) the standing set. Otherwise the kept countdown less one is
## stored back (7E:1466): at zero a random 1..16 (ORA #$FFF0, INC: as a negative word, 7E:1468) picks the idle phase,
## below zero the phase word 7E:1468 picks the set (negative: 7E:1462, else 7E:1464, by 90:8124); above zero the
## standing set. The draw is handed `carry` (the original's carry flag at 8F:CE40).
func anim_boy_idle(carry: bool) -> void:
	if anim_word(anim_IDLE_SET_A) == 0:
		anim_set_stand_animation()
		return
	var left := (anim_word(anim_IDLE_KEPT) - 1) & 0xFFFF
	anim_put_word(anim_IDLE_COUNTDOWN, left)
	if left == 0:
		var phase: Array = anim_random_draw(0x8FCE40, carry)
		anim_put_word(anim_IDLE_PHASE, ((int(phase[0]) | 0xFFF0) + 1) & 0xFFFF)
	elif not anim_negative(left):
		anim_set_stand_animation()
		return
	var record := anim_word(anim_IDLE_SET_A) if anim_negative(anim_word(anim_IDLE_PHASE)) else anim_word(anim_IDLE_SET_B)
	anim_set_animation(anim_BOY_RECORD, record)

## 8F:CDAF (the boy, 8F:CD1D's continuation) and 8F:CEE2 (the dog, 8F:CE61's continuation): the walk attributes
## of the map cell next to the object's cell (+$62: column, row) in its facing's direction (8F:C338: up a row,
## right, down a row, left). The cell index goes through the hardware multiplier (the map width 7E:08EE times the
## row); the map holds a tile word per cell (7F:0000), the tile's attributes at 7F:tile+4. `site` is the caller's
## own STA $4202 block (the multiplier store's row).
func anim_cell_ahead_attributes(slot: int, site: int) -> int:
	var cell := anim_field(slot, anim_F_GRID_CELL)
	anim_port_store(anim_MULTIPLIER, (cell & 0xFF00) | anim_word(anim_MAP_WIDTH), 2, site)
	var index := (((cell & 0x00FF) + rd16(anim_PRODUCT)) << 1) & 0xFFFF
	var stride := anim_word(GRID_ROW_STRIDE)
	match anim_direction_of_facing(anim_field(slot, anim_F_FACING), 0x8FC338):
		anim_UP:
			index -= stride
		anim_RIGHT:
			index += 2
		anim_DOWN:
			index += stride
		_:
			index -= 2
	var tile := rd16(anim_MAP_GRID | (index & 0xFFFF))
	return rd16(anim_MAP_GRID | ((tile + 4) & 0xFFFF))

## The four directions the facing tables 8F:C338 / 8F:C394 tell apart (per facing, a routine: up, right, down, left).
const anim_UP := 0
const anim_RIGHT := 1
const anim_DOWN := 2
const anim_LEFT := 3
const anim_DIRECTION_ROUTINES := {
	0x8FC338: {0xC30E: anim_UP, 0xC317: anim_RIGHT, 0xC31C: anim_DOWN, 0xC325: anim_LEFT},
	0x8FC394: {0xC34F: anim_UP, 0xC35E: anim_RIGHT, 0xC36D: anim_DOWN, 0xC37C: anim_LEFT},
}

## The direction of `facing` in the facing-indexed routine table `table` (a routine outside the four stops by name).
func anim_direction_of_facing(facing: int, table: int) -> int:
	var routine := rd16(table + (facing & 0x00FE))
	var routines: Dictionary = anim_DIRECTION_ROUTINES[table]
	if not routines.has(routine):
		stop("facing routine %04X of the table %06X not transcribed" % [routine, table])
		return anim_LEFT
	return int(routines[routine])

## 8F:AB9E: the action probe. The probe point is the object's position plus its facing's offset (8F:AC14 / 8F:AC24,
## dp $46/$48), its layer (+$18) the class (dp $44). The active list (7E:3DDF, linked by +$5E) is searched for an
## object marked for actions (+$68 bit 6) within $20 below and right of the point on the same layer: one found hands
## its position and layer bits to 7E:2421..2427 and starts its thread (8C:D232). Returns whether none was found (the
## original's carry: set when none was found).
func anim_find_object_ahead() -> bool:
	var slot := anim_word(anim_CUR_SLOT)
	var facing := anim_field(slot, anim_F_FACING)
	anim_put_word(anim_PROBE_X, anim_field(slot, ENTITY_X) + rd16(anim_PROBE_OFFSET_X + facing))
	anim_put_word(anim_PROBE_Y, anim_field(slot, ENTITY_Y) + rd16(anim_PROBE_OFFSET_Y + facing))
	anim_put_word(anim_PROBE_CLASS, anim_field(slot, anim_F_LAYER))
	var other := anim_word(anim_ACTIVE_HEAD)
	while true:
		if anim_field(other, anim_F_ACTION_FLAGS) & 0x0040 \
				and ((anim_field(other, ENTITY_Y) - anim_word(anim_PROBE_Y)) & 0xFFFF) < 0x0021 \
				and ((anim_field(other, ENTITY_X) - anim_word(anim_PROBE_X)) & 0xFFFF) < 0x0021 \
				and anim_field(other, anim_F_LAYER) == anim_word(anim_PROBE_CLASS):
			var layer := anim_put_action_point(other)
			anim_start_object_thread(other, layer & 0x0040)
			return false
		other = anim_field(other, anim_F_LINK)
		if other == 0:
			return true
	return true

## The action point cells 7E:2421..2427: the position, the layer's bits 4..5 and bit 6. Returns the layer word.
func anim_put_action_point(slot: int) -> int:
	anim_put_word(anim_ACTION_X, anim_field(slot, ENTITY_X))
	anim_put_word(anim_ACTION_Y, anim_field(slot, ENTITY_Y))
	var layer := anim_field(slot, anim_F_LAYER)
	anim_put_word(anim_ACTION_LEVEL, (layer & 0x0030) >> 4)
	anim_put_word(anim_ACTION_HIGH, layer & 0x0040)
	return layer

## 8F:AC35: the trigger probe around the object: the probe point 16 pixels ahead (8F:C394 by its facing), in map
## cells (/16) plus the zone's cell origin (7E:0F88 / 7E:0F8A), against the zone's trigger list (the long pointer
## 7E:106B, 7E:1069 bytes of 4-byte boxes: top, left, bottom, right, each followed by its script word): the first box
## holding the point starts that script (7E:2429 keeps the last one; the action list always starts it, 8F:ACCF).
## Returns the original's carry: false when a script started (8C:D241 leaves it clear), true when none did.
func anim_probe_triggers_around() -> bool:
	var slot := anim_word(anim_CUR_SLOT)
	var x := anim_field(slot, ENTITY_X)
	var y := anim_field(slot, ENTITY_Y)
	match anim_direction_of_facing(anim_field(slot, anim_F_FACING), 0x8FC394):
		anim_UP:
			y -= 0x10
		anim_RIGHT:
			x += 0x10
		anim_DOWN:
			y += 0x10
		_:
			x -= 0x10
	anim_put_word(anim_SCRATCH_12, 0x0010)
	anim_put_word(anim_PROBE_X, x & 0xFFFF)
	anim_put_word(anim_PROBE_Y, y & 0xFFFF)
	var list := anim_word(anim_TRIGGER_LIST) | (anim_byte(anim_TRIGGER_LIST + 2) << 16)
	anim_put_word(anim_LIST_POINTER, list & 0xFFFF)
	anim_put_word(anim_LIST_POINTER + 1, (list >> 8) & 0xFFFF)
	anim_put_word(anim_SCRATCH_12, anim_word(anim_TRIGGER_LIST_SIZE))
	anim_put_word(anim_SCRATCH_14, 0x0001)
	return anim_scan_trigger_boxes(slot, list, true)

## 8F:AC62 (port-108): the step-trigger probe at the object's own position against the zone's step trigger list
## (the long pointer 7E:1066, 7E:1064 bytes): a box holding the point starts its script unless it was the last one.
## Returns the original's carry: false when a script started, true when none did (no box, or the last one again).
func anim_probe_step_triggers() -> bool:
	var slot := anim_word(anim_CUR_SLOT)
	anim_put_word(anim_PROBE_X, anim_field(slot, ENTITY_X))
	anim_put_word(anim_PROBE_Y, anim_field(slot, ENTITY_Y))
	var list := anim_word(anim_STEP_LIST) | (anim_byte(anim_STEP_LIST + 2) << 16)
	anim_put_word(anim_LIST_POINTER, list & 0xFFFF)
	anim_put_word(anim_LIST_POINTER + 1, (list >> 8) & 0xFFFF)
	anim_put_word(anim_SCRATCH_12, anim_word(anim_STEP_LIST_SIZE))
	anim_put_word(anim_SCRATCH_14, 0)
	return anim_scan_trigger_boxes(slot, list, false)

## 8F:AC7F: the probe point (dp $46/$48) into map cells, then the box list at `list` (dp $12 bytes) is searched: a
## box holds the point when top <= row < bottom and left <= column < right (8-bit compares, the row first). The
## first match: with `always` its script starts; otherwise only when it is not the last one started (7E:2429).
## Returns the carry the original leaves: clear (false) when a script started (8C:D241's exit: its ROR of the shifted
## script word moves a zero bit out), set (true) otherwise (the CPY bound test, or the CPX equal to the last one).
func anim_scan_trigger_boxes(slot: int, list: int, always: bool) -> bool:
	var column := ((anim_word(anim_PROBE_X) >> 4) + anim_word(anim_ZONE_CELL_X)) & 0xFFFF
	var row := ((anim_word(anim_PROBE_Y) >> 4) + anim_word(anim_ZONE_CELL_Y)) & 0xFFFF
	anim_put_word(anim_PROBE_X, column)
	anim_put_word(anim_PROBE_Y, row)
	var size := anim_word(anim_SCRATCH_12)
	var i := 0
	while i < size:
		if (row & 0xFF) >= rd8(list + i) and (column & 0xFF) >= rd8(list + i + 1) \
				and (row & 0xFF) < rd8(list + i + 2) and (column & 0xFF) < rd8(list + i + 3):
			var script := rd16(list + i + 4)
			if not always:
				if script == anim_word(anim_LAST_TRIGGER):
					return true
				anim_put_word(anim_LAST_TRIGGER, script)
			anim_put_action_point(slot)
			anim_start_thread(script, slot)
			return false
		i += 6
	return true

## 8F:D232: an object's own thread (its +$66 script) starts with the object as owner; the thread's +$09 takes `word`.
func anim_start_object_thread(owner: int, word: int) -> void:
	var thread := anim_start_thread(anim_field(owner, anim_F_SCRIPT_ID), owner)
	anim_put_word(thread + 0x09, word)

## 8C:D241: the event script at the directory offset `script` (93:8000 + its base word: a word and a bank byte)
## starts in the first free VM slot (8C:D2FD) with `owner` (+$0D; a nonzero owner counts it in its +$3E), and the
## slot joins the VM queue 7E:2F28 (dp $86 its length). Returns the slot.
func anim_start_thread(script: int, owner: int) -> int:
	var entry := anim_SCRIPT_DIRECTORY + ((script + rd16(anim_SCRIPT_DIRECTORY)) & 0xFFFF)
	anim_put_word(anim_LIST_POINTER, rd16(entry))
	anim_put_word(anim_LIST_POINTER + 2, rd8(entry + 2))
	var thread := anim_allocate_thread()
	anim_put_word(thread + 0x0D, owner)
	if owner != 0:
		anim_put_field(owner, anim_F_THREADS, anim_field(owner, anim_F_THREADS) + 1)
	var length := anim_word(anim_VM_QUEUE_LENGTH)
	anim_put_word(anim_VM_QUEUE + length, thread)
	anim_put_word(anim_VM_QUEUE + length + 2, 0)
	anim_put_word(anim_VM_QUEUE_LENGTH, length + 2)
	return thread

## 8C:D2FD: the first free VM slot (7E:28FC + n x $4F, state word +3 zero) takes the thread at dp $26 (the word) /
## $28 (the byte): its pointer is the word's low 15 bits with bit 15 set, its bank $93 plus twice the byte plus the
## word's bit 15 (and the byte's bit 7 as the add's carry). State 2, the counters cleared, the ten staged arguments
## 7E:0E82.. move into the slot (and clear), the locals +$23..+$4E clear.
func anim_allocate_thread() -> int:
	var thread := anim_VM_SLOTS
	while anim_word(thread + 3) != 0:
		thread += anim_VM_SLOT_SIZE
		if thread >= anim_VM_QUEUE:
			stop("8C:D2FD: no free VM slot")
			return thread
	var word := anim_word(anim_LIST_POINTER)
	var byte := anim_byte(anim_LIST_POINTER + 2)
	var bank := (((byte << 1) | (word >> 15)) & 0xFF) + 0x93 + (byte >> 7)
	anim_put_byte(thread + 2, bank & 0xFF)
	anim_put_word(thread, (word & 0x7FFF) | 0x8000)
	anim_put_word(thread + 3, 0x0002)
	for field in [0x05, 0x09, 0x0B, 0x0D]:
		anim_put_word(thread + field, 0)
	for i in 10:
		anim_put_word(thread + 0x0F + 2 * i, anim_word(anim_VM_STAGED + 2 * i))
	for i in 10:
		anim_put_word(anim_VM_STAGED + 2 * i, 0)
	for field in range(0x23, 0x4F, 2):
		anim_put_word(thread + field, 0)
	return thread

## 8F:D2F5 (type 0): a roaming-flagged step runs as a roamer. Otherwise (script byte not $21, a behaviour state set)
## a chasing object picks its party target at once; any other first takes a track step or waits (8F:D932). Then
## the home range (8F:DA51), the party target (8F:D823), and the attack or settling down.
func anim_hunter(slot: int, script_byte: int) -> void:
	if anim_word(anim_ENTRY_FLAGS) & anim_ENTRY_ROAMING:
		anim_roamer(slot, script_byte)
		return
	if script_byte != anim_SCRIPT_MARK:
		var state := anim_field(slot, anim_F_STATE_ID)
		if state == anim_STATE_CHASING:
			anim_attack_or_settle(slot, anim_pick_party_target(slot), false)
			return
		if state != 0 and not anim_track_or_wait(slot):
			return
	if not anim_keep_home_range(slot):
		return
	anim_attack_or_settle(slot, anim_pick_party_target(slot), false)

## 8F:D718 (type A): script byte $21: a given target is chased, else the home range and settling down; any other
## byte: a track step or a wait (8F:D932), then a rest (the wait's set carry handed to the RNG step).
func anim_roamer(slot: int, script_byte: int) -> void:
	if script_byte != anim_SCRIPT_MARK:
		if anim_track_or_wait(slot):
			anim_rest(slot, true)
		return
	if anim_field(slot, anim_F_TARGET) != 0:
		anim_chase(slot)
		return
	if anim_keep_home_range(slot):
		anim_settle(slot)

## 8F:D6A5 (type 8): a party member it spots (8F:D645) is faced (80:AE77 on the deltas) and engaged; else it stands.
func anim_watcher(slot: int) -> void:
	var member := anim_spot_party_member(slot)
	if member == 0:
		anim_set_stand_animation()
		return
	anim_put_field(slot, anim_F_FACING, anim_facing_of_delta())
	anim_engage(slot, member)

## 8F:D6BF (port-172): an alert object (+$2E at least $400) rolls (RNG, under its type's spotting chance) and
## tests the leader (7E:0F44) against its type's reach box on both axes (the deltas kept in dp $02/$04); a leader
## inside it is faced with the eight-way facing of the deltas (80:ADEF) and engaged (8F:DBC7). Otherwise the
## object takes its type's moving animation (90:824B). Unlike 8F:D645 the leader is not tested for life.
func anim_ambusher(slot: int) -> void:
	var alert := anim_field(slot, anim_F_ALERT)
	if not anim_below(alert, anim_ALERT_LEVEL):
		var roll := _draw_random(0x8FD6CA, 1 if alert >= anim_ALERT_LEVEL else 0) & 0xFF
		if anim_below(roll, anim_type_word(slot, anim_TYPE_SPOT_CHANCE)):
			anim_put_word(anim_REACH, anim_type_word(slot, anim_TYPE_REACH))
			var leader := anim_word(anim_LEADER_SLOT)
			var dx := anim_put_delta(anim_DELTA_X, anim_field(leader, ENTITY_X) - anim_field(slot, ENTITY_X))
			if anim_size(dx) < anim_word(anim_REACH):
				var dy := anim_put_delta(anim_DELTA_Y, anim_field(leader, ENTITY_Y) - anim_field(slot, ENTITY_Y))
				if anim_size(dy) < anim_word(anim_REACH):
					anim_put_field(slot, anim_F_FACING, anim_eight_way_facing())
					anim_engage(slot, leader)
					return
	anim_set_walk_animation()

## 80:ADEF: the eight-way facing (0 up, 2 up-right, 4 right, ... $E up-left) of the vector dp $02 (x) / dp $04
## (y): per quadrant the magnitudes are compared at a half and a double of the x part (signed compares, as the
## original's: "below" is the top bit of the difference).
func anim_eight_way_facing() -> int:
	var dx := anim_word(anim_DELTA_X)
	var dy := anim_word(anim_DELTA_Y)
	if not anim_negative(dy):
		if not anim_negative(dx):
			if anim_below(dx, dy):
				return 6 if not anim_below((dx << 1) & 0xFFFF, dy) else 8
			return 4 if not anim_below(dx >> 1, dy) else 6
		var left := anim_negate(dx)
		if anim_below(left, dy):
			return 8 if anim_below((left << 1) & 0xFFFF, dy) else 0xA
		return 0xA if anim_below(left >> 1, dy) else 0xC
	if not anim_negative(dx):
		var right := anim_negate(dx)
		if anim_below(right, dy):
			return 2 if not anim_below((right >> 1) | 0x8000, dy) else 4
		return 0 if not anim_below((right << 1) & 0xFFFF, dy) else 2
	if anim_below(dx, dy):
		return 0xC if anim_below((dx >> 1) | 0x8000, dy) else 0xE
	return 0xE if anim_below((dx << 1) & 0xFFFF, dy) else 0

## 8F:D965 / 8F:D087: with a target: an object below its alert level approaches (8F:DB76), one whose target is out
## of its striking box chases (8F:DA17), else it strikes (8F:D9F5). Without one it settles (8F:D8C1). The dog's
## level test is the signed one against its level setting's cap (`dog_cap`).
func anim_attack_or_settle(slot: int, target: int, dog_cap: bool) -> void:
	if target == 0:
		anim_settle(slot)
		return
	var calm := false
	if dog_cap:
		calm = anim_below(anim_field(slot, anim_F_ALERT), rd16(anim_ALERT_CAPS + anim_word(anim_DOG_LEVEL)))
	else:
		calm = anim_field(slot, anim_F_ALERT) < anim_ALERT_LEVEL
	if calm:
		anim_approach(slot)
	elif anim_target_out_of_range(slot):
		anim_chase(slot)
	else:
		anim_strike(slot)

## 8F:D9F5: the object gives its track back, faces its target (the deltas dp $02/$04) and engages it.
func anim_strike(slot: int) -> void:
	anim_release_slot_track(slot)
	var target := anim_field(slot, anim_F_TARGET)
	anim_put_field(slot, anim_F_FACING, anim_facing_of_delta())
	anim_engage(slot, target)

## 8F:DBC7: the object engages `target` (kept in +$24; a target with no link links back to it): state 7 and the
## alert animation.
func anim_engage(slot: int, target: int) -> void:
	anim_put_field(slot, anim_F_TARGET, target)
	if anim_field(target, anim_F_LINKED) == 0:
		anim_put_field(target, anim_F_LINKED, slot)
	anim_put_field(slot, anim_F_STATE_ID, anim_STATE_ENGAGED)
	anim_set_alert_animation()

## 8F:DA17: chase the target (state 8): an object not anchored that gets a track aims it at the target and steps
## along it; otherwise it wanders about the target's position. Walking.
func anim_chase(slot: int) -> void:
	anim_put_field(slot, anim_F_STATE_ID, anim_STATE_CHASING)
	var target := anim_field(slot, anim_F_TARGET)
	if not (anim_field(slot, anim_F_FLAGS) & anim_BIT_ANCHORED) and not anim_negative(anim_acquire_track()):
		anim_aim_track_at_object(target)
		anim_follow_track(false)
	else:
		anim_put_word(anim_PROBE_X, anim_field(target, ENTITY_X))
		anim_put_word(anim_PROBE_Y, anim_field(target, ENTITY_Y))
		anim_wander()
	anim_set_walk_animation()

## 8F:DB76: approach the target (state 3). Already approaching in a step whose entry state lacks bit 0: the type's
## walking set as a scripted animation. Otherwise the track goes back, the object turns toward the target (8F:9D6E)
## and then by a random turn (the facing test's condition bit handed to the RNG step, its add-one bit added in),
## the result turned around (the facing's opposite) and walking.
func anim_approach(slot: int) -> void:
	if anim_field(slot, anim_F_STATE_ID) == anim_STATE_APPROACHING and not (anim_word(anim_ENTRY_STATE) & 1):
		anim_set_scripted_animation(slot, anim_type_word(slot, anim_TYPE_WALK))
		return
	anim_release_slot_track(slot)
	anim_put_field(slot, anim_F_STATE_ID, anim_STATE_APPROACHING)
	var target := anim_field(slot, anim_F_TARGET)
	var me := anim_word(anim_CUR_SLOT)
	var faced: Array = anim_face_point(me, anim_field(target, ENTITY_X), anim_field(target, ENTITY_Y))
	var draw: Array = anim_random_draw(0x8FDBAB, faced[1])
	var turn := rd16(anim_APPROACH_TURNS + (int(draw[0]) & 0x003E))
	var facing := turn + anim_field(me, anim_F_FACING) + (1 if draw[1] else 0)
	anim_put_field(me, anim_F_FACING, (facing ^ 0x0008) & 0x000E)
	anim_set_walk_animation()

## 8F:D8C1: no target: the track goes back (path.gd release_track, 8F:98C7), then a resting object strolls and a
## strolling one rests when its time is up (else nothing); any other state starts strolling now. The RNG step is
## handed the last unsigned test's bit (the time test, or the state against 5).
func anim_settle(slot: int) -> void:
	var track := anim_field(slot, anim_F_TRACK)
	if not anim_negative(track):
		release_track(track)
		anim_put_field(slot, anim_F_TRACK, NO_VALUE)
	var state := anim_field(slot, anim_F_STATE_ID)
	if state == anim_STATE_RESTING or state == anim_STATE_STROLLING:
		var due := anim_field(slot, anim_F_DUE)
		var clock := anim_word(anim_CLOCK)
		if not anim_below(due, clock):
			return
		if state == anim_STATE_RESTING:
			anim_stroll(slot, due >= clock)
		else:
			anim_rest(slot, due >= clock)
		return
	anim_put_field(slot, anim_F_DUE, 0)
	anim_stroll(slot, state >= anim_STATE_STROLLING)

## 8F:D8F5: rest (state 4) for a random 20..147 frames (the RNG's add-one bit folded in), standing.
func anim_rest(slot: int, rotate_in: bool) -> void:
	anim_put_field(slot, anim_F_STATE_ID, anim_STATE_RESTING)
	var draw: Array = anim_random_draw(0x8FD8FB, rotate_in)
	anim_put_field(slot, anim_F_DUE, anim_clock_after((int(draw[0]) & 0x007F) + 0x0014, draw[1]))
	anim_set_stand_animation()

## 8F:D90F: stroll (state 5) in a random straight facing for a random 30..93 frames (from the RNG state's second
## byte, the add-one bit folded in), walking.
func anim_stroll(slot: int, rotate_in: bool) -> void:
	anim_put_field(slot, anim_F_STATE_ID, anim_STATE_STROLLING)
	var draw: Array = anim_random_draw(0x8FD915, rotate_in)
	anim_put_field(slot, anim_F_FACING, int(draw[0]) & 0x000C)
	anim_put_field(slot, anim_F_DUE, anim_clock_after((anim_word(RNG_STATE + 1) & 0x003F) + 0x001E, draw[1]))
	anim_set_walk_animation()

## The clock value `frames` (+1 for the RNG's add-one bit) from now: the original's ADC pair, whose first sum
## never carries into the second.
func anim_clock_after(frames: int, add_one: bool) -> int:
	return (frames + (1 if add_one else 0) + anim_word(anim_CLOCK)) & 0xFFFF

## 90:82D8: the current object's set for its alert quarter (type words $38..$3E; from the third quarter on it is
## marked alarmed, +$14 bit 9). None: nothing. A limited set ($480A..$4839) spends a budget byte (7E:2345 by
## 7E:2349 / 2); a spent budget gives set $452E. A set whose selector has bit 14 first rewrites the facing through
## the facing table. Then the set as a scripted animation (90:811B).
func anim_set_alert_animation() -> void:
	var slot := anim_word(anim_CUR_SLOT)
	var type := anim_field(slot, anim_F_TYPE)
	var alert := anim_field(slot, anim_F_ALERT)
	var quarter := mini(alert >> 10, 3)
	if quarter >= 2:
		anim_put_field(slot, anim_F_CONDITION, anim_field(slot, anim_F_CONDITION) | anim_BIT_ALARMED)
	var record := rd16(anim_TYPE_DEFS | ((anim_TYPE_ALERT_SETS + 2 * quarter + type) & 0xFFFF))
	if record == 0:
		return
	if record >= anim_LIMITED_SETS and record < anim_LIMITED_SETS_END:
		var budget := anim_SET_BUDGETS + ((anim_word(anim_SET_BUDGET_INDEX) & 0x00FE) >> 1)
		var left := anim_word(budget) & 0x00FF
		if left == 0:
			record = anim_SPENT_SET
		else:
			anim_put_byte(budget, left - 1)
	if rd16(anim_ANIM_SETS + 2 + record) & 0x4000:
		anim_put_word(anim_SET_SCRATCH, record)
		anim_put_field(slot, anim_F_FACING, rd16(anim_FACING_OFFSETS + anim_field(slot, anim_F_FACING)))
	anim_set_scripted_animation(slot, record)

## 90:8260: the current object's set `moving` when it moved this step, else `standing` (kept in dp $12).
func anim_set_moving_or_standing(standing: int, moving: int) -> void:
	anim_put_word(anim_SET_SCRATCH, standing)
	var slot := anim_word(anim_CUR_SLOT)
	anim_set_animation(slot, moving if (anim_field(slot, anim_F_MOVING) & 0x00FF) != 0 else standing)


# ---- the dog (8F:D03D, type 6) -----------------------------------------------------------------------------------
## 8F:D03D: the dog as the leader runs its leading logic (8F:CE61). Otherwise its follow track is aimed at the boy;
## a dog that is down goes its own way (8F:D236); else the pursuit pacing (8F:D169) and, when it is called (7E:0EC8
## bits 4/5), its goal (8F:CFAD), in the order the pace switch 7E:23C3 sets. Then a target at its level (8F:D731)
## is attacked, else the goal (when one is set and a track is free; arrived: walk there) or its idle states.
func anim_dog(slot: int) -> void:
	if slot == anim_word(anim_LEADER_SLOT):
		anim_dog_leading()
		return
	anim_put_word(DP_TRACK, anim_field(slot, anim_F_FOLLOW_TRACK))
	anim_aim_track_at_object(anim_BOY_RECORD)
	var dog := anim_DOG_RECORD
	if anim_field(dog, anim_R_COUNTER) == 0:
		anim_dog_down(dog)
		return
	if anim_word(anim_PACE_SWITCH) != 0:
		if not anim_pursue(dog):
			return
		if anim_word(anim_DOG_ORDERS) & 0x0030:
			anim_dog_to_goal(dog)
			return
	else:
		if anim_word(anim_DOG_ORDERS) & 0x0030:
			anim_dog_to_goal(dog)
			return
		if not anim_pursue(dog):
			return
	var target := anim_choose_target(dog, anim_word(anim_DOG_AGGRESSION))
	if target != 0:
		anim_attack_or_settle(dog, target, true)
		return
	var release := true
	if anim_word(anim_DOG_GOAL_ON) != 0 and not anim_negative(anim_acquire_near_track()):
		anim_aim_dog_at_goal()
		if anim_track_arrived():
			anim_follow_track(true)
			anim_put_field(dog, anim_F_STATE_ID, anim_STATE_DOG_GOAL)
			anim_set_moving_or_standing(anim_word(anim_DOG_STAND_SET), anim_word(anim_DOG_MOVE_SET))
			return
		release = false
	if release:
		anim_release_slot_track(dog)
	anim_dog_idle(dog)

## 8F:D0E8: the dog's idle round: sitting (state $B) until its time, then looking about (state $D, a random facing
## from the facing table, its moving set); looking, in a state-bit-0 step, starts playing (state $C, 10..74 frames);
## playing until its time, and any other state, sits down (60..315 frames). The RNG step is handed the last unsigned
## test's bit (the state against $C, the time test, or the equal state test).
func anim_dog_idle(dog: int) -> void:
	var state := anim_field(dog, anim_F_STATE_ID)
	var rotate_in := state >= anim_STATE_DOG_PLAYING
	if state == anim_STATE_DOG_SITTING:
		var due := anim_field(dog, anim_F_DUE)
		if not anim_below(due, anim_word(anim_CLOCK)):
			return
		anim_put_field(dog, anim_F_STATE_ID, anim_STATE_DOG_LOOKING)
		var look: Array = anim_random_draw(0x8FD125, due >= anim_word(anim_CLOCK))
		anim_put_field(dog, anim_F_FACING, rd16(anim_FACING_OFFSETS + (int(look[0]) & 0x000E)))
		anim_set_scripted_animation(dog, anim_word(anim_DOG_MOVE_SET))
		return
	if state == anim_STATE_DOG_LOOKING:
		if not (anim_word(anim_ENTRY_STATE) & 1):
			return
		anim_put_field(dog, anim_F_STATE_ID, anim_STATE_DOG_PLAYING)
		var play: Array = anim_random_draw(0x8FD149, true)
		anim_put_field(dog, anim_F_DUE, anim_clock_after((int(play[0]) & 0x003F) + 0x000A, play[1]))
		anim_set_scripted_animation(dog, anim_word(anim_DOG_PLAY_SET))
		return
	if state == anim_STATE_DOG_PLAYING:
		var due := anim_field(dog, anim_F_DUE)
		if not anim_below(due, anim_word(anim_CLOCK)):
			return
		rotate_in = due >= anim_word(anim_CLOCK)
	anim_put_field(dog, anim_F_STATE_ID, anim_STATE_DOG_SITTING)
	var sit: Array = anim_random_draw(0x8FD100, rotate_in)
	anim_put_field(dog, anim_F_DUE, anim_clock_after((int(sit[0]) & 0x00FF) + 0x003C, sit[1]))
	anim_set_animation(dog, anim_word(anim_DOG_SIT_SET))

## 8F:D236: the dog is down: its track goes back, the pursuit pacing with the long thresholds (13/10/8/4, or 4/3/3/1
## with the pace switch), then state $A and its rest set.
func anim_dog_down(dog: int) -> void:
	anim_release_slot_track(dog)
	var short := anim_word(anim_PACE_SWITCH) != 0
	anim_put_word(anim_PURSUIT_BUDGET, 0x0004 if short else 0x000D)
	anim_put_word(anim_PURSUIT_RUN, 0x0003 if short else 0x000A)
	anim_put_word(anim_PURSUIT_CHASE, 0x0003 if short else 0x0008)
	anim_put_word(anim_PURSUIT_NEAR, 0x0001 if short else 0x0004)
	if not anim_pace_pursuit(dog):
		return
	anim_put_field(dog, anim_F_STATE_ID, anim_STATE_DOG_DOWN)
	anim_set_animation(dog, anim_word(anim_DOG_REST_SET))

## 8F:CFAD: the dog heads for its goal (state 9): with a goal set and a track free, the track is aimed at it and the
## dog steps along (arrived: its moving set when it moved, else standing); otherwise it stands.
func anim_dog_to_goal(dog: int) -> void:
	anim_put_field(dog, anim_F_STATE_ID, anim_STATE_DOG_GOAL)
	if anim_word(anim_DOG_GOAL_ON) != 0 and not anim_negative(anim_acquire_near_track()):
		anim_aim_dog_at_goal()
		anim_follow_track(false)
		if anim_track_arrived():
			anim_set_moving_or_standing(anim_word(anim_DOG_STAND_SET), anim_word(anim_DOG_MOVE_SET))
			return
	anim_set_animation(dog, anim_word(anim_DOG_STAND_SET))

## The goal point and its class as the probe (dp $46 / $48 / $44), then the current track aimed at it (8F:A75B).
func anim_aim_dog_at_goal() -> void:
	anim_put_word(anim_PROBE_X, anim_word(anim_DOG_GOAL_X))
	anim_put_word(anim_PROBE_Y, anim_word(anim_DOG_GOAL_Y))
	anim_put_word(anim_PROBE_CLASS, anim_word(anim_DOG_GOAL_CLASS))
	anim_aim_track_at_probe()

## The current track (dp $4E) has arrived at its route.
func anim_track_arrived() -> bool:
	return (anim_word(TRACK_BASE + TRACK_FLAGS + anim_word(DP_TRACK)) & TRACK_ARRIVED) != 0

## 8F:CE61: the dog leads. In an excited step (entry state bit 11) its alert level, once alert, grows by its rate
## less 3 up to 7E:0A9C; the pad direction sets its facing; the call requests (dog, then the boy when he is not
## down or halted) are taken from 7E:0104 into the call cells. A special request runs the action probe (8F:AB9E,
## port-155): a find ahead ends the step standing (8F:CF57); no find, and the walk attributes of the
## map cell ahead (8F:CEE2) decide — an unmarked tile (bit 15 clear) hands the step to the excitement test's
## member branch (8F:CF5B), a marked one runs the trigger probe around the dog (8F:AC35) and the step goes on to
## the excitement test. An excited step that is not ordered by the special mask: an alive dog over $400 that is
## not held gets excited (state bit 11) and takes its alert set; otherwise the excitement clears. Then: a dog that
## is down walks when moving, else rests; a called dog steers (8F:CF85); else it stands, turns (90:82A8, set
## aside) or walks by the request bits.
func anim_dog_leading() -> void:
	var dog := anim_DOG_RECORD
	if anim_word(anim_ENTRY_STATE) & 0x0800:
		var alert := anim_field(dog, anim_F_ALERT)
		if not anim_below(alert, anim_ALERT_LEVEL):
			var raised := (alert + anim_word(anim_DOG_ALERT_RATE) + 0xFFFD) & 0xFFFF
			var cap := anim_word(anim_DOG_ALERT_CAP)
			anim_put_field(dog, anim_F_ALERT, raised if raised < cap else cap)
	anim_face_pad(dog, dog + anim_F_CONDITION, 0xC000)
	if anim_clear_bits(anim_REQUESTS, anim_DOG_REQUEST):
		anim_put_word(anim_CALL_SLOT, anim_DOG_RECORD)
		anim_set_bits(anim_CALL_BITS, 0x0004)
	if not (anim_field(anim_BOY_RECORD, anim_F_FLAGS) & 0x1021) and anim_clear_bits(anim_REQUESTS, anim_BOY_REQUEST):
		anim_put_word(anim_CALL_SLOT, anim_BOY_RECORD)
		anim_set_bits(anim_CALL_BITS, 0x0002)
	var member_branch := false
	if anim_clear_bits(anim_REQUESTS, anim_word(anim_SPECIAL_REQUEST)):
		if not anim_find_object_ahead():
			anim_set_stand_animation()
			return
		var attributes := anim_cell_ahead_attributes(dog, 0x8FCEEB)
		if attributes & 0x8000:
			anim_probe_triggers_around()
		else:
			member_branch = true
	if member_branch or ((anim_word(anim_ENTRY_STATE) & 0x0800) and not (anim_word(anim_DOG_ORDERS) & anim_word(anim_SPECIAL_REQUEST))):
		if not member_branch and anim_field(dog, anim_F_ALERT) < 0x0401:
			anim_clear_bits(dog + anim_F_STATE, anim_STATE_EXCITED)
		elif anim_field(dog, anim_R_COUNTER) == 0:
			anim_clear_bits(dog + anim_F_STATE, anim_STATE_EXCITED)
		elif anim_word(anim_EXCITE_HOLD) == 0:
			anim_set_bits(dog + anim_F_STATE, anim_STATE_EXCITED)
			anim_set_alert_animation()
			return
	if anim_field(dog, anim_R_COUNTER) == 0:
		if anim_word(anim_REQUESTS) & 0x0F00:
			anim_set_walk_animation()
		else:
			anim_set_animation(dog, anim_word(anim_DOG_REST_SET))
		return
	if anim_word(anim_DOG_ORDERS) & 0x0030:
		anim_dog_steer(dog)
		return
	var requests := anim_word(anim_REQUESTS)
	if not (requests & 0x0F00):
		anim_set_stand_animation()
	elif requests & anim_word(anim_TURN_REQUEST):
		anim_enter_set_aside(0x9082A8)
	else:
		anim_set_walk_animation()

## 8F:CF85: a called leading dog: with a pad direction it faces it (the second table while 7E:08EA is set) and
## takes its moving or standing set; without one it heads for its goal (8F:CFAD).
func anim_dog_steer(dog: int) -> void:
	if not anim_face_pad(dog, anim_STEER_ALT, 0xFFFF):
		anim_dog_to_goal(dog)
		return
	anim_set_moving_or_standing(anim_word(anim_DOG_STAND_SET), anim_word(anim_DOG_MOVE_SET))

## The facing of the pad direction (7E:0105 low nibble) from the facing table; the second table when the word at
## `alternate_cell` has a bit of `alternate_bits` (read only when there is a direction). Returns whether there was one.
func anim_face_pad(dog: int, alternate_cell: int, alternate_bits: int) -> bool:
	var pad := anim_word(anim_PAD) & 0x000F
	if pad == 0:
		return false
	var table := anim_PAD_FACING_ALT if anim_word(alternate_cell) & alternate_bits else anim_PAD_FACING
	anim_put_field(dog, anim_F_FACING, rd8(table + pad))
	return true

## TRB on a word cell: clears `bits` and returns whether any was set (the cell is written either way).
func anim_clear_bits(cell: int, bits: int) -> bool:
	var value := anim_word(cell)
	anim_put_word(cell, value & ~bits & 0xFFFF)
	return (value & bits) != 0

## TSB on a word cell: sets `bits` (the cell is written either way).
func anim_set_bits(cell: int, bits: int) -> void:
	anim_put_word(cell, anim_word(cell) | bits)


## The decimal digits of `value` into dp $02.. (objpass.gd's 80:870C, `decimal_digits`); returns the digit count.
func anim_decimal_digits(_site: int, value: int) -> int:
	return int(call("decimal_digits", value)[1])


## The walk class of the probe point dp $46/$48 into dp $44 (objpass.gd's 8F:A8E4, `obj_classify_probe_point`).
func anim_classify_probe() -> void:
	call("obj_classify_probe_point")


## The type handler named by the 8F:CB75 table (its word at the handler index); its return ends the step.
func anim_run_type_handler(slot: int, handler: int, script_byte: int) -> void:
	var entry := rd16(anim_TYPE_HANDLERS + handler)
	anim_handler_runs[entry] = int(anim_handler_runs.get(entry, 0)) + 1
	anim_type_handler(slot, entry, script_byte)

## Dispatches per 8F:CB75 table value (the replays reset it per recorded call and print the handlers each ran).
var anim_handler_runs := {}

## The RNG step (named event) handed `rotate_in`; returns [the value, its add-one bit].
func anim_random_draw(site: int, rotate_in: bool) -> Array:
	var drawn := random_draw(site, rotate_in)
	return [int(drawn.value), bool(drawn.add_one)]


