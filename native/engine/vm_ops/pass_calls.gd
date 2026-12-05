## pass_calls.gd — engine routines the event VM's operand handlers call, entered on the pass host (mission port-213).
##
## The pass host chain this file extends (pass/pass_host.gd over pass/vm_fetch.gd, hud.gd and objpass/objpass.gd)
## already carries the readable fetch evaluator and the object routines; the entries below enter them the way the
## original's callers do (registers in, the record in Y). None of these functions is wired into the playthrough.
extends "res://engine/pass/pass_host.gd"

const OBJ_HEALTH_WORD := 0x002A
const OBJ_PENDING_DAMAGE := 0x0076
const OBJ_STATE_WORD := 0x0012
const STATE_KEEP_ON_IDLE := 0xFB87     # the state bits an idle, undamaged object keeps
## Where the evaluator's operand stack starts: scratch on the stack page below the caller's frame.
const OPERAND_STACK_TOP := 0x1F80


## 8C:EE44 - evaluate the expression at the program cursor (dp $82..$84) with the data bank $7E; the accumulator's
## high byte at entry is the first raw-word operator's high byte. Returns the value (A).
func evaluate_expression(entry_high: int) -> int:
	var got: Dictionary = land_fetch(OPERAND_STACK_TOP, 0x7E, entry_high & 0xFF)
	return int(got.word) & 0xFFFF


## 8C:D232 - the object in Y starts its own thread (its +$66 script, 8C:D241) with itself as the owner; the thread's
## +$09 word takes A (objpass/anim.gd anim_start_object_thread).
func start_object_thread(owner: int, word: int) -> void:
	anim_start_object_thread(owner & 0xFFFF, word & 0xFFFF)


## 8F:8950 - the status digits (8F:911A) of each shown character (its panel not hidden in $0B29, its slot word $0F40
## / $0F42 not zero), then the bar marked drawn ($0B29 bit 1).
func hud_digits_then_drawn() -> void:
	for panel in [[hud_FIRST_HIDDEN, hud_FIRST_SLOT], [hud_SECOND_HIDDEN, hud_SECOND_SLOT]]:
		if get16(hud_FLAGS) & int(panel[0]) == 0:
			var slot := get16(panel[1])
			if slot != 0:
				hud_status_digits(slot)
	hud_set_bits(hud_DRAWN)


## 8F:87D4 - the frame the status bar appears: its map rectangle blanked and uploaded, each present, shown character's
## panel frame drawn with a frame waited after it, then the digits and the drawn mark (8F:8950).
func hud_appear() -> void:
	hud_fill_map_rect(3, 0x18, 0x1C, 4, hud_BLANK_MAP_TILE, 0x8F)
	hud_upload_map()
	if hud_panel_visible(hud_FIRST_SLOT, hud_FIRST_ABSENT, hud_FIRST_HIDDEN):
		hud_draw_panel_frame(hud_FIRST_PANEL, hud_FIRST_BLANKS)
		frame_wait(0x8F889E)
	if hud_panel_visible(hud_SECOND_SLOT, hud_SECOND_ABSENT, hud_SECOND_HIDDEN):
		hud_draw_panel_frame(hud_SECOND_PANEL, hud_SECOND_BLANKS)
		frame_wait(0x8F894C)
	hud_digits_then_drawn()


## The pause redraw's BG map rows (90:93E4, the camera 90:94B0 -> 90:94D2 runs it through objpass.gd redraw_map)
## with the original's I/O order: the VRAM base dp $02 cleared by a fixed-source DMA, then 15 rows of map words from
## the zone grid through the tile table into the VRAM data port. VMAIN ($2115 := $80) is stored once before the rows,
## as the original does at 90:9451; objpass.gd's model stores it again before every row (the same value, so the
## picture does not change, but the recorded I/O stores differ). This override serves the entries of this folder
## only (their host is this file's class).
func redraw_map_rows() -> Array:
	port_store(0x902116, get16(0x0002), 2, 0x9093E4)
	port_store(0x904310, 0x1809, 2, 0x9093E4)
	port_store(0x904315, 0x0800, 2, 0x9093E4)
	port_store(0x904312, 0x8000, 2, 0x9093E4)
	port_store(0x904314, 0x80, 1, 0x9093E4)
	port_store(0x90420B, 0x02, 1, 0x9093E4)
	port_store(0x904202, get16(0x0047) | get16(GRID_WIDTH), 2, 0x9093E4)
	var column := get16(PROBE_X)
	put16(0x000A, w16(2 * w16(column + rd16(0x904216))))
	put16(0x000C, w16(((get16(0x0047) & 0x1F00) >> 3) + get16(0x0002)))
	put16(0x000C, get16(0x000C) | (column & 0x001F))
	var after_edge := w16((column & 0x001F) - 0x0020 + get16(0x0FAE))
	if below(after_edge, 0):
		after_edge = 0
	put16(0x0008, after_edge)
	put16(PROBE_X, w16(get16(0x0FAE) - get16(0x0008)))
	put16(0x0014, 0x000F)
	var rows_left := 0x000F
	port_store(0x002115, 0x80, 1, 0x909453)     # VMAIN once, before the rows (90:9451..9453)
	var last := [0, 0]
	while rows_left != 0:
		put16(SCRATCH, get16(PROBE_X))
		port_store(0x002116, get16(0x000C), 2, 0x909459)
		last = copy_map_words(get16(0x000A))
		if get16(0x0008) != 0:
			put16(SCRATCH, get16(0x0008))
			port_store(0x002116, get16(0x000C) & 0xFFE0, 2, 0x909459)
			last = copy_map_words(last[0])
		var next_row := get16(0x000C) + 0x0020
		put16(0x000C, (next_row & 0x03FF) | get16(0x0002))
		# the row stride add takes the carry out of the row-address add above
		put16(0x000A, w16(get16(0x000A) + get16(0x0F48) + (1 if next_row > 0xFFFF else 0)))
		rows_left = w16(get16(0x0014) - 1)
		put16(0x0014, rows_left)
	return last


## 90:94B0 - the pause camera on the target point and the redraw of both background maps (objpass.gd).
func pause_camera_redraw() -> void:
	pause_camera()


## 8F:B28F - release the object in Y: its pending link bits applied, its track released, its health cleared, then
## freed or put to sleep (objpass.gd release_object).
func release_vm_object(slot: int) -> void:
	release_object(slot & 0xFFFF)


## 90:83B1 - the object script's state step for the object in Y (objpass.gd handler_state).
func object_state_step(slot: int) -> void:
	handler_state(slot & 0xFFFF)


## 90:84AC - the object script's health check for the object in Y: no health left defeats it; with health and no
## pending damage its state word keeps only the idle bits.
func object_health_check(slot: int) -> void:
	if slot16(slot, OBJ_HEALTH_WORD) == 0:
		object_defeated(slot)
	elif slot16(slot, OBJ_PENDING_DAMAGE) == 0:
		put_slot16(slot, OBJ_STATE_WORD, slot16(slot, OBJ_STATE_WORD) & STATE_KEEP_ON_IDLE)
