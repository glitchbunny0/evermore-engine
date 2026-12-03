## hud.gd — the status bar (the HUD routine 8F:8979) as readable logic over the pass host (mission port-067; the
## block form of port-041 is kept as the reference under checks/reference/pass/hud.gd). Per frame the bar hides or
## shows the two character panels, draws itself once when it appears (8F:87D4: blank the map buffer, upload it,
## draw the panel frames), clears itself when it goes away, and redraws each present character's charge gauge
## (8F:8A48: the percent number, the full-charge countdown, the higher charge levels' segment pictures). Uploads go
## through the VRAM queue 80:8650. Game state keeps the original WRAM layout (cells by address, named below); ROM
## tables are read from the gated image at their addresses. The frame wait 80:858C and the sound senders stay named
## events; the status digits 8F:911A run in anim.gd. The register world appears only in the `# seam` functions: the
## entries other files call and the block contract text_hosts.gd runs its own block table on (README-hud.md).
extends "res://engine/objpass/objpass.gd"

## The frame wait 80:858C (inside the first HUD frame 8F:87D4): a named event; the interrupt cells of that
## frame come from the recording after the call (the check's inputs by name).
func frame_wait(site: int) -> void:
	events.append(["frame_wait", "%06X" % site])
	if has_method("interrupt_point"):              # the shared contract's frame-wait interrupt point (port-044)
		call("interrupt_point", "wait", int(get("waits")))
		set("waits", int(get("waits")) + 1)


# ------------------------------------------------------------------------------------------------ WRAM and ROM
const hud_FLAGS := 0x0B29                # the bar's state bits
const hud_SHOWN := 0x0001                #   the bar is on
const hud_DRAWN := 0x0002                #   the bar has been drawn (cleared to redraw it)
const hud_FIRST_HIDDEN := 0x0004         #   the first character's panel is hidden
const hud_SECOND_HIDDEN := 0x0008        #   the second character's panel is hidden
const hud_PARTY := 0x2261                # party bits: a character not in the party
const hud_FIRST_ABSENT := 0x0002
const hud_SECOND_ABSENT := 0x0001
const hud_FIRST_SLOT := 0x0F40           # the first character's object (0: none)
const hud_SECOND_SLOT := 0x0F42          # the second character's object
const hud_FIRST_CHARACTER := 0x4E89      # the first character's object handle
const hud_FIRST_PANEL := 0x051D          # a panel's tile column in the bar
const hud_SECOND_PANEL := 0x0561
const hud_FIRST_PANEL_SHOWN := 0x0003
const hud_SECOND_PANEL_SHOWN := 0x0013
const hud_PANEL_PARKED := 0x000B
const hud_FIRST_NUMBER := 0x0525         # the panels' number tiles (bank 0)
const hud_SECOND_NUMBER := 0x0569
const hud_FIRST_BLANKS := 0x3A3E         # a panel's eight blank tiles under the frame
const hud_SECOND_BLANKS := 0x3A7E

