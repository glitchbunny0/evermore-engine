## windows.gd — the full-screen windows the boy's ring commands open (mission port-149), as readable logic over the
## ring (`r`, ring.gd) and its mode host (`h`): each window's draw, its loop until it is left, and the leave the
## windows share with the status screen (ring.gd status_leave).
##   8D:88C6  the weapon-skill window's frame: the text records' layout, the panels (8C:BA0E), the boxes (8C:B051)
##   8D:8B80  its sword page: the page title, then per sword the boy owns its name, its level and its progress (%)
## Game state keeps the original's WRAM layout; text streams are read from the gated ROM at their addresses, the
## characters a draw writes from the routine's own immediate operands. Arms no recorded run takes stop by name.
extends RefCounted

const NameScreen = preload("res://engine/chain/name_screen.gd")
const SpriteSystem = preload("res://engine/sprites/system.gd")
const Small = preload("res://engine/pass/small.gd")
const Sound = preload("res://engine/objpass/sound.gd")
const Jungle = preload("res://engine/jungle/jungle.gd")

var r                                   # the ring (ring.gd)
var h                                   # the mode host

## built over the ring (ring.gd passes itself) or, given the mode host alone, over a fresh ring of that host (the
## helper form the recorded-call check seats: script.new(host))
func _init(owner) -> void:
	var ring_script = load("res://engine/ring/ring.gd")
	if owner.get_script() == ring_script:
		r = owner
	else:
		r = ring_script.new(owner)
	h = r.h

const win_DATA_BANK := 0x80
const win_HINT_NMI_GLYPH := 12          # the hint's glyph whose entry the frame's NMI comes at (when due)
const win_NMI_SPACING := 4             # the native guess: text runs per in-draw NMI (ring.gd ring_STATUS_NMI_SPACING)
const win_LEAVE_LAST := 2               # an NMI point that leaves the last in-work frame on (runner.gd RING_LEAVE_LAST)
const win_TITLE_RECORD := 0x034D
const win_TEXT_POINTER := 0x22          # dp: the text stream (long)
const win_NUMBER := 0x02                # dp: the number 80:B255 writes (low word, then the high byte at $04)
const win_NUMBER_HIGH := 0x04
const win_SCRATCH := 0x12          # dp: scratch (an item's owned bit)
const win_RECORD_PEN_X := 0x00          # a text record's pen x
const win_RECORD_FLAGS := 0x12          # a text record's layout flags
const win_RECORD_RIGHT := 0x0020        # (flags) the text right-aligned
const win_NUMBER_TEXT := 0x2FF4         # the text buffer (bank $7E)

## 8D:88C6: the text records' fields the weapon-skill window sets first: [cell, value]
const win_SKILL_LAYOUT := [[0x0357, 0x0000], [0x0359, 0x0007], [0x0351, 0x0004], [0x0353, 0x0001], [0x0355, 0x0001],
		[0x0383, 0x0000], [0x0385, 0x0002], [0x037D, 0x0004], [0x037F, 0x0001], [0x0381, 0x0001], [0x03AF, 0x0000],
		[0x03B1, 0x0002], [0x03A9, 0x0004], [0x03AB, 0x0001], [0x03AD, 0x0001], [0x03E7, 0x0000], [0x03E9, 0x0002],
		[0x03E1, 0x0004], [0x03E3, 0x0001], [0x03E5, 0x0001], [0x0413, 0x0000], [0x0415, 0x0002], [0x040D, 0x0004],
		[0x040F, 0x0001], [0x0411, 0x0001], [0x043F, 0x0000], [0x0441, 0x0000], [0x0439, 0x0004], [0x043B, 0x0001],
		[0x043D, 0x0001]]
## its panels (8C:BA0E): [x, y, width, height] in tiles
const win_SKILL_PANELS := [[0x01, 0x04, 0x14, 0x04], [0x01, 0x08, 0x14, 0x04], [0x01, 0x0C, 0x14, 0x04],
		[0x01, 0x10, 0x14, 0x04], [0x01, 0x14, 0x1E, 0x06], [0x15, 0x04, 0x0A, 0x10]]
## its boxes (8C:B051), each with the fields set before it opens: [record, [[cell, value], ...]]
const win_SKILL_BOXES := [
	[0x034D, [[0x0363, 0x0002], [0x0361, 0x0001], [0x0369, 0x000E], [0x036B, 0x0003], [0x036D, 0x0018],
		[0x0371, 0x0000], [0x0375, 0x0000], [0x0373, 0x1F64], [0x0377, 0x0001]]],
	[0x0379, [[0x038F, 0x0004], [0x038D, 0x0005], [0x0395, 0x0010], [0x0397, 0x0002], [0x0399, 0x0010],
		[0x039D, 0x0000], [0x03A1, 0x0000], [0x039F, 0x1F64], [0x03A3, 0x0001]]],
	[0x03A5, [[0x03BB, 0x0004], [0x03B9, 0x0009], [0x03C1, 0x0010], [0x03C3, 0x0002], [0x03C5, 0x0010],
		[0x03C9, 0x0000], [0x03CD, 0x0000], [0x03CB, 0x1F64], [0x03CF, 0x0001]]],
	[0x03DD, [[0x03F3, 0x0004], [0x03F1, 0x000D], [0x03F9, 0x0010], [0x03FB, 0x0002], [0x03FD, 0x0010],
		[0x0401, 0x0000], [0x0405, 0x0000], [0x0403, 0x1F64], [0x0407, 0x0001]]],
	[0x0409, [[0x041F, 0x0004], [0x041D, 0x0011], [0x0425, 0x0010], [0x0427, 0x0002], [0x0429, 0x0010],
		[0x042D, 0x0000], [0x0431, 0x0000], [0x042F, 0x1F64], [0x0433, 0x0001]]],
	[0x0435, [[0x044B, 0x0002], [0x0449, 0x0015], [0x0451, 0x001C], [0x0453, 0x0004], [0x0455, 0x0020],
		[0x0459, 0x0000], [0x045D, 0x0000], [0x045B, 0x1F64], [0x045F, 0x0001]]]]

## 8D:8B80: the sword page's title and per sword [owned bit of $22DA, name stream (bank $C5), row box, skill word]
const win_SWORD_TITLE := 0xC520FD
const win_WEAPONS_OWNED := 0x22DA
const win_SWORDS := [[0x0002, 0xC507A0, 0x0379, 0x0ADF], [0x0004, 0xC5077C, 0x03A5, 0x0AE1],
		[0x0008, 0xC50789, 0x03DD, 0x0AE3], [0x0010, 0xC50793, 0x0409, 0x0AE5]]
## the sword page's own immediates: the digit base (adc #) and the level separator (lda #) of its first row
const win_SWORD_DIGIT_SITE := 0x8D8BBF
const win_SWORD_SEPARATOR_SITE := 0x8D8BC6

