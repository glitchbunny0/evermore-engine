## rng_step.gd — the RNG step 80:859B run natively on its state cells (mission port-044; readable form port-077).
##
## 80:859B is four rounds over the state words $0133 / $0135 / $0137 / $0139 (engine/rng.gd's law): each round
## rotates a word left with a bit in (the first bit in is the caller's: `rotate_in`), bumps another word when a bit
## falls out, and adds a third word. The step hands back the new $0133 and the outcome of the last addition (whether
## it passed $FFFF: `add_one` for the callers that add it in; its signed overflow). The words are read from and stored
## to the host's WRAM (its own stores over its inputs) like any other system's cells: nothing is fed. Only the final
## value of each word is a WRAM effect, so the four words are stored once each after the rounds.
extends RefCounted

const Rng = preload("res://engine/rng.gd")
const CELLS := 0x7E0133

static var steps := 0              # steps run (all hosts), for the composed check's count against the recording


## One step on host h's state cells. Returns {value, add_one, overflow}.
static func step(h, rotate_in: bool) -> Dictionary:
	steps += 1
	var words := PackedInt32Array()
	for k in 4:
		words.append(h.rd8(CELLS + 2 * k) | (h.rd8(CELLS + 2 * k + 1) << 8))
	var bit_in := 1 if rotate_in else 0
	var next := words.duplicate()
	# rounds 1..3 (engine/rng.gd's rounds), then round 4 with the outcome it hands back
	bit_in = Rng._round(next, 3, 2, 1, 3, bit_in)
	bit_in = Rng._round(next, 2, 1, 0, 2, bit_in)
	bit_in = Rng._round(next, 1, 0, 2, 1, bit_in)
	var old := next[0]
	var out_bit := (old >> 15) & 1
	var rotated := ((old << 1) | bit_in) & 0xFFFF
	if out_bit == 1:
		next[3] = (next[3] + 1) & 0xFFFF
	var addend := next[3]
	var total := rotated + addend + out_bit
	var value := total & 0xFFFF
	next[0] = value
	if Rng.step_words(words, 1 if rotate_in else 0) != next:
		h.errors.append("RNG step: round form and engine/rng.gd step_words disagree")
	for k in 4:
		h.wr8(CELLS + 2 * k, next[k] & 0xFF)
		h.wr8(CELLS + 2 * k + 1, (next[k] >> 8) & 0xFF)
	return {"value": value, "add_one": total > 0xFFFF,
			"overflow": ((rotated ^ value) & (addend ^ value) & 0x8000) != 0}

