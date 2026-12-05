## sprite_requests.gd — the sprite request writers under the scene hubs (mission port-211).
##
## Every object the object pass draws hands the sprite consumer one or two fifteen-byte request records. A record
## lives at the request cursor ($7E:1278) and carries the screen position (+$06 x, +$08 y), the attribute base
## (+$0A), the frame word (+$0C/+$0D) and the sort key (+$04, the depth); the writer links it into the depth-sorted
## request list (+$00 the previous record, +$02 the next one) and moves the cursor fifteen bytes on. The list keeps a
## hint per depth band ($7E:50AD + band * 8), the record linked last in that band, so a walk starts near its place.
##
## The routines here: the placement of an object (screen position, attribute base, depth or "not drawn"), the two
## position-only variants of the placement, the request writer for an object's body and shadow, the writer for an
## object's frame pair, the sorted insert itself, and the overlap test of an object's target against its holder.
##
## Addressing. These routines run with the data bank at $7E and the direct page at zero: record fields and named
## cells are read and written through $7E:xxxx, direct-page scratch through its bank-zero cells ($02 x, $04 y,
## $06 attribute, $08 depth, $12/$14 the insert's key and record, $4C the current object, $59/$5B the camera).
##
## Nothing here is wired into the engine's dispatch: the playthrough never reaches these entries. They run over the
## shared memory host on their own.
extends "res://engine/entity/memory_host.gd"

const WRAM := 0x7E0000
const REQUEST_CURSOR := 0x1278        # the next free request record
const REQUEST_SIZE := 0x0F
const BAND_HINTS := 0x50AD            # per depth band: the record linked last
const CAMERA_X := 0x59                # direct page
const CAMERA_Y := 0x5B
const SCREEN_X := 0x02
const SCREEN_Y := 0x04
const ATTRIBUTE := 0x06
const DEPTH := 0x08
const INSERT_KEY := 0x12
const INSERT_RECORD := 0x14
const CURRENT_OBJECT := 0x4C
const HIDE_ALL := 0x23C1              # nonzero: objects with the hideable flag draw in the front attribute
const DEPTH_LIMIT := 0x23C5           # heights at or above this draw the shadow in the front layer
const VIEW_MODE := 0x241F             # 2 = the view follows the fixed origin below
const VIEW_ORIGIN_X := 0x010E
const VIEW_ORIGIN_Y := 0x0110


func _w(addr: int) -> int:
	return rd16(WRAM | (addr & 0xFFFF))


func _put(addr: int, v: int) -> void:
	store(WRAM | (addr & 0xFFFF), v & 0xFFFF, 2)


func _dp(cell: int) -> int:
	return rd16(cell)


func _set_dp(cell: int, v: int) -> void:
	store(cell, v & 0xFFFF, 2)



# --------------------------------------------------------------------------------------------- the sorted insert

## The sorted insert shared by 80:9609 and its entry at 80:95F8 (key one lower): the record at the request cursor
## goes into the depth-sorted list with the key `record +$04 + bias`. The walk starts at the band's hint (the band is
## key bits 6..9) and becomes the hint for the next insert of the band. A key at or past the hint walks forward
## (the next record's key compared unsigned) until the next record's key is above it; a key below the hint walks
## back (the sign of the difference decides) until the previous record's key is at or below it. The record links
## in between, and the cursor moves on past it.
func _insert_request(bias: int) -> void:
	var record := _w(REQUEST_CURSOR)
	_set_dp(INSERT_RECORD, record)
	var key := (_w(record + 4) + bias) & 0xFFFF
	_set_dp(INSERT_KEY, key)
	var band := (key & 0x03C0) >> 3
	var near := _w(BAND_HINTS + band)
	_put(BAND_HINTS + band, record)
	var before := 0
	var after := 0
	if ((key - _w(near + 4)) & 0x8000) == 0:
		# forward: step on while the key is at or past the next record's key
		before = near
		after = _w(before + 2)
		while key >= _w(after + 4):
			before = after
			after = _w(before + 2)
	else:
		# back: step back while the key is still below the previous record's key
		after = near
		before = _w(after + 0)
		while ((key - _w(before + 4)) & 0x8000) != 0:
			after = before
			before = _w(after + 0)
	_put(before + 2, record)
	_put(after + 0, record)
	_put(REQUEST_CURSOR, record + REQUEST_SIZE)
	_put(record + 0, before)
	_put(record + 2, after)


## 80:9609 - link the request record at the cursor into the depth-sorted request list by its key (+$04) and move
## the cursor past it.
func insert_request() -> void:
	_insert_request(0)


