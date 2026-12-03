## The affine scene system: named state over the shared memory host.
## Tables are read from the build's gated scene ROM resource, never duplicated here.
extends RefCounted

const Rows = preload("res://engine/chain/rows.gd")
const Sound = preload("res://engine/objpass/sound.gd")
const Small = preload("res://engine/pass/small.gd")
const SpriteSystem = preload("res://engine/sprites/system.gd")

const SCENE_KIND := 0x0E72
const PROGRESS := 0x0E74
const FROM_X := 0x0E76
const FROM_Y := 0x0E77
const TO_X := 0x0E78
const TO_Y := 0x0E79
const TRAVEL_HEADING := 0x14B2
const TURN_SPEED := 0x14B4
const SPEED := 0x14B8
const HEADING := 0xBB
const CAMERA_INDEX := 0x14BC
const WORLD_X := 0x14AE
const WORLD_Y := 0x14B0
const FRACTION_X := 0x14AA
const FRACTION_Y := 0x14AC
const SINE := 0x8088A3
const COSINE := 0x808923
const PAD_LATCH := 0x0104
const STEP_TURN := 0x1478
const STEP_SPEED := 0x1482
const TURN_LIMIT := 0x1476
const MATRIX := 0x149A
const CENTRE_X := 0x14A2
const CENTRE_Y := 0x14A4

var h
var wait_frame: Callable
var sound_call: Callable

func _init(host) -> void:
	h = host

func byte(at: int) -> int:
	return h.rd8(0x7E0000 + at)

func word(at: int) -> int:
	return byte(at) | (byte(at + 1) << 8)

func put(at: int, value: int, width: int = 2) -> void:
	h.store(0x7E0000 + at, value & (0xFF if width == 1 else 0xFFFF), width)

func signed(value: int) -> int:
	return (value & 0xFFFF) - (0x10000 if value & 0x8000 else 0)

## an I/O store with the scene's data bank $80 (8C:EAAC PEA $8080 / PLB): through the host's port seam, which
## also hands the provider its store row
func port(at: int, value: int, width: int = 1) -> void:
	if at == 0x2100 and Rows.on:
		Rows.event("inidisp", 0x80BC00, value & 0xFF, PackedByteArray())
	if h.has_method("port_store"):
		h.port_store(0x800000 | at, value, width, 0x80BC00)
	else:
		h.store(at, value, width)

## 80:8650 on the pass host: stage dp $26/$28 (source) and $2E (VRAM word), then the readable queue (hud.gd)
func queue_vram(source: int, destination: int, size: int) -> void:
	put(0x26, source & 0xFFFF)
	put(0x28, (source >> 16) & 0xFF)
	put(0x2E, destination)
	h.hud_queue_vram(size)

## 80:85FA on the pass host: the same staging, then palette_request.gd's CGRAM upload (queued or at once)
func upload_colours(bank: int, source: int, destination: int, size: int) -> void:
	put(0x26, source & 0xFFFF)
	put(0x28, (source >> 16) & 0xFF)
	put(0x2E, destination)
	h.upload_cgram(source, destination, size, bank)

func sound(command: int, value: int) -> void:
	if sound_call.is_valid():
		sound_call.call(command, value)
	else:
		Sound.send(h, command, value, false)

## 80:C308 / C35E: interpolate the route endpoints in sixteenths of a map cell.
func route_position(reverse_half: bool = false) -> void:
	var phase: int = word(PROGRESS)
	if reverse_half and word(SCENE_KIND) == 4:
		phase = (phase - 0x100) & 0xFFFF
	for axis in 2:
		var source: int = byte(FROM_X + axis)
		var dest: int = byte(TO_X + axis)
		var pixel: int
		if phase == 0:
			pixel = source << 4
		elif phase >= 0x100:
			pixel = dest << 4
		else:
			pixel = (((phase * dest + (0x100 - phase) * source) & 0xFFFF) >> 4)
		put(WORLD_X + axis * 2, (pixel + 8) & 0x7FF)

## 80:C3E2: the squared distance from the route midpoint selects the camera step.
func route_zoom() -> void:
	var distance: int = absi((word(PROGRESS) >> 1) - 0x80)
	if distance != 0:
		distance -= 1
	put(0x02, distance)
	put(CAMERA_INDEX, ((distance * distance * 2) >> 8) & 0x7F)

## 80:C40A: route sound envelope. The scratch word is live in C4A3.
func route_volume() -> void:
	var phase: int = word(PROGRESS)
	var tail: int = 0x1FF
	var end_begin: int = 0x1F0
	if word(SCENE_KIND) >= 3:
		phase &= 0xFF
		tail = 0xFF
		end_begin = 0xF0
	var level: int = 0xFF
	if phase < 0x0F or phase >= end_begin:
		if phase >= end_begin:
			phase ^= tail
		phase &= 0x0F
		put(0x02, phase)
		level = (phase << 4) | phase
	sound(0x28, level)

## 80:C450: brightness near the route's endpoints.
func route_brightness() -> void:
	put(0x0B83, 0)
	var phase: int = word(PROGRESS)
	var tail: int = 0x1FF
	var end_begin: int = 0x1E0
	if word(SCENE_KIND) >= 3:
		phase &= 0xFF
		tail = 0xFF
		end_begin = 0xE0
	var light: int = 0x0F
	if phase < 0x1F or phase >= end_begin:
		if phase >= end_begin:
			phase ^= tail
		light = (phase >> 1) & 0x0F
	put(0x0106, light)

