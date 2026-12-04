## routines.gd — the engine hosts of the event VM's demo opcodes as readable logic (mission port-060).
##
## Each function is one engine routine the VM's handlers call (or one of its callees), written from the routine's
## control flow: game state keeps the original WRAM layout (read and written by address through the host `h`), the
## decisions are the game's, and nothing here works a register or a flag. Calls into routines that live outside
## this directory (the map tile lookup, the path tracks, the special-object update, the palette request) go through
## the host's outbound seams (`h.vmh_*`, hosts.gd), which pass the values in the registers those routines expect.
##
## The line-by-line block-form original is kept as the test oracle under native/checks/reference/vmhost/.
## Reads are lazy: a cell is read only where the original reads it on that path (the replays serve exactly the
## recorded read set).
extends RefCounted

const Cells = preload("res://engine/vmhost/cells.gd")

var h = null                        # the host: memory (rd8/wr8/store), the outbound seams, stop()


func _init(host) -> void:
	h = host


# ---------------------------------------------------------------------------------------------------- memory

func _r8(at: int) -> int:
	return h.rd8(at)


func _r16(at: int) -> int:
	return h.rd8(at) | (h.rd8(at + 1) << 8)


func _w8(at: int, v: int) -> void:
	h.wr8(at, v & 0xFF)


func _w16(at: int, v: int) -> void:
	h.wr8(at, v & 0xFF)
	h.wr8(at + 1, (v >> 8) & 0xFF)


## The 24-bit pointer stored at a direct-page cell (low word, then bank).
func _far_ptr(cell: int) -> int:
	return _r16(cell) | (_r8(cell + 2) << 16)


## A word through a direct-page far pointer plus an offset (the offset carries into the bank, as long indexing does).
func _far16(cell: int, offset: int) -> int:
	var at := (_far_ptr(cell) + offset) & 0xFFFFFF
	return h.rd8(at) | (h.rd8((at + 1) & 0xFFFFFF) << 8)


func _far8(cell: int, offset: int) -> int:
	return h.rd8((_far_ptr(cell) + offset) & 0xFFFFFF)


## An object's field: the object is its slot address in bank $7E.
func _obj(slot: int, field: int) -> int:
	return Cells.WRAM + slot + field


## A path track's field: the track is its offset into the track table.
func _trk(track: int, field: int) -> int:
	return Cells.WRAM + field + track


## "a is below b": the top bit of the 16-bit difference a - b (a compare read by its sign, overflow ignored).
static func _below(a: int, b: int) -> bool:
	return ((a - b) & 0x8000) != 0


## The same for bytes: the top bit of the 8-bit difference.
static func _below8(a: int, b: int) -> bool:
	return ((a - b) & 0x80) != 0


## A word whose top bit is set: "no track", "no override", the end of a list.
static func _negative(v: int) -> bool:
	return (v & 0x8000) != 0


# ------------------------------------------------------------------------------------- 8F:A8E4 definition select

## 8F:A8EC: the walk class of a map tile: its class bits, plus the upper-layer bit when the tile is a bridge tile.
func set_walk_class(tile: int) -> void:
	var walk := tile & Cells.TILE_CLASS_BITS
	if (tile & Cells.TILE_UPPER_LAYER) != 0:
		walk |= Cells.WALK_UPPER
	_w16(Cells.WALK_CLASS, walk)


## 8F:A8E4: the walk class of the tile under the target position (before an object is created there).
func select_walk_class_at_target() -> void:
	set_walk_class(h.vmh_tile_at(_r16(Cells.TARGET_X), _r16(Cells.TARGET_Y)))


# ------------------------------------------------------------------------------------------- path tracks

## 8F:9866: the object's move track: its own, else a free one, else one stolen from an object that holds it as its
## path track. A new track is owned by the object and restarted at its cell. Returns the track (also left in dp
## $4E), or -1 when every track is busy.
func acquire_move_track() -> int:
	var slot := _r16(Cells.OBJECT)
	var track := _r16(_obj(slot, Cells.OBJ_MOVE_TRACK))
	if not _negative(track):
		_w16(Cells.TRACK, track)
		return track
	track = _r16(Cells.TRACK_FREE_HEAD)
	if not _negative(track):
		_w16(Cells.TRACK_FREE_HEAD, _r16(_trk(track, Cells.TRK_NEXT_FREE)))
	else:
		track = _steal_path_track()
		if track < 0:
			return -1
		slot = _r16(Cells.OBJECT)
	_w16(_trk(track, Cells.TRK_OWNER), slot)
	_w16(_obj(slot, Cells.OBJ_MOVE_TRACK), track)
	_w16(Cells.TRACK, track)
	_w16(_trk(track, Cells.TRK_STATE), 0)
	h.vmh_restart_track()
	return track


## 8F:988F: no track is free: take the first track that its owner holds as its path track (the owner loses it).
func _steal_path_track() -> int:
	var track := 0
	while track != Cells.TRACK_TABLE_END:
		var owner := _r16(_trk(track, Cells.TRK_OWNER))
		if _r16(_obj(owner, Cells.OBJ_PATH_TRACK)) == track:
			_w16(_obj(owner, Cells.OBJ_PATH_TRACK), Cells.NO_TRACK)
			return track
		track += Cells.TRACK_SIZE
	return -1