## 8D:90F6's cells and tables
const win_REPEAT_FIRST := 0x0347        # 80:8838's first and next delays
const win_REPEAT_NEXT := 0x0349
const win_PRESSED := 0x0104
const win_WEAPON_IN_HAND := 0x0ABA
const win_SKILL_ICONS_SHOWN := 0x0D17   # bits 0..3: the swords' icons shown; bit 4: the hand's icon hidden
const win_BEHAVIOUR_BOY_MARKER := 0x0B09   # the behaviour window's boy marker (row 0)
const win_BEHAVIOUR_DOG_MARKER := 0x0B0D   # the dog's marker (row 2)
const win_BEHAVIOUR_BOY_SCALE := 0x0B0B    # the boy's scale (row 4)
const win_BEHAVIOUR_DOG_SCALE := 0x0B0F    # the dog's scale (row 6)
const win_SKILL_ROW := 0x0D13           # the highlighted row (by the weapon in hand)
const win_SKILL_ROW_SHOWN := 0x0D15     # the row whose hint the foot box shows ($FFFF: none yet)
const win_SKILL_ICON_FIRST := 0x06B3    # the swords' icon objects ($10 apart)
const win_SKILL_HAND_ICON := 0x06A3     # the hand's icon object
const win_OBJECT_STEP := 0x10
const win_OBJECT_ATTRIBUTE := 0x0C
const win_SKILL_ICON_RECORDS := 0x8E81E6   # per sword (8 bytes apart): its icon's script record
const win_SKILL_COLOURS := [[0xAA90, 0x0002], [0xA990, 0x0008]]
const win_SKILL_ROW_OF_KIND := 0x8D934E    # per weapon kind: its row on the page
const win_SKILL_ROW_Y := 0x8D9336          # per row: the highlight's tile row
const win_SKILL_ROW_ITEM := 0x8D9346       # per row: its weapon's item
const win_SKILL_ROW_SCRIPT := 0x8D933E     # per row: the hand's icon script record
const win_SKILL_FOOT_RECORD := 0x0435
const win_ITEM_HINTS := 0xC5005E           # per item: its hint text (bank $C5)
const win_ITEM_MASKS := 0xC50026           # per item: its owned bit
const win_ITEM_CELLS := 0xC5000A           # per item: the cell holding the owned bit
const win_ITEM_INDEX := 0xC43EB4           # per item: its item record
const win_ITEM_RECORD_COLOURS := 0xC40004  # item record +4: its colour record
const win_SKILL_HEADER_SPRITES := [[0xCD486F, 0x0090], [0xCD471E, 0x00D2]]   # [sprite record, x]
const win_EMIT_FLAGS := 0x06
const win_EMIT_RECORD := 0x26
const win_MAP_BUFFER := 0x7FC800
## 8C:BA8C's lda # sites: the top-left, top, top-right, left, right, bottom-left, bottom and bottom-right tiles
const win_HIGHLIGHT_TILE_SITES := [0x8CBA9E, 0x8CBAAB, 0x8CBAB7, 0x8CBAC4, 0x8CBAD4, 0x8CBAE9, 0x8CBAF6, 0x8CBB02]

## 8D:8274's colours, layout, panels and boxes
const win_UPLOAD_SOURCE := 0x26         # dp: an upload's source (long)
const win_UPLOAD_COLOUR := 0x2E         # dp: the upload's first colour
const win_BEHAVIOUR_COLOURS := 0xC42524
const win_BEHAVIOUR_LAYOUT := [[0x0357, 0x0000], [0x0359, 0x0007], [0x0351, 0x0004], [0x0353, 0x0001],
		[0x0355, 0x0001], [0x0383, 0x0000], [0x0385, 0x0002], [0x037D, 0x0004], [0x037F, 0x0001], [0x0381, 0x0001],
		[0x03AF, 0x0000], [0x03B1, 0x0000], [0x03A9, 0x0001], [0x03AB, 0x0001], [0x03AD, 0x0001], [0x03E7, 0x0000],
		[0x03E9, 0x0000], [0x03E1, 0x0001], [0x03E3, 0x0001], [0x03E5, 0x0001]]
const win_BEHAVIOUR_PANELS := [[0x01, 0x04, 0x1A, 0x09], [0x01, 0x0D, 0x1A, 0x09], [0x01, 0x16, 0x1E, 0x04],
		[0x1B, 0x04, 0x04, 0x09], [0x1B, 0x0D, 0x04, 0x09]]
const win_BEHAVIOUR_BOXES := [
	[0x034D, [[0x0363, 0x0002], [0x0361, 0x0001], [0x0369, 0x000E], [0x036B, 0x0003], [0x036D, 0x0018],
		[0x0371, 0x0000], [0x0375, 0x0000], [0x0373, 0x1F64], [0x0377, 0x0001]]],
	[0x0379, [[0x038F, 0x0002], [0x038D, 0x0017], [0x0395, 0x001C], [0x0397, 0x0002], [0x0399, 0x0010],
		[0x039D, 0x0000], [0x03A1, 0x0000], [0x039F, 0x1F64], [0x03A3, 0x0001]]],
	[0x03A5, [[0x03BB, 0x001C], [0x03B9, 0x0005], [0x03C1, 0x0002], [0x03C3, 0x0007], [0x03C5, 0x0038],
		[0x03C9, 0x0000], [0x03CD, 0x0000], [0x03CB, 0x1F64], [0x03CF, 0x0001]]],
	[0x03DD, [[0x03F3, 0x001C], [0x03F1, 0x000E], [0x03F9, 0x0002], [0x03FB, 0x0007], [0x03FD, 0x0038],
		[0x0401, 0x0000], [0x0405, 0x0000], [0x0403, 0x1F64], [0x0407, 0x0001]]]]
const win_BEHAVIOUR_TITLE := 0xC52262
const win_BEHAVIOUR_HINT := 0xC5226C
const win_BEHAVIOUR_HINT_RECORD := 0x0379
const win_BEHAVIOUR_BOY_RECORD := 0x03A5
const win_BEHAVIOUR_DOG_RECORD := 0x03DD
const win_BEHAVIOUR_BOY_LEVELS := 0x0ADE    # + the weapon kind: the boy's level with that kind
const win_BEHAVIOUR_DOG_LEVEL := 0x0B08
const win_BEHAVIOUR_DIGITS := [0x8D8578, 0x8D857C, 0x8D857F, 0x8D8582]   # "0".."3" (text streams in bank $8D)
const win_RECORD_GREY := 0x0008         # (flags) the text greyed

## 8D:8584's colours, objects and sprites
const win_BEHAVIOUR_SPRITE_COLOURS := [[0xAA70, 0x0000], [0xA8D0, 0x0002], [0xA990, 0x0008]]
const win_SCALE_CURSOR := 0x0868        # the scale cursor's object
const win_SCALE_CURSOR_SCRIPT := 0x5D06
const win_RING_OWNER := 0x05A7
const win_DOG := 0x4F37
const win_FRAME := 0x0100               # the frame counter
## the portraits: [y, the box cell, flags, the character's sprite frame (long)]
const win_BEHAVIOUR_PORTRAITS := [[0x0059, 0x0B09, 0x003C, 0x145F], [0x008B, 0x0B0D, 0x003E, 0x1440]]
## the scales: [y base, the scale cell, the multiplier's site]
const win_BEHAVIOUR_SCALES := [[0x0028, 0x0B0B, 0x8D87C2], [0x0070, 0x0B0F, 0x8D87FA]]
const win_BEHAVIOUR_ARROW := 0xCD3F0A
const win_BEHAVIOUR_HEADER_SPRITES := [[0xCD478E, 0x00A0, 0x000E], [0xCD471E, 0x00D2, 0x000E]]
const win_BEHAVIOUR_LABEL_SPRITES := [[0xCD47BC, 0x0018, 0x0030], [0xCD47EA, 0x008F, 0x0030],
		[0xCD4818, 0x0018, 0x0097], [0xCD4841, 0x00A7, 0x0097]]

## 8D:9C9E's layout, panels and boxes (the controller edit)
const win_CONTROLS_LAYOUT := [[0x0357, 0x0000], [0x0359, 0x0007], [0x0351, 0x0004], [0x0353, 0x0001],
		[0x0355, 0x0001], [0x0413, 0x0000], [0x0415, 0x0000], [0x040D, 0x0004], [0x040F, 0x0001], [0x0411, 0x0001],
		[0x043F, 0x0000], [0x0441, 0x0003], [0x0439, 0x0004], [0x043B, 0x0001], [0x043D, 0x0001]]
const win_CONTROLS_PANELS := [[0x01, 0x04, 0x1E, 0x0C], [0x01, 0x10, 0x1E, 0x0A]]
const win_CONTROLS_BOXES := [
	[0x034D, [[0x0363, 0x0002], [0x0361, 0x0001], [0x0369, 0x000E], [0x036B, 0x0003], [0x036D, 0x0018],
		[0x0371, 0x0000], [0x0375, 0x0000], [0x0373, 0x1F64], [0x0377, 0x0001]]],
	[0x0409, [[0x041F, 0x0002], [0x041D, 0x0011], [0x0425, 0x000F], [0x0427, 0x0002], [0x0429, 0x0010],
		[0x042D, 0x0000], [0x0431, 0x0000], [0x042F, 0x1F64], [0x0433, 0x0001]]],
	[0x0435, [[0x044B, 0x0002], [0x0449, 0x0013], [0x0451, 0x001C], [0x0453, 0x0006], [0x0455, 0x0030],
		[0x0459, 0x0000], [0x045D, 0x0000], [0x045B, 0x1F64], [0x045F, 0x0001]]]]