## 80:C48D: the scripted turn adds a negative angular increment.
func turn_by(amount: int) -> void:
	var angle: int = (word(TRAVEL_HEADING) - amount) & 0xFFFF
	put(TRAVEL_HEADING, angle)
	put(HEADING, ((angle + 0x80) & 0xFFFF) >> 8)

## 80:CEE1 / CF06: friction, keeping the original's word wrap at the arithmetic boundary.
func turn_friction() -> void:
	var velocity: int = signed(word(TURN_SPEED))
	var step: int = word(STEP_TURN)
	if velocity > 0:
		velocity = maxi(0, velocity - step - step)
	elif velocity < 0:
		velocity = mini(0, velocity + step + step)
	put(TURN_SPEED, velocity)

func speed_friction() -> void:
	var velocity: int = signed(word(SPEED))
	var step: int = word(STEP_SPEED)
	if velocity >= 0:
		velocity = maxi(0, velocity - step)
	else:
		velocity = mini(0, velocity + step)
	put(SPEED, velocity)

## 80:DB15, DB3B, DB73, DBA5, DBFC: integrate fixed-point world motion.
func velocity_vectors() -> void:
	if word(SPEED) == 0:
		put(0x14A6, 0)
		put(0x14A8, 0)
		return
	var index: int = ((-word(HEADING)) & 0xFF) * 2
	put(0x14A8, h.rom16(SINE + index))
	put(0x14A6, h.rom16(COSINE + index))

func accumulate_velocity() -> void:
	var speed: int = word(SPEED)
	if speed == 0:
		put(FRACTION_X, 0)
		put(FRACTION_Y, 0)
		return
	var steps: int = absi(signed(speed)) >> 8
	put(FRACTION_X, word(FRACTION_X) + steps * word(0x14A6))
	put(FRACTION_Y, word(FRACTION_Y) + steps * word(0x14A8))

func apply_velocity(reverse: bool = true) -> void:
	for axis in 2:
		var address: int = FRACTION_X + 2 * axis
		var velocity: int = signed(word(address))
		if reverse and word(SPEED) & 0x8000:
			velocity = signed(-velocity)
		var distance: int = absi(velocity) >> 8
		if velocity < 0:
			put(0x16, distance)
			distance = -distance
		put(WORLD_X + 2 * axis, (word(WORLD_X + 2 * axis) + distance) & 0x7FF)

func retain_fractions() -> void:
	for address in [FRACTION_X, FRACTION_Y]:
		var value: int = word(address)
		put(address, value | 0xFF00 if value & 0x8000 else value & 0xFF)

func route_position_reverse() -> void:
	route_position(true)

func integrate_velocity() -> void:
	apply_velocity()
	retain_fractions()

func move_world() -> void:
	velocity_vectors()
	accumulate_velocity()
	integrate_velocity()

## 80:D919: signed sine products, with the hardware multiplier's high-word slice.
func matrix() -> void:
	var scale: int = word(0x14C0)
	var angle: int = word(0xBD) * 2
	var cosine: int = signed(h.rom16(COSINE + angle))
	var sine: int = signed(h.rom16(SINE + angle))
	var diagonal: int = (absi(cosine) * scale) >> 8
	var off_diagonal: int = (absi(sine) * scale) >> 8
	if cosine < 0:
		diagonal = -diagonal
	put(MATRIX, diagonal)
	put(MATRIX + 6, diagonal)
	if sine < 0:
		put(MATRIX + 4, off_diagonal)
		put(MATRIX + 2, -off_diagonal)
	else:
		put(MATRIX + 2, off_diagonal)
		put(MATRIX + 4, -off_diagonal)
	# AD27's named multiplication scratch is observable by later native callees.
	put(0x06, absi(sine))
	var product: int = scale * absi(sine)
	var partial: int = (scale & 0xFF) * absi(sine)
	put(0x16, partial)
	put(0x18, partial >> 16)
	put(0x12, scale >> 8)
	put(0x02, product)
	put(0x04, product >> 16)

## 80:DF33: approach the camera-table targets by a word per update.
func camera() -> void:
	put(0xBD, (word(HEADING) - 0x40) & 0xFF)
	var index: int = word(CAMERA_INDEX)
	var coarse: int = (index >> 2) * 2
	for pair in [[0x80E240, 0x14BE], [0x80F9A4, 0x14B6]]:
		var target: int = h.rom16(int(pair[0]) + coarse)
		var current: int = word(int(pair[1]))
		put(int(pair[1]), current + signi(target - current))
	put(0x14BA, h.rom8(0x80E200 + (index >> 1)), 1)
	put(0x14CA, h.rom8(0x80F704 + (index >> 1)), 1)
	put(0xB9, h.rom16(0x80E282 + (index & 0xFFFE)))
	put(0x14C4, ((-word(HEADING) & 0xFF) << 2) - word(0x0E7C))
	put(0x14C2, h.rom16(0x80F744 + (index & 0xFFFE)))
	put(0x14C0, h.rom16(0x80F7C4 + 2 * index))