# the transfer request (direct page) the VRAM queue reads
const hud_SOURCE := 0x26                 # source address (word)
const hud_SOURCE_BANK := 0x28
const hud_VRAM := 0x2E                   # VRAM word address
const hud_SIZE := 0x12                   # the queued byte count
# the VRAM queue 80:8650
const hud_DMA_NOW := 0x0106              # bit 7: transfer at once
const hud_QUEUE_HEAD := 0x013D           # the next free entry (8 bytes each, a 512-byte ring)
const hud_QUEUE := 0x013F                # entry: +0 the valid mark, +1 source, +3 bank, +4 VRAM, +6 size
const hud_DMA_BUSY := 0x0F3C
# the map rectangle (direct page) of the map fill 8C:B3AD
const hud_RECT_X := 0x02
const hud_RECT_Y := 0x04
const hud_RECT_WIDTH := 0x06
const hud_RECT_HEIGHT := 0x08
const hud_RECT_INDEX := 0x0A
const hud_MAP_BUFFER := 0xC800           # the bar's map buffer $7F:C800 (rows of 32 tiles)
const hud_MAP_VRAM := 0x0800
const hud_MAP_BYTES := 0x0700
const hud_BLANK_MAP_TILE := 0x23FF
# the gauge 8F:8A48 (direct page scratch and object fields)
const hud_GAUGE_SLOT := 0x4C
const hud_WARNED_HP := 0x70              # the hit points the low-health warning last finished at
const hud_WARN_TICKS := 0x6E             # low byte: frames since the last beep pair; high nibble: pairs
const hud_HP_SEEN := 0x1A
const hud_DIGITS := 0x02                 # the decimal digits of 80:870C (one byte each, $FF ends them)
const hud_FILL := 0x02                   # a partial level's fill (0..255)
const hud_SEGMENTS := 0x42               # full segments still to draw
const hud_BEEP_COUNTER := 0x0A           # the pointer to the charge-beep counter
const hud_OBJ_HP := 0x2A
const hud_OBJ_CHARGE := 0x2E
const hud_OBJ_STATS := 0x60
const hud_OBJ_GAUGE := 0x8E              # the object's gauge record: +4 the tile buffer, +6 its VRAM address
const hud_STATS_MAX_HP := 0x0F
const hud_FIRST_COUNTDOWN := 0x0B4D      # frames the full-charge 100 stays up
const hud_SECOND_COUNTDOWN := 0x0B4F
const hud_CHARGE_FOCUS := 0x0F44         # the object whose charge beeps
const hud_FIRST_BEEPS := 0x0B11          # charge-beep frame counters (the second character's at +2)
const hud_CHARGE_FULL := 0x0400          # charge level boundaries
const hud_CHARGE_LEVEL3 := 0x0800
const hud_CHARGE_LEVEL4 := 0x0C00
const hud_CHARGE_TOP := 0x1000
const hud_LOW_HP := 0x0032
# ROM
const hud_PANEL_TILES := 0x8F8000        # the panel frame: three rows of 20 bytes
const hud_SEGMENT_TABLES := [0x8F90DA, 0x8F90EA, 0x8F90FA, 0x8F910A]   # a partial segment's tile words by fill
const hud_WARN_SOUND := 0x8C87C0         # the sound arguments of the low-health and charge beeps
const hud_CHARGE_SOUND := 0x8C87C4
const hud_SOUND_SENDER := 0x8C84F1
# tiles
const hud_GAUGE_EDGE := 0x2BE9
const hud_GAUGE_LEFT := 0x2BF6
const hud_GAUGE_RIGHT := 0x2BF7
const hud_BLANK_TILE := 0x2BFF
const hud_DIGIT_TILE := 0x03EC
const hud_DIGIT_PALETTE := 0x2800
const hud_FULL_NUMBER := 100