const win_CONTROLS_TITLE := 0xC5228F
const win_CONTROLS_HINT := 0xC522C0
const win_CONTROLS_HINT_RECORD := 0x0435
const win_CONTROLS_NAME_RECORD := 0x0409   # the configuration's name box
## 8D:9E23's cells and tables
const win_CONTROLS := 0x0B21            # the button configuration (0 or 2: by it the tables below are read)
const win_SPECIAL_MASK := 0x0B25        # the buttons of the special action (the control code reads them)
const win_RUN_MASK := 0x0B23            # the buttons that run while moving
const win_CONTROLS_NAMES := 0x8D9E1F    # per configuration: its name's text (bank $C5)
const win_CONTROLS_SPECIAL := 0x8D9EFE  # per configuration: the special action's buttons
const win_CONTROLS_RUN := 0x8D9F02      # per configuration: the running buttons
const win_CONTROLS_ARMS := 0x8D9EAD     # per configuration: the routine drawing its pad picture (bank $8D)
const win_CONTROLS_PAD := 0xCD3A62      # the pad's sprite
## the pad picture routines' sprites (8D:9EB1, 8D:9ECE)
const win_CONTROLS_PICTURES := {0x9EB1: 0xCD38F8, 0x9ECE: 0xCD39AD}
const win_SOUND_MODE := 0x306000        # the sound mode (bit 0: mono), kept in the battery-backed RAM
const win_SOUND_MODE_SPRITES := 0x8D9F50   # per mode (3 bytes apart): its sprite (long)
const win_SOUND_MODE_COMMANDS := 0xC50008  # per mode word: the sound command's parameter (a byte)
const win_SOUND_MODE_COMMAND := 0x16    # the sound command that sets the mode
const win_LEAVE_SPRITE := 0xCD471E      # the Y button's back sprite
const win_BUTTON_DIRECTIONS := 0x0F00
const win_BUTTON_SELECT := 0x2000
const win_BUTTON_LEAVE := 0x5000        # Y or START

## 8D:9A71's layout, panels and boxes (the window design screen)
const win_DESIGN_LAYOUT := [[0x0357, 0x0000], [0x0359, 0x0007], [0x0351, 0x0004], [0x0353, 0x0001],
		[0x0355, 0x0001], [0x0383, 0x0000], [0x0385, 0x0000], [0x037D, 0x0004], [0x037F, 0x0001], [0x0381, 0x0001]]
const win_DESIGN_PANELS := [[0x01, 0x04, 0x1E, 0x0D], [0x01, 0x11, 0x1E, 0x09]]
## the sample box: [x, y, width, height] in tiles and its inside's tile word (8C:B3C3)
const win_DESIGN_SAMPLE := [0x04, 0x07, 0x18, 0x02]
const win_DESIGN_SAMPLE_TILE := 0x23EF
const win_DESIGN_BOXES := [
	[0x034D, [[0x0363, 0x0002], [0x0361, 0x0001], [0x0369, 0x000E], [0x036B, 0x0003], [0x036D, 0x0018],
		[0x0371, 0x0000], [0x0375, 0x0000], [0x0373, 0x1F64], [0x0377, 0x0001]]],
	[0x0379, [[0x038F, 0x0002], [0x038D, 0x0012], [0x0395, 0x001C], [0x0397, 0x0007], [0x0399, 0x0038],
		[0x039D, 0x0000], [0x03A1, 0x0000], [0x039F, 0x1F64], [0x03A3, 0x0001]]]]
const win_DESIGN_TITLE := 0xC520AF
const win_DESIGN_HINT := 0xC520C1
const win_DESIGN_HINT_RECORD := 0x0379
## the window style every later window reads
const win_WINDOW_PATTERN := 0x0B15      # the pattern: its 16-byte tile in bank $C4 (from $1F64 to $1FE4)
const win_WINDOW_FRAME := 0x0B17        # the frame: 0 to $14 by 2 (8C:AFDD's colours and tiles by it)
const win_PATTERN_FIRST := 0x1F64
const win_PATTERN_LAST := 0x1FE4
const win_PATTERN_STEP := 0x0010
const win_PATTERN_VRAM := 0x1F78        # the pattern tile's VRAM word address
const win_PATTERN_BYTES := 0x0010
const win_FRAME_LAST := 0x0014
const win_FRAME_STEP := 0x0002
const win_FRAME_COLOURS := 0x8CB03B     # per frame: its colours (bank $C4), 4 colours from colour 4
const win_FRAME_TILES := 0x8CB025       # per frame: its tiles (bank $C4): $A0 bytes to $0B80, $10 more to $1F40
const win_DESIGN_SPRITES := [[0xCD3CD8, 0x003E, 0x0052], [0xCD3E07, 0x003D, 0x0077]]   # flags $3A
const win_BUTTON_LEFT := 0x0200
const win_BUTTON_RIGHT := 0x0100
const win_BUTTON_UP := 0x0800
const win_BUTTON_DOWN := 0x0400

func word(cell: int) -> int:
	return r.word(cell)

func put(cell: int, value: int) -> void:
	r.put(cell, value)

func rom16(bus: int) -> int:
	return r.rom16(bus)

func stopped() -> bool:
	return r.stopped()

## the 16-bit immediate operand of the instruction at `site`
func immediate(site: int) -> int:
	return rom16(site + 1)


## 8D:88C6: the weapon-skill window's frame: the records' layout, the multiplication rows (8C:B3B2), the panels
## (8C:BA0E), the map queued (8C:B397), then each box opened (8C:B051) after its fields.
func skills_frame() -> void:
	if r.refused(0x8D88C6):
		return
	for field in win_SKILL_LAYOUT:
		put(int(field[0]), int(field[1]))
	h.mode_fill_multiplication_rows(win_DATA_BANK)   # 8C:B3B2
	if stopped():
		return
	for panel in win_SKILL_PANELS:
		NameScreen.new(h).draw_panel(win_DATA_BANK, int(panel[0]), int(panel[1]), int(panel[2]), int(panel[3]))
		if stopped():
			return
	h.hud_upload_map()                      # 8C:B397
	for box in win_SKILL_BOXES:
		for field in box[1]:
			put(int(field[0]), int(field[1]))
		h.text_box_open(int(box[0]))        # 8C:B051
		if stopped():
			return
	# blanked, the frame's NMI comes inside the boxes' work (the clock decides; it leaves the last in-work frame on)
	h.interrupt_point("ring_overrun", win_LEAVE_LAST)


## 8D:8B80: the sword page: its title in the title box; per sword the boy owns ($22DA) its name in its row box and
## then "<level>:<progress %>" (the skill word: progress low byte, level high byte; the progress as hundredths of
## 256 by the multiplier, written by 80:B255 after the level and the separator in the text buffer $7E:2FF4).
func sword_page() -> void:
	if r.refused(0x8D8B80):
		return
	r.status_nmis = 0
	put(win_TEXT_POINTER, win_SWORD_TITLE & 0xFFFF)
	put(win_TEXT_POINTER + 2, win_SWORD_TITLE >> 16)
	h.text_run(win_TITLE_RECORD)            # 8C:A198 (its frame's NMI comes later, in the first sword's name)
	if stopped():
		return
	for sword in win_SWORDS:
		if not (h.rd16(0x7E0000 | win_WEAPONS_OWNED) & int(sword[0])):
			continue
		var rec := int(sword[2])
		if not r.status_text(rec, int(sword[1])):
			return
		# the row's pen back to its left edge, its text right-aligned
		put(rec + win_RECORD_PEN_X, 0)
		put(rec + win_RECORD_FLAGS, word(rec + win_RECORD_FLAGS) | win_RECORD_RIGHT)
		var skill := int(sword[3])
		h.store(0x7E0000 | win_NUMBER_TEXT, ((word(skill + 1) & 0x00FF) + immediate(win_SWORD_DIGIT_SITE)) & 0xFFFF, 2)
		h.store(0x7E0000 | (win_NUMBER_TEXT + 1), immediate(win_SWORD_SEPARATOR_SITE), 2)
		put(win_TEXT_POINTER, win_NUMBER_TEXT + 2)
		put(win_TEXT_POINTER + 2, 0x007E)
		put(win_NUMBER, ((word(skill) & 0x00FF) * 0x64) >> 8)
		put(win_NUMBER_HIGH, 0)
		r.number_text()                     # 80:B255
		if stopped():
			return
		put(win_TEXT_POINTER, win_NUMBER_TEXT)
		if not r.status_run(rec):
			return


