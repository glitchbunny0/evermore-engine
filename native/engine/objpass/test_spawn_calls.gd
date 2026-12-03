## test_spawn_calls.gd — the spawner tick 8F:DD65 (objpass.gd spawn_tick, missions port-166/port-168) on a small
## memory host without a ROM: a point inside the inner view on both axes waits for a later visit (8F:DDDB ->
## 8F:DDE5), a point inside the inner rows but outside the inner columns spawns, as does a point outside the inner
## rows; a record whose timer runs counts down by the clock period and waits while the difference stays
## non-negative (8F:DD92 -> 8F:DD99), then clears the timer and spawns once it runs past zero (8F:DD9B).
## The spawn itself (8F:DDED) is recorded, not run.
## Usage: godot --headless --path native --script res://engine/objpass/test_spawn_calls.gd
extends SceneTree


class Probe extends "res://engine/objpass/objpass.gd":
	var spawned: Array = []
	func spawn_record(record: int, test_bit: bool) -> bool:
		spawned.append(record)
		return test_bit


const RECORD := 0x5DC3          # the table's first record; the cursor starts on the cell before it


## A host with one live record (spawns left 1, timer `timer`, point `px`/`py`) and nine empty ones, the camera at
## (0x0100, 0x0100), room in the budget and under the cap, the clock period `period`.
func host(timer: int, period: int, px: int, py: int) -> Probe:
	var e := Probe.new()
	e.reset()
	for k in 10:
		var r := RECORD + 0x10 * k
		for f in [0x00, 0x02, 0x04, 0x06, 0x08, 0x0A, 0x0C, 0x0E]:
			e.put16(r + f, 0)
	e.put16(RECORD + 0x0C, 1)
	e.put16(RECORD + 0x08, timer)
	e.put16(RECORD + 0x02, px)
	e.put16(RECORD + 0x04, py)
	e.put16(0x0EC0, RECORD - 0x10)
	e.put16(0x6183, period)
	e.put16(0x6185, 0)
	e.put16(0x1072, 0)
	e.put16(0x1078, 3)
	e.put16(0x1076, 0)
	e.put16(0x2435, 8)
	e.put16(0x0059, 0x0100)
	e.put16(0x005B, 0x0100)
	return e


func _init() -> void:
	var rows: Array = []
	# a point outside the inner rows (dy = 0x0120) spawns
	var e := host(0, 0x0030, 0x0180, 0x0220)
	e.spawn_tick()
	rows.append(["outer_rows_spawn", e.spawned == [RECORD] and e.errors.is_empty()])
	# 8F:DDDB: inside the inner view on both axes (dx = dy = 0x0080): no spawn, the record keeps its spawn
	e = host(0, 0x0030, 0x0180, 0x0180)
	e.spawn_tick()
	rows.append(["inner_view_waits", e.spawned.is_empty() and e.get16(RECORD + 0x0C) == 1 and e.errors.is_empty()])
	# inside the inner rows (dy = 0x0080) but left of the inner columns (dx = -0x0020): spawn
	e = host(0, 0x0030, 0x00E0, 0x0180)
	e.spawn_tick()
	rows.append(["inner_rows_outer_column_spawns", e.spawned == [RECORD] and e.errors.is_empty()])
	# inside the inner rows, right of the inner columns (dx = 0x0118): spawn
	e = host(0, 0x0030, 0x0218, 0x0180)
	e.spawn_tick()
	rows.append(["inner_rows_right_column_spawns", e.spawned == [RECORD] and e.errors.is_empty()])
	# 8F:DD92: a running timer counts down by the clock period; a non-negative difference waits (timer 0x0050 -
	# period 0x0030 = 0x0020), the record keeps its spawn and nothing runs this visit
	e = host(0x0050, 0x0030, 0x0180, 0x0220)
	e.spawn_tick()
	rows.append(["timer_waits", e.spawned.is_empty() and e.get16(RECORD + 0x08) == 0x0020 and e.get16(RECORD + 0x0C) == 1 and e.errors.is_empty()])
	# a difference of exactly zero waits too (BPL), leaving the timer at zero: a later visit of the record
	# (cursor rewound to it) runs the checks and spawns
	e = host(0x0030, 0x0030, 0x0180, 0x0220)
	e.spawn_tick()
	rows.append(["timer_to_zero_waits_once", e.spawned.is_empty() and e.get16(RECORD + 0x08) == 0 and e.errors.is_empty()])
	e.put16(0x0EC0, RECORD - 0x0010)
	e.spawn_tick()
	rows.append(["timer_zero_next_visit_spawns", e.spawned == [RECORD] and e.errors.is_empty()])
	# 8F:DD9B: a difference that runs past zero (0x0020 - 0x0030 = 0xFFF0, bit 15 set) clears the timer and the
	# spawn checks run this visit
	e = host(0x0020, 0x0030, 0x0180, 0x0220)
	e.spawn_tick()
	rows.append(["timer_past_zero_spawns", e.spawned == [RECORD] and e.get16(RECORD + 0x08) == 0 and e.errors.is_empty()])
	# the subtraction's borrow is the spawner's exit bit while the record waits: a live record in the LAST visited
	# slot leaves the tick with the subtraction's carry (timer above the period: set) and the record waits on
	e = host(0x0050, 0x0030, 0x0180, 0x0220)
	e.put16(RECORD + 0x0C, 0)
	e.put16(RECORD + 0x10 * 9 + 0x0C, 1)
	e.put16(RECORD + 0x10 * 9 + 0x08, 0x0050)
	e.put16(RECORD + 0x10 * 9 + 0x02, 0x0180)
	e.put16(RECORD + 0x10 * 9 + 0x04, 0x0220)
	rows.append(["timer_wait_exit_bit_set", e.spawn_tick() == true and e.get16(RECORD + 0x10 * 9 + 0x08) == 0x0020 and e.spawned.is_empty()])
	# a timer below the period runs past zero, clears and spawns through the inner-rows west column path whose
	# column test leaves the carry clear
	e = host(0x0020, 0x0030, 0x0180, 0x0220)
	e.put16(RECORD + 0x0C, 0)
	e.put16(RECORD + 0x10 * 9 + 0x0C, 1)
	e.put16(RECORD + 0x10 * 9 + 0x08, 0x0020)
	e.put16(RECORD + 0x10 * 9 + 0x02, 0x00E0)
	e.put16(RECORD + 0x10 * 9 + 0x04, 0x0180)
	rows.append(["timer_past_zero_exit_bit_clear", e.spawn_tick() == false and e.get16(RECORD + 0x10 * 9 + 0x08) == 0 and e.spawned == [RECORD + 0x10 * 9]])
	var okay := true
	for row in rows:
		print("%s %s" % ["PASS" if row[1] else "FAIL", row[0]])
		okay = okay and bool(row[1])
	quit(0 if okay else 1)
