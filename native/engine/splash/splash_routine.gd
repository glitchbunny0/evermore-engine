extends RefCounted
## splash_routine.gd — the power-on splash as an engine routine (port-026).
##
## A transcription of the bank-80 splash routine of soe-G (80:B603..80:B760, its waits 80:B53C / 80:B559 /
## 80:858C, its exit 80:85D8) over the ORIGINAL WRAM cells, with named accessors. Every immediate and table it
## consumes comes from the routine resource (NATIVE_GEN_DIR/10-splash/splash_routine/splash_routine.json, written
## by native/importer/splash_law.py at named, opcode-checked ROM sites); this file holds the control flow only.
##
## Frame law: the routine runs ONE pass per frame and blocks at each NMI wait (80:858C), as the original does: a
## pass resumes after the wait it blocked on and runs to the next wait. The one fact the routine's own logic cannot
## give is when its CPU-bound load pass (80:B43C: decompress 8C:988D, DMA 80:8650) ends; the host passes that in
## per pass (`load_done`): the original's recorded pass end (the tape's NMI-wait flag, poweron-tape/2) on the
## measure and the checks, the port's own rule in play (the host decides; see 10-splash.gd).
##
## Not transcribed (named, never guessed): the routine's prologue 80:B5EC..80:B5FF (NMI enable, the first 80:85D8,
## one 80:B53C wait) runs before the host enters the routine at the 80:B603 pass; the PPU setup 80:B3E6 and the
## load work 80:B43C write no cell this engine owns (the decompressor's direct-page scratch is NOT modelled — the
## ownership windows below open at the routine's own first write); the exit fade 8E:E53B on the skip path (the
## engine stops by name if it is ever reached); 80:857F (the NMI hook vector $0128) and STZ $72 / $0E6D.
##
## Owned cells (bytes): $0106/$0107 (INIDISP shadow), $010E..$0119 (BG1/BG2/BG3 scroll shadows), $02..$0B, $0E,
## $0F (the loop's working words), $12/$13 (the 24-frame counter), $0E69/$0E6A (the skip flag), $0E6B/$0E6C (the
## skip mask). `first_write[cell]` records the pass of the routine's first store to each cell (the ownership
## window opens at the boundary after it); `ret_frame` the pass in which the routine returns (RTL).
## Direct CGRAM writes (80:B65B.., 80:B70B..) land in `cgram` (word index -> 15-bit word; the index is the
## resource's cg_index).

const OWNED := [0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0E, 0x0F, 0x12, 0x13,
	0x0106, 0x0107, 0x010E, 0x010F, 0x0110, 0x0111, 0x0112, 0x0113, 0x0114, 0x0115, 0x0116, 0x0117,
	0x0118, 0x0119, 0x0E69, 0x0E6A, 0x0E6B, 0x0E6C]

const M := 0xFFFF

var ram := PackedByteArray()        # low WRAM $0000..$1FFF (only the owned cells are ever written)
var cgram := {}                      # word index -> word (direct writes only)
var first_write := {}                # cell -> pass frame of the routine's first store
var nmi_on := true                   # cleared by STZ $4200 at 80:B758
var stage := "entry"                 # the resume point of the next pass
var ret_frame := -1                  # the pass of the routine's RTL
var stopped := ""                    # a named stop (an untranscribed path reached)
var passes := 0
var load_start := -1                 # the first pass of the load work
var load_end := -1                   # the pass in which the load work returned
var loop_passes := 0
var fade_writes := 0

var _p: Dictionary
var _t1: Array
var _t2: Array
var _frame := 0


func _init(resource: Dictionary) -> void:
	ram.resize(0x2000)
	_p = resource["params"]
	_t1 = resource["tables"]["t1"]["words"]
	_t2 = resource["tables"]["t2"]["words"]
	_p["blank_inidisp"] = int(resource["blank_inidisp"])


# ------------------------------------------------------------------ named accessors (the original cells)
func rd8(a: int) -> int:
	return ram[a]


func rd16(a: int) -> int:
	return ram[a] | (ram[a + 1] << 8)


func wr16(a: int, v: int) -> void:
	v &= M
	for c in [a, a + 1]:
		if not first_write.has(c):
			first_write[c] = _frame
	ram[a] = v & 0xFF
	ram[a + 1] = v >> 8


func prm(name: String) -> int:
	return int(_p[name])


func inidisp() -> int:          # $0106
	return rd16(0x0106)


func bg1h() -> int:             # $010E
	return rd16(0x010E)


func bg1v() -> int:             # $0110
	return rd16(0x0110)


