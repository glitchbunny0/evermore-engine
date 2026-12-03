## scene_zone.gd — the zone loader 90:8E95 as called by the scene change (mission port-035), transcribed over the
## original cells. Part of native/engine/scene; `sc` is the SceneChange that owns the WRAM image and the registers.
## Presentation work (VRAM tile/map uploads, CGRAM uploads, PPU registers) is a named event, not modelled.
extends RefCounted

const Rows = preload("res://engine/chain/rows.gd")   # port-051: the provider's rows (off unless the job sets them)

var sc  # SceneChange


func _init(owner) -> void:
	sc = owner


# ---- upload helpers (80:85FA CGRAM, 80:8650 VRAM): immediate DMA while the screen is off ($0106 bit 7), else the
# ---- NMI queues ($1290.. for colours, $013D.. for VRAM). The immediate path's INC/DEC of $0F3E/$0F3C nets zero.
func cgram_upload(xx: int) -> void:              # 80:85FA: dp $26/$28 source, dp $2E colour, X bytes
	sc.events.append(["cgram_upload", [sc.r16(0x26), sc.r8(0x28), sc.r8(0x2E), xx]])
	if (sc.r8(0x0106) & 0x80) != 0:
		if Rows.on:
			Rows.cgram_now(sc, (sc.r8(0x28) << 16) | sc.r16(0x26), sc.r8(0x2E), xx, Rows.ovr)
		return
	Rows.ovr = PackedByteArray()
	sc.w16(0x12, xx)
	var q: int = sc.r16(0x1290)
	sc.w8(0x1296 + q, sc.r8(0x28))
	sc.w16(0x1297 + q, sc.r16(0x2E))
	sc.w16(0x1294 + q, sc.r16(0x26))
	sc.w16(0x1299 + q, sc.r16(0x12))
	var n: int = (q + 7) & 0xFFFF
	if n >= 0xE0 and n < 0x8000:
		n = 0
	sc.w16(0x1290, n)


func vram_upload(xx: int) -> void:               # 80:8650: dp $26/$28 source, dp $2E VRAM word, X bytes
	sc.events.append(["vram_upload", [sc.r16(0x26), sc.r8(0x28), sc.r16(0x2E), xx]])
	if (sc.r8(0x0106) & 0x80) != 0:
		if Rows.on:
			Rows.vram_now(sc, (sc.r8(0x28) << 16) | sc.r16(0x26), sc.r16(0x2E), xx)
		return
	sc.w16(0x12, xx)
	var q: int = sc.r16(0x013D)
	sc.w8(0x013F + q, 0x80)
	sc.w8(0x0142 + q, sc.r8(0x28))
	sc.w16(0x0140 + q, sc.r16(0x26))
	sc.w16(0x0143 + q, sc.r16(0x2E))
	sc.w16(0x0145 + q, sc.r16(0x12))
	sc.w16(0x013D, (q + 8) & 0x01FF)