## 80:DC22: the half-pixel correction uses the SNES unsigned divide on a signed numerator.
func centre_scroll() -> void:
	var x: int = word(WORLD_X)
	var y: int = word(WORLD_Y)
	var correction: int = 0
	var angle: int = word(HEADING)
	if y & 1:
		correction = 0x16A if x & 1 else 0x100
		if x & 1:
			angle = (angle - 0x20) & 0xFF
	elif x & 1:
		correction = 0x100
		angle = (angle - 0x40) & 0xFF
	put(0x0A, correction)
	put(0x02, angle * 2)
	var cx: int = (angle * 2 - 0x80) & 0x1FF
	var cy: int = angle * 2
	var corrections: Array[int] = []
	for offset in [cx, cy]:
		var numerator: int = 0
		if correction != 0:
			numerator = h.rom16(SINE + offset)
			if correction != 0x100:
				numerator = (((((numerator << 2) + numerator) & 0xFFFF) << 1) + numerator) & 0xFFFF
				numerator >>= 3
				if numerator & 0x1000:
					numerator |= 0xE000
			var divisor: int = h.rom8(0x80F904 + word(CAMERA_INDEX))
			var quotient: int = 0xFFFF if divisor == 0 else absi(signed(numerator)) / divisor
			numerator = -quotient if numerator & 0x8000 else quotient
		corrections.append(numerator)
	put(0x06, corrections[0])
	put(0x02, corrections[1])
	put(0x0110, ((y >> 1) + 0x80 + corrections[1]) & 0x3FF)
	put(CENTRE_Y, (y >> 1) + 0xE0)
	put(0x010E, ((x >> 1) - corrections[0]) & 0x3FF)
	put(CENTRE_X, (x >> 1) + 0x80)

## 80:DF05: approach the pending brightness and clear the request at its target.
func brightness_step() -> void:
	var request: int = word(0x0B83)
	if not request & 0x8000:
		return
	var target: int = request & 0xFF
	var current: int = byte(0x0106)
	if current != target:
		current += signi(signed((target - current) & 0xFF) if ((target - current) & 0x80) == 0 else -1)
		put(0x0106, current, 1)
	if current == target:
		put(0x0B83, 0)


## 80:8507: choose the simple NMI hook used while the affine engine owns the screen.
func simple_nmi() -> void:
	port(0x4200, 0x81)
	put(0x0E6D, 0x81, 1)
	put(0x012D, 0x80)
	put(0x012B, 0x858B)

## 90:CBCD: clear the palette upload/cache/cycle bookkeeping and the hardware colours.
func clear_palette() -> void:
	port(0x4312, 0x8000, 2)
	port(0x4314, 0x80)
	port(0x2121, 0x10)
	port(0x4311, 0x22)
	port(0x4315, 0x1E0, 2)
	port(0x4310, 8)
	port(0x420B, 2)
	for at in [0x1290, 0x1292, 0x127A, 0x127C, 0x127E, 0x1280, 0x1284, 0x1282, 0x1286, 0x1288]:
		put(at, 0)
	for at in range(0x13D4, 0x13F4, 2):
		put(at, 0)

## 80:BE09: reset scroll, camera accumulator and terrain bank.
func reset_scroll() -> void:
	for at in [0x2112, 0x2112, 0x2111, 0x2111]:
		port(at, 0)
	for at in [0x0118, 0x0116, 0x14C4, 0x14C6]:
		put(at, 0)
	put(0x14C8, 0x0F)

## 80:E14A: allocate a terrain animation descriptor from its data record.
func terrain_animation() -> void:
	var slot: int = 0x67F1
	if word(slot) != 0:
		slot = 0x6805
		if word(slot) != 0:
			return
	var source: int = word(0x26) | (word(0x28) << 16)
	for field in [0x0C, 0x10]:
		put(slot + field, (source + 2) & 0xFFFF)
	for field in [0x0E, 0x12, 0x02, 0x06]:
		put(slot + field, word(0x28))
	var offset: int = h.rom16(source)
	put(slot + 8, h.rom16((source & 0xFF0000) | ((source + offset) & 0xFFFF)))
	for field in [0, 4]:
		put(slot + field, (source + offset + 2) & 0xFFFF)
	put(slot + 0x0A, h.rom16((source & 0xFF0000) | ((source + 2) & 0xFFFF)))

## The build already imports the gated full scene ROM. Reuse the readable decompressor on a
## private image, then transfer its actual changed cells back to the shared memory surface.
func decompress() -> void:
	var decoder = load("res://engine/scene/scene_change.gd").new()
	var before := PackedByteArray()
	before.resize(0x20000)
	for at in 0x20000:
		before[at] = h.rd8(0x7E0000 + at)
	decoder.setup(before, h.rom, range(h.rom.size() / 0x10000))
	decoder.decompress()
	if decoder.stopped != "":
		h.stop("flight decompressor: " + decoder.stopped)
		return
	for base in range(0, 0x20000, 0x400):
		if before.slice(base, base + 0x400) == decoder.ram.slice(base, base + 0x400):
			continue
		for at in range(base, base + 0x400):
			if before[at] != decoder.ram[at]:
				h.store(0x7E0000 + at, decoder.ram[at], 1)

## 80:DD8B / DDB6: transfer to the high / low byte of the interleaved mode-seven store.
func interleaved_upload(high: bool, source: int, destination: int, size: int) -> void:
	port(0x4355, size, 2)
	port(0x4351, 0x19 if high else 0x18)
	port(0x4350, 0)
	port(0x2115, 0x80 if high else 0)
	port(0x2116, destination, 2)
	port(0x4352, source & 0xFFFF, 2)
	port(0x4354, source >> 16)
	port(0x420B, 0x20)

func upload_characters() -> void:
	put(0x2E, 0)
	interleaved_upload(true, word(0x26) | (byte(0x28) << 16), 0, 0x4000)

func upload_map() -> void:
	put(0x2E, 0)
	interleaved_upload(false, word(0x26) | (byte(0x28) << 16), 0, 0x4000)

func upload_palette() -> void:
	put(0x2E, 0)
	upload_colours(0x80, word(0x26) | (byte(0x28) << 16), 0, 0x200)

