## palette.gd — the title's sprite-palette window, native (mission port-012).
##
## What it is. The title's text lines and press-start line fade in and out by colour-memory changes on the
## sprite palette rows (CGRAM words 129..255). The colour memory never holds a computed colour directly: the
## game keeps a 127-word source window in WRAM (the ROM palette pieces the port-008 importer places), a fade
## step blends it toward the event's target colour into a 127-word staging window, and a DMA ships the staging
## window over CGRAM words 129..255. Two thread loads refresh pieces of the source window and ship them
## directly. This module reproduces that pipeline from the director's events and the draw's pass flags.
##
## The law (one statement per line; each is proved per frame by native/checks/palette_check.py):
##   * blend (scene-binding part 12, the callee's form): a copy when the factor is zero, the target when it is
##     at least 0x100, otherwise per channel field floor(((0x100 - factor) * a + factor * b) / 0x100);
##   * deltas: after the blend the channel deltas add in 16-bit signed arithmetic; a negative sum goes to
##     zero, a sum below the field limit keeps, otherwise the field ceiling (masks 0x001F/0x03E0/0x7C00,
##     limits 0x0020/0x0400/0x8000);
##   * the fade lands: a palette_fade at pass-entry frame E writes all its staging words so they are visible
##     in the state after frame E+1 (the blend's stores straddle the frame boundary on straddled passes; the
##     split never reaches CGRAM - the DMA always ships the completed blend);
##   * the upload (the delay this module exists to state): the staging window ships to CGRAM words 129..255
##     at the state after frame X+2, where X is the pass's EXIT frame - the frame the pass is still running
##     on when its last halt fires (X = E when the pass completes within its frame, X = E+1 when it straddles);
##   * a thread load: a thread_spawn with a mapped arg0 at frame E refreshes the source window's byte range
##     so it is visible after frame E+1, and CGRAM gets the range at the state after frame E+2;
##   * the module opens at the title pass start: CGRAM words 129..255 hold the source window's words, except
##     the text slots the resource's black set names, which hold black until their load lands.
##
## What it needs (all of it is an input, nothing is read from a memory image):
##   * the resource title_palette.json (importer title_palette.py): the 127 window words, the thread-load
##     map and the black set;
##   * the director's events (mission 09's native VM run): palette_fade (seven values: deltas dr dg db, the
##     factor, the target, the word offset, the colour count) and thread_spawn (its arg0 selects the load);
##     every other event name is ignored;
##   * the draw's pass flags: set_pass(entry, exit) before the events of each pass.
##
## What it gives: cgram_words(), 256 words as the PPU sees them on the next frame. Words 0..128 are not this
## module's rows (the BG rows and the static word 128 never change in the title window; they read zero here
## and the title segment overlays them from the intro engine's rows).
class_name NativeTitlePalette
extends RefCounted

const SCHEMA := "title-palette/1"
const WINDOW_WORDS := 127
const CGRAM_FIRST := 129          # window word k is CGRAM word 129 + k (bytes 258..511)
const MASK_R := 0x001F
const MASK_G := 0x03E0
const MASK_B := 0x7C00
const LIMIT_R := 0x0020
const LIMIT_G := 0x0400
const LIMIT_B := 0x8000

var window_words: PackedInt32Array = PackedInt32Array()
var loads: Array = []             # [{spawn_arg, from_byte, to_byte}]
var black_offsets: Array = []     # window word offsets black at the module start
var cgram: PackedInt32Array = PackedInt32Array()
var src: PackedInt32Array = PackedInt32Array()
var staging: PackedInt32Array = PackedInt32Array()
var frame := 0                    # frames completed (the snapshot index the state belongs to)
var _entry := 0                   # the running pass's entry frame
var _exit := 0                    # the running pass's exit frame (the straddle flag lives in entry->exit)
var _blends: Array = []           # pending {dr, dg, db, factor, target, off, cnt, land_at, fire_at}
var _src_loads: Array = []        # pending {from_byte, to_byte, src_at, cgram_at}


func load_resource(path: String) -> String:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return "resource unreadable: %s" % path
	var res = JSON.parse_string(text)
	if typeof(res) != TYPE_DICTIONARY:
		return "resource unreadable: %s" % path
	return load_dictionary(res)


func load_dictionary(res: Dictionary) -> String:
	if str(res.get("schema", "")) != SCHEMA:
		return "schema %s is not %s" % [res.get("schema", "missing"), SCHEMA]
	var words: Array = res.get("window_words", [])
	if words.size() != WINDOW_WORDS:
		return "window_words %d is not %d" % [words.size(), WINDOW_WORDS]
	window_words = PackedInt32Array()
	for w in words:
		window_words.append(int(w))
	loads = []
	for ld in res.get("loads", []):
		var img: Array = ld.get("words", [])
		var span := (int(ld.to_byte) - int(ld.from_byte)) / 2
		if img.size() != span:
			return "load %d image is %d words for a %d word range" % [int(ld.spawn_arg), img.size(), span]
		var words_img := PackedInt32Array()
		for w in img:
			words_img.append(int(w))
		loads.append({"spawn_arg": int(ld.spawn_arg), "from_byte": int(ld.from_byte),
			"to_byte": int(ld.to_byte), "words": words_img})
	black_offsets = []
	for o in res.get("init", {}).get("black_offsets", []):
		black_offsets.append(int(o))
	reset()
	return ""


