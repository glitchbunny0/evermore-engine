## leaves_c/screen_fx.gd — the window-effect pair 91:C6E4 / 91:C788 as readable engine routines
## (mission port-217).
##
## The two routines the mode dispatch (91:C62E, readable since port-108) and two menu arms call:
## 91:C6E4 opens one frame of the screen's window effect and 91:C788 plots its bitmap. The plot
## lives in the WRAM block the header words at $7E:684D name (the fill word, the plot base and end
## words, two interleaved runs of $200 bytes each), the cells $157E..$1592 carry the frame's
## pointers and counters, and the effect word at $7E:23B1 (with its latch $7E:23B5) drives the
## arms. 91:C6E4 also arms DMA channel five over the header (the word pairs the channel writes
## into the PPU window registers — the count and the enable are the NMI handler's business, not
## this routine's) and sets the window masks, so its row compares the hardware stores.
##
## The banks: the pair runs with the data bank $91 then $7E, whose absolute stores below $8000
## and the long stores both land in the low WRAM mirror this host seats — every cell is written at
## its own address, lazily, like the rest of the engine. Nothing here is wired into the
## playthrough; the recorded-call check drives it.
extends "res://engine/entity/memory_host.gd"


# ---- the cells the pair keeps -----------------------------------------------------------------------------

const FX_FIRST_PAGE := 0x7E157E         # the page flag word: one plot page or the other
const FX_BASE := 0x7E156E               # the base index the rows and runs step from
const FX_BIAS_LO := 0x7E156C            # the byte bias the plot pairs add (its low byte)
const FX_RESULT := 0x7E158C             # the frame's result word (the plotter's answer, XOR $33)
const FX_RUN_A := 0x7E1590              # the run pointer (the plotter flips it between the runs)
const FX_RUN_B := 0x7E158E              # the run flip word
const FX_END := 0x7E1592                # the run's end word
const FX_ROW := 0x7E1570                # the row counter
const FX_COUNTER := 0x7E1572            # the effect word's counter
const FX_WALK := 0x7E1574               # the three walkers
const FX_WALK_STEP := 0x7E1576
const FX_WALK_ALTERNATE := 0x7E1578
const FX_EDGE_TOP := 0x7E1588           # the two row-edge words the four plot blocks take
const FX_EDGE_LOW := 0x7E1584
const FX_EDGE_TOP_ALT := 0x7E158A
const FX_EDGE_LOW_ALT := 0x7E1586
const FX_STEP_A := 0x7E1580             # the effect word's page-A advance
const FX_STEP_B := 0x7E1582             # its page-B advance
const FX_EFFECT := 0x7E23B1             # the effect word
const FX_LATCH := 0x7E23B5              # the effect's latch word
const FX_PAGE_FLAG_CELL := 0x7E0072     # the dp flag byte the plotter's open sets and its exit clears
const FX_DOUBLER := 0x7E000A            # the doubled effect word (the plotter's scratch pair low)
const FX_REPORT_A := 0x7E0122           # the result's three report bytes
const FX_REPORT_B := 0x7E0123
const FX_REPORT_C := 0x7E0124
const HEADER_FILL := 0x7E684D           # the header block the open writes and the DMA reads
const HEADER_BASE := 0x7E684E
const HEADER_END := 0x7E6851
const RUN_WORD_A := 0x6869              # the two interleaved plot runs (long-indexed stores)
const RUN_WORD_B := 0x6A7D
const RUN_FILL_WORDS := 0x100           # each run: $200 bytes of word stores, X stepping two
const PLOT_ROWS := 0x1C0                # the row clamp
const PLOT_EDGE_MASK := 0x1FF           # the edge clamp mask
const PLOT_EDGE := 0x1FE                # the edge clamp value
const LATCH_HOLD := 0x12                # the latch's hold value
const PLOT_FIRST_FILL := 0x38           # the closing fill's four interleaved runs

# ---- the hardware the open arms ---------------------------------------------------------------------------