## 8F:A893: the object lets go of its move track: a script waiting on the track is woken with the track's wake
## mask, the track goes back to the free list, and the object's "moving" flag ($14 bit $0800) clears.
## Returns the object.
func release_move_track() -> int:
	var slot := _r16(Cells.OBJECT)
	var track := _r16(_obj(slot, Cells.OBJ_MOVE_TRACK))
	if not _negative(track):
		var wake := _r16(_trk(track, Cells.TRK_WAKE_MASK))
		if wake != 0:
			h.vmh_wake_script(_r16(_trk(track, Cells.TRK_SCRIPT)), wake)
			slot = _r16(Cells.OBJECT)
			track = _r16(_obj(slot, Cells.OBJ_MOVE_TRACK))
		_w16(_obj(slot, Cells.OBJ_MOVE_TRACK), h.vmh_free_track(track))
	var state_bits := _r16(_obj(slot, Cells.OBJ_FLAGS_14))
	_w16(_obj(slot, Cells.OBJ_FLAGS_14), state_bits & ~Cells.F14_MOVING)
	return slot


## The move's common part (8F:AA4D / 8F:AA94): the track remembers the running script and its wake mask, the path
## starts (8F:A75B), and the object is marked as moving under script control.
func _start_move(track: int, wake: int) -> void:
	_w16(_trk(track, Cells.TRK_WAKE_MASK), wake)
	var script := _r16(Cells.SCRIPT)
	_w16(_trk(track, Cells.TRK_SCRIPT), script)
	h.vmh_start_path(script, track, _r16(Cells.OBJECT))


func _mark_scripted_move(slot: int) -> void:
	_w16(_obj(slot, Cells.OBJ_FLAGS_10), _r16(_obj(slot, Cells.OBJ_FLAGS_10)) | Cells.F10_SCRIPT_MOVE)
	_w16(_obj(slot, Cells.OBJ_MOVE_TIMER), 0)


## 8F:AA33: move the object to the target position. When it already stands on the track's goal cell with the
## goal's walk class, the move is over at once (the track is released).
func move_to_target(wake: int) -> void:
	set_walk_class(h.vmh_tile_at(_r16(Cells.TARGET_X), _r16(Cells.TARGET_Y)))
	var track := acquire_move_track()
	if track < 0:
		return
	_start_move(track, wake)
	track = _r16(Cells.TRACK)
	var slot := _r16(Cells.OBJECT)
	_mark_scripted_move(slot)
	if _r16(_obj(slot, Cells.OBJ_CELL)) != _r16(_trk(track, Cells.TRK_GOAL_CELL)):
		return
	if _r8(_obj(slot, Cells.OBJ_WALK_CLASS)) == _r8(_trk(track, Cells.TRK_GOAL_CLASS)):
		release_move_track()


## 8F:AA84: move the object by the offsets the path start reads (walk class 0); the track is flagged relative.
func move_by_offset(wake: int) -> void:
	_w16(Cells.WALK_CLASS, 0)
	var track := acquire_move_track()
	if track < 0:
		return
	_start_move(track, wake)
	track = _r16(Cells.TRACK)
	var slot := _r16(Cells.OBJECT)
	_w16(_trk(track, Cells.TRK_STATE), _r16(_trk(track, Cells.TRK_STATE)) | Cells.TRK_RELATIVE_MOVE)
	_mark_scripted_move(slot)


## 8F:CD0D (port-108): the object (dp $4C) goes under script control: its path track (+$6A) goes back to the free
## list (8F:98AF) and its flags +$10 take the scripted-move bit (the player's control lets go of the boy).
func halt_object() -> void:
	var slot := _r16(Cells.OBJECT)
	var track := _r16(_obj(slot, Cells.OBJ_PATH_TRACK))
	if not _negative(track):
		_w16(_trk(track, Cells.TRK_OWNER), 0)
		_w16(_trk(track, Cells.TRK_NEXT_FREE), _r16(Cells.TRACK_FREE_HEAD))
		_w16(Cells.TRACK_FREE_HEAD, track)
		_w16(_obj(slot, Cells.OBJ_PATH_TRACK), Cells.NO_TRACK)
	_w16(_obj(slot, Cells.OBJ_FLAGS_10), _r16(_obj(slot, Cells.OBJ_FLAGS_10)) | Cells.F10_SCRIPT_MOVE)


## 8F:CCE2: stop the object's scripted move: release its move track, clear the move flags; a party member also
## restarts its follow track at its cell.
func stop_scripted_move() -> void:
	var slot := release_move_track()
	_w16(_obj(slot, Cells.OBJ_FLAGS_10), _r16(_obj(slot, Cells.OBJ_FLAGS_10)) & Cells.F10_KEEP_ON_STOP)
	_w16(_obj(slot, Cells.OBJ_FLAGS_12), _r16(_obj(slot, Cells.OBJ_FLAGS_12)) & Cells.F12_KEEP_ON_STOP)
	_w16(_obj(slot, Cells.OBJ_MOVE_TIMER), 0)
	if slot < Cells.PARTY_FIRST:
		return
	var follow := _r16(_obj(slot, Cells.OBJ_FOLLOW_TRACK))
	if not _negative(follow):
		_w16(Cells.TRACK, follow)
		h.vmh_restart_track()


# ---------------------------------------------------------------------------------------------- positions

## 8F:C266: place the object at the target position, keeping its walk class unless the tile there sets one.
func place_at_target() -> void:
	var slot := _r16(Cells.OBJECT)
	_w16(Cells.WALK_CLASS, _r16(_obj(slot, Cells.OBJ_WALK_CLASS)))
	h.vmh_tile_class(h.vmh_tile_at(_r16(Cells.TARGET_X), _r16(Cells.TARGET_Y)))
	commit_position()