## 8D:90F6: the weapon-skill window's loop (the sword page): an icon object per sword the boy owns (90:80CE, its
## attribute 2, its bit in $0D17), the window's colours (90:CFDB), the highlight around the row of the weapon in hand
## (8C:BA8C, the map queued), the hand's icon (8D:936A) and the row's hint in the foot box (8D:9202); then a frame at
## a time (the icons 8D:99E8, the header's button sprites 8D:93B4, the hand's icon 8D:99C5, 80:8FED, the brightness
## step and frame wait 8C:BA02) until a button passes the pad's auto-repeat (80:8838, the first delay $0F, then
## $05): Y or START leave (true); Up, Down and R (the next page) stop by name.
func skills_loop() -> bool:
	if r.refused(0x8D90F6):
		return false
	put(win_REPEAT_FIRST, 0x000F)
	put(win_REPEAT_NEXT, 0x0005)
	put(win_SKILL_ICONS_SHOWN, 0)
	for k in win_SWORDS.size():
		if not (word(win_WEAPONS_OWNED) & int(win_SWORDS[k][0])):
			continue
		var obj := win_SKILL_ICON_FIRST + win_OBJECT_STEP * k
		r.start_object(obj, rom16(win_SKILL_ICON_RECORDS + 8 * k))   # 90:80CE
		if stopped():
			return false
		put(obj + win_OBJECT_ATTRIBUTE, 0x0002)
		put(win_SKILL_ICONS_SHOWN, word(win_SKILL_ICONS_SHOWN) | (1 << k))
	for colours in win_SKILL_COLOURS:
		r.load_palette(int(colours[0]), int(colours[1]))       # 90:CFDB
		if stopped():
			return false
	put(win_TEXT_POINTER + 2, 0x00C5)
	var row := rom16(win_SKILL_ROW_OF_KIND + word(win_WEAPON_IN_HAND))
	put(win_SKILL_ROW, row)
	highlight_panel(0x0001, rom16(win_SKILL_ROW_Y + row), 0x0014, 0x0004)   # 8C:BA8C
	h.hud_upload_map()                      # 8C:B397
	skills_hand_icon()                      # 8D:936A
	if stopped():
		return false
	put(win_SKILL_HAND_ICON + win_OBJECT_ATTRIBUTE, 0x0004)
	put(win_SKILL_ROW_SHOWN, 0xFFFF)
	skills_hint(0xFFFF)                     # 8D:9202
	while true:
		if stopped():
			return false
		skills_icons()                      # 8D:99E8
		if stopped():
			return false
		skills_header_sprites()             # 8D:93B4
		if stopped():
			return false
		skills_hand_sprite()                # 8D:99C5
		if stopped():
			return false
		# a frame whose work overran takes its NMI here (the clock decides)
		h.interrupt_point("ring_overrun", 0)
		if stopped():
			return false
		Small.run(h, 0x808FED)
		if stopped():
			return false
		r.status_frame()                    # 8C:BA02
		if stopped():
			return false
		var pressed := word(win_PRESSED)
		if pressed != 0:
			var passing: int = NameScreen.new(h).auto_repeat(pressed & 0xDF10)   # 80:8838
			if passing & 0x0A00:
				r.ring_stop("8D:9244 (Up or Left in the weapon-skill window: the row above) is not brought back")
				return false
			if passing & 0x0500:
				r.ring_stop("8D:92A3 (Down or Right in the weapon-skill window: the row below) is not brought back")
				return false
			if passing & 0x0010:
				r.ring_stop("8D:9308 (R in the weapon-skill window: the next weapon page) is not brought back")
				return false
			if passing & 0x5000:
				return true
			continue
		NameScreen.new(h).auto_repeat(0)    # 80:8838
		var shown := word(win_SKILL_ROW)
		if shown != word(win_SKILL_ROW_SHOWN):
			put(win_SKILL_ROW_SHOWN, shown)
			skills_hint(shown)              # 8D:9202
	return false


## 8D:9202: the foot box cleared (8C:B2F2), then the hint of the highlighted row's weapon when the boy owns it
## (its text stream, its owned bit and cell from the item tables of bank $C5).
func skills_hint(caller_value: int) -> void:
	h.text_window_fill(win_SKILL_FOOT_RECORD, caller_value, 0x8D9209)   # 8C:B2F2
	if stopped():
		return
	var item := rom16(win_SKILL_ROW_ITEM + word(win_SKILL_ROW))
	put(win_TEXT_POINTER, rom16(win_ITEM_HINTS + item))
	put(win_SCRATCH, rom16(win_ITEM_MASKS + item))
	if not (word(rom16(win_ITEM_CELLS + item)) & word(win_SCRATCH)):
		return
	put(win_TEXT_POINTER + 2, 0x00C5)
	text_run_with_nmi(win_SKILL_FOOT_RECORD, win_HINT_NMI_GLYPH)   # 8C:A198


## 8D:936A: the hand's icon: the colours of the highlighted row's weapon (C4:0004 of its item record) in slot 4,
## then, when the boy owns it, its icon's script (90:817B) on the hand's object; else the hand's icon hidden.
func skills_hand_icon() -> void:
	var item := rom16(win_SKILL_ROW_ITEM + word(win_SKILL_ROW))
	r.load_palette(rom16(win_ITEM_RECORD_COLOURS + rom16(win_ITEM_INDEX + item)), 0x0004)   # 90:CFDB
	if stopped():
		return
	put(win_SCRATCH, rom16(win_ITEM_MASKS + item))
	if not (word(rom16(win_ITEM_CELLS + item)) & word(win_SCRATCH)):
		put(win_SKILL_ICONS_SHOWN, word(win_SKILL_ICONS_SHOWN) | 0x0010)   # 8D:93AD: not owned, the icon hidden
		return
	put(win_SKILL_ICONS_SHOWN, word(win_SKILL_ICONS_SHOWN) & ~0x0010)
	r.script_record(win_SKILL_HAND_ICON, rom16(win_SKILL_ROW_SCRIPT + word(win_SKILL_ROW)))   # 90:817B


## 8D:99E8: the icons of the swords owned, a row apart from y $30 at x $14 (each: its script 90:80D2, its sprite
## 90:81BD).
func skills_icons() -> void:
	for k in win_SWORDS.size():
		if not (word(win_SKILL_ICONS_SHOWN) & (1 << k)):
			continue
		var obj := win_SKILL_ICON_FIRST + win_OBJECT_STEP * k
		put(win_NUMBER, 0x0014)
		put(win_NUMBER_HIGH, 0x0030 + 0x0020 * k)
		put(win_EMIT_FLAGS, 0x0030)
		h.run_scripts(obj)                  # 90:80D2
		if stopped():
			return
		r.emit_object(obj)                  # 90:81BD
		if stopped():
			return


## 8D:93B4: the header's two button sprites (80:9032).
func skills_header_sprites() -> void:
	for sprite in win_SKILL_HEADER_SPRITES:
		put(win_EMIT_RECORD, int(sprite[0]) & 0xFFFF)
		put(win_EMIT_RECORD + 2, int(sprite[0]) >> 16)
		put(win_EMIT_FLAGS, 0x0038)
		put(win_NUMBER, int(sprite[1]))
		put(win_NUMBER_HIGH, 0x000E)
		SpriteSystem.run(h, 0x809032)
		if stopped():
			return


