extends SceneTree

## M108 — kernel-loop host driver: the ported kernel loop driven through
## the M095 host machinery (SoeAudio GDExtension over libsoe_audio), with
## every $0BF3 dispatcher boundary digested under the M102 v1.1 contract
## and judged downstream by the M105-hardened framediff_report.py.
##
## Mirrors audio/tools/frame_loop.cpp EXACTLY (the x-check compares the
## two D-streams byte-for-byte):
##   - splice law: rows after the LAST `hit <spliceFrame>` marker;
##   - row semantics (parity_run M092 r3): write rows run K then land the
##     port write (any rc != 0 aborts); hit rows set the frame label then
##     run K (rc 2 WAI/STP aborts, rc 1 unexpected halt aborts); eof rows
##     run the strtoull-head tail (rc != 0 aborts); NO halt at boundaries;
##   - boundary numbering: count from 1 at the first post-splice $0BF3
##     arrival (boundaryBase = 0 — the union carries boundaries from 1;
##     CP3 law). The digest placement mirrors the C hook's
##     instruction-start check: a run begun with PC=$0BF3 digests the
##     boundary FIRST (state at PC=$0BF3, no instructions executed).
##   - digest (v1.1, UNCHANGED): FNV-1a-64 over [boundary LE64,
##     (pc<<16|y<<8|a) LE64, (x<<56|s<<48|p<<40|0x4D32) LE64,
##     APU RAM 65,536 B, DSP regs 128 B, smp io+timer span 75 B
##     (state blob [0,75))]. D-line: `D <b> <frame> <D16> <pc4> <ya4>
##     <x2> <s2> <p2>` (frame_loop.cpp format).
##
## Env (all required unless a default is shown):
##   SOE_KL_UNION        the harness union K-stream (build_union.py output)
##   SOE_KL_BOOTDIR      extract-law boot inputs (blocks.bin + ipl.rom.bin)
##   SOE_KL_SECDIR       the f325 splice sections (smp/dsp section bins)
##   SOE_KL_OUT          output prefix: <prefix>.framedigest + <prefix>.kloop.json
##   SOE_KL_SPLICE_FRAME default 325
##   SOE_KL_MAXROWS      default 10000000 (the M098 D5 law: no inherited
##                       convenience guard — sized per stream)
##
## Outputs are byte-deterministic (NO timestamps; M085 law). Exit 0 iff
## failures == 0. Usage:
##   godot --headless --path godot-host/project --script scripts/kernel_loop.gd

const PRIME := 1099511628211
const BASIS := 1469598103934665603
const OUT_DIR := "user://.."   #unused placeholder; paths come from env

var _failures := 0
var _apu: Object = null
var _v2_on := false          #M112: SOE_KL_V2=1 -> also emit the v2 column
var _out2: FileAccess = null #<prefix>.framedigest2 (D2 lines)
var _v2_last := ""           #v2 digest + regs tail of the boundary just
                             #digested (D-line 9-field shape, D2 tag)


func _fail(msg: String) -> void:
	push_error("kernel_loop: " + msg)
	_failures += 1


func fnv_hex(h: int) -> String:
	# Godot's %X prints a negative int64 as "-" + magnitude — normalize
	# through 32-bit halves (the probe proved this equals the C uint64).
	return "%08X%08X" % [(h >> 32) & 0xFFFFFFFF, h & 0xFFFFFFFF]


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		_fail("cannot open " + path + " (err %d)" % FileAccess.get_open_error())
		return ""
	return f.get_as_text()


func _strtoull_head(s: String) -> int:
	# C strtoull semantics for the eof-row tail (host_driver law mirror):
	# optional '-', digits; no digits -> 0.
	var i := 0
	var neg := false
	if i < s.length() and s[i] == "-":
		neg = true
		i += 1
	var v := 0
	while i < s.length() and s[i] >= "0" and s[i] <= "9":
		v = v * 10 + (s.unicode_at(i) - 48)
		i += 1
	return -v if neg else v


