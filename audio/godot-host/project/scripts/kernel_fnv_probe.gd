extends SceneTree

## M108 — GDScript FNV-1a-64 feasibility probe (the v1.1 digest recipe
## the kernel-loop host driver must reproduce byte-for-byte):
##   1. known-vector check vs the C/Python reference (exercises the
##      uint64 multiply-wrap semantics GDScript must provide),
##   2. throughput: 20 boundary digests over a deterministic 65,763-byte
##      buffer (the v1.1 surface size: 65,536 apuram + 128 dspregs
##      + 75 smp span + 24 digest-header bytes), timed,
##   3. SoeAudio extension presence + state size (the .so loads).
## Zero ROM bytes: the buffer is a fixed arithmetic pattern.
## Run: ~/.local/bin/godot --headless --path . --script scripts/kernel_fnv_probe.gd
## Exit 0 = both vectors match the reference literals.

const PRIME := 1099511628211
const BASIS := 1469598103934665603
# reference literals derived by the python mirror of frame_loop.cpp's
# dig()/dig64() (mission-108 receipts, fnv_ref.txt)
const VEC_FOOBAR := "88FAD7C0A8FF07F2"
const VEC_BUF := "3E2BF34896533573"
const SURFACE := 65763
const REPS := 20


func fnv_hex(h: int) -> String:
	# Godot's %X prints a negative int64 as "-" + magnitude, NOT the
	# unsigned two's-complement pattern — normalize through 32-bit halves
	# (0xFFFFFFFF fits int64; the arithmetic >> sign-extends, the & trims).
	var hi := (h >> 32) & 0xFFFFFFFF
	var lo := h & 0xFFFFFFFF
	return "%08X%08X" % [hi, lo]


func fnv_bytes(buf: PackedByteArray, count: int) -> String:
	var h := BASIS
	for i in range(count):
		h = (h ^ buf[i]) * PRIME
	return fnv_hex(h)


func _initialize() -> void:
	var fails := 0
	var v := "foobar".to_ascii_buffer()
	var got := fnv_bytes(v, v.size())
	print("PROBE foobar=", got, " want=", VEC_FOOBAR, " match=", got == VEC_FOOBAR)
	fails += 0 if got == VEC_FOOBAR else 1
	var buf := PackedByteArray()
	buf.resize(SURFACE)
	for i in range(SURFACE):
		buf[i] = (i * 7 + 13) & 0xFF
	var t := Time.get_ticks_msec()
	var d := ""
	for r in range(REPS):
		d = fnv_bytes(buf, SURFACE)
	var dt := Time.get_ticks_msec() - t
	print("PROBE buf=", d, " want=", VEC_BUF, " match=", d == VEC_BUF)
	fails += 0 if d == VEC_BUF else 1
	print("PROBE timing: %d reps %d ms -> %.2f ms/boundary -> %.2f MB/s" % [
		REPS, dt, float(dt) / REPS, REPS * SURFACE / 1048576.0 / (dt / 1000.0)])
	var h := BASIS
	for i in range(4096):
		h = (h ^ buf[i]) * PRIME
	print("PROBE raw_signed=", h, " normalized=", fnv_hex(h))
	if ClassDB.class_exists("SoeAudio"):
		var apu: Object = ClassDB.instantiate("SoeAudio")
		print("PROBE SoeAudio state_size=", apu.state_size())
		apu.free()
	else:
		print("PROBE SoeAudio ABSENT (build the GDExtension first)")
	print("PROBE RESULT: ", "PASS" if fails == 0 else "FAIL %d" % fails)
	quit(1 if fails > 0 else 0)
