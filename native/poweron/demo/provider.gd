extends RefCounted
## The demo picture's provider law in GDScript (port-047): one frame-boundary record in, one
## composer picture out. A transcription of native/checks/demo_picture_check.py build_stream (the
## recorded provider of port-042) with its PortBus (the forced-blank loaders' port stores), its
## zone cache and demo_sprites' GlyphBuffer (glyph_buffer.gd).
##
## Record interface (lead run 49): boundary(b, wram, events) once per frame boundary b, in increasing
## b with no gap. wram = the full 128 KiB WRAM image (bank $7E then $7F) at the NMI's instant of
## boundary b; events = the producer events with oracle label b (capture-format-2 events.jsonl rows:
## store, oam_ship, screen_set, screen_rst, oam_clear, win_fill, glyph). The record of boundary b
## feeds picture b + 1. A record whose b is not the previous b + 1, or an event that lacks a key its
## kind needs, stops the provider by name (`error`; no further record is taken).
##
## Inputs besides the record: the gen root's importer outputs (native/importer/demo_provider.py:
## the sprite record atlases, the zones' tile loader words, the cache slot table, the OAM clear
## byte) and the gated ROM (DMA sources, ring sources, font rows), refused by md5 unless it is the
## image the importer gated. It opens no VRAM, CGRAM, OAM or frame image.
##
## Output: per picture p (first_picture <= p, and p <= last_picture when that is >= 0) the sink is
## called as sink.call(p, regs, vram, vdirty, cg, cdirty, oam): regs a Dictionary (inidisp tm ts
## cgwsel cgadsub obsel bg3prio coldata ofs, and since port-092 the layout: t16 (the 16x16 tile bits of
## BG1..BG3), map1 map2 map3 (map word addresses), chr1 chr2 chr3 (character word addresses)), vram the 64 KiB store, vdirty / cdirty the sorted word
## / colour indices written since the previous picture, cg the 512-byte colour store, oam the 544-byte
## sprite table when it changed (or on the first picture), else an empty array.
##
## The PPU register file (port-092): the picture's layout and screen registers are the values the run's own store
## rows wrote (OBSEL, BGMODE, MOSAIC (port-100; regs bgmode / mosaic select and feed the composer's mode-4 branch), BG1SC..BG3SC, BG12NBA/BG34NBA, TM/TS, CGWSEL/CGADSUB, COLDATA; chain/rows.gd), so
## the splash (its boot stores), the title and the attract demo (the mode setup's stores) draw through one composer.
## The screen designation (TM TS CGADSUB CGWSEL) has three writers: a store row; the VM's screen_set (8C:E610, the
## event's data) and screen_rst (8C:E648, the cells $0F82..$0F85 it applies); and the zone loader, whose own port
## stores reach the provider only through the cells it mirrors them into ($0F82..$0F85): a zone load (the zone word
## turning to a loaded zone) hands the designation back to the cells. The last writer wins. Before any layout row
## (a recorded capture's events carry none) the layout is the mode setup's (8E:E08B).

const GlyphBuffer := preload("res://poweron/demo/glyph_buffer.gd")

const TEXT_KINDS := ["win_fill", "glyph", "rub"]
# the keys each event kind needs (capture format 2); store needs dma on a $420B store
const REQ := {
	"store": ["f", "kind", "pc", "reg", "op", "a", "x", "y", "mf", "xf"],
	"oam_ship": ["f", "kind", "data"],
	"oam_clear": ["f", "kind"],
	"screen_set": ["f", "kind", "data"],
	"screen_rst": ["f", "kind"],
	"win_fill": ["f", "kind", "rec", "hit_b", "b"],
	"glyph": ["f", "kind", "a", "rec", "pen_x", "pen_row", "wtab", "rows", "gsize", "font", "hit_b", "b"],
	"rub": ["f", "kind", "writes", "hit_b", "b"],
	"tile_load": ["f", "kind", "src", "data"],
	"inidisp": ["f", "kind", "src"],
}
const DMA_PATTERNS := {0: [0], 1: [0, 1], 2: [0, 0], 3: [0, 0, 1, 1], 4: [0, 1, 2, 3], 5: [0, 1, 0, 1],
	6: [0, 0], 7: [0, 0, 1, 1]}
const INC := [1, 32, 128, 128]
# the layout registers a store row sets (the provider's PPU register file); initial values: the mode setup 8E:E08B's
const LAYOUT_PORTS := {0x2101: "obsel", 0x2105: "bgmode", 0x2106: "mosaic", 0x2107: "bg1sc", 0x2108: "bg2sc",
	0x2109: "bg3sc", 0x210B: "bg12nba", 0x210C: "bg34nba"}
const LAYOUT_START := {"obsel": 0x03, "bgmode": 0x39, "mosaic": 0x00, "bg1sc": 0x00, "bg2sc": 0x04, "bg3sc": 0x08,
	"bg12nba": 0x22, "bg34nba": 0x00}