# ---- 90:8E95 ---------------------------------------------------------------------------------------------------------
func zone_load() -> void:
	nmi_enable_hook()                            # 80:8507
	sc.call_919795()
	sc.pool_boot()                               # 8F:B1DA
	for cell in [0x143C, 0x15CE, 0xC3, 0xC5, 0xC7, 0xC9, 0x14E6, 0x0F3A]:
		sc.w16(cell, 0)
	sc.w16(0x1078, 0x0006)
	sc.w16(0x0FAE, 0x0011)
	sc.w16(0x240F, 0x0048)
	sc.w16(0x2411, 0x0048)
	sc.w16(0x2413, 0x0068)
	sc.w16(0x2415, 0x0038)
	sc.w16(0x242F, 0x0080)
	sc.w16(0x2435, 0x0015)
	sc.w16(0x23C5, 0x2000)
	for cell in [0x23C1, 0x23C3, 0x23BF, 0x23CF, 0x23CD, 0x23C9]:
		sc.w16(cell, 0)
	sc.w16(0x22EB, sc.r16(0x22EB) & 0xFFFE)
	for cell in [0x242B, 0x242D, 0x23DB, 0x23DD, 0x0EB0, 0x0EB2, 0x0EB4, 0x0EB6]:
		sc.w16(cell, 0xFFFF)
	sc.w16(0x0F3C, sc.r16(0x0F3C) + 1)
	sc.w16(0x0F3E, sc.r16(0x0F3E) + 1)
	sc.w16(0x1436, 0xFFFF)
	if sc.r16(0x2441) == 0:
		sc.w16(0x2441, sc.r16(0x235F) & 0x00FF)
	if sc.r16(0x2443) == 0:
		sc.w16(0x2443, sc.r16(0x2363))
	colour_fill()                                # 90:CBCD
	# the zone block: long pointer at $A0:FDE5 + 4 * zone into dp $8B..$8D
	var xx: int = (sc.r16(0x0ADB) << 2) & 0xFFFF
	sc.w16(0x8B, sc.rom16(0xA0FDE5 + xx))
	sc.w16(0x8C, sc.rom16(0xA0FDE6 + xx))
	sc.w8(0x58, 0x7F)
	var y := 0
	sc.w16(0x0F88, _b(y)); y += 1
	sc.w16(0x0F8A, _b(y)); y += 1
	var b2: int = _b(y); y += 1
	sc.w16(0x08EE, b2)
	sc.w16(0x0F48, b2 << 1)
	var aa: int = (b2 << 4) & 0xFFFF
	sc.w16(0x23ED, aa)
	sc.w16(0x08F2, aa)
	sc.w16(0x08F6, (aa - 0x0100) & 0xFFFF)
	sc.w16(0x23E9, 0)
	var b3: int = _b(y); y += 1
	sc.w16(0x08F0, b3)
	aa = (b3 << 4) & 0xFFFF
	sc.w16(0x23EF, aa)
	sc.w16(0x08F4, aa)
	sc.w16(0x08F8, (aa - 0x00E0) & 0xFFFF)
	sc.w16(0x23EB, 0)
	sc.w16(0x0F4A, 0x000E)
	sc.w16(0x0F4C, 0x0007)
	sc.w16(0x0F4E, (sc.r16(0x08F2) - 0x000E) & 0xFFFF)
	sc.w16(0x0F50, (sc.r16(0x08F4) - 0x0007) & 0xFFFF)
	for cell in [0x2417, 0x2419, 0x241B, 0x241D]:
		sc.w16(cell, 0)
	# SEP #$20 with A = 0: 8-bit stores of 0
	sc.w8(0x0879, 0)
	sc.events.append(["ppu", [0x2106, 0]])
	sc.w8(0x22FA, 0)
	sc.w8(0x22FB, 0)
	sc.w16(0x0B51, y)
	var bb: int = _b(y); y += 1
	sc.events.append(["ppu", [0x212C, bb]])
	sc.w8(0x0F82, bb)
	bb = _b(y); y += 1
	sc.events.append(["ppu", [0x212D, bb]])
	sc.w8(0x0F83, bb)
	bb = _b(y); y += 1
	sc.events.append(["ppu", [0x2131, bb]])
	sc.w8(0x0F84, bb)
	bb = _b(y); y += 1
	sc.events.append(["ppu", [0x2130, bb]])
	sc.w8(0x0F85, bb)
	bb = _b(y); y += 1
	sc.w8(0x241F, bb)
	# REP #$21: 16-bit, carry clear; the four adds below chain their carries (ADC without CLC)
	sc.w16(0x0F86, _w(y)); y += 2
	y += 2
	sc.w16(0x1064, _w(y))
	y += 2
	sc.w16(0x1067, sc.r16(0x8C))
	var sum: Array = sc.add16(y, sc.r16(0x8B), 0)
	sc.w16(0x1066, sum[0])
	sum = sc.add16(y, sc.r16(0x1064), sum[1])
	y = sum[0]
	sc.w16(0x1069, _w(y))
	y += 2
	sc.w16(0x106C, sc.r16(0x8C))
	sum = sc.add16(y, sc.r16(0x8B), sum[1])
	sc.w16(0x106B, sum[0])
	y = int(sc.add16(y, sc.r16(0x1069), sum[1])[0])
	sc.w16(0x2437, 0)
	sc.w16(0x0F8C, 0)
	sc.w16(0x0F9E, y)
	zone_colours()                               # 90:D043
	# the 3-byte entries after the colour records: 90:D532 per entry
	y = sc.r16(0x0F9E)
	aa = (_b(y) << 1) & 0xFFFF
	y = int(sc.add16(aa, sc.r16(0x0F9E), 1)[0])
	sc.w16(0x0FA0, y)
	var cnt: int = _b(y)
	y += 1
	if cnt != 0:
		xx = cnt
		while true:
			var w0: int = _w(y)
			y += 1
			sc.w16(0x04, w0)
			sc.w16(0x02, (w0 & 0x0070) >> 3)
			sc.w16(0x04, sc.r16(0x04) & 0x000F)
			sc.w16(0x06, _b(y)); y += 1
			sc.w16(0x08, _b(y)); y += 1
			light_entry()                        # 90:D532
			xx -= 1
			if xx == 0:
				break
	# ALPHA (the tile list, format 3) to $7F:C300, prefix sums in place
	var sum2: Array = sc.add16(y, 0x0002, 0)
	aa = sum2[0]
	sc.w16(0x0FA2, aa)
	sum2 = sc.add16(aa, _w(y), sum2[1])
	var p1: int = sum2[0]
	y += 2
	sc.w16(0x37, sc.r16(0x8C))
	sc.w16(0x36, sc.add16(y, sc.r16(0x8B), sum2[1])[0])
	y += 1
	var count: int = _w(y) >> 1
	sc.w16(0x3B, 0x7FC3)
	sc.w16(0x3A, 0xC300)
	sc.decompress()                              # 8C:9C22
	prefix_sums(count)                           # 90:8E85
	y = p1
	sc.w16(0x106E, _b(y))
	y += 1
	sc.w16(0xA8, sc.r16(0x8C))
	var sum3: Array = sc.add16(y, 0x0002, 0)
	sc.w16(0xA7, sc.add16(sum3[0], sc.r16(0x8B), sum3[1])[0])
	sum3 = sc.add16(y, 0x0002, 0)
	y = int(sc.add16(sum3[0], _w(y), sum3[1])[0])
	aa = _w(y)
	y += 1
	sc.w16(0x0FA4, y)
	aa &= 0x00FF
	sc.w16(0x0FB0, aa)
	aa = (aa << 1) & 0xFFFF
	sc.w16(0x12, y)
	aa = int(sc.add16(aa, y, 0)[0])
	y = aa
	aa = (aa + 2) & 0xFFFF
	sc.w16(0x0FA6, aa)
	aa = int(sc.add16(aa, _w(y), 0)[0])
	y = aa
	aa = (aa + 2) & 0xFFFF
	sc.w16(0x0FC8, aa)
	aa = int(sc.add16(aa, _w(y), 0)[0])
	aa = (aa + 2) & 0xFFFF
	sc.w16(0x0FA8, aa)
	sc.w16(0x0FC6, _b(sc.r16(0x0FC8)))
	y = sc.r16(0x0FA8) + 1
	var gw: int = _w(y)
	sc.w16(0x0FAC, (int(gw / 3) << 2) & 0xFFFF)          # $4204/$4206 divide by 3, quotient x4
	sc.hw_q = int(gw / 3)
	sc.hw_r = gw % 3
	# BETA (the grid, format 7) to $7F:0000
	sc.w16(0x37, sc.r16(0x8C))
	sc.w16(0x3B, 0x7F00)
	y = sc.r16(0x0FA6)
	sc.w16(0x36, sc.add16(y, sc.r16(0x8B), 0)[0])
	sc.w16(0x3A, 0)
	y += 1
	sc.w16(0x0FAA, _w(y))
	sc.decompress()
	# GAMMA (the record table, format 3) to $7F:[$0FAA]
	sc.w16(0x36, sc.add16(sc.r16(0x8B), sc.r16(0x0FA8), 0)[0])
	sc.w16(0x3A, sc.r16(0x0FAA))
	sc.decompress()
	table_build()                                # 90:91A7..924D (the VRAM round trip)
	sc.w16(0xAB, sc.r16(0x8C))
	y = (sc.r16(0x0FA8) - 2) & 0xFFFF
	aa = int(sc.add16(sc.r16(0x0FA8), _w(y), 0)[0])
	sc.w16(0xAA, sc.add16(aa, sc.r16(0x8B), 0)[0])
	upload_buffers_reset()                       # 90:A325
	sc.w16(0x27, 0x7FC3)
	sc.w16(0x26, 0xC300)
	sc.w16(0x2E, 0x2000)
	tile_list(count)                             # 90:9350
	anim_setup()                                 # 90:A0B7
	aa = (sc.r16(0x0FC6) << 3) & 0xFFFF
	sc.w16(0x0FCA, sc.add16(aa, sc.r16(0x0FAA), 0)[0])
	sc.events.append(["ppu", [0x2121, 0]])
	sc.events.append(["ppu", [0x2122, 0]])
	sc.events.append(["ppu", [0x2122, 0]])
	if Rows.on:                                  # 90:929A / 929D / 92A0: STZ $2121, STZ $2122 twice (8-bit A)
		Rows.store_row(sc, 0x90929A, 0x2121, "stz", 0, 0, 0, 1, 1)
		Rows.store_row(sc, 0x90929D, 0x2122, "stz", 0, 0, 0, 1, 1)
		Rows.store_row(sc, 0x9092A0, 0x2122, "stz", 0, 0, 0, 1, 1)
	sc.call_808E99()
	object_colours()                             # 90:CC1F
	sc.call_8CAED7()
	sc.w16(0x0B29, sc.r16(0x0B29) & ~0x0002 & 0xFFFF)
	sc.call_8F8979()
	sc.w16(0x0F3C, (sc.r16(0x0F3C) - 1) & 0xFFFF)
	sc.w16(0x0F3E, (sc.r16(0x0F3E) - 1) & 0xFFFF)
	var mode: int = sc.r8(0x241F)
	sc.zone_mode(mode)                           # JSR ($8E79,X), X = 2 x $241F


