## map_screen.gd — the map screen's per-frame pass, cluster C (mission port-212).
##
## One closed component under the pass root 90:983E, the routines the map screen runs once per frame while it is
## open: the palette gate with its zone-colour reload, the map-edit scheduler, the zone animation, the idle
## edit-script scanner, the camera shake, the three camera-effect arms, the followed camera and its mode
## dispatch, the row/column streaming of the visible map, and the edit application. Every head is a readable
## function named by what it does, its doc comment opening with the original's address.
##
## Where the map pass chain (engine/mappass/) already holds the readable model of a routine, this file's entry
## runs that model (the entries' doc comments name it); the arms that model stops on — the three camera-effect
## arms, the zone-colour reload behind the palette gate, the map-fade loop, and the edit-script step with the
## changed-cell scan — are written here from the original's disassembly, calling the readable callees they name
## (the ring's zone colours, the small pass's colour blend, the sprite system's palette upload, the flight
## helper's cache release). Callers call the readable callees: no body is inlined twice.
##
## Nothing here is wired into the engine's dispatch: the live playthrough keeps running the map pass through
## engine/mappass/ and the ring. These entries run over their own host for the recorded-call checks; the host
## extends the map pass chain itself, its camera-mode dispatch taking the plain scroll copy from the chain and
## the parallax modes through the map system's camera-mode entries (the same seam the ring's map step calls),
## and it answers the mode-refusal question the ring's helpers ask with "nothing is refused" — this host runs no
## mode blocks.
extends "res://engine/mappass/mappass.gd"

const Sys = preload("res://engine/mappass/system.gd")       # the camera-mode entries (the parallax copies)

const Ring = preload("res://engine/ring/ring.gd")            # 90:D043 zone_colours over this host
const Flight = preload("res://engine/flight/flight.gd")      # 80:8DB4 release_cache_range over this host
const Small = preload("res://engine/pass/small.gd")          # 90:D36F pass_blend over this host
const SpriteSystem = preload("res://engine/sprites/system.gd")   # 80:85FA upload_cgram_from_dp

const BANK_7E := 0x7E0000
const SHAKE_TABLE := 0x7E2110         # the line-scroll noise table the shake effect fills
const SHAKE_DESCRIPTOR := 0x7E14F0    # that table's descriptor cells
const FADE_COUNTER := 0x7E1510        # the map fade's current step
const FADE_TARGET := 0x7E1512         # the step it approaches
const FADE_RATE := 0x7E1514           # the step size
const FADE_SOURCE_TABLE := 0x90D464   # the fade's per-slot source pointers (banks two bytes on)
const FADE_TOWARD := 0x7E65D1         # the fade's per-slot target colours (banks two bytes on)
const FADE_DEST_TABLE := 0x90D484     # the fade's per-slot destination pointers
const SCRIPT_COMMAND := 0x02          # dp: the edit command word the scanner reads
const SCRIPT_SLOT_PARAM := 0x04       # dp: the slot parameter the changed-cell step takes
const SCRIPT_COLUMN := 0x46           # dp: the changed cell's column
const SCRIPT_ROW := 0x48              # dp: the changed cell's row
const SCRIPT_TILE := 0x12             # dp: the changed cell's first-background tile word
const SCRIPT_TILE_2 := 0x14           # dp: its second-background tile word
const SCRIPT_PARAM_LIST := 0x1004     # the slot parameters, one word per slot
const SCRIPT_COLUMN_LIST := 0x1034    # the slots' cell columns (low byte of each word)
const SCRIPT_ROW_LIST := 0x1035       # the slots' cell rows
const EDIT_CELL_RING_CURSOR := 0x7E1172
const FREE_A_PREV := 0x7E96AE         # the sprite cache's big-slot free rings (previous / next links)
const FREE_A_NEXT := 0x7E9730
const FREE_A_TAIL := 0x7E972E
const FREE_B_PREV := 0x7EAB7C         # the small-slot free rings
const FREE_B_NEXT := 0x7EABDE
const FREE_B_TAIL := 0x7EABDC


## The ring's zone-colours helper asks the mode block table whether a routine is refused; this host runs no mode
## blocks, so nothing is.
func mode_routine_refused(_address: int) -> bool:
	return false


# ---------------------------------------------------------------------------------------------------- the leaves

## 90:9FCE - pull the camera target toward a followed point (the entity's x in the accumulator, its y in the
## second index register): each axis moves only when the point leaves its dead zone, to the zone's near or far
## edge (the far edge's sum keeps the original's two wrap carries). The routine is the map pass chain's follow()
## (engine/mappass/camera.gd), named here by its address for the census.
func camera_target_pull(followed_x: int, followed_y: int) -> void:
	follow(followed_x, followed_y)


