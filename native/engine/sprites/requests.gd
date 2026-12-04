## Sprite-request production and consumption. Active objects select a request handler from their type table.
## A request records a frame, position, attributes and depth key in a free pool record. Records are linked into
## key-sorted buckets; the consumer emits every visible record in order and then rebuilds the free-record pool.
extends "res://engine/sprites/emit.gd"

const ACTIVE_OBJECTS := 0x7E3DDF
const OBJECT_HANDLE := 0x004C
const REQUEST_KEY := 0x0008
const FREE_RECORD := 0x7E1278
const REMAINING_LIST := 0x0042
const HUD_ENABLE := 0x7E0B77
const HUD_FLAGS := 0x7E0B29
const HUD_HIDE := 0x7E2261
const HUD_SCROLL := 0x7E011E
const GATE_MODE := 0x7E23C1
const SHADOW_HEIGHT_LIMIT := 0x7E23C5
const CAMERA_X := 0x0059
const CAMERA_Y := 0x005B
const SPECIAL_VIEW_MODE := 0x7E241F
const SPECIAL_CAMERA_X := 0x7E010E
const SPECIAL_CAMERA_Y := 0x7E0110
const BUCKET_HEADS := 0x7E50AD
const CONSUMER_HEAD := 0x7E5127
const POOL_SENTINEL := 0x7E50A7
const POOL_FIRST := 0x7E50AF
const POOL_END := 0x7E512F

const OBJ_NEXT := 0x005E
const OBJ_HANDLER := 0x0082
const OBJ_DEPTH_KEY := 0x0084
const OBJ_REQUEST_LIST := 0x0086
const OBJ_FRAME := 0x000A
const OBJ_FRAME_BANK := 0x0009
const OBJ_SHADOW_FRAME := 0x0007
const OBJ_SHADOW_BANK := 0x0006
const OBJ_FLAGS := 0x0012
const OBJ_SHADOW_HEIGHT := 0x001E
const OBJ_MAP_WORD := 0x003C
const OBJ_LAYER := 0x0018
const OBJ_WORLD_X := 0x001A
const OBJ_WORLD_Y := 0x001C
const OBJ_PALETTE := 0x000C
const OBJ_GATE_FLAGS := 0x0010

const REC_NEXT := 0x0000
const REC_PREV := 0x0002
const REC_KEY := 0x0004
const REC_X := 0x0006
const REC_Y := 0x0008
const REC_ATTR := 0x000A
const REC_FRAME := 0x000C
const REC_FRAME_BANK := 0x000D


func write_requests() -> void:
	var handle := rd16(ACTIVE_OBJECTS)
	while handle != 0:
		put16(OBJECT_HANDLE, handle)
		var handler_offset := rd16(0x7E0000 + handle + OBJ_HANDLER)
		var handler := rom16(0x8FC5AD + handler_offset)
		match handler:
			0xC65A:
				request_object(handle)
			0xC6EF:
				attribute_gate(handle)
			0xC6F6:
				if attribute_gate(handle) != 0:
					request_list(rd16(0x7E0000 + handle + OBJ_REQUEST_LIST))
			_:
				stop_arm(0x8FC5C3, 0x8F0000 | handler)
		if not errors.is_empty():
			return
		handle = rd16(0x7E0000 + handle + OBJ_NEXT)
	if rd16(HUD_ENABLE) == 0 or not (rd16(HUD_FLAGS) & 1):
		return
	if not (rd16(HUD_HIDE) & 2):
		_draw_hud(0x4EF7, 0x4F17, false, 0x4E95)
	if not (rd16(HUD_HIDE) & 1):
		_draw_hud(0x4FA5, 0x4FC5, true, 0x4F43)


func _draw_hud(frame_cell: int, position_cell: int, right: bool, attribute_cell: int) -> void:
	put16(FRAME_POINTER, rd16(0x7E0000 + frame_cell))
	put16(FRAME_POINTER + 2, rd16(0x7E0000 + frame_cell + 2))
	var position := rd16(0x7E0000 + position_cell)
	var x := rd16(0x800000 + position)
	x = (x + (10 if right else -2)) & 0xFFFF
	put16(SCREEN_X, (x << 3) & 0xFFFF)
	var y := (rd16(0x800002 + position) << 3) & 0xFFFF
	# The row subtraction is byte-wide; the high byte of the scaled row survives.
	y = (y & 0xFF00) | ((y - rd8(HUD_SCROLL)) & 0xFF)
	put16(SCREEN_Y, y)
	put16(ATTRIBUTE_BASE, rd16(0x7E0000 + attribute_cell) | 0x0030)
	emit_single_frame()


