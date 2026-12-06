## mixed_c/screen_scroll.gd — the background scroll mirrors, the parallax and the split-screen line tables, and the
## line-timer interrupt setup (mission port-242, mixed set C).
##
## These routines write the scroll mirrors the frame's upload copies to the background scroll registers ($010E /
## $0110 for the first map, $0112 / $0114 for the second), the line tables at $151C / $1540 the interrupt steps
## through, and the hardware: the PPU multiplier ($211B / $211C, its product read back at $2135), the mosaic
## register ($2106) and the interrupt enable and line timer ($4200, $4207, $4209). Register reads go through the
## memory host's read seam and every hardware store through its store seam, in the original's order. The 32-bit
## product 80:AD27 is the ring's readable product_wide, the random draw 80:859B the host's draw. The host is the
## memory surface entity/b885.gd extends (no model of the PPU multiplier, so its product is the register read).
## Nothing here is wired into the playthrough; the recorded-call check drives these entries over this file.
extends "res://engine/entity/b885.gd"

const Ring = preload("res://engine/ring/ring.gd")

const SC_WRAM := 0x7E0000
const SC_CAMERA_X := 0x0059               # dp: the camera position the scroll follows
const SC_CAMERA_Y := 0x005B
const SC_FIRST_SCROLL_X := 0x010E         # the scroll mirrors the frame upload writes to the registers
const SC_FIRST_SCROLL_Y := 0x0110
const SC_SECOND_SCROLL_X := 0x0112
const SC_SECOND_SCROLL_Y := 0x0114
const SC_PARALLAX_X := 0x0012             # dp: the parallax position the routine leaves
const SC_PARALLAX_Y := 0x0014
const SC_PARALLAX_ORIGIN_X := 0x2417      # subtracted from the camera
const SC_PARALLAX_ORIGIN_Y := 0x2419
const SC_PARALLAX_BIAS := 0x0F3A          # added to the origin distance times sixteen
const SC_PARALLAX_RATE_X := 0x22FA        # the signed rate byte the PPU multiplier takes
const SC_PARALLAX_RATE_Y := 0x22FB
const SC_PARALLAX_BASE_X := 0x241B        # added to the product's middle word
const SC_PARALLAX_BASE_Y := 0x241D
const SC_PPU_FACTOR := 0x211B             # PPU multiplier: the 16-bit factor (low byte, then high byte)
const SC_PPU_RATE := 0x211C               # PPU multiplier: the 8-bit factor (starts the product)
const SC_PPU_PRODUCT_MIDDLE := 0x2135     # PPU multiplier: the product's middle and high bytes
const SC_MOSAIC := 0x2106
const SC_MOSAIC_MIRROR := 0x0878
const SC_FOLLOWED_CELL := 0x0F44          # the cell naming the object the camera clamp follows
const SC_FOLLOWED_X := 0x001A             # followed object word: x
const SC_FOLLOWED_Y := 0x001C             # followed object word: y
const SC_LIMIT_X := 0x08F2                # the zone's scroll limits
const SC_LIMIT_Y := 0x08F4
const SC_ROWS_SHOWN := 0x0FAE             # the visible map columns the redraw window spans
const SC_LINE_TABLE_FLAG := 0x1518
const SC_LINE_TABLE_NEXT := 0x151A        # the line table being filled
const SC_LINE_TABLE_FIRST := 0x151C
const SC_LINE_TABLE_SECOND := 0x1540
const SC_LINE_STEP_FACTORS := 0x909D2E    # the per-line scroll factors (a zero word ends them)
const SC_LINE_SECOND_FACTORS := 0x909D3C
const SC_LINE_HEIGHTS := 0x909D20         # the split lines' screen heights (a zero word ends them)
const SC_IRQ_BANK := 0x012D               # the line interrupt's handler bank and address
const SC_IRQ_ADDRESS := 0x012B
const SC_IRQ_LINE := 0x010A               # the line timer's mirrors
const SC_IRQ_DOT := 0x0108
const SC_IRQ_ENABLE_MIRROR := 0x0E6D
const SC_IRQ_ENABLE_LINE := 0xB1          # NMI, the line timer interrupt and the joypad read enabled
const SC_LINE_SPLIT_HANDLER := 0x9C40     # the split-screen interrupt handler (bank $90)
const SC_LINE_SPLIT_BANK := 0x0090
const SC_LINE_SPLIT_TIMER := 0x7001


func cell(at: int) -> int:
	return rd16(SC_WRAM | (at & 0xFFFF))


func cell8(at: int) -> int:
	return rd8(SC_WRAM | (at & 0xFFFF))


func set_cell(at: int, value: int) -> void:
	store(SC_WRAM | (at & 0xFFFF), value & 0xFFFF, 2)


func set_cell8(at: int, value: int) -> void:
	store(SC_WRAM | (at & 0xFFFF), value & 0xFF, 1)


static func sc16(value: int) -> int:
	return value & 0xFFFF