func _load_boot(bootdir: String) -> void:
	# frame_loop.cpp load_boot (parity_run M090 law, verbatim semantics):
	# blocks.bin = [len1 u16][pay1 sz1][len2 u16][pay2 sz2]; both payments
	# at $0700 (pay2 overwrites pay1); IPL at $FFC0; boot IPL reset
	# vector -> $0700.
	var f := FileAccess.open(bootdir + "/ipl.rom.bin", FileAccess.READ)
	if f == null:
		_fail("no " + bootdir + "/ipl.rom.bin")
		return
	var ipl := f.get_buffer(64)
	f.close()
	if ipl.size() != 64:
		_fail("short ipl")
		return
	f = FileAccess.open(bootdir + "/blocks.bin", FileAccess.READ)
	if f == null:
		_fail("no " + bootdir + "/blocks.bin")
		return
	var blocks := f.get_buffer(f.get_length())
	f.close()
	if blocks.size() < 8:
		_fail("short blocks")
		return
	var sz1 := blocks.decode_u16(0)
	var off2 := 4 + sz1
	var sz2 := blocks.decode_u16(off2)
	if sz1 != 212 or sz2 != 6112:
		_fail("bad block sizes %d/%d" % [sz1, sz2])
		return
	var pay1 := blocks.slice(4, 4 + sz1)
	var pay2 := blocks.slice(off2 + 4, off2 + 4 + sz2)
	var ram := PackedByteArray()
	ram.resize(65536)
	ram.fill(0)
	for i in pay1.size():
		ram[0x0700 + i] = pay1[i]
	for i in pay2.size():
		ram[0x0700 + i] = pay2[i]
	for i in 64:
		ram[0xFFC0 + i] = ipl[i]
	var bi := ipl.duplicate()
	bi[62] = 0x00
	bi[63] = 0x07   # reset vector -> $0700 (M090 boot law)
	_apu.power(bi, ram)


func _load_sections(secdir: String) -> bool:
	# frame_loop.cpp load_sections (the D1 overlay law): port blob
	# [smp 82 @0][dsp 82568 @75]; trailing 7 smp bytes have no port
	# counterpart (structurally unloaded — the CP0 exclusion).
	var f := FileAccess.open(secdir + "/smp.section.bin", FileAccess.READ)
	if f == null:
		_fail("no " + secdir + "/smp.section.bin")
		return false
	var smp := f.get_buffer(82)
	f.close()
	f = FileAccess.open(secdir + "/dsp.section.bin", FileAccess.READ)
	if f == null:
		_fail("no " + secdir + "/dsp.section.bin")
		return false
	var dsp := f.get_buffer(82568)
	f.close()
	if smp.size() != 82 or dsp.size() != 82568:
		_fail("bad section sizes %d/%d" % [smp.size(), dsp.size()])
		return false
	var need: int = _apu.state_size()
	var blob := PackedByteArray()
	blob.resize(need)
	blob.fill(0)
	for i in 82:
		blob[i] = smp[i]
	for i in 82568:
		blob[75 + i] = dsp[i]
	var rc: int = _apu.state_load(blob)
	if rc != need:
		_fail("state_load rc=%d need=%d" % [rc, need])
		return false
	return true


func _digest_boundary(bnum: int) -> String:
	# the v1.1 recipe, byte-order-identical to frame_loop.cpp's
	# dig()/dig64() sequence (little-endian 64-bit headers, then
	# apuram, dspregs, smp span [0,75) of the state blob).
	# M112: when _v2_on, the SAME fetched state also feeds the v2
	# (musical-state) accumulator — identical bytes except the smp span
	# skips the scheduler-internal exclusion set {20..27, 54..57,
	# 61..64, 68..71} (CoreThread::clock i64 + the three timer stage
	# u32s; BLA-187 option (a); layout pinned in mission-112 CP0). The
	# v1.1 accumulator's byte sequence is UNCHANGED either way.
	var st: Dictionary = _apu.spc_state()
	var pc: int = st["pc"]
	var a: int = st["a"]
	var x: int = st["x"]
	var y: int = st["y"]
	var s: int = st["s"]
	var p: int = st["p"]
	var h := BASIS
	for i in 8:
		h = (h ^ ((bnum >> (8 * i)) & 0xFF)) * PRIME
	var w1: int = (pc << 16) | (y << 8) | a
	for i in 8:
		h = (h ^ ((w1 >> (8 * i)) & 0xFF)) * PRIME
	var w2: int = (x << 56) | (s << 48) | (p << 40) | 0x4D32
	for i in 8:
		h = (h ^ ((w2 >> (8 * i)) & 0xFF)) * PRIME
	var h2 := BASIS
	if _v2_on:
		for i in 8:
			h2 = (h2 ^ ((bnum >> (8 * i)) & 0xFF)) * PRIME
		for i in 8:
			h2 = (h2 ^ ((w1 >> (8 * i)) & 0xFF)) * PRIME
		for i in 8:
			h2 = (h2 ^ ((w2 >> (8 * i)) & 0xFF)) * PRIME
	var ram: PackedByteArray = _apu.spcram()
	for i in 65536:
		h = (h ^ ram[i]) * PRIME
		if _v2_on:
			h2 = (h2 ^ ram[i]) * PRIME
	var regs: PackedByteArray = _apu.dspregs()
	for i in 128:
		h = (h ^ regs[i]) * PRIME
		if _v2_on:
			h2 = (h2 ^ regs[i]) * PRIME
	var blob: PackedByteArray = _apu.state_save()
	for i in 75:
		h = (h ^ blob[i]) * PRIME
	if _v2_on:
		for i in 75:
			var skip: bool = ((i >= 20 and i < 28) or (i >= 54 and i < 58) \
				or (i >= 61 and i < 65) or (i >= 68 and i < 72))
			if not skip:
				h2 = (h2 ^ blob[i]) * PRIME
		#D2 line payload: the v2 digest + the SAME regs tail as the D
		#line (frame_loop.cpp D2 lines carry the identical 9-field shape)
		_v2_last = "%s %04X %04X %02X %02X %02X" % [
			fnv_hex(h2), pc, (y << 8) | a, x, s, p]
	return "%s %04X %04X %02X %02X %02X" % [
		fnv_hex(h), pc, (y << 8) | a, x, s, p]


