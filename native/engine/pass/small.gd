## small.gd — the small top-level systems of the frame-logic pass 8E:E3EF as readable native logic (mission port-041,
## rewritten readable in port-074; the line-by-line form is native/checks/reference/pass/small.gd).
##
## Each system is a function over the pass host's memory (`h.rd8` / `h.rd16` reads, `h.store` stores at bank-$7E
## WRAM addresses, ROM tables read from the gated image at their original addresses). No system works the CPU's
## registers: the pass calls each one as a plain function (skeleton.gd) and the exit registers the original leaves are
## dead (the per-pass check compares the live ones: the stack depth, the data bank and the widths, all unchanged).
## An arm no recording reached ends in `stop("<address> ... not transcribed")`: an error by name, never a guess.
## Sound senders stay named events (objpass.gd `emit_sound`), the CGRAM upload the landed palette request's
## (palette_request.gd `upload_cgram`), the hardware multiplier I/O stores ($4202) and product reads ($4216) as landed.
extends RefCounted

const SpriteSys = preload("res://engine/sprites/system.gd")   # port-108: the sprite request insert 80:9609

const ROUTINES := [0x8CF522, 0x9098F2, 0x808FED, 0x8C89B7, 0x91C62E, 0x91BA84, 0x8CCA8E, 0x8CC7F9, 0x9198EE, 0x90DBC1, 0x8F950B, 0x8F8979]

const PASS_WRAM := 0x7E0000                 # bank-$7E WRAM (the low 8 KiB is mirrored in the pass's banks)
const PASS_SOUND_SEND := 0x8C84F1           # the sound sender (a command and its argument)
const PASS_SOUND_EFFECT := 0x8C8662         # the sound-effect sender


## The system of `target`; 8F:8979 (the HUD) runs in hud.gd and is entered by the skeleton through its own frame.
## Returns the system's outcome: the values it decided on, by name (what the checks map onto the original's exit).
static func run(h, target: int) -> Dictionary:
	match target:
		0x8CF522: return pass_music_request(h)
		0x9098F2: return {"left": pass_shake_countdown(h)}
		0x808FED: pass_oam_reset(h)
		0x8C89B7: return pass_sound_fade(h)
		0x91C62E: pass_mode_dispatch(h)
		0x91BA84: return {"second_record": pass_colour_requests(h)}
		0x8CCA8E: return {"markers": pass_markers(h)}
		0x8CC7F9: return {"read_end": pass_queue_step(h)}
		0x9198EE: pass_record_steps(h)
		0x90DBC1: pass_sprite_records(h)
		0x8F950B: return pass_health_blink(h)
		_:
			h.stop("small system %06X not transcribed" % target)
	return {}


static func pass_w16(h, offset: int) -> int:
	return h.rd16(PASS_WRAM + offset)


static func pass_put16(h, offset: int, value: int) -> void:
	h.store(PASS_WRAM + offset, value & 0xFFFF, 2)


## 8C:F522 — the music-request ring: the request word $0EC8 against the ring's top entry ($3ABE + the byte index
## $3BBE). A new request is pushed (one slot down unless the top entry is free), then the table 8C:F617 of list
## pointers (bank $8C, 0 ends) is walked for a list whose words all match the ring from its top.
## Returns the request, the ring top, whether it was pushed, and for a walk: the table index of its end, the list
## offset of the last mismatch and whether that list word was not below the ring's (or the request against the old
## top entry when no list was tried).
static func pass_music_request(h) -> Dictionary:
	var request: int = pass_w16(h, 0x0EC8)
	var top: int = h.rd8(PASS_WRAM + 0x3BBE)
	var top_entry: int = pass_w16(h, 0x3ABE + top)
	var outcome := {"request": request, "top": top, "pushed": false}
	if request == top_entry:
		return outcome
	outcome.pushed = true
	outcome.last_offset = -1
	outcome.not_below = request >= top_entry
	if top_entry != 0:
		top = (top - 2) & 0xFF
		h.store(PASS_WRAM + 0x3BBE, top, 1)
	outcome.top = top
	pass_put16(h, 0x3ABE + top, request)
	pass_put16(h, 0x0028, 0x008C)             # the list pointer's bank (dp $26..$28)
	var table_index := 0
	while true:
		var list: int = h.rd16(0x8CF617 + table_index)
		if list == 0:
			outcome.lists_end = table_index
			return outcome
		pass_put16(h, 0x0026, list)
		var ring_index := top
		var list_offset := 0
		while true:
			var word: int = h.rd16((0x8C0000 | list) + list_offset)
			if word == 0:
				# 8C:F571: every word matched. The word after the list's end is its handler less one (the original
				# pushes it and returns into it); the handler's return ends the walk.
				outcome.matched = list
				outcome.handler = (h.rd16((0x8C0000 | list) + list_offset + 2) + 1) & 0xFFFF
				outcome.merge(pass_sequence_handler(h, 0x8C0000 | outcome.handler))
				return outcome
			var ring_word: int = pass_w16(h, 0x3ABE + ring_index)
			if word != ring_word:
				outcome.last_offset = list_offset
				outcome.not_below = word >= ring_word
				break
			list_offset = (list_offset + 2) & 0xFF
			ring_index = (ring_index + 2) & 0xFF
		table_index = (table_index + 2) & 0xFF
	return outcome


