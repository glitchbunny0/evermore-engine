## Party defeat, 8E:E124: dim the field, park actors, show the fall and its text, then restart.
## Text, names and animation data stay in the gated cartridge image.
extends RefCounted

const Small = preload("res://engine/pass/small.gd")
const Sound = preload("res://engine/objpass/sound.gd")
var h

func _init(host) -> void:
	h = host
func word(cell: int) -> int:
	return h.rd16(0x7E0000 + cell)
func put(cell: int, value: int) -> void:
	h.store(0x7E0000 + cell, value & 0xFFFF, 2)
func byte(cell: int, value: int) -> void:
	h.store(0x7E0000 + cell, value & 0xFF, 1)
func stopped() -> bool:
	return not h.errors.is_empty()
func pointer(cell: int) -> int:
	return word(cell) | (h.rd8(cell + 2) << 16)
func port(address: int, value: int, site: int) -> void:
	h.Rows.pc = site
	h.Rows.io(h, address, "sta", value, 1)
	h.store(address, value, 1)
func set_pointer(cell: int, address: int) -> void:
	put(cell, address & 0xFFFF)
	put(cell + 2, address >> 16)

## Shared scene logic on this host; sleep also releases part-list records.
class ParkSurface extends "res://engine/scene/scene_change.gd":
	var host
	func r8(cell: int) -> int:
		return host.rd8(0x7E0000 + (cell & 0x1FFFF))
	func w8(cell: int, value: int) -> void:
		host.store(0x7E0000 + (cell & 0x1FFFF), value, 1)
	func r16(cell: int) -> int:
		return r8(cell) | (r8(cell + 1) << 8)
	func w16(cell: int, value: int) -> void:
		w8(cell, value & 0xFF)
		w8(cell + 1, (value >> 8) & 0xFF)
	func entity_deactivate() -> void:
		host.sleep_object(r16(0x4C))
	func _stop(why: String) -> void:
		host.stop(why)

## Callee boundaries are named for recorded-call tests, never matched to a recording in play.
func service(site: int, kind: String, args: Array = []) -> void:
	h.Rows.pc = site
	if h.hooks != null and h.hooks.has_method("death_scene_point"):
		h.hooks.death_scene_point(h, "before_" + kind)
	match kind:
		"hud": h.hud_status_bar()
		"finish_text":
			if word(0x0B2B) & 0x7FFF:
				h.text_box_close(0x034D, true)
			put(0x0B2F, 0)
			put(0x0B31, 0)
			put(0x0B2B, word(0x0B2B) & 0x8000)
		"open_record": put(0x0B2B, word(0x0B2B) | 0x8000)
		"stop_shake":
			for cell in [0xC3, 0xC5, 0xC7, 0xC9]: put(cell, 0)
		"copy_name":
			var src := pointer(0x26)
			var dest := pointer(0x22)
			var offset := 0
			while true:
				var letter: int = h.rd8(src + offset)
				h.store(dest + offset, letter, 1)
				if letter == 0: break
				offset = (offset + 1) & 0xFFFF
		"blend": Small.pass_blend(h, word(0x14), word(0x12), pointer(0x26), pointer(0x2A), pointer(0x2E))
		"colours": h.upload_cgram(pointer(0x26), word(0x2E), int(args[0]), 0x8E)
		"pass":
			if h.has_meta("nested_pass"):
				h.get_meta("nested_pass").call(h, "%06X" % site)
			else: h.stop("party defeat needs a nested frame pass")
		"park":
			var sc = ParkSurface.new()
			sc.host = h
			sc.rom = h.rom
			for bank in range(h.rom.size() >> 16): sc.rom_banks[bank] = bank
			sc.entities_park()
		"box": h.text_box_open(0x034D)
		"song": Sound.sender(h, 0x8C85E7, 0x17, 0, false)
		"animation": h.anim_set_animation(int(args[0]), int(args[1]))
		"script": h.run_scripts(int(args[0]))
		"text": h.text_run(0x034D)
		"fade": fade_out()
		_: h.stop("party defeat: absent service " + kind)
	if h.hooks != null and h.hooks.has_method("death_scene_point"):
		h.hooks.death_scene_point(h, "after_" + kind)

## 8E:E53B differs from the sound-fading title exit: only the display level falls.
func fade_out() -> void:
	put(0x0B7F, word(0x0106) & 0xF)
	while not stopped():
		h.frame_wait(0x8EE544)
		var screen := (word(0x0106) & 0x80) | word(0x0B7F)
		put(0x0106, screen)
		if screen & 0x8000: break
		put(0x0B7F, word(0x0B7F) - 1)
		if word(0x0B7F) == 0: break
	put(0x0B7F, 0)
	h.frame_wait(0x8085D8)
	put(0x0129, 0x8085)
	put(0x0128, 0x858B)
	put(0x0106, 0x8F)
	h.frame_wait(0x8085E4)
	put(0x72, 0)