## 8D:99C5: the hand's icon at x $D0, y $70 unless hidden (its script 90:80D2, its sprite 90:81BD).
func skills_hand_sprite() -> void:
	if word(win_SKILL_ICONS_SHOWN) & 0x0010:
		return
	put(win_NUMBER, 0x00D0)
	put(win_NUMBER_HIGH, 0x0070)
	put(win_EMIT_FLAGS, 0x0030)
	h.run_scripts(win_SKILL_HAND_ICON)      # 90:80D2
	if stopped():
		return
	r.emit_object(win_SKILL_HAND_ICON)      # 90:81BD


## 8C:BA8C: a highlighted panel's frame in the map buffer (8C:BA0E's shape with the routine's own tiles, read from
## its immediate operands): corners, edges, the inside untouched; dp $02..$08 keep its geometry and dp $12 the last
## row's start.
func highlight_panel(column: int, row: int, width: int, height: int) -> void:
	put(0x02, column)
	put(0x04, row)
	put(0x06, width)
	put(0x08, height)
	h.mode_io(win_DATA_BANK, h.mode_MULTIPLICAND, row | 0x2000, 2, 0x8CBA8C)
	var row_start: int = ((column + h.rd16((win_DATA_BANK << 16) | h.mode_PRODUCT)) << 1) & 0xFFFF
	var t: Array = []
	for site in win_HIGHLIGHT_TILE_SITES:
		t.append(immediate(int(site)))
	panel_row(row_start, width, t[0], t[1], t[2])
	for k in height - 2:
		row_start = (row_start + 0x40) & 0xFFFF
		map_put(row_start, t[3])
		map_put(row_start + 2 * width - 2, t[4])
	row_start = (row_start + 0x40) & 0xFFFF
	panel_row(row_start, width, t[5], t[6], t[7])
	put(0x12, row_start)


func panel_row(at: int, width: int, left: int, middle: int, right: int) -> void:
	map_put(at, left)
	for i in width - 2:
		map_put(at + 2 + 2 * i, middle)
	map_put(at + 2 * width - 2, right)


func map_put(offset: int, tile: int) -> void:
	h.store(win_MAP_BUFFER + (offset & 0xFFFF), tile, 2)


## 8D:8274: the behaviour window's frame: its colours (C4:2524, 4 colours from colour 0, 80:85FA), the records'
## layout, the multiplication rows (8C:B3B2), the panels (8C:BA0E), the map queued (8C:B397); the title box and its
## title, the hint box, the two digit columns (the boy's by the level of the weapon in hand's kind $0ADE, the dog's by
## $0B08): "0" then "1".."3", a digit above the level greyed (record flag $08).
func behaviour_frame() -> void:
	if r.refused(0x8D8274):
		return
	r.status_nmis = 0
	put(win_UPLOAD_SOURCE, win_BEHAVIOUR_COLOURS & 0xFFFF)
	put(win_UPLOAD_SOURCE + 2, win_BEHAVIOUR_COLOURS >> 16)
	put(win_UPLOAD_COLOUR, 0)
	SpriteSystem.run(h, 0x8085FA, 0, 0x0008)
	if stopped():
		return
	for field in win_BEHAVIOUR_LAYOUT:
		put(int(field[0]), int(field[1]))
	h.mode_fill_multiplication_rows(win_DATA_BANK)   # 8C:B3B2
	if stopped():
		return
	for panel in win_BEHAVIOUR_PANELS:
		NameScreen.new(h).draw_panel(win_DATA_BANK, int(panel[0]), int(panel[1]), int(panel[2]), int(panel[3]))
		if stopped():
			return
	h.hud_upload_map()                      # 8C:B397
	if not open_box(win_BEHAVIOUR_BOXES[0]):
		return
	if not draw_text(win_TITLE_RECORD, win_BEHAVIOUR_TITLE):
		return
	for k in range(1, 4):
		if not open_box(win_BEHAVIOUR_BOXES[k]):
			return
	if not draw_text(win_BEHAVIOUR_HINT_RECORD, win_BEHAVIOUR_HINT):
		return
	if not behaviour_digits(win_BEHAVIOUR_BOY_RECORD, h.rd8(0x7E0000 | (win_BEHAVIOUR_BOY_LEVELS + word(win_WEAPON_IN_HAND)))):
		return
	behaviour_digits(win_BEHAVIOUR_DOG_RECORD, h.rd8(0x7E0000 | win_BEHAVIOUR_DOG_LEVEL))


## A text run (8C:A198) of the stream at `bus` in the record, then the blanked draw's NMI point: the frames the draw
## outlasts take their NMIs inside it, the last of them before the loop's set-up (the clock decides; the native guess:
## one NMI every ring_STATUS_NMI_SPACING text runs, as the status screen's draw).
func draw_text(rec: int, bus: int) -> bool:
	put(win_TEXT_POINTER, bus & 0xFFFF)
	put(win_TEXT_POINTER + 2, bus >> 16)
	h.text_run(rec)
	if stopped():
		return false
	r.status_nmis += 1
	h.interrupt_point("ring_overrun", 1 if r.status_nmis % win_NMI_SPACING == 0 else 0)
	return not stopped()


## a box's fields, then the box opened (8C:B051)
func open_box(box: Array) -> bool:
	for field in box[1]:
		put(int(field[0]), int(field[1]))
	h.text_box_open(int(box[0]))
	return not stopped()


## a digit column: "0", then "1".."3", each above `level` greyed (flag $08 set from there on, cleared at the end)
func behaviour_digits(rec: int, level: int) -> bool:
	if not draw_text(rec, win_BEHAVIOUR_DIGITS[0]):
		return false
	for k in range(1, 4):
		if level < k:
			put(rec + win_RECORD_FLAGS, word(rec + win_RECORD_FLAGS) | win_RECORD_GREY)
		if not draw_text(rec, win_BEHAVIOUR_DIGITS[k]):
			return false
	put(rec + win_RECORD_FLAGS, word(rec + win_RECORD_FLAGS) & ~win_RECORD_GREY)
	return true


## 8D:8584: the behaviour window's loop: its sprite colours (90:CFDB), the scale cursor's object (attribute 2, script
## record $5D06, 90:817B), the pad's auto-repeat delays ($0F, $05), the selected row ($0D13: the boy's first, the dog's
## from the dog's ring); then a
## frame at a time (the rows' markers 8D:8734, the arrows 8D:870E, the header's button sprites 8D:8817, the scale
## labels 8D:8851, 80:8FED, the brightness step and frame wait 8C:BA02) until a button passes the auto-repeat
## (80:8838): Y or START leave with the sound $12 (true); Down / Right and Up / Left step the selected row's setting
## (8D:8600, 8D:867F: `behaviour_step`), B goes to the next row (8D:86DD).
func behaviour_loop() -> bool:
	if r.refused(0x8D8584):
		return false
	for colours in win_BEHAVIOUR_SPRITE_COLOURS:
		r.load_palette(int(colours[0]), int(colours[1]))       # 90:CFDB
		if stopped():
			return false
		if int(colours[1]) == 0x0002:
			put(win_SCALE_CURSOR + win_OBJECT_ATTRIBUTE, 0x0002)
	r.script_record(win_SCALE_CURSOR, win_SCALE_CURSOR_SCRIPT)      # 90:817B
	put(win_REPEAT_FIRST, 0x000F)
	put(win_REPEAT_NEXT, 0x0005)
	# 8D:85BE: the selected row: the dog's behaviour (row 2) from the dog's ring, else the boy's (row 0)
	put(win_SKILL_ROW, 0x0002 if word(win_RING_OWNER) == win_DOG else 0x0000)
	while true:
		behaviour_markers()                 # 8D:8734
		if stopped():
			return false
		behaviour_arrows()                  # 8D:870E
		if stopped():
			return false
		emit_sprites(win_BEHAVIOUR_HEADER_SPRITES)   # 8D:8817
		if stopped():
			return false
		emit_sprites(win_BEHAVIOUR_LABEL_SPRITES)    # 8D:8851
		if stopped():
			return false
		h.interrupt_point("ring_overrun", 0)   # a frame whose work overran takes its NMI here (the clock decides)
		if stopped():
			return false
		Small.run(h, 0x808FED)
		if stopped():
			return false
		r.status_frame()                    # 8C:BA02
		if stopped():
			return false
		if NameScreen.new(h).auto_repeat(word(win_PRESSED) & 0xDF00) == 0:   # 80:8838
			continue
		var pressed := word(win_PRESSED)
		if pressed & 0x0500:
			if not behaviour_step(true):    # 8D:8600
				return false
			continue
		if pressed & 0x0A00:
			if not behaviour_step(false):   # 8D:867F
				return false
			continue
		if pressed & 0x8000:
			# 8D:86DD: B: the sound $12 and the next row (the rows 0, 2, 4, 6 round)
			r.sound(0x12)
			put(win_SKILL_ROW, (word(win_SKILL_ROW) + 2) & 0x0007)
			continue
		if pressed & 0x5000:
			r.sound(0x12)
			return true
	return false


