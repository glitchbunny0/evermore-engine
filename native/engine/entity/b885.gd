## b885.gd — entity footprint ground test and the shared named-event surface.
## Game state keeps its original WRAM layout; the record and grid accesses below are named by their domain meaning.
extends "res://engine/entity/memory_host.gd"

const ENTITY_MEMORY := 0x7E0000
const DP_FOOTPRINT_X := 0x7E0012
const DP_FOOTPRINT_Y := 0x7E0014
const DP_LEFT_GRID := 0x7E0016
const DP_RIGHT_GRID := 0x7E0018
const DP_RECORD_POINTER := 0x7E0026
const DP_CURRENT_SLOT := 0x7E004C
const SLOT_RECORD_OFFSET := 0x0006
const SLOT_RECORD_BANK := 0x0007
const SLOT_X := 0x001A
const SLOT_Y := 0x001C
const MAP_WIDTH := 0x7E08EE
const GRID_INDEX := 0x7F0000
const TILE_RECORDS := 0x7F0004
const IO_MULTIPLIER := 0x004202
const IO_PRODUCT := 0x004216
const FOOTPRINT_KIND := 0x06
const WALK_CLASS_INVERSION := 0x0100
const WALK_CLASS_MASK := 0x0F00
const OPEN_SOUND_TABLE := 0x8C8700
const OPEN_SOUND_INDEX := 0x002C
const OPEN_SOUND_SITE := 0x8FB986
const SOUND_SENDER := 0x8C8662


static func _word(value: int) -> int:
	return value & 0xFFFF


static func _sum16(first: int, second: int, extra: int = 0) -> Array:
	## Return the wrapped sum and its unsigned overflow; chained additions consume that overflow once.
	var total := first + second + extra
	return [total & 0xFFFF, 1 if total > 0xFFFF else 0]


static func _signed_byte(value: int) -> int:
	return value | 0xFF00 if value & 0x80 else value


static func _grid_axis(value: int) -> Array:
	## Three logical shifts produce the grid coordinate and the bit consumed by the following addition.
	var masked := value & 0x07F0
	return [masked >> 3, (masked >> 2) & 1]


func _put16(address: int, value: int) -> void:
	store(address, value & 0xFFFF, 2)


func _slot16(slot: int, field: int) -> int:
	return rd16(ENTITY_MEMORY + slot + field)


func _record_byte(pointer: int, offset: int) -> int:
	return rd8(pointer + offset)


func _multiply_row(row_word: int) -> int:
	## The row byte and zone width are the two operands of the map-grid row product.
	var width := rd16(MAP_WIDTH)
	_put16(IO_MULTIPLIER, ((row_word & 0xFF) << 8) | ((row_word >> 8) & 0xFF) | width)
	return rd16(IO_PRODUCT)


func _corner_is_blocked(index: int) -> bool:
	## The grid index is already a byte offset: the row and column arithmetic counts two-byte cells.
	var tile_pointer := rd16(GRID_INDEX + _word(index))
	var tile := rd16(TILE_RECORDS + tile_pointer)
	return ((tile ^ WALK_CLASS_INVERSION) & WALK_CLASS_MASK) != 0


func _footprint_open(last_record_offset: int) -> bool:
	var command := rd16(OPEN_SOUND_TABLE + OPEN_SOUND_INDEX)
	if command & 0x8000 == 0:
		footprint_sound(command, last_record_offset)
	return false


## True when no footprint record exists, the record has another kind, or all four corners are on blocking ground.
func footprint_is_blocked(slot: int) -> bool:
	var record_bank := _slot16(slot, SLOT_RECORD_BANK)
	if record_bank == 0:
		return true
	_put16(DP_RECORD_POINTER + 1, record_bank)
	var record_offset := _word(_slot16(slot, SLOT_RECORD_OFFSET) + 1)
	_put16(DP_RECORD_POINTER, record_offset)
	var record := ((record_bank & 0xFF00) << 8) | record_offset
	if _record_byte(record, 0) != FOOTPRINT_KIND:
		return true

	var top := _sum16(_signed_byte(_record_byte(record, 2)), _slot16(slot, SLOT_Y))
	_put16(DP_FOOTPRINT_Y, top[0])
	var top_axis := _grid_axis(top[0])
	var top_row := _sum16(top_axis[0], 2, top_axis[1])
	var row_product := _multiply_row(top_row[0])

	var left := _sum16(_signed_byte(_record_byte(record, 1)), _slot16(slot, SLOT_X))
	_put16(DP_FOOTPRINT_X, left[0])
	var left_axis := _grid_axis(left[0])
	var left_column := _sum16(left_axis[0], 2, left_axis[1])
	_put16(DP_LEFT_GRID, left_column[0])
	var upper_left := _sum16(left_column[0], row_product, left_column[1])
	if not _corner_is_blocked(upper_left[0]):
		return _footprint_open(1)

	var right := _sum16(_record_byte(record, 3) & 0xFF, rd16(DP_FOOTPRINT_X))
	var right_axis := _grid_axis(right[0])
	var right_column := _word(right_axis[0] - 2)
	_put16(DP_RIGHT_GRID, right_column)
	var upper_right := _sum16(right_column, row_product, right_axis[1])
	if not _corner_is_blocked(upper_right[0]):
		return _footprint_open(3)

	var bottom := _sum16(_record_byte(record, 4) & 0xFF, rd16(DP_FOOTPRINT_Y))
	var bottom_axis := _grid_axis(bottom[0])
	var bottom_row := _word(bottom_axis[0] - 2)
	var bottom_product := _multiply_row(bottom_row)
	var lower_left := _sum16(rd16(DP_LEFT_GRID), bottom_product, bottom_axis[1])
	if not _corner_is_blocked(lower_left[0]):
		return _footprint_open(4)
	var lower_right := _sum16(rd16(DP_RIGHT_GRID), bottom_product, lower_left[1])
	if not _corner_is_blocked(lower_right[0]):
		return _footprint_open(4)
	return true


func _emit_sound(site: int, target: int, command: int, index: int, record_offset: int) -> void:
	events.append(["sound", "%06X" % target, "%06X" % site, command, index, record_offset])


func _recorded_random(site: int) -> int:
	var value: int = draw.call(site) if draw.is_valid() else -1
	if value < 0:
		errors.append("RNG step at %06X without a draw" % site)
		value = 0
	events.append(["rng_step", "%06X" % site])
	return value & 0xFFFF


## The footprint's sound request: the sender 8C:8662 (called at 8F:B986) with the effect `command`, the open-sound
## index and the record offset it is handed. The entity replays log it as a named event; the object pass
## (objpass.gd) sends it by value.
func footprint_sound(command: int, record_offset: int) -> void:
	_emit_sound(OPEN_SOUND_SITE, SOUND_SENDER, command, OPEN_SOUND_INDEX, record_offset)


## The RNG step 80:859B at `site`, handed `rotate_in` (the bit the step rotates into its state). Returns the drawn
## word (`value`) and the outcome bits of its last addition (`add_one`, `overflow`). The entity replays draw from the
## recorded tape (`draw`: the value only); the object pass and the entity loop run the step on its state cells.
func random_draw(site: int, _rotate_in: bool) -> Dictionary:
	return {"value": _recorded_random(site), "add_one": false, "overflow": false}


## The drawn word of the RNG step for the entity routines (`extra`: the bit rotated in).
func _draw_random(site: int, extra: int) -> int:
	return int(random_draw(site, extra != 0).value)