## 80:8552 - arm the line-timer interrupt: the handler's bank (`bank`) and address (`handler`) are kept for the
## interrupt, the timer's line (the low byte of `timer`) and dot (its high byte) go to their mirrors and to the
## timer registers ($4209 / $4207, a word each), and the interrupt enable takes NMI, the line timer and the joypad
## read ($4200 and its mirror $0E6D). The original masks interrupts meanwhile.
func arm_line_interrupt(bank: int, handler: int, timer: int) -> void:
	set_cell(SC_IRQ_BANK, bank)
	set_cell(SC_IRQ_ADDRESS, handler)
	var line := timer & 0x00FF
	set_cell(SC_IRQ_LINE, line)
	store(0x804209, line, 2)
	var dot := (timer >> 8) & 0x00FF
	set_cell(SC_IRQ_DOT, dot)
	store(0x804207, dot, 2)
	store(0x804200, SC_IRQ_ENABLE_LINE, 1)
	set_cell8(SC_IRQ_ENABLE_MIRROR, SC_IRQ_ENABLE_LINE)


## 90:9CA3 - fill the next split-screen line table: both scroll mirrors take the camera (y one less); the table
## not named in $151A ($151C, or $1540 when $151A names $151C) gets, per split, the first scroll mirror's column
## (low ten bits) times the split's two factors (80:AD27, the middle word of each 32-bit product) and then the
## split lines' heights relative to the camera that fall on screen (below $DF), ended by $FFFF.
func fill_line_table() -> void:
	var camera_x := cell(SC_CAMERA_X)
	set_cell(SC_FIRST_SCROLL_X, camera_x)
	set_cell(SC_SECOND_SCROLL_X, camera_x)
	var camera_y := sc16(cell(SC_CAMERA_Y) - 1)
	set_cell(SC_FIRST_SCROLL_Y, camera_y)
	set_cell(SC_SECOND_SCROLL_Y, camera_y)
	var table := SC_LINE_TABLE_FIRST
	if cell(SC_LINE_TABLE_NEXT) == SC_LINE_TABLE_FIRST:
		table = SC_LINE_TABLE_SECOND
	set_cell(0x000C, table)
	var column := cell(SC_FIRST_SCROLL_X) & 0x03FF
	set_cell(0x000A, column)
	var ring = Ring.new(self)
	var entry := sc16(table + 2)
	var split := 2
	while true:
		set_cell(0x0006, cell(0x000A))
		var factor := rom16(SC_LINE_STEP_FACTORS + split)
		if factor == 0:
			break
		ring.product_wide(factor)                   # 80:AD27
		set_cell(entry + 0x000C, cell(0x0003))
		set_cell(0x0006, cell(0x000A))
		ring.product_wide(rom16(SC_LINE_SECOND_FACTORS + split))
		set_cell(entry + 0x0018, cell(0x0003))
		split += 2
		entry = sc16(entry + 2)
	split = 2
	entry = sc16(table + 2)
	while true:
		var height := rom16(SC_LINE_HEIGHTS + split)
		if height == 0:
			break
		var line := sc16(height - cell(SC_CAMERA_Y))
		if line & 0x8000 or line >= 0x00DF:
			break
		set_cell(entry, line)
		split += 2
		entry = sc16(entry + 2)
	set_cell(entry, 0xFFFF)


## The shared body of 90:9C04 and 90:9C38: with `shown` visible map columns, both split-screen line tables are
## filled (90:9CA3, the first then the second), the first table's timer word written, and the line-timer
## interrupt armed on the split-screen handler (80:8552); interrupts are enabled again after it.
func start_split_screen(shown: int) -> void:
	set_cell(SC_ROWS_SHOWN, shown)
	set_cell(SC_LINE_TABLE_FLAG, 0)
	set_cell(SC_LINE_TABLE_NEXT, SC_LINE_TABLE_FIRST)
	fill_line_table()
	set_cell(SC_LINE_TABLE_NEXT, SC_LINE_TABLE_SECOND)
	fill_line_table()
	set_cell(SC_LINE_TABLE_FIRST, SC_LINE_SPLIT_TIMER)
	arm_line_interrupt(SC_LINE_SPLIT_BANK, SC_LINE_SPLIT_HANDLER, SC_LINE_SPLIT_TIMER)


## 90:9C04 - start the split screen with $1C visible map columns (the body 90:9C0A, start_split_screen).
func start_split_screen_narrow() -> void:
	start_split_screen(0x001C)


## 90:9C38 - start the split screen with $20 visible map columns (the body 90:9C0A, start_split_screen).
func start_split_screen_wide() -> void:
	start_split_screen(0x0020)


