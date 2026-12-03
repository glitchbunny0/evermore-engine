## entity.gd — the entity host routines as one engine object (mission port-033): 8F:AD02 movement (movement.gd,
## the path follower path.gd),
## 8F:B597 (b597.gd), 8F:B885 (b885.gd), 90:CD7F the palette request (palette_request.gd), over entity_host.gd.
## `entity_routine(addr, record)` runs one of them by its address for the entity replays and the object runner's host
## calls: named inputs, named outputs.
extends "res://engine/entity/path.gd"


## One entity routine by its address: the entity is the one in dp $4C; `record` is 90:CD7F's request word. Returns
## the routine's named outputs: 8F:AD02 the entity it restores (`slot`), 8F:B885 whether the footprint is blocked
## (`blocked`); the others hand nothing back.
func entity_routine(addr: int, record: int = 0) -> Dictionary:
	var slot := rd16(DP_CURRENT_SLOT)
	match addr:
		0x8FAD02:
			move_entity(slot)
			return {"slot": slot}
		0x8FB597:
			run_attack(slot)
		0x8FB885:
			return {"blocked": footprint_is_blocked(slot)}
		0x90CD7F:
			request_palette(record, slot)
		_:
			errors.append("no entity routine %06X" % addr)
	return {}