## 80:C0D0: linked packed blocks: characters, colours, map. Their lengths are in the resource.
func load_terrain() -> void:
	put(0x1E, word(0x1496))
	put(0x20, word(0x1498))
	for part in 3:
		var source: int = word(0x1E) | (word(0x20) << 16)
		put(0x36, (source + 2) & 0xFFFF)
		put(0x1E, (source + 2 + h.rom16(source)) & 0xFFFF)
		put(0x38, word(0x20))
		put(0x3A, 0)
		put(0x3C, 0x7F)
		decompress()
		put(0x26, 0)
		put(0x28, 0x7F)
		if part == 0:
			upload_characters()
		elif part == 1:
			upload_palette()
		else:
			upload_map()

## 80:C0B5: the per-bank terrain sampling rows are an ordinary packed resource.
func load_sampling_rows() -> void:
	put(0x36, 0x1800)
	put(0x38, 0xC6)
	put(0x3A, 0)
	put(0x3C, 0x7F)
	decompress()

## 90:D532: request a palette rotation slot: the slot in $02, or (taken by another range) the one above it, or
## (that one taken too) the one below the slot; the colour number is slot * 8 + $04 with the carry of the third shift.
func request_cycle() -> void:
	var slot: int = word(0x02)
	var low: int = slot & 0xFF
	var shifted: int = (low << 3) & 0xFF
	var carry: int = (low >> 5) & 1
	var palette: int = (shifted + byte(0x04) + carry) & 0xFF
	if byte(0x13D4 + slot) != 0 and palette != byte(0x1374 + slot):
		slot += 1
		if palette != byte(0x1374 + slot) and byte(0x13D4 + slot) != 0:
			slot -= 2
	put(0x1374 + slot, palette, 1)
	var period: int = byte(0x08)
	put(0x13D4 + slot, period, 1)
	put(0x13F4 + slot, -period & 0xFF if period & 0x80 else period, 1)
	put(0x1394 + slot, byte(0x06) if period & 0x80 else 0, 1)
	put(0x13B4 + slot, 0 if period & 0x80 else byte(0x06), 1)

## 90:D582 / D5AF: palette cyclic ranges are shipped through the ordinary CGRAM queue.
func cycle_palettes() -> void:
	if word(0x22EB) & 1:
		return
	for pair in range(0x1E, -1, -2):    # the slot pairs from the top, each pair's even slot first
		cycle_slot(pair)
		cycle_slot(pair + 1)

## 90:D5AF: one slot's countdown; at zero its range turns by one colour and both parts go to the CGRAM queue
func cycle_slot(slot: int) -> void:
	var rate: int = byte(0x13D4 + slot)
	if rate == 0:
		return
	var countdown: int = (byte(0x13F4 + slot) - 1) & 0xFF
	put(0x13F4 + slot, countdown, 1)
	if countdown != 0:
		return
	put(0x13F4 + slot, (-rate if rate & 0x80 else rate), 1)
	var left: int = byte(0x1394 + slot)
	var right: int = byte(0x13B4 + slot)
	if rate & 0x80:
		right = (right + 1) & 0xFF
		left = (left - 1) & 0xFF
		if left == 0:
			left = right
			right = 0
	else:
		left = (left + 1) & 0xFF
		right = (right - 1) & 0xFF
		if right == 0:
			right = left
			left = 0
	put(0x1394 + slot, left, 1)
	put(0x13B4 + slot, right, 1)
	var first: int = byte(0x1374 + slot)
	put(0x28, 0x7E)
	put(0x2E, first)
	put(0x26, 0x6187 + 2 * ((first + right) & 0xFF))
	if left:
		upload_colours(0x80, 0x7E0000 | word(0x26), first, left * 2)
	put(0x2E, (word(0x1374 + slot) + word(0x1394 + slot)) & 0xFF)
	put(0x26, 0x6187 + 2 * first)
	if right:
		upload_colours(0x80, 0x7E0000 | word(0x26), word(0x2E), right * 2)

## 80:BC7A, the route variant: configure the affine state and select its sound.
func prepare_route() -> void:
	put(0x0106, 0x80, 1)
	port(0x2100, 0x80)
	port(0x2105, 7)
	port(0x211A, 0)
	for pair in [[0x149A, 0x100], [0x149C, 0], [0x149E, 0], [0x14A0, 0x100], [WORLD_X, 0], [WORLD_Y, 0],
		[STEP_TURN, 0x18], [0x147A, 0x100], [0x147C, 0x240], [0x147E, 0x7FF], [0x1480, 0xFC01], [STEP_SPEED, 0x30],
		[0xB3, 0], [CAMERA_INDEX, 0x7F], [TRAVEL_HEADING, 0], [TURN_SPEED, 0], [SPEED, 0], [HEADING, 0],
		[0x148A, 0], [0x148C, 0xC6], [0x148E, 0x23DE], [0x1490, 0xC5], [0x1492, 0x25DE], [0x1494, 0xC5],
		[0x1496, 0x37DA], [0x1498, 0xC6]]:
		put(int(pair[0]), int(pair[1]))
	reset_scroll()
	put(0x26, 0xE198)
	put(0x28, 0x80)
	terrain_animation()
	var kind: int = word(SCENE_KIND)
	if kind < 2 or kind >= 5:
		h.stop("80:BC7A route variant %d not transcribed" % kind)
		return
	put(PROGRESS, 0x100 if kind >= 3 else 0)
	put(TRAVEL_HEADING, word(0x0E7A))
	sound(0x28, 0)
	Sound.sender(h, 0x8C85E7, 0x26, 0, false)
	sound(0x28, 0)
	if kind == 2:
		Sound.play_effect(h, 0x42)
	put(0x0E7E, 0)
	put(0x237D, 0xFFFF)