## 8F:C279: the object takes the target position and the walk class in dp $44. Inside the map it also takes the
## grid index of its cell and the tile there; then every track the object holds is moved along.
func commit_position() -> void:
	var slot := _r16(Cells.OBJECT)
	_w16(_obj(slot, Cells.OBJ_WALK_CLASS), _r16(Cells.WALK_CLASS))
	var px := _r16(Cells.TARGET_X)
	_w16(_obj(slot, Cells.OBJ_X), px)
	var column := (px >> 4) & 0xFF
	_w16(Cells.SCRATCH, column)
	var in_map := column < _r16(Cells.MAP_WIDTH)
	var py := _r16(Cells.TARGET_Y)
	_w16(_obj(slot, Cells.OBJ_Y), py)
	var row := (py << 4) & 0xFF00
	if in_map:
		in_map = row < _r16(Cells.MAP_HEIGHT)
	var cell := row | _r16(Cells.SCRATCH)
	_w16(_obj(slot, Cells.OBJ_CELL), cell)
	if in_map:
		h.host_port_store(Cells.MULTIPLY_LONG, (cell & 0xFF00) | _r16(Cells.MAP_WIDTH), 2)      # row x map width
		var grid := ((_r16(Cells.SCRATCH) + _r16(Cells.MULTIPLY_RESULT)) << 1) & 0xFFFF
		_w16(_obj(slot, Cells.OBJ_GRID_INDEX), grid)
		var tile_ptr := _r16(Cells.WRAM_HIGH + grid)
		_w16(_obj(slot, Cells.OBJ_TILE), _r16(Cells.WRAM_HIGH + Cells.GRID_TILE + tile_ptr))
	for field in [Cells.OBJ_PATH_TRACK, Cells.OBJ_MOVE_TRACK]:
		var track := _r16(_obj(slot, field))
		if not _negative(track):
			_w16(Cells.TRACK, track)
			h.vmh_follow_track()
			slot = _r16(Cells.OBJECT)
	if slot < Cells.PARTY_FIRST:
		return
	var follow := _r16(_obj(slot, Cells.OBJ_FOLLOW_TRACK))
	if not _negative(follow):
		_w16(Cells.TRACK, follow)
		h.vmh_follow_track()


# ------------------------------------------------------------------------------------------ object counter

## 8F:C03A: add to the object's counter, capped at its definition's limit (the cap is a signed-difference compare);
## a party member's display follows the new value (8F:911A).
func add_to_counter(slot: int, amount: int) -> void:
	var definition := _r16(_obj(slot, Cells.OBJ_DEFINITION))
	var total := (amount + _r16(_obj(slot, Cells.OBJ_COUNTER))) & 0xFFFF
	if not _below(total, _r16(Cells.DEF_COUNTER_LIMIT + definition)):
		total = _r16(Cells.DEF_COUNTER_LIMIT + definition)
	_w16(_obj(slot, Cells.OBJ_COUNTER), total)
	if slot >= Cells.PARTY_FIRST:
		h.vmh_counter_changed(slot, total)
	_w16(_obj(slot, Cells.OBJ_COUNTER_TIMER), 0)
	_w16(_obj(slot, Cells.OBJ_FLAGS_12), _r16(_obj(slot, Cells.OBJ_FLAGS_12)) & Cells.F12_KEEP_ON_COUNT)


# --------------------------------------------------------------------------------- 8F:DE42 alternate creation

## 8F:DE42: an object with flags bit 15 is not created in the object pool: its record goes to the alternate ring
## ($10 bytes each, up to $6183): definition, position, flags (bit 15 cleared), the camera, and the palette (the
## definition's, unless the override at $23DD is set). A full ring logs the overflow message 8F:DE9A instead.
func create_in_alternate_ring() -> void:
	var at := _r16(Cells.ALT_RING_CURSOR)
	if at >= Cells.ALT_RING_END:
		_w16(Cells.TEXT_PTR, Cells.ALT_RING_FULL_TEXT & 0xFFFF)
		_w16(Cells.TEXT_BANK, Cells.ALT_RING_FULL_TEXT >> 16)
		log_text_pointer()
		return
	_w16(Cells.CREATE_FLAGS, _r16(Cells.CREATE_FLAGS) & ~Cells.CREATE_ALTERNATE)
	var record := Cells.WRAM + at
	var definition := _r16(Cells.CREATE_DEFINITION)
	_w16(record + Cells.ALT_DEFINITION, definition)
	var palette := _r16(Cells.DEF_PALETTE + definition)
	var override := _r16(Cells.PALETTE_OVERRIDE)
	if not _negative(override):
		palette = override
	_w16(record + Cells.ALT_PALETTE, palette)
	_w16(record + Cells.ALT_X, _r16(Cells.TARGET_X))
	_w16(record + Cells.ALT_Y, _r16(Cells.TARGET_Y))
	_w16(record + Cells.ALT_FLAGS, _r16(Cells.CREATE_FLAGS))
	_w16(record + Cells.ALT_ZERO, 0)
	_w16(record + Cells.ALT_CAMERA_X, _r16(Cells.CAMERA_X))
	_w16(record + Cells.ALT_CAMERA_Y, _r16(Cells.CAMERA_Y))
	_w16(Cells.ALT_RING_CURSOR, at + Cells.ALT_RECORD_SIZE)


