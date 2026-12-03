extends RefCounted
## The text path's composition buffer (bank $7F, 64 KiB), composed natively from the C4 font rows
## (port-047): a transcription of native/importer/demo_sprites.py GlyphBuffer. written[] marks the
## bytes a window fill or a glyph produced; read() serves only those.
##   window fill 8C:B2F2  rec1C*rec1E characters of 16 bytes from C4:rec26 into the buffer at rec18
##   glyph draw  8C:A960  width C4:[code-$20+wtab]; rows C4:[font+(code-$20)*gsize], column-major in
##                        8-pixel columns; v = (row << 8) >> (pen_x & 7) main, v >> 1 shadow one row
##                        down; flags rec12 bits 0 (no shadow), 2 (alternate colours), 3 (colour 3)

const FONT_BANK := 0xC4

var rom: PackedByteArray
var buf := PackedByteArray()
var written := PackedByteArray()
var err := ""


func _init(rom_image: PackedByteArray) -> void:
	rom = rom_image
	buf.resize(0x10000)
	buf.fill(0)
	written.resize(0x10000)
	written.fill(0)


func _rb(a: int) -> int:
	var off := a & 0x3FFFFF
	if off >= rom.size():
		if err == "":
			err = "ROM address %06X outside the image (%d bytes)" % [a & 0xFFFFFF, rom.size()]
		return 0
	return rom[off]


func _put(a: int, v: int) -> void:
	a &= 0xFFFF
	buf[a] = v & 0xFF
	written[a] = 1


static func _rw(rec: PackedByteArray, off: int) -> int:
	return rec[off] | (rec[off + 1] << 8)


func fill(rec: PackedByteArray) -> int:
	var a1c := _rw(rec, 0x1C)
	var a1e := _rw(rec, 0x1E)
	var v := (((a1c & 0xFF) << 8) | (a1c >> 8)) | a1e
	var n := (v & 0xFF) * (v >> 8)
	var src := _rw(rec, 0x26)
	var pat := PackedByteArray()
	pat.resize(16)
	for i in range(16):
		pat[i] = _rb((FONT_BANK << 16) + ((src + i) & 0xFFFF))
	var base := _rw(rec, 0x18)
	for t in range(n):
		for i in range(16):
			_put(base + 16 * t + i, pat[i])
	return n


func glyph(code: int, rec: PackedByteArray, pen_x: int, pen_row: int, wtab: int, rows: int, gsize: int,
		font: int) -> int:
	var c12 := (code - 0x20) & 0xFFFF
	var width := _rb((FONT_BANK << 16) + ((c12 + wtab) & 0xFFFF))
	var v := (((c12 & 0xFF) << 8) | (c12 >> 8)) | gsize
	var x := (font + (v & 0xFF) * (v >> 8)) & 0xFFFF
	v = ((pen_x & 0xF8) << 8) | _rw(rec, 0x1E)
	var s := pen_row + (v & 0xFF) * (v >> 8)
	var p12 := s & 0xFFFF
	var step := _rw(rec, 0x20)
	var flags := rec[0x12]
	var y := (2 * p12 + _rw(rec, 0x18)) & 0xFFFF
	var p0a := y
	var shift := pen_x & 7
	var col := 8
	var nrows := rows if rows else 0x10000
	while true:
		for _r in range(nrows):
			var b := _rb((FONT_BANK << 16) + x)
			var vv := ((b << 8) >> shift) & 0xFFFF
			var sh := vv >> 1
			var e := vv & 0xFF
			var f := vv >> 8
			var g := sh & 0xFF
			var h := sh >> 8
			var y2 := (y + 2 * step) & 0xFFFF
			if flags & 4:
				if not (flags & 1):
					_put(y + 3, buf[(y + 3) & 0xFFFF] & ~h)
					_put(y + 2, buf[(y + 2) & 0xFFFF] | h)
				_put(y, buf[y] & ~f)
				_put(y + 1, buf[(y + 1) & 0xFFFF] | f)
				if not (flags & 1):
					_put(y2 + 3, buf[(y2 + 3) & 0xFFFF] & ~g)
					_put(y2 + 2, buf[(y2 + 2) & 0xFFFF] | g)
				_put(y2, buf[y2] & ~e)
				_put(y2 + 1, buf[(y2 + 1) & 0xFFFF] | e)
			else:
				if not (flags & 1):
					_put(y + 2, buf[(y + 2) & 0xFFFF] & ~h)
					_put(y + 3, buf[(y + 3) & 0xFFFF] | h)
				if not (flags & 8):
					_put(y + 1, buf[(y + 1) & 0xFFFF] & ~f)
				else:
					_put(y + 1, buf[(y + 1) & 0xFFFF] | f)
				_put(y, buf[y] | f)
				if not (flags & 1):
					_put(y2 + 2, buf[(y2 + 2) & 0xFFFF] & ~g)
					_put(y2 + 3, buf[(y2 + 3) & 0xFFFF] | g)
				if not (flags & 8):
					_put(y2 + 1, buf[(y2 + 1) & 0xFFFF] & ~e)
				else:
					_put(y2 + 1, buf[(y2 + 1) & 0xFFFF] | e)
				_put(y2, buf[y2] | e)
			x = (x + 1) & 0xFFFF
			y = (y + 2) & 0xFFFF
		if ((col - width) & 0xFFFF) < 0x8000:       # 8C:AB30 LDA $42 / CMP $08 / BPL
			break
		col += 8
		p0a = (p0a + 2 * step) & 0xFFFF
		y = p0a
	return width


## one text call (an events row); returns "" or the refusal text
func event(e: Dictionary) -> String:
	var rec := String(e["rec"]).hex_decode()
	if rec.size() < 0x28:
		return "%s record of %d bytes" % [e["kind"], rec.size()]
	if String(e["kind"]) == "win_fill":
		fill(rec)
	else:
		glyph(int(e["a"]) & 0xFFFF, rec, int(e["pen_x"]), int(e["pen_row"]), int(e["wtab"]), int(e["rows"]),
			int(e["gsize"]), int(e["font"]))
	return err


## bytes at a bank-$7F address; an empty array when any byte was never composed natively
func read(a: int, n: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(n)
	for i in range(n):
		var k := (a + i) & 0xFFFF
		if not written[k]:
			return PackedByteArray()
		out[i] = buf[k]
	return out
