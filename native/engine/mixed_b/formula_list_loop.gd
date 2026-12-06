## formula_list_loop.gd — the alchemy formula screen's frame loop as an entry of its own (mission port-241, mixed
## set B).
##
## The formula screen (chain/formula_screen.gd, VM opcode 63) runs its list in a loop of one pass per frame that the
## original enters at its top (8D:B820) on every frame: the cursor, icons and frame sprites drawn and the frame ended;
## the cursor row's description when the cursor moved; then the pad with its auto-repeat. The function below is the
## readable entry of that loop top; it runs the loop from there to its end with the screen file's own routines (the
## frame draw, the description, the formula choice, the name screen's auto-repeat), the way the screen's loop does.
## The list's scroll arms stay stops by name, as in the screen file.
##
## The entry is not registered with the recorded-call check (mission port-241): its sound sends wait on a sound port
## read whose value the recordings do not carry. Nothing here is wired into the playthrough.
extends "res://engine/chain/formula_screen.gd"


## The formula list's frame loop from its top (the head 8D:B820): per frame the frame draw (cursor and arrows, equipped
## and ingredient icons, frame sprites, the frame end); with no button held and the cursor moved, the cursor row's
## description; else the pad (auto-repeat): Up moves the cursor up a row, Down a row down (when a formula is there), B
## equips or unequips the formula under the cursor, Y or Start leaves the screen (the open flag cleared). False on a
## stop.
func list_loop_from_top() -> bool:
	name_routines()
	while true:
		if not frame_draw():
			return false
		if word(formula_PAD) == 0 and word(formula_CURSOR) != word(formula_SHOWN):
			describe(word(formula_CURSOR))
			if stopped():
				return false
			continue
		var pressed: int = ns.auto_repeat(word(formula_PAD) & formula_PAD_MASK)   # 80:8838
		if pressed & formula_BUTTONS_UP:
			if word(formula_CURSOR) == 0:
				continue
			put(formula_CURSOR, w16(word(formula_CURSOR) - 2))
			sound(formula_SOUND_MOVE)
			if negative(w16(word(formula_CURSOR) - word(formula_TOP))):
				formula_stop("8D:B894 (the list scrolled up) is not brought back")
				return false
			continue
		if pressed & formula_BUTTONS_DOWN:
			var next := w16(word(formula_CURSOR) + 2)
			if negative(word(formula_LIST + next)):
				continue
			sound(formula_SOUND_MOVE)
			put(formula_CURSOR, next)
			if not negative(w16(w16(next - formula_ROW_BYTES) - word(formula_TOP))):
				formula_stop("8D:B978 (the list scrolled down) is not brought back")
				return false
			put(formula_ROW_Y, w16(w16(next - formula_ROW_BYTES) + formula_ROW_STEP))
			continue
		if pressed & formula_BUTTON_B:
			sound(formula_SOUND_CHOOSE)
			choose(word(formula_LIST + word(formula_CURSOR)))
			if stopped():
				return false
			continue
		if pressed & formula_BUTTONS_LEAVE:
			sound(formula_SOUND_CHOOSE)
			put(formula_OPEN, 0)                # 8D:BA8B
			return not stopped()
	return false