## 90:9AD4 - the clamped scroll with a random mosaic: the second map scrolls with the camera; the first map's x
## and y follow the camera's distance past the parallax origin and the followed object (the object named in
## $0F44), at least zero, offset and held below the zone's limit ($08F2 / $08F4); then a random draw (80:859B,
## handed the carry of the last offset add) picks mosaic bits 4..5 that differ from the last ones ($0878), which
## go to the mosaic register with the first map's mosaic on.
func clamped_scroll_mosaic() -> void:
	var camera_x := cell(SC_CAMERA_X)
	set_cell(SC_SECOND_SCROLL_X, camera_x)
	var followed := cell(SC_FOLLOWED_CELL)
	var past_x := sc16(camera_x - rd16(0x7E0000 | SC_PARALLAX_ORIGIN_X) - rd16(sc16(0x001A + followed) | SC_WRAM))
	if past_x & 0x8000:
		past_x = 0
	past_x = sc16(past_x + 0x0100)
	if sc16(past_x - cell(SC_LIMIT_X)) & 0x8000 == 0:
		past_x = cell(SC_LIMIT_X)
	set_cell(SC_FIRST_SCROLL_X, sc16(past_x + 0xFF00))
	var camera_y := cell(SC_CAMERA_Y)
	set_cell(SC_SECOND_SCROLL_Y, sc16(camera_y - 1))
	followed = cell(SC_FOLLOWED_CELL)
	var past_y := sc16(camera_y - rd16(0x7E0000 | SC_PARALLAX_ORIGIN_Y) - rd16(sc16(0x001C + followed) | SC_WRAM))
	if past_y & 0x8000:
		past_y = 0
	past_y = sc16(past_y + 0x00E0)
	if sc16(past_y - cell(SC_LIMIT_Y)) & 0x8000 == 0:
		past_y = cell(SC_LIMIT_Y)
	var first_y := past_y + 0xFF1F
	set_cell(SC_FIRST_SCROLL_Y, first_y)
	var drawn: int = int(random_draw(0x909B26, first_y > 0xFFFF).value)
	var bits := drawn & 0x30
	if bits == cell8(SC_MOSAIC_MIRROR):
		bits ^= 0x20
	set_cell8(SC_MOSAIC_MIRROR, bits)
	store(0x8E0000 | SC_MOSAIC, bits | 0x01, 1)


## One axis of 90:9BAC: ((camera - origin) * 16 + bias) goes to the PPU multiplier (low byte, then high byte), the
## signed rate byte starts the product, and the product's middle word read back ($2135) plus the base is the
## parallax coordinate.
func parallax_axis(camera: int, origin: int, rate: int, base: int) -> int:
	var factor := sc16(sc16(cell(camera) - rd16(SC_WRAM | origin)) * 16 + rd16(SC_WRAM | SC_PARALLAX_BIAS))
	store(0x8E0000 | SC_PPU_FACTOR, factor & 0xFF, 1)
	store(0x8E0000 | SC_PPU_FACTOR, (factor >> 8) & 0xFF, 1)
	store(0x8E0000 | SC_PPU_RATE, rd8(SC_WRAM | rate), 1)
	return sc16(rd16(0x8E0000 | SC_PPU_PRODUCT_MIDDLE) + rd16(SC_WRAM | base))


## 90:9BAC - the parallax position: per axis the camera's distance past the parallax origin, scaled on the PPU
## multiplier by the axis's rate, plus the axis base, into dp $12 (x) and dp $14 (y, one less).
func parallax_position() -> void:
	set_cell(SC_PARALLAX_X, parallax_axis(SC_CAMERA_X, SC_PARALLAX_ORIGIN_X, SC_PARALLAX_RATE_X, SC_PARALLAX_BASE_X))
	set_cell(SC_PARALLAX_Y, sc16(parallax_axis(SC_CAMERA_Y, SC_PARALLAX_ORIGIN_Y, SC_PARALLAX_RATE_Y,
			SC_PARALLAX_BASE_Y) - 1))


## 90:9B7A - the parallax camera mode with the first map on the parallax: the parallax position (90:9BAC) goes to
## the first map's scroll mirror, the camera (y one less) to the second's.
func parallax_first_map() -> void:
	parallax_position()
	set_cell(SC_FIRST_SCROLL_X, cell(SC_PARALLAX_X))
	set_cell(SC_SECOND_SCROLL_X, cell(SC_CAMERA_X))
	set_cell(SC_FIRST_SCROLL_Y, cell(SC_PARALLAX_Y))
	set_cell(SC_SECOND_SCROLL_Y, sc16(cell(SC_CAMERA_Y) - 1))


## 90:9B93 - the parallax camera mode with the second map on the parallax: the camera (y one less) goes to the
## first map's scroll mirror, the parallax position (90:9BAC) to the second's.
func parallax_second_map() -> void:
	parallax_position()
	set_cell(SC_FIRST_SCROLL_X, cell(SC_CAMERA_X))
	set_cell(SC_SECOND_SCROLL_X, cell(SC_PARALLAX_X))
	set_cell(SC_FIRST_SCROLL_Y, sc16(cell(SC_CAMERA_Y) - 1))
	set_cell(SC_SECOND_SCROLL_Y, cell(SC_PARALLAX_Y))