## 90:98AA - the camera shake's two offsets for this frame: when the shake is on, one random draw scaled into
## the x range and the generator's own state byte scaled into the y range (each through the hardware
## multiplier), each with the range's low edge subtracted. The routine is the map pass chain's shake_step()
## (engine/mappass/stream.gd; the draw is served through the host's generator seam), named here by its address.
func camera_shake_offsets() -> void:
	shake_step()


## 90:98FF - stream the visible map into the row and column buffers of both backgrounds: the scroll positions
## become cell coordinates, each background's window edges move, and the changed row (90:99A1) and column
## (90:9A00) cells stream into their buffers and the VRAM upload queue. The routine is the map pass chain's
## stream_background() (engine/mappass/stream.gd), named here by its address.
func stream_visible_map() -> void:
	stream_background()


## 90:99A1 - one changed row of the visible map into its buffer and the VRAM upload queue (the row's cell
## coordinate, the streaming window and the buffer in the dp cells the background streamer leaves). The routine
## is the map pass chain's stream_row() (engine/mappass/stream.gd), named here by its address.
func stream_row_cells() -> void:
	stream_row()


## 90:9A00 - one changed column of the visible map into its buffer and the VRAM upload queue (the column's cell
## coordinate, the streaming window and the buffer in the dp cells the background streamer leaves). The routine
## is the map pass chain's stream_column() (engine/mappass/stream.gd), named here by its address.
func stream_column_cells() -> void:
	stream_column()


## 90:9E98 - advance the followed camera: keep the previous target, take a pinned position or follow the boy or
## the dog into the dead zone, clamp the target to the camera box, approach it by the speed's whole pixels, and
## publish the shown scroll (with the shake offsets, clamped to the map) and the view edges. The routine is the
## map pass chain's camera_step() (engine/mappass/camera.gd), named here by its address.
func advance_followed_camera() -> void:
	camera_step()


## 90:A421 - the map-edit scheduler: age the pending edit slots' wait counters, start the due edit step of the
## newest slot (resolving its rectangle, grid pointer and bitstream through the readable setup step), and count
## the older slots' waits down. The routine is the map pass chain's edit_schedule() (engine/mappass/edits.gd),
## named here by its address.
func schedule_map_edits() -> void:
	edit_schedule()


# ------------------------------------------------------------------------------------------------- the fresh arms

## 80:8E51 - the camera-effect arm that empties the sprite cache's two free rings back to their reset order: in
## each ring (the big slots' previous links from $96AE with their next links from $9730, then the small slots'
## from $AB7C with $ABDE), every slot whose previous link points at itself is pushed to the ring's head, walking
## from the last slot down. Reached only with the camera effect's top bit set; no fixed session enters it.
func release_free_sprite_rings() -> void:
	var slot := 0x7F
	while slot >= 0:
		if rd8(FREE_A_PREV + slot) == slot:
			var head := rd8(FREE_A_TAIL)
			put8(FREE_A_PREV + slot, head)
			put8(FREE_A_NEXT + head, slot)
			put8(FREE_A_NEXT + slot, 0x80)
			put8(FREE_A_TAIL, slot)
		slot -= 1
	slot = 0x5F
	while slot >= 0:
		if rd8(FREE_B_PREV + slot) == slot:
			var head := rd8(FREE_B_TAIL)
			put8(FREE_B_PREV + slot, head)
			put8(FREE_B_NEXT + head, slot)
			put8(FREE_B_NEXT + slot, 0x60)
			put8(FREE_B_TAIL, slot)
		slot -= 1


## 91:BCB3 - the camera-effect arm that runs the screen shake's line-scroll noise: the sprite cache entries of
## the VRAM range $67F0..$67FF are released (the readable cache-range release over this host), then the drawn
## random words fill the line-scroll table at $7E:2110 (one word every four bytes, sixty-four of them), and the
## table's descriptor cells take the table address, a line count of seven on both counters, a zero and a $FFFF
## end marker. Reached only with a camera effect of exactly one; no fixed session enters it.
func shake_line_scroll_noise() -> void:
	Flight.new(self).release_cache_range(0x67F0, 0x67FF)
	var at := 0
	while at < 0x100:
		put16(SHAKE_TABLE + at, draw_value(0x91BCCA))
		at += 4
	put16(SHAKE_DESCRIPTOR + 14, 0xFFFF)
	put16(SHAKE_DESCRIPTOR + 6, 7)
	put16(SHAKE_DESCRIPTOR + 8, 7)
	put16(SHAKE_DESCRIPTOR + 0, 0x2110)
	put16(SHAKE_DESCRIPTOR + 10, 0)


