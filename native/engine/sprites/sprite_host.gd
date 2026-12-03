## Shared memory helpers for the native sprite pipeline. Game state keeps its original WRAM layout; the
## routines below name that layout and operate on values rather than processor state.
extends "res://engine/entity/palette_request.gd"

var untranscribed: Dictionary = {}


func stop_arm(site: int, target: int) -> void:
	var key := "%06X->%06X" % [site, target]
	untranscribed[key] = int(untranscribed.get(key, 0)) + 1
	errors.append("untranscribed arm %s" % key)


func put16(address: int, value: int) -> void:
	wr8(address, value & 0xFF)
	wr8(address + 1, (value >> 8) & 0xFF)


func io8(address: int, value: int) -> void:
	Rows.io(self, address, "sta", value & 0xFF, 1)
	store(address, value & 0xFF, 1)


func io16(address: int, value: int) -> void:
	Rows.io(self, address, "sta", value & 0xFFFF, 2)
	store(address, value & 0xFFFF, 2)


static func below(left: int, right: int) -> bool:
	# Original comparison rule: the top bit of the wrapped 16-bit difference; overflow is ignored.
	return ((left - right) & 0x8000) != 0


static func signed_byte(value: int) -> int:
	return (value | 0xFF00) if value & 0x80 else (value & 0xFF)


func peek8(bus: int) -> int:
	var offset := wram_off(bus & 0xFFFFFF)
	if own.has(offset):
		return own[offset]
	return mem.get(offset, 0)
