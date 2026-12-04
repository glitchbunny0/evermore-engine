## load_screen.gd — the small routines of the bank-8D save-slot screen that 8D:D012 builds (mission port-207).
##
## 8D:D012 sets up a menu screen over the saved games: one panel per slot in the map buffer, the slots' texts, the
## frame sprites and the slot cursor. The routines here are its small parts: the cursor panel of the chosen slot
## (8D:D16F highlighted, 8D:D18B plain), the screen's frame sprites (8D:D1AF, 8D:D60B), the four sprites of the
## confirm row (8D:DCE5), the yes/no hand (8D:DD48) and the text copy 80:B148 the slot texts go through.
##
## They run over the mode host the ring menu and the formula screen use (chain/mode_host.gd) as a ring helper
## (ring/ring.gd: `h` is the host, `word`/`put` reach bank $7E): the panels are the name screen's and the ring
## windows' readable panel routines (8C:BA0E, 8C:BA8C), every sprite goes through the formula screen's readable
## emit (80:9032). Tables are read from the ROM at run time by address; no cartridge byte lives in this file.
##
## Nothing in the playthrough reaches these functions; native/checks/calls/call_check.py checks them against
## calls recorded on the original (registry native/checks/calls/registry/content.json).
extends "res://engine/ring/ring.gd"

const FormulaScreen = preload("res://engine/chain/formula_screen.gd")

const load_SLOT := 0x0B3B               # the chosen slot (a word index: 0, 2, 4, 6)
const load_SLOT_ROWS := 0x8DD1A7        # per slot: the map row its panel starts at (ROM words)
const load_PANEL_COLUMN := 0x0001
const load_PANEL_WIDTH := 0x001E
const load_PANEL_HEIGHT := 0x0005
const load_CHOICE := 0x0D0F             # the yes/no choice (0: yes, 2: no)
const load_HAND_ROWS := 0x8DDD6A        # per choice: the hand's screen row (ROM words)
const load_HAND_RECORD := 0xCD3CBE      # the hand's sprite record
const load_HAND_X := 0x00B7
const load_HAND_FLAGS := 0x0030
## The screen's frame sprites: two records on the top row (record, x), drawn in this order.
const load_FRAME_LEFT := [0xCD478E, 0x00A0]
const load_FRAME_RIGHT := [0xCD471E, 0x00D2]
const load_FRAME_Y := 0x000E
const load_FRAME_FLAGS := 0x0038
## The confirm row: four sprites, the records seven bytes apart, sprites twelve pixels apart downwards.
const load_CONFIRM_RECORD := 0xD146CA
const load_CONFIRM_RECORD_STEP := 7
const load_CONFIRM_X := 0x002C
const load_CONFIRM_Y := 0x009A
const load_CONFIRM_Y_STEP := 12
const load_CONFIRM_COUNT := 4
const load_CONFIRM_FLAGS := 0x0032

var sprites = null                      # the formula screen's helper (its emit is 80:9032)


func _sprite(record: int, x: int, y: int, flags: int) -> void:
	if sprites == null:
		sprites = FormulaScreen.new(h)
	sprites.emit(record, x, y, flags)


func _slot_row() -> int:
	return rom16(load_SLOT_ROWS + word(load_SLOT))


## 8D:D16F - the chosen slot's panel drawn highlighted (8C:BA8C): column 1, the slot's row, 30 wide, 5 high.
func highlight_slot() -> void:
	Windows.new(self).highlight_panel(load_PANEL_COLUMN, _slot_row(), load_PANEL_WIDTH, load_PANEL_HEIGHT)


## 8D:D18B - the chosen slot's panel drawn plain again (8C:BA0E), the same geometry as 8D:D16F.
func unhighlight_slot() -> void:
	NameScreen.new(h).draw_panel(ring_DATA_BANK, load_PANEL_COLUMN, _slot_row(), load_PANEL_WIDTH,
			load_PANEL_HEIGHT)


## 8D:D1AF - the screen's two frame sprites: the left one, then the right one (8D:D60B).
func frame_sprites() -> void:
	_sprite(int(load_FRAME_LEFT[0]), int(load_FRAME_LEFT[1]), load_FRAME_Y, load_FRAME_FLAGS)
	frame_sprite_right()


## 8D:D60B - the screen's right frame sprite alone.
func frame_sprite_right() -> void:
	_sprite(int(load_FRAME_RIGHT[0]), int(load_FRAME_RIGHT[1]), load_FRAME_Y, load_FRAME_FLAGS)


## 8D:DCE5 - the confirm row's four sprites, top to bottom.
func confirm_sprites() -> void:
	for k in load_CONFIRM_COUNT:
		_sprite(load_CONFIRM_RECORD + k * load_CONFIRM_RECORD_STEP, load_CONFIRM_X,
				load_CONFIRM_Y + k * load_CONFIRM_Y_STEP, load_CONFIRM_FLAGS)


## 8D:DD48 - the hand at the current yes/no choice.
func choice_hand() -> void:
	_sprite(load_HAND_RECORD, load_HAND_X, rom16(load_HAND_ROWS + word(load_CHOICE)), load_HAND_FLAGS)


## 80:B148 - a zero-ended text copied from the long pointer at dp $26 to the long pointer at dp $22, the zero
## included. Returns the text's length (the index of its zero).
func copy_text() -> int:
	var source := _long_pointer(0x26)
	var target := _long_pointer(0x22)
	var i := 0
	while true:
		var c: int = h.rd8((source + i) & 0xFFFFFF)
		h.store((target + i) & 0xFFFFFF, c, 1)
		if c == 0:
			return i
		i += 1
	return i


func _long_pointer(cell: int) -> int:
	return word(cell) | (byte(cell + 2) << 16)