## 80:BE30: the ordinary sprite tiles and colours which accompany the affine background.
func load_scene() -> void:
	load_terrain()
	for transfer in [[0x148A, 0x4000, 0x2000], [0x148E, 0x6000, 0x200]]:
		var source: int = word(int(transfer[0])) | (byte(int(transfer[0]) + 2) << 16)
		queue_vram(source, int(transfer[1]), int(transfer[2]))
	upload_colours(0x80, word(0x1492) | (byte(0x1494) << 16), 0x10, 0x20)
	queue_vram(0xC66BBB, 0x6800, 0x800)
	upload_colours(0x80, 0xC5239E, 0xB0, 0x40)
	queue_vram(0xC66FBB, 0x6C00, 0x800)
	var kind: int = word(SCENE_KIND)
	if kind != 4:
		h.stop("80:BE30 route variant %d not transcribed" % kind)
		return
	put(0x246B, 1)
	h.copy_palette_record(0xBB90, 0)
	h.copy_palette_record(0xBBB0, 2)
	put(0x0F3E, byte(0x0F3E) + 1, 1)
	port(0x2121, 0)
	port(0x4315, 0x200, 2)
	port(0x4312, 0x6187, 2)
	port(0x4314, 0x7E)
	port(0x4310, 0x3B80, 2)
	port(0x420B, 2)
	put(0x0F3E, byte(0x0F3E) - 1, 1)
	put(0x02, 0x0C)
	for cycle in [[0x0D, 3, 8], [8, 3, 0x0A], [5, 3, 0x0F]]:
		put(0x04, int(cycle[0]))
		put(0x06, int(cycle[1]))
		put(0x08, int(cycle[2]))
		request_cycle()

## 80:C4A3, automatic route branch. It overwrites the local control word, not the pad cells.
func advance_route() -> bool:
	var kind: int = word(SCENE_KIND)
	if kind < 2 or kind >= 5:
		h.stop("80:C4A3 route variant %d not transcribed" % kind)
		return false
	if word(PROGRESS) >= 0x200:
		put(SCENE_KIND, 0)
		fade_out()
		return false
	route_position(true)
	route_zoom()
	turn_by(word(0x147A) * 2)
	if kind == 4:
		turn_by(word(0x147A))
	route_volume()
	route_brightness()
	put(0x0B83, (word(0x02) >> 5) | 0x8000)
	sound(0x2C, ((0x96 - word(CAMERA_INDEX)) << 2) & 0xFFFF)
	if not (kind & word(0x0100) & 4):
		put(PROGRESS, word(PROGRESS) + 1)
	put(TURN_LIMIT, word(0x147A))
	return true

func wait() -> void:
	if wait_frame.is_valid():
		wait_frame.call()
	else:
		h.stop("flight: no frame hook for the frame wait 80:858C")

## 80:DE02: fade-out without changing the stored hardware pad words.
func fade_out() -> void:
	var light: int = word(0x0106) & 0x0F
	if light == 0:
		return
	put(0x0B7F, light)
	while word(0x0B7F) != 0 and h.errors.is_empty():
		wait()
		put(0x0106, (word(0x0106) & 0x80) | word(0x0B7F))
		sound(0x28, word(0x0B7F) << 4)
		put(0x0B7F, word(0x0B7F) - 1)


# ---- port-112 run 2: the scene's frame structure (80:BC00 -> 80:C192 -> the loop 80:C284) -------------------------
# Probed on the oracle (receipts probe/probe-dev.jsonl, scripts/probe_loop.py): the setup runs from the entry frame
# E7 to the loop's vblank poll at E7+145 with 120 NMIs (the song upload 8C:85E7 leaves NMI-less frames); the poll
# takes one NMI, the frame wait 80:858C one more; the loop's first pass finds the vblank still on (no NMI), every later
# pass begins with the vblank NMI (frame-locked: 509 one-frame gaps, the counter 7E:0100 steps once per pass).
var frame_nmi: Callable        # the runner's NMI at a frame boundary of the scene (record, then logic)
var setup_nmis: Callable       # the runner's CPU-time NMIs of the setup (the tape's positions), fired before the loop

func stopped() -> bool:
	return not h.errors.is_empty()

func nmi(why: String) -> void:
	if frame_nmi.is_valid():
		frame_nmi.call(why)
	else:
		h.stop("flight: no frame hook for the NMI at %s" % why)

## 80:8E99 on the pass host: the sprite lists reset (fixed-source fills, the two linked lists), then 80:8F8B.
func sprite_lists_reset() -> void:
	put(0xD9, 0)
	var fill_lists: int = h.rom8(0x808DB1)
	for k in 0x100:
		put(0x95AE + k, fill_lists, 1)
	for k in 0xC0:
		put(0xAABC + k, fill_lists, 1)
	var fill_oam: int = h.rom8(0x808DB2)
	for k in 0x220:
		put(0xAC42 + k, fill_oam, 1)
	put(0x143A, 0)
	if Rows.on:
		Rows.oam_clear()                   # 80:8F11, the PPU table cleared after the shadow
	for at in [0xDB, 0xDD, 0xD9, 0xD3]:
		put(at, 0)
	put(0xD5, 0xFFFF)
	put(0xD7, 0x40, 1)
	link_ring(0x9730, 0x96AE, 0x80, 0x81)
	link_ring(0xABDE, 0xAB7C, 0x60, 0x61)
	for at in [0xCB, 0xCD, 0xCF, 0xD1]:
		put(at, 0)
	put(0x972F, 0x81, 1)
	put(0x97B1, 0x81, 1)
	put(0xABDD, 0x61, 1)
	put(0xAC3F, 0x61, 1)
	put(0xD8, 0x96, 1)