# the charge level pictures (8F:8BD3 .. 8F:9091): a 64-byte tile record written as runs of one word over a list
# of record offsets, in the original's order
const hud_EMPTY_ROW := [0x00, 0x02, 0x0C, 0x0E, 0x10, 0x12, 0x1C, 0x1E, 0x20, 0x22, 0x2C, 0x2E, 0x30, 0x32, 0x3C, 0x3E]
const hud_EDGE_ROW := [0x00, 0x0E, 0x10, 0x1E, 0x20, 0x2E, 0x30, 0x3E]
const hud_NEXT_ROW := [0x02, 0x0C, 0x12, 0x1C, 0x22, 0x2C, 0x32, 0x3C]
const hud_PICTURES := {
	"level3_full": [[0x0000, hud_EMPTY_ROW], [0xFF00, [0x04, 0x0A, 0x14, 0x1A, 0x24, 0x2A, 0x34, 0x3A]],
			[0xFFFF, [0x06, 0x08, 0x16, 0x18, 0x26, 0x28, 0x36, 0x38]]],
	"level4_full": [[0x0000, hud_EDGE_ROW], [0xFF00, hud_NEXT_ROW],
			[0xFFFF, [0x04, 0x06, 0x08, 0x0A, 0x14, 0x16, 0x18, 0x1A, 0x24, 0x26, 0x28, 0x2A, 0x34, 0x3A, 0x38, 0x36]]],
	"top_full": [[0x0000, hud_EMPTY_ROW], [0xFF00, hud_EDGE_ROW],
			[0xFFFF, [0x02, 0x04, 0x06, 0x08, 0x0A, 0x0C, 0x12, 0x14, 0x16, 0x18, 0x1A, 0x1C, 0x22, 0x24, 0x26, 0x28,
			0x2A, 0x2C, 0x32, 0x34, 0x36, 0x38, 0x3A, 0x3C]]],
	"level3_partial": [[0x0000, [0x00, 0x02, 0x04, 0x06, 0x08, 0x0A, 0x0C, 0x0E, 0x10, 0x12, 0x14, 0x16, 0x18, 0x1A,
			0x1C, 0x1E, 0x20, 0x22, 0x24, 0x26, 0x28, 0x2A, 0x2C, 0x2E, 0x30, 0x32, 0x34, 0x36, 0x38, 0x3A, 0x3C, 0x3E]]],
	"level4_partial": [[0x0000, hud_EMPTY_ROW], [0xFF00, [0x04, 0x0A, 0x14, 0x1A, 0x24, 0x2A, 0x34, 0x3A]],
			[0xFFFF, [0x06, 0x08, 0x16, 0x18, 0x26, 0x28, 0x36, 0x38]]],
	"top_partial": [[0xFF00, [0x00, 0x0E, 0x10, 0x1E, 0x20, 0x2E, 0x30, 0x3E, 0x02, 0x0C, 0x12, 0x1C, 0x22, 0x2C, 0x32,
			0x3C]], [0xFFFF, [0x04, 0x06, 0x08, 0x0A, 0x14, 0x16, 0x18, 0x1A, 0x24, 0x26, 0x28, 0x2A, 0x34, 0x36, 0x38,
			0x3A]]],
}
# a partial level: the words of one full segment (16 bytes on, one record row per full segment) and the last
# segment's words from the segment tables (table index, record offsets)
const hud_SEGMENT_FULL := {
	"level3_partial": [[0xFF00, [0x04, 0x0A]], [0x00FF, [0x06, 0x08]]],
	"level4_partial": [[0xFF00, [0x02, 0x0C]], [0x00FF, [0x04, 0x06, 0x08, 0x0A]]],
	"top_partial": [[0xFF00, [0x00, 0x0E]], [0x00FF, [0x02, 0x04, 0x06, 0x08, 0x0A, 0x0C]]],
}
const hud_SEGMENT_LAST := {
	"level3_partial": [[0, [0x04, 0x0A]], [1, [0x06, 0x08]]],
	"level4_partial": [[0, [0x02, 0x0C]], [2, [0x04, 0x0A]], [3, [0x06, 0x08]]],
	"top_partial": [[0, [0x00, 0x0E]], [2, [0x02, 0x0C]], [3, [0x04, 0x06, 0x08, 0x0A]]],
}
# the charge beep of a partial level: its frame limit and its sound sites
const hud_CHARGE_BEEP := {"level3_partial": [0x0014, 0x8F8C8F, 0x8F8C9B], "level4_partial": [0x000E, 0x8F8E1D, 0x8F8E29]}

# routines no recording runs (receipts port-067 cov/): their block form is under checks/reference/setaside/pass/
const hud_SET_ASIDE := {0x80858C: "wait_for_frame", 0x8F911A: "status_digits"}


