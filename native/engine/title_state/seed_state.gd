## seed_state.gd — the text engine's window-start seed, the fields that have a native producer (mission port-015).
##
## What it produces, as text_sprites.gd load_seed() takes it: `cam` (the camera the title holds: the landed intro
## timeline's end point) and the three boot cells `cell_23c1`, `cell_23c5`, `cell_241f`. The cells are written once
## by the boot init routine 90:8E95 (frame 387 on the oracle, never again up to the seed frame): `LDA #$2000 / STA.l
## $7E23C5`, `TDC / STA.l $7E23C1`, and the scene record byte [8] the table walk reads into `STA.l $7E241F`. The
## importer (title_state_import.py, text_cells) ran those two ROM segments on a concrete 65816 evaluator; this
## class assembles the seed words from what each store wrote.
##
## NOT produced here (each needs a producer that is not in a landed engine; the check prints the reason per draw):
## `obj` (+3C/+0C/+18 are set by the object's script, JSR 8F:C3A4), `budget_refill` (dp $D8, the tile-load budget left
## at the frame boundary), `cache16` and `cache8` (filled by the EMIT2 frame chain's loads).
class_name TitleSeedState
extends RefCounted

const SCHEMA := "title-state/1"

var cells := {}
var high_byte_2420 := 0
var errors: Array = []


func load_dictionary(d: Dictionary) -> String:
	if str(d.get("schema", "")) != SCHEMA:
		return "schema is not " + SCHEMA
	if not d.has("text_cells"):
		return "resource key missing: text_cells"
	var tc: Dictionary = d.text_cells
	for key in ["cells", "high_byte_7e2420"]:
		if not tc.has(key):
			return "text_cells key missing: " + key
	for name in ["cell_23c1", "cell_23c5", "cell_241f"]:
		if not tc.cells.has(name):
			return "text_cells cell missing: " + name
	cells = tc.cells
	high_byte_2420 = int(tc.high_byte_7e2420)
	return ""


func load_resource(path: String) -> String:
	var txt := FileAccess.get_file_as_string(path)
	if txt == "":
		return "resource missing: " + path
	var d = JSON.parse_string(txt)
	if typeof(d) != TYPE_DICTIONARY:
		return "resource is not a JSON object"
	return load_dictionary(d)


## The produced part of the seed dictionary. `cam` = [x, y] or null (then no `cam` key).
func produce(cam) -> Dictionary:
	var seed := {}
	if cam != null:
		seed["cam"] = [int(cam[0]), int(cam[1])]
	# cell_23c1 is the first byte of the cell array the seed reads; cell_23c5 a word
	seed["cell_23c1"] = int(cells.cell_23c1.value) & 0xFF
	seed["cell_23c5"] = int(cells.cell_23c5.value) & 0xFFFF
	# cell_241f is read as a word: the byte the init stored, and 7E:2420 (never stored by the init)
	var c241f: Dictionary = cells.cell_241f
	var v: int = int(c241f.value)
	if int(c241f.width) == 1:
		v = (v & 0xFF) | ((high_byte_2420 & 0xFF) << 8)
	seed["cell_241f"] = v & 0xFFFF
	return seed