func request_object(handle: int) -> void:
	if attribute_gate(handle) == 0:
		return
	var object := 0x7E0000 + handle
	var record := rd16(FREE_RECORD)
	var frame := rd16(object + OBJ_FRAME)
	if frame != 0:
		put16(0x7E0000 + record + REC_FRAME_BANK, frame)
		if not (rd16(object + OBJ_FLAGS) & 0x4000):
			put16(0x7E0000 + record + REC_FRAME, rd16(object + OBJ_FRAME_BANK))
			put16(0x7E0000 + record + REC_X, rd16(SCREEN_X))
			put16(0x7E0000 + record + REC_Y, rd16(SCREEN_Y))
			put16(0x7E0000 + record + REC_ATTR, rd16(ATTRIBUTE_BASE))
			put16(0x7E0000 + record + REC_KEY, (rd16(REQUEST_KEY) - 10) & 0xFFFF)
			insert_request()
			record = rd16(FREE_RECORD)
	var shadow := rd16(object + OBJ_SHADOW_FRAME)
	if shadow == 0:
		return
	put16(0x7E0000 + record + REC_FRAME_BANK, shadow)
	if rd16(object + OBJ_FLAGS) & 0x8000:
		return
	put16(0x7E0000 + record + REC_FRAME, rd16(object + OBJ_SHADOW_BANK))
	var height := rd16(object + OBJ_SHADOW_HEIGHT)
	var magnitude := 0
	if height != 0:
		if below(height, 0):
			return
		if not below(height, rd16(SHADOW_HEIGHT_LIMIT)):
			put16(ATTRIBUTE_BASE, (rd16(ATTRIBUTE_BASE) & 0xCFFF) | 0x0030)
			height = rd16(object + OBJ_SHADOW_HEIGHT)
		height >>= 4
		magnitude = height
	put16(0x7E0000 + record + REC_Y, (rd16(SCREEN_Y) - magnitude) & 0xFFFF)
	put16(0x7E0000 + record + REC_X, rd16(SCREEN_X))
	put16(0x7E0000 + record + REC_ATTR, rd16(ATTRIBUTE_BASE))
	put16(0x7E0000 + record + REC_KEY, rd16(REQUEST_KEY))
	insert_request()


func request_list(list: int) -> void:
	var remaining := rd16(0x7E0000 + list + 2)
	if remaining == 0:
		return
	put16(REMAINING_LIST, remaining)
	var entry := list + 4
	while remaining != 0:
		var record := rd16(FREE_RECORD)
		var key := (signed_byte(rd16(0x7E0000 + entry + 3) & 0xFF) + rd16(REQUEST_KEY)) & 0xFFFF
		if key != 0 and not below(key, 0):
			put16(0x7E0000 + record + REC_KEY, key)
			put16(0x7E0000 + record + REC_X,
					(signed_byte(rd16(0x7E0000 + entry + 7) & 0xFF) + rd16(SCREEN_X)) & 0xFFFF)
			put16(0x7E0000 + record + REC_Y,
					(signed_byte(rd16(0x7E0000 + entry + 9) & 0xFF) + rd16(SCREEN_Y)) & 0xFFFF)
			put16(0x7E0000 + record + REC_ATTR, rd16(ATTRIBUTE_BASE))
			put16(0x7E0000 + record + REC_FRAME, rd16(0x7E0000 + entry))
			put16(0x7E0000 + record + REC_FRAME_BANK, rd16(0x7E0000 + entry + 1))
			insert_request()
		entry = (entry + 14) & 0xFFFF
		remaining -= 1
		put16(REMAINING_LIST, remaining)


func attribute_gate(handle: int) -> int:
	var object := 0x7E0000 + handle
	var attribute := 0xCC30
	if not ((rd16(object + OBJ_GATE_FLAGS) & 0x0400) and rd16(GATE_MODE) != 0):
		var map_word := rd16(object + OBJ_MAP_WORD)
		var priority_word := map_word ^ 0x0800
		if not (priority_word & 0x0F00):
			put16(REQUEST_KEY, 0)
			put16(object + OBJ_DEPTH_KEY, 0)
			return 0
		var priority := priority_word & 0x0030
		put16(BOUNDS_X, priority)
		var layer := rd16(object + OBJ_LAYER) & 0x0030
		if layer != priority:
			attribute = 0xCC30 if below(layer, priority) else 0xCC20
		elif map_word & 0x1000:
			attribute = 0xCC30
		else:
			attribute = 0xFC20 if not ((map_word ^ 0x0400) & 0x0F00) else 0xCC20
	put16(ATTRIBUTE_BASE, attribute)
	var palette := rd16(object + OBJ_PALETTE)
	put16(ATTRIBUTE_BASE, rd16(ATTRIBUTE_BASE) | (palette if palette != 0 else 0x0200))
	put16(SCREEN_X, (rd16(object + OBJ_WORLD_X) - rd16(CAMERA_X)) & 0xFFFF)
	put16(SCREEN_Y, (rd16(object + OBJ_WORLD_Y) - rd16(CAMERA_Y)) & 0xFFFF)
	var layer_bits := rd16(object + OBJ_LAYER) & 0x0030
	if not layer_bits and rd16(SPECIAL_VIEW_MODE) == 2:
		put16(SCREEN_X, (rd16(object + OBJ_WORLD_X) - rd16(SPECIAL_CAMERA_X)) & 0xFFFF)
		put16(SCREEN_Y, (rd16(object + OBJ_WORLD_Y) - rd16(SPECIAL_CAMERA_Y) + 1) & 0xFFFF)
	# Depth interleaves the object's layer with its screen row; the layer is the value left by the second layer read.
	var depth_position := (((layer_bits ^ 0x0030) << 1) + 0x0040 + rd16(SCREEN_Y)) & 0xFFFF
	var key := 0 if depth_position & 0xFE00 else (depth_position + 0x80) & 0xFFFF
	put16(REQUEST_KEY, key)
	put16(object + OBJ_DEPTH_KEY, key)
	return key


