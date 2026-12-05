## object_scripts.gd — the object pass and its script-driven routines under the scene hubs (mission port-211).
##
## The object pass 8F:AF5F runs once per frame: the party records, the spawn points, the ambient sweep, the tile watch,
## then every active object's walk and timers, hooks, animation step and script tick (90:80D2), and after the objects
## the effect records (90:DE81, whose arms include the timed effect 90:DEA3). Two bank-$91 routines of the object
## scripts sit on the same pieces: the hold-or-follow step 91:9B62 (the overlap test 91:97E5, the countdown, the
## script tick) and the list draw 91:9BAA (the script tick, then the record's frame pair drawn at every object of
## its list).
##
## The bodies are the engine's object-pass transcription (objpass.gd: object_pass, spawn_tick, run_scripts,
## effect_scan, timed_effect), entered here by head; the list draw and the hold step call the sprite request writers
## of this folder (sprite_requests.gd: overlaps_target, object_screen_position(_offset), write_frame_pair) over this
## host's memory.
##
## Nothing here is wired into the engine's dispatch: the playthrough never reaches these entries. They run over the
## object-pass host on their own.
extends "res://engine/objpass/objpass.gd"

const SpriteRequests = preload("res://engine/hub_screens/sprite_requests.gd")

const OS_WRAM := 0x7E0000
const OS_LIST_TABLE := 0x910000             # per list entry offset (+$14): +$02 the script flag, +$04 the plain flag
const OS_LIST_PLAIN := 0x0A                 # direct page: nonzero draws at the plain position
const OS_LIST_ATTRIBUTE := 0xC030
const OS_ATTRIBUTE := 0x06                  # direct page
const OS_DEPTH := 0x08
const OS_SCENE_STAGE := 0x0106
const OS_LAST_EARLY_STAGE := 5


func _os(addr: int) -> int:
	return rd16(OS_WRAM | (addr & 0xFFFF))


func _os_put(addr: int, v: int) -> void:
	store(OS_WRAM | (addr & 0xFFFF), v & 0xFFFF, 2)


func _requests():
	var writer = SpriteRequests.new()
	writer.adopt(self)
	return writer


## 8F:AF5F - the object pass (objpass.gd object_pass): the party records, the spawn points, the ambient sweep and the
## tile watch, every active object's walk, timers, hooks, animation step and script tick, then the effect records and
## the leader's step triggers.
func run_object_pass() -> void:
	object_pass()


## 8F:DD65 - the spawn points' pass (objpass.gd spawn_tick): ten points per pass round the table, the first point
## due and just outside the view makes its object. Returns the carry the original leaves.
func run_spawn_points() -> bool:
	return spawn_tick()


## 90:80D2 - one tick of an object's script (objpass.gd run_scripts): the record (in Y) counts the tick, its script
## runs opcode by opcode up to the first ending one, and the cursor is saved when the step's duration runs out.
func run_object_script(object: int) -> void:
	run_scripts(object)


## 90:DE81 - the effect records' pass (objpass.gd effect_scan): every live record of the eight runs its arm.
func run_effect_records() -> void:
	effect_scan()


## 90:DEA3 - the timed effect arm (objpass.gd timed_effect) for the record in Y, moving with the attack class of
## the current object (direct-page $4C, its +$18).
func run_timed_effect(entry: int) -> void:
	timed_effect(entry, slot16(get16(SLOT), 0x0018))


## 91:9B62 - the hold-or-follow step of an object (record in Y): while it overlaps its target (91:97E5) its script
## entry moves two bytes on; otherwise its countdown (+$54, none when negative) runs, and at zero the entry becomes
## the record's +$56 instead of a script tick (90:80D2). Leaves the carry clear (returns false).
func hold_or_follow(object: int) -> bool:
	if _requests().overlaps_target(object):
		_os_put(object + 0x14, _os(object + 0x14) + 2)
		return false
	var countdown := _os(object + 0x54)
	if (countdown & 0x8000) == 0:
		countdown = (countdown - 1) & 0xFFFF
		_os_put(object + 0x54, countdown)
		if countdown == 0:
			_os_put(object + 0x14, _os(object + 0x56))
			return false
	run_object_script(object)
	return false


## 91:9BAA - the list draw of a record (in Y): the list entry (+$14) names a script flag and a plain-position flag
## (bank $91); a script tick (90:80D2) runs, then (with a script flag) the record's wait (+$24) counts down, or
## (without) a record whose flag 2 of +$26 is set ends; otherwise the record's frame pair (90:81F0) is drawn at every
## object of its list (+$2E on, up to a zero word) at that object's screen position (8F:C7E1 plain, 8F:C7B9 with its
## offset) when the object has a depth (+$84). The entry moves six bytes on (carry set) when the wait ran out, the
## record ended or the scene stage is five or below; otherwise the carry is clear.
func draw_list(record: int) -> bool:
	var entry := _os(record + 0x14)
	store(OS_LIST_PLAIN, rd16(OS_LIST_TABLE + ((entry + 4) & 0xFFFF)), 2)
	var scripted := rd16(OS_LIST_TABLE + ((entry + 2) & 0xFFFF)) != 0
	run_object_script(record)
	var done := false
	if scripted:
		var wait := _os(record + 0x24)
		if wait == 0:
			done = true
		else:
			_os_put(record + 0x24, wait - 1)
	elif (_os(record + 0x26) & 0x0002) != 0:
		done = true
	if not done:
		var writer = _requests()
		var at := record
		while _os(at + 0x2E) != 0:
			var object := _os(at + 0x2E)
			if rd16(OS_LIST_PLAIN) != 0:
				writer.object_screen_position(object)
			else:
				writer.object_screen_position_offset(object)
			store(OS_ATTRIBUTE, OS_LIST_ATTRIBUTE, 2)
			var depth := _os(object + 0x84)
			if depth != 0:
				store(OS_DEPTH, depth, 2)
				writer.write_frame_pair(record)
			at = (at + 2) & 0xFFFF
		var stage := _os(OS_SCENE_STAGE)
		if stage > OS_LAST_EARLY_STAGE:
			return false
	_os_put(record + 0x14, _os(record + 0x14) + 6)
	return true