func reset() -> void:
	cgram = PackedInt32Array()
	cgram.resize(256)
	src = PackedInt32Array(window_words)
	staging = PackedInt32Array(window_words)
	for k in range(WINDOW_WORDS):
		cgram[CGRAM_FIRST + k] = window_words[k]
	for o in black_offsets:
		cgram[CGRAM_FIRST + o] = 0
	frame = 0
	_blends = []
	_src_loads = []


func set_pass(entry: int, exit: int) -> void:
	_entry = entry
	_exit = exit


## The module opens with the snapshot `frame` already formed (the resource's init law placed it).
func open_at(frame: int) -> void:
	self.frame = frame


func on_event(name: String, args: Array) -> void:
	if name == "palette_fade":
		if args.size() < 7:
			return
		var off := int(args[5])
		var idx := off - CGRAM_FIRST
		if idx < 0 or idx + int(args[6]) > WINDOW_WORDS:
			return
		_blends.append({"dr": int(args[0]), "dg": int(args[1]), "db": int(args[2]),
			"factor": int(args[3]), "target": int(args[4]), "off": idx, "cnt": int(args[6]),
			"land_at": _entry + 1, "fire_at": _exit + 2})
	elif name == "thread_spawn":
		if args.is_empty():
			return
		for ld in loads:
			if int(ld.spawn_arg) == int(args[0]):
				_src_loads.append({"from_byte": int(ld.from_byte), "to_byte": int(ld.to_byte),
					"words": ld.words, "src_at": _entry + 1, "cgram_at": _entry + 2})


## The frame's pass is done and the frame completes: the state advances to the snapshot the oracle dumps.
func end_pass() -> void:
	frame += 1
	for b in _blends:
		if int(b.fire_at) == frame:
			for k in range(WINDOW_WORDS):
				cgram[CGRAM_FIRST + k] = staging[k]
	for b in _blends:
		if int(b.land_at) == frame:
			for k in range(int(b.cnt)):
				staging[int(b.off) + k] = blend_word(src[int(b.off) + k], int(b.target), int(b.factor))
				staging[int(b.off) + k] = apply_deltas(staging[int(b.off) + k], int(b.dr), int(b.dg),
					int(b.db))
	for ld in _src_loads:
		if int(ld.src_at) == frame:
			var img: PackedInt32Array = ld.words
			for i in range(img.size()):
				src[int(ld.from_byte) / 2 + i] = img[i]
	for ld in _src_loads:
		if int(ld.cgram_at) == frame:
			var lo2 := int(ld.from_byte) / 2
			var hi2 := int(ld.to_byte) / 2
			for k in range(int(lo2), int(hi2)):
				cgram[CGRAM_FIRST + k] = src[k]
	_blends = _blends.filter(func(b): return int(b.fire_at) > frame)
	_src_loads = _src_loads.filter(func(ld): return int(ld.cgram_at) > frame)


func cgram_words() -> PackedInt32Array:
	return cgram


## The callee's blend of one colour word (scene-binding part 12).
static func blend_word(s: int, t: int, f: int) -> int:
	if f <= 0:
		return s & 0xFFFF
	if f >= 0x100:
		return t & 0xFFFF
	return _chan(s, t, f, 0) | _chan(s, t, f, 5) | _chan(s, t, f, 10)


static func _chan(s: int, t: int, f: int, shift: int) -> int:
	var a := (s >> shift) & 0x1F
	var b := (t >> shift) & 0x1F
	return (((0x100 - f) * a + f * b) / 0x100) << shift


## The add-with-clamp of the channel deltas: each channel sits in its packed field position, the raw delta
## adds to it in 16-bit signed arithmetic, a negative sum goes to zero, a sum below the field limit keeps,
## otherwise the field ceiling (the limits are the packed field limits 0x0020/0x0400/0x8000).
static func apply_deltas(word: int, dr: int, dg: int, db: int) -> int:
	return (_clamp_field(word, dr, MASK_R, LIMIT_R)
		| _clamp_field(word, dg * 32, MASK_G, LIMIT_G)
		| _clamp_field(word, db * 1024, MASK_B, LIMIT_B))


static func _clamp_field(word: int, delta: int, mask: int, limit: int) -> int:
	var sum := (word & mask) + delta
	if sum < 0:
		sum = 0
	elif sum >= limit:
		sum = mask
	return sum & mask      # the field only: apply_deltas ORs the three disjoint fields
