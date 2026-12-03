## anim_adapter.gd — seat the landed ZoneAnim domain engine on the map pass's WRAM and ROM table, then reproduce
## the driver's stores and transfers in game order. Peeks seat inputs; honest reads occur where the driver makes them.
extends "res://engine/mappass/palette.gd"

const ZoneAnim = preload("res://engine/anim/zone_anim.gd")
const ANIM_LAW := {"budget_slot_fires_per_call": 10, "transfer_bytes": 0x40,
	"second_half_source_step": 0x40, "second_half_dest_bit": 0x100}
const ANIM_FIRE_BUDGET := 0x02
const ANIM_TABLE_PTR := 0xA7
const ANIM_BOUND := 0x7E106E
const ANIM_BASE := 0x7E1070
const ANIM_ENABLE := 0x7E504A
const ANIM_TIMER := 0x7E5018
const ANIM_INDEX := 0x7E4FE6
const ANIM_COST := 0x7E00D8

var skip_adapter := false


## Expose the slot table as a zone-anim/2 resource, with enough frames for every index this call can reach.
func anim_zone(table: int, bound: int, current_indices: PackedInt32Array) -> Dictionary:
	var headers := []
	var slots := []
	for slot in range(bound):
		var header := (table & 0xFF0000) | ((table + 4 * slot) & 0xFFFF)
		var count := rom8(header + 1)
		var group := rom16(header + 2)
		headers.append({"id": rom8(header), "count": count, "group": group})
		var frames := []
		var frame_count: int = max(count, ((current_indices[slot] + 1) & 0xFF) + 1)
		for index in range(frame_count):
			var record := (table & 0xFF0000) | ((table + group + 3 * index) & 0xFFFF)
			var word := rom16(record + 1)
			var source_offset := ((word << 1) + word + (1 if word & 0x8000 else 0)) & 0xFFFF
			var source := (rom8(0xEF0002 + source_offset) << 16) | ((rom16(0xEF0000 + source_offset) + 1) & 0xFFFF)
			frames.append({"duration": rom8(record), "src": "%06X" % source})
		slots.append({"frames": frames})
	return {"headers": headers, "slots": slots, "setup": {"bound": bound, "table_ptr": table, "loader_exit": 0}}


func zone_animation_step() -> void:
	put16(ANIM_FIRE_BUDGET, 10)
	var bound := peek16(ANIM_BOUND)
	var table := peek8(ANIM_TABLE_PTR) | (peek8(ANIM_TABLE_PTR + 1) << 8) | (peek8(ANIM_TABLE_PTR + 2) << 16)
	var engine = ZoneAnim.new()
	var indices := PackedInt32Array()
	indices.resize(ZoneAnim.CELLS)
	for slot in range(ZoneAnim.CELLS):
		indices[slot] = peek8(ANIM_INDEX + slot)
	var resource := {"schema": ZoneAnim.SCHEMA, "law": ANIM_LAW,
		"zones": {"0": anim_zone(table, min(bound, ZoneAnim.CELLS), indices)}}
	if not engine.load_resource(resource) or not engine.load_zone(0):
		errors.append("zone anim adapter: %s" % str(engine.errors))
		return
	engine.bound = bound
	engine.ptr = table
	engine.base = peek16(ANIM_BASE)
	for slot in range(ZoneAnim.CELLS):
		engine.enable[slot] = peek8(ANIM_ENABLE + slot)
		engine.timer[slot] = peek8(ANIM_TIMER + slot)
		engine.idx[slot] = indices[slot]
	var transfers: Array = engine.drive()
	if not engine.errors.is_empty():
		errors.append("zone anim engine: %s" % str(engine.errors))
	var fired := []
	for index in range(0, transfers.size(), 2):
		var destination: int = int(transfers[index][1])
		var tile := ((destination >> 9) << 3) | ((destination >> 5) & 7)
		fired.append([(tile - engine.base) & 0x3FF, transfers[index]])
	var fire_index := 0
	var deferral_tail := false
	var slot := 0
	while true:
		if rd8(ANIM_ENABLE + slot) == 0:
			slot += 1
			continue
		if slot == rd16(ANIM_BOUND):
			break
		var timer := bump8(ANIM_TIMER + slot, -1)
		if deferral_tail:
			slot += 1
			continue
		var due := (timer & 0x80) != 0
		var engine_fire: bool = fire_index < fired.size() and int(fired[fire_index][0]) == slot
		if due != engine_fire:
			errors.append("zone anim adapter: slot %d due %s, ZoneAnim fire %s" % [slot, str(due), str(engine_fire)])
			return
		if due:
			fire_slot(engine, fired[fire_index][1], slot)
			fire_index += 1
			var remaining := wrap16(rd16(ANIM_FIRE_BUDGET) - 1)
			put16(ANIM_FIRE_BUDGET, remaining)
			if remaining == 0:
				deferral_tail = true
		slot += 1
	if fire_index != fired.size():
		errors.append("zone anim adapter: %d of %d ZoneAnim fires walked" % [fire_index, fired.size()])
	var used := wrap16(10 - rd16(ANIM_FIRE_BUDGET))
	put16(ANIM_FIRE_BUDGET, used)
	var budget := wrap16(rd16(ANIM_COST) - 12 * used)
	if budget & 0x8000:
		budget = 0
	put16(ANIM_COST, budget)