# ------------------------------------------------------------------------------------------------ the HUD 8F:8979
## One frame of the status bar.
func hud_status_bar() -> void:
	var flags := get16(hud_FLAGS)
	if flags & hud_SHOWN == 0:
		if flags & hud_DRAWN != 0:
			hud_clear_bits(hud_DRAWN)
			hud_blank_bar()
		return
	# the original pairs one character's party and hidden bits with the other character's column here
	hud_place_panel(hud_FIRST_ABSENT, hud_FIRST_HIDDEN, hud_SECOND_PANEL, hud_SECOND_PANEL_SHOWN)
	hud_place_panel(hud_SECOND_ABSENT, hud_SECOND_HIDDEN, hud_FIRST_PANEL, hud_FIRST_PANEL_SHOWN)
	if not hud_set_bits(hud_DRAWN):
		hud_first_frame()
	for pair in [[hud_FIRST_SLOT, hud_FIRST_ABSENT], [hud_SECOND_SLOT, hud_SECOND_ABSENT]]:
		var slot := get16(pair[0])
		if slot != 0 and get16(hud_PARTY) & int(pair[1]) == 0:
			hud_draw_gauge(slot)


## A panel follows the party: absent -> hidden and parked, present -> at its shown column. A change of either kind
## makes the whole bar redraw (the drawn bit goes).
func hud_place_panel(absent_bit: int, hidden_bit: int, column_cell: int, shown_column: int) -> void:
	if get16(hud_PARTY) & absent_bit != 0:
		if not hud_set_bits(hidden_bit):
			put16(column_cell, hud_PANEL_PARKED)
			hud_clear_bits(hud_DRAWN)
	else:
		put16(column_cell, shown_column)
		if hud_clear_bits(hidden_bit):
			hud_clear_bits(hud_DRAWN)


## Set or clear bits of the flags word; returns whether any of them was set before.
func hud_set_bits(bits: int) -> bool:
	var old := get16(hud_FLAGS)
	put16(hud_FLAGS, old | bits)
	return old & bits != 0

func hud_clear_bits(bits: int) -> bool:
	var old := get16(hud_FLAGS)
	put16(hud_FLAGS, old & ~bits & 0xFFFF)
	return old & bits != 0


## The bar went away (8F:8A20): blank its map rectangle and upload the buffer.
func hud_blank_bar() -> void:
	hud_fill_map_rect(3, 0x18, 0x1C, 4, hud_BLANK_MAP_TILE, 0x8F)
	hud_upload_map()


# ------------------------------------------------------------------------------------------------ first frame 8F:87D4
## The frame the bar appears: blank and upload the map, then draw each present, shown character's panel frame and
## wait a frame after it; then the status digits (anim.gd 8F:911A) of each shown character.
func hud_first_frame() -> void:
	hud_fill_map_rect(3, 0x18, 0x1C, 4, hud_BLANK_MAP_TILE, 0x8F)
	hud_upload_map()
	if hud_panel_visible(hud_FIRST_SLOT, hud_FIRST_ABSENT, hud_FIRST_HIDDEN):
		hud_draw_panel_frame(hud_FIRST_PANEL, hud_FIRST_BLANKS)
		frame_wait(0x8F889E)
	if hud_panel_visible(hud_SECOND_SLOT, hud_SECOND_ABSENT, hud_SECOND_HIDDEN):
		hud_draw_panel_frame(hud_SECOND_PANEL, hud_SECOND_BLANKS)
		frame_wait(0x8F894C)
	for panel in [[hud_FIRST_HIDDEN, hud_FIRST_SLOT], [hud_SECOND_HIDDEN, hud_SECOND_SLOT]]:
		if get16(hud_FLAGS) & int(panel[0]) == 0:
			var slot := get16(panel[1])
			if slot != 0:
				hud_status_digits(slot)
	hud_set_bits(hud_DRAWN)


func hud_panel_visible(slot_cell: int, absent_bit: int, hidden_bit: int) -> bool:
	return get16(slot_cell) != 0 and get16(hud_PARTY) & absent_bit == 0 and get16(hud_FLAGS) & hidden_bit == 0