const DMA_CHANNEL := 0x4350             # DMA channel five: the window-register pairs
const DMA_CONTROL := 0x41               # the word-pair transfer the channel runs
const DMA_DESTINATION := 0x26           # the PPU window register the pairs write
const DMA_SOURCE_BANK := 0x7E           # the header block's bank
const DMA_TABLE_BANK := 0x7E            # the channel's table bank word
const WINDOW_MASKS := 0x212E            # both window masks, $1F1F
const WINDOW_MASK_WORD := 0x1F1F
const PAGE_FLAG_BIT := 0x20             # the dp flag byte's page bit


## 91:C6E4 - open one frame of the window effect: the carry picks the plot page (the page flag
## word $157E one or zero), the base index doubles, the two interleaved runs clear to word one,
## the header block takes the fill byte, the plot base and end words (the run pointer XOR the flip
## word, its end $200 on), and the plotter (91:C788) runs; its answer, XOR $33, is the frame's
## result word and its three report bytes (the low nibble of the third); then the DMA channel is
## armed over the header (the control word, the source address and bank, the destination register
## word and the table bank word, in the original's order — the count and the enable are the NMI
## handler's), the dp page flag bit sets, and both window masks become $1F1F.
func window_effect_open(first_page: bool) -> void:
	w16(FX_FIRST_PAGE, 1 if first_page else 0)
	w16(FX_BASE, (r16(FX_BASE) << 1) & 0xFFFF)
	w16(FX_RESULT, 0)
	var fill_word := 1
	var x := 0
	while x != RUN_FILL_WORDS * 2:
		w24(RUN_WORD_A + x, fill_word)
		w24(RUN_WORD_B + x, fill_word)
		x += 2
	w16(FX_RUN_A, RUN_WORD_A)
	w16(FX_RUN_B, RUN_WORD_A ^ RUN_WORD_B)
	w24(HEADER_BASE, r16(FX_RUN_A))
	w24(HEADER_END, (RUN_WORD_A + 0x00FE) & 0xFFFF)
	w8(HEADER_FILL, 0xFF)
	w8(HEADER_FILL + 3, 0xE1)
	w8(HEADER_FILL + 6, 0)
	w8(HEADER_FILL + 7, 0)
	window_effect_plot()
	var answer := (r8(FX_RESULT) ^ 0x33) & 0xFF
	w8(FX_RESULT, answer)
	w8(FX_REPORT_A, answer)
	w8(FX_REPORT_B, answer)
	w8(FX_REPORT_C, answer & 0x0F)
	store(DMA_CHANNEL, DMA_CONTROL, 1)
	store(DMA_CHANNEL + 2, HEADER_FILL & 0xFFFF, 2)
	store(DMA_CHANNEL + 4, DMA_SOURCE_BANK, 1)
	store(DMA_CHANNEL + 1, DMA_DESTINATION, 1)
	store(DMA_CHANNEL + 7, DMA_TABLE_BANK, 1)
	w8(FX_PAGE_FLAG_CELL, r8(FX_PAGE_FLAG_CELL) | PAGE_FLAG_BIT)
	store(0x80212E, WINDOW_MASK_WORD, 2)


## 91:C788 - plot one frame of the window effect's bitmap: the run pointer flips between the two
## runs (XOR the flip word, the end $200 on), and the page flag picks whether the opening clears
## run — five words of one, then the two arms the effect word bounds (eight words of $100 above its
## doubled index, eight words of one below the same window) — run at all; the frame loop then
## walks the row counter and the effect word's counter (the walkers $1574/$1576/$1578 stepping
## two, four by the sign arm), clamps the two row edges (min twice-the-counter plus the base,
## $1C0; the doubled complement's carry picking the mask value), and writes the four byte pairs
## the bias offsets (the counter's byte clamped to $FF, the counter's complement's byte one on no
## carry) at the two edges of both counters. The exits: the counter past the row (or the latch
## path: the effect below its bound refills the latch's four interleaved runs of $38 words with
## one and answers), the report path clears the latch, the result word and the page flag bit and
## answers $12, and the advance path moves the effect word by its page's step and rewrites the
## header's base and end words.
func window_effect_plot() -> void:
	w16(FX_RUN_A, r16(FX_RUN_A) ^ r16(FX_RUN_B))
	w16(FX_END, (r16(FX_RUN_A) + 0x0200) & 0xFFFF)
	if r16(FX_FIRST_PAGE) == 0:
		_plot_open_run()
	_plot_frame()
	_plot_exit()