func bg2h() -> int:             # $0112
	return rd16(0x0112)


func bg2v() -> int:             # $0114
	return rd16(0x0114)


func bg3h() -> int:             # $0116
	return rd16(0x0116)


func bg3v() -> int:             # $0118
	return rd16(0x0118)


static func s16(v: int) -> int:
	return v - 0x10000 if (v & 0x8000) != 0 else v


func _cgram_word(index: int, value: int) -> void:
	cgram[index] = value & 0x7FFF


# ------------------------------------------------------------------ one pass per frame
## Runs the pass of `frame`. `load_done`: whether the load work returns in this pass (asked only while the load
## pass runs). `pad`: the joypad word the skip test reads at $0104 (80:B540). Returns false once the routine has
## returned (or stopped by name).
func run_pass(frame: int, load_done: bool, pad: int) -> bool:
	if stage == "done" or not stopped.is_empty():
		return false
	_frame = frame
	passes += 1
	match stage:
		"entry":
			_entry()
		"load":
			if load_done:
				load_end = frame
				_after_load()
		"w24":
			_w24_pass(pad)
		"loop":
			_loop_pass(pad)
		"x1":
			wr16(0x0106, prm("exit_inidisp"))          # 80:85E0 LDA #imm ; STA $0106 (after 80:857F)
			stage = "x2"                                # 80:85E6 wait
		"x2":
			stage = "x3"                                # STZ $72 ; RTL ; 80:B752 wait
		"x3":
			nmi_on = false                              # 80:B758 STZ $4200 (STZ $0E6D)
			ret_frame = frame                           # RTL
			stage = "done"
		"skip":
			# 80:B73E wait returned: LDA $0106 ; AND #imm (the brightness nibble) ; BEQ 80:B74E ; JSL 8E:E53B
			if (inidisp() & 0x0F) == 0:
				_exit_path()
				return true
			stopped = "skip path: the exit fade 8E:E53B is not transcribed (reached at frame %d)" % frame
			return false
	return stage != "done"


## 80:B603..80:B62B: the force-blank shadow, the skip flag and mask, the PPU setup, the wait before the load
func _entry() -> void:
	wr16(0x0106, prm("blank_inidisp"))      # 80:B603 LDA #imm ; STA $0106
	# 80:B609 PLX ; PHX ; BEQ 80:B614 — X is the prologue's PEA word (entry_arg); a non-zero word takes the
	# 80:B60D LDA $0104 ; JSL 80:8597 (TRB $0104) path, which writes no owned cell
	wr16(0x0106, prm("blank_inidisp"))      # 80:B614 LDA #imm ; STA $0106
	wr16(0x0E69, 0)                         # 80:B61A STZ $0E69
	wr16(0x0E6B, prm("entry_arg"))          # 80:B61D PLA ; STA $0E6B
	# 80:B621 JSL 80:B3E6 (PPU setup: no owned cell)
	wr16(0x0106, prm("blank_inidisp"))      # 80:B625 LDA #imm ; STA $0106
	stage = "load"                          # 80:B62B JSL 80:B53C (wait); the load follows on the next pass
	load_start = _frame + 1


## 80:B633..80:B674: the shadows' start values, CGRAM words cleared, display on, the 24-frame wait
func _after_load() -> void:
	wr16(0x010E, prm("h1_init"))            # 80:B633
	wr16(0x0110, prm("v1_init"))            # 80:B639
	wr16(0x0112, prm("h2_init"))            # 80:B63F
	wr16(0x0114, prm("v2_init"))            # 80:B645
	wr16(0x0116, 0)                         # 80:B64B STZ $0116
	wr16(0x0118, prm("bg3v_init"))          # 80:B64E
	_cgram_word(prm("cg_index"), 0)         # 80:B656 LDA #imm ; STA $2121 ; STZ $2122 x4
	_cgram_word(prm("cg_index") + 1, 0)
	wr16(0x0106, prm("inidisp_on"))         # 80:B669
	wr16(0x12, prm("wait_n"))               # 80:B66F LDA #imm ; STA $12
	stage = "w24"                           # 80:B674 JSL 80:B559 -> 80:B53C wait


## 80:B53C after its wait: the skip test (LDA $0104 ; BIT $0E6B ; BNE -> $0E69 := 1)
func _skip_test(pad: int) -> void:
	if (pad & rd16(0x0E6B)) != 0:
		wr16(0x0E69, 1)