## A panel's frame: the three 20-byte tile rows from ROM and eight blank tiles under them.
func hud_draw_panel_frame(column_cell: int, blanks: int) -> void:
	for row in 3:
		hud_request_upload(get16(column_cell) + 0x0B20 + 0x20 * row, hud_PANEL_TILES + 0x14 * row, 0x14)
	for i in 8:
		put16(blanks + 2 * i, hud_BLANK_TILE)
	hud_request_upload(get16(column_cell) + 0x0B41, 0x7E0000 | blanks, 0x10)


# ------------------------------------------------------------------------------------------------ uploads
## A transfer request in the direct page (VRAM address, then source word and bank) handed to the VRAM queue.
func hud_request_upload(vram: int, source: int, size: int) -> void:
	put16(hud_VRAM, w16(vram))
	put16(hud_SOURCE, source & 0xFFFF)
	put16(hud_SOURCE_BANK, source >> 16)
	hud_queue_vram(size)


## port-150: the text NMI split's native steps (a recorded input on the tape clock, the runner's ring sets it): the
## point BEFORE each enqueue's queue-end store, each glyph-draw tile-buffer store and each window-fill tile DMA is
## an interrupt point the frame's NMI can come at (the tape's text_nmi_splits column says which); the runner counts
## the step after its point.
var split_steps := false


func hud_split_step(kind: String) -> void:
	if has_method("interrupt_point"):
		call("interrupt_point", kind, 0)


## 80:8650: queue the direct-page request for the next frame's upload, or transfer it at once.
func hud_queue_vram(size: int) -> void:
	if get8(hud_DMA_NOW) & 0x80 != 0:
		hud_upload_now(size)
		return
	put16(hud_SIZE, size)
	var entry := get16(hud_QUEUE_HEAD)
	put8(hud_QUEUE + entry, 0x80)
	put8(hud_QUEUE + entry + 3, get8(hud_SOURCE_BANK))
	put16(hud_QUEUE + entry + 1, get16(hud_SOURCE))
	put16(hud_QUEUE + entry + 4, get16(hud_VRAM))
	put16(hud_QUEUE + entry + 6, get16(hud_SIZE))
	if split_steps:
		hud_split_step("split_enqueue")        # before the queue end moves
	put16(hud_QUEUE_HEAD, (entry + 8) & 0x01FF)


## 80:8657: DMA channel 1 to the VRAM data port now (bank $80 ports).
func hud_upload_now(size: int) -> void:
	if has_meta("name_upload"):            # port-099: the name screen's upload log (runner out.name.uploads)
		get_meta("name_upload").call("vram_now", (get8(hud_SOURCE_BANK) << 16) | get16(hud_SOURCE), get16(hud_VRAM), size)
	put8(hud_DMA_BUSY, get8(hud_DMA_BUSY) + 1)
	port_store(0x802115, 0x80, 1, 0x808657)
	port_store(0x804315, size, 2, 0x808657)
	port_store(0x802116, get16(hud_VRAM), 2, 0x808657)
	port_store(0x804312, get16(hud_SOURCE), 2, 0x808657)
	port_store(0x804314, get8(hud_SOURCE_BANK), 1, 0x808657)
	port_store(0x804310, 0x1801, 2, 0x808657)
	port_store(0x80420B, 0x02, 1, 0x808657)
	put8(hud_DMA_BUSY, get8(hud_DMA_BUSY) - 1)