func insert_request() -> void:
	var record := rd16(FREE_RECORD)
	put16(BOUNDS_Y, record)
	var key := rd16(0x7E0000 + record + REC_KEY)
	put16(BOUNDS_X, key)
	var bucket := (key & 0x03C0) >> 3
	var node := rd16(BUCKET_HEADS + bucket)
	put16(BUCKET_HEADS + bucket, record)
	var insert_after := true
	if below(key, rd16(0x7E0000 + node + REC_KEY)):
		while true:
			var next := rd16(0x7E0000 + node + REC_NEXT)
			if not below(key, rd16(0x7E0000 + next + REC_KEY)):
				insert_after = true
				node = _link_pair(node, next, insert_after, record)
				return
			node = rd16(0x7E0000 + next + REC_NEXT)
			if not below(key, rd16(0x7E0000 + node + REC_KEY)):
				insert_after = false
				_link_pair(node, next, insert_after, record)
				return
	else:
		while true:
			var next := rd16(0x7E0000 + node + REC_PREV)
			if key < rd16(0x7E0000 + next + REC_KEY):
				insert_after = false
				_link_pair(node, next, insert_after, record)
				return
			node = rd16(0x7E0000 + next + REC_PREV)
			if key < rd16(0x7E0000 + node + REC_KEY):
				insert_after = true
				node = _link_pair(node, next, insert_after, record)
				return


func _link_pair(node: int, other: int, after: bool, record: int) -> int:
	if after:
		put16(0x7E0000 + node + REC_NEXT, record)
		put16(0x7E0000 + other + REC_PREV, record)
		put16(0x7E0000 + record + REC_PREV, node)
		put16(0x7E0000 + record + REC_NEXT, other)
	else:
		put16(0x7E0000 + node + REC_PREV, record)
		put16(0x7E0000 + other + REC_NEXT, record)
		put16(0x7E0000 + record + REC_NEXT, node)
		put16(0x7E0000 + record + REC_PREV, other)
	put16(FREE_RECORD, (record + 15) & 0xFFFF)
	return record


func rebuild_pool() -> void:
	put16(POOL_SENTINEL + 4, 0xFFFE)
	var previous := POOL_SENTINEL
	var record := POOL_FIRST
	while true:
		put16(previous + 2, record)
		put16(previous + 6, previous)
		put16(record, previous)
		put16(record + 4, 0xFFFF)
		previous = record
		record += 8
		if record == POOL_END:
			break
	put16(FREE_RECORD, POOL_END)


## 80:96BA - the request consumer: walks the request links from the consumer head in key order, skips the
## bucket heads (negative keys) up to the pool sentinel's key $FFFE, hands each record's position, attribute word
## and frame pointer to the multi-entry emit (80:903F), then rebuilds the free-record pool (80:9684).
func consume_requests() -> void:
	var node := rd16(CONSUMER_HEAD)
	while true:
		var key := rd16(0x7E0000 + node + REC_KEY)
		if below(key, 0):
			if key == 0xFFFE:
				break
			node = rd16(0x7E0000 + node + REC_NEXT)
			continue
		put16(SCREEN_X, rd16(0x7E0000 + node + REC_X))
		put16(SCREEN_Y, rd16(0x7E0000 + node + REC_Y))
		put16(ATTRIBUTE_BASE, rd16(0x7E0000 + node + REC_ATTR))
		put16(FRAME_POINTER, rd16(0x7E0000 + node + REC_FRAME))
		put16(FRAME_POINTER + 1, rd16(0x7E0000 + node + REC_FRAME_BANK))
		emit_frame()
		if not errors.is_empty():
			return
		node = rd16(0x7E0000 + node + REC_NEXT)
	rebuild_pool()


## 8F:C6F6: the attribute gate's request -- when the gate passes and the record holds a request list, the list
## is requested too (the handle comes from the OBJECT_HANDLE cell, the list address from the record).
func show_request_after_gate() -> void:
	var handle := rd16(OBJECT_HANDLE)
	if attribute_gate(handle) != 0:
		request_list(rd16(0x7E0000 + handle + OBJ_REQUEST_LIST))
