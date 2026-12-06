## hud_gauge_entry.gd — the status bar's gauge routine as an entry of its own (mission port-241, mixed set B).
##
## The status bar (pass/hud.gd, 8F:8979) draws each present character's charge gauge every frame through its gauge
## routine: the low-health warning for the first character, the gauge frame, then by charge the percent number, the
## full-charge countdown or a level picture. The bar's file holds that routine readable (hud_draw_gauge); the function
## below is the routine's own entry, the character's record in Y, and runs it.
##
## Nothing here is wired into the playthrough: the recorded-call check drives this entry.
extends "res://engine/vm_ops/pass_calls.gd"


## 8F:8A48 - draw the charge gauge of the character whose record is in Y: the low-health warning (first character),
## the gauge frame in its buffer, then the percent number, the full-charge countdown or the level picture, uploaded
## to the character's panel (pass/hud.gd hud_draw_gauge).
func draw_charge_gauge(record: int) -> void:
	hud_draw_gauge(record & 0xFFFF)