## 8D:8600 (Down or Right, `down`) / 8D:867F (Up or Left): the sound 3 (8C:8662), then the selected row's setting one
## step on / back, by the row ($0D13: 0, 2, 4, 6 through the jump tables 8D:8613 / 8D:8692): the boy's marker
## ($0B09: 8D:861B / 8D:869A) and the dog's ($0B0D: 8D:862D / 8D:86A9) up to 6 or down to 0, the boy's scale ($0B0B:
## 8D:863F / 8D:86B8) and the dog's ($0B0F: 8D:865E / 8D:86C8) by 2 up to the level's bound, down to 0. False when stopped.
func behaviour_step(down: bool) -> bool:
	r.sound(0x0003)
	if stopped():
		return false
	match word(win_SKILL_ROW):
		0:
			put(win_BEHAVIOUR_BOY_MARKER, marker_step(word(win_BEHAVIOUR_BOY_MARKER), down))
		2:
			put(win_BEHAVIOUR_DOG_MARKER, marker_step(word(win_BEHAVIOUR_DOG_MARKER), down))
		4:
			# the boy's level with the weapon in hand's kind (the digit column's own level)
			put(win_BEHAVIOUR_BOY_SCALE, scale_step(word(win_BEHAVIOUR_BOY_SCALE),
					h.rd8(0x7E0000 | (win_BEHAVIOUR_BOY_LEVELS + word(win_WEAPON_IN_HAND))), down))
		_:
			put(win_BEHAVIOUR_DOG_SCALE, scale_step(word(win_BEHAVIOUR_DOG_SCALE), h.rd8(0x7E0000 | win_BEHAVIOUR_DOG_LEVEL), down))
	return true


## A marker after one step (8D:861B / 8D:862D `down`: the marker + 1 stored only while it stays below 7; 8D:869A /
## 8D:86A9: the marker - 1 stored only while it stays non-negative).
static func marker_step(marker: int, down: bool) -> int:
	if down:
		return marker + 1 if marker + 1 < 7 else marker
	return marker - 1 if marker >= 1 else marker


## A scale after one step (8D:863F / 8D:865E `down`: the scale + 2 stored only while it stays below twice the level
## + 2, as the processor's signed 16-bit compare finds it; 8D:86B8 / 8D:86C8: the scale - 2 stored only while it
## stays non-negative).
static func scale_step(scale: int, level: int, down: bool) -> int:
	if down:
		var bound := (level + 1) * 2
		return scale + 2 if ((scale + 2 - bound) & 0x8000) != 0 else scale
	return scale - 2 if ((scale - 2) & 0x8000) == 0 else scale


## 8D:8734: the rows' markers, the selected row blinking (hidden while bit 3 of the frame counter is clear): the
## boy's and the dog's portraits (their sprite frames at $145F / $1440) on their behaviour boxes ($0B09 / $0B0D:
## x $23 + 24 per box), the scale cursor (object $0868) beside the boy's and the dog's scale ($0B0B / $0B0F: y $28 /
## $70 + 13 per step, by the multiplier).
func behaviour_markers() -> void:
	for k in 4:
		if word(win_SKILL_ROW) == 2 * k and not (word(win_FRAME) & 0x0008):
			continue
		if k < 2:
			var row: Array = win_BEHAVIOUR_PORTRAITS[k]
			var box := word(int(row[1]))
			put(win_NUMBER_HIGH, int(row[0]))
			put(win_SCRATCH, (box << 3) & 0xFFFF)
			put(win_NUMBER, ((box << 4) + (box << 3) + 0x0023) & 0xFFFF)
			put(win_EMIT_FLAGS, int(row[2]))
			put(win_EMIT_RECORD, word(int(row[3])))
			put(win_EMIT_RECORD + 2, word(int(row[3]) + 2))
			SpriteSystem.run(h, 0x809032)
		else:
			var scale: Array = win_BEHAVIOUR_SCALES[k - 2]
			put(win_NUMBER, 0x00E1)
			h.mode_io(win_DATA_BANK, h.mode_MULTIPLICAND, ((word(int(scale[1])) >> 1) | 0x0D00) & 0xFFFF, 2,
					int(scale[2]))
			put(win_NUMBER_HIGH, (int(scale[0]) + h.rd16((win_DATA_BANK << 16) | h.mode_PRODUCT)) & 0xFFFF)
			put(win_EMIT_FLAGS, 0x0030)
			h.run_scripts(win_SCALE_CURSOR)  # 90:80D2
			if stopped():
				return
			r.emit_object(win_SCALE_CURSOR)  # 90:81BD
		if stopped():
			return


## 8D:870E: the arrows between the rows: a sprite (CD:3F0A, flags $30) at x $6C, y $3C and y $73.
func behaviour_arrows() -> void:
	for y in [0x003C, 0x0073]:
		put(win_NUMBER, 0x006C)
		put(win_NUMBER_HIGH, int(y))
		put(win_EMIT_FLAGS, 0x0030)
		put(win_EMIT_RECORD, win_BEHAVIOUR_ARROW & 0xFFFF)
		put(win_EMIT_RECORD + 2, win_BEHAVIOUR_ARROW >> 16)
		SpriteSystem.run(h, 0x809032)
		if stopped():
			return


## 8D:9C9E: the controller edit's draw: the records' layout, the multiplication rows (8C:B3B2), the panels (8C:BA0E),
## the map queued (8C:B397); the title box and its title, the configuration's name box, the hint box and its hint,
## then the configuration's name (8D:9E06).
func controls_draw() -> void:
	if r.refused(0x8D9C9E):
		return
	r.status_nmis = 0
	for field in win_CONTROLS_LAYOUT:
		put(int(field[0]), int(field[1]))
	h.mode_fill_multiplication_rows(win_DATA_BANK)   # 8C:B3B2
	if stopped():
		return
	for panel in win_CONTROLS_PANELS:
		NameScreen.new(h).draw_panel(win_DATA_BANK, int(panel[0]), int(panel[1]), int(panel[2]), int(panel[3]))
		if stopped():
			return
	h.hud_upload_map()                      # 8C:B397
	if not open_box(win_CONTROLS_BOXES[0]):
		return
	if not draw_text(win_TITLE_RECORD, win_CONTROLS_TITLE):
		return
	for k in range(1, 3):
		if not open_box(win_CONTROLS_BOXES[k]):
			return
	if not draw_text(win_CONTROLS_HINT_RECORD, win_CONTROLS_HINT):
		return
	controls_name(0, true)                  # 8D:9E06


## 8D:9E06: the configuration's name box cleared (8C:B2F2), then the name of the configuration ($0B21) drawn; in
## the blanked draw (`drawing`) the draw's NMI point follows.
func controls_name(caller_value: int, drawing := false) -> void:
	h.text_window_fill(win_CONTROLS_NAME_RECORD, caller_value, 0x8D9E0D)   # 8C:B2F2
	if stopped():
		return
	var text := rom16(win_CONTROLS_NAMES + word(win_CONTROLS))
	if drawing:
		draw_text(win_CONTROLS_NAME_RECORD, (0xC5 << 16) | text)
		return
	put(win_TEXT_POINTER + 2, 0x00C5)
	put(win_TEXT_POINTER, text)
	h.text_run(win_CONTROLS_NAME_RECORD)    # 8C:A198