## 8C:C8E4: append the text pointer ($22..$24) to the text log, a ring of 3-byte entries that wraps after $18.
func log_text_pointer() -> void:
	var entry := _r16(Cells.TEXT_LOG_INDEX)
	_w16(Cells.TEXT_LOG_INDEX, 0 if entry == Cells.TEXT_LOG_LAST else (entry + 3) & 0xFFFF)
	_w16(Cells.TEXT_LOG + entry, _r16(Cells.TEXT_PTR))
	_w16(Cells.TEXT_LOG + 1 + entry, _r16(Cells.TEXT_PTR + 1))


# ------------------------------------------------------------------------------------------------ fonts

## 8C:A144: select the font record at C4:offset: glyph width and height (bytes 0 and 1), the glyph data after them,
## the bytes per glyph (width x height), and the glyph width table after the data ($A0 glyphs on).
func select_font(offset: int) -> void:
	_w16(Cells.FONT_PTR, offset)
	_w8(Cells.FONT_BANK, Cells.FONT_RECORDS >> 16)
	var width := _r8(Cells.FONT_RECORDS + offset)
	_w8(Cells.GLYPH_WIDTH, width)
	var height := _r8(Cells.FONT_RECORDS + ((offset + 1) & 0xFFFF))
	_w8(Cells.GLYPH_HEIGHT, height)
	h.host_port_store(Cells.MULTIPLY_DB80, (width << 8) | height, 2)
	_w16(Cells.GLYPH_DATA, (offset + 2) & 0xFFFF)
	var glyph_bytes := _r16(Cells.MULTIPLY_RESULT)
	_w16(Cells.GLYPH_BYTES, glyph_bytes)
	h.host_port_store(Cells.MULTIPLY_DB80, glyph_bytes | Cells.GLYPH_COUNT_HI, 2)
	_w16(Cells.GLYPH_WIDTHS, (_r16(Cells.GLYPH_DATA) + _r16(Cells.MULTIPLY_RESULT)) & 0xFFFF)


# ------------------------------------------------------------------------------------------ text records

## 8C:D0B8: select text record `record` (92:8000 + record: a 15-bit address, the bank above $C0, and a bit that
## marks packed text). Packed text is unpacked into 7F:D81E and shown from there.
func select_text(record: int) -> void:
	_w16(Cells.RECORD_PTR, record)
	_w16(Cells.RECORD_BANK, Cells.TEXT_RECORDS >> 16)
	var at := ((Cells.TEXT_RECORDS | record) + Cells.TEXT_RECORD_BASE) & 0xFFFFFF
	_w16(Cells.TEXT_PTR, _r16(at) & 0x7FFF)
	var high := _r16((at + 1) & 0xFFFFFF)
	_w16(Cells.TEXT_BANK, (((high << 1) >> 8) & 0xFF) + Cells.TEXT_BANK_BASE)
	if (high & 0x8000) == 0:
		return
	unpack_text(Cells.UNPACKED_TEXT)
	_w16(Cells.TEXT_PTR, Cells.UNPACKED_TEXT & 0xFFFF)
	_w16(Cells.TEXT_BANK, Cells.UNPACKED_TEXT >> 16)


## 8C:D0F6 (port-108): as 8C:D0B8, but packed text is unpacked into the next of eight $50-byte buffers from 7F:DC1E
## (7E:3BBF steps by $50 and wraps at $280).
func select_text_rotating(record: int) -> void:
	_w16(Cells.RECORD_PTR, record)
	_w16(Cells.RECORD_BANK, Cells.TEXT_RECORDS >> 16)
	var at := ((Cells.TEXT_RECORDS | record) + Cells.TEXT_RECORD_BASE) & 0xFFFFFF
	_w16(Cells.TEXT_PTR, _r16(at) & 0x7FFF)
	var high := _r16((at + 1) & 0xFFFFFF)
	_w16(Cells.TEXT_BANK, (((high << 1) >> 8) & 0xFF) + Cells.TEXT_BANK_BASE)
	if (high & 0x8000) == 0:
		return
	var step := (_r16(Cells.MESSAGE_BUFFER_STEP) + Cells.MESSAGE_BUFFER_SIZE) & 0xFFFF
	if step == Cells.MESSAGE_BUFFER_WRAP:
		step = 0
	_w16(Cells.MESSAGE_BUFFER_STEP, step)
	var dest := (Cells.MESSAGE_BUFFERS + step) & 0xFFFF
	unpack_text(Cells.WRAM_HIGH | dest)
	_w16(Cells.TEXT_PTR, dest)
	_w16(Cells.TEXT_BANK, Cells.WRAM_HIGH >> 16)