## The handler of a matched pad sequence (8C:F571's dispatch); a handler no recording reached stops by name.
static func pass_sequence_handler(h, handler: int) -> Dictionary:
	match handler:
		0x8CF57D:
			return pass_select_pressed(h)
		_:
			h.stop("%02X:%04X the matched pad sequence's handler not transcribed" % [handler >> 16, handler & 0xFFFF])
	return {}


## 8C:F57D — SELECT pressed (the list holding the SELECT bit alone). A pending SELECT script ($0EB4, top bit clear)
## would start when the leader is free to act (its +$10 bit 5 clear); none pending, the leader passes to the other
## party member (8C:F5A8) unless either of them is busy (+$10 bit 5 of $4E89 or $4F37).
static func pass_select_pressed(h) -> Dictionary:
	var pending: int = pass_w16(h, 0x0EB4)
	if (pending & 0x8000) == 0:
		var leader: int = pass_w16(h, 0x0F44)
		if (pass_w16(h, leader + 0x0010) & 0x0020) != 0:
			return {"select": "busy", "word": leader}
		h.stop("8C:F58D the pending SELECT script %04X (8C:D241) not transcribed" % pending)
		return {"select": "stopped"}
	if ((pass_w16(h, 0x4E99) | pass_w16(h, 0x4F47)) & 0x0020) != 0:
		return {"select": "busy", "word": pass_w16(h, 0x4E99) | pass_w16(h, 0x4F47)}
	return pass_switch_leader(h)


## 8C:F5A8 — the leader switch. A running low-health blink ($0B49 set) is cleared and the party's plain colours
## ($7E:6349, 31 colours) queued for CGRAM $E1 (80:85FA from bank $8C). The leader word $0F44 flips between the
## records $4E89 and $4F37; the new leader's alert level (+$2E) is cut to $400, the old one's excited bit (+$12 bit
## 11) cleared. The new leader's follow track (+$98) passes to the old leader (the new one keeps none, $FFFF), is
## owned by it and restarted at its cell (8F:98E8, dp $4C the old leader, dp $4E the track); the new leader's own
## track (+$6A) goes back to the free list (8F:98C7).
## Returns the old and the new leader and the track handed over.
static func pass_switch_leader(h) -> Dictionary:
	var phase: int = pass_w16(h, 0x0B49)
	pass_put16(h, 0x0B49, 0)
	if phase != 0:
		pass_put16(h, 0x0028, 0x007E)
		pass_put16(h, 0x0026, 0x6187 + 0x01C2)
		pass_put16(h, 0x002E, 0x00E1)
		h.upload_cgram(PASS_WRAM | (0x6187 + 0x01C2), 0x00E1, 0x003E, 0x8C)
	var old: int = pass_w16(h, 0x0F44)
	var new: int = old ^ 0x01BE
	pass_put16(h, 0x0F44, new)
	if ((0x0400 - pass_w16(h, new + 0x002E)) & 0x8000) != 0:
		pass_put16(h, new + 0x002E, 0x0400)
	pass_put16(h, old + 0x0012, pass_w16(h, old + 0x0012) & 0xF7FF)
	var track: int = pass_w16(h, new + 0x0098)
	pass_put16(h, old + 0x0098, track)
	pass_put16(h, 0x004E, track)
	pass_put16(h, new + 0x0098, 0xFFFF)
	pass_put16(h, 0x004C, old)
	pass_put16(h, (0x3C14 + track) & 0xFFFF, old)
	h.restart_track(track)
	h.anim_release_slot_track(new)
	return {"select": "switched", "old": old, "new": new, "track": track}


## 90:98F2 — the screen-shake countdown $C9: when it runs out, the shake state $C3/$C5/$C7/$C9 is cleared (90:9893).
## Returns the countdown left.
static func pass_shake_countdown(h) -> int:
	var left: int = pass_w16(h, 0x00C9)
	if left == 0:
		return 0
	left -= 1
	if left == 0:
		for cell in [0x00C3, 0x00C5, 0x00C7, 0x00C9]:
			pass_put16(h, cell, 0)
		return 0
	pass_put16(h, 0x00C9, left)
	return left


