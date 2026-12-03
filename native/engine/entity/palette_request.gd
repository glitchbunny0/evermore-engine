## palette_request.gd — sprite-palette cache, CGRAM shadow and upload queue.
## Palette records remain in bank $90 and all mutable game state keeps its original WRAM addresses.
extends "res://engine/entity/b885.gd"

const DP_UPLOAD_SOURCE := 0x7E0026
const DP_CGRAM_ADDRESS := 0x7E002E
const DP_PALETTE_IN_USE := 0x7E0012
const DP_UPLOAD_SIZE := 0x7E0012
const FORCED_BLANK := 0x7E0106
const DMA_DISABLE := 0x7E0F3E
const UPLOAD_QUEUE_INDEX := 0x7E1290
const UPLOAD_QUEUE := 0x7E1294
const PALETTE_RECORDS := 0x7E127A
const PALETTE_SHADOW := 0x7E6289
const PALETTE_USE_SEED := 0x7E1434
const ACTIVE_LIST_HEAD := 0x7E3DDF
const INACTIVE_LIST_HEAD := 0x7E3DE1
const SLOT_NEXT := 0x005E
const SLOT_PALETTE_LINE := 0x0075
const SLOT_PALETTE_PAIR := 0x0074
const SLOT_PALETTE_FIELDS := [0x000C, 0x0074, 0x0075]
const PALETTE_LINE_MASK_TABLE := 0x80A8A0
const PALETTE_LINE_OFFSETS := [0x0008, 0x000A, 0x0000, 0x0002, 0x0004]
const PALETTE_LOAD_OFFSETS := [0x0008, 0x000A, 0x0000, 0x0002]
const PALETTE_FREE_MASKS := [[0x0010, 0x0008], [0x0020, 0x000A], [0x0001, 0x0000], [0x0002, 0x0002]]
const PALETTE_COLOUR_COUNT := 15
const PALETTE_RECORD_BANK := 0x90
const CGRAM_ADDRESS_PORT := 0x2121
const DMA_CHANNEL_1 := 0x4310
const DMA_START := 0x420B
const DMA_WORD_TO_CGRAM := 0x2200
const UPLOAD_ROW_SIZE := 7
const UPLOAD_QUEUE_WRAP := 0x00E0


static func _palette_word(value: int) -> int:
	return value & 0xFFFF


static func _palette_below(first: int, second: int) -> bool:
	## "first is below second" is the top bit of their 16-bit difference; overflow is ignored.
	return ((first - second) & 0x8000) != 0


func _palette_put16(address: int, value: int) -> void:
	store(address, value & 0xFFFF, 2)


func _palette_slot16(slot: int, field: int) -> int:
	return rd16(ENTITY_MEMORY + slot + field)


func _io_store(address: int, value: int, width: int) -> void:
	store(address, value, width)


## Release cached records whose palette line is not used by either entity list.
func free_unused_palette_lines() -> void:
	_palette_put16(DP_PALETTE_IN_USE, rd16(PALETTE_USE_SEED))
	for head in [ACTIVE_LIST_HEAD, INACTIVE_LIST_HEAD]:
		var slot := rd16(head)
		while slot != 0:
			var line := _palette_slot16(slot, SLOT_PALETTE_LINE) & 0xFF
			var mask := rd16(PALETTE_LINE_MASK_TABLE + line)
			_palette_put16(DP_PALETTE_IN_USE, rd16(DP_PALETTE_IN_USE) | mask)
			slot = _palette_slot16(slot, SLOT_NEXT)
	var used := rd16(DP_PALETTE_IN_USE)
	for item in PALETTE_FREE_MASKS:
		if used & int(item[0]) == 0:
			_palette_put16(PALETTE_RECORDS + int(item[1]), 0)


## Find a record already in the cache, or load it into the first unused line and return that line's byte offset.
func find_palette_line(record: int) -> int:
	return int(palette_line_of(record)["line"])


## 90:CDA3: the palette record's line and the condition bit the scan leaves. The cache scan's equal
## compare returns directly (the bit set); a record absent from the cache is freed-for and loaded into
## the first unused line (the load's upload carries the bit). Returns {line, bit}.
func palette_line_of(record: int) -> Dictionary:
	for line in PALETTE_LINE_OFFSETS:
		if rd16(PALETTE_RECORDS + line) == record:
			return {"line": line, "bit": true}
	free_unused_palette_lines()
	for line in PALETTE_LOAD_OFFSETS:
		if rd16(PALETTE_RECORDS + line) == 0:
			_palette_put16(PALETTE_RECORDS + line, record)
			return {"line": line, "bit": copy_palette_record(record, line)}
	stop("90:CDFA (no free palette line) not transcribed")
	return {"line": 0, "bit": false}