func _b(yy: int) -> int:
	return sc.ind_long_y8(0x8B, yy)


func _w(yy: int) -> int:
	return sc.ind_long_y16(0x8B, yy)


func nmi_enable_hook() -> void:                  # 80:8507
	sc.events.append(["ppu", [0x4200, 0x81]])
	sc.w8(0x0E6D, 0x81)
	sc.w16(0x012D, 0x0080)
	sc.w16(0x012B, 0x858B)


func colour_fill() -> void:                      # 90:CBCD: fixed-source CGRAM fill from colour $10, then the cells
	sc.events.append(["cgram_fill", [0x10, 0x01E0]])
	if Rows.on:                                  # 90:CBDC STX $2121 (#$10), 90:CBF1 STX $420B: fixed 80:8000 x $1E0
		Rows.store_row(sc, 0x90CBDC, 0x2121, "stx", 0, 0x10, 0, 0, 1)
		Rows.set_channel(1, 0x08, 0x22, 0x808000, 0x01E0)
		Rows.store_row(sc, 0x90CBF1, 0x420B, "stx", 0x01E0, 0x02, 0, 0, 1)
	for cell in [0x1290, 0x1292, 0x127A, 0x127C, 0x127E, 0x1280, 0x1284, 0x1282, 0x1286, 0x1288]:
		sc.w16(cell, 0)
	var xx := 0x1E
	while xx >= 0:
		sc.w16(0x13D4 + xx, 0)
		xx -= 2