## 80:8FED — the OAM shadow's unused tail ($AC42 + offsets from the used end $D3 up to last frame's end $143A) filled
## with $E0E0 (off-screen), four bytes per step from the top; then the per-frame sprite bookkeeping reset: $143A := the
## used end, the slots $15D8 + [$CB] and $163E + [$CD] cleared, $D3 := 0, $D5 := $01FF, $D7 := $40 (byte), $D9 := 1.
static func pass_oam_reset(h) -> void:
	var used_end: int = pass_w16(h, 0x00D3)
	var last_end: int = pass_w16(h, 0x143A)
	if used_end < last_end:
		var at := last_end
		while true:
			at = (at - 2) & 0xFFFF
			pass_put16(h, 0xAC42 + at, 0xE0E0)
			at = (at - 2) & 0xFFFF
			pass_put16(h, 0xAC42 + at, 0xE0E0)
			if at == pass_w16(h, 0x00D3):
				break
	pass_put16(h, 0x143A, used_end)
	pass_put16(h, 0x15D8 + h.rd8(PASS_WRAM + 0x00CB), 0)
	pass_put16(h, 0x163E + h.rd8(PASS_WRAM + 0x00CD), 0)
	pass_put16(h, 0x00D3, 0)
	pass_put16(h, 0x00D5, 0x01FF)
	h.store(PASS_WRAM + 0x00D7, 0x40, 1)
	pass_put16(h, 0x00D9, 0x0001)


## 8C:89B7 — the music fade: the level $9A (byte) moves by the signed step $9B (byte). Rising past $FF it holds at $FF
## and the fade ends; falling below 0 the fade ends with the stop requests $1A (argument 0) and $1C (argument $8000),
## and the level stored is the sender's handed-back word (its low byte; the word is the next request's argument).
## Every moving step ends with the volume request $28 (argument: the level). Returns whether the level moved, the
## step and the unclamped sum of step and level (nine bits).
static func pass_sound_fade(h) -> Dictionary:
	var step: int = h.rd8(PASS_WRAM + 0x009B)
	if step == 0:
		return {"moved": false}
	var sum: int = step + h.rd8(PASS_WRAM + 0x009A)
	var argument: int = sum & 0xFF
	if step < 0x80:
		if sum > 0xFF:
			h.store(PASS_WRAM + 0x009B, 0, 1)
			argument = 0xFF
	elif sum <= 0xFF:
		h.store(PASS_WRAM + 0x009B, 0, 1)
		argument = pass_fade_out_requests(h)
	h.store(PASS_WRAM + 0x009A, argument & 0xFF, 1)
	h.emit_sound(0x8C89D4, PASS_SOUND_SEND, 0x0028, argument)
	return {"moved": true, "step": step, "level_sum": sum}


## 8C:89DE — the end of a fade-out: the stop requests $1A and $1C sent at the byte width of the original's accumulator
## (the sender counts the call at its caller's width); the second sender's handed-back word is returned.
static func pass_fade_out_requests(h) -> int:
	var first_back: int = h.emit_sound(0x8C89E7, PASS_SOUND_SEND, 0x001A, 0x0000, true)
	# the second request's command word keeps the first handshake's high byte (the original loads only its low byte)
	return h.emit_sound(0x8C89F0, PASS_SOUND_SEND, (first_back & 0xFF00) | 0x001C, 0x8000, true) & 0xFFFF


## 91:C62E — the mode word $23B5: 0 returns; the modes 1.. dispatch to their handlers (not reached by the demo).
static func pass_mode_dispatch(h) -> void:
	if pass_w16(h, 0x23B5) != 0:
		h.stop("91:C63C the $23B5 mode dispatch not transcribed")


## 91:BA84 — the odd-frame colour refresh (90:CA01), then the $0FB4 request walk: with the request cell set it is
## cleared and every object of the active list from $3DDF (linked by +$5E) takes its status effects' step (91:BAA6,
## tail_g/object_status.gd, over the same memory). Returns the second party record the odd-frame refresh looked at
## (-1: an even frame).
static func pass_colour_requests(h) -> int:
	var second_record := pass_odd_frame_colours(h)
	if not h.errors.is_empty():
		return second_record
	if pass_w16(h, 0x0FB4) != 0:
		pass_put16(h, 0x0FB4, 0)
		var status = load("res://engine/tail_g/object_status.gd").new()
		status.adopt(h)
		var object: int = pass_w16(h, 0x3DDF)
		while true:
			status.status_effects_step(object)
			if not h.errors.is_empty():
				break
			var next: int = pass_w16(h, object + 0x005E)
			if next == 0:
				break
			object = next
		h.adopt(status)
	return second_record


