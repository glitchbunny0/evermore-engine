## fade.gd — the screen fade's stepper (mission port-223).
##
## 8E:E5BD is the fade the mode's screen loads run once per frame: the brightness counter
## $0106 stepped toward the target armed at $0B83 (its high bit the armed flag, its low byte the
## target brightness), the target cleared when reached. The screen loads arm the target
## (0x800F for full brightness) and blank the counter first; a counter with bit 7 set (the
## blanked screen) is left alone. Nothing here is wired into the engine's dispatch: the
## recorded-call check drives this entry on the mode host.
extends "res://engine/menus_b/windows.gd"

const tailb_FADE_COUNTER := 0x0106         # the brightness counter, its low byte the brightness
const tailb_FADE_TARGET := 0x0B83          # the target: the low byte, bit 15 the armed flag


## 8E:E5BD - the fade stepper: the brightness counter's low byte stepped one toward the armed
## target's low byte, the target word cleared once the two are equal; nothing while the counter
## has bit 7 set (the screen blanked) or the target is not armed.
func fade_step() -> void:
	if word(tailb_FADE_COUNTER) & 0x0080 != 0:
		return
	var target := word(tailb_FADE_TARGET)
	if not negative(target):
		return
	var want := target & 0x00FF
	var have := word(tailb_FADE_COUNTER) & 0x00FF
	if want != have:
		have = (have + 1) & 0x00FF if want > have else (have - 1) & 0x00FF
		put8(tailb_FADE_COUNTER, have)
	if want == have:
		put(tailb_FADE_TARGET, 0)