func zone_colours() -> void:                     # 90:D043
	var start: int = sc.r16(0x2437)
	sc.w16(0x0F8C, start)
	var y: int = sc.r16(0x0F9E)
	var aa: int = int(sc.sub16(_b(y), sc.r16(0x0F8C), 1)[0])
	if aa == 0 or (aa & 0x8000) != 0:
		return
	var n: int = aa
	if ((aa - 8) & 0x8000) == 0:
		n = 7
	aa = (sc.r16(0x0F8C) << 1) & 0xFFFF
	y = int(sc.add16(aa, sc.r16(0x0F9E), 1)[0])
	sc.w16(0x26, 0x61A7)
	sc.w8(0x28, 0x7E)
	sc.wmadd = 0x161A7 & 0x0FFFF
	var recs := []
	for k in range(n):
		recs.append(_w(y))
		y += 2
	sc.events.append(["cgram_stage", recs])        # 32 bytes per record from $9D:(w << 5) + $C323 to $7E:61A7..
	var yy: int = _b(sc.r16(0x0F9E))
	yy = (yy << 4) & 0xFFFF
	sc.w16(0x2E, 0x10)
	if Rows.on:
		# port-051: the staging 7E:61A7.. is an event here; the provider's CGRAM row carries its bytes (32 per record
		# from 9D:C323 + (w << 5), the 90:D0A3 WMDATA DMA's source)
		var nb: int = (yy << 1) & 0xFFFF
		var st: PackedByteArray = (sc.ram as PackedByteArray).slice(0x61A7, 0x61A7 + nb)
		var j := 0
		for w in recs:
			for k in 32:
				if j < st.size():
					st[j] = sc.rom8(0x9D0000 | ((0xC323 + (int(w) << 5) + k) & 0xFFFF))
				j += 1
		Rows.ovr = st
	cgram_upload((yy << 1) & 0xFFFF)


func light_entry() -> void:                      # 90:D532 (8-bit A, carry set by SEP #$21)
	var xx: int = sc.r16(0x02)
	var yy: int = ((sc.r8(0x02) << 3) & 0xFF) + sc.r8(0x04)       # the ASLs leave the carry clear
	yy = (yy & 0xFF) | (sc.r16(0x02) & 0xFF00)
	if sc.r8(0x13D4 + xx) != 0:
		if (yy & 0xFF) != sc.r8(0x1374 + xx):
			xx += 1
			if (yy & 0xFF) != sc.r8(0x1374 + xx):
				if sc.r8(0x13D4 + xx) != 0:
					xx -= 2
	sc.w8(0x1374 + xx, yy & 0xFF)
	var v8: int = sc.r8(0x08)
	sc.w8(0x13D4 + xx, v8)
	if (v8 & 0x80) == 0:
		sc.w8(0x13F4 + xx, v8)
		sc.w8(0x13B4 + xx, sc.r8(0x06))
		sc.w8(0x1394 + xx, 0)
	else:
		sc.w8(0x13F4 + xx, ((v8 - 1) & 0xFF) ^ 0xFF)
		sc.w8(0x1394 + xx, sc.r8(0x06))
		sc.w8(0x13B4 + xx, 0)