## 8C:D147: unpack the text at the text pointer into bank $7F from `dest` on. The text is a stream of nibbles (low
## nibble first). Each output byte predicts the next: nibble 1..$D picks that successor from the previous byte's row
## of 14 in the table 92:A41E, $E and $F repeat the row's first successor once or twice, and 0 escapes a literal
## byte (the next whole byte, or, when the escape sits in a low nibble, the two nibbles around the byte boundary).
## The terminating zero is written too. dp $02..$07 serve as scratch and are put back.
func unpack_text(dest: int) -> void:
	var saved_06 := _r16(Cells.ARG_06)
	var saved_02 := _r16(Cells.ARG_02)
	var saved_04 := _r16(Cells.UNPACK_SCRATCH)
	var bank := _r8(Cells.TEXT_BANK) << 16
	var pos := _r16(Cells.TEXT_PTR)
	var out := dest & 0xFFFF
	var previous := 0
	var byte := 0
	var high_nibble_next := false
	var first := true
	while true:
		var nibble: int
		if high_nibble_next:
			high_nibble_next = false
			nibble = byte >> 4
		else:
			if not first:
				pos = (pos + 1) & 0xFFFF
			first = false
			high_nibble_next = true
			byte = h.rd8(bank | pos)
			nibble = byte & 0x0F
		var value: int
		if nibble == 0 and not high_nibble_next:
			pos = (pos + 1) & 0xFFFF
			value = h.rd8(bank | pos)
		elif nibble == 0:
			var pair: int = h.rd8(bank | pos) | (h.rd8(((bank | pos) + 1) & 0xFFFFFF) << 8)
			value = (pair >> 4) & 0xFF
			_w8(Cells.WRAM_HIGH + out, value)
			out = (out + 1) & 0xFFFF
			previous = value
			pos = (pos + 1) & 0xFFFF
			byte = h.rd8(bank | pos)
			high_nibble_next = true
			continue
		elif nibble < 0x0E:
			value = _r8(Cells.TEXT_SUCCESSORS + 14 * previous + nibble)
		else:
			var repeats := nibble - 0x0E
			value = _r8(Cells.TEXT_SUCCESSORS + 14 * previous)
			while value != 0 and repeats > 0:
				_w8(Cells.WRAM_HIGH + out, value)
				out = (out + 1) & 0xFFFF
				previous = value
				repeats -= 1
				value = _r8(Cells.TEXT_SUCCESSORS + 14 * previous)
		_w8(Cells.WRAM_HIGH + out, value)
		out = (out + 1) & 0xFFFF
		if value == 0:
			break
		previous = value
	# The original walks the text pointer itself: it is left at the last byte read.
	_w16(Cells.TEXT_PTR, pos)
	_w16(Cells.UNPACK_SCRATCH, saved_04)
	_w16(Cells.ARG_02, saved_02)
	_w16(Cells.ARG_06, saved_06)


## 8C:C906: open the text record: bit 15 of $0B2B marks it open. A record still waiting on its run (low bits set)
## first finishes it through the run-wait DMA service (presentation, not transcribed).
func open_text_record() -> void:
	if (_r16(Cells.TEXT_RECORD_STATE) & Cells.TEXT_RECORD_PENDING) != 0:
		h.stop("8C:C914 JSL 8C:B1AC: the run-wait DMA service inside a VM host (presentation, not transcribed)")
		return
	_w16(Cells.TEXT_RECORD_STATE, _r16(Cells.TEXT_RECORD_STATE) | Cells.TEXT_RECORD_OPEN)


## 8C:C920: close the text record. A record with a pending run re-shows the logged text through the DMA record at
## $034D (its fields set here, then the DMA services: presentation, not transcribed).
func close_text_record() -> void:
	var pending := _r16(Cells.TEXT_RECORD_STATE) & Cells.TEXT_RECORD_PENDING
	_w16(Cells.TEXT_RECORD_STATE, pending)
	if pending == 0:
		return
	var entry := _r16(Cells.TEXT_LOG_SHOWN)
	_w16(Cells.TEXT_PTR, _r16(Cells.TEXT_LOG + entry))
	_w16(Cells.TEXT_PTR + 1, _r16(Cells.TEXT_LOG + 1 + entry))
	for field in Cells.DMA_RECORD_INIT:
		_w16(Cells.DMA_RECORD + int(field[0]), int(field[1]))
	h.stop("8C:C995 JSL 8C:B051: the record DMA services inside a VM host (presentation, not transcribed)")


# --------------------------------------------------------------------------------------- zone animations

## 90:A2A7: retarget the zone animations of the animation group whose code is in dp $06: the first listed group
## with that code, then every following record with the same code. Each record (code, period, 2 more bytes) drives
## one animation slot: a start frame in dp $0A ($FF: keep the slot's timing) restarts its timer; dp $0C is the
## end frame (with dp $0D set: taken as it is; else counted from the timer and wrapped into the period).
func retarget_zone_animations() -> void:
	var group := 0
	var pos := 0
	while true:
		pos = _r16(Cells.ANIM_GROUPS + group)
		if _negative(pos):
			return
		if _far8(Cells.ANIM_RECORDS_PTR, pos) == _r8(Cells.ARG_06):
			break
		group += 2
	_w16(Cells.ARG_02, pos)
	var slot := pos >> 2
	while _far8(Cells.ANIM_RECORDS_PTR, pos) == _r8(Cells.ARG_06):
		var period := _far8(Cells.ANIM_RECORDS_PTR, pos + 1)
		_w8(Cells.SCRATCH, period)
		var start := _r8(Cells.ANIM_START)
		var restarted := start != 0xFF
		if restarted:
			_w8(Cells.ANIM_TIMER + slot, (start - 2) & 0xFF if start != 0 else 0xFF)
			_w8(Cells.ANIM_COUNTER + slot, 0)
			_w8(Cells.ANIM_FRAME + slot, 0xFF)
		if _r8(Cells.ANIM_ABSOLUTE) != 0:
			_w8(Cells.ANIM_FRAME + slot, (_r8(Cells.ANIM_END) + (1 if restarted else 0)) & 0xFF)
		else:
			_w8(Cells.ANIM_FRAME + slot, _end_frame(slot, _r8(Cells.ANIM_END), period))
		pos += 4
		slot += 1


## The frame an animation slot ends on: end frame $FF stays $FF; else the end (capped at the period) minus the
## slot's timer, wrapped into the period when it falls below zero.
func _end_frame(slot: int, end: int, period: int) -> int:
	if end >= period:
		if end == 0xFF:
			return 0xFF
		end = period
	var frame := (end - _r8(Cells.ANIM_TIMER + slot)) & 0xFF
	if (frame & 0x80) != 0:
		frame = (frame + period) & 0xFF
	return frame