## The page-flag-zero opening: five words of one at the run's start, then the two bounded arms.
func _plot_open_run() -> void:
	var run := r16(FX_RUN_A)
	for k in range(0, 10, 2):
		w24(run + k, 1)
	var effect := r16(FX_EFFECT)
	if effect >= 0x00C0:
		return
	var doubled := (effect << 1) & 0xFFFF
	w16(FX_DOUBLER, doubled)
	var above := (doubled + r16(FX_BASE) + r16(FX_RUN_A) - 0xFFFF) & 0xFFFF
	if above < r16(FX_END):
		for k in range(0, 14, 2):
			w24(above + k, 0x0100)
	var below := (r16(FX_BASE) - doubled + r16(FX_RUN_A) - 0x0010) & 0xFFFF
	if below >= r16(FX_RUN_A):
		for k in range(0, 14, 2):
			w24(below + k, 1)


## One frame of the plot loop: the row counter walks under the effect word's counter, the
## walkers step, and the four byte pairs land at the two counters' clamped edges.
func _plot_frame() -> void:
	w16(FX_ROW, 0)
	w16(FX_COUNTER, r16(FX_EFFECT))
	w16(FX_WALK, (0x0001 - r16(FX_EFFECT)) & 0xFFFF)
	w16(FX_WALK_STEP, 3)
	w16(FX_WALK_ALTERNATE, (((r16(FX_EFFECT) << 1) ^ 0xFFFF) + 6) & 0xFFFF)
	_plot_row()                                        # the entry's branch: the first row plots
	                                                 # before any walker step
	while r16(FX_COUNTER) > r16(FX_ROW):
		if (r16(FX_WALK) & 0x8000) != 0:
			w16(FX_WALK, (r16(FX_WALK) + r16(FX_WALK_STEP)) & 0xFFFF)
			w16(FX_WALK_STEP, (r16(FX_WALK_STEP) + 2) & 0xFFFF)
			w16(FX_WALK_ALTERNATE, (r16(FX_WALK_ALTERNATE) + 2) & 0xFFFF)
			w16(FX_ROW, r16(FX_ROW) + 1)
		else:
			w16(FX_WALK, (r16(FX_WALK) + r16(FX_WALK_ALTERNATE)) & 0xFFFF)
			w16(FX_WALK_STEP, (r16(FX_WALK_STEP) + 2) & 0xFFFF)
			w16(FX_WALK_ALTERNATE, (r16(FX_WALK_ALTERNATE) + 4) & 0xFFFF)
			w16(FX_ROW, r16(FX_ROW) + 1)
			w16(FX_COUNTER, r16(FX_COUNTER) - 1)
		_plot_row()


## One row of the plot: the two counters' clamped edge words and the four byte pairs they place.
func _plot_row() -> void:
	w16(FX_EDGE_TOP, mini((r16(FX_ROW) << 1) + r16(FX_BASE), PLOT_ROWS))
	w16(FX_EDGE_LOW, _edge_below(FX_ROW))
	w16(FX_EDGE_TOP_ALT, mini((r16(FX_COUNTER) << 1) + r16(FX_BASE), PLOT_ROWS))
	w16(FX_EDGE_LOW_ALT, _edge_below(FX_COUNTER))
	_plot_pair(FX_EDGE_TOP_ALT, FX_ROW)
	_plot_pair(FX_EDGE_TOP, FX_COUNTER)
	_plot_pair(FX_EDGE_LOW, FX_COUNTER)
	_plot_pair(FX_EDGE_LOW_ALT, FX_ROW)