func prefix_sums(count: int) -> void:            # 90:8E85: words at [$3A] become running sums
	var p: int = sc.r8(0x3A) | (sc.r8(0x3B) << 8) | (sc.r8(0x3C) << 16)
	var s := 0
	for k in range(count):
		var a24: int = (p + 2 * k) & 0xFFFFFF
		s = (s + sc.bus16(a24)) & 0xFFFF
		sc.bus_w8(a24, s & 0xFF)
		sc.bus_w8((a24 + 1) & 0xFFFFFF, s >> 8)


func table_build() -> void:                      # 90:91A7..924D: the LZ output read back through VRAM as table rows
	if sc.zone_table.is_empty():                 # port-104: a zone without imported images builds its rows here
		sc.zone_table = table_rows(sc.zone_gamma)
	var tb: PackedByteArray = sc.zone_table
	var base: int = sc.r16(0x0FAA)
	var gw: int = _w(sc.r16(0x0FA8) + 1)
	var rows: int = int(gw / 6)
	sc.events.append(["vram_roundtrip", [base, gw]])
	for k in range(rows * 8):
		if k < tb.size():
			sc.w8(0x10000 + base + k, tb[k])
	sc.w16(0x12, rows)
	sc.w16(0x14, 4)
	sc.hw_q = rows
	sc.hw_r = gw % 6


func upload_buffers_reset() -> void:             # 90:A325
	sc.w16(0x0FB2, 0)
	sc.w16(0xB0, 0)
	sc.w16(0x1172, 0)
	sc.w16(0x1174, 0)
	var f0: int = sc.rom8(0x808000)                # fixed-source DMA (mode $08) of the byte at 80:8000 -> $7E:1080
	for k in range(0xA0):
		sc.w8(0x1080 + k, f0)
	var fill: int = sc.rom8(0x808DB1)              # fixed-source DMA of the byte at 80:8DB1 -> $7E:1120 (80 bytes)
	for k in range(0x50):
		sc.w8(0x1120 + k, fill)


func tile_list(n: int) -> void:                  # 90:9350: n tile loads from the word list at [$26]
	var y := 0
	var xx: int = n
	while xx != 0:
		var t: int = sc.ind_long_y16(0x26, y)
		sc.tile_load(t)                           # 8C:CC4F (VRAM; leaves dp $2E = dest | $0100)
		var aa: int = (sc.r16(0x2E) - 0x00E0) & 0xFFFF
		if (aa & 0x0100) != 0:
			aa = (aa + 0x0100) & 0xFFFF
		sc.w16(0x2E, aa)
		y += 2
		xx -= 1


## port-147: 90:92F5..932F, the middle of 90:92CC (the zone's picture again after a full screen, the screen off):
## the zone's tile list (ALPHA, format 3) decoded again to $7F:C300 and summed in place (90:8E85), its tiles loaded
## to VRAM from $2000 (90:9350), then the animated tiles' current frames (90:A146). `carry` is the carry 90:D043
## left (the original adds the zone's offset with it).
func tiles_again(carry: int) -> void:
	var y: int = sc.r16(0x0FA2)
	sc.w16(0x37, sc.r16(0x8C))
	sc.w16(0x36, sc.add16(y, sc.r16(0x8B), carry)[0])
	var count: int = _w(y + 1) >> 1
	sc.w16(0x3B, 0x7FC3)
	sc.w16(0x3A, 0xC300)
	var src: int = sc.r8(0x36) | (sc.r8(0x37) << 8) | (sc.r8(0x38) << 16)
	sc.decompress()                              # 8C:9C22
	# the decoder's control-bit mask (dp $0E, 8C:9C9C: the table 8C:9DDB by the bit's place in its byte) stays at the
	# end token's flag bit
	var end_flag: int = fmt3_end_flag(func(k: int) -> int: return sc.rom8(0xC00000 | (((src & 0x3FFFFF) + k) & 0x3FFFFF)))
	if end_flag >= 0:
		sc.w16(0x0E, 0x8000 >> (end_flag & 7))
	prefix_sums(count)                           # 90:8E85
	sc.w16(0x27, 0x7FC3)
	sc.w16(0x26, 0xC300)
	sc.w16(0x2E, 0x2000)
	tile_list(count)                             # 90:9350
	anim_tiles()                                 # 90:A146