## one free list of the sprite cache: next/previous links over `count` entries, the sentinel linking to itself
func link_ring(next_list: int, prev_list: int, head: int, count: int) -> void:
	var previous: int = head
	for entry in count:
		put(next_list + entry, previous, 1)
		put(prev_list + previous, entry, 1)
		previous = entry
	put(next_list + count, count, 1)
	put(prev_list + count, count, 1)

## 80:BC00: the scene from VM opcode 99's call to its return; stops by name at the first routine not written yet.
func run_scene() -> void:
	simple_nmi()                       # 80:8507
	clear_palette()                    # 90:CBCD
	prepare_route()                    # 80:BC7A
	if stopped():
		return
	load_scene()                       # 80:BE30
	if stopped():
		return
	load_sampling_rows()               # 80:C0B5
	if stopped():
		return
	if not loop_setup():               # 80:C192
		return
	scene_end()                        # 80:BC1D

## 80:BC1D: back to the ordinary screen: HDMA off, the ordinary NMI hook, forced blank, the sprite lists and the
## palette bookkeeping reset, the third layer's scroll at -1, and the whole VRAM cleared from a fixed source byte
func scene_end() -> void:
	port(0x420C, 0)
	put(0x72, 0, 1)
	simple_nmi()                       # 80:8507
	put(0x0106, 0x80, 1)
	port(0x2100, 0x80)
	sprite_lists_reset()               # 80:8E99
	clear_palette()                    # 90:CBCD
	for at in [0x2112, 0x2112, 0x2111, 0x2111]:
		port(at, 0xFF)
	port(0x4315, 0, 2)
	port(0x4310, 0x1809, 2)
	port(0x4312, 0x8000, 2)
	port(0x4314, 0x80)
	port(0x2116, 0, 2)
	port(0x420B, 2)

## 80:C192, the route kinds 2..4: mode 7 with BG1 and the sprites, the first frame's work, then the loop 80:C284.
## Returns false when the scene stopped by name.
func loop_setup() -> bool:
	var kind: int = word(SCENE_KIND)
	if kind == 5 or kind >= 10:
		h.stop("flight: 80:C961 (scene kind %d) is not written" % kind)
		return false
	if setup_nmis.is_valid():
		setup_nmis.call()                  # the setup's CPU-time NMIs (decompression, uploads) before the poll
	if stopped():
		return false
	# 80:C1A4: the vblank poll; it passes at once when the setup ended inside the vblank of its last NMI (CPU
	# time: the runner reads it from the tape's flight_frames loop frame)
	if not h.has_meta("flight_poll_nmi") or bool(h.get_meta("flight_poll_nmi")):
		nmi("setup poll")
	put(0x0106, 0, 1)
	port(0x2100, 0)
	put(0x72, 0, 1)
	port(0x420C, 0)
	port(0x2105, 7)
	port(0x212C, 0x11)
	port(0x212D, 1)
	port(0x2131, 0x10)
	put(0x0B83, 0x800F)
	put(0x0106, 0x80, 1)
	port(0x2100, 0x80)
	sprite_lists_reset()               # 80:8E99
	put(0x0106, 0, 1)
	port(0x2100, 0)
	if word(0x0B1D) == 0:
		markers()                      # 80:D81F
		hide_markers()                 # 80:D7D2
	move_world()                       # 80:DB09
	matrix()                           # 80:D919
	centre_scroll()                    # 80:DC22
	motion_step()                      # 80:CEA4
	camera()                           # 80:DF33
	marker_fade()                      # 80:D7F5
	Small.run(h, 0x808FED)
	release_cache_range(0x6000, 0x65FF)  # 80:8DB4
	release_cache_range(0x6700, 0x6FFF)
	if not objects():                  # 80:C6D2
		return false
	write_matrix()
	wait()                             # 80:858C
	reset_free_lists()                 # 80:8F84
	Small.run(h, 0x808FED)
	var first := true
	while not stopped():
		# 80:C284: the vblank poll: the first pass still finds the vblank of the setup's wait
		if not first:
			nmi("vblank")
		first = false
		write_matrix()
		reset_free_lists()             # 80:8F84
		if not advance_route():        # 80:C4A3 (its end: 80:DE02, then the scene's return)
			return not stopped()
		move_world()                   # 80:DB09
		matrix()                       # 80:D919
		centre_scroll()                # 80:DC22
		motion_step()                  # 80:CEA4
		marker_fade()                  # 80:D7F5
		camera()                       # 80:DF33
		brightness_step()              # 80:DF05
		if not object_scripts():       # 80:C7BC
			return false
		cycle_palettes()               # 90:D582
		Small.run(h, 0x808FED)
	return false

## 80:C22C / C28B: the matrix and centre from their shadows to the mode-7 ports, low byte then high byte
func write_matrix() -> void:
	for pair in [[0x211B, 0x149A], [0x211C, 0x149C], [0x211D, 0x149E], [0x211E, 0x14A0], [0x211F, 0x14A2],
			[0x2120, 0x14A4]]:
		port(int(pair[0]), byte(int(pair[1])))
		port(int(pair[0]), byte(int(pair[1]) + 1))

