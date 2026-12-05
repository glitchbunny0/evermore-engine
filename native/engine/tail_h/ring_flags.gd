## ring_flags.gd - the target-mode flag step of the ring menu (mission port-230, tail H).
##
## 8C:8CB3 walks the ring's target-mode word $05AD and the pressed word $0104: the banner arm (bit 8) draws the
## banner (8C:8D7D), every pass draws the cursors (8C:8C2D) and runs a pass of play under the banner
## (8E:E48C); a pressed button of the high bits is acknowledged (80:8597's test-and-reset) and then chooses an
## arm: the target scan bits (pressed bits 9 and 11) move the chosen target (8C:8B00 the previous,
## 8C:8AD3 the next, both wrapping to a scan from the list's end at 8C:8CB3's bit-0 arm, 8C:8B39 the
## all-targets gather), the mode ends on the leave bits (pressed bit 14 with the carry set; bit 15 with the
## first target in $05AF and the carry clear), and the word otherwise loops. The readable models of the callees
## are the ring's own (ring.gd, ring_entries.gd) and the boot chain's acknowledge. Nothing here is wired into
## the engine's dispatch: the recorded-call check drives this entry.
extends "res://engine/bind_none/ring_entries.gd"


## 8C:8CB3 - one step of the ring's target mode: the banner and cursor arms, a pass of play, the acknowledged
## button's target arm; the answer is the leave carry (set when the mode ends without a target, clear with the
## first target in $05AF).
func target_mode_step() -> Dictionary:
	while h.errors.is_empty():
		var mode := word(0x05AD)
		if mode & 0x0100 != 0:
			put(0x05AD, mode & 0xFEFF)
			target_banner()                    # 8C:8D7D
		target_cursors()                       # 8C:8C2D
		play_under_banner()                    # 8E:E48C
		var pressed := word(0x0104)
		if pressed & 0xCF00 == 0:
			continue                           # 8C:8CCF: no button of the mode's bits
		h.boot_acknowledge(pressed & 0xCF00)   # 80:8597: the acknowledge leaves the old word in A
		var list := word(0x0B71)
		if pressed & 0x0A00 != 0:              # 8C:8CDB: the target-scan bits of the old pressed word
			if word(0x05AD) & 0x0200 != 0:
				continue                       # 8C:8CE6: the mode's bit 9 holds the scan
			if word(0x05AD) & 0x0001 != 0:
				_scan_wrap_previous()          # 8C:8D05
				continue
			if previous_target(word(list)):    # 8C:8CED: found keeps the mode stepping
				continue
			if word(0x05AD) & 0x0002 != 0:
				_scan_wrap_previous()          # 8C:8D05
				continue
			all_targets_carry()                # 8C:8B39
			continue
		if pressed & 0x0500 != 0:              # 8C:8D14: the wrap-scan bits
			if word(0x05AD) & 0x0200 == 0:
				if word(0x05AD) & 0x0001 != 0:
					_scan_wrap_next()          # 8C:8D44
					continue
				if next_target(word(list)):    # 8C:8D29: not found falls to the wrap arm
					continue
				if word(0x05AD) & 0x0002 != 0:
					_scan_wrap_next()          # 8C:8D44
					continue
				all_targets_carry()            # 8C:8D3D
				continue
			continue                           # 8C:8D21: the mode's bit 9 holds the scan
		if pressed & 0x4000 != 0:              # 8C:8D54: the leave bit
			return {"carry": true}
		if pressed & 0x8000 == 0:              # 8C:8D5F
			continue
		var first := word(list)                # 8C:8D64: the list's first target
		if first == 0:
			return {"carry": true}
		if word(list + 2) != 0:
			first = 0
		put(0x05AF, first)
		return {"carry": false}
	return {"carry": true}


## The bit-0 arm (8C:8D05 / 8C:8D44): the scan from the list's end, then the mode word's bit 0 cleared.
func _scan_wrap_previous() -> void:
	previous_target(0)
	put(0x05AD, word(0x05AD) & ~1)


## The next-target twin of the bit-0 arm.
func _scan_wrap_next() -> void:
	next_target(0)
	put(0x05AD, word(0x05AD) & ~1)