## One edge word's low clamp: the doubled complement of the counter plus the base — the sum's
## carry keeps its masked low word, a no-carry takes the fixed edge value.
func _edge_below(cell: int) -> int:
	var sum := (((0xFFFF - r16(cell)) << 1) & 0xFFFF) + r16(FX_BASE)
	if sum > 0xFFFF:
		return (sum & 0xFFFF) & PLOT_EDGE_MASK
	return PLOT_EDGE


## One byte pair at the edge cell plus the run pointer: the counter's byte plus the bias's low
## byte clamped to $FF at the pair's high cell, and the counter's complement's byte (one when its
## sum carries) at the pair's low cell.
func _plot_pair(edge_cell: int, counter_cell: int) -> void:
	var x := 0x7E0000 | ((r16(edge_cell) + r16(FX_RUN_A)) & 0xFFFF)
	var bias := r8(FX_BIAS_LO)
	var row := r16(counter_cell) & 0xFF
	var top := row + bias
	w8(x + 1, mini(top, 0xFF))
	var complement := (row ^ 0xFF) + bias
	w8(x, complement & 0xFF if complement > 0xFF else 0x01)


## The plotter's exit arms: the page flag and the effect word pick the latch refill, the report
## clear, or the effect advance.
func _plot_exit() -> void:
	var effect := r16(FX_EFFECT)
	if r16(FX_FIRST_PAGE) != 0:
		if effect < 0x00FF:
			_plot_advance()
			return
	else:
		if effect >= 0x0002:
			_plot_advance()
			return
	if r16(FX_LATCH) == 0:
		_plot_report()
		return
	_plot_latch()


## The latch refill: the latch takes its hold value and four interleaved runs of $38 words of one
## spread over the flipped run pointer's span.
func _plot_latch() -> void:
	w16(FX_LATCH, LATCH_HOLD)
	var x := (r16(FX_RUN_A) ^ r16(FX_RUN_B)) & 0xFFFF
	for _i in PLOT_FIRST_FILL:
		w24(x, 1)
		w24(x + 0x38, 1)
		w24(x + 0x70, 1)
		w24(x + 0xA8, 1)
		x = (x + 2) & 0xFFFF


## The report clear: the report word, the latch and the result word zero, the page flag bit
## cleared.
func _plot_report() -> void:
	w16(FX_REPORT_A, 0)
	w16(FX_LATCH, 0)
	w8(FX_REPORT_C, 0)
	w8(FX_PAGE_FLAG_CELL, r8(FX_PAGE_FLAG_CELL) & (0xFF ^ PAGE_FLAG_BIT))
	w16(FX_RESULT, 0)


## The effect advance: the header's base and end words rewrite from the flipped run pointer, and
## the effect word steps by its page's advance word.
func _plot_advance() -> void:
	w24(HEADER_BASE, r16(FX_RUN_A))
	w24(HEADER_END, (r16(FX_RUN_A) + 0x00FE) & 0xFFFF)
	if r16(FX_FIRST_PAGE) != 0:
		w16(FX_EFFECT, (r16(FX_EFFECT) + r16(FX_STEP_A)) & 0xFFFF)
	else:
		w16(FX_EFFECT, (r16(FX_EFFECT) - r16(FX_STEP_B)) & 0xFFFF)


# ---- the host's cell surface (one named seam, no register file) --------------------------------------------

func r16(bus: int) -> int:
	return rd8(bus) | (rd8(bus + 1) << 8)


func r8(bus: int) -> int:
	return rd8(bus)


func w16(bus: int, word: int) -> void:
	wr8(bus, word & 0xFF)
	wr8(bus + 1, (word >> 8) & 0xFF)


func w8(bus: int, byte: int) -> void:
	wr8(bus, byte & 0xFF)


## One long-addressed word store (the runs the original writes with abs,X and abs long,X).
func w24(offset: int, word: int) -> void:
	wr8(0x7E0000 | offset, word & 0xFF)
	wr8(0x7E0000 | ((offset + 1) & 0xFFFF), (word >> 8) & 0xFF)