# --------------------------------------------------------------------------------------------- object placement

## 8F:C7E1 - an object's screen position without its offset: x = position x - camera x, y = position y (+$1C)
## lifted by its height (+$1E, in sixteenths, measured from $7FFF) - camera y. Writes the direct-page x and y.
func object_screen_position(object: int) -> void:
	_set_dp(SCREEN_X, _w(object + 0x1A) - _dp(CAMERA_X))
	var lift := ((_w(object + 0x1E) ^ 0x7FFF) >> 4) - 0x0800
	_set_dp(SCREEN_Y, lift + _w(object + 0x1C) - _dp(CAMERA_Y))


## 8F:C7B9 - the same screen position with the object's draw offset (+$42 x, +$44 y) added.
func object_screen_position_offset(object: int) -> void:
	_set_dp(SCREEN_X, _w(object + 0x1A) + _w(object + 0x42) - _dp(CAMERA_X))
	var lift := ((_w(object + 0x1E) ^ 0x7FFF) >> 4) - 0x0800
	_set_dp(SCREEN_Y, lift + _w(object + 0x1C) + _w(object + 0x44) - _dp(CAMERA_Y))


## The attribute base of an object from its flags (+$10), its map word (+$3C) and its layer bits (+$18): the front
## base when every object is hidden behind the front (and the object can be), when the map cell is in a higher
## layer than the object, or when the cell is marked front; the plain base otherwise, and the bridge base for a
## cell of type 4 on the object's own layer. Returns -1 for a map cell of type 8 (the object is not drawn).
func _attribute_base(object: int) -> int:
	if (_w(object + 0x10) & 0x0400) != 0 and _w(HIDE_ALL) != 0:
		return 0xCC30
	var cell := _w(object + 0x3C)
	if ((cell ^ 0x0800) & 0x0F00) == 0:
		return -1
	var cell_layer := cell & 0x0030
	_set_dp(INSERT_KEY, cell_layer)          # the original keeps the cell's layer in the same scratch word
	var own_layer := _w(object + 0x18) & 0x0030
	if own_layer != cell_layer:
		return 0xCC30 if own_layer < cell_layer else 0xCC20
	if (cell & 0x1000) != 0:
		return 0xCC30
	if ((cell ^ 0x0400) & 0x0F00) != 0:
		return 0xCC20
	return 0xFC20


## 8F:C708 - place an object (record in Y) for drawing: the attribute base (with the object's frame word +$0C, or
## the default frame bit when it has none), the screen position (camera-relative, or relative to the fixed view
## origin in view mode 2 for an object on the ground layer) and the depth: $80 above the screen y lifted by the
## layer (layer 0 the most), kept in the direct-page depth and the object's +$84. A depth outside the screen band
## (or a map cell that hides the object) gives depth 0: not drawn. Returns {drawn, hidden}: hidden is the
## original's zero flag (set when the object is not drawn).
func place_object(object: int) -> Dictionary:
	var base := _attribute_base(object)
	if base < 0:
		_set_dp(DEPTH, 0)
		_put(object + 0x84, 0)
		return {"drawn": false, "hidden": true}
	_set_dp(ATTRIBUTE, base)
	var frame := _w(object + 0x0C)
	_set_dp(ATTRIBUTE, _dp(ATTRIBUTE) | (frame if frame != 0 else 0x0200))
	_set_dp(SCREEN_X, _w(object + 0x1A) - _dp(CAMERA_X))
	_set_dp(SCREEN_Y, _w(object + 0x1C) - _dp(CAMERA_Y))
	var layer := _w(object + 0x18) & 0x0030
	if layer == 0 and _w(VIEW_MODE) == 2:
		_set_dp(SCREEN_X, _w(object + 0x1A) - _w(VIEW_ORIGIN_X))
		_set_dp(SCREEN_Y, _w(object + 0x1C) - _w(VIEW_ORIGIN_Y) + 1)
	var depth := (((layer ^ 0x0030) << 1) + 0x40 + _dp(SCREEN_Y)) & 0xFFFF
	if (depth & 0xFE00) != 0:
		depth = 0
	else:
		depth += 0x80
	_set_dp(DEPTH, depth)
	_put(object + 0x84, depth)
	return {"drawn": depth != 0, "hidden": depth == 0}


## 8F:C6EF - place the current object (direct-page $4C) for drawing (8F:C708).
func place_current_object() -> void:
	place_object(_dp(CURRENT_OBJECT))


# --------------------------------------------------------------------------------------------- request writers