## 90:CA01 — on odd frames ($0100 bit 0) the two party records' ($0F40 / $0F42) colour requests (+$9A) are served; the
## upload flag $1A is cleared first. Returns the second record (-1 on an even frame).
static func pass_odd_frame_colours(h) -> int:
	if (pass_w16(h, 0x0100) & 0x0001) == 0:
		return -1
	pass_put16(h, 0x001A, 0)
	var first_record: int = pass_w16(h, 0x0F40)
	if pass_w16(h, 0x009A + first_record) != 0:
		pass_record_colours(h, first_record, pass_w16(h, 0x0A2F), 0x088A)
		if not h.errors.is_empty():
			return -1
		pass_put16(h, 0x001A, 0x0001)
	var second_record: int = pass_w16(h, 0x0F42)
	if pass_w16(h, 0x009A + second_record) != 0:
		pass_record_colours(h, second_record, pass_w16(h, 0x0A79), 0x08AA)
		if not h.errors.is_empty():
			return second_record
		pass_put16(h, 0x001A, pass_w16(h, 0x001A) | 0x0002)
	pass_upload_record_colours(h, pass_w16(h, 0x001A))
	return second_record


## 90:CA14 / 90:CA3D: a record's sixteen colours copied from bank $90 (from the word `source`) into its colour line at
## `line`, then the record's cycled colour (90:CAA0) written over two of them.
static func pass_record_colours(h, record: int, source: int, line: int) -> void:
	for i in range(0, 0x20, 2):
		pass_put16(h, line + i, h.rom16(0x900000 | ((source + i) & 0xFFFF)))
	pass_cycle_colour(h, record)


## 90:CAA0: the colour cycle of a record (in X). Its cycle bit (+$9C, a single bit) turns on (bit 15 wraps to bit 0)
## until it meets a requested bit of +$9A; the bit picks a colour table (the word table 90:C990, a word per bit) whose
## pointer goes to direct page $16 (bank $90 in $18). The table index (+$9E) runs up by two to $1E and back down by
## two (bit 15 set: on the way down); at the bottom the cycle bit turns on once more. The table colour at the index
## before the step is stored twice: at $08A6/$08A8 for the first party record ($0F40), else at $08C6/$08C8.
static func pass_cycle_colour(h, record: int) -> void:
	var turns := 0
	while (pass_w16(h, 0x009C + record) & pass_w16(h, 0x009A + record)) == 0:
		pass_put16(h, 0x009C + record, pass_next_cycle_bit(pass_w16(h, 0x009C + record)))
		turns += 1
		if turns > 16:
			h.stop("90:CAA0 no cycle bit meets the request word")
			return
	var bits: int = pass_w16(h, 0x009C + record)
	var bit := 0
	while (bits & (1 << bit)) == 0:
		bit += 1
	var table: int = h.rom16(0x90C990 + 2 * bit)
	pass_put16(h, 0x0016, table)
	pass_put16(h, 0x0018, 0x0090)
	var phase: int = pass_w16(h, 0x009E + record)
	var index: int
	if phase & 0x8000:
		index = phase ^ 0x8000
		var down: int = (index - 2) & 0xFFFF
		if down == 0:
			pass_put16(h, 0x009C + record, pass_next_cycle_bit(pass_w16(h, 0x009C + record)))
			pass_put16(h, 0x009E + record, 0)
		else:
			pass_put16(h, 0x009E + record, down ^ 0x8000)
	else:
		index = phase
		var up: int = (index + 2) & 0xFFFF
		pass_put16(h, 0x009E + record, 0x801E if up == 0x0020 else up)
	var colour: int = h.rom16((0x900000 + table + index) & 0xFFFFFF)
	var at := 0x08A6 if record == pass_w16(h, 0x0F40) else 0x08C6
	pass_put16(h, at, colour)
	pass_put16(h, at + 2, colour)


## The next cycle bit: one place up, bit 15 wrapping to bit 0.
static func pass_next_cycle_bit(bits: int) -> int:
	var next := (bits << 1) & 0xFFFF
	return 0x0001 if bits & 0x8000 else next


