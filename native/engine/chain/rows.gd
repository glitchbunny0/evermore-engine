## rows.gd — the provider's event rows emitted by the native run (mission port-051).
##
## A static sink the register-file hosts, the semantic routines and the runner write into while the runner's job switch
## `provider_rows` is on (`on`); off, every entry point returns at once and nothing is kept (the landed behaviour).
## The rows are capture-format-2 rows (native/checks/demo_picture_check.py capture writes the same keys and value forms):
##   store       a store to a provider port (VMAIN/VMADD/VMDATA, CGADD/CGDATA, MDMAEN; since port-092 also the picture
##               layout and screen registers OBSEL, BGMODE, MOSAIC (port-100), BG1SC..BG3SC, BG12NBA/BG34NBA, TM/TS, CGWSEL/CGADSUB,
##               COLDATA) outside the NMI handler:
##               f, kind, pc (the block label where the store's own address is not known), reg, op, a, x, y, mf, xf;
##               a native row also carries v (the stored value) and w (its width in bytes), which the provider reads;
##               a store made through `io` derives the capture columns from v and w (the value in the column its op
##               stores from, the width flag of that column; the other columns 0);
##               an MDMAEN row adds dma (the $4300..$437F file as the stores left it) and src (per enabled channel
##               with a WRAM source to VRAM/CGRAM/OAM: the source bytes read at the store)
##   oam_ship    8082E9 (the runner, from the boundary image the NMI runs on: data = 7E:AC42 x $220)
##   oam_clear   808F11 (data empty)
##   screen_set  8CE610 (data = 7E:235B x 4), screen_rst 8CE648 (data = 7E:0F82 x 4)
##   rub         port-100: the name screen's rub-out 8CACE6 (writes: the bank-$7F buffer stores; hit_b, b)
##   glyph / win_fill  the text calls 8CA960 / 8CB2F2 at their entry with a, y, db, d, rec, ret, hit_b, b (glyph adds
##               pen_x, pen_row, wtab, rows, gsize, font); a call's row is released once its return is seen (b), in
##               call order, like the capture's.
## `label` is the frame label of a row made now: the runner keeps it at (the next boundary's label - 1); `nxt` is that
## next boundary's label (hit_b / b of the text calls). Reads made here never touch a host's read bookkeeping.
extends RefCounted

const PORTS := [0x2115, 0x2116, 0x2117, 0x2118, 0x2119, 0x2121, 0x2122, 0x420B,
	0x211A, 0x211B, 0x211C, 0x211D, 0x211E, 0x211F, 0x2120, 0x210D, 0x210E,
	0x2101, 0x2105, 0x2106, 0x2107, 0x2108, 0x2109, 0x210B, 0x210C, 0x212C, 0x212D, 0x2130, 0x2131, 0x2132]
const TILE_LOADER := [0x8CCC4F, 0x8CD000]   # the zone tile loader: import_zone's words stand for its stores
const TEXT_REC := 0x30

static var on := false
static var rows: Array = []
static var label := 0
static var nxt := 0
static var pc := 0
static var dma := PackedByteArray()
static var tq: Array = []                   # text calls in call order: [row, ret, open]
static var census: Dictionary = {}
static var tiles := false                 # port-106: the zone loader's tile loads as rows (the prologue's zones)
static var ovr := PackedByteArray()         # a semantic routine's staged source bytes (its WRAM staging is an event)


static func start() -> void:
	on = true
	rows = []
	tq = []
	census = {}
	dma = PackedByteArray()
	dma.resize(0x80)
	dma.fill(0xFF)


static func take() -> Array:
	var r := rows
	rows = []
	return r


static func _count(k: String) -> void:
	census[k] = int(census.get(k, 0)) + 1


## a WRAM byte of a memory surface without side effects: a host (own / view / mem dictionaries) or a scene image (ram)
static func peek(h, o: int) -> int:
	o &= 0x1FFFF
	if h == null:
		return 0
	if "ram" in h:
		return int(h.ram[o])
	if h.own.has(o):
		return int(h.own[o])
	if h.view.has(o):
		return int(h.view[o])
	return int(h.mem.get(o, 0))


static func wram_of(bank: int, a: int) -> int:
	if bank == 0x7E or bank == 0x7F:
		return ((bank - 0x7E) << 16) | (a & 0xFFFF)
	if (bank & 0x40) == 0 and (a & 0xFFFF) < 0x2000:
		return a & 0x1FFF
	return -1


static func peek_bytes(h, o: int, n: int, hi_bank: bool) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(n)
	for i in n:
		var k: int = ((o & 0x10000) | ((o + i) & 0xFFFF)) if hi_bank else ((o + i) & 0x1FFF)
		out[i] = peek(h, k)
	return out