## 8C:B3AD: fill a rectangle of the map buffer with one tile word. The PPU multiplier ($211B x $211C = tile x 1)
## repeats the tile on $2134/$2135; per row a B-bus DMA (channel 1) copies it into the row. Ports in the caller's
## bank.
func hud_fill_map_rect(x: int, y: int, width: int, height: int, tile: int, bank: int) -> void:
	put16(hud_RECT_X, x)
	put16(hud_RECT_Y, y)
	put16(hud_RECT_WIDTH, width)
	put16(hud_RECT_HEIGHT, height)
	var ports := bank << 16
	port_store(ports | 0x211B, tile & 0xFF, 1, 0x8CB3C3)
	port_store(ports | 0x211B, tile >> 8, 1, 0x8CB3C3)
	port_store(ports | 0x211C, 0x01, 1, 0x8CB3C3)
	var rows := get16(hud_RECT_HEIGHT)
	port_store(ports | 0x4202, get16(hud_RECT_Y) | 0x2000, 2, 0x8CB3C3)       # the row x 32 on the multiplier
	put16(hud_RECT_INDEX, w16(get16(hud_RECT_X) + rd16(ports | 0x4216)))
	var target := w16(w16(get16(hud_RECT_INDEX) << 1) + hud_MAP_BUFFER)
	for row in hud_loop_count(rows):
		port_store(ports | 0x4312, target, 2, 0x8CB3EB)
		port_store(ports | 0x4315, w16(get16(hud_RECT_WIDTH) << 1), 2, 0x8CB3EB)
		port_store(ports | 0x4314, 0x7F, 1, 0x8CB3EB)
		port_store(ports | 0x4310, 0x81, 1, 0x8CB3EB)
		port_store(ports | 0x4311, 0x34, 1, 0x8CB3EB)
		port_store(ports | 0x420B, 0x02, 1, 0x8CB3EB)
		target = w16(target + 0x40)


## A count-down loop that tests after the step: a count of 0 runs 65536 times.
static func hud_loop_count(count: int) -> int:
	return count if count != 0 else 0x10000


## 8C:B397: queue the whole map buffer ($7F:C800, 1792 bytes) to VRAM $0800.
func hud_upload_map() -> void:
	put16(hud_SOURCE, hud_MAP_BUFFER)
	put16(hud_SOURCE_BANK, 0x7F)
	put16(hud_VRAM, hud_MAP_VRAM)
	hud_queue_vram(hud_MAP_BYTES)


# ------------------------------------------------------------------------------------------------ the gauge 8F:8A48
## A character's gauge: the low-health warning (first character), the gauge frame, then by charge: the percent
## number (below full), the full-charge countdown showing 100 (full), a level picture (above full); the number
## cases upload the gauge buffer to the panel.
func hud_draw_gauge(slot: int) -> void:
	put16(hud_GAUGE_SLOT, slot)
	if slot == hud_FIRST_CHARACTER:
		hud_low_health_warning(slot)
	var record := get16(slot + hud_OBJ_GAUGE)
	var buffer := get16(record + 4)
	for offset in [0x00, 0x04, 0x06, 0x08, 0x0E]:
		put16(buffer + offset, hud_GAUGE_EDGE)
	put16(buffer + 0x02, hud_GAUGE_LEFT)
	put16(buffer + 0x0C, hud_GAUGE_RIGHT)
	var charge := get16(slot + hud_OBJ_CHARGE)
	if charge == hud_CHARGE_FULL:
		var countdown := hud_FIRST_COUNTDOWN if slot == hud_FIRST_CHARACTER else hud_SECOND_COUNTDOWN
		var left := w16(get16(countdown) - 1)
		if left & 0x8000 != 0:
			for i in 8:
				put16(buffer + 2 * i, hud_BLANK_TILE)
		else:
			put16(countdown, left)
			if left != 0x000E:
				return
			hud_draw_number(buffer, hud_FULL_NUMBER)
	elif below(charge, hud_CHARGE_FULL):
		port_store(0x004202, (charge >> 2) | 0x6400, 2, 0x8F8AEC)       # charge / 4 x 100 on the multiplier
		var percent := (rd16(0x004216) & 0xFF00) >> 8
		if percent == 0:
			put16(hud_FIRST_COUNTDOWN if get16(hud_GAUGE_SLOT) == hud_FIRST_CHARACTER else hud_SECOND_COUNTDOWN, 0x000F)
		hud_draw_number(buffer, percent)
	else:
		hud_draw_level(slot, charge)
		return
	hud_queue_number(buffer)


