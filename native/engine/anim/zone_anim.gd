## zone_anim.gd — the zone tile animation system (port-029): the zone load's animation setup, the per-pass
## driver and the retarget, transcribed over the original cells.
##
## Cells (named accessors; the WRAM homes are the original's):
##   ptr      dp [$A7]       the animation table's address (24 bit)
##   bound    $7E:106E       the slot bound (the walk ends at the slot whose index equals it)
##   base     $7E:1070       the tile base (t = X + base names a slot's VRAM tile)
##   enable   $7E:504A+X     $FF animates forever, n > 0 fires n more times, 0 skips the slot
##   timer    $7E:5018+X     8-bit countdown; the slot is due when it goes negative
##   idx      $7E:4FE6+X     the slot's current frame record
##   ids      $7E:507D       the id table: slot offset 4X of every slot whose id differs from the previous
##                           slot's, $FFFF-terminated (the retarget's search list)
## The table at [$A7] is read through header(x) (id, count, group) and record(x, i) (duration, source),
## decoded from the ROM by native/importer/zone_anim.py (resource zone_anim.json, schema zone-anim/2).
##
## load_zone(zone)  the zone load: 90:9107..911B (bound, ptr from the zone record) + 90:A0B7 (base from the
##                  tile loader's exit dp $2E; timer/index 0 and enable $FF below the bound; the id table;
##                  enable[bound] = $FF)
## drive()          90:A1B9, once per frame-logic pass: returns the transfers the call enqueued, in order,
##                  as [src, dest, size] (the 80:8650 enqueue descriptors)
## retarget(id, a, c)  90:A2A7, the event VM's op 62 (8C:E3D0: id byte, word a, word c)
##
## Nothing here knows a frame number: the caller runs drive() in its frame-logic pass.
class_name ZoneAnim
extends RefCounted

const SCHEMA := "zone-anim/2"
const CELLS := 256                # the slot arrays' extent (8-bit X walks; stride $32 in WRAM)

var ptr := 0
var bound := 0
var base := 0
var enable := PackedInt32Array()
var timer := PackedInt32Array()
var idx := PackedInt32Array()
var ids := PackedInt32Array()
var zone := -1
var d8_cost := 0                  # 12 per fire (90:A288); a diagnostic, not wired (README)
var errors: Array = []

var _res: Dictionary = {}
var _z: Dictionary = {}
var _budget := 0
var _size := 0
var _step := 0
var _bit := 0


func _init() -> void:
	enable.resize(CELLS)
	timer.resize(CELLS)
	idx.resize(CELLS)


## the parsed resource; false (with errors) on a malformed one
func load_resource(res: Dictionary) -> bool:
	if String(res.get("schema", "")) != SCHEMA:
		errors.append("zone_anim resource schema is not " + SCHEMA)
		return false
	if not res.has("law") or not res.has("zones"):
		errors.append("zone_anim resource lacks law/zones")
		return false
	if res.has("anchors"):
		errors.append("zone_anim resource carries an anchors block (refused)")
		return false
	_res = res
	var law: Dictionary = res["law"]
	_budget = int(law["budget_slot_fires_per_call"])
	_size = int(law["transfer_bytes"])
	_step = int(law["second_half_source_step"])
	_bit = int(law["second_half_dest_bit"])
	return true


func has_zone(z: int) -> bool:
	return _res.has("zones") and (_res["zones"] as Dictionary).has(str(z))


## the zone load's animation setup
func load_zone(z: int) -> bool:
	if not has_zone(z):
		errors.append("zone %d is not in the animation resource" % z)
		return false
	zone = z
	_z = _res["zones"][str(z)]
	var su: Dictionary = _z["setup"]
	bound = int(su["bound"]) & 0xFFFF                 # 90:9107..910D B(P1) -> $106E
	ptr = int(su["table_ptr"]) & 0xFFFFFF             # 90:9110..911B -> dp $A7..$A9
	var d := int(su["loader_exit"]) & 0xFFFF          # dp $2E at 90:A0B7
	base = ((d >> 5) & 7) | ((d >> 6) & 0xFFF8)       # 90:A0C4..A0D7
	ids = PackedInt32Array()
	var last := 0xFFFF
	for x in range(bound):                            # 90:A0E5..A121
		var i := header_id(x)
		if i != last:
			last = i
			ids.append(4 * x)
		timer[x] = 0
		idx[x] = 0
		enable[x] = 0xFF
	ids.append(0xFFFF)                                # 90:A123..A128
	enable[bound & 0xFF] = 0xFF                       # 90:A12D..A130
	return true


