## ring_entries.gd - thin entries of the bind_none cards over the ring's helper (mission port-221).
##
## ring/ring.gd is a helper over the mode host. Its target-choice routines hand back a value where the original
## hands back the carry; the entry below turns the value into the original's carry and nothing else.
extends "res://engine/ring/ring.gd"


## 8C:8B39 - every target in view into the list. The original leaves the carry SET when no target can be chosen
## and CLEAR otherwise (one target, or several with the group choice not needed): the ring's answer is the
## opposite way round, so the carry is its negation.
func all_targets_carry() -> bool:
	return not bool(all_targets()[0])