## 80:D7D2: the two fixed sprite entries off screen (their high-table bits and positions)
func hide_markers() -> void:
	put(0xAE4D, 0xFFEA)
	put(0xAE4F, 0xAAFF)
	put(0xACF6, 0xE000)
	put(0xACFA, 0xE000)

## 80:D7F5: the marker pair's countdown while the map view is shown ($0B1D), else back to hidden
func marker_fade() -> void:
	if ((word(SCENE_KIND) - 0x0A) & 0x8000) != 0 and word(0x0B1D) != 0:
		if ((word(0x0E7C) - 0x1C) & 0x8000) == 0:
			markers()
			return
		put(0x0E7C, word(0x0E7C) + 1)
		hide_markers()
		return
	var count: int = (word(0x0E7C) - 1) & 0xFFFF
	if count & 0x8000:
		count = 0
	put(0x0E7C, count)
	hide_markers()

## 80:D81F: the markers' colour pulse (one CGRAM word from the frame counter) and their sprite entries from the
## record at 80:E1D4, placed from the world position and the heading
func markers() -> void:
	var pulse: int = word(0x0100) & 0x3F
	if pulse & 0x20:
		pulse ^= 0x3F
	put(0x0E80, pulse)
	put(0x0E80, ((pulse << 5) | pulse) & 0xFFFF)
	put(0x30, 0)
	upload_colours(0x80, 0x000E80, 0xC1, 2)
	for k in range(0, 0x2C, 2):
		put(0xACF6 + k, h.rom16(0x80E1D4 + k))
	put(0xAE4D, 0xAAAA)
	put(0xAE4F, 0xAAAA)
	var across: int = marker_coordinate(word(WORLD_X), 4, 7)
	put(0x02, across)
	put(0xACF6, across, 1)
	var down: int = marker_coordinate(word(WORLD_Y), 0x0D, 0x9F)
	put(0x04, down)
	put(0xACF7, down, 1)
	var dx: int = marker_offset(SINE)
	put(0x16, dx)
	put(0xACFA, (across - dx) & 0xFF, 1)
	var dy: int = marker_offset(COSINE)
	put(0x1A, dy)
	put(0xACFB, (down - dy) & 0xFF, 1)

## a world coordinate (0..$7FF) to the marker's screen cell: 3/128 of it, wrapped to 48, plus the origin
func marker_coordinate(position: int, bias: int, origin: int) -> int:
	var cell: int = ((((position >> 1) + position) & 0xFFFF) >> 6) + bias
	if ((cell - 0x30) & 0x8000) == 0:
		cell -= 0x30
	return (cell + origin) & 0xFFFF

## the heading's table word over 32, sign-extended from 11 bits
func marker_offset(table: int) -> int:
	var v: int = h.rom16(table + ((word(0xBD) << 1) & 0xFFFF)) >> 5
	if v & 0x400:
		v |= 0xF800
	return v

## 80:CEA4: the heading follows the turn speed; friction on released axes, then the glider's tilt (80:CF23/CF33)
func motion_step() -> void:
	var travel: int = (word(TRAVEL_HEADING) + word(TURN_SPEED)) & 0xFFFF
	put(TRAVEL_HEADING, travel)
	put(HEADING, ((travel + 0x80) & 0xFF00) >> 8)
	var pad: int = word(PAD_LATCH)
	if pad & 0x0300 == 0:
		turn_friction()
	pad = word(PAD_LATCH)
	if pad & 0x0C00 == 0:
		speed_friction()
	pad = word(PAD_LATCH)
	if pad & 0x0800 and pad & 0x0300:
		# 80:CF23: Up with Left or Right
		if pad & 0x0200:
			tilt_toward(true)
		elif pad & 0x0100:
			tilt_toward(false)
	else:
		# 80:CF33: back to level (tilt 15)
		var tilt: int = word(0x14C8)
		if tilt != 0x0F:
			tilt_toward(((tilt - 0x0F) & 0x8000) != 0)
	glider_rows()

## 80:CF42 (raise) / CFAC (lower): the tilt steps by one toward 15 + speed x turn / 256 (signed)
func tilt_toward(raise: bool) -> void:
	var speed: int = word(SPEED)
	if speed & 0x8000:
		speed = (-speed) & 0xFFFF
	var factor: int = (speed >> 7) & 0xFF
	var turn: int = word(TURN_SPEED)
	var negative: bool = (turn & 0x8000) != 0
	if negative:
		turn = (-turn) & 0xFFFF
	if ((turn - word(0x147A)) & 0x8000) == 0:
		turn = word(0x147A)
	var product: int = factor * ((turn >> 4) & 0xFF)
	var lean: int = product >> 4
	if negative:
		lean = (-lean) & 0xFFFF
	var target: int = (lean + 0x0F) & 0xFFFF
	var below: bool = ((target - word(0x14C8)) & 0x8000) != 0
	if raise and not below:
		put(0x14C8, word(0x14C8) + 1)
	elif not raise and below:
		put(0x14C8, word(0x14C8) - 1)

## 80:D018: the glider's sprite words for the tilt (record 80:E304 + 64 x tilt, plus the shade $14CA) and their
## attribute bytes from the same record's even bytes in bank $B0
func glider_rows() -> void:
	var at: int = (word(0x14C8) << 6) & 0xFFFF
	for k in 32:
		put(0x2050 + 2 * k, h.rom16(0x800000 | ((0xE304 + at + 2 * k) & 0xFFFF)) + word(0x14CA))
	for k in 32:
		put(0x2090 + k, h.rom8(0xB00000 | ((0xE304 + at + 2 * k) & 0xFFFF)), 1)