## 8F:C65A - the draw requests of the current object (direct-page $4C) after its placement (8F:C708): its body
## frame (+$0A, unless flag $4000 of +$12 hides it) at the placed position with the depth less ten, then its
## shadow frame (+$07, unless flag $8000 hides it) on the ground: at the placed y less the height in sixteenths
## (+$1E; none when the object is below ground), in the front layer from the depth limit up. Each frame word is
## first written at the cursor's +$0D even when the request is then dropped.
func write_object_requests() -> void:
	if not place_object(_dp(CURRENT_OBJECT)).drawn:
		return
	var record := _w(REQUEST_CURSOR)
	var object := _dp(CURRENT_OBJECT)
	var body := _w(object + 0x0A)
	if body != 0:
		_put(record + 0x0D, body)
		if (_w(object + 0x12) & 0x4000) == 0:
			_put(record + 0x0C, _w(object + 0x09))
			_put(record + 0x06, _dp(SCREEN_X))
			_put(record + 0x08, _dp(SCREEN_Y))
			_put(record + 0x0A, _dp(ATTRIBUTE))
			_put(record + 0x04, _dp(DEPTH) - 0x0A)
			insert_request()
			record = _w(REQUEST_CURSOR)
			object = _dp(CURRENT_OBJECT)
	var shadow := _w(object + 0x07)
	if shadow == 0:
		return
	_put(record + 0x0D, shadow)
	if (_w(object + 0x12) & 0x8000) != 0:
		return
	_put(record + 0x0C, _w(object + 0x06))
	var height := _w(object + 0x1E)
	var drop := 0
	if height != 0:
		if (height & 0x8000) != 0:
			return
		if ((height - _w(DEPTH_LIMIT)) & 0x8000) == 0:
			_set_dp(ATTRIBUTE, (_dp(ATTRIBUTE) & 0xCFFF) | 0x0030)
		drop = (0x10000 - (height >> 4)) & 0xFFFF
	_put(record + 0x08, drop + _dp(SCREEN_Y))
	_put(record + 0x06, _dp(SCREEN_X))
	_put(record + 0x0A, _dp(ATTRIBUTE))
	_put(record + 0x04, _dp(DEPTH))
	insert_request()


## The request of one frame of an object's frame pair: the frame word at +$0C (the second byte rewritten from the
## pair's next byte), the placed position, the attribute with the object's bits (+$0C) and the depth.
func _write_pair_request(object: int, frame_cell: int) -> void:
	var record := _w(REQUEST_CURSOR)
	_put(record + 0x0C, _w(object + frame_cell))
	_put(record + 0x0D, _w(object + frame_cell + 1))
	_put(record + 0x06, _dp(SCREEN_X))
	_put(record + 0x08, _dp(SCREEN_Y))
	_put(record + 0x0A, _dp(ATTRIBUTE) | _w(object + 0x0C))
	_put(record + 0x04, _dp(DEPTH))


## 90:81F0 - the requests of an object's frame pair (record in X; position, attribute and depth already placed in
## the direct page): the first frame (+$06) when nonzero, then the second (+$09) when nonzero, inserted one depth
## step in front of the first (80:95F8).
func write_frame_pair(object: int) -> void:
	if _w(object + 0x06) != 0:
		_write_pair_request(object, 0x06)
		insert_request()
	if _w(object + 0x09) == 0:
		return
	_write_pair_request(object, 0x09)
	_insert_request(-1)


# --------------------------------------------------------------------------------------------- the overlap test

## The distance of `value` past `base - margin`, modulo $8000: the original subtracts the base and then the negative
## margin in one chain, so a value below the base (a borrow out of the first subtraction) lands one lower.
static func _offset_past(value: int, base: int, margin: int) -> int:
	var below := 1 if value < base else 0
	return (value - base + margin - below) & 0x7FFF


## 91:97E5 - whether the object (record in Y) overlaps the object its target cell (+$2C) points at: the target's
## x at most sixteen past the object's x (+$48) less eight, and the target's lifted y (as in 8F:C7E1) at most
## thirty-two past the object's y (+$4A) less sixteen, both measured modulo $8000. Returns true on an overlap (the
## original's carry set).
func overlaps_target(object: int) -> bool:
	var target := _w(_w(object + 0x2C))
	if _offset_past(_w(target + 0x1A), _w(object + 0x48), 0x08) >= 0x10:
		return false
	var lift := (((_w(target + 0x1E) ^ 0x7FFF) >> 4) - 0x0800 + _w(target + 0x1C)) & 0xFFFF
	return _offset_past(lift, _w(object + 0x4A), 0x10) < 0x20


