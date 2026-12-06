## mixed_c/object_steps.gd — object-script steps, the footprint test, the pause map redraw and the steered object
## walk (mission port-242, mixed set C).
##
## The routines of this file run inside the object pass: the object-script opcode entries (90:8381, 90:8815) with
## the object in Y and the script cursor in dp $5D (word) / $5F (bank); the footprint test 8F:B885 on the object
## at dp $4C; the pause camera's background map redraw (90:937E, 90:93AF) on the scroll mirrors and the zone grid;
## the axis record step 8E:DFB2 and the steered walk 91:9823 on the object's linked records. Where the object
## pass host chain already holds the readable body (objpass/objpass.gd run_handler and redraw_map, entity/b885.gd
## footprint_is_blocked, the direction 80:AEAB and the polar step 80:B01C) the entry calls it; 8E:DFB2 and
## 91:9823 are written here. The host chain is the event VM's pass-call file (vm_ops/pass_calls.gd), whose map-row
## redraw keeps the original's port-store order. Nothing here is wired into the playthrough; the recorded-call
## check drives these entries over that chain. The footprint entries 8F:B885, 8F:B97A and 90:8815 keep words-first
## docs: on the calls that send the footprint's open sound the original waits on the APU port $2142 with a compare,
## and the recording keeps that read without its value, so those calls cannot be replayed (see the registry).
extends "res://engine/vm_ops/pass_calls.gd"

const MC_RECORD_SPEED := 0x0000           # axis record word: the speed factor (0: no main term)
const MC_RECORD_FIRST_RATE := 0x0002      # axis record word: the first follow rate (0: none)
const MC_RECORD_SECOND_RATE := 0x0004     # axis record word: the second follow rate (0: none)
const MC_RECORD_TARGET := 0x0006          # axis record word: the target the position heads for
const MC_RECORD_POSITION := 0x000A        # axis record word: the position (whole part in the high byte's sum)
const MC_RECORD_START := 0x000C           # axis record word: the start the distance is measured from
const MC_RECORD_SNAPSHOT := 0x000E        # axis record word: the position at the step's start
const MC_RECORD_DISTANCE := 0x0010        # axis record word: start minus target
const MC_RECORD_LAG := 0x0012             # axis record word: subtracted from the distance for the second rate
const MC_RECORD_DRIFT := 0x0014           # axis record word: the drift the first rate builds up
const MC_RECORD_STEP := 0x0016            # axis record word: the step this frame (8.8)
const MC_MULTIPLIER := 0x004202           # the hardware multiplier: factor byte, then the second byte starts it
const MC_PRODUCT := 0x004216

const MC_OBJ_LENGTH := 0x0040             # object word: the step length the walk takes
const MC_OBJ_AXIS_TARGET := 0x0042        # object word: the axis target handed to the record (and its result)
const MC_OBJ_HEADING := 0x0044            # object word: the heading the step goes along
const MC_OBJ_TURN := 0x0046               # object word: the turn added to the record's result
const MC_OBJ_X := 0x0048                  # object word: the walk position x
const MC_OBJ_Y := 0x004A                  # object word: the walk position y
const MC_OBJ_RECORD := 0x004C             # object word: its axis record
const MC_OBJ_FOLLOW := 0x002C             # object word: the cell holding the object it follows
const MC_FOLLOWED_X := 0x001A             # followed object word: x
const MC_FOLLOWED_Y := 0x001C             # followed object word: y
const MC_FOLLOWED_HEIGHT := 0x001E        # followed object word: the height


## 90:8381 - script opcode 0x1F, random wait: the byte after the opcode is the range a random draw (80:859B,
## handed the entry carry) is scaled into on the hardware multiplier; the byte after that plus the scaled draw is
## the tick count the object sleeps for, and the cursor steps over both bytes and is saved into the object. The
## body is the object pass host's run_handler arm of this entry.
func wait_random_frames(object: int, carry_in: bool) -> void:
	run_handler(0x908381, 0x1F, object & 0xFFFF, carry_in)


## The footprint's open sound, 8F:B97A (not registered: its sound send waits on the APU port $2142, a read the
## recording keeps without its value, so no recorded call through it can be replayed): when the open-sound
## table's entry for the footprint is not negative it goes to the sound sender (8C:8662) with the record offset
## `record_offset` the test reached; the test then answers open (carry clear). The body is entity/b885.gd's open
## arm.
func footprint_open_sound(record_offset: int) -> bool:
	return _footprint_open(record_offset & 0xFFFF)


## Whether the footprint is blocked, 8F:B885 (not registered: its open arm reaches the sound send of 8F:B97A and
## its unvalued APU port read). Is the footprint of the object at dp $4C blocked? No footprint record (or one of
## another kind) or all four corners on blocking ground answer blocked (carry set); the first open corner sends
## the open sound (8F:B97A) and answers open. The body is entity/b885.gd's footprint_is_blocked.
func footprint_blocked() -> bool:
	return footprint_is_blocked(get16(SLOT))


## Stand when the footprint is clear, the object-script entry 90:8815 (opcode 0x48; not registered: its footprint
## test reaches the sound send of 8F:B97A and its unvalued APU port read): when the footprint test (8F:B885) finds
## the object at dp $4C open, its type's standing animation is selected and the script resumes from the object's
## resulting cursor and bank. The body is the object pass host's run_handler arm of this entry.
func stand_when_footprint_clear(object: int) -> void:
	run_handler(0x908815, 0x48, object & 0xFFFF, false)