## 90:CA60: the colour lines the flag $1A names go to colour memory (80:85FA from $00:088A / $00:08AA; source in direct
## page $26 / $28, the first colour in $2E): bit 0 alone the first line ($20 bytes to colour $E0), bit 1 alone the
## second ($20 bytes to colour $F0), both lines together ($40 bytes to colour $E0).
static func pass_upload_record_colours(h, which: int) -> void:
	if which == 0:
		return
	var count := 0x0040
	var colour := 0x00E0
	var source := 0x088A
	if which == 0x0002:
		count = 0x0020
		colour = 0x00F0
		source = 0x08AA
	elif which < 0x0002:
		count = 0x0020
	pass_put16(h, 0x002E, colour)
	pass_put16(h, 0x0026, source)
	pass_put16(h, 0x0028, 0)
	SpriteSys.run(h, 0x8085FA, 0, count)


## 8C:CA8E — $011E copied to $0120, then the $0B79 marker bits (each draws a marker sprite through 80:9032).
## Returns the marker word.
static func pass_markers(h) -> int:
	pass_put16(h, 0x0120, pass_w16(h, 0x011E))
	var markers: int = pass_w16(h, 0x0B79)
	for bit in [0x0001, 0x0002, 0x0080, 0x0040, 0x0004, 0x0010, 0x0008, 0x0020]:
		if (markers & bit) != 0:
			h.stop("8C:CA8E the $0B79 bit %04X marker arm not transcribed" % bit)
			return markers
	return markers


## 8C:C7F9 — the message queue: the text log $0DFD (3-byte text pointers) from its read end $0B2F to its write end
## $0B31 (port-108). Empty, or the text record open ($0B2B bit 15): nothing. A message on show counts its frames
## down ($0B2B); at zero the read end steps on (wrapping after $18) and the box on record $034D closes (8C:B1AC).
## With none on show the next is shown: its pointer into dp $22..$24, its time 120 frames (60 when nine or more bytes
## of the log wait), the box record $034D set up (8C:C852), opened (8C:B051) with bit 4 of +$12, and run (8C:A198).
## Returns the queue's read end.
static func pass_queue_step(h) -> int:
	var read_end: int = pass_w16(h, 0x0B2F)
	if read_end == pass_w16(h, 0x0B31):
		return read_end
	var state: int = pass_w16(h, 0x0B2B)
	if state & 0x8000:
		return read_end
	if state != 0:
		state = (state - 1) & 0xFFFF
		pass_put16(h, 0x0B2B, state)
		if state == 0:
			pass_put16(h, 0x0B2F, 0 if read_end == 0x0018 else read_end + 3)
			h.text_box_close(0x034D, true)
		return read_end
	pass_put16(h, 0x0022, pass_w16(h, 0x0DFD + read_end))
	pass_put16(h, 0x0023, pass_w16(h, 0x0DFE + read_end))
	var waiting: int = (pass_w16(h, 0x0B31) - read_end) & 0xFFFF
	if waiting & 0x8000:
		waiting = (waiting + 0x0017) & 0xFFFF       # SBC #$FFE8 after the borrow
	pass_put16(h, 0x0B2B, 0x003C if ((waiting - 9) & 0x8000) == 0 else 0x0078)
	for field in MESSAGE_BOX_RECORD:
		pass_put16(h, 0x034D + int(field[0]), int(field[1]))
	h.text_box_open(0x034D)
	pass_put16(h, 0x035F, pass_w16(h, 0x035F) | 0x0010)
	h.text_run(0x034D)
	return read_end

## 8C:C852: the message box record's fields (offset from $034D, value), in the original's store order.
const MESSAGE_BOX_RECORD := [[0x0A, 0], [0x0C, 0], [0x04, 4], [0x06, 1], [0x08, 0], [0x16, 1], [0x14, 0x14],
		[0x1C, 0x1E], [0x1E, 2], [0x20, 0x10], [0x24, 0], [0x28, 0], [0x26, 0x1F64], [0x2A, 1]]


## 91:98EE — the record tables $3364..$3564 (stride $40) and $3564..$3914 (stride $76): a record whose +$14 word is
## set runs its step 91:9750 with its +$28 word in direct page $4C, again while the step hands back the carry set.
static func pass_record_steps(h) -> void:
	for table in [[0x3364, 0x3564, 0x0040], [0x3564, 0x3914, 0x0076]]:
		var record: int = table[0]
		while record < table[1]:
			while pass_w16(h, record + 0x0014) != 0:
				pass_put16(h, 0x004C, pass_w16(h, record + 0x0028))
				var again := pass_record_step(h, record)
				if not h.errors.is_empty():
					return
				if not again:
					break
			record += table[2]