## Store the domain engine's new slot state, derive the frame transfer, and enqueue its two halves.
func fire_slot(engine, transfer: Array, slot: int) -> void:
	var header_offset := 4 * slot
	put8(TRANSFER_SIZE, rd16((pointer24(ANIM_TABLE_PTR) + header_offset + 1) & 0xFFFFFF) & 0xFF)
	var previous := (rd8(ANIM_INDEX + slot) + 1) & 0xFF
	if previous == rd8(TRANSFER_SIZE):
		previous = 0
	var index: int = engine.idx[slot] & 0xFF
	put8(ANIM_INDEX + slot, index)
	put16(TRANSFER_SIZE, index)
	var group := rd16((pointer24(ANIM_TABLE_PTR) + header_offset + 2) & 0xFFFFFF)
	var record := wrap16(group + 3 * index)
	var duration := rd8((pointer24(ANIM_TABLE_PTR) + record) & 0xFFFFFF)
	var old_timer := rd8(ANIM_TIMER + slot)
	put8(ANIM_TIMER + slot, (duration + old_timer) & 0xFF)
	put8(ANIM_TIMER + slot, engine.timer[slot] & 0xFF)
	if rd8(ANIM_ENABLE + slot) != 0xFF:
		put8(ANIM_ENABLE + slot, engine.enable[slot] & 0xFF)
	var base_word := wrap16(wrap16(slot + rd16(ANIM_BASE)) << 5)
	put16(TRANSFER_SIZE, base_word)
	var destination := base_word & 0x00E0
	put16(DEST_WORD, destination)
	destination |= wrap16(base_word << 1) & 0xFE00
	put16(DEST_WORD, destination)
	var word := rd16((pointer24(ANIM_TABLE_PTR) + record + 1) & 0xFFFFFF)
	var source_sum := wrap16(word << 1) + word + (1 if word & 0x8000 else 0)
	var source_offset := source_sum & 0xFFFF
	put16(SOURCE_PTR + 1, rom16(0xEF0001 + source_offset))
	put16(SOURCE_PTR, wrap16(rom16(0xEF0000 + source_offset) + 1))
	var source := (peek8(SOURCE_BANK) << 16) | peek16(SOURCE_PTR)
	if source != int(transfer[0]) or destination != int(transfer[1]):
		errors.append("zone anim adapter: slot %d transfer %06X->%04X, ZoneAnim %06X->%04X" % [slot, source,
			destination, int(transfer[0]), int(transfer[1])])
	var addition_wraps_bank := vram_upload(0x40, source_sum > 0xFFFF)
	put16(SOURCE_PTR, wrap16(rd16(SOURCE_PTR) + 0x40 + (1 if addition_wraps_bank else 0)))
	put16(DEST_WORD, rd16(DEST_WORD) | 0x0100)
	vram_upload(0x40, addition_wraps_bank)


