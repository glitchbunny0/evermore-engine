## rng.gd — the game's 16-bit RNG, native (mission port-007).
##
## State: four 16-bit words w[0..3]. One RNG call is step(carry_in): four rounds, each one a load of a word, a
## rotate left through the carry (the rotated-out bit decides whether the next word is incremented), an add of
## another word plus that bit, and a store. The carry into the first round is an input from the caller. The
## returned value of a call is w[0] after it.
##
## Power-on: the state is the boot seed loop's accumulator (a 16-bit value computed from the boot's loads and
## reads, see boot_c16) XORed with the loop's constants before each of the four stores. The inputs come from the
## seed resource (rng_seed.json, written by native/importer/rng_seed.py). No memory image and no ROM byte is read
## at run time; the resource holds constants and the declared power-on inputs only.
class_name NativeRng
extends RefCounted

const MASK := 0xFFFF
const SCHEMA := "rng-seed/1"
const BOOT_KEYS := ["a_init", "b_init", "entry_carry", "mdr_2137", "oam_2138", "cgram_213b_first", "vram_2139",
	"wram_2180", "h_low_213c", "v_low_213d"]

var w := PackedInt32Array([0, 0, 0, 0])


func set_words(words: PackedInt32Array) -> void:
	w = words.duplicate()


func get_words() -> PackedInt32Array:
	return w.duplicate()


## One RNG call on this object. Returns the new value (w[0]).
func step(carry_in: int) -> int:
	w = step_words(w, carry_in)
	return w[0]


## Pure form: the four words after one call; the input array is not changed.
static func step_words(words: PackedInt32Array, carry_in: int) -> PackedInt32Array:
	var n := words.duplicate()
	var c := carry_in & 1
	c = _round(n, 3, 2, 1, 3, c)
	c = _round(n, 2, 1, 0, 2, c)
	c = _round(n, 1, 0, 2, 1, c)
	_round(n, 0, 3, 3, 0, c)
	return n


## One round: a = n[src] rotated left through c; if the bit rotated out is 1, n[inc] += 1; a = a + n[adc] + that
## bit; n[dst] = a. Returns the carry out of the add (the carry into the next round).
static func _round(n: PackedInt32Array, src: int, inc: int, adc: int, dst: int, c: int) -> int:
	var old := n[src]
	var out_bit := (old >> 15) & 1
	var a := ((old << 1) | c) & MASK
	if out_bit == 1:
		n[inc] = (n[inc] + 1) & MASK
	var total := a + n[adc] + out_bit
	n[dst] = total & MASK
	return total >> 16


## The boot seed loop's accumulator (16-bit B:A) after its reads. Mirrors the loop's instructions in order:
## 8-bit adds and XBA, the carry-dependent skips, and the reads' values from the boot dictionary.
static func boot_c16(boot: Dictionary) -> int:
	var a := int(boot.a_init) & 0xFF
	var b := int(boot.b_init) & 0xFF
	var c := int(boot.entry_carry) & 1
	var mdr := int(boot.mdr_2137) & 0xFF
	var s := 0
	s = a + 1 + c                       # ADC #$01
	a = s & 0xFF
	c = s >> 8
	a = mdr                             # LDA open bus ($2137)
	a = a ^ (int(boot.oam_2138) & 0xFF) # EOR OAM read ($2138)
	s = a + mdr + c                     # ADC open bus ($2137)
	a = s & 0xFF
	c = s >> 8
	if c == 0:                          # BCS skips the H block when carry is set
		a = a ^ (int(boot.h_low_213c) & 0xFF)   # EOR H counter low ($213C)
		s = a + 1 + c                   # ADC #$01
		a = s & 0xFF
		c = s >> 8
		var t := a                      # XBA
		a = b
		b = t
	s = a + (int(boot.v_low_213d) & 0xFF) + c   # ADC V counter low ($213D)
	a = s & 0xFF
	c = s >> 8
	if c == 0:                          # BCS skips the WRAM and VRAM reads when carry is set
		a = a ^ (int(boot.wram_2180) & 0xFF)    # EOR WRAM read ($2180)
		s = a + (int(boot.vram_2139) & 0xFF) + c  # ADC VRAM read low ($2139)
		a = s & 0xFF
		c = s >> 8
	s = a + (int(boot.cgram_213b_first) & 0xFF) + c  # ADC CGRAM read low ($213B)
	a = s & 0xFF
	return (b << 8) | a


## The four seed words for the resource res (keys: boot, eor_constants, stores). Word i is the accumulator
## XOR every constant applied up to the store that writes word i.
static func seed_words(res: Dictionary) -> PackedInt32Array:
	var acc := boot_c16(res.boot)
	var out := PackedInt32Array([0, 0, 0, 0])
	var eors: Array = res.eor_constants
	var k := 0
	for st in res.stores:
		var stop := int(st.after_eor_count)
		while k < stop:
			acc = acc ^ (int(eors[k]) & MASK)
			k += 1
		out[int(st.word)] = acc & MASK
	return out


## "" when the resource is well formed, else the reason.
static func validate(res: Dictionary) -> String:
	if str(res.get("schema", "")) != SCHEMA:
		return "schema is not %s" % SCHEMA
	if not res.has("boot") or typeof(res.boot) != TYPE_DICTIONARY:
		return "no boot section"
	for key in BOOT_KEYS:
		if not res.boot.has(key):
			return "boot key missing: %s" % key
	if not res.has("eor_constants") or (res.eor_constants as Array).size() != 8:
		return "eor_constants must hold 8 values"
	for v in res.eor_constants:
		if int(v) < 0 or int(v) > MASK:
			return "eor constant out of 16-bit range"
	if not res.has("stores") or (res.stores as Array).size() != 4:
		return "stores must hold 4 entries"
	var prev := 0
	var seen := [false, false, false, false]
	for st in res.stores:
		var word := int(st.word)
		var after := int(st.after_eor_count)
		if word < 0 or word > 3 or seen[word]:
			return "store word index bad"
		seen[word] = true
		if after < prev or after > 8:
			return "store order bad"
		prev = after
	return ""


## Reads the seed resource (JSON). Returns {} when the file is missing or not a JSON object.
static func load_seed_resource(path: String) -> Dictionary:
	var txt := FileAccess.get_file_as_string(path)
	if txt == "":
		return {}
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return parsed


## Sets the object to the power-on state read from the seed resource and returns it. An empty array means the
## resource is missing or refused (push_error names why).
func seed_from_power_on(resource_path: String) -> PackedInt32Array:
	var res := load_seed_resource(resource_path)
	if res.is_empty():
		push_error("rng seed resource missing: " + resource_path)
		return PackedInt32Array()
	var why := validate(res)
	if why != "":
		push_error("rng seed resource refused: " + why)
		return PackedInt32Array()
	set_words(seed_words(res))
	return w
