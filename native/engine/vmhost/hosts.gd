## hosts.gd — the memory and call surface of the VM's engine hosts (mission port-060).
##
## The hosts themselves are readable logic in routines.gd (one function per engine routine). This file is their
## host object: it extends the objpass.gd chain of entity_host.gd for memory by original address (rd8 / wr8 /
## store) and for the landed engine routines outside this directory, and it holds the outbound calls: each calls
## the landed routine with its arguments and hands back what that routine returns.
extends "res://engine/objpass/objpass.gd"

const Routines = preload("res://engine/vmhost/routines.gd")

var _vmh_routines = null


## The readable hosts, bound to this host's memory.
func vmh() -> RefCounted:
	if _vmh_routines == null:
		_vmh_routines = Routines.new(self)
	return _vmh_routines


## A store to a hardware port: the value and width as stored, into the io list and the provider rows.
func host_port_store(bus: int, value: int, width: int) -> void:
	value &= 0xFF if width == 1 else 0xFFFF
	if Rows.on:
		Rows.io(self, bus, "sta", value, width)
	store(bus, value, width)


## The frame interrupt of a frame wait (80:858C). Unit replays have no interrupt to run: the wait stops by name;
## the pass host (pass/vm_hosts.gd) hands the point to its provider.
func vmh_frame_interrupt() -> void:
	stop("80:858C frame wait inside a VM host: no interrupt provider (unit replay)")


## 90:981A (called at 8F:A8E8): the map tile word under pixel position (x, y).
func vmh_tile_at(x: int, y: int) -> int:
	return map_tile_at(x & 0xFFFF, y & 0xFFFF, 0)


## 8F:A8C5 (called at 8F:C275): the walk class of a tile word into dp $44.
func vmh_tile_class(tile: int) -> void:
	set_walk_class(tile & 0xFFFF)


## 8F:A784 (called at 8F:C305): move the track in dp $4E along for the object in dp $4C.
func vmh_follow_track() -> void:
	follow_path()


## 8F:98E8 (called at 8F:9889): restart the track in dp $4E at the cell of the object in dp $4C.
func vmh_restart_track() -> void:
	restart_track(rd16(DP_TRACK))


## 8F:A75B (called at 8F:AA55): start the path of a scripted move. The routine aims the track at the probe point
## from memory (dp $4C, $4E and the probe cells); the script, track and object the caller names are the same cells.
func vmh_start_path(_script: int, _track: int, _slot: int) -> void:
	anim_aim_track_at_probe()


## 8C:D3D9 (called at 8F:A8A3): wake a script: the wake flags ORed into the script slot's +9 word.
func vmh_wake_script(script: int, wake: int) -> void:
	set_link_bits(script & 0xFFFF, wake & 0xFFFF)


## 8F:98C7 (called at 8F:A8AC): put a track back on the free list; the caller stores the "no track" handle back.
func vmh_free_track(track: int) -> int:
	release_track(track & 0xFFFF)
	return NO_VALUE


## 8F:911A (called at 8F:C055): a party member's counter changed: redraw the member's counter.
func vmh_counter_changed(slot: int, _value: int) -> void:
	anim_draw_counter(slot & 0xFFFF)


## 8F:9BC6: one step of the object in dp $4C along its track (dp $4E), the object first marked walking. The entry
## into the shared body (objpass/anim.gd anim_follow_track) that sets the walking bit.
func vmh_follow_track_walking() -> void:
	_track_entry = true
	anim_follow_track(true)
	_track_entry = false


## 8F:9BD5: one step of the object in dp $4C along its track (dp $4E). The entry into the shared body (objpass/anim.gd
## anim_follow_track) that leaves the walking bit as it is.
func vmh_follow_track_step() -> void:
	_track_entry = true
	anim_follow_track(false)
	_track_entry = false


## The routines objpass/anim.gd sets aside that the track entries above run readable: 8F:A893, the object letting go
## of its move track (routines.gd release_move_track; the track step's inactive-track arm enters it). Elsewhere, and
## for every other routine, the set-aside stop by name stays as it was.
var _track_entry := false
func anim_enter_set_aside(entry: int) -> void:
	if entry == 0x8FA893 and _track_entry:
		vmh().release_move_track()
		return
	super.anim_enter_set_aside(entry)


## 90:CD7F: the palette request of a new object (the definition's request word) for the object in dp $4C.
func vmh_palette_request(request: int) -> void:
	request_palette(request & 0xFFFF, rd16(DP_CURRENT_SLOT))