## The low-health beep (8F:8A55): while the first character's hit points are at most 50 and at most a quarter of
## the maximum, and differ from the value the warning last finished at: every 18th frame a beep pair; after the
## fifth pair the warning rests at this value.
func hud_low_health_warning(slot: int) -> void:
	if get16(hud_WARNED_HP) == get16(slot + hud_OBJ_HP):
		return
	var hp := get16(slot + hud_OBJ_HP)
	put16(hud_HP_SEEN, hp)
	if hp > hud_LOW_HP:
		return
	var quarter := get16(get16(slot + hud_OBJ_STATS) + hud_STATS_MAX_HP) >> 2
	if quarter < get16(hud_HP_SEEN):
		return
	var ticks := w16(get16(hud_WARN_TICKS) + 1)
	put16(hud_WARN_TICKS, ticks)
	if ticks & 0xFF < 0x12:
		return
	hud_send_sound(0x8F8A8D, 0x0030, 0x0000)
	hud_send_sound(0x8F8A99, 0x0004, rom16(hud_WARN_SOUND))
	var pairs := (get16(hud_WARN_TICKS) + 0x0100) & 0x0F00
	put16(hud_WARN_TICKS, pairs)
	if pairs == 0x0500:
		put16(hud_WARNED_HP, get16(slot + hud_OBJ_HP))
		put16(hud_WARN_TICKS, 0)


## The number tiles (8F:8B61): up to three digits, right-aligned ending at +$0A of the gauge buffer.
func hud_draw_number(buffer: int, value: int) -> void:
	var count := hud_decimal_digits(value)
	for k in 3:
		var index := count - 1 - k
		if index < 0:
			break
		put16(buffer + 0x0A - 2 * k, ((get16(hud_DIGITS + index) & 0xFF) + hud_DIGIT_TILE) | hud_DIGIT_PALETTE)


## 8F:8B9B: queue the gauge buffer (16 bytes, bank $7E) to the gauge's panel.
func hud_queue_number(buffer: int) -> void:
	put16(hud_SOURCE_BANK, 0x7E)
	put16(hud_SOURCE, buffer)
	var column := hud_FIRST_PANEL if get16(hud_GAUGE_SLOT) == hud_FIRST_CHARACTER else hud_SECOND_PANEL
	put16(hud_VRAM, w16(get16(column) + 0x0B41))
	hud_queue_vram(0x10)


## 80:870C: the decimal digits of a word into the direct page (most significant first, $FF after the last), by
## the hardware divider; returns the digit count.
func hud_decimal_digits(value: int) -> int:
	var count := 1
	for limit in [10, 100, 1000, 10000]:
		if value < limit:
			break
		count += 1
	put8(hud_DIGITS + count, 0xFF)
	var rest := value
	for index in range(count - 1, -1, -1):
		divide(rest, 10)
		rest = rd16(0x804214)
		put8(hud_DIGITS + index, rd8(0x804216))
	return count