# ------------------------------------------------------------------------------------------ zone cell lists

## 90:A372: set the frame limit of zone cell list `list` (the requested frame, 0 when its top bit is set, capped at
## the list's frame count). A list already there is settled ($1120 := $FF). Else the cell-list driver steps it
## frame by frame, unless the request's high byte has its top bit set or the screen is in forced blank: then the
## edits are applied at once, here.
func set_cell_list_limit(list: int, requested: int) -> void:
	_w16(Cells.SCRATCH, requested)
	_w16(Cells.CELL_LISTS_ACTIVE, 1)
	var entry := _far16(Cells.CELL_INDEX_PTR, _cell_index_offset(list))
	var limit := _r8(Cells.SCRATCH)
	if (limit & 0x80) != 0:
		limit = 0
	if not _below8(limit, _far8(Cells.CELL_LISTS_PTR, entry)):
		limit = _far8(Cells.CELL_LISTS_PTR, entry)
	_w8(Cells.SCRATCH, limit)
	_w8(Cells.CELL_TARGET + list, limit)
	if limit == _r8(Cells.CELL_FRAME + list):
		_w8(Cells.CELL_SETTLED + list, 0xFF)
		return
	_w8(Cells.CELL_SETTLED + list, 0)
	if (_r8(Cells.SCRATCH + 1) & 0x80) == 0 and (_r8(Cells.SCREEN_STATE) & 0x80) == 0:
		return
	_apply_cell_list_now(list)


## The list's entry in the cell index: twice the list plus the index base (the shift's carry folded into the sum).
func _cell_index_offset(list: int) -> int:
	var twice := list << 1
	return ((twice & 0xFFFF) + _r16(Cells.CELL_INDEX_BASE) + (twice >> 16)) & 0xFFFF


## 90:A3B1: step the list's frame to its target now, one frame at a time, each frame's map edits applied in full.
func _apply_cell_list_now(list: int) -> void:
	_w8(Cells.CELL_SETTLED + list, 0xFF)
	var frame := _r8(Cells.CELL_FRAME + list)
	if _below8(frame, _r8(Cells.CELL_TARGET + list)):
		while true:
			_drain_cell_edits()
			_begin_cell_edit(list, _r16(Cells.CELL_FRAME + list) & 0xFF)
			_keep_cell_edit_off_screen()
			frame = (_r8(Cells.CELL_FRAME + list) + 1) & 0xFF
			_w8(Cells.CELL_FRAME + list, frame)
			if frame == _r8(Cells.CELL_TARGET + list):
				break
	else:
		while true:
			frame = (frame - 1) & 0xFF
			_w8(Cells.CELL_FRAME + list, frame)
			_drain_cell_edits()
			_begin_cell_edit(list, _r16(Cells.CELL_FRAME + list) & 0xFF)
			_keep_cell_edit_off_screen()
			frame = _r8(Cells.CELL_FRAME + list)
			if frame == _r8(Cells.CELL_TARGET + list):
				break
	_drain_cell_edits()


## 90:A5D5: prepare the map edit of one frame of a cell list: the frame's record (5 bytes per frame) names the
## edited rectangle (column, row, and through a pointer its width and height) and the XOR data that follows; the
## edit walks the map grid from the rectangle's corner. The cell-list loop (90:A3D3) then keeps the edit off screen
## (_keep_cell_edit_off_screen).
func _begin_cell_edit(list: int, frame: int) -> void:
	h.host_port_store(Cells.MULTIPLY_DB90, (frame & 0xFF) | 0x0500, 2)          # frame x 5
	_w16(Cells.EDIT_PTR + 1, _r16(Cells.CELL_INDEX_PTR + 1))
	var at := (_far16(Cells.CELL_INDEX_PTR, _cell_index_offset(list)) + 1 + _r16(Cells.MULTIPLY_RESULT)) & 0xFFFF
	var column := _far16(Cells.CELL_LISTS_PTR, at + 1) & 0xFF
	_w16(Cells.EDIT_COLUMN_START, column)
	_w16(Cells.EDIT_COLUMN, column)
	var row := _far16(Cells.CELL_LISTS_PTR, at + 2) & 0xFF
	_w16(Cells.EDIT_ROW, row)
	h.host_port_store(Cells.MULTIPLY_DB90, (row << 8) | _r16(Cells.MAP_WIDTH), 2)   # row x map width
	var size_at := _far16(Cells.CELL_LISTS_PTR, at + 3)
	_w16(Cells.EDIT_COLUMN_END, ((_far16(Cells.CELL_LISTS_PTR, size_at) & 0xFF) + _r16(Cells.EDIT_COLUMN)) & 0xFFFF)
	_w16(Cells.EDIT_ROW_END, ((_far16(Cells.CELL_LISTS_PTR, size_at + 1) & 0xFF) + _r16(Cells.EDIT_ROW)) & 0xFFFF)
	_w16(Cells.EDIT_PTR, (size_at + 2 + _r16(Cells.CELL_LISTS_PTR)) & 0xFFFF)
	_w16(Cells.EDIT_GRID_PTR + 1, Cells.WRAM_HIGH >> 8)
	var grid := ((_r16(Cells.EDIT_COLUMN) + _r16(Cells.MULTIPLY_RESULT)) << 1) & 0xFFFF
	_w16(Cells.EDIT_GRID_PTR, grid)
	_w16(Cells.EDIT_LINE_START, grid)
	_w16(Cells.EDIT_VRAM_ROW, (_r16(Cells.EDIT_COLUMN + 1) & 0x1F00) >> 3)
	_w16(Cells.EDIT_FLAGS, 1)