## 8D:9E23: the controller edit's loop: its sprite colours (90:CFDB, slot 10); then a frame at a time the pad's
## picture (8D:9E8A), the sound mode's sprite (8D:9F23), the back sprite (8D:9F06), 80:8FED and the frame (8C:BA02),
## then the buttons pressed (each set taken out of $0104): a direction switches the configuration (bit 1 of $0B21),
## the buttons the control code reads by it (8D:9EEC) and its name (8D:9E06); SELECT switches the sound mode (bit 0
## of the battery-backed $30:6000) and sends it to the sound driver (8C:84F1, command $16 with the mode's
## parameter); Y or START leave (true).
func controls_loop() -> bool:
	if r.refused(0x8D9E23):
		return false
	r.load_palette(0xA990, 0x000A)          # 90:CFDB
	if stopped():
		return false
	while true:
		controls_pad_picture()              # 8D:9E8A
		if stopped():
			return false
		controls_sound_mode_sprite()        # 8D:9F23
		if stopped():
			return false
		emit_sprite(win_LEAVE_SPRITE, 0x00C2, 0x000E, 0x003A)   # 8D:9F06
		if stopped():
			return false
		h.interrupt_point("ring_overrun", 0)   # a frame whose work overran takes its NMI here (the clock decides)
		if stopped():
			return false
		Small.run(h, 0x808FED)
		if stopped():
			return false
		r.status_frame()                    # 8C:BA02
		if stopped():
			return false
		if take_pressed(win_BUTTON_DIRECTIONS):
			put(win_CONTROLS, word(win_CONTROLS) ^ 0x0002)
			controls_masks()                # 8D:9EEC
			controls_name(word(win_RUN_MASK), false)   # 8D:9E06
			if stopped():
				return false
			continue
		if take_pressed(win_BUTTON_SELECT):
			var mode: int = h.rd16(win_SOUND_MODE) ^ 0x0001
			h.wr8(win_SOUND_MODE, mode & 0xFF)
			h.wr8(win_SOUND_MODE + 1, mode >> 8)
			var parameter: int = h.rd8(win_SOUND_MODE_COMMANDS + mode) & 0x00FF
			if Sound.sender(h, 0x8C84F1, win_SOUND_MODE_COMMAND, parameter, false).is_empty() and not stopped():
				r.ring_stop("8D:9E7B (the sound mode's command) failed")
			if stopped():
				return false
			continue
		if take_pressed(win_BUTTON_LEAVE):
			return true
	return false


## TRB $0104: whether any of `buttons` was pressed; they are taken out of the pressed buttons.
func take_pressed(buttons: int) -> bool:
	var pressed := word(win_PRESSED)
	put(win_PRESSED, pressed & ~buttons & 0xFFFF)
	return (pressed & buttons) != 0


## 8D:9EEC: the buttons of the special action ($0B25) and of running ($0B23) by the configuration.
func controls_masks() -> void:
	put(win_SPECIAL_MASK, rom16(win_CONTROLS_SPECIAL + word(win_CONTROLS)))
	put(win_RUN_MASK, rom16(win_CONTROLS_RUN + word(win_CONTROLS)))


## 8D:9E8A: the pad (x $7C, y $40, flags $3A), then the configuration's routine (8D:9EAD) draws its buttons there.
func controls_pad_picture() -> void:
	emit_sprite(win_CONTROLS_PAD, 0x007C, 0x0040, 0x003A)
	if stopped():
		return
	var arm := rom16(win_CONTROLS_ARMS + word(win_CONTROLS))
	if not win_CONTROLS_PICTURES.has(arm):
		r.ring_stop("8D:9EAA (the pad picture 8D:%04X) is not brought back" % arm)
		return
	emit_sprite(int(win_CONTROLS_PICTURES[arm]), 0x007C, 0x0040, 0x003A)


## 8D:9F23: the sound mode's sprite (x $EA, y $88, flags $3A; dp $12 keeps the mode bit).
func controls_sound_mode_sprite() -> void:
	var mode: int = h.rd16(win_SOUND_MODE) & 0x0001
	put(win_SCRATCH, mode)
	var at: int = win_SOUND_MODE_SPRITES + 3 * mode
	put(win_EMIT_RECORD, rom16(at))
	put(win_EMIT_RECORD + 1, rom16(at + 1))
	put(win_EMIT_FLAGS, 0x003A)
	put(win_NUMBER, 0x00EA)
	put(win_NUMBER_HIGH, 0x0088)
	SpriteSystem.run(h, 0x809032)


## a fixed sprite (80:9032): its record, x, y and flags
func emit_sprite(record: int, x: int, y: int, flags: int) -> void:
	put(win_EMIT_RECORD, record & 0xFFFF)
	put(win_EMIT_RECORD + 2, record >> 16)
	put(win_NUMBER, x)
	put(win_NUMBER_HIGH, y)
	put(win_EMIT_FLAGS, flags)
	SpriteSystem.run(h, 0x809032)


## 8D:9A71: the window design screen's draw: the pattern's tile queued for VRAM (80:8650 from C4:[$0B15]), the
## frame's colours and tiles (8C:AFDD by $0B17), the records' layout, the multiplication rows (8C:B3B2), the panels
## (8C:BA0E), the sample box's inside (8C:B3C3) queued with the map (8C:B397) and its frame (8C:B42F); the title box
## and its title, the hint box and its hint.
func design_draw() -> void:
	if r.refused(0x8D9A71):
		return
	r.status_nmis = 0
	pattern_load()                          # 80:8650
	if stopped():
		return
	frame_load()                            # 8C:AFDD
	if stopped():
		return
	for field in win_DESIGN_LAYOUT:
		put(int(field[0]), int(field[1]))
	h.mode_fill_multiplication_rows(win_DATA_BANK)   # 8C:B3B2
	if stopped():
		return
	for panel in win_DESIGN_PANELS:
		NameScreen.new(h).draw_panel(win_DATA_BANK, int(panel[0]), int(panel[1]), int(panel[2]), int(panel[3]))
		if stopped():
			return
	h.hud_fill_map_rect(int(win_DESIGN_SAMPLE[0]), int(win_DESIGN_SAMPLE[1]), int(win_DESIGN_SAMPLE[2]),
			int(win_DESIGN_SAMPLE[3]), win_DESIGN_SAMPLE_TILE, win_DATA_BANK)   # 8C:B3C3
	if stopped():
		return
	h.hud_upload_map()                      # 8C:B397
	if stopped():
		return
	sample_frame()                          # 8C:B42F
	if stopped():
		return
	if not open_box(win_DESIGN_BOXES[0]):
		return
	if not draw_text(win_TITLE_RECORD, win_DESIGN_TITLE):
		return
	if not open_box(win_DESIGN_BOXES[1]):
		return
	draw_text(win_DESIGN_HINT_RECORD, win_DESIGN_HINT)


## 80:8650 from 8D:9A71 / 8D:9C19: the pattern's 16-byte tile (bank $C4 at $0B15) to its VRAM word.
func pattern_load() -> void:
	h.mode_queue_vram(0xC40000 | word(win_WINDOW_PATTERN), win_PATTERN_VRAM, win_PATTERN_BYTES)


## 8C:AFDD: the frame's colours (4 from colour 4) and its tiles ($A0 bytes to $0B80, the next $10 to $1F40), by the
## frame $0B17.
func frame_load() -> void:
	h.mode_upload_colours(win_DATA_BANK, 0xC40000 | rom16(win_FRAME_COLOURS + word(win_WINDOW_FRAME)), 0x0004, 0x0008)
	if stopped():
		return
	h.mode_queue_vram(0xC40000 | rom16(win_FRAME_TILES + word(win_WINDOW_FRAME)), 0x0B80, 0x00A0)
	if stopped():
		return
	h.mode_queue_vram(0xC40000 | ((rom16(win_FRAME_TILES + word(win_WINDOW_FRAME)) + 0x0060) & 0xFFFF), 0x1F40,
			0x0010)