## The record step 91:9750 (a record in Y): its list entry (+$14, an offset into bank $91) names the step routine by
## its first word, an index into the routine table 91:8000 (X keeps the index). Returns the routine's carry (set: the
## record steps again). The routines are the readable script commands of other chains, run over the same memory:
## the object-script steps (hub_screens/object_scripts.gd and tail_d/script_commands.gd), the palette step 91:C4C5
## (tail_g/object_status.gd) and the layer scroll 91:C49D (tail_d/layer_scroll.gd); each command's exit carry is
## the one its exits leave (all of them the same, except the list draw 91:9BAA, whose carry its model returns). A
## routine no chain holds stays a named stop: the dispatch is not the whole of 91:9750.
static func pass_record_step(h, record: int) -> bool:
	var index: int = h.rd16(0x910000 | pass_w16(h, record + 0x0014))
	var routine: int = h.rom16(0x910000 | ((0x8000 + index) & 0xFFFF))
	var chain: String = PASS_RECORD_STEP_CHAINS.get(routine, "")
	if chain == "":
		h.stop("91:9750 the record step routine 91:%04X not transcribed" % routine)
		return false
	var steps = load(chain).new()
	steps.adopt(h)
	var carry := true
	match routine:
		0x9BAA:
			carry = steps.draw_list(record)
		0x9B62:
			carry = steps.hold_or_follow(record)
		0x9F7D:
			steps.script_tick_wait(record, index)
			carry = false
		0x99D8:
			steps.script_step_cursor(record, pass_w16(h, 0x004C))
			carry = false
		0x9A94:
			steps.script_spawn_effect(record, pass_w16(h, 0x004C))
			carry = false
		0xC49D:
			steps.script_scroll_layer(record)
			carry = false
		0x9DFA:
			steps.script_wait_for_word(record)
		0x9C1A:
			steps.script_set_field(record)
		0x99EC:
			steps.script_sound_effect(record)
		0xAC38:
			steps.script_release_capture(record)
		0x9C3E:
			steps.script_relink_neighbours(record, pass_w16(h, 0x004C))
		0x9E48:
			steps.script_flag_neighbours(record)
		0x9B8B:
			steps.script_stop_and_restart(record)
		0xC4C5:
			steps.advance_effect_palette(record)
		0xAB20:
			carry = steps.record_projection(record)
		0xAAF1:
			carry = steps.script_start_projection(record)
		0x9B27:
			carry = steps.script_set_pair(record)
		0x9B42:
			steps.script_call_script(record)
			carry = false
		0x9B58:
			carry = steps.script_release_and_end(record)
		0x9B5C:
			carry = steps.script_end(record)
		0x9C86:
			carry = steps.script_hurt_list(record)
		0x9EA2:
			carry = steps.script_unflag_list(record)
		0x9F9B:
			carry = steps.script_seat_words(record)
		0xAC64:
			carry = steps.script_collect_masks(record)
		0xACBF:
			carry = steps.script_seat_id_on_list(record)
		0xC4DD:
			carry = steps.walk_palette_record(record)
		0xC539:
			carry = steps.script_clear_table_word(record)
		0xC54A:
			carry = steps.script_restore_list_palettes(record)
	h.adopt(steps)
	return carry

## 91:9750's routines that other chains hold: the routine (bank $91) and the chain that reads it.
const PASS_RECORD_STEP_CHAINS := {
	0x9BAA: "res://engine/record_step/record_step.gd", 0x9B62: "res://engine/record_step/record_step.gd",
	0x9F7D: "res://engine/record_step/record_step.gd", 0x99D8: "res://engine/record_step/record_step.gd",
	0x9A94: "res://engine/record_step/record_step.gd", 0x9DFA: "res://engine/record_step/record_step.gd",
	0x9C1A: "res://engine/record_step/record_step.gd", 0x99EC: "res://engine/record_step/record_step.gd",
	0xAC38: "res://engine/record_step/record_step.gd", 0x9C3E: "res://engine/record_step/record_step.gd",
	0x9E48: "res://engine/record_step/record_step.gd", 0x9B8B: "res://engine/record_step/record_step.gd",
	0xC4C5: "res://engine/tail_g/object_status.gd", 0xC49D: "res://engine/tail_d/layer_scroll.gd",
	0xAB20: "res://engine/record_step/record_step.gd", 0x9B27: "res://engine/record_step/record_step.gd",
	0x9B42: "res://engine/record_step/record_step.gd", 0x9B58: "res://engine/record_step/record_step.gd",
	0x9B5C: "res://engine/record_step/record_step.gd", 0x9C86: "res://engine/record_step/record_step.gd",
	0x9EA2: "res://engine/record_step/record_step.gd", 0x9F9B: "res://engine/record_step/record_step.gd",
	0xAC64: "res://engine/record_step/record_step.gd", 0xACBF: "res://engine/record_step/record_step.gd",
	0xC4DD: "res://engine/tail_m/object_script_ops.gd", 0xC539: "res://engine/record_step/record_step.gd",
	0xC54A: "res://engine/record_step/record_step.gd", 0xAAF1: "res://engine/record_step/record_step.gd",
}