## a store instruction of a register-file host (sta / stx / sty / stz) to bus address `bus` with value v, width w
static func io(h, bus: int, op: String, v: int, w: int) -> void:
	var bank := (bus >> 16) & 0xFF
	var off := bus & 0xFFFF
	if (bank & 0x40) != 0 or off < 0x2100 or off >= 0x4400:
		return
	if off >= 0x4300 and off < 0x4380:
		dma[off - 0x4300] = v & 0xFF
		if w == 2 and off + 1 < 0x4380:
			dma[off + 1 - 0x4300] = (v >> 8) & 0xFF
		return
	if op == "stz" and off == 0x2102 and pc >= 0x808E99 and pc <= 0x808F29:
		oam_clear()
	if not PORTS.has(off):
		return
	if pc >= TILE_LOADER[0] and pc < TILE_LOADER[1]:
		return
	var narrow := 1 if w == 1 else 0
	var column: String = {"sta": "a", "staL": "a", "stx": "x", "sty": "y"}.get(op, "")
	var cols := {"a": 0, "x": 0, "y": 0, "mf": 0, "xf": 0}
	if column != "":
		cols[column] = v
	cols["xf" if column == "x" or column == "y" else "mf"] = narrow
	chain_store(h, pc, off, op, v, w, cols)


## one store row (the semantic routines name their own pc and capture columns); v and w follow from the op
static func store_row(h, at: int, reg: int, op: String, a: int, x: int, y: int, mf: int, xf: int) -> void:
	var v: int = {"sta": a, "staL": a, "stx": x, "sty": y, "stz": 0}[op]
	var narrow: int = xf if op == "stx" or op == "sty" else mf
	chain_store(h, at, reg, op, v, 1 if narrow else 2, {"a": a, "x": x, "y": y, "mf": mf, "xf": xf})


## a store row from its stored value v and width w (bytes), with the capture-format columns `cols`
static func chain_store(h, at: int, reg: int, op: String, v: int, w: int, cols: Dictionary) -> void:
	var row := {"f": label, "kind": "store", "pc": "%06X" % at, "reg": "%04X" % reg, "op": op, "a": int(cols.a),
			"x": int(cols.x), "y": int(cols.y), "mf": int(cols.mf), "xf": int(cols.xf), "v": v, "w": w}
	if reg == 0x420B:
		v = v & 0xFF
		row["dma"] = dma.hex_encode()
		var srcs: Array = []
		for ch in 8:
			if (v & (1 << ch)) == 0:
				continue
			var r := 16 * ch
			var bb: int = dma[r + 1]
			var sa: int = dma[r + 2] | (dma[r + 3] << 8)
			var sbank: int = dma[r + 4]
			var n: int = dma[r + 5] | (dma[r + 6] << 8)
			if n == 0:
				n = 0x10000
			var o := wram_of(sbank, sa)
			if [0x18, 0x19, 0x22, 0x04].has(bb) and o >= 0:
				var k: int = 1 if (dma[r] & 0x08) != 0 else n
				if not ovr.is_empty():
					srcs.append({"ch": ch, "data": ovr.slice(0, k).hex_encode()})
				else:
					srcs.append({"ch": ch, "data": peek_bytes(h, o, k, sbank == 0x7E or sbank == 0x7F).hex_encode()})
		ovr = PackedByteArray()
		row["src"] = srcs
		# the transfer as the hardware leaves the channel: count 0, the A-bus address advanced
		for ch in 8:
			if (v & (1 << ch)) == 0:
				continue
			var r := 16 * ch
			var n2: int = dma[r + 5] | (dma[r + 6] << 8)
			if n2 == 0:
				n2 = 0x10000
			if (dma[r] & 0x08) == 0:
				var sa2: int = ((dma[r + 2] | (dma[r + 3] << 8)) + n2) & 0xFFFF
				dma[r + 2] = sa2 & 0xFF
				dma[r + 3] = sa2 >> 8
			dma[r + 5] = 0
			dma[r + 6] = 0
	rows.append(row)
	_count("store")


## the channel registers a semantic routine sets before its MDMAEN store (channel ch: ctrl, B-bus port, source, count)
static func set_channel(ch: int, ctrl: int, bb: int, src24: int, n: int) -> void:
	var r := 16 * ch
	dma[r] = ctrl & 0xFF
	dma[r + 1] = bb & 0xFF
	dma[r + 2] = src24 & 0xFF
	dma[r + 3] = (src24 >> 8) & 0xFF
	dma[r + 4] = (src24 >> 16) & 0xFF
	dma[r + 5] = n & 0xFF
	dma[r + 6] = (n >> 8) & 0xFF