## 80:8DB4: release the sprite cache's entries for the VRAM range dp $2E..$30 (16-byte units below $80 in the
## 16x16 cache, then the 8x8 cache)
func release_cache_range(first: int, last: int) -> void:
	put(0x2E, first)
	put(0x30, last)
	var low: int = (first & 0x1FF0) >> 4
	put(0x2E, low)
	var high: int = ((last & 0x1FF0) >> 4) + 1
	put(0x30, high)
	put(0x14, high if high < 0x80 else 0x80)
	if low < 0x80:
		var entry: int = low
		while true:
			unlink_entry(0x96AE, 0x9730, entry)
			put(0x95AE + entry, 0xFF, 1)
			entry = (entry + 1) & 0xFF
			if entry == byte(0x14):
				break
	var small_first: int = (low - 0x80) & 0xFFFF
	if small_first & 0x8000:
		small_first = 0
	put(0x12, (small_first >> 2) & 0xFFF8)
	var small_last: int = (high - 0x80) & 0xFFFF
	if small_last & 0x8000:
		return
	put(0x14, (small_last >> 2) | 7)
	var entry: int = byte(0x12)
	while entry != byte(0x14):
		unlink_entry(0xAB7C, 0xABDE, entry)
		put(0xAABC + entry, 0xFF, 1)
		entry = (entry + 1) & 0xFF

## one cache entry out of its ring (previous list, next list), then linked to itself
func unlink_entry(prev_list: int, next_list: int, entry: int) -> void:
	var before: int = byte(prev_list + entry)
	var after: int = byte(next_list + entry)
	put(next_list + before, after, 1)
	put(prev_list + after, byte(prev_list + entry), 1)
	put(prev_list + entry, entry, 1)
	put(next_list + entry, entry, 1)

## 80:8F84: when a reset is requested (dp $D9), splice each free list's pending chain back and empty it
func reset_free_lists() -> void:
	if word(0xD9) == 0:
		return
	put(0xD9, 0)
	splice_free_lists()

## 80:8F8B: the reset itself (80:8E99 jumps here without the request test)
func splice_free_lists() -> void:
	for at in [0xCB, 0xCD, 0xCF, 0xD1]:
		put(at, 0)
	for ring in [[0x972F, 0x97B0, 0x97B1, 0x96AE, 0x9730, 0x81, 0x80], [0xABDD, 0xAC3E, 0xAC3F, 0xAB7C, 0xABDE, 0x61, 0x60]]:
		var pending: int = byte(int(ring[0]))
		if pending != int(ring[5]):
			var tail: int = byte(int(ring[1]))
			put(int(ring[3]) + tail, pending, 1)
			put(int(ring[4]) + pending, tail, 1)
			var last: int = byte(int(ring[2]))
			put(int(ring[3]) + last, int(ring[6]), 1)
			put(int(ring[1]), last, 1)
	put(0x972F, 0x81, 1)
	put(0x97B1, 0x81, 1)
	put(0xABDD, 0x61, 1)
	put(0xAC3F, 0x61, 1)
	put(0xD8, 0x96, 1)

## 80:C6D2: the scene's objects (the glider and its shadow) started from their script records (the route kinds 4
## and 5; the other kinds' objects are not written)
func objects() -> bool:
	var kind: int = word(SCENE_KIND)
	if kind == 4:
		start_object(GLIDER, 0x5A76)
		start_object(SHADOW, 0x5A7E)
	elif kind == 5:
		start_object(GLIDER, 0x5A7A)
		start_object(SHADOW, 0x5A82)
	else:
		h.stop("flight: 80:C6D2 for scene kind %d is not written" % kind)
	return not stopped()

const GLIDER := 0x681D
const SHADOW := 0x682D
const SCRIPT_RECORDS := 0xC40000

## 90:80CE: the object's script record (90:817B: start position and bank), then one run of its script (90:80D2)
func start_object(obj: int, record: int) -> void:
	var start: int = h.rom16(SCRIPT_RECORDS | record)
	put(obj + 0x03, start)
	put(obj + 0x00, start)
	put(obj + 0x0E, 0)
	put(obj + 0x02, h.rom8(SCRIPT_RECORDS | (record + 2)), 1)
	put(obj + 0x05, 1, 1)
	h.run_scripts(obj)

## 80:C7BC: the objects' per-frame script steps and their sprites at the screen centre (80:C82B: the kinds below 2
## and 4, 5; the shadow only while $246B is set)
func object_scripts() -> bool:
	var kind: int = word(SCENE_KIND)
	if not (kind == 4 or kind == 5 or ((kind - 2) & 0x8000) != 0):
		h.stop("flight: 80:C7D7 (the objects of scene kind %d) is not written" % kind)
		return false
	draw_object(GLIDER, 0x80, 0x70, 0)
	if not stopped() and word(0x246B) != 0:
		draw_object(SHADOW, 0x80, 0x70, 2)
	return not stopped()

## one object: the emit position and flags, its script step (90:80D2), then its sprite (90:81BD -> 80:9032)
func draw_object(obj: int, x: int, y: int, attribute: int) -> void:
	put(0x02, x)
	put(0x04, y)
	put(obj + 0x0C, attribute)
	put(0x06, 0x30)
	put(0x08, 0)
	h.run_scripts(obj)
	if stopped():
		return
	var record: int = word(obj + 0x06)
	if record == 0:
		return                           # 90:81EF: no sprite this frame
	put(0x26, record)
	put(0x28, byte(obj + 0x08), 1)
	put(0x06, byte(0x06) | byte(obj + 0x0C), 1)
	SpriteSystem.run(h, 0x809032)
