## formula_load.gd — the alchemy formula screen's load entered on its own (mission port-213).
##
## chain/formula_screen.gd runs the whole screen for VM opcode 63 (8C:E376) inside a VM call; this file extends it to
## enter its load step by itself, over the same mode host. Not wired into the playthrough.
extends "res://engine/chain/formula_screen.gd"


## 8D:B58D - load the formula screen: its colours, the three text records' layouts, the three panels in the map
## buffer (uploaded), the records' boxes opened and the title drawn (formula_screen.gd load_screen, with the name
## screen's panel routines it draws through).
func load_formula_screen() -> void:
	ns = NameScreen.new(h)
	ns.modal_wait = Callable(self, "wait_frame")
	load_screen()