## 80:85FA's immediate path (screen off): CGRAM upload of n bytes from src24 to colour c (channel 1)
static func cgram_now(h, src24: int, c: int, n: int, staged: PackedByteArray = PackedByteArray()) -> void:
	if not on:
		return
	ovr = staged
	store_row(h, 0x808606, 0x2121, "sta", c & 0xFF, n, 0, 1, 0)
	set_channel(1, 0x00, 0x22, src24, n)
	store_row(h, 0x80861E, 0x420B, "sta", 0x02, 0x2200, 0, 1, 0)


## 80:8650's immediate path (screen off): VRAM upload of n bytes from src24 to word address d (channel 1)
static func vram_now(h, src24: int, d: int, n: int) -> void:
	if not on:
		return
	store_row(h, 0x80865F, 0x2115, "sta", 0x80, n, 0, 1, 0)
	store_row(h, 0x808667, 0x2116, "stx", 0x80, d & 0xFFFF, 0, 1, 0)
	set_channel(1, 0x01, 0x18, src24, n)
	store_row(h, 0x80867C, 0x420B, "sta", 0x02, 0x1801, 0, 1, 0)


static func event(kind: String, at: int, src: int, data: PackedByteArray) -> void:
	if not on:
		return
	rows.append({"f": label, "kind": kind, "pc": "%06X" % at, "src": "%06X" % src, "data": data.hex_encode()})
	_count(kind)


static func oam_clear() -> void:
	event("oam_clear", 0x808F11, 0x7EAC42, PackedByteArray())


## a text call's entry (the block 8CA960 / 8CB2F2) by value: `code` the accumulator word the call gets (the glyph
## code, the fill's caller value), `rec` the text record (its Y), `db` the data bank it runs on, `ret` its return
## address (the label the open row waits for)
static func text_entry(h, at: int, code: int, y: int, db: int, ret: int) -> void:
	pc = at
	var kind := "glyph" if at == 0x8CA960 else "win_fill"
	var d := 0
	var rec_at := -1
	if db == 0x7E or db == 0x7F:
		rec_at = ((db - 0x7E) << 16) | y
	elif y < 0x2000:
		rec_at = y
	var row := {"f": label, "kind": kind, "pc": "%06X" % at, "a": code, "y": y, "db": db, "d": d,
			"rec": peek_bytes(h, rec_at, TEXT_REC, true).hex_encode() if rec_at >= 0 else "", "hit_b": nxt}
	row["ret"] = "%06X" % ret
	if kind == "glyph":
		row["pen_x"] = peek(h, d + 0x46) | (peek(h, d + 0x47) << 8)
		row["pen_row"] = peek(h, d + 0x48) | (peek(h, d + 0x49) << 8)
		row["wtab"] = peek(h, d + 0x92) | (peek(h, d + 0x93) << 8)
		row["rows"] = peek(h, 0x0B3D) | (peek(h, 0x0B3E) << 8)
		row["gsize"] = peek(h, 0x0B3F) | (peek(h, 0x0B40) << 8)
		row["font"] = peek(h, 0x0B41) | (peek(h, 0x0B42) << 8)
	tq.append([row, ret, true])
	_count(kind)


## port-100: the name screen's rub-out (8C:ACE6, name_screen.gd rub_out) restores the frame pattern under a deleted
## letter in the bank-$7F tile buffer the text calls compose; its row carries those stores (`writes`: per byte the
## buffer offset low, high and the value) so that the picture provider's composition of the buffer loses the letter as
## the original's does. A closed text row (hit_b = b = the next boundary), kept in call order with the text calls.
static func rub(writes: PackedByteArray) -> void:
	if not on or writes.is_empty():
		return
	var row := {"f": label, "kind": "rub", "pc": "8CACE6", "writes": writes.hex_encode(), "hit_b": nxt, "b": nxt}
	tq.append([row, 0, false])
	while not tq.is_empty() and not bool(tq[0][2]):
		rows.append(tq.pop_front()[0])
	_count("rub")


## a block label reached: a text call's entry, or the return address of an open text call (its b)
static func block(h, at: int) -> void:
	pc = at
	if tq.is_empty():
		return
	for q in tq:
		if bool(q[2]) and int(q[1]) == at:
			q[2] = false
			q[0]["b"] = nxt
			break
	while not tq.is_empty() and not bool(tq[0][2]):
		rows.append(tq.pop_front()[0])