## 91:BCF4 - the camera-effect arm that advances the shake's line-scroll table one step: the table is rebuilt by
## its five sub-steps, then the descriptor's high bit flips, and while the table's first word still matches the
## first background's horizontal scroll the last two line words rotate in from the scroll positions. The five
## sub-steps (91:BD31, 91:BE45, 91:BFA9, 91:C00E, 91:C04A) are routines of their own outside this component and
## are not brought back, so this entry stops by name; reached only with a camera effect above one, which no
## fixed session enters.
func advance_shake_line_table() -> void:
	stop("91:BCFA: the shake line table's five steps (91:BD31..91:C04A) are not brought back")


## 90:A73E - the edit-script step for one changed cell: the map grid cell the slot's parameter names has its
## link word replaced by the command word the scanner read, and each background's tile word at the command's
## own grid cell is compared with the one the old link named — a changed tile whose column and row lie inside
## that background's visible window is appended to the VRAM edit ring (the tile word's bytes swapped and
## shifted into place, the second background's word with its layer bit), the ring cursor advancing and wrapping
## at $80.
func apply_script_cell_change() -> void:
	var cell := rd16(SCRIPT_SLOT_PARAM)
	var command := rd16(SCRIPT_COMMAND)
	var link := rd16(MAP_GRID + cell)
	var previous := rd16(MAP_GRID + link)
	var previous_2 := rd16(MAP_GRID + link + 2)
	put16(MAP_GRID + cell, command)
	_append_changed_cell(rd16(MAP_GRID + command), previous, SCRIPT_TILE, 0x0F92, 0x0F94, 0x0F8E, 0x0F90, 0)
	_append_changed_cell(rd16(MAP_GRID + command + 2), previous_2, SCRIPT_TILE_2, 0x0F9A, 0x0F9C, 0x0F96,
		0x0F98, 0x0400)


## One background's half of the changed-cell scan: a tile word that differs from the remembered one, with its
## column and row inside the background's visible window, goes to the VRAM ring (its bytes swapped and shifted
## right three, the layer bit added, then the column's low bits merged back) and the cell ring, and the ring
## cursor moves two on, wrapping to zero at $80.
func _append_changed_cell(tile: int, remembered: int, tile_cell: int, col_low: int, col_high: int,
		row_low: int, row_high: int, layer_bit: int) -> void:
	if tile == remembered:
		return
	put16(tile_cell, tile)
	var column := rd16(SCRIPT_COLUMN)
	if column < rd16(col_low) or column >= rd16(col_high):
		return
	var row := rd16(SCRIPT_ROW)
	if row < rd16(row_low) or row >= rd16(row_high):
		return
	var word := (((tile >> 8) | ((tile & 0xFF) << 8)) >> 3 & 0x03E0) | layer_bit
	word = ((word ^ column) & 0xFFE0) ^ column
	var cursor := rd16(EDIT_CELL_RING_CURSOR)
	put16(EDIT_VRAM_RING + cursor, word)
	put16(EDIT_CELL_RING + cursor, tile)
	cursor = wrap16(cursor + 2)
	if cursor == 0x80:
		cursor = 0
	put16(EDIT_CELL_RING_CURSOR, cursor)


# ---------------------------------------------------------------------------------------------- the gated routines

## 90:A6F4 - the idle map-edit script scanner: from the slot cursor at $0FD2 it visits four slots; a slot with a
## pending script (its byte offset in $0FD4) reads its next command word through the script pointer (dp $8B),
## clears itself when the command is zero, and otherwise hands the command, the slot's parameter and its cell
## coordinates to the changed-cell step 90:A73E before the byte offset advances past the command; the cursor
## wraps to zero when it reaches $30. The sessions keep every slot empty, so the recorded calls walk the cursor
## only; the pending-slot arm is written for the closed component.
func scan_edit_scripts() -> void:
	var slot := rd16(EDIT_SCRIPT_INDEX)
	put16(SCRIPT_REMAINING, 4)
	while true:
		var pending := rd16(EDIT_SCRIPT_SLOTS + slot)
		if pending != 0:
			var command := rd16((pointer24(EDIT_LIST_PTR) + pending) & 0xFFFFFF)
			if command == 0:
				put16(EDIT_SCRIPT_SLOTS + slot, 0)
			else:
				put16(SCRIPT_COMMAND, command)
				put16(EDIT_SCRIPT_SLOTS + slot, wrap16(pending + 2))
				put16(SCRIPT_SLOT_PARAM, rd16(SCRIPT_PARAM_LIST + slot))
				put16(SCRIPT_COLUMN, rd8(SCRIPT_COLUMN_LIST + slot))
				put16(SCRIPT_ROW, rd8(SCRIPT_ROW_LIST + slot))
				apply_script_cell_change()
		slot = wrap16(slot + 2)
		var remaining := wrap16(rd16(SCRIPT_REMAINING) - 1)
		put16(SCRIPT_REMAINING, remaining)
		if remaining == 0:
			break
	if slot == 0x30:
		slot = 0
	put16(EDIT_SCRIPT_INDEX, slot)