## The cell-list loop's step after each prepared edit: the column words get $40 in their high byte (start, current
## and end alike), which keeps every column outside the screen windows: the edit changes the map without queueing
## any VRAM tile.
func _keep_cell_edit_off_screen() -> void:
	for cell in [Cells.EDIT_COLUMN + 1, Cells.EDIT_COLUMN_START + 1, Cells.EDIT_COLUMN_END + 1]:
		_w8(cell, 0x40)


## 90:A5BF: run the pending map edit to its end: whenever the tile ring is full, refill its room and wait a frame
## (the NMI ships the ring).
func _drain_cell_edits() -> void:
	while _produce_cell_edits():
		_w16(Cells.EDIT_RING_ROOM, Cells.EDIT_RING_REFILL)
		_produce_cell_edits()
		wait_frame()
		if not h.errors.is_empty():
			return


## 90:A4AB: apply the pending map edit cell by cell (one change flag per cell, 8 per data byte, then an XOR word per
## changed cell) and queue each changed tile that lies in a screen window. Returns true when the ring ran out of room
## (the edit resumes later), false when no edit is pending or the edit is done.
func _produce_cell_edits() -> bool:
	if _r16(Cells.EDIT_PTR) == 0:
		return false
	_w16(Cells.EDIT_BUSY, _r16(Cells.EDIT_BUSY) + 1)
	var ring := _r16(Cells.EDIT_RING_POS)
	while true:
		if _negative(_r16(Cells.EDIT_RING_ROOM)):
			_w16(Cells.EDIT_RING_POS, ring)
			_w16(Cells.EDIT_BUSY, _r16(Cells.EDIT_BUSY) - 1)
			return true
		if _next_cell_changes():
			ring = _edit_cell(ring)
		if not _next_edit_cell():
			_w16(Cells.EDIT_PTR, 0)
			_w16(Cells.EDIT_RING_POS, ring)
			_w16(Cells.EDIT_BUSY, _r16(Cells.EDIT_BUSY) - 1)
			return false
	return false


## The current cell's change flag. The flag word shifts out one flag per cell; a marker bit above the 8 flags of a
## data byte reloads the word from the next data byte.
func _next_cell_changes() -> bool:
	var change_bits := _r16(Cells.EDIT_FLAGS)
	var changes := (change_bits & 1) != 0
	change_bits >>= 1
	_w16(Cells.EDIT_FLAGS, change_bits)
	if not changes or change_bits != 0:
		return changes
	change_bits = (_far16(Cells.EDIT_PTR, 0) & 0xFF) | 0x100
	_w16(Cells.EDIT_PTR, _r16(Cells.EDIT_PTR) + 1)
	changes = (change_bits & 1) != 0
	_w16(Cells.EDIT_FLAGS, change_bits >> 1)
	return changes


## One changed cell: its tile pair pointer is XORed with the next data word; the upper and lower tile of the new
## pair are queued when they differ from the old ones.
func _edit_cell(ring: int) -> int:
	var pair := _far16(Cells.EDIT_GRID_PTR, 0)
	_w16(Cells.SCRATCH, _r16(Cells.WRAM_HIGH + pair))
	_w16(Cells.SCRATCH_2, _r16(Cells.WRAM_HIGH + pair + 2))
	pair ^= _far16(Cells.EDIT_PTR, 0)
	var grid_at := _far_ptr(Cells.EDIT_GRID_PTR)
	_w16(grid_at, pair)
	_w16(Cells.EDIT_PTR, _r16(Cells.EDIT_PTR) + 2)
	var upper := _r16(Cells.WRAM_HIGH + pair)
	if upper != _r16(Cells.SCRATCH):
		ring = _queue_tile(ring, upper, Cells.WINDOW_UPPER, 0)
	var lower := _r16(Cells.WRAM_HIGH + pair + 2)
	if lower != _r16(Cells.SCRATCH_2):
		ring = _queue_tile(ring, lower, Cells.WINDOW_LOWER, Cells.VRAM_LOWER_HALF)
	return ring


## A changed tile goes into the tile ring ($1176); inside the screen window (rows, then columns) its VRAM address
## goes into the address ring ($11F6) and the entry is kept (the ring wraps at $80 bytes, its room counts down).
func _queue_tile(ring: int, tile: int, window: int, vram_half: int) -> int:
	_w16(Cells.EDIT_TILE_RING + ring, tile)
	var row := _r16(Cells.EDIT_ROW)
	if row < _r16(window) or row >= _r16(window + 2):
		return ring
	var column := _r16(Cells.EDIT_COLUMN)
	if column < _r16(window + 4) or column >= _r16(window + 6):
		return ring
	_w16(Cells.EDIT_ADDR_RING + ring, (column & 0x1F) | _r16(Cells.EDIT_VRAM_ROW) | vram_half)
	ring = (ring + 2) & 0xFFFF
	if ring == Cells.EDIT_RING_SIZE:
		ring = 0
	_w16(Cells.EDIT_RING_ROOM, _r16(Cells.EDIT_RING_ROOM) - 1)
	return ring