## 90:DBC1 — the eight 44-byte records from $6387: a live record (+$10) with a sprite (+$07) queues its sprite request
## (90:DBD5, port-108).
static func pass_sprite_records(h) -> void:
	var record := 0x6387
	while record != 0x64E7:
		if pass_w16(h, record + 0x0010) != 0 and pass_w16(h, record + 0x0007) != 0:
			pass_record_sprite(h, record)
			if not h.errors.is_empty():
				return
		record += 0x002C


## 90:DBD5 (port-108): the record's sprite request in the free request record ($1278): the sprite (+$06..+$08 to
## +$0C..+$0E), its attributes (+$0C with $C030), the depth key (+$04: the ground point's screen row, plus $40 and
## twice the record's inverted layer bits, plus $80; a row off the 512-row band queues nothing), the screen x (+$06)
## and the screen row of the raised point (+$08, the ground less the height +$18); then the insert (80:9609).
static func pass_record_sprite(h, record: int) -> void:
	var request: int = pass_w16(h, 0x1278)
	pass_put16(h, request + 0x000D, pass_w16(h, record + 0x0007))
	pass_put16(h, request + 0x000C, pass_w16(h, record + 0x0006))
	pass_put16(h, request + 0x000A, pass_w16(h, record + 0x000C) | 0xC030)
	var ground: int = pass_w16(h, record + 0x0016) >> 4
	pass_put16(h, 0x0012, ground)
	var layer: int = ((pass_w16(h, record + 0x0012) & 0x0030) ^ 0x0030) << 1
	var key: int = (layer + 0x0040 + ground - pass_w16(h, 0x005B)) & 0xFFFF
	if key & 0xFE00:
		return
	pass_put16(h, request + 0x0004, key + 0x0080)
	pass_put16(h, request + 0x0006, (pass_w16(h, record + 0x0014) >> 4) - pass_w16(h, 0x0059))
	var raised: int = ((pass_w16(h, record + 0x0016) - pass_w16(h, record + 0x0018)) & 0xFFFF) >> 4
	pass_put16(h, request + 0x0008, raised - pass_w16(h, 0x005B))
	SpriteSys.run(h, 0x809609)


## The party member a blink runs for: its record, its colour list word (bank $90, + 2), its CGRAM line, the plain
## colours' source in $7E and the site of the effect sender.
const BLINK_BOY := {"record": 0x4E89, "colour_list": 0x0A2F, "cgram": 0x00E1, "plain": 0x6187 + 0x01C2, "sound_site": 0x8F9593}
const BLINK_DOG := {"record": 0x4F37, "colour_list": 0x0A79, "cgram": 0x00F1, "plain": 0x6187 + 0x01E2, "sound_site": 0x8F967E}


## 8F:950B — the leader's low-health blink. The leader ($0F44 = the record $4E89: the boy's blink, 8F:9520; any other
## leader: the dog's, 8F:960B, the same steps on its own record, colours and CGRAM line) with no blink hold ($0B4B)
## and no colour request of its own (+$9A): a running countdown $0B47 counts down (at zero the sound effect $18 and
## the plain colours queued back; at its 15th step the second blend step); otherwise the health word (+$2E) decides
## — 0 or $400 and more (healthy) queues the plain colours back if the blink phase $0B49 is set; below, every 16th
## pass ($0B19) queues the plain colours and every other 8th pass the first blend step.
## Returns how the blink ended (`end`: paused, held, counting, plain, blend, healthy, waiting) with the word it last
## decided on (`word`), the health word and the colour count of a blend.
static func pass_health_blink(h) -> Dictionary:
	var paused: int = pass_w16(h, 0x22EB)
	if (paused & 0x0001) != 0:
		return {"end": "paused", "word": paused}
	var member: Dictionary = BLINK_BOY if pass_w16(h, 0x0F44) == 0x4E89 else BLINK_DOG
	var record: int = member.record
	var hold: int = pass_w16(h, 0x0B4B)
	if hold != 0:
		return {"end": "held", "word": hold}
	var own_colours: int = pass_w16(h, 0x009A + record)
	if own_colours != 0:
		return {"end": "held", "word": own_colours}
	var countdown: int = pass_w16(h, 0x0B47)
	if countdown != 0:
		pass_put16(h, 0x0B47, countdown - 1)
		if countdown == 1:
			h.emit_sound(member.sound_site, PASS_SOUND_EFFECT, 0x0018, 0)    # (the effect sender takes no argument)
			pass_plain_colours(h, member)
			return {"end": "plain"}
		if countdown == 0x000F:
			return {"end": "blend", "colours": pass_blend_step(h, 0x8F96F6, 0x0030, member)}
		return {"end": "counting", "word": countdown}
	var health: int = pass_w16(h, record + 0x002E)
	if health == 0 or ((health - 0x0400) & 0x8000) == 0:
		if pass_w16(h, 0x0B49) != 0:
			pass_plain_colours(h, member)
			return {"end": "plain"}
		return {"end": "healthy", "health": health}
	var clock: int = pass_w16(h, 0x0B19)
	if (clock & 0x000F) == 0:
		pass_plain_colours(h, member)
		return {"end": "plain"}
	if (clock & 0x0007) != 0:
		return {"end": "waiting", "word": clock & 0x0007, "health": health}
	return {"end": "blend", "colours": pass_blend_step(h, 0x808000, 0x0040, member)}