## 90:937E - redraw the first background map at the pause camera: its scroll mirror ($010E / $0110) gives the
## first map column and row, the column and row windows are set, and the map rows go to VRAM from the zone grid
## (90:93E4). The body is the object pass host's redraw_map of the first map.
func redraw_first_map() -> void:
	redraw_map(true)


## 90:93AF - redraw the second background map at the pause camera: as 90:937E from the second scroll mirror
## ($0112 / $0114), with the second map's VRAM base and tile table. The body is the object pass host's redraw_map
## of the second map.
func redraw_second_map() -> void:
	redraw_map(false)


## 8E:DFB2 - one step of an axis record (the record at `record`): the position is kept as the step's snapshot,
## the distance from the start to the target is measured, and the step is built from up to three terms on the
## hardware multiplier, each a rate byte times the distance's high byte with the distance's sign: the speed term,
## the first follow rate (which also feeds the record's drift) and the second follow rate on the distance less
## the lag. The step's high byte, sign-extended, moves the position.
func step_axis_record(record: int) -> void:
	record &= 0xFFFF
	put_slot16(record, MC_RECORD_SNAPSHOT, slot16(record, MC_RECORD_POSITION))
	put_slot16(record, MC_RECORD_STEP, 0)
	var distance := w16(slot16(record, MC_RECORD_START) - slot16(record, MC_RECORD_TARGET))
	put_slot16(record, MC_RECORD_DISTANCE, distance)
	if slot16(record, MC_RECORD_SPEED) != 0:
		var term := axis_product(distance, slot16(record, MC_RECORD_SPEED))
		put_slot16(record, MC_RECORD_STEP, term)
	if slot16(record, MC_RECORD_FIRST_RATE) != 0:
		put_slot16(record, MC_RECORD_STEP, w16(slot16(record, MC_RECORD_DRIFT) + slot16(record, MC_RECORD_STEP)))
		var drift := axis_product(slot16(record, MC_RECORD_DISTANCE), slot16(record, MC_RECORD_FIRST_RATE))
		put_slot16(record, MC_RECORD_DRIFT, w16(slot16(record, MC_RECORD_DRIFT) + drift))
	if slot16(record, MC_RECORD_SECOND_RATE) != 0:
		var lagged := w16(slot16(record, MC_RECORD_DISTANCE) - slot16(record, MC_RECORD_LAG))
		var term := axis_product(lagged, slot16(record, MC_RECORD_SECOND_RATE))
		put_slot16(record, MC_RECORD_STEP, w16(slot16(record, MC_RECORD_STEP) + term))
	var step := slot16(record, MC_RECORD_STEP)
	var whole := (step >> 8) & 0x00FF
	if step & 0x8000:
		whole |= 0xFF00
	put_slot16(record, MC_RECORD_POSITION, w16(slot16(record, MC_RECORD_POSITION) + whole))


## One term of 8E:DFB2: the magnitude of `distance` byte-swapped and merged with the rate word goes to the
## multiplier as one word (factor byte, then the byte that starts it); the product comes back with the
## distance's sign.
func axis_product(distance: int, rate: int) -> int:
	var negative := (distance & 0x8000) != 0
	var magnitude := w16(-distance) if negative else distance
	var operands := (((magnitude & 0xFF) << 8) | ((magnitude >> 8) & 0xFF)) | rate
	store(MC_MULTIPLIER, operands & 0xFFFF, 2)
	var product := rd16(MC_PRODUCT)
	return w16(-product) if negative else product


## 91:9823 - the steered walk of the object in Y: its axis record (+$4C) heads for the object's axis target
## (+$42) from a zero start and steps (8E:DFB2); the record's snapshot becomes the new axis target and, plus the
## object's turn (+$46), its heading (+$44). The offset to the followed object (the object in the cell at +$2C;
## its y raised by its height's complement over sixteen less $800) gives the new turn (80:AEAB), and the step of
## the object's length (+$40) along the heading (80:B01C) moves the walk position (+$48 / +$4A).
func steer_object(object: int) -> void:
	object &= 0xFFFF
	var record := slot16(object, MC_OBJ_RECORD)
	put_slot16(record, MC_RECORD_TARGET, slot16(object, MC_OBJ_AXIS_TARGET))
	put_slot16(record, MC_RECORD_START, 0)
	step_axis_record(record)
	var snapshot := slot16(record, MC_RECORD_SNAPSHOT)
	put_slot16(object, MC_OBJ_AXIS_TARGET, snapshot)
	put_slot16(object, MC_OBJ_HEADING, w16(snapshot + slot16(object, MC_OBJ_TURN)))
	var followed := get16(slot16(object, MC_OBJ_FOLLOW))
	var dx := w16(slot16(followed, MC_FOLLOWED_X) - slot16(object, MC_OBJ_X))
	put16(0x0002, dx)
	var raised := w16(((slot16(followed, MC_FOLLOWED_HEIGHT) ^ 0x7FFF) >> 4) - 0x0800)
	var dy := w16(raised + slot16(followed, MC_FOLLOWED_Y) - slot16(object, MC_OBJ_Y))
	put16(0x0004, dy)
	put_slot16(object, MC_OBJ_TURN, direction_of(dx, dy))
	put16(0x0006, slot16(object, MC_OBJ_LENGTH))
	polar_step(slot16(object, MC_OBJ_HEADING))
	put_slot16(object, MC_OBJ_X, w16(get16(0x0002) + slot16(object, MC_OBJ_X)))
	put_slot16(object, MC_OBJ_Y, w16(get16(0x0004) + slot16(object, MC_OBJ_Y)))
