## map_host.gd — memory and named-event surface for the readable map pass.
## Game state keeps its WRAM layout; this adapter owns unsupported-arm stops, the recorded random draw, and peeking at
## freshly queued values without turning those peeks into game-logic reads.
extends "res://engine/entity/memory_host.gd"

var untranscribed: Dictionary = {}


func stop_arm(site: int, target: int) -> void:
	var key := "%06X->%06X" % [site, target]
	untranscribed[key] = int(untranscribed.get(key, 0)) + 1
	errors.append("untranscribed arm %s" % key)



func draw_value(site: int) -> int:
	var value: int = draw.call(site) if draw.is_valid() else -1
	if value < 0:
		errors.append("RNG step at %06X without a draw" % site)
		value = 0
	events.append(["rng_step", "%06X" % site])
	return value & 0xFFFF


## One I/O store with the width the original bus write used. The provider sees the same operation name and payload.
func write_port(bus: int, value: int, width: int, operation: String = "sta") -> void:
	if Rows.on:
		Rows.io(self, bus & 0xFFFFFF, operation, value, width)
	store(bus, value, width)


func put8(bus: int, value: int) -> void:
	wr8(bus, value & 0xFF)


func put16(bus: int, value: int) -> void:
	wr8(bus, value & 0xFF)
	wr8(bus + 1, (value >> 8) & 0xFF)


func pointer24(cell: int) -> int:
	return rd8(cell) | (rd8(cell + 1) << 8) | (rd8(cell + 2) << 16)


## Event payloads inspect values just stored by this call; these are not additional recorded game reads.
func peek16(bus: int) -> int:
	return peek8(bus) | (peek8(bus + 1) << 8)


func peek8(bus: int) -> int:
	var offset := wram_off(bus & 0xFFFFFF)
	if own.has(offset):
		return own[offset]
	return mem.get(offset, 0)