const SCREEN_PORTS := {0x212C: 0, 0x212D: 1, 0x2131: 2, 0x2130: 3}   # the designation bytes: tm ts cgadsub cgwsel

var m7_latch := 0
var inidisp_row := -1          # port-112: a direct INIDISP store of the logic since the last record (the escape flight)
var m7 := {"m7sel": 0, "m7a": 0, "m7b": 0, "m7c": 0, "m7d": 0, "m7x": 0, "m7y": 0, "m7hofs": 0, "m7vofs": 0}
const M7_PORTS := {0x211B: "m7a", 0x211C: "m7b", 0x211D: "m7c", 0x211E: "m7d", 0x211F: "m7x", 0x2120: "m7y", 0x210D: "m7hofs", 0x210E: "m7vofs"}

var error := ""
var first_picture := 0
var last_picture := -1
var sink: Callable
var census := {}        # event kind -> count consumed
var sources := {}       # source class -> count (as build_stream's `sources`)
var live := {}          # cell / event name -> [first picture, last picture]
var stats := {"import_words": 0, "import_vs_load_diff": 0}
var pictures := 0

var rom := PackedByteArray()
var meta := {}
var gen_dir := ""
var atlas16 := PackedByteArray()
var atlas8 := PackedByteArray()
var out16 := {}
var out8 := {}
var slot16_of := {}
var slot8_base := 0x6000
var oam_clear_byte := 0
var zone_cache := {}
var gb: GlyphBuffer

var vram := PackedByteArray()
var cg := PackedByteArray()
var dv := {}
var dc := {}
var prev_b := -1
var screen := PackedByteArray()
var has_screen := false
var zone := -1
var pending_import := -1
var tiles_from_rows := 0   # port-106: tiles decoded from the engine's tile-load rows (8C:CC4F)
var chr_unknown := -1      # port-104: a zone without imported tiles (the prologue's zone 2): no picture may show them
var hw_oam := PackedByteArray()
var tq: Array = []
var emitted_first := false
var cells := {}
var _w := PackedByteArray()
# PortBus state
var vmain := 0x80
var vmadd := 0
var cgadd := 0
var latch := -1
# the PPU register file (port-092)
var layout := LAYOUT_START.duplicate()
var screen_rows := PackedByteArray([0, 0, 0, 0])
var screen_src := "cells"      # cells | event | rows: the designation's last writer
var fixed_colour := 0


## gen: the importer's output dir (<gen root>/42-demo/demo_provider); rom_path: the ROM file.
## Returns "" or the refusal text.
func setup(gen: String, rom_path: String) -> String:
	gen_dir = gen
	var mp := gen.path_join("demo_provider.json")
	if not FileAccess.file_exists(mp):
		return _stop("gen-root", "%s not found (run native/importer/demo_provider.py)" % mp)
	meta = JSON.parse_string(FileAccess.get_file_as_string(mp))
	if typeof(meta) != TYPE_DICTIONARY or meta.get("schema", "") != "demo-provider/1":
		return _stop("gen-root", "%s: not a demo-provider/1 manifest" % mp)
	var md5 := FileAccess.get_md5(rom_path)
	if md5 != String(meta["rom_md5"]):
		return _stop("rom-hash-gate", "%s: md5 %s is not the gated image %s the importer read" % [
			rom_path, md5, meta["rom_md5"]])
	rom = FileAccess.get_file_as_bytes(rom_path)
	atlas16 = FileAccess.get_file_as_bytes(gen.path_join("atlas16.bin"))
	atlas8 = FileAccess.get_file_as_bytes(gen.path_join("atlas8.bin"))
	for name in ["atlas16.bin", "atlas8.bin"]:
		var a: Dictionary = meta["atlas"][name]
		var got := FileAccess.get_md5(gen.path_join(name))
		if got != String(a["md5"]):
			return _stop("gen-root", "%s md5 %s, manifest %s" % [name, got, a["md5"]])
	for rid in meta["atlas"]["atlas16.bin"]["ids_outside_image"]:
		out16[int(rid)] = true
	for rid in meta["atlas"]["atlas8.bin"]["ids_outside_image"]:
		out8[int(rid)] = true
	var sv: Array = meta["slot16_vram"]
	for i in range(sv.size()):
		if not slot16_of.has(int(sv[i])):
			slot16_of[int(sv[i])] = i
	slot8_base = int(meta["slot8_base"])
	oam_clear_byte = int(meta["oam_clear_byte"])
	gb = GlyphBuffer.new(rom)
	vram.resize(0x10000)
	vram.fill(0)
	cg.resize(512)
	cg.fill(0)
	hw_oam.resize(0x220)
	hw_oam.fill(0)
	return ""


func _stop(name: String, why: String) -> String:
	if error == "":
		error = "%s: %s" % [name, why]
	return error


