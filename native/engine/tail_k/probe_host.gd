## probe_host.gd — the pass host for the tail-K object-push entry (mission port-234).
##
## 8C:E441's collision probe (8F:AEF9 on the pass host's entity chain, engine/entity/movement.gd) ends in the
## chain's `touch_between` hook when the probe point touches another entity whose touch flags demand an effect.
## The pass host leaves that hook as the chain's named stop ("8F:B4E5 (touch effect) not transcribed"); the touch
## effect itself is readable (tail_c/touch_effect.gd, 8F:B4DD, mission port-224). This host is the pass host with
## that one hook handed to the readable effect, as tail_c/step_arms.gd does it on its walk-probe chain: only
## this folder's rows seat calls on this host, so the engine's own paths keep the stop.
extends "res://engine/vm_ops/pass_calls.gd"

const TouchEffect = preload("res://engine/tail_c/touch_effect.gd")


## The contact where entity `moving` meets slot `other` is a touch effect: that readable effect routine
## (8F:B4DD, touch_effect.gd) runs on this memory.
func touch_between(moving: int, other: int) -> void:
	var effect = TouchEffect.new()
	effect.adopt(self)
	effect.touch_effect(moving, other)
	adopt(effect)