## the table at [$A7]: slot header x (id byte, count byte, group word) and frame record (x, i)
func header_id(x: int) -> int:
	var h: Array = _z["headers"]
	return int(h[x]["id"]) if x < h.size() else -1


func header_count(x: int) -> int:
	return int(_z["headers"][x]["count"])


func header_group(x: int) -> int:
	return int(_z["headers"][x]["group"])


func record_duration(x: int, i: int) -> int:
	return int(_z["slots"][x]["frames"][i]["duration"])


func record_source(x: int, i: int) -> int:
	return String(_z["slots"][x]["frames"][i]["src"]).hex_to_int()


## 90:A1B9: one driver call; the ordered transfers it enqueued as [src, dest, size]
func drive() -> Array:
	var out: Array = []
	var left := _budget
	var x := 0
	while true:
		if x >= CELLS:
			errors.append("driver walk past the slot arrays (no terminator)")
			break
		if enable[x] == 0:                            # 90:A1CA..A1CD
			x += 1
			continue
		if x == bound:                                # 90:A1CF..A1D2
			break
		timer[x] = (timer[x] - 1) & 0xFF              # 90:A1D4
		if timer[x] & 0x80 == 0:                      # 90:A1D7 not due
			x += 1
			continue
		var cnt := header_count(x)                    # 90:A1E0..A1F4
		var i := (idx[x] + 1) & 0xFF
		if i == cnt:
			i = 0
		idx[x] = i
		var grp := header_group(x)                    # 90:A1F9..A20C
		var carry := 1 if 3 * i + grp > 0xFFFF else 0
		timer[x] = (record_duration(x, i) + timer[x] + carry) & 0xFF
		if enable[x] != 0xFF:                         # 90:A20F..A217
			enable[x] = (enable[x] - 1) & 0xFF
		var t := (x + base) & 0xFFFF                  # 90:A21B..A233
		var dest := ((t << 5) & 0xE0) | ((t << 6) & 0xFE00)
		var src := record_source(x, i)                # 90:A235..A247
		out.append([src, dest, _size])                # 90:A249..A24C
		out.append([(src & 0xFF0000) | ((src + _step) & 0xFFFF), dest | _bit, _size])   # 90:A250..A25F
		left -= 1                                     # 90:A266
		if left == 0:
			x += 1
			while x < CELLS:                          # the deferral tail 90:A278
				if enable[x] == 0:
					x += 1
					continue
				if x == bound:
					break
				timer[x] = (timer[x] - 1) & 0xFF
				x += 1
			break
		x += 1
	d8_cost = 12 * (_budget - left)
	return out


## 90:A2A7: retarget every slot of animation id `rid` (op 62's id byte, words a and c)
func retarget(rid: int, a: int, c: int) -> bool:
	var k := 0
	var y := 0
	while true:
		if k >= ids.size():
			return false
		y = ids[k]
		if y & 0x8000:                                # 90:A2AD / A2BC
			return false
		if header_id(y >> 2) == rid:
			break
		k += 1
	var x := y >> 2
	while true:
		if header_id(x) != rid:                       # 90:A2CB..A2D0
			return true
		var cnt := header_count(x)
		var alo := a & 0xFF
		var carry := 0
		if alo != 0xFF:                               # 90:A2D7..A2F9
			idx[x] = 0xFF if alo == 0 else (alo - 2) & 0xFF
			timer[x] = 0
			enable[x] = 0xFF
			carry = 1
		var clo := c & 0xFF
		var chi := (c >> 8) & 0xFF
		if chi != 0:                                  # 90:A2FA..A305
			enable[x] = (clo + carry) & 0xFF
		elif clo >= cnt and clo == 0xFF:              # 90:A307..A30F
			enable[x] = 0xFF
		else:
			var v := clo if clo < cnt else cnt        # 90:A311..A31C
			var r := (v - idx[x]) & 0xFF
			if r & 0x80:
				r = (r + cnt) & 0xFF
			enable[x] = r
		x += 1
	return true


## the cells below the bound (the check's comparison unit)
func cells() -> Dictionary:
	var e := []
	var t := []
	var i := []
	for x in range(bound):
		e.append(enable[x])
		t.append(timer[x])
		i.append(idx[x])
	return {"ptr": ptr, "bound": bound, "base": base, "enable": e, "timer": t, "idx": i}