## 90:CBB8 - the map screen's palette gate: when the zone's palette generation moved on from the loaded one, the
## zone's colour records are reloaded into the staging buffer and queued for CGRAM (the ring's readable zone
## colours over this host); then the colour cycles age (the chain's readable colour_cycles), and the map fade
## gate (90:D4A4) runs. The reload arm is the one the zone sessions' mash recordings take.
func map_palette_gate() -> void:
	if rd16(PALETTE_GENERATION) != rd16(PALETTE_LOADED):
		Ring.new(self).zone_colours()
	colour_cycles()
	map_fade_gate()


## 90:D4A4 - the map fade gate: with the fade off it returns at once. With the fade on, seven colour blends run
## (each slot's source and destination pointers from the tables at $90:D464/$90:D484, its target colours from
## $7E:65D1, the current fade step as the weight over sixteen colours — the readable colour blend over this
## host), the fade step approaches its target by the rate and clears the enable bit when it arrives, and the
## staged colours at $7E:6611 are queued for CGRAM (the sprite system's readable palette upload). The sessions
## never enter the fade arm; it is written for the closed component.
func map_fade_gate() -> void:
	if rd16(FADE_ENABLE) & 1 == 0:
		return
	var at := 4
	while at != 0x20:
		var source := (rom16(FADE_SOURCE_TABLE + at + 2) << 16) | rom16(FADE_SOURCE_TABLE + at)
		var toward := (rd16(FADE_TOWARD + at + 2) << 16) | rd16(FADE_TOWARD + at)
		var out := (rom16(FADE_DEST_TABLE + at + 2) << 16) | rom16(FADE_DEST_TABLE + at)
		put16(0x26, rom16(FADE_SOURCE_TABLE + at))
		put16(0x28, rom16(FADE_SOURCE_TABLE + at + 2))
		put16(0x2A, rd16(FADE_TOWARD + at))
		put16(0x2C, rd16(FADE_TOWARD + at + 2))
		put16(0x2E, rom16(FADE_DEST_TABLE + at))
		put16(0x30, rom16(FADE_DEST_TABLE + at + 2))
		var weight := rd16(FADE_COUNTER)
		put16(0x12, weight)
		put16(0x14, 0x10)
		Small.pass_blend(self, 0x10, weight, source, toward, out)
		at += 4
	var fade := rd16(FADE_COUNTER)
	if fade == rd16(FADE_TARGET):
		put16(FADE_ENABLE, rd16(FADE_ENABLE) & 0xFFFE)
	elif fade < rd16(FADE_TARGET):
		put16(FADE_COUNTER, wrap16(fade + rd16(FADE_RATE)))
	else:
		put16(FADE_COUNTER, wrap16(fade - rd16(FADE_RATE)))
	put16(0x26, 0x6611)
	put16(0x28, 0x007E)
	put16(0x2E, 0x0010)
	SpriteSystem.run(self, 0x8085FA, 0, 0x00E0)


# ---------------------------------------------------------------------------------------------------------- the root

## 90:983E - the map screen's per-frame pass: the palette gate (90:CBB8), the edit scheduler (90:A421), the zone
## animation, the edit-script scanner (90:A6F4) and the camera shake (90:98AA) first; a nonzero camera effect
## ($7E:23C9) then takes one of its three arms (the top bit empties the sprite cache's free rings through
## 80:8E51, an effect of one runs the shake noise through 91:BCB3 and reloads the effect cell with two, anything
## above advances the shake's line table through 91:BCF4) and every arm continues into the followed camera
## (90:9E98); the camera's mode word dispatches through the table at $90:8E6D (the plain scroll copy, or the
## parallax copies the mode class brings back), the visible map streams (90:98FF), and the edits apply. The zone
## animation and the edit application run the chain's readable models; the rest are this folder's entries.
func map_screen_frame() -> void:
	map_palette_gate()
	schedule_map_edits()
	zone_animation_step()
	scan_edit_scripts()
	camera_shake_offsets()
	var effect := rd16(CAMERA_EFFECT)
	if effect != 0:
		if effect & 0x8000:
			put16(CAMERA_EFFECT, 0)
			release_free_sprite_rings()
		elif wrap16(effect - 1) == 0:
			put16(CAMERA_EFFECT, 2)
			shake_line_scroll_noise()
		else:
			advance_shake_line_table()
	advance_followed_camera()
	var target := rom16(CAMERA_MODE_TABLE + wrap16(rd16(CAMERA_MODE) << 1))
	match target:
		0x9A9D:
			scroll_copy()
		0x9B7A, 0x9B93:
			Sys.run(self, 0x900000 | target)
		_:
			stop("90:9889 (the camera mode 90:%04X) is not brought back" % target)
			return
	stream_visible_map()
	edit_apply()