## 90:A146: each of the zone's $106E animated tiles: its current frame (by its step byte $4FE6+n through the zone's
## animation lists at [$A7]) from the frame table in bank $EF, two $40-byte uploads to its VRAM slot ($1070 + n,
## 32 words each, the second $100 words on).
func anim_tiles() -> void:
	var n: int = sc.r16(0x106E)
	var k := 0
	while k != n:
		var step: int = sc.r8(0x4FE6 + k)
		sc.w16(0x12, step)
		var at: int = (step * 3 + 1 + sc.ind_long_y16(0xA7, (((k << 1) + 1) << 1) & 0xFFFF)) & 0xFFFF
		var frame: int = sc.ind_long_y16(0xA7, at)
		sc.w16(0x12, frame)
		var row: int = (((frame << 1) & 0xFFFF) + frame + ((frame >> 15) & 1)) & 0xFFFF
		sc.w16(0x27, _ef16(row + 1))
		sc.w16(0x26, (_ef16(row) + 1) & 0xFFFF)
		var slot: int = ((k + sc.r16(0x1070)) << 5) & 0xFFFF
		sc.w16(0x12, slot)
		sc.w16(0x2E, (slot & 0x00E0) | ((slot << 1) & 0xFE00))
		vram_upload(0x40)                        # 80:8650
		# the add takes the carry out of the slot's last shift
		sc.w16(0x26, (sc.r16(0x26) + 0x40 + ((slot >> 15) & 1)) & 0xFFFF)
		sc.w16(0x2E, sc.r16(0x2E) | 0x0100)
		vram_upload(0x40)                        # 80:8650
		k = (k + 1) & 0xFFFF


func _ef16(at: int) -> int:
	return sc.rom8(0xEF0000 | (at & 0xFFFF)) | (sc.rom8(0xEF0000 | ((at + 1) & 0xFFFF)) << 8)


func anim_setup() -> void:                       # 90:A0B7
	sc.w16(0x26, 0)
	sc.w16(0x28, 0xFFFF)
	var d: int = sc.r16(0x2E) >> 5
	sc.w16(0x1070, d & 0x0007)
	sc.w16(0x1070, sc.r16(0x1070) | ((d >> 1) & 0xFFF8))
	sc.w16(0x14, (sc.r16(0x106E) << 1) & 0xFFFF)
	var xx := 0
	while xx != sc.r16(0x14):
		var yy: int = (xx << 1) & 0xFFFF
		var aa: int = sc.ind_long_y16(0xA7, yy) & 0x00FF
		if aa != sc.r16(0x28):
			sc.w16(0x28, aa)
			var q: int = sc.r16(0x26)
			sc.w16(0x507D + q, yy)
			sc.w16(0x26, q + 2)
		yy = xx >> 1
		sc.w8(0x5018 + yy, 0)
		sc.w8(0x4FE6 + yy, 0)
		sc.w8(0x504A + yy, 0xFF)
		yy = ((xx + 1) << 1) & 0xFFFF
		yy = sc.ind_long_y16(0xA7, yy)
		yy = (yy + 1) & 0xFFFF
		sc.w16(0x1A000 + xx, sc.ind_long_y16(0xA7, yy))
		xx += 2
	sc.w16(0x507D + sc.r16(0x26), 0xFFFF)
	sc.w8(0x504A + sc.r16(0x106E), 0xFF)
	sc.w16(0x26, 0xA000)
	sc.w16(0x28, 0x007F)
	tile_list(sc.r16(0x106E))


func object_colours() -> void:                   # 90:CC1F (CGRAM staging $62A5.. and uploads: presentation)
	for cell in [0x1434, 0x127A, 0x127C, 0x127E, 0x1280, 0x1284, 0x1282]:
		sc.w16(cell, 0)
	sc.w16(0x1286, sc.r16(0x0A2F))
	palette_copy(sc.r16(0x0A2F), 0x000C)          # 90:CF5D
	sc.w16(0x1288, sc.r16(0x0A79))
	palette_copy(sc.r16(0x0A79), 0x000E)
	sc.w16(0x26, 0x6303)
	sc.w16(0x28, 0x007E)
	sc.w16(0x2E, 0x00BE)
	cgram_upload(0x0002)


func palette_copy(rec: int, slot: int) -> void:  # 90:CF5D -> 90:CFDB: 15 colours of the record to colour 8*slot+$81
	sc.w16(0x26, (rec + 2) & 0xFFFF)
	sc.w16(0x28, 0x0090)
	sc.w16(0x2E, ((slot << 3) + 0x81) & 0xFFFF)
	cgram_upload(0x1E)