## 8C:B42F: a box's frame around the rectangle dp $02..$08 (x, y, width, height) built through the WRAM data port
## and queued for VRAM (the jungle's bordered window draws the same frame: jungle.gd, its tile words from the
## routine's own operands).
func sample_frame() -> void:
	var width: int = word(0x06)
	var height: int = word(0x08)
	h.port_store(0x802182, rom16(0x8CB430), 2, 0x8CB42F)
	h.port_store(0x802181, rom16(0x8CB436), 2, 0x8CB42F)
	var middle: int = ((width >> 1) - 2) & 0xFFFF
	Jungle.tile(h, 0x8CB43B)
	Jungle.tile(h, 0x8CB449)
	if middle != 1:
		Jungle.tile(h, 0x8CB462, middle if middle != 0 else 0x10000)
	if width & 1 == 0:
		Jungle.tile(h, 0x8CB47A)
		Jungle.tile(h, 0x8CB48F)
	if middle >= 1 and middle < 0x8000:
		Jungle.tile(h, 0x8CB4A8, middle)
	Jungle.tile(h, 0x8CB4B9)
	Jungle.tile(h, 0x8CB4C7)
	Jungle.tile(h, 0x8CB4D5)
	var sides: int = (height - 2) & 0xFFFF
	if sides != 0:
		Jungle.tile(h, 0x8CB4EA, sides)
	Jungle.tile(h, 0x8CB4FB)
	Jungle.tile(h, 0x8CB509)
	if sides != 0:
		Jungle.tile(h, 0x8CB51E, sides)
	Jungle.tile(h, 0x8CB52F)
	Jungle.tile(h, 0x8CB53D)
	Jungle.tile(h, 0x8CB54B)
	if middle >= 1 and middle < 0x8000:
		Jungle.tile(h, 0x8CB564, middle)
	if width & 1 == 0:
		Jungle.tile(h, 0x8CB57E)
		Jungle.tile(h, 0x8CB593)
	if middle >= 1 and middle < 0x8000:
		Jungle.tile(h, 0x8CB5AC, middle)
	Jungle.tile(h, 0x8CB5BF)
	Jungle.tile(h, 0x8CB5CD)
	var product: int = h.text_multiply(((word(0x04) - 1) & 0xFFFF) | 0x2000)
	h.text_put(0x2E, h.text_sum([(word(0x02) - 1) & 0xFFFF, product, 0x0800]))
	h.text_put(0x26, rom16(0x8CB5F1))
	h.text_put(0x28, 0x007F)
	h.text_put(0x12, (width + 2) << 1)
	h.text_vram_transfer(word(0x12))
	var sum: int = word(0x12) + word(0x26)
	h.text_put(0x26, sum)
	h.text_put(0x2E, word(0x2E) + 0x20 + (1 if sum > 0xFFFF else 0))
	h.text_put(0x12, height << 1)
	Jungle.queue_stride(h, word(0x12), 0x81)
	sum = word(0x12) + word(0x26)
	h.text_put(0x26, sum)
	h.text_put(0x2E, width + 1 + word(0x2E) + (1 if sum > 0xFFFF else 0))
	Jungle.queue_stride(h, word(0x12), 0x81)
	h.text_put(0x26, word(0x12) + word(0x26))
	product = h.text_multiply(((word(0x04) + height) & 0xFFFF) | 0x2000)
	h.text_put(0x2E, h.text_sum([(word(0x02) - 1) & 0xFFFF, product, 0x0800]))
	h.text_vram_transfer((width + 2) << 1)


## 8D:9BBB: the window design's loop: its sprite colours (90:CFDB, slot 10), the pad's auto-repeat delays ($0F, $05);
## then a frame at a time its sprites (8D:9C64), 80:8FED and the frame (8C:BA02) until a button passes the
## auto-repeat (80:8838 over $5F00): Left / Right step the pattern ($0B15, $10 a step, wrapping) and queue its tile,
## Up / Down step the frame ($0B17, 2 a step, wrapping) and load it (8C:AFDD); Y or START draw the sprites once more
## and leave (true).
func design_loop() -> bool:
	if r.refused(0x8D9BBB):
		return false
	r.load_palette(0xA990, 0x000A)          # 90:CFDB
	if stopped():
		return false
	put(win_REPEAT_FIRST, 0x000F)
	put(win_REPEAT_NEXT, 0x0005)
	while true:
		design_sprites()                    # 8D:9C64
		if stopped():
			return false
		h.interrupt_point("ring_overrun", 0)   # a frame whose work overran takes its NMI here (the clock decides)
		if stopped():
			return false
		Small.run(h, 0x808FED)
		if stopped():
			return false
		r.status_frame()                    # 8C:BA02
		if stopped():
			return false
		var buttons: int = NameScreen.new(h).auto_repeat(word(win_PRESSED) & 0x5F00)   # 80:8838
		if buttons == 0:
			continue
		if buttons & (win_BUTTON_LEFT | win_BUTTON_RIGHT):
			var pattern := word(win_WINDOW_PATTERN)
			if buttons & win_BUTTON_LEFT:
				pattern = win_PATTERN_LAST if pattern == win_PATTERN_FIRST else pattern - win_PATTERN_STEP
			else:
				pattern = win_PATTERN_FIRST if pattern == win_PATTERN_LAST else pattern + win_PATTERN_STEP
			put(win_WINDOW_PATTERN, pattern & 0xFFFF)
			pattern_load()                  # 80:8650
		elif buttons & (win_BUTTON_UP | win_BUTTON_DOWN):
			var frame := word(win_WINDOW_FRAME)
			if buttons & win_BUTTON_UP:
				frame = frame - win_FRAME_STEP
				if frame < 0:
					frame = win_FRAME_LAST
			else:
				frame = frame + win_FRAME_STEP
				if frame == win_FRAME_LAST + win_FRAME_STEP:
					frame = 0
			put(win_WINDOW_FRAME, frame & 0xFFFF)
			frame_load()                    # 8C:AFDD
		elif buttons & win_BUTTON_LEAVE:
			design_sprites()                # 8D:9C64
			return not stopped()
		if stopped():
			return false
	return false


## 8D:9C64: the window design's two sprites (80:9032, flags $3A).
func design_sprites() -> void:
	for sprite in win_DESIGN_SPRITES:
		emit_sprite(int(sprite[0]), int(sprite[1]), int(sprite[2]), 0x003A)
		if stopped():
			return


## fixed sprites (80:9032), each [sprite record, x, y] with flags $38
func emit_sprites(sprites: Array) -> void:
	for sprite in sprites:
		put(win_EMIT_RECORD, int(sprite[0]) & 0xFFFF)
		put(win_EMIT_RECORD + 2, int(sprite[0]) >> 16)
		put(win_EMIT_FLAGS, 0x0038)
		put(win_NUMBER, int(sprite[1]))
		put(win_NUMBER_HIGH, int(sprite[2]))
		SpriteSystem.run(h, 0x809032)
		if stopped():
			return


## A text run (8C:A198) whose frame's NMI, when the frame overran, comes at the entry of glyph `at` (a CPU-time race
## of the original, measured: the weapon-skill hint drawn after the frame wait and the box's fill reaches its 12th
## glyph when the frame ends). The text host's glyph points ("step", 0 at a glyph's entry) are counted by a hooks
## wrapper that turns the at-th into the ring's overrun point (the clock decides; the native guess: due).
func text_run_with_nmi(rec: int, at: int) -> void:
	var inner = h.hooks
	h.hooks = GlyphNmi.new(inner, at)
	h.text_run(rec)
	h.hooks = inner


class GlyphNmi:
	var inner
	var at := 0
	var glyphs := 0

	func _init(hooks, glyph: int) -> void:
		inner = hooks
		at = glyph

	func interrupt_point(host, where: String, k: int) -> void:
		if where == "step" and k == 0:
			glyphs += 1
			if glyphs == at and inner != null and inner.has_method("interrupt_point"):
				inner.interrupt_point(host, "ring_overrun", 1)
		if inner != null and inner.has_method("interrupt_point"):
			inner.interrupt_point(host, where, k)