func _run() -> Dictionary:
	var report := {
		"mission": "M108",
		"component": "kernel-loop-host-driver",
		"digest_contract": "M102 frame digest v1.1 (unchanged)",
		"extension_state_size": 0,
		"splice_frame": 0,
		"rows_processed": 0,
		"writes": 0,
		"boundaries": 0,
		"digests": 0,
		"instr_run": 0,
		"instr_total": 0,
		"aborted": 0,
		"max_rows_cap": 0,
		"failures": 0,
	}
	if not ClassDB.class_exists("SoeAudio"):
		_fail("SoeAudio extension class not registered (build the GDExtension first, godot-host/README law)")
		return report
	_apu = ClassDB.instantiate("SoeAudio")
	report["extension_state_size"] = _apu.state_size()

	var union_path := OS.get_environment("SOE_KL_UNION")
	var bootdir := OS.get_environment("SOE_KL_BOOTDIR")
	var secdir := OS.get_environment("SOE_KL_SECDIR")
	var out_prefix := OS.get_environment("SOE_KL_OUT")
	var splice_frame := 325
	if OS.get_environment("SOE_KL_SPLICE_FRAME") != "":
		splice_frame = int(OS.get_environment("SOE_KL_SPLICE_FRAME"))
	var max_rows := 10000000
	if OS.get_environment("SOE_KL_MAXROWS") != "":
		max_rows = int(OS.get_environment("SOE_KL_MAXROWS"))
	report["splice_frame"] = splice_frame
	report["max_rows_cap"] = max_rows
	if union_path == "" or bootdir == "" or secdir == "" or out_prefix == "":
		_fail("SOE_KL_UNION / SOE_KL_BOOTDIR / SOE_KL_SECDIR / SOE_KL_OUT must all be set")
		return report

	var txt := _read_text(union_path)
	if txt == "" or _failures > 0:
		return report
	var lines := txt.split("\n")

	# pass 1: the LAST hit marker at splice_frame (frame_loop law)
	var splice_row := -1
	for i in range(lines.size()):
		if lines[i].begins_with("hit ") and int(lines[i].substr(4).split(" ")[0]) == splice_frame:
			splice_row = i
	if splice_row < 0:
		_fail("no hit %d marker in the union" % splice_frame)
		return report

	_load_boot(bootdir)
	if _failures == 0 and not _load_sections(secdir):
		pass
	if _failures > 0:
		return report

	var out_path := out_prefix + ".framedigest"
	var out := FileAccess.open(out_path, FileAccess.WRITE)
	if out == null:
		_fail("cannot write " + out_path)
		return report
	# M112: the optional v2 (musical-state) column, same D-line shape with
	# the D2 tag; OFF unless SOE_KL_V2=1 (default behavior byte-identical).
	_v2_on = OS.get_environment("SOE_KL_V2") == "1"
	if _v2_on:
		var out2_path := out_prefix + ".framedigest2"
		_out2 = FileAccess.open(out2_path, FileAccess.WRITE)
		if _out2 == null:
			_fail("cannot write " + out2_path)
			return report

	# pass 2: replay — the C semantics of soe_audio_run_instructions
	# (host/soe_audio.cpp L181) mirrored EXACTLY: the hook checks PC at
	# EVERY instruction start of every run ("for i<instructions: if
	# hook(pc) fire; smp.main()"), fires never halt (frame_loop's hook
	# returns false), K=0 runs check nothing, and an arrival fires
	# mid-K at its own instruction start while the K continues. The
	# per-instruction decomposition below ({check; run(1)} x K) is that
	# loop verbatim: run_instructions(1) executes exactly one
	# instruction (the extension registers no hooks), and the GDScript
	# PC check before it is the C's per-instruction hook check. Any
	# bulk-run shortcut is PROHIBITED: the smoke proved an arrival can
	# fire mid-K of a WRITE row (the D22 lesson — an 81,639-K span)
	# that the oracle never logged as a hit row.
	var trace_rows := OS.get_environment("SOE_KL_TRACE_ROWS")
	var tr_lo := -1
	var tr_hi := -1
	if trace_rows != "":
		var parts := trace_rows.split("-")
		tr_lo = int(parts[0])
		tr_hi = int(parts[1])
	var boundary := 0
	var cur_frame := -1
	var instr_run := 0
	var writes := 0
	var rows := 0
	var aborted := 0
	var digests := 0
	var row := splice_row
	while row < lines.size():
		row += 1
		if row >= lines.size() or row - splice_row > max_rows:
			break
		var line := lines[row]
		if line == "":
			continue
		rows += 1
		if tr_lo > 0 and rows >= tr_lo and rows <= tr_hi:
			print("TRACE row=%d line=%s pc=%04X" % [
				rows, line, _apu.spc_state()["pc"]])
		if line.begins_with("eof "):
			var k_eof := _strtoull_head(line.substr(4))
			if k_eof > 0:
				if _apu.spc_state()["pc"] == 0x0BF3:
					boundary += 1
					out.store_line("D %d %d %s" % [
						boundary, cur_frame, _digest_boundary(boundary)])
					if _v2_on:
						_out2.store_line("D2 %d %d %s" % [
							boundary, cur_frame, _v2_last])
					digests += 1
				var rce: int = _apu.run_instructions(k_eof)
				instr_run += k_eof
				if rce != 0:
					_fail("ABORT eof rc=%d" % rce)
					aborted = 1
					break
		elif line.begins_with("hit "):
			# frame_loop parse law: frame label = leading digits; skip
			# them + spaces; K = the rest.
			var rest := line.substr(4)
			var i := 0
			while i < rest.length() and rest[i] >= "0" and rest[i] <= "9":
				i += 1
			cur_frame = int(rest.substr(0, i))
			while i < rest.length() and rest[i] == " ":
				i += 1
			var k_hit := _strtoull_head(rest.substr(i))
			var abort_kind := 0
			for ii in range(int(k_hit)):
				if _apu.spc_state()["pc"] == 0x0BF3:
					boundary += 1
					out.store_line("D %d %d %s" % [
						boundary, cur_frame, _digest_boundary(boundary)])
					if _v2_on:
						_out2.store_line("D2 %d %d %s" % [
							boundary, cur_frame, _v2_last])
					digests += 1
				var rch: int = _apu.run_instructions(1)
				instr_run += 1
				if rch == 2:
					_fail("ABORT hit row %d WAI/STP" % row)
					abort_kind = 2
					break
				if rch == 1:
					_fail("ABORT hit row %d unexpected halt" % row)
					abort_kind = 1
					break
			if abort_kind != 0:
				aborted = 1
				break
		else:
			var fields := line.split(" ")
			if fields.size() < 4:
				_fail("unparsed row %d: %s" % [row, line])
				aborted = 1
				break
			var k := int(fields[3])
			var abort_w := 0
			for wi in range(k):
				if _apu.spc_state()["pc"] == 0x0BF3:
					boundary += 1
					out.store_line("D %d %d %s" % [
						boundary, cur_frame, _digest_boundary(boundary)])
					if _v2_on:
						_out2.store_line("D2 %d %d %s" % [
							boundary, cur_frame, _v2_last])
					digests += 1
				var rcw: int = _apu.run_instructions(1)
				instr_run += 1
				if rcw != 0:
					_fail("ABORT row %d rc=%d" % [row, rcw])
					abort_w = 1
					break
			if abort_w != 0:
				aborted = 1
				break
			_apu.port_write(fields[1].hex_to_int(), fields[2].hex_to_int())
			writes += 1
	out.close()
	report["rows_processed"] = rows
	report["writes"] = writes
	report["boundaries"] = boundary
	report["digests"] = digests
	report["instr_run"] = instr_run
	report["instr_total"] = _apu.instruction_count()
	report["aborted"] = aborted
	report["failures"] = _failures
	if _v2_on:
		_out2.close()
		report["v2_digest_contract"] = "M112 dual report v2 (musical-state): " \
			+ "v1.1 recipe with the smp span reduced to the 55 bytes pan75 " \
			+ "minus {20..27, 54..57, 61..64, 68..71} (CoreThread::clock i64 " \
			+ "+ timer stage u32s; BLA-187 option a)"
		report["v2_digests"] = digests
	var jr := FileAccess.open(out_prefix + ".kloop.json", FileAccess.WRITE)
	jr.store_string(JSON.stringify(report, "\t") + "\n")
	jr.close()
	print("kernel_loop: done boundaries=%d digests=%d writes=%d instr=%d rows=%d aborted=%d failures=%d -> %s.framedigest" % [
		boundary, digests, writes, instr_run, rows, aborted, _failures, out_prefix])
	if _apu != null:
		_apu.free()
		_apu = null
	return report


func _initialize() -> void:
	var report := _run()
	print("kernel_loop: failures=%d" % report["failures"])
	quit(1 if report["failures"] > 0 else 0)