# ---- 8C:9C22's two stream decoders, over the ROM at run time (port-104) -------------------------------------------
# A zone the scene importer did not list (the prologue's zone 2) has no decoded images in the gen root: the
# decompressor runs here on the zone block's streams as the original does. The laws are port-027's importer decode
# (staging fmt3.decode_stream, the format-7 machine, staging table.build_table), restated as engine logic; on every
# imported zone they give the importer's bytes (scene/test_prologue.gd compares all four images).

## Format 3 (8C:9C5E): after the 3-byte header (format id, output length LE) one bit stream, most significant bit
## first: flag 1 = the next 8 bits are an output byte; flag 0 = a 16-bit token, top 12 bits t, low 4 bits c: t = 0
## ends the stream, else c + 2 bytes come from the 4 KiB ring at t - 1 + k. Every output byte also enters the ring at
## (output position mod 4096). `read` maps a stream byte index to its ROM byte.
static func fmt3_decode(read: Callable) -> PackedByteArray:
	var length: int = int(read.call(1)) | (int(read.call(2)) << 8)
	var body := PackedByteArray()
	body.resize((9 * length + 17) / 8 + 4)          # a literal costs 9 bits, a copy of 2+ bytes 17, the end 17
	for k in range(body.size()):
		body[k] = int(read.call(3 + k))
	var ring := PackedByteArray()
	ring.resize(4096)
	var out := PackedByteArray()
	var bit := 0
	while true:
		var flag: int = _bits(body, bit, 1)
		bit += 1
		if flag == 1:
			var literal: int = _bits(body, bit, 8)
			bit += 8
			if out.size() >= length:
				return PackedByteArray()        # output past the header's length: refused (empty image)
			ring[out.size() & 0x0FFF] = literal
			out.append(literal)
			continue
		var token: int = _bits(body, bit, 16)
		bit += 16
		var start: int = token >> 4
		if start == 0:
			break
		var count: int = (token & 0x0F) + 2
		if out.size() + count > length:
			return PackedByteArray()
		for k in range(count):
			var b: int = ring[(start - 1 + k) & 0x0FFF]
			ring[out.size() & 0x0FFF] = b
			out.append(b)
	if out.size() != length:
		return PackedByteArray()
	return out


## port-147: the bit place of a format-3 stream's last flag (the end token's), walking the stream as fmt3_decode
## does; -1 for a stream fmt3_decode refuses.
static func fmt3_end_flag(read: Callable) -> int:
	var length: int = int(read.call(1)) | (int(read.call(2)) << 8)
	var body := PackedByteArray()
	body.resize((9 * length + 17) / 8 + 4)
	for k in range(body.size()):
		body[k] = int(read.call(3 + k))
	var produced := 0
	var bit := 0
	while true:
		var flag_at := bit
		var flag: int = _bits(body, bit, 1)
		bit += 1
		if flag == 1:
			bit += 8
			produced += 1
			if produced > length:
				return -1
			continue
		var token: int = _bits(body, bit, 16)
		bit += 16
		if token >> 4 == 0:
			return flag_at if produced == length else -1
		produced += (token & 0x0F) + 2
		if produced > length:
			return -1
	return -1


static func _bits(body: PackedByteArray, at: int, n: int) -> int:
	var v := 0
	for i in range(n):
		var q: int = at + i
		if (q >> 3) >= body.size():
			return 0
		v = (v << 1) | ((body[q >> 3] >> (7 - (q & 7))) & 1)
	return v