## A charge above full (8F:8BC4): the picture of the charge's level (a partial level: its full segments and the
## last segment by the fill), uploaded whole, then the panel's number tiles.
func hud_draw_level(slot: int, charge: int) -> void:
	put16(hud_GAUGE_SLOT, slot)
	var picture := "top_full"
	if below(charge, hud_CHARGE_LEVEL3):
		picture = "level3_partial"
	elif charge == hud_CHARGE_LEVEL3:
		picture = "level3_full"
	elif below(charge, hud_CHARGE_LEVEL4):
		picture = "level4_partial"
	elif charge == hud_CHARGE_LEVEL4:
		picture = "level4_full"
	elif below(charge, hud_CHARGE_TOP):
		picture = "top_partial"
	var partial := hud_SEGMENT_FULL.has(picture)
	if partial:
		put16(hud_FILL, (charge >> 2) & 0xFF)
		put16(hud_SEGMENTS, get16(hud_FILL) >> 6)
		if hud_CHARGE_BEEP.has(picture):
			hud_charge_beep(hud_CHARGE_BEEP[picture])
		else:
			put16(hud_GAUGE_SLOT, slot)
	elif picture == "top_full":
		put16(hud_GAUGE_SLOT, slot)
	var record := get16(slot + hud_OBJ_GAUGE)
	put16(hud_VRAM, get16(record + 6))
	put16(hud_SOURCE, get16(record + 4))
	var buffer := get16(record + 4)
	put16(hud_SOURCE_BANK, 0x7E)
	for run in hud_PICTURES[picture]:
		for offset in run[1]:
			put16(buffer + offset, run[0])
	if partial:
		var at := buffer
		while true:
			var left := w16(get16(hud_SEGMENTS) - 1)
			put16(hud_SEGMENTS, left)
			if left & 0x8000 != 0:
				break
			for run in hud_SEGMENT_FULL[picture]:
				for offset in run[1]:
					put16(at + offset, run[0])
			at = w16(at + 0x10)
		var index := ((get16(hud_FILL) >> 3) & 0x07) << 1
		for last in hud_SEGMENT_LAST[picture]:
			var word := rom16(int(hud_SEGMENT_TABLES[last[0]]) + index)
			for offset in last[1]:
				put16(at + offset, word)
	hud_queue_vram(0x40)
	var first := get16(hud_GAUGE_SLOT) == hud_FIRST_CHARACTER
	put16(hud_VRAM, w16(get16(hud_FIRST_PANEL if first else hud_SECOND_PANEL) + 0x0B41))
	put16(hud_SOURCE, hud_FIRST_NUMBER if first else hud_SECOND_NUMBER)
	put16(hud_SOURCE_BANK, 0x0000)
	hud_queue_vram(0x10)


## The charge beep of the focused object: a frame counter per character; at the limit a beep pair (the first with
## the charge / 4) and the counter starts over.
func hud_charge_beep(beep: Array) -> void:
	var focus := get16(hud_GAUGE_SLOT)
	if focus != get16(hud_CHARGE_FOCUS):
		return
	put16(hud_BEEP_COUNTER, hud_FIRST_BEEPS if focus == hud_FIRST_CHARACTER else hud_FIRST_BEEPS + 2)
	var frames := w16(get16(get16(hud_BEEP_COUNTER)) + 1)
	put16(get16(hud_BEEP_COUNTER), frames)
	if frames < int(beep[0]):
		return
	put16(get16(hud_BEEP_COUNTER), 0)
	hud_send_sound(int(beep[1]), 0x0030, get16(focus + hud_OBJ_CHARGE) >> 2)
	hud_send_sound(int(beep[2]), 0x0004, rom16(hud_CHARGE_SOUND))


# ------------------------------------------------------------------------------------------------ set aside
## A routine no recording ran: the named stop (its block form is under checks/reference/setaside/pass/hud.gd).
func hud_set_aside(address: int) -> int:
	stop("set aside: %s %02X:%04X" % [hud_SET_ASIDE[address], address >> 16, address & 0xFFFF])
	return -1


# ------------------------------------------------------------------------------------------------ seams

# seam: the status digits 8F:911A are anim.gd's readable counter (the party record in, the carry out as a
# value); the HUD path reads neither the carry nor a data bank after it (objpass.gd's legacy callers do).
func hud_status_digits(slot: int) -> void:
	anim_draw_counter(slot)

# seam: a sound sender with its command and argument (objpass.gd's emit_sound reads no data bank on the path).
func hud_send_sound(site: int, command: int, argument: int) -> void:
	emit_sound(site, hud_SOUND_SENDER, command, argument)


## The block contract of port-044 is gone (port-072): its last user was the text hosts' VRAM transfer, which now
## calls hud_queue_vram directly, and the readable HUD never dispatches blocks. What stays is the override anchor
## engine_parse_check.py allow-lists by name (text_hosts.gd's `_u_init`) and the set-aside stops above; kept code
## that would enter a set-aside routine still stops by name through hud_set_aside.
# seam: the block-contract override anchor (engine_parse_check.py allow-lists text_hosts.gd's override by name).
func _u_init() -> void:
	pass