## 80:B559 loop pass: wait returned, skip test, LDA $0E69 ; BNE ; DEC $12 ; BNE (wait again)
func _w24_pass(pad: int) -> void:
	_skip_test(pad)
	if rd16(0x0E69) != 0:
		_exit_path()                        # RTL ; 80:B678 LDA $0E69 ; BNE -> JMP 80:B74E
		return
	wr16(0x12, rd16(0x12) - 1)
	if rd16(0x12) != 0:
		return                              # 80:B564 BNE 80:B559: wait again
	# 80:B678..80:B69C: the loop's working words from the shadows
	wr16(0x0106, inidisp())                 # 80:B680 LDA $0106 ; STA $0106
	wr16(0x02, bg1h())
	wr16(0x04, bg1v())
	wr16(0x06, bg2h())
	wr16(0x08, bg2v())
	wr16(0x0A, 0)                           # 80:B69A STZ $0A
	wr16(0x0E, prm("ctr_init"))             # 80:B69C LDA #imm ; STA $0E
	_loop_body()


## 80:B6A1..80:B6E3: one loop iteration, then the NMI wait
func _loop_body() -> void:
	loop_passes += 1
	var x := rd16(0x0A)                                             # LDX $0A
	wr16(0x02, rd16(0x02) - prm("h_step"))                          # SBC #imm
	wr16(0x010E, rd16(0x02) + int(_t1[x >> 1]))                      # ADC 80:B567,X ; STA $010E
	wr16(0x04, rd16(0x04) + prm("v_step"))                          # ADC #imm
	wr16(0x0110, rd16(0x04))
	wr16(0x06, rd16(0x06) - prm("h_step"))
	wr16(0x0112, rd16(0x06) + int(_t2[x >> 1]))                      # ADC 80:B587,X ; STA $0112
	wr16(0x08, rd16(0x08) + prm("v_step"))
	wr16(0x0114, rd16(0x08))
	wr16(0x0A, (x + prm("x_step")) & prm("x_mask"))                  # TXA ; ADC #imm ; AND #imm ; STA $0A
	stage = "loop"                                                  # 80:B6E3 JSL 80:B53C (wait)


## the pass after a loop iteration's wait: skip test, the fade step (direct CGRAM writes), the end test
func _loop_pass(pad: int) -> void:
	_skip_test(pad)
	if rd16(0x0E69) != 0:
		stage = "skip"                      # 80:B6EA JMP 80:B73E -> JSL 80:858C (wait)
		return
	var a := rd16(0x0E)                     # 80:B6EF LDA $0E
	var val := -1
	if s16((a - prm("fade_in_end")) & M) < 0:          # CMP #imm ; BPL 80:B722
		a = (a + 1) & M                                 # INC A ; STA $0E ; BMI 80:B734
		wr16(0x0E, a)
		if (a & 0x8000) == 0:
			val = a
	else:
		wr16(0x0E, rd16(0x0E) + 1)                      # 80:B722 INC $0E
		if s16((a - prm("fade_out_end")) & M) < 0:     # CMP #imm ; BPL 80:B734
			a = ((a - 1) & M) ^ M                       # DEC A ; EOR #imm
			a = (a + prm("fade_out_base")) & M          # ADC #imm
			val = a >> 1                                # LSR A ; BRA 80:B6FB
	if val >= 0:
		# 80:B6FB LSR ; LSR ; XBA ; SEP ; force blank ; $2121 := cg_index ; word cg_index = low byte,
		# word cg_index + 1 = low >> 1
		var lo := (val >> 2) & 0xFF
		_cgram_word(prm("cg_index"), lo)
		_cgram_word(prm("cg_index") + 1, lo >> 1)
		fade_writes += 1
	if s16((rd16(0x04) - prm("v_end")) & M) >= 0:     # 80:B734 LDA $04 ; CMP #imm ; BPL 80:B74E
		_exit_path()
		return
	_loop_body()                                        # JMP 80:B6A1


## 80:B74E JSL 80:85D8: wait, 80:857F, $0106 := exit_inidisp, wait; then 80:B752 wait and the return
func _exit_path() -> void:
	stage = "x1"                            # 80:85D8 JSL 80:858C (wait)


## the boundary row of the owned cells (the state before the next pass)
func cells_row() -> Array:
	var out := []
	for c in OWNED:
		out.append(ram[c])
	return out


## ownership windows (boundaries): from the boundary after the routine's first store to each cell through the
## boundary after its return (or `last` while it runs)
func windows(last: int) -> Dictionary:
	var out := {}
	var hi := ret_frame + 1 if ret_frame > 0 else last
	for c in OWNED:
		if first_write.has(c):
			out["%d" % c] = [int(first_write[c]) + 1, hi]
	return out