## Format 7 (8C:9EFA): the grid. A fresh 64 KiB image; the identity init (8C:9EFA..9F2D) writes groups+1 eight-byte
## groups of the same word from `base` (the word steps by 8 plus the carry of the previous add: the branch target
## 8C:9F1C sits after the CLC); then each grid word up to `base` comes from a 5-bit class (8C:9F72 reader, table
## 8C:A08C): the record word +2 of the last word (classes 0/1), +4 of the fold record (2/0), +6 of the last word
## (2/1), the next fresh record (3: cursor dp $0C, one-hot width dp $10/$14), a record by index (4..7) or the fold
## record (8..15); the folds 8C:9F88 / 8C:9F9F rewrite the record links. `read` maps a stream byte index (after the
## header) to its ROM byte; the result is the grid $7F:0000..base.
static func fmt7_decode(read: Callable, base: int, bound: int, groups: int, fresh: int) -> PackedByteArray:
	var mem := PackedByteArray()
	mem.resize(0x10000)
	var word: int = base
	var at: int = base
	var carry := 0
	for g in range(groups + 1):
		for j in range(4):
			mem[(at + 2 * j) & 0xFFFF] = word & 0xFF
			mem[(at + 2 * j + 1) & 0xFFFF] = (word >> 8) & 0xFF
		var t: int = word + 8 + carry
		word = t & 0xFFFF
		carry = t >> 16
		at = word
	var st := {"bit": 0, "pos": 0}                  # dp $0A (bit offset) and the stream byte position
	var last: int = base                            # dp $12
	var fold: int = base                            # dp $26
	var cursor: int = ((fresh << 3) + base) & 0xFFFF   # dp $0C
	var count: int = fresh                          # dp $0E
	var onehot := 1                                 # dp $10
	var width := 0                                  # dp $14
	var v: int = fresh
	while v != 0:
		onehot = (onehot << 1) & 0xFFFF
		width += 1
		v >>= 1
	var y := 0
	var steps := 0
	while y != base:
		steps += 1
		if steps > 0x100000:
			return PackedByteArray()
		var s: int = _fmt7_window(read, st)
		var cls: int = (s >> 11) & 0x1F
		var nib: int = cls >> 1
		var a := 0
		if nib <= 1:
			st["bit"] += 3
			a = _word(mem, last + 2)
		elif nib == 2 and (cls & 1) == 0:
			st["bit"] += 5
			a = _word(mem, fold + 4)
		elif nib == 2:
			st["bit"] += 5
			a = _word(mem, last + 6)
		elif nib == 3:
			st["bit"] += 4
			a = cursor
			cursor = (cursor + 8) & 0xFFFF
			count = (count + 1) & 0xFFFF
			if (count & onehot) != 0:
				onehot = (onehot << 1) & 0xFFFF
				width += 1
		elif nib <= 7:
			st["bit"] += 2
			_fmt7_step(st)
			var hi: int = (_fmt7_window(read, st) >> 8) & 0xFF
			var idx := 0
			if width < 9:
				st["bit"] += width
				idx = hi >> (8 - width)
			else:
				st["bit"] = (st["bit"] + 8) & 0xFFFF
				_fmt7_step(st)
				var lo: int = (_fmt7_window(read, st) >> 8) & 0xFF
				st["bit"] = (st["bit"] + width - 8) & 0xFFFF
				idx = ((hi << 8) | lo) >> (16 - width)
			a = (((idx << 3) & 0xFFFF) + base + ((idx >> 13) & 1)) & 0xFFFF
		else:
			st["bit"] += 1
			a = _word(mem, fold)
		_put_word(mem, y, a)
		if y >= bound:                              # 8C:9F88 CPY $2E: the fold record
			if a != _word(mem, fold + 4):
				_put_word(mem, fold + 4, _word(mem, fold))
				a = _word(mem, y)
			_put_word(mem, fold, a)
		if a != _word(mem, last + 6):                  # 8C:9F9F: the last word's record
			_put_word(mem, last + 6, _word(mem, last + 2))
			a = _word(mem, y)
		_put_word(mem, last + 2, a)
		last = a
		y = (y + 2) & 0xFFFF
		if ((y - bound) & 0x8000) == 0:
			fold = _word(mem, (y - bound) & 0xFFFF)
	return mem.slice(0, base)


static func _fmt7_step(st: Dictionary) -> void:
	if int(st["bit"]) >= 8:
		st["bit"] = int(st["bit"]) & 7
		st["pos"] = int(st["pos"]) + 1


## 8C:9F72: the next 16 stream bits (big-endian window, shifted left by the bit offset)
static func _fmt7_window(read: Callable, st: Dictionary) -> int:
	_fmt7_step(st)
	var p: int = int(st["pos"])
	var w: int = (int(read.call(p)) << 8) | int(read.call(p + 1))
	return (w << int(st["bit"])) & 0xFFFF


static func _word(mem: PackedByteArray, o: int) -> int:
	return mem[o & 0xFFFF] | (mem[(o + 1) & 0xFFFF] << 8)


static func _put_word(mem: PackedByteArray, o: int, v: int) -> void:
	mem[o & 0xFFFF] = v & 0xFF
	mem[(o + 1) & 0xFFFF] = (v >> 8) & 0xFF


## 90:91A7..924D's rows: the GAMMA output is plane-major (record r's words at r, R + r and 2R + r, R = length / 6);
## the table row r (8 bytes) holds those three words and a zero word
static func table_rows(payload: PackedByteArray) -> PackedByteArray:
	var records: int = payload.size() / 6
	var tb := PackedByteArray()
	tb.resize(8 * records)
	for r in range(records):
		for p in range(3):
			var off: int = 2 * (records * p + r)
			tb[8 * r + 2 * p] = payload[off]
			tb[8 * r + 2 * p + 1] = payload[off + 1]
	return tb
