## test_formula_calls.gd — the formula screen's slot and list routines (chain/formula_screen.gd, mission port-165) on a
## small memory host: 91:CBA2 finds a formula's slot, 91:CB6F takes the last free slot (none when all nine are
## taken), 91:CB8A frees a slot by moving the slots below it up one, 8D:BCDC lists the known formulas, and 8D:B7A4's
## first shown row. Usage: godot --headless --path native --script res://engine/chain/test_formula_calls.gd
extends SceneTree

const FormulaScreen = preload("res://engine/chain/formula_screen.gd")


class Memory extends RefCounted:
	var cells := {}
	var rom := {}
	var errors: Array = []
	func rd8(at: int) -> int:
		return int(cells.get(at, 0)) & 0xFF
	func rd16(at: int) -> int:
		return rd8(at) | (rd8(at + 1) << 8)
	func store(at: int, value: int, width: int) -> void:
		cells[at] = value & 0xFF
		if width == 2:
			cells[at + 1] = (value >> 8) & 0xFF
	func rom8(at: int) -> int:
		return int(rom.get(at, 0)) & 0xFF
	func rom16(at: int) -> int:
		return rom8(at) | (rom8(at + 1) << 8)
	func stop(what: String) -> void:
		errors.append(what)


func slots(m: Memory) -> Array:
	var out: Array = []
	for k in 9:
		out.append(m.rd8(0x7E0AD2 + k))
	return out


func _init() -> void:
	var rows: Array = []
	var m := Memory.new()
	var f = FormulaScreen.new(m)
	for k in 9:
		m.store(0x7E0AD2 + k, 0xFF, 1)
	rows.append(["empty_slots_hold_nothing", f.slot_of(0x02) == -1])
	rows.append(["take_uses_last_free_slot", f.take_slot(0x02) and slots(m)[8] == 0x02])
	rows.append(["take_next_goes_below", f.take_slot(0x06) and slots(m)[7] == 0x06])
	rows.append(["slot_found", f.slot_of(0x06) == 7 and f.slot_of(0x02) == 8])
	f.free_slot(8)
	rows.append(["free_moves_lower_slots_up", slots(m)[8] == 0x06 and slots(m)[7] == 0xFF and slots(m)[0] == 0xFF])
	for k in 9:
		m.store(0x7E0AD2 + k, 2 * k, 1)
	rows.append(["full_refuses", not f.take_slot(0x40)])
	# 8D:BCDC: formulas 0 and 4 known (their bits), formula 4 the last used
	for formula in range(0, 0x46, 2):
		m.rom[0xC502A1 + formula] = 0x10
		m.rom[0xC502A1 + formula + 1] = 0x23
		m.rom[0xC502E7 + formula] = 1 << (formula >> 1) if formula < 16 else 0
	m.store(0x7E2310, 0x0005, 2)
	m.store(0x7E2445, 0x0004, 2)
	var end: int = f.build_list()
	rows.append(["list_known_only", end == 4 and m.rd16(0x7E0D1F) == 0 and m.rd16(0x7E0D21) == 4
			and m.rd16(0x7E0D23) == 0xFFFF])
	rows.append(["list_last_used_row", m.rd16(0x7E0D1B) == 2 and m.rd16(0x7E0D1D) == 4])
	f.first_shown_row(end)
	rows.append(["short_list_from_top", m.rd16(0x7E0D19) == 0 and m.rd16(0x7E0D13) == 0])
	m.store(0x7E0D1B, 0x16, 2)
	f.first_shown_row(0x20)
	rows.append(["long_list_last_page", m.rd16(0x7E0D19) == 0x0C])
	var failed := 0
	for r in rows:
		print("%s %s" % ["PASS" if r[1] else "FAIL", r[0]])
		if not r[1]:
			failed += 1
	print("formula_calls rows=%d failed=%d errors=%d" % [rows.size(), failed, m.errors.size()])
	quit(1 if failed > 0 or not m.errors.is_empty() else 0)