func _note(k: String, n: int = 1) -> void:
	sources[k] = int(sources.get(k, 0)) + n


func _cell(k: String) -> void:
	cells[k] = true


# ---------------------------------------------------------------- memory views
func _b(a: int) -> int:
	return _w[a]


func _wd(a: int) -> int:
	return _w[a] | (_w[a + 1] << 8)


func _wram_bytes(bank: int, a: int, n: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(n)
	if bank == 0x7E or bank == 0x7F:
		var base := (bank - 0x7E) << 16
		for i in range(n):
			out[i] = _w[base + ((a + i) & 0xFFFF)]
	else:
		for i in range(n):
			out[i] = _w[(a + i) & 0x1FFF]
	return out


static func _is_wram(bank: int, a: int) -> bool:
	return bank == 0x7E or bank == 0x7F or ((bank < 0x40 or (bank >= 0x80 and bank < 0xC0)) and (a & 0xFFFF) < 0x2000)


func _rom_slice(bank: int, a: int, n: int) -> PackedByteArray:
	var off := ((bank & 0x3F) << 16) | (a & 0xFFFF)
	return rom.slice(off, off + n)


# ---------------------------------------------------------------- stores
func _vbyte(a: int, hi: int, v: int) -> void:
	vram[2 * a + hi] = v
	dv[a] = true


func _vput(a: int, data: PackedByteArray) -> void:
	for i in range(data.size() >> 1):
		var k := (a + i) & 0x7FFF
		vram[2 * k] = data[2 * i]
		vram[2 * k + 1] = data[2 * i + 1]
		dv[k] = true


func _cput(c: int, word: int) -> void:
	cg[2 * c] = word & 0xFF
	cg[2 * c + 1] = word >> 8
	dc[c] = true


# ---------------------------------------------------------------- PortBus
func _inc() -> int:
	return INC[vmain & 3]


func _port(reg: int, v: int) -> void:
	if M7_PORTS.has(reg):
		m7[M7_PORTS[reg]] = ((v << 8) | m7_latch) & 0xFFFF
		m7_latch = v
	elif reg == 0x211A:
		m7.m7sel = v
	elif reg == 0x2115:
		vmain = v
	elif reg == 0x2116:
		vmadd = (vmadd & 0xFF00) | v
	elif reg == 0x2117:
		vmadd = (vmadd & 0x00FF) | (v << 8)
	elif reg == 0x2118:
		_vbyte(vmadd & 0x7FFF, 0, v)
		if not (vmain & 0x80):
			vmadd = (vmadd + _inc()) & 0xFFFF
	elif reg == 0x2119:
		_vbyte(vmadd & 0x7FFF, 1, v)
		if vmain & 0x80:
			vmadd = (vmadd + _inc()) & 0xFFFF
	elif LAYOUT_PORTS.has(reg):
		layout[LAYOUT_PORTS[reg]] = v
	elif SCREEN_PORTS.has(reg):
		screen_rows[SCREEN_PORTS[reg]] = v
		screen_src = "rows"
	elif reg == 0x2132:
		# COLDATA: bits 5/6/7 pick the red/green/blue channel(s) the intensity (bits 0..4) is written to
		for ch in 3:
			if v & (0x20 << ch):
				fixed_colour = (fixed_colour & ~(31 << (5 * ch))) | ((v & 31) << (5 * ch))
	elif reg == 0x2121:
		cgadd = v
		latch = -1
	elif reg == 0x2122:
		if latch < 0:
			latch = v
		else:
			_cput(cgadd, latch | ((v & 0x7F) << 8))
			cgadd = (cgadd + 1) & 0xFF
			latch = -1


func _store(e: Dictionary) -> void:
	var reg := String(e["reg"]).hex_to_int()
	var op := String(e["op"])
	var v := 0
	var wide := false
	if e.has("v"):
		# a native row: the stored value and its width as the store made them
		v = int(e["v"])
		wide = int(e["w"]) == 2
	elif op == "stz":
		v = 0
		wide = not bool(e["mf"])
	elif op == "sta" or op == "staL":
		v = int(e["a"])
		wide = not bool(e["mf"])
	elif op == "stx":
		v = int(e["x"])
		wide = not bool(e["xf"])
	else:
		v = int(e["y"])
		wide = not bool(e["xf"])
	if reg == 0x420B:
		_dma(e, v & 0xFF)
		return
	_port(reg, v & 0xFF)
	if wide:
		_port(reg + 1, (v >> 8) & 0xFF)


func _dma(e: Dictionary, chans: int) -> void:
	var regs := String(e["dma"]).hex_decode()
	var srcs := {}
	for s in e.get("src", []):
		srcs[int(s["ch"])] = String(s["data"]).hex_decode()
	for ch in range(8):
		if not (chans & (1 << ch)):
			continue
		var r := regs.slice(16 * ch, 16 * ch + 8)
		var ctrl := r[0]
		var bb := r[1]
		var a := r[2] | (r[3] << 8)
		var bank := r[4]
		var n := r[5] | (r[6] << 8)
		if n == 0:
			n = 0x10000
		if (ctrl & 0x80) or not (bb == 0x18 or bb == 0x19 or bb == 0x22):
			_note("dma_other_b%02X" % bb)
			continue
		var fixed := ctrl & 0x08
		var pat: Array = DMA_PATTERNS[ctrl & 7]
		var plen := pat.size()
		var data: PackedByteArray
		if srcs.has(ch):
			data = srcs[ch]
			_note("dma_wram_stage_b%02X" % bb)
		else:
			data = _rom_slice(bank, a, 1 if fixed else n)
			_note("dma_rom_b%02X" % bb)
		for i in range(n):
			_port(0x2100 | ((bb + int(pat[i % plen])) & 0xFF), data[0] if fixed else data[i])


# ---------------------------------------------------------------- importer outputs
func _zone(z: int) -> Array:
	if zone_cache.has(z):
		return zone_cache[z]
	var zs: Dictionary = meta["zones"]
	if not zs.has(str(z)):
		_stop("zone-import", "zone %d is not in the gen root (importer --zones)" % z)
		return []
	var p := gen_dir.path_join(String(zs[str(z)]["file"]))
	if FileAccess.get_md5(p) != String(zs[str(z)]["md5"]):
		_stop("gen-root", "%s md5 differs from the manifest" % p)
		return []
	var raw := FileAccess.get_file_as_bytes(p)
	var runs := []
	var o := 0
	while o < raw.size():
		var a := raw[o] | (raw[o + 1] << 8)
		var n := raw[o + 2] | (raw[o + 3] << 8)
		runs.append([a, raw.slice(o + 4, o + 4 + 2 * n)])
		o += 4 + 2 * n
	zone_cache[z] = runs
	return runs


## port-106: one zone tile load of the engine (8C:CC4F, the tile in `t`, the VRAM word `dest_le`): the tile's 64
## words decoded from the ROM by its stream's header class (the pointer table is the long operand of the loader's
## LDA at 8C:CC5B): scheme-A (bit 7: control bits and nibble word forms), segment (bit 6: a fill run of the word at
## the fill DMA's source, the LDX operand at 8C:CCBC, then raw words, the last repeated), raw (n + 1 words, the last
## repeated); the first 32 words to dest, the rest to dest | $0100 (8C:CDCB's ORA operand). port-168: the segment
## run byte's bit 7 (8C:CC92) swaps the fixed fill for the stream's own word at +2 (n = run byte & $3F copies, the
## unrolled $2118 writer 8C:D025) and moves the raw words to +7 ($12 + $0A + 1 of 8C:CD22..CD2C, $12 advanced by 3
## at 8C:CCA1, $0A = 3); a run-fill stream over 32 words takes the split path 8C:CCDC, not transcribed.
func _tile_load(t: int, dest_le: PackedByteArray) -> void:
	var dest := dest_le[0] | (dest_le[1] << 8)
	var table := _rom24(0x8CCC5C)
	var p := _rom24(table + 3 * t)
	var at := ((p >> 16) & 0x3F) << 16 | (p & 0xFFFF)
	var h := rom[at]
	var words := PackedInt32Array()
	if (h & 0x80) != 0:
		words = _tile_scheme_a(at)
	elif (h & 0x40) != 0:
		var fill_at := 0x8C0000 | (rom[_off(0x8CCCBC)] | (rom[_off(0x8CCCBC) + 1] << 8))
		var fill := rom[_off(fill_at)] | (rom[_off(fill_at) + 1] << 8)
		var n_raw := (h & 0x3F) + 1
		var b := rom[at + 1]
		if (b & 0x80) != 0:
			# port-168: the run byte's bit 7 (8C:CC92) — a run fill: n = b & $3F copies of the word at +2 (the
			# unrolled $2118 writer 8C:D025), then the raw words from +7 ($12 + $0A + 1 of the read loop
			# 8C:CD22..CD2C, with $12 advanced by 3 at 8C:CCA1 and $0A = 3 — not +3, the plain branch's raw base)
			var rn := b & 0x3F
			if rn + n_raw > 32:
				_stop("tile-load", "tile %d: segment run-fill split path (8C:CCDC) not transcribed" % t)
				return
			var rfill := rom[at + 2] | (rom[at + 3] << 8)
			for i in range(rn):
				words.append(rfill)
			for i in range(n_raw):
				words.append(rom[at + 7 + 2 * i] | (rom[at + 8 + 2 * i] << 8))
		else:
			for i in range(b):
				words.append(fill)
			for i in range(n_raw):
				words.append(rom[at + 2 + 2 * i] | (rom[at + 3 + 2 * i] << 8))
	else:
		for i in range(h + 1):
			words.append(rom[at + 1 + 2 * i] | (rom[at + 2 + 2 * i] << 8))
	if words.size() > 64:
		_stop("tile-load", "tile %d: a stream longer than a tile" % t)
		return
	while words.size() < 64:
		words.append(words[words.size() - 1])
	var half := rom[_off(0x8CCDCC)] | (rom[_off(0x8CCDCC) + 1] << 8)
	var first := PackedByteArray()
	var second := PackedByteArray()
	for i in range(64):
		var part := first if i < 32 else second
		part.append(words[i] & 0xFF)
		part.append(words[i] >> 8)
	_vput(dest, first)
	_vput(dest | half, second)
	tiles_from_rows += 1
	_note("tile_rows")


## port-106: the engine's tile-load rows reach the provider only in the prologue (chain/rows.gd `tiles`)
func _tiles_seen() -> bool:
	return tiles_from_rows > 0


func _off(a24: int) -> int:
	return ((a24 >> 16) & 0x3F) << 16 | (a24 & 0xFFFF)


func _rom24(a24: int) -> int:
	var o := _off(a24)
	return rom[o] | (rom[o + 1] << 8) | (rom[o + 2] << 16)


## the scheme-A stream at file offset `at` (header bit 7): data from at + (header & $7F), control bytes from there
## (one flag bit per word, high bit first: clear = a literal word, set = a nibble form from the nibble stream at + 1)
func _tile_scheme_a(at: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var data := at + (rom[at] & 0x7F)
	var nib_at := at + 1
	var nib_low := false
	while out.size() < 64:
		var flags := rom[data]
		data += 1
		for _k in range(8):
			if (flags & 0x80) == 0:
				out.append(rom[data] | (rom[data + 1] << 8))
				data += 2
			else:
				var mode := (rom[nib_at] & 0x0F) if nib_low else (rom[nib_at] >> 4)
				if nib_low:
					nib_at += 1
				nib_low = not nib_low
				var last := out[out.size() - 1] if out.size() > 0 else 0
				match mode:
					0: out.append(0x0000)
					1: out.append(0x00FF)
					2: out.append(0xFF00)
					3: out.append(0xFFFF)
					4:
						out.append(rom[data])
						data += 1
					5:
						out.append(rom[data] | 0xFF00)
						data += 1
					6:
						out.append(rom[data] << 8)
						data += 1
					7:
						out.append((rom[data] << 8) | 0x00FF)
						data += 1
					8:
						out.append(rom[data] | (rom[data] << 8))
						data += 1
					9, 10, 11:
						for _r in range(mode - 8):
							out.append(last)
					12:
						var n := (rom[nib_at] & 0x0F) if nib_low else (rom[nib_at] >> 4)
						if nib_low:
							nib_at += 1
						nib_low = not nib_low
						for _r in range(n + 4):
							out.append(last)
					13:
						out.append((last & 0xFF) | (rom[data] << 8))
						data += 1
					14:
						out.append(rom[data] | (last & 0xFF00))
						data += 1
					15:
						out.append(rom[data] | ((rom[data] ^ 0xFF) << 8))
						data += 1
			if out.size() >= 64:
				break
			flags = (flags << 1) & 0xFF
	out.resize(64)
	return out


func _expand(kind: int, rid: int) -> PackedByteArray:
	var each := 128 if kind == 16 else 32
	var at := atlas16 if kind == 16 else atlas8
	var outside := out16 if kind == 16 else out8
	var info: Dictionary = meta["atlas"]["atlas%d.bin" % kind]
	var i := rid - int(info["first"])
	if i < 0 or i >= int(info["count"]) or outside.has(rid):
		_stop("sprite-record", "%dx%d record id %d names no image byte" % [kind / 2, kind / 2, rid])
		return PackedByteArray()
	return at.slice(i * each, (i + 1) * each)


# ---------------------------------------------------------------- the record
func _check_event(b: int, e) -> bool:
	if typeof(e) != TYPE_DICTIONARY:
		_stop("event-key", "record b%d: an event is not a dictionary" % b)
		return false
	if not e.has("kind"):
		_stop("event-key", "record b%d: an event lacks key 'kind'" % b)
		return false
	var k := String(e["kind"])
	if not REQ.has(k):
		_stop("event-kind", "record b%d: unknown event kind '%s'" % [b, k])
		return false
	for key in REQ[k]:
		if not e.has(key):
			_stop("event-key", "record b%d: %s event lacks key '%s'" % [b, k, key])
			return false
	if k == "store" and String(e["reg"]).hex_to_int() == 0x420B and not e.has("dma"):
		_stop("event-key", "record b%d: store event to 420B lacks key 'dma'" % b)
		return false
	if int(e["f"]) > b:
		_stop("event-label", "record b%d: %s event labelled f%d (after its record)" % [b, k, int(e["f"])])
		return false
	return true


## 80:8393: the NMI's colour queue ($1292 up to $1290, seven-byte rows), skipped while $0F3E holds the lock
func _ship_cgram_queue() -> void:
	_cell("cg_gate")
	if _b(0x0F3E) == 0:
		_cell("cg_ring")
		var x := _wd(0x1292)
		var end := _wd(0x1290)
		while x != end:
			_cell("cg_entries")
			var ca := _b(0x1297 + x)
			var bank := _b(0x1296 + x)
			var a := _wd(0x1294 + x)
			var n := _wd(0x1299 + x)
			if n == 0:
				n = 0x10000
			var data: PackedByteArray
			if _is_wram(bank, a):
				data = _wram_bytes(bank, a, n)
				_cell("cg_published_words")
				_note("cg_wram_words")
			else:
				data = _rom_slice(bank, a, n)
				_note("cg_rom")
			var i := 0
			while i < n - 1:
				var c := ((ca * 2 + i) & 0x1FF) >> 1
				_cput(c, data[i] | (data[i + 1] << 8))
				i += 2
			x += 7
			if x >= 0xE0:
				x = 0


func boundary(b: int, wram: PackedByteArray, events: Array) -> void:
	if error != "":
		return
	if prev_b >= 0 and b != prev_b + 1:
		_stop("record-order", "record b%d after record b%d (expected b%d)" % [b, prev_b, prev_b + 1])
		return
	if wram.size() != 0x20000:
		_stop("record-wram", "record b%d: WRAM image of %d bytes, expected 131072" % [b, wram.size()])
		return
	for e in events:
		if not _check_event(b, e):
			return
	prev_b = b
	_w = wram
	# port-112: the NMI of boundary b ships the colour queue of image b BEFORE the logic that follows it: this
	# record's rows (labelled b) come after it (the escape flight's 90:CBCD + palette upload right after the room's
	# last NMI, which shipped the room's colour cycle first)
	var f := b + 1
	cells = {}
	_ship_cgram_queue()
	var shipped := false
	var oam_new := PackedByteArray()
	var has_oam_new := false
	for e in events:
		var k := String(e["kind"])
		census[k] = int(census.get(k, 0)) + 1
		if k == "store":
			_store(e)
			_cell("ev:store_" + String(e["reg"]))
		elif k == "oam_ship":
			oam_new = String(e["data"]).hex_decode()
			has_oam_new = true
			shipped = true
			_cell("ev:oam_ship")
		elif k == "oam_clear":
			oam_new = PackedByteArray()
			oam_new.resize(0x220)
			oam_new.fill(oam_clear_byte)
			has_oam_new = true
			_cell("ev:oam_clear")
		elif k == "screen_set":
			screen = String(e["data"]).hex_decode()
			has_screen = true
			screen_src = "event"
			_cell("ev:screen_set")
		elif k == "screen_rst":
			has_screen = false
			screen_src = "cells"
			_cell("ev:screen_rst")
		elif k == "inidisp":
			# port-112: the logic's direct store to $2100 (80:BC7A's forced blank at the scene's start, ...): it holds
			# for this picture; the next NMI writes the shadow $0106 again
			inidisp_row = String(e["src"]).hex_to_int() & 0xFF
			_cell("ev:inidisp")
		elif k == "tile_load":
			_tile_load(String(e["src"]).hex_to_int(), String(e["data"]).hex_decode())
			if error != "":
				return
			_cell("ev:tile_load")
		else:
			tq.append(e)
	while tq.size() > 0 and int(tq[0]["hit_b"]) <= b:
		var t: Dictionary = tq.pop_front()
		var r := _rub(t) if String(t["kind"]) == "rub" else gb.event(t)
		if r != "":
			_stop("glyph", "record b%d: %s" % [b, r])
			return
		_cell("ev:" + String(t["kind"]))
		_note("text_" + String(t["kind"]))
	if error != "":
		return
	var z := _wd(0x0ADB)
	_cell("zone")
	if z != zone:
		zone = z
		pending_import = z
		if z != 0 and screen_src == "rows":
			screen_src = "cells"      # the zone loader wrote the designation (and its cells)
		elif z != 0 and screen_src == "event" and _tiles_seen():
			# port-106: in the prologue a zone load follows the VM's screen_set (8C:E610): the zone loader's own port
			# stores are the designation's last writer, read from the cells it mirrors them into ($0F82..$0F85)
			has_screen = false
			screen_src = "cells"
	var f3c := _b(0x0F3C)
	_cell("nmi_skip")
	if pending_import >= 0 and f3c == 0 and tiles_from_rows > 0 and not (meta["zones"] as Dictionary).has(str(pending_import)):
		# port-106: the zone's tiles came as the engine's tile-load rows (decoded from the ROM here): nothing to import
		chr_unknown = -1
		pending_import = -1
	if pending_import >= 0 and f3c == 0 and not (meta["zones"] as Dictionary).has(str(pending_import)):
		# port-104: the zone's tiles are not in the gen root; the screen stays black (force blank, then brightness 0)
		# while the scene change loads it, so those pictures need none of them; the first picture that would show
		# them stops by name
		chr_unknown = pending_import
		pending_import = -1
	if pending_import >= 0 and f3c == 0:
		chr_unknown = -1
		var runs := _zone(pending_import)
		if error != "":
			return
		for r in runs:
			var a: int = r[0]
			var data: PackedByteArray = r[1]
			for i in range(data.size() >> 1):
				stats["import_words"] += 1
				var k2 := 2 * (a + i)       # build_stream's unmasked slice: past the store reads as differing
				if k2 + 2 > vram.size() or vram[k2] != data[2 * i] or vram[k2 + 1] != data[2 * i + 1]:
					stats["import_vs_load_diff"] += 1
			_vput(a, data)
		_note("zone_chr_runs", runs.size())
		pending_import = -1
	# the NMI before picture f
	if f3c == 0 and shipped:
		var x := 0
		while x < 0x66 and _wd(0x15D8 + x):
			_cell("spr_list8")
			var d := _wd(0x15D8 + x)
			if d < slot8_base or (d - slot8_base) % 16:
				_stop("sprite-slot", "8x8 load to VRAM %04X: not a cache slot word" % d)
				return
			var rid := _wd(0x95AE + 2 * ((d - slot8_base) / 16))
			_cell("spr_ids8")
			var data := _expand(8, rid)
			if error != "":
				return
			_vput(d, data)
			_note("spr8_import")
			x += 2
		x = 0
		while x < 0x66 and _wd(0x163E + x):
			_cell("spr_list16")
			var d := _wd(0x163E + x)
			if not slot16_of.has(d):
				_stop("sprite-slot", "16x16 load to VRAM %04X: no cache slot has that word" % d)
				return
			var rid := _wd(0xAABC + 2 * int(slot16_of[d]))
			_cell("spr_ids16")
			var data := _expand(16, rid)
			if error != "":
				return
			_vput(d, data.slice(0, 64))
			_vput(d | 0x100, data.slice(64, 128))
			_note("spr16_import")
			x += 2
	if f3c == 0:
		_cell("vr_ring")
		var x := _wd(0x013B)
		var end := _wd(0x013D)
		while x != end:
			_cell("vr_entries")
			var vm := _b(0x013F + x)
			var a := _wd(0x0140 + x)
			var bank := _b(0x0142 + x)
			var d := _wd(0x0143 + x)
			var n := _wd(0x0145 + x)
			if n == 0:
				n = 0x10000
			x = (x + 8) & 0x1FF
			var inc: int = INC[vm & 3]
			var data: PackedByteArray
			if _is_wram(bank, a):
				if bank < 0x7E and (d & 0x7FFF) < 0x0800:
					data = _wram_bytes(bank, a, n)
					_cell("bg12_stream_stage")
					_note("bg12_stream_stage")
				elif (d & 0x7FFF) >= 0x0800 and (d & 0x7FFF) < 0x0C00:
					data = _wram_bytes(bank, a, n)
					_cell("bg3_map_stage")
					_note("bg3_map_wram_stage")
				elif bank == 0x7F:
					# The engine composes these tiles into its WRAM. A queued range may overlap the glyph
					# currently being drawn when an NMI pre-empts the call: ship only the stores that have
					# landed at this boundary, not the complete glyph described by its entry row.
					data = _wram_bytes(bank, a, n)
					_cell("glyph_buffer")
					_note("vr_glyph_native")
				else:
					data = _wram_bytes(bank, a, n)
					_cell("vr_wram_stage")
					_note("vr_wram_stage_%02X" % bank)
			else:
				data = _rom_slice(bank, a, n)
				_note("vr_rom")
			for i in range(n >> 1):
				_vput(d + i * inc, data.slice(2 * i, 2 * i + 2))
		_cell("edit_ring")
		var y := _wd(0x1174)
		var stop := _wd(0x1172)
		var guard := 0
		while y != stop and guard < 0x80:
			guard += 1
			_cell("edit_entries")
			var a := _wd(0x11F6 + y)
			if a & 0x8000:
				y = 0
				continue
			var v := _wd(0x1176 + y)
			var wb := PackedByteArray([v & 0xFF, v >> 8])
			_vput(a & 0x7FFF, wb)
			_note("map_edits")
			y = (y + 2) & 0x7F
	var bg := []
	for i in range(6):
		bg.append(_wd(0x010E + 2 * i))
	_cell("bgofs")
	var tm: int
	var ts: int
	var cga: int
	var cgw: int
	if screen_src == "rows":
		tm = screen_rows[0]
		ts = screen_rows[1]
		cga = screen_rows[2]
		cgw = screen_rows[3]
		_cell("screen_rows")
	elif not has_screen:
		tm = _b(0x0F82)
		ts = _b(0x0F83)
		cga = _b(0x0F84)
		cgw = _b(0x0F85)
		_cell("screen")
	else:
		tm = screen[0]
		ts = screen[1]
		cga = screen[2]
		cgw = screen[3]
	_cell("inidisp")
	var bgm: int = layout.bgmode
	var nba12: int = layout.bg12nba
	var inidisp: int = inidisp_row if inidisp_row >= 0 else _b(0x0106)
	inidisp_row = -1
	var regs := {"inidisp": inidisp, "tm": tm, "ts": ts, "cgwsel": cgw, "cgadsub": cga, "obsel": layout.obsel,
		"bg3prio": (bgm >> 3) & 1, "coldata": fixed_colour, "ofs": bg, "t16": (bgm >> 4) & 7,
		"map1": (int(layout.bg1sc) >> 2) << 10, "map2": (int(layout.bg2sc) >> 2) << 10, "map3": (int(layout.bg3sc) >> 2) << 10,
		"chr1": (nba12 & 15) << 12, "chr2": (nba12 >> 4) << 12, "chr3": (int(layout.bg34nba) & 15) << 12,
		"bgmode": bgm, "mosaic": int(layout.mosaic)}
	for key in m7:
		regs[key] = int(m7[key])
	if (bgm & 7) == 7:
		# port-112: the NMI writes the BG1 scroll shadows to $210D/$210E, which in mode 7 are M7HOFS/M7VOFS
		regs["m7hofs"] = int(bg[0])
		regs["m7vofs"] = int(bg[1])
	if (bgm & 7) == 4 and f >= first_picture and (last_picture < 0 or f <= last_picture) and not (inidisp & 0x80):
		_mode4_reach(f, regs)
		if error != "":
			return
	var shown: bool = not (inidisp & 0x80) and (inidisp & 0x0F) != 0   # force blank or brightness 0 show nothing
	if chr_unknown >= 0 and shown and f >= first_picture and (last_picture < 0 or f <= last_picture):
		_stop("zone-import", "picture f%d shows zone %d (brightness %d), whose tiles are not in the gen root (importer --zones)" % [
				f, chr_unknown, _b(0x0106) & 0x0F])
		return
	if has_oam_new:
		hw_oam = oam_new
	if f >= first_picture and (last_picture < 0 or f <= last_picture):
		var vd := dv.keys()
		vd.sort()
		var cd := dc.keys()
		cd.sort()
		var oam := PackedByteArray()
		if has_oam_new or not emitted_first:
			oam = hw_oam
		emitted_first = true
		pictures += 1
		if sink.is_valid():
			sink.call(f, regs, vram, vd, cg, cd, oam)
		dv.clear()
		dc.clear()
		for c in cells:
			if live.has(c):
				live[c][1] = f
			else:
				live[c] = [f, f]


## port-100: the mode-4 branch draws what the name-entry screen's recordings reach and nothing else: a picture that sets
## direct colour (CGWSEL bit 0), 16x16 tiles (BGMODE bits 4..5), or an offset-per-tile entry that would move a shown BG
## (mode 4 reads one BG3 map row, at (BG3 vofs >> 3) & 31: bit 13 enables it for BG1, bit 14 for BG2; bsnes ppu) stops
## the provider by name instead of being drawn untested.
func _mode4_reach(f: int, regs: Dictionary) -> void:
	if int(regs.cgwsel) & 1:
		_stop("mode 4: direct colour not drawn", "picture f%d sets CGWSEL bit 0" % f)
		return
	if int(regs.bgmode) & 0x30:
		_stop("mode 4: 16x16 tiles not drawn", "picture f%d BGMODE %02X" % [f, int(regs.bgmode)])
		return
	var shown := int(regs.tm) | int(regs.ts)
	var want := (0x2000 if shown & 1 else 0) | (0x4000 if shown & 2 else 0)
	var ofs: Array = regs.ofs
	var row := int(regs.map3) + ((int(ofs[5]) >> 3) & 31) * 32
	for col in 32:
		var k := ((row + col) & 0x7FFF) * 2
		var word := vram[k] | (vram[k + 1] << 8)
		if word & want:
			_stop("mode 4: offset-per-tile not drawn", "picture f%d: BG3 map word %04X = %04X enables a shown BG" % [
				f, (row + col) & 0x7FFF, word])
			return


## port-100: a rub row (the name screen's rub-out 8C:ACE6, chain/rows.gd rub): its stores into the bank-$7F buffer go
## into the text composition (a byte the composition never held before becomes one it serves).
func _rub(t: Dictionary) -> String:
	var w := String(t["writes"]).hex_decode()
	if w.size() % 3 != 0:
		return "rub row of %d bytes (not offset/value triples)" % w.size()
	for i in range(0, w.size(), 3):
		var a := w[i] | (w[i + 1] << 8)
		gb.buf[a] = w[i + 2]
		gb.written[a] = 1
	return ""
