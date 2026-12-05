## formula_heads.gd - three routines of the alchemy formula screen's list and slots (mission port-228, tail G).
##
## The formula screen (chain/formula_screen.gd) holds the readable logic of its routines; this file gives three of
## them an entry the way the original is entered, over the mode host: the formula in X for the slot search, the
## screen's state cells for the others. Each entry runs the screen's own model (nothing is copied here). Nothing is
## wired into the engine's dispatch: the recorded-call check drives these entries.
extends "res://engine/chain/formula_screen.gd"


## 8D:BB55 - the equipped formulas' icons: per slot of the nine (8 down to 0) that holds a formula an icon object
## from $06A3 on, its attribute word and its script started (90:80CE).
func start_equipped_icons() -> void:
	name_routines()
	start_icons()


## 8D:BCDC - the list of the formulas the boy knows: every formula whose bit is set goes into the list, the row of
## the formula last used is noted and the list's end is marked.
func list_known_formulas() -> void:
	build_list()


## 91:CBA2 - which slot (8 down to 0 of 7E:0AD2) holds the formula in X (its low byte): the slot in Y with the carry
## clear, or Y = $FFFF with the carry set when none does.
func find_formula_slot(formula: int) -> Dictionary:
	var slot := slot_of(formula)
	return {"slot": slot & 0xFFFF, "none": slot < 0}
