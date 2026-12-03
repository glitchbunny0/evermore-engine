extends RefCounted
## CHECK-SIDE second model only. The runner's camera and brightness come from engine/screen.
## The historical intro timeline law (port-006).
##
## A row-for-row GDScript port of the port-003 importer's law_values rule
## (native/importer/intro_timeline.py — used unmodified; the constants come
## from its intro_timeline.json through exactly that rule). Proved equal to
## the Python law on the real resource and on synthetic constants — see
## native/poweron/intro/test_intro.py and the port-006 receipts.
##
## Reads no files here: the caller hands in the parsed timeline resource.


## the per-frame law table: frame -> {x, y, bright, blank}
##
##   camera x: x_start until LEG1_START, then x_start + min((f-LEG1)*speed,
##             x_end - x_start)  (the leg-1 seek, exact landing)
##   camera y: 0 until SET_FRAME, y_start until LEG2_START, then
##             max(y_start - (f-LEG2)*speed, y_end)
##   brightness: force blank before COUNTER_START+FADE_LAG presents, then
##             min(fade_step * (f - first + 1), BRIGHT_CLAMP); blank = the
##             INIDISP force-blank bit, bright = its low nibble
static func law_rows(constants: Dictionary, lo: int, hi: int) -> Dictionary:
	var x0 := int(constants["x_start"])
	var y0 := int(constants["y_start"])
	var xe := int(constants["x_end"])
	var ye := int(constants["y_end"])
	var s := int(constants["speed"])
	var f_set := int(constants["set_frame"])
	var f1 := int(constants["leg1_start"])
	var f2 := int(constants["leg2_start"])
	var step := int(constants["fade_step"])
	var fstart := int(constants["counter_start"]) + int(constants["fade_lag"])
	var clamp := int(constants["bright_clamp"])
	var blank := int(constants["blank_value"])
	var rows := {}
	for f in range(lo, hi + 1):
		var x := x0
		if f > f1:
			x = x0 + mini((f - f1) * s, maxi(xe - x0, 0))
		var y := 0
		if f > f_set:
			if f <= f2:
				y = y0
			else:
				y = maxi(y0 - (f - f2) * s, ye)
		var ini := blank
		if f >= fstart:
			ini = mini(step * (f - fstart + 1), clamp)
		rows[f] = {"x": x, "y": y, "bright": ini & 0x0F,
			"blank": (ini >> 7) != 0}
	return rows


## the constants of a parsed timeline resource through its own value rule
static func timeline(tl: Dictionary, lo: int, hi: int) -> Dictionary:
	var c: Dictionary = tl["constants"]
	var g := {}
	for k in c.keys():
		g[k] = c[k]["value"]
	return law_rows(g, lo, hi)