## Copy fifteen colours from a bank-$90 record into its CGRAM shadow line, then queue or perform the upload.
## Returns the upload's exit condition bit (90:CF5D's tail chain into 80:85FA).
func copy_palette_record(record: int, line: int) -> bool:
	for colour in range(PALETTE_COLOUR_COUNT):
		_palette_put16(PALETTE_SHADOW + 16 * line + 2 * colour,
				rd16((PALETTE_RECORD_BANK << 16) + record + 2 + 2 * colour))
	return upload_palette_record(record, line)


func upload_palette_record(record: int, line: int) -> bool:
	_palette_put16(DP_UPLOAD_SOURCE, record)
	_palette_put16(DP_CGRAM_ADDRESS, 1)
	_palette_put16(DP_UPLOAD_SOURCE, _palette_word(record + 2))
	_palette_put16(DP_UPLOAD_SOURCE + 2, PALETTE_RECORD_BANK)
	var destination := _palette_word(0x80 + 8 * line + 1)
	_palette_put16(DP_CGRAM_ADDRESS, destination)
	return upload_cgram((PALETTE_RECORD_BANK << 16) | _palette_word(record + 2), destination, 2 * PALETTE_COLOUR_COUNT)


## Upload through DMA while the screen is forced blank; otherwise append a seven-byte queue row.
## Returns 80:85FA's exit condition bit: the queue arm's last compare — the row index wrapping past the
## ring's end; the forced-blank arm's tail compares nothing, and its caller's last shift left it clear.
func upload_cgram(source: int, destination: int, byte_count: int, bus_bank: int = PALETTE_RECORD_BANK) -> bool:
	if rd8(FORCED_BLANK) & 0x80:
		if has_meta("name_upload"):        # port-099: the name screen's upload log (runner out.name.uploads)
			get_meta("name_upload").call("cgram_now", source, destination, byte_count)
		wr8(DMA_DISABLE, (rd8(DMA_DISABLE) + 1) & 0xFF)
		if bus_bank & 0x40 == 0:
			Rows.cgram_now(self, source, destination, byte_count)
		var bus := bus_bank << 16
		_io_store(bus | CGRAM_ADDRESS_PORT, destination & 0xFF, 1)
		_io_store(bus | (DMA_CHANNEL_1 + 5), byte_count, 2)
		_io_store(bus | (DMA_CHANNEL_1 + 2), source & 0xFFFF, 2)
		_io_store(bus | (DMA_CHANNEL_1 + 4), (source >> 16) & 0xFF, 1)
		_io_store(bus | DMA_CHANNEL_1, DMA_WORD_TO_CGRAM, 2)
		_io_store(bus | DMA_START, 0x02, 1)
		wr8(DMA_DISABLE, (rd8(DMA_DISABLE) - 1) & 0xFF)
		return false
	_palette_put16(DP_UPLOAD_SIZE, byte_count)
	var row := rd16(UPLOAD_QUEUE_INDEX)
	wr8(UPLOAD_QUEUE + 2 + row, (source >> 16) & 0xFF)
	_palette_put16(UPLOAD_QUEUE + 3 + row, destination)
	_palette_put16(UPLOAD_QUEUE + row, source & 0xFFFF)
	_palette_put16(UPLOAD_QUEUE + 5 + row, byte_count)
	var next_row := _palette_word(row + UPLOAD_ROW_SIZE)
	var wrapped := not _palette_below(next_row, UPLOAD_QUEUE_WRAP)
	_palette_put16(UPLOAD_QUEUE_INDEX, 0 if wrapped else next_row)
	return wrapped


## Assign a palette line to one entity and remember it in all three line fields. Returns the request's
## exit condition bit (90:CD7F's tail chain: the caller of the creation carries it on — the spawn hands
## it to the RNG draw that follows, so its truth is content).
func request_palette(record: int, slot: int) -> bool:
	_palette_put16(ENTITY_MEMORY + slot + SLOT_PALETTE_PAIR, 0x0404)
	var found := palette_line_of(record)
	for field in SLOT_PALETTE_FIELDS:
		wr8(ENTITY_MEMORY + slot + field, int(found["line"]) & 0xFF)
	return bool(found["bit"])


## 80:85FA as the palette tasks call it: `byte_count` bytes from the long pointer in dp $26..$28 to the CGRAM address
## in dp $2E, on the I/O ports of `bus_bank` (the caller's data bank).
func upload_cgram_from_dp(byte_count: int, bus_bank: int) -> void:
	var source := (rd8(DP_UPLOAD_SOURCE + 2) << 16) | rd16(DP_UPLOAD_SOURCE)
	upload_cgram(source, rd16(DP_CGRAM_ADDRESS), byte_count, bus_bank)