## The far exit runs on the pass's data bank, not the VM dispatcher's bank.
## Hardware display and NMI-disable stores do not alter WRAM.
func restart() -> void:
	put(0x0E67, 0)
	h.store(0x8E2100, 0x50, 1)
	h.store(0x8E4200, 0, 1)
	byte(0x0E6D, 0)
	h.store(0x8E420C, 0, 1)
	put(0x1FFE, 1)
	h.set_meta("far_pc", 0x808034)
	h.set_meta("defeat_restart", true)       # the boot re-entry after a party defeat, not the attract reset

func run() -> void:
	put(0x143E, 0xFFFF)
	var display := word(0x0106)
	if display == 0 or display & 0x80:
		put(0x143E, 0)
		return
	for cell in [0x3378, 0x33B8, 0x33F8, 0x3438, 0x3478, 0x34B8, 0x34F8, 0x3538,
			0x3578, 0x35EE, 0x3664, 0x36DA, 0x3750, 0x37C6, 0x383C, 0x38B2]: put(cell, 0)
	put(0x0B29, word(0x0B29) & 0xFFFE)
	service(0x8EE174, "hud")
	service(0x8EE178, "finish_text")
	service(0x8EE17C, "open_record")
	service(0x8EE180, "stop_shake")
	if (h.rd8(0x7E228B) & 1) == 0:
		set_pointer(0x22, 0x7E2234)
		set_pointer(0x26, 0xC50719)
		service(0x8EE1A4, "copy_name")
	for offset in range(0x1FE, -1, -2):
		h.store(0x7FB400 + offset, word(0x6187 + offset), 2)
	byte(0x9B, 0xF8)
	for weight in range(0xF8, -1, -8):
		put(0x12, weight)
		put(0x14, 0x10)
		set_pointer(0x26, 0x808000)
		set_pointer(0x2A, 0x7FB420)
		set_pointer(0x2E, 0x7E61A7)
		while true:
			service(0x8EE1EF, "blend")
			put(0x2E, word(0x2E) + 0x20)
			put(0x2A, word(0x2A) + 0x20)
			if word(0x2A) >= 0xB5C0: break
		set_pointer(0x26, 0x7E61A7)
		set_pointer(0x2E, 0x000010)
		service(0x8EE222, "colours", [0x1A0])
		service(0x8EE226, "pass")
		if stopped(): return
	for screen_port in [0x212C,0x212D,0x212E,0x212F,0x2131,0x2130]:
		port(0x8E0000 | screen_port, 0x14 if screen_port == 0x212C else 0, 0x8EE230)
	for cell in [0x0F82,0x0F83,0x0F84,0x0F85]: byte(cell, 0x14)
	service(0x8EE250, "park")
	for field in [[0x0363,3],[0x0361,4],[0x0369,0x1A],[0x036B,0xA],[0x036D,0x50],
			[0x0371,0],[0x0375,0],[0x0373,0x1F64],[0x0377,1],
			[0x0353,1],[0x0355,0],[0x0351,4],[0x0359,4],[0x0357,4]]: put(field[0],field[1])
	service(0x8EE2A5, "box")
	service(0x8EE2AC, "song")
	for cell in [0x4E99,0x4F47]: put(cell, word(cell) | 0x40)
	for cell in [0x4E9B,0x4F49]: put(cell, word(cell) | 0x100)
	put(0x4C,0x4E89)
	service(0x8EE2D0, "animation", [0x4E89,0x47FA])
	service(0x8EE2D7, "script", [0x4E89])
	put(0x4C,0x4F37)
	service(0x8EE2E3, "animation", [0x4F37,word(0x1449)])
	service(0x8EE2EA, "script", [0x4F37])
	set_pointer(0x22,0xC50723)
	service(0x8EE2FC, "text")
	for weight in range(0xF8,-1,-8):
		put(0x12,weight)
		put(0x14,0x10)
		set_pointer(0x26,0x808000)
		set_pointer(0x2A,0x7FB5C0)
		set_pointer(0x2E,0x7E6347)
		service(0x8EE333,"blend")
		set_pointer(0x2A,0x7FB5E0)
		set_pointer(0x2E,0x7E6367)
		service(0x8EE34B,"blend")
		put(0x14,4)
		set_pointer(0x2A,0xC43EA4)
		set_pointer(0x2E,0x7E6197)
		service(0x8EE368,"blend")
		set_pointer(0x2A,0xC43EAC)
		set_pointer(0x2E,0x7E619F)
		service(0x8EE380,"blend")
		set_pointer(0x26,0x7E6197)
		set_pointer(0x2E,8)
		service(0x8EE39E,"colours",[0x1F0])
		service(0x8EE3A2,"pass")
		if stopped(): return
	set_pointer(0x22,0x8EE3ED)
	service(0x8EE3B6,"text")
	service(0x8EE3BA,"fade")
	if stopped(): return
	if (word(0x22EA) & 0x40) == 0:
		restart()
	else:
		put(0x22EA,word(0x22EA) | 0x38)