## The next cell of the edited rectangle (row by row). Returns false past its last cell.
func _next_edit_cell() -> bool:
	var column := (_r16(Cells.EDIT_COLUMN) + 1) & 0xFFFF
	if column != _r16(Cells.EDIT_COLUMN_END):
		_w16(Cells.EDIT_COLUMN, column)
		_w16(Cells.EDIT_GRID_PTR, _r16(Cells.EDIT_GRID_PTR) + 2)
		return true
	var row := (_r16(Cells.EDIT_ROW) + 1) & 0xFFFF
	if row == _r16(Cells.EDIT_ROW_END):
		return false
	_w16(Cells.EDIT_ROW, row)
	_w16(Cells.EDIT_COLUMN, _r16(Cells.EDIT_COLUMN_START))
	var line := (_r16(Cells.EDIT_LINE_START) + _r16(Cells.MAP_ROW_BYTES)) & 0xFFFF
	_w16(Cells.EDIT_LINE_START, line)
	_w16(Cells.EDIT_GRID_PTR, line)
	_w16(Cells.EDIT_VRAM_ROW, (_r16(Cells.EDIT_VRAM_ROW) + 0x20) & 0x3FF)
	return true


# ------------------------------------------------------------------------------------------- frame waits

## 80:858C: wait for the next frame (the interrupt moves the frame counter; the host's provider runs it), then the
## frame's sprite-list reset when one is requested.
func wait_frame() -> void:
	_r16(Cells.FRAME_COUNTER)
	h.vmh_frame_interrupt()
	if not h.errors.is_empty():
		return
	finish_frame()


## 80:8F84: when the frame's sprite reset is requested ($D9), clear the request and the four sprite counters, join
## each sprite list's used chain back onto its free chain, and refill the sprite budget.
func finish_frame() -> void:
	if _r16(Cells.SPRITE_RESET) == 0:
		return
	_w16(Cells.SPRITE_RESET, 0)
	for counter in Cells.SPRITE_COUNTERS:
		_w16(counter, 0)
	_rejoin_list(Cells.SPRITE_LIST_BIG)
	_rejoin_list(Cells.SPRITE_LIST_SMALL)
	var big: Array = Cells.SPRITE_LIST_BIG
	var small: Array = Cells.SPRITE_LIST_SMALL
	_w8(Cells.WRAM + int(big[0]), int(big[5]))
	_w8(Cells.WRAM + int(big[1]), int(big[5]))
	_w8(Cells.WRAM + int(small[0]), int(small[5]))
	_w8(Cells.WRAM + int(small[1]), int(small[5]))
	_w8(Cells.SPRITE_BUDGET, Cells.SPRITE_BUDGET_FULL)


## A sprite list [used head, used end, free tail, next links, previous links, empty mark, end mark] (byte links in
## bank $7E): a non-empty used chain is linked after the free chain's tail, its end gets the end mark and becomes
## the free chain's tail.
func _rejoin_list(list: Array) -> void:
	var first := _r8(Cells.WRAM + int(list[0]))
	if first == int(list[5]):
		return
	var tail := _r8(Cells.WRAM + int(list[2]))
	_w8(Cells.WRAM + int(list[3]) + tail, first)
	_w8(Cells.WRAM + int(list[4]) + first, tail)
	var last := _r8(Cells.WRAM + int(list[1]))
	_w8(Cells.WRAM + int(list[3]) + last, int(list[6]))
	_w8(Cells.WRAM + int(list[2]), last)


## 80:85D8: the pause's two-frame settle: a frame, the NMI hook := 80:858B, forced blank, a frame, $72 := 0.
## Returns false when a frame wait stopped.
func settle_two_frames() -> bool:
	wait_frame()
	if not h.errors.is_empty():
		return false
	_w16(Cells.NMI_HOOK + 1, Cells.NMI_HOOK_IDLE >> 8)
	_w16(Cells.NMI_HOOK, Cells.NMI_HOOK_IDLE & 0xFFFF)
	_w16(Cells.SCREEN_STATE, Cells.FORCED_BLANK)
	wait_frame()
	if not h.errors.is_empty():
		return false
	_w16(Cells.PAUSE_LATCH, 0)
	return true


# ------------------------------------------------------------------------------------------ the far exit

## 80:84C9 (before its stack reset): the attract cycle ends: the cycle latches clear and the screen-off / interrupt
## values are stored. The handler runs with the data bank at $7E, so these stores land in WRAM ($7E:2100 ...), as
## the recordings show, not in the ports.
func leave_attract_cycle() -> void:
	_w16(Cells.CYCLE_LATCH, 0)
	_w8(Cells.SCREEN_OFF_STORE, Cells.SCREEN_OFF)
	_w8(Cells.INTERRUPTS_OFF_STORE, 0)
	_w8(Cells.CYCLE_LATCH_2, 0)
	_w8(Cells.HDMA_OFF_STORE, 0)


# ---------------------------------------------------------------------------------------- object palettes

## 90:CD19: the palette of a new object from its definition: the definition's special palette word (+$0B) is not
## transcribed (no recording reaches it); without a request word (+$09) the object takes the plain palette; else
## the palette request 90:CD7F runs (returns true: the request returns to the caller itself).
func init_object_palette() -> bool:
	var slot := _r16(Cells.OBJECT)
	var definition := _r16(_obj(slot, Cells.OBJ_DEFINITION))
	if _r16(Cells.DEF_PALETTE_SPECIAL + definition) != 0:
		h.stop("90:CD28 definition +$0B arm not transcribed")
		return false
	var request := _r16(Cells.DEF_PALETTE_REQUEST + definition)
	if request == 0:
		_w16(_obj(slot, Cells.OBJ_PALETTE), Cells.PLAIN_PALETTE)
		_w16(_obj(slot, Cells.OBJ_PALETTE_PAIR), Cells.PLAIN_PALETTE_PAIR)
		return false
	h.vmh_palette_request(request)
	return true