# --------------------------------------------------------------------------------------------- the tile watch list

const WATCH_CURSOR := 0x0FCC          # the next point of the watch list (bank $90 offsets; 0 = none)
const WATCH_ORIGIN_X := 0x0FCE
const WATCH_ORIGIN_Y := 0x0FD0
const MAP_WIDTH := 0x08EE             # the map's size in tiles
const MAP_HEIGHT := 0x08F0
const WATCH_LIMIT := 0x0FCA           # tile values below this are watched
const WATCH_LISTS := 0x0FC8           # the offset of the watch entries in the zone block
const WATCH_SLOT_BASE := 0x0FD2       # the first of the four slots
const WATCH_SLOTS := 0x0FD4           # per slot: the matched entry's offset (0 = free)
const WATCH_CELLS := 0x1034           # per slot: the tile column and row
const WATCH_MAP_INDEX := 0x1004       # per slot: the map cell's byte index
const WATCH_TILE_COL := 0x46          # direct page
const WATCH_TILE_ROW := 0x48
const WATCH_INDEX := 0x04
const ZONE_BLOCK := 0x8B              # direct page: the zone block's long pointer
const MAP_CELLS := 0x7F0000
const POINT_BANK := 0x900000
const END_OF_POINTS := 0x8000
const MUL_OPERANDS := 0x004202
const MUL_PRODUCT := 0x004216


## A word of the zone block at offset `y` from its long pointer.
func _zone_word(y: int) -> int:
	var base := rd8(ZONE_BLOCK) | (rd8(ZONE_BLOCK + 1) << 8) | (rd8(ZONE_BLOCK + 2) << 16)
	return rd16((base + y) & 0xFFFFFF)


## 90:A655 - one step of the tile watch: the next point of the watch list (bank $90, at the cursor; the list ends at
## x = $8000, which clears the cursor) becomes a tile column and row (the point plus the watch origin, in sixteenths);
## the cursor moves four bytes on. A tile inside the map whose cell value is below the watch limit is looked up in
## the zone block's watch entries (an entry is a tile value followed by words up to a zero word); the first match
## goes into the first free of the four watch slots with its tile and the cell's index. The cell index is the row
## times the map width (the hardware multiplier) plus the column, in bytes.
func watch_step() -> void:
	var cursor := _w(WATCH_CURSOR)
	if cursor == 0:
		return
	var px := rd16(POINT_BANK | cursor)
	if px == END_OF_POINTS:
		_put(WATCH_CURSOR, 0)
		return
	_set_dp(WATCH_TILE_COL, (((px + _w(WATCH_ORIGIN_X)) & 0xFFFF) >> 4) & 0xFF)
	var py := rd16(POINT_BANK | ((cursor + 2) & 0xFFFF))
	_set_dp(WATCH_TILE_ROW, (((py + _w(WATCH_ORIGIN_Y)) & 0xFFFF) >> 4) & 0xFF)
	_put(WATCH_CURSOR, cursor + 4)
	if _dp(WATCH_TILE_COL) >= _w(MAP_WIDTH) or _dp(WATCH_TILE_ROW) >= _w(MAP_HEIGHT):
		return
	store(MUL_OPERANDS, (_dp(WATCH_TILE_ROW) << 8) | _w(MAP_WIDTH), 2)
	var index := ((_dp(WATCH_TILE_COL) + rd16(MUL_PRODUCT)) << 1) & 0xFFFF
	var tile := rd16(MAP_CELLS | index)
	if tile >= _w(WATCH_LIMIT):
		return
	_set_dp(WATCH_INDEX, index)
	# the entries: a tile value at y, then words up to a zero word; the next entry's value three bytes on
	var y := (_w(WATCH_LISTS) + 2) & 0xFFFF
	while _zone_word(y) != tile:
		y = (y + 2) & 0xFFFF
		while _zone_word(y) != 0:
			y = (y + 2) & 0xFFFF
		y = (y + 3) & 0xFFFF
	var slot := _w(WATCH_SLOT_BASE)
	for _k in 4:
		if _w(WATCH_SLOTS + slot) == 0:
			_put(WATCH_SLOTS + slot, y)
			_put(WATCH_CELLS + slot, rd16(WATCH_TILE_COL) | rd16(WATCH_TILE_COL + 1))
			_put(WATCH_MAP_INDEX + slot, _dp(WATCH_INDEX))
			return
		slot = (slot + 2) & 0xFFFF
