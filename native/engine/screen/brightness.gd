extends RefCounted
## INIDISP shadow ($0106) systems. Two routine families share the shadow:
##   * the per-pass stepper 8E:E5AE..E5F2 (called from the frame-logic pass at 8E:E441): it walks the shadow toward
##     the target latch $0B83 (bit 15 = active, low byte = target, capped by $0B8B). The VM's fade handlers
##     (8C:DFF9 opcode 27 fade-out, 8C:E007 opcode 26 fade-in) only write the latch.
##   * the blocking main-loop transition 8E:E563..E5AD with its force-blank tail 80:85D8..85EC: the main loop calls
##     it between scenes; it counts $0B7F down from the shadow's brightness, one store per frame, keeping the
##     force-blank bit, then forces blank ($0106 := $8F). It consumes frames itself (80:858C waits), so the host
##     steps it once per frame with `black_frame` until it returns.

static func force_blank(vm) -> void:
	vm.wr16(0x0106, 0x8F) # 80:85E0..85E3

static func step(vm) -> void:
	var cap: int = vm.rd8(0x0B8B)
	if cap < vm.rd8(0x0B83):
		vm.wr8(0x0B83, cap)
	if vm.rd16(0x0106) & 0x80 or not (vm.rd16(0x0B83) & 0x8000):
		return
	var target: int = vm.rd8(0x0B83)
	var current: int = vm.rd8(0x0106)
	if current != target:
		current += 1 if target > current else -1
		vm.wr8(0x0106, current)
	if current == target:
		vm.wr16(0x0B83, 0)

## 8E:E563..E56C: the call frame. The counter takes the shadow's brightness nibble; then the routine waits.
## Returns the routine state the host passes to black_frame on each following frame.
static func black_call(vm) -> Dictionary:
	vm.wr16(0x0B7F, vm.rd16(0x0106) & 0xF)
	return {"phase": "count"}

## One frame of the blocking transition (the frame after a wait). Returns true on the frame the routine returns
## to its caller (80:85EA..85EC); the caller's code continues in that same frame.
static func black_frame(vm, st: Dictionary) -> bool:
	match String(st.phase):
		"count":
			# 8E:E57F..E590: store (flag | counter), count down; 0 or negative ends the loop
			vm.wr16(0x0106, (vm.rd16(0x0106) & 0x80) | vm.rd16(0x0B7F))
			var n: int = (vm.rd16(0x0B7F) - 1) & 0xFFFF
			vm.wr16(0x0B7F, n)
			if n == 0 or (n & 0x8000) != 0:
				vm.wr16(0x0B7F, 0)          # 8E:E592
				st.phase = "blank"          # 8E:E5A9 -> 80:85D8: wait
		"blank":
			force_blank(vm)                 # 80:85DC..85E3, then wait
			st.phase = "return"
		"return":
			return true                     # 80:85EA stz $72, rtl
	return false