## 8F:9597 / 8F:9682 — the member's plain colour set queued back: the phase $0B49 cleared, 15 colours from its plain
## source in $7E to its CGRAM line (80:85FA entered by a jump from the pass's data bank).
static func pass_plain_colours(h, member: Dictionary = BLINK_BOY) -> void:
	pass_put16(h, 0x0B49, 0)
	pass_put16(h, 0x0028, 0x007E)
	pass_put16(h, 0x0026, member.plain)
	pass_put16(h, 0x002E, member.cgram)
	h.upload_cgram(PASS_WRAM | int(member.plain), member.cgram, 0x001E, 0x8E)


## 8F:954C / 8F:95B4 (the dog's 8F:9637 / 8F:969F) — a blend step: the member's colour list (bank $90, from its list
## word + 2) blended toward the warning colours at `toward` by `weight`/256 into $7E:3274 (90:D36F), the phase $0B49
## advanced and the 15 blended colours queued for its CGRAM line (80:85FA from bank $7E). The blend's arguments are
## the original's direct-page block.
## Returns the colour count.
static func pass_blend_step(h, toward: int, weight: int, member: Dictionary = BLINK_BOY) -> int:
	var colours := 0x000F
	var list: int = (pass_w16(h, member.colour_list) + 2) & 0xFFFF
	pass_put16(h, 0x0026, list)
	pass_put16(h, 0x0028, 0x0090)
	pass_put16(h, 0x002A, toward & 0xFFFF)
	pass_put16(h, 0x002C, (toward >> 16) & 0xFF)
	pass_put16(h, 0x002E, 0x3274)
	pass_put16(h, 0x0030, 0x007E)
	pass_put16(h, 0x0012, weight)
	pass_put16(h, 0x0014, colours)
	pass_blend(h, colours, weight, 0x900000 | list, toward, PASS_WRAM | 0x3274)
	pass_put16(h, 0x0B49, pass_w16(h, 0x0B49) + 1)
	pass_put16(h, 0x0026, 0x3274)
	pass_put16(h, 0x0028, 0x007E)
	pass_put16(h, 0x002E, member.cgram)
	h.upload_cgram(PASS_WRAM | 0x3274, member.cgram, colours * 2, 0x7E)
	return colours


## 90:D36F — the colour blend: `count` BGR555 colours from `source` toward `toward` by `weight` (0: copy the source;
## $100 or more: copy the target) into `out`, from the last colour down. Each 5-bit channel is
## (source * (256 - weight) + target * weight) / 256 through the hardware multiplier (bank $80: $4202 holds both
## factors, $4216 the product).
static func pass_blend(h, count: int, weight: int, source: int, toward: int, out: int) -> void:
	if count == 0:
		return
	for i in range(count - 1, -1, -1):
		var at := i * 2
		if weight == 0:
			h.store(out + at, h.rd16(source + at), 2)
			continue
		if ((weight - 0x0100) & 0x8000) == 0:
			h.store(out + at, h.rd16(toward + at), 2)
			continue
		var colour := 0
		for shift in [0, 5, 10]:
			var from: int = (h.rd16(source + at) >> shift) & 0x1F
			var to: int = (h.rd16(toward + at) >> shift) & 0x1F
			var kept: int = pass_multiply(h, ((((from << 8) | weight) ^ 0x00FF) + 1) & 0xFFFF)
			var mixed: int = (kept + pass_multiply(h, ((to << 8) | weight) & 0xFFFF)) & 0xFFFF
			colour |= ((mixed >> 8) & 0x1F) << shift
			h.store(out + at, colour, 2)


## The hardware multiplier: the word's low and high bytes stored as the factors ($4202 / $4203), the product read.
static func pass_multiply(h, factors: int) -> int:
	h.store(0x804202, factors, 2)
	return h.rd16(0x804216)
