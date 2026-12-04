## ring.gd — the ring menu (mission port-146) as readable logic over the mode host (`h`, a chain/mode_host.gd):
## the pass loop's ring arms (8E:E4E1 for the boy, 8E:E500 for the dog) open the character's ring of commands
## between two frame-logic passes, and play goes on with the next pass once the ring is closed.
##   8E:A091  the ring's gate: not while the screen is blanked or dimmer than brightness 8, nor while the ring is
##            locked ($05A9 bit 0); the text record opens (8C:C906), the ring runs (8E:A0B3), the record closes
##            (8C:C920)
##   8E:A0B3  the ring: the item counts and spell lists are gathered (8E:99D2, 8E:9B6F, 8E:9B3A), the sprite
##            palettes reset (90:CCD8), the rings' entries rebuilt (8E:9A86, mode_blocks.gd), the screen dimmed
##            (90:D013); the ring of the character's last ring position is shown around the character: its icon
##            objects (8E:AEBC), the opening spin (8E:B0CF), the title box (8C:B051); then the ring's handler runs
##            (8E:9944 by ring: 8E:A3EB) until the ring is left; the closing spin (8E:B1DA), the zone's colours
##            back (90:D043), the sprite palettes back (90:CC8C), the title box closed (8C:B1AC)
##   8E:A3EB  the ring's handler: per entry the frame (8E:AE85), the title box cleared (8C:B2F2) and the entry's
##            name drawn (8C:A198), then the input wait (8E:ADBC): Right spins the ring (8E:AF1E), Y leaves it
##   8E:AE85  one ring frame: the map's camera and scroll (90:987B), the centre sprite (8E:B520), the icons around
##            the ring (8E:B33D), the sprite pass (80:96BA, 8F:C5B3, 80:96BA, 80:8FED), the frame wait (80:858C)
## Game state keeps the original's WRAM layout (the cells by address, named below); tables (the rings, the icon
## records, the sine table, the colour records) are read from the gated ROM image at their addresses. Arms no
## recorded ring runs stop by name. The frame wait is the pass host's interrupt point "wait" (the runner takes the
## frame's NMI there) followed by 80:8F84 (the sprite free lists, mode_blocks.gd).
extends RefCounted

const SpriteSystem = preload("res://engine/sprites/system.gd")
const MapSystem = preload("res://engine/mappass/system.gd")
const Small = preload("res://engine/pass/small.gd")
const Sound = preload("res://engine/objpass/sound.gd")
const NameScreen = preload("res://engine/chain/name_screen.gd")
const Windows = preload("res://engine/ring/windows.gd")
const Skeleton = preload("res://engine/pass/skeleton.gd")

var h                                   # the mode host
var text_drawn := false                 # a title text was drawn this frame (its NMI comes inside the next frame)
var ended := false                      # an entry's command ended the ring (8E:92AE returns from the ring's level)
var ring_position := 0                  # the ring position the ring's level keeps (8E:A116 PHY)
var level_stack := ring_LEVEL_STACK      # the caller's stack below the ring position (shop: inside the VM fetch)
var status_nmis := 0                    # the status draw's text calls (its native-clock NMI guess)

func _init(host) -> void:
	h = host

# ---- WRAM cells (bank $7E offsets)
const ring_STATE := 0x05A9              # bit 0: rings locked; bits 1 / 2: the boy's / the dog's ring asked for; bit 15: open
const ring_STATE_LOCKED := 0x0001
const ring_STATE_OPEN := 0x8000
const ring_OWNER := 0x05A7              # the character whose ring is open (its object handle)
const ring_FLAGS := 0x05AB              # the open ring's kind flags (from the ring's flag table)
const ring_LIST := 0x95                 # dp: the open ring's entry list (count, cursor, entries)
const ring_TABLE := 0x97                # dp: the character's ring table (long pointer: count, ring ids)
const ring_LIST_COUNT := 0x00
const ring_LIST_CURSOR := 0x02
const ring_LIST_ENTRIES := 0x04
const ring_TAKEN_WEAPON := 0x2441       # the weapon taken from the weapon ring (for play)
const ring_SELECTED := 0x0BFB           # the marked entry ($FFFF: none)
const ring_CENTRE_X := 0x0615
const ring_CENTRE_Y := 0x0617
const ring_RADIUS := 0x0619
const ring_ANGLE := 0x061B              # the ring's turn (a byte angle: 256 per turn)
const ring_TARGET := 0x061D             # the turn a spin goes to
const ring_SHIFT_X := 0x0BFD            # the icons' screen offset
const ring_SHIFT_Y := 0x0BFF
const ring_FOCUS := 0x143C              # the character the camera keeps while the ring is open
const ring_SAVED_STACK := 0x0B1F        # the stack pointer of the ring's level
const ring_DEPTH := 0x034B              # nested ring levels
## the stack pointer the ring's level keeps: the pass loop's ($1FFC between passes) less the arm's and the gate's
## return addresses and the ring position the ring pushes (8E:A116 PHY / TSC)
const ring_LEVEL_STACK := 0x1FFC - 3 - 3 - 2
const ring_OTHER_CHARACTER := 0x01BE    # the boy's handle XOR the dog's
const ring_POSITION := 0x90             # a character's last ring position (+ the object handle)
const ring_CHARACTER_X := 0x1A          # a character's position (+ the object handle)
const ring_CHARACTER_Y := 0x1C
const ring_BOY := 0x4E89
const ring_DOG := 0x4F37
const ring_BOY_TABLE := 0x998C          # the boy's ring table in bank $8E (the pass loop's arm points dp $97 at it)
const ring_DOG_TABLE := 0x9998
const ring_TABLE_BANK := 0x8E
const ring_FRAME := 0x0100              # the frame counter (the NMI steps it)
const ring_PRESSED := 0x0104            # the buttons pressed since the last read (cleared by 80:8597)
const ring_SCREEN := 0x0106             # the screen register's shadow (bit 7 blank, low bits brightness)
const ring_TEXT_STATE := 0x0B2B         # the text record: bit 15 open, low bits a pending run
const ring_TEXT_PENDING := 0x7FFF
const ring_TITLE_RECORD := 0x034D       # the ring's title box (a text record)
const ring_SIDE_RECORD := 0x03DD        # the second box of the rings with flag bit 0
const ring_CAMERA_X := 0x59             # dp: the camera
const ring_CAMERA_Y := 0x5B
const ring_ICONS := 0x06A3              # the first icon object (16 bytes each)
const ring_ICON_STEP := 0x10
const ring_OBJECT_ATTRIBUTE := 0x0C
const ring_OBJECT_SPRITE := 0x06
const ring_OBJECT_RESTART := 0x03
const ring_OBJECT_DURATION := 0x05
const ring_OBJECT_TICKS := 0x0E
const ring_PALETTE_SLOTS := 0x128A      # the three sprite palette slots (a colour record each, 0: free)
const ring_FIELD_SCRIPTS := [0x0DED, 0x0DDD]   # the field's object runners (rings with flag bit 0)
const ring_CHARACTERS_FIRST := 0x3DE5   # the character objects ($8E bytes each) up to the boy
const ring_CHARACTER_STEP := 0x008E
const ring_ICON_COUNT := 0x32           # dp: icons left / the icon's index
const ring_ICON_TOTAL := 0x0A           # dp: the ring's entry count
const ring_ICON_OBJECT := 0x0E          # dp: the icon's object
const ring_EMIT_X := 0x02               # dp: the emit position, flags and record (80:9032)
const ring_EMIT_Y := 0x04
const ring_EMIT_FLAGS := 0x06
const ring_EMIT_RECORD := 0x26
const ring_SCRATCH := 0x12              # dp scratch words
const ring_SCRATCH2 := 0x14
const ring_TEXT_POINTER := 0x22         # dp: the text stream (long)
const ring_UPLOAD_SOURCE := 0x26        # dp: an upload's source (long) and target colour
const ring_UPLOAD_COLOUR := 0x2E
const ring_COUNTER := 0x42              # dp
const ring_ACTOR := 0x4C                # dp: the acting character
const ring_MAP_EDIT_X := 0xC5           # dp: the map pass's edit offsets
const ring_MAP_EDIT_Y := 0xC7

# ---- ROM tables (bank:address of the original's long operands)
const ring_FLAG_TABLE := 0x8E9968       # per ring id: the ring's kind flags
const ring_LIST_TABLE := 0x8E9920       # per ring id: the ring's entry list
const ring_HANDLER_TABLE := 0x8E9944    # per ring id: the ring's handler (bank $8E)
const ring_ENTRY_RECORDS := 0x8E8000    # per entry id: the entry's record
const ring_RECORD_TEXT := 0x8E0000      # record +0: the entry's name (bank $C5)
const ring_RECORD_SCRIPT := 0x8E0002    # record +2: the icon's script record
const ring_RECORD_PALETTE := 0x8E0004   # record +4: the icon's colour record
const ring_NAME_BANK := 0x00C5
const ring_RECORD_COMMAND := 0x8E0006   # record +6: the entry's command (a weapon ring: the weapon's item kind)
const ring_COMMAND_TABLE := 0x8EA444    # per command: the routine (bank $8E) B on the entry runs
const ring_ITEM_STATS := 0xC40000       # per item: its attack (by the item index 0xC43EB4)
const ring_NO_WEAPON := 0x001A          # the weapon ring's entry without a weapon
const ring_WEAPON_IN_HAND := 0x0ABA     # the boy's weapon kind
const ring_TITLE_LAYOUT := 0x035F       # the title box's text layout bits (bit 5: the numbers' line)
const ring_NUMBER_TEXT := 0x2FF4        # the text buffer the numbers are written to (bank $7E)
const ring_ARROW_CHARACTER := 0x005E    # the arrow between the two numbers (and the end after it)
const ring_BCD := 0x06                  # dp: twelve BCD digits (80:B2B9)
const ring_BCD_LOW := 0x80B370          # per bit: its power of two in BCD, the low, middle and high words
const ring_BCD_MIDDLE := 0x80B330
const ring_BCD_HIGH := 0x80B310
## the status screen's text record fields, in the order 8D:9F56 sets them: [cell, value]
const ring_STATUS_LAYOUT_A := [[0x04A3, 0], [0x04A5, 7], [0x049D, 4], [0x049F, 1], [0x04A1, 1], [0x0357, 0],
		[0x0359, 0], [0x0351, 4], [0x0353, 1], [0x0355, 0xFFFE], [0x03AF, 0], [0x03B1, 3], [0x03A9, 4], [0x03AB, 1],
		[0x03AD, 4], [0x0413, 0], [0x0415, 0], [0x040D, 4], [0x040F, 1], [0x0411, 0xFFFE]]
const ring_STATUS_LAYOUT_B := [[0x04AF, 2], [0x04AD, 1], [0x04B5, 0x14], [0x04B7, 3], [0x04B9, 0x18], [0x04BD, 0],
		[0x04C1, 0], [0x04BF, 0x1F64], [0x04C3, 1]]
const ring_STATUS_LAYOUT_C := [[0x0363, 2], [0x0361, 5], [0x0369, 0x0C], [0x036B, 0x0D], [0x036D, 0x68],
		[0x0371, 0], [0x0375, 0], [0x0373, 0x1F64], [0x0377, 1]]
const ring_STATUS_FOOT_RECORD := 0x0499 # the status screen's foot box
const ring_STATUS_LEFT_RECORD := 0x03A5  # the status screen's left column box (the weapon and the worn pieces)
const ring_STATUS_RIGHT_RECORD := 0x0409 # its right column box (the stats)
const ring_STATUS_LAYOUT_D := [[0x03BB, 0x12], [0x03B9, 5], [0x03C1, 0x0C], [0x03C3, 9], [0x03C5, 0x48],
		[0x03C9, 0], [0x03CD, 0], [0x03CB, 0x1F64], [0x03CF, 1]]
const ring_STATUS_LAYOUT_E := [[0x041F, 2], [0x041D, 0x12], [0x0425, 0x0C], [0x0427, 7], [0x0429, 0x38],
		[0x042D, 0], [0x0431, 0], [0x042F, 0x1F64], [0x0433, 1]]
const ring_RECORD_PEN_X := 0x00         # a text record's fields (pass/text_hosts.gd)
const ring_RECORD_PEN_Y := 0x02
const ring_RECORD_LETTER_GAP := 0x06
const ring_RECORD_LEFT := 0x0A
const ring_RECORD_TOP := 0x0C
const ring_RECORD_FLAGS := 0x12
const ring_RECORD_RIGHT := 0x0020       # flags: right-aligned lines
const ring_RECORD_WIDE := 0x0400        # flags: the status screen's layout bit
const ring_NAME_TEXT := 0x2210          # the boy's name (bank $7E)
const ring_STATUS_POSSESSIVE := 0xC52135   # "s Status" after the name
const ring_STATUS_TITLES := [0xC52324, 0xC52147, 0xC5214D, 0xC52152]   # the title box's row titles
const ring_STATUS_COUNTERS := [0x0AC6, 0x0AC9, 0x0ACC, 0x0ACF]           # four 24-bit counters
const ring_CHARACTER_HEALTH := 0x2A     # a character's health (+ the object handle)
const ring_CHARACTER_STATS := 0x60      # a character's stats record (+ the object handle)
const ring_STATS_MAX_HEALTH := 0x0F     # stats record fields
const ring_STATS_SECOND := 0x2A
const ring_STATS_EXPERIENCE := 0x23     # 32 bits
## the character codes the draw compares and writes, read from the draw's own immediate operands at run time
const ring_POSSESSIVE_LOWER_S := 0x8DA110   # 8D:A10F CMP #: the name's last letter (and the end after it)
const ring_POSSESSIVE_UPPER_S := 0x8DA115   # 8D:A114 CMP #
const ring_SLASH_OPERAND := 0x8DA26C        # 8D:A26B LDA #: between health and its maximum (and the end after it)
const ring_DASH_OPERANDS := [0x8DA35A, 0x8DA37B]   # 8D:A359 / 8D:A37A LDA #: the bars' ends
const ring_LEVEL := 0x0A50
const ring_EXPERIENCE := 0x0A49         # 32 bits
const ring_NEXT_LEVEL := 0x7E4F1D       # the next level's threshold (32 bits)
const ring_STATUS_BAR := 0x8DA4FF       # the bars' text
const ring_STATUS_WORN := [0x0ABA, 0x0AC0, 0x0AC2, 0x0AC4]   # the weapon in hand, the three worn pieces
const ring_ITEM_NAMES_LONG := 0xC40002  # per item record: its name (bank $C5)
const ring_STATUS_STAT_TITLES := [0xC52157, 0xC52169, 0xC5217C, 0xC52170, 0xC5215F]
const ring_STATUS_STATS := [0x0A3F, 0x0A41, 0x0A43, 0x0A45, 0x0A47]
## The dog's status screen (8E:9325: 8D:A7B9 draws it, 8D:AD91 runs it): the boy's shape with the dog's cells and
## the dog's own operand sites; the left column holds the dog's worn piece ($0ABE) and its attack level ($0B08,
## with the hundredths of its progress $0B07 after a colon) instead of the weapon and the boy's three worn pieces.
const ring_DOG_STATUS := 0x9325          # the dog's first entry's command (bank $8E)
const ring_DOG_NAME_TEXT := 0x2234      # the dog's name (bank $7E)
const ring_DOG_POSSESSIVE_LOWER_S := 0x8DA967   # 8D:A966 CMP #
const ring_DOG_POSSESSIVE_UPPER_S := 0x8DA96C   # 8D:A96B CMP #
const ring_DOG_SLASH_OPERAND := 0x8DAAC3        # 8D:AAC2 LDA #
const ring_DOG_DASH_OPERANDS := [0x8DABB1, 0x8DABD2]   # 8D:ABB0 / 8D:ABD1 LDA #
const ring_DOG_LEVEL := 0x0A9A
const ring_DOG_EXPERIENCE := 0x0A93     # 32 bits
const ring_DOG_NEXT_LEVEL := 0x7E4FCB   # the dog's next level's threshold (32 bits)
const ring_DOG_STATUS_BAR := 0x8DAD81   # the bars' text
const ring_DOG_WORN := 0x0ABE           # the dog's worn piece
const ring_DOG_ATTACK_TITLE := 0xC52188 # the attack level's title (bank $C5)
const ring_DOG_ATTACK_LEVEL := 0x0B08   # the dog's attack level (low byte)
const ring_DOG_ATTACK_PROGRESS := 0x0B07   # its progress to the next (low byte, of 256)
const ring_DOG_COLON_OPERAND := 0x8DAC20   # 8D:AC1F LDA #: between the level and its hundredths
const ring_DOG_PERCENT_SITE := 0x8DAC34    # 8D:AC34 STA $4202: the progress times 100 into the multiplier
const ring_DOG_STATUS_STATS := [0x0A89, 0x0A8B, 0x0A8D, 0x0A8F, 0x0A91]
const ring_DOG_STATUS_COLOURS := [[0xAAB0, 0x0A], [0xAAD0, 0x08], [0xC3B0, 0x04], [0xA990, 0x06]]
const ring_DOG_ICON := 0x06C3           # the dog's worn piece's icon object
const ring_STATUS_NMI_SPACING := 4
const ring_LEAVE_LAST := 2              # an NMI point that leaves the last in-work frame to a later point      # the native clock's guess: text calls per in-draw NMI
const ring_STATUS_SCREEN := 0x92AE       # the first entry's command: the status screen (bank $8E)
const ring_WEAPON_SKILLS := 0x939C       # the weapon-skill window's command (bank $8E)
const ring_BEHAVIOUR := 0x9450           # the behaviour window's command
const ring_WINDOW_DESIGN := 0x9534       # the window design screen's command
const ring_TARGET_CHOICE := 0x917A       # the target choice's command
const ring_CONTROLLER_EDIT := 0x94C2     # the controller edit's command
const ring_LAST_TARGET := 0x05AF         # the character's last chosen target
const ring_BOY_TARGET := 0x1451          # the boy's target and its definition ($1453)
const ring_TARGET_CURSOR := 0x087A       # the target cursor's object
const ring_TARGET_CURSOR_SCRIPT := 0x5D72
const ring_COLOUR_LOCK := 0x1280
const ring_DISPLAY_FLAGS := 0x0F86
const ring_ENTITY_FIRST := 0x3DDF        # the first entity of the entity list
const ring_ENTITY_NEXT := 0x5E           # an entity's next in the list
const ring_ENTITY_X := 0x1A              # an entity's position
const ring_ENTITY_Y := 0x1C
const ring_ENTITY_FLAGS := 0x10
const ring_ENTITY_DOWN := 0x2A
const ring_ENTITY_CURSOR_X := 0x42       # an entity's cursor offsets
const ring_ENTITY_CURSOR_Y := 0x44
const ring_ENTITY_DEFINITION := 0x60     # an entity's definition (bank $8E)
const ring_DEFINITIONS := 0x8E0000       # the definitions (+0: the name stream, long; +7: flags), by bus (low ones in WRAM)
const ring_WEAPON_PAGES := 0xC50042      # per weapon kind: its class's page in the weapon-skill window
const ring_TARGET_MODE := 0x05AD         # the target choice's mode bits
const ring_TARGET_LIST := 0x0B71         # the target choice's list (bank $7E)
const ring_SCREEN_TARGET := 0x0B83      # the brightness the screen goes to (bit 15: a step a frame)
const ring_STATUS_COLOURS := [[0xAAB0, 0x0A], [0xAAD0, 0x08], [0xAA90, 0x02], [0xC3B0, 0x04], [0xA990, 0x06]]
## the five stat bars: [object, x, length] (y $78, attribute $0A, script record $5D1E), by the stats $0A3F..
const ring_STATUS_BARS := [[0x0D65, 0x008D, 0x00FF], [0x0D7D, 0x0098, 0x00C7], [0x0DC5, 0x00A3, 0x0063],
		[0x0DAD, 0x00AE, 0x0064], [0x0D95, 0x00B9, 0x0064]]
const ring_BAR_X := 0x16
const ring_BAR_Y := 0x14
const ring_BAR_LENGTH := 0x12
const ring_BAR_VALUE := 0x10
const ring_BAR_SCRIPT := 0x5D1E
const ring_STATUS_ICON := 0x06A3         # the weapon in hand's icon object
const ring_STATUS_CURSOR := 0x06E3       # the screen's cursor object
const ring_STATUS_CURSOR_SCRIPT := 0x5D22
const ring_ITEM_ENTRY := 0xC4001E        # per item record: its ring entry
const ring_STATUS_FRAME_SPRITE := 0xCD4747
const ring_BUTTON_Y := 0x4000
const ring_BUTTON_START := 0x1000
const ring_BUTTON_R := 0x0010
const ring_LAYER_SHADOWS := [[0x0F82, 0x212C], [0x0F83, 0x212D], [0x0F84, 0x2131], [0x0F85, 0x2130]]
const ring_VIEW_X := 0xBF                # dp: the view's top-left
const ring_VIEW_Y := 0xC1
const ring_RELOAD_NMIS := 64            # NMI points at the reload's end (each takes an NMI only when due)
const ring_FADE_LEVEL := 0x0B7F         # the fade's brightness step
const ring_NMI_HOOK := 0x0128           # the NMI's hook (long, 80:857F puts the plain return back)
const ring_NMI_HOOK_HIGH := 0x0129
const ring_FRAME_WORK := 0x72           # dp: the frame's work flag
const ring_DATA_BANK := 0x80            # the data bank the status screen runs on
const ring_VRAM_QUEUE_END := 0x013D     # the VRAM request queue's end (8-byte requests, a $200-byte ring)
const ring_VRAM_REQUEST := 0x0008
const ring_MARK_RECORDS := 0xC500DB     # per mark: its sprite record (long)
const ring_MARK_FLAGS := 0x8EB506       # per mark: its sprite flags
const ring_MARK_OF_ARMOUR := 0x8EB512
const ring_WORN_KINDS := 0xC43ED4       # per item: the kind the worn cells $0ABE.. hold   # the mark of the worn armour piece, by $2363
const ring_SINE := 0x8088A3             # 256 signed words (a quarter turn = 64 entries)
const ring_SCRIPT_RECORDS := 0xC40000
const ring_CENTRE_SPRITE := 0xCD32C9    # the sprite at the ring's centre
const ring_ICON_PALETTE := 0x90A8F0     # the colour record of the field's sprites
const ring_COLOUR_RECORDS := 0x9D0000   # the zone colour records ($20 bytes each from $C323)
const ring_ZONE_COLOURS := 0x7E61A7     # the colour staging buffer
const ring_DIM_FIRST := 0x61A9          # the dimmed colours: $6F words from here
const ring_CAMERA_MODES := 0x908E6D     # the map pass's camera modes (bank $90)
const ring_WAVE_MODE := 0x9D4A           # the waving background's camera mode (bank $90)
const ring_WAVE_STEPS_A := 0x909DD4      # its step tables (words, a negative one ends them)
const ring_WAVE_STEPS_B := 0x909DDE
const ring_WAVE_LINES := 0x909DCA        # its line counts (words, a negative one ends them)
const ring_WAVE_TABLE_A := 0x151C        # its line tables (the HDMA reads the one at $151A)
const ring_WAVE_TABLE_B := 0x1540
const ring_WAVE_TABLE_SHOWN := 0x151A
const ring_WAVE_SHIFT := 0x0B19          # the wave's phase
const ring_WAVE_TABLE := 0x0C            # dp: the line table written
const ring_WAVE_PHASE := 0x0A            # dp: camera x + the phase (ten bits)
const ring_FACTOR := 0x06                # dp: 80:ACF4's word factor
const ring_PRODUCT_MIDDLE := 0x03        # dp: the product's middle word
const ring_BG1_SCROLL_X := 0x010E        # the scroll copies the NMI ships
const ring_BG1_SCROLL_Y := 0x0110
const ring_BG2_SCROLL_X := 0x0112
const ring_BG2_SCROLL_Y := 0x0114

# ---- the gathering tables of 8E:99D2 / 8E:9B6F / 8E:9B3A (bank:address)
const ring_ITEM_CELLS := 0xC5000A
const ring_ITEM_MASKS := 0xC50026
const ring_ITEM_INDEX := 0xC43EB4
const ring_ITEM_NAMES := 0xC4001E
const ring_SPELL_NAMES := 0xC50114
const ring_ALLY_NAMES := 0xC50215
const ring_FLAG_CELLS := 0x8CBF91
const ring_FLAG_MASKS := 0x8CBFB9


# ======================================================================================================= helpers
func word(cell: int) -> int:
	return h.rd16(0x7E0000 | (cell & 0xFFFF))

func byte(cell: int) -> int:
	return h.rd8(0x7E0000 | (cell & 0xFFFF))

func put(cell: int, value: int) -> void:
	h.store(0x7E0000 | (cell & 0xFFFF), value & 0xFFFF, 2)

func put8(cell: int, value: int) -> void:
	h.store(0x7E0000 | (cell & 0xFFFF), value & 0xFF, 1)

func rom16(bus: int) -> int:
	return h.rom16(bus)

static func w16(value: int) -> int:
	return value & 0xFFFF

static func swap16(value: int) -> int:
	return ((value & 0xFF) << 8) | ((value >> 8) & 0xFF)

## a 16-bit value read as signed: negative when its top bit is set
static func negative(value: int) -> bool:
	return (value & 0x8000) != 0

## A set-aside refusal of the routine at `address` still in the mode host's block table stops the run by its name
## (chain/mode_blocks.gd mode_routine_refused): every routine the ring brings back asks at its head (the text
## record's 8C:C906 / 8C:C920 are the VM hosts' routines, written here for the ring's call, and keep their table
## entries for the mode entry).
func refused(address: int) -> bool:
	return h.mode_routine_refused(address)

func stopped() -> bool:
	return not h.errors.is_empty()

func ring_stop(what: String) -> void:
	h.stop("ring menu: " + what)

## The hardware multiplier as the ring's 16-bit stores load it: the low byte times the high byte.
static func product_of(loaded: int) -> int:
	return (loaded & 0xFF) * ((loaded >> 8) & 0xFF)

## The angle of the ring position `position` of `count`: (position x $80) << 1 divided by the count's low byte.
static func position_angle(position: int, count: int) -> int:
	var dividend := ((product_of(swap16(position) | 0x0080)) << 1) & 0xFFFF
	var divisor := count & 0xFF
	if divisor == 0:
		return 0xFFFF
	return dividend / divisor

## 80:858C: the frame wait (the runner takes the frame's NMI at the pass host's interrupt point), then 80:8F84.
func wait_frame() -> void:
	h.interrupt_point("wait", int(h.waits))
	h.waits = int(h.waits) + 1
	if not stopped():
		h.mode_flush_sprite_requests()

## The frame's NMI the original may take inside a frame's work: when the frame's work overran (a CPU-time race:
## the clock decides, the ring asks with its guess, 1 = the frame after a title text), that frame's NMI comes after
## the sprite emission and before 80:8FED.
func overrun_point() -> void:
	var asked := text_drawn
	text_drawn = false
	h.interrupt_point("ring_overrun", 1 if asked else 0)

func sound(effect: int) -> void:
	if Sound.sender(h, 0x8C8662, effect, 0, false).is_empty() and not stopped():
		ring_stop("sound effect %d failed" % effect)


# ================================================================================================= the entries
## 8E:E4E1 / 8E:E500: the pass loop's ring arm for the boy (`dog` false) or the dog: the character's ring table and
## the character, then 8E:A091.
func pass_loop_arm(dog: bool) -> void:
	put(ring_TABLE + 1, (ring_TABLE_BANK << 8) | ((ring_DOG_TABLE if dog else ring_BOY_TABLE) >> 8))
	put(ring_TABLE, ring_DOG_TABLE if dog else ring_BOY_TABLE)
	put(ring_OWNER, ring_DOG if dog else ring_BOY)
	gate()


## 8E:A091
func gate() -> void:
	if refused(0x8EA091):
		return
	var screen := word(ring_SCREEN)
	if screen & 0x0080:
		return                              # blanked
	if negative(screen - 8):
		return                              # dimmer than brightness 8
	if word(ring_STATE) & ring_STATE_LOCKED:
		return
	open_text_record()                      # 8C:C906
	if stopped():
		return
	run_ring()                              # 8E:A0B3
	if stopped():
		return
	close_text_record()                     # 8C:C920


## 8C:C906: the text record opens (bit 15 of $0B2B); a record with a pending run first has its box closed
## (8C:C90E: the title record $034D, 8C:B1AC).
func open_text_record() -> void:
	if word(ring_TEXT_STATE) & ring_TEXT_PENDING:
		h.text_box_close(ring_TITLE_RECORD, true)   # 8C:B1AC
		if stopped():
			return
	put(ring_TEXT_STATE, word(ring_TEXT_STATE) | 0x8000)


## 8C:C920: the text record closes; a pending run (shown again through the record $034D) is not brought back.
func close_text_record() -> void:
	var pending := word(ring_TEXT_STATE) & ring_TEXT_PENDING
	put(ring_TEXT_STATE, pending)
	if pending != 0:
		ring_stop("8C:C92B (the text record's pending run after the ring: 8C:B051) is not brought back")


## The character's ring table (long pointer in dp $97): its ring count and ring ids.
func table_bus() -> int:
	return word(ring_TABLE) | (byte(ring_TABLE + 2) << 16)

func table_word(offset: int) -> int:
	var at := table_bus()
	return h.rd16((at & 0xFF0000) | ((at + offset) & 0xFFFF))


## 8E:A0B3
func run_ring() -> void:
	if refused(0x8EA0B3):
		return
	put(ring_STATE, word(ring_STATE) | ring_STATE_OPEN)
	gather_items()                          # 8E:99D2
	gather_spells()                         # 8E:9B6F
	gather_allies()                         # 8E:9B3A
	reset_sprite_palettes()                 # 90:CCD8
	h.mode_init_menu_rings()                # 8E:9A86
	put(0x02, 0x0010)
	put(0x04, 0x00E0)
	dim_screen()                            # 90:D013
	ring_body()                             # 8E:A0DE


## The shared ring level, entered after the field ring's gathering or the shop's set-up.
func ring_body() -> void:
	var position := 0
	while true:
		position = ring_around_character()  # 8E:A0DE
		if stopped():
			return
		var leave := ring_commands(position)    # 8E:A201
		if stopped() or ended:
			return
		if bool(leave.closed):
			position = int(leave.position)
			break
		# X: the other character's ring (8E:A32E) goes on at 8E:A0DE
	# 8E:A39E: the ring closes
	close_spin()                            # 8E:B1DA
	if stopped():
		return
	put(0x02, 0x0010)
	put(0x04, 0x00E0)
	zone_colours()                          # 90:D043
	restore_sprite_palettes()               # 90:CC8C
	put(ring_FOCUS, 0)
	h.text_box_close(ring_TITLE_RECORD, true)   # 8C:B1AC
	if stopped():
		return
	var flags := word(ring_FLAGS)
	put(ring_FLAGS, flags & ~0x0001)
	if flags & 0x0001:
		h.text_box_close(ring_SIDE_RECORD, true)
		if stopped():
			return
	var table := word(ring_TABLE)
	if table == ring_BOY_TABLE or table == ring_DOG_TABLE:
		put(word(ring_OWNER) + ring_POSITION, position)
	put(ring_SHIFT_X, 0)
	put(ring_SHIFT_Y, 0)
	put(ring_LIST, 0)


## 8E:A0DE: the ring around the ring's owner: no entry marked, the camera on the owner, the ring's centre over the
## owner; the owner's last ring position (a character's own, else the first) is the ring shown: its icons, the
## opening spin and the title box. Returns the ring position (the original keeps it on the ring level's stack).
func ring_around_character() -> int:
	put(ring_SELECTED, 0xFFFF)
	var owner := word(ring_OWNER)
	put(ring_FOCUS, owner)
	put(ring_CENTRE_X, word(owner + ring_CHARACTER_X))
	put(ring_CENTRE_Y, w16(word(owner + ring_CHARACTER_Y) - 0x000D))
	var position := 0
	if owner == ring_BOY or owner == ring_DOG:
		position = word(owner + ring_POSITION)
	put(ring_SCRATCH2, position)
	put(ring_SAVED_STACK, level_stack)
	# 8E:A11B: the ring at the position
	var ring := table_word(position + 2)
	put(ring_FLAGS, rom16(ring_FLAG_TABLE + ring))
	put(ring_LIST, rom16(ring_LIST_TABLE + ring))
	if word(word(ring_LIST) + ring_LIST_COUNT) == 0:
		ring_stop("8E:A133 (an empty ring at the character's ring position: the search for the next ring) is not brought back")
		return position
	create_icons()                          # 8E:AEBC
	open_spin()                             # 8E:B0CF
	if stopped():
		return position
	# 8E:A15D: the title box
	put(0x0363, 0x0002)
	put(0x0361, 0x0002)
	put(0x0369, 0x001C)
	put(0x036B, 0x0002)
	put(0x036D, 0x0010)
	put(0x0371, 0x0000)
	put(0x0375, 0x0000)
	put(0x0373, word(0x0B15))
	put(0x0377, 0x0000)
	h.text_box_open(ring_TITLE_RECORD)      # 8C:B051
	if stopped():
		return position
	put(0x0351, 0x0004)
	put(0x0357, 0x0004)
	put(0x0359, 0x0002)
	put(0x0353, 0x0001)
	put(0x0355, 0x0000)
	if word(ring_FLAGS) & 0x0001:
		# 8E:A1BD: clear the strip beside the title and queue its columns.
		h.hud_fill_map_rect(0x001C, 2, 2, 2, 0x23FF, ring_DATA_BANK)
		if stopped():
			return position
		h.mode_queue_vram(0x7FC8B8, 0x085C, 4)
		h.mode_queue_vram(0x7FC8F8, 0x087C, 4)
	return position


## 8E:A201: the ring's handler (by ring: 8E:9944) until the ring is left, and what its answer asks: Down the next
## ring of the character (8E:A216), Up the previous one (8E:A25A), X the other character's ring (8E:A32E, returns
## with `closed` false: the ring goes on around that character), nothing the ring's close (`closed` true).
func ring_commands(start: int) -> Dictionary:
	var position := start
	while true:
		ring_position = position
		put(ring_ACTOR, word(ring_OWNER))
		var ring := table_word(position + 2)
		var handler := rom16(ring_HANDLER_TABLE + ring)
		var result := 0
		match handler:
			0xA3EB:
				result = ring_handler()     # 8E:A3EB
			0xA456:
				result = weapon_handler()   # 8E:A456
			0xA9AB:
				result = shop_handler()     # the shop's first price class
			_:
				ring_stop("8E:A20E (the handler 8E:%04X of ring %d) is not brought back" % [handler, ring])
				return {"closed": false, "position": position}
		if stopped() or ended:
			return {"closed": false, "position": position}
		if result & 0x0001:
			# 8E:A216: the next ring: a step into the ring, then the character's next ring with entries (after the
			# last the first), its icons and the opening spin
			step_in()                       # 8E:B19B
			if stopped():
				return {"closed": false, "position": position}
			position = next_ring(position, 2)
			free_palette_slots()            # 90:CD0F
			create_icons()                  # 8E:AEBC
			open_spin()                     # 8E:B0CF
			if stopped():
				return {"closed": false, "position": position}
			continue
		if result & 0x0002:
			# 8E:A25A: the previous ring: the closing spin, then the character's previous ring with entries (before
			# the first the last), its icons and the switch spin
			close_spin()                    # 8E:B1DA
			if stopped():
				return {"closed": false, "position": position}
			position = next_ring(position, -2)
			free_palette_slots()            # 90:CD0F
			create_icons()                  # 8E:AEBC
			switch_spin()                   # 8E:B232
			if stopped():
				return {"closed": false, "position": position}
			continue
		for arm in [[0x0080, "8E:A29D (the entry's own action)"]]:
			if result & int(arm[0]):
				ring_stop("%s is not brought back" % str(arm[1]))
				return {"closed": false, "position": position}
		if result & 0x0004:
			# 8E:A2CF: the ring again (a command came back to it): the palette slots free, its icons and the switch
			# spin, then the same ring's handler
			free_palette_slots()            # 90:CD0F
			create_icons()                  # 8E:AEBC
			switch_spin()                   # 8E:B232
			if stopped():
				return {"closed": false, "position": position}
			continue
		for arm in [[0x0008, "8E:A2E3 (an inner ring)"]]:
			if result & int(arm[0]):
				ring_stop("%s is not brought back" % str(arm[1]))
				return {"closed": false, "position": position}
		if result & 0x0020:
			# 8E:A32E: the other character's ring: no inner levels, this character keeps its ring position, the
			# palette slots free, the other character (and its ring table) owns the ring
			put(ring_DEPTH, 0)
			put(word(ring_OWNER) + ring_POSITION, position)
			free_palette_slots()            # 90:CD0F
			if word(ring_OWNER) == ring_BOY:
				put(ring_TABLE, ring_DOG_TABLE)
				put(ring_OWNER, ring_DOG)
			else:
				put(ring_OWNER, ring_BOY)
				put(ring_TABLE, ring_BOY_TABLE)
			return {"closed": false, "position": position}
		if word(ring_DEPTH) != 0:
			ring_stop("8E:A36C (the way back from an inner ring) is not brought back")
			return {"closed": false, "position": position}
		return {"closed": true, "position": position}
	return {"closed": false, "position": position}


## The character's ring `step` bytes on from `position` (2: the next, -2: the previous; past either end the ring
## table wraps) and on until a ring with entries: its kind flags and its entry list (8E:A21A / 8E:A25E).
func next_ring(position: int, step: int) -> int:
	while true:
		var count := table_word(0)
		position = w16(position + step)
		if step > 0:
			put(ring_SCRATCH, w16(count << 1))  # the table's end
			if position == w16(count << 1):
				position = 0
		else:
			put(ring_SCRATCH, count)
			if negative(position):
				position = w16((count << 1) - 2)
		var ring := table_word(position + 2)
		put(ring_FLAGS, rom16(ring_FLAG_TABLE + ring))
		put(ring_LIST, rom16(ring_LIST_TABLE + ring))
		if word(word(ring_LIST) + ring_LIST_COUNT) != 0:
			return position
	return position


## 90:CD0F: the three ring palette slots free.
func free_palette_slots() -> void:
	if refused(0x90CD0F):
		return
	for slot in [0, 2, 4]:
		put(ring_PALETTE_SLOTS + slot, 0)


# ================================================================================================ the handler
## 8E:A3EB: the entry under the cursor: its name in the title box, then the input; a spin shows the next entry's
## name, any other answer leaves the handler with it.
func ring_handler() -> int:
	if refused(0x8EA3EB):
		return 0
	while true:
		frame()                             # 8E:AE85
		if stopped():
			return 0
		h.text_window_fill(ring_TITLE_RECORD, 0, 0x8EA3F6)   # 8C:B2F2
		if stopped():
			return 0
		var list := word(ring_LIST)
		var entry := word(list + ring_LIST_ENTRIES + 2 * word(list + ring_LIST_CURSOR))
		var record := rom16(ring_ENTRY_RECORDS + entry)
		put(ring_TEXT_POINTER, rom16(ring_RECORD_TEXT + record))
		put(ring_TEXT_POINTER + 2, ring_NAME_BANK)
		h.text_run(ring_TITLE_RECORD)       # 8C:A198
		if stopped():
			return 0
		text_drawn = true
		var answer := input()               # 8E:ADBC
		if stopped():
			return 0
		if not bool(answer.leave):
			continue
		if int(answer.value) & 0x0040:
			# 8E:A425: B: the command of the entry under the cursor (its record's command, by the table 8E:A444)
			var index := rom16(ring_RECORD_COMMAND + record)
			var command := rom16(ring_COMMAND_TABLE + index)
			match command:
				ring_STATUS_SCREEN:
					status_screen()         # 8E:92AE
				ring_DOG_STATUS:
					dog_status_screen()     # 8E:9325
				ring_WEAPON_SKILLS:
					weapon_skills()         # 8E:939C
				ring_BEHAVIOUR:
					behaviour_window()      # 8E:9450
				ring_CONTROLLER_EDIT:
					controller_edit()       # 8E:94C2
				ring_WINDOW_DESIGN:
					window_design()         # 8E:9534
				ring_TARGET_CHOICE:
					var chosen := target_choice(index)   # 8E:917A
					if stopped() or ended:
						return 0
					return chosen
				_:
					ring_stop("8E:A43E (the entry's command 8E:%04X) is not brought back" % command)
					return 0
			# a full screen returns from the ring's level (the ring ends without its closing)
			ended = true
			return 0
		return int(answer.value)
	return 0


## 8E:92AE: the status screen (B on the boy's first entry): the ring's level left (no inner levels, the owner keeps
## its ring position), the screen faded out (8E:E53B), a frame, the map buffer cleared and queued (8C:B2EA), then
## the status screen's own picture; the routine returns from the ring's level (8E:A0B3 ends without the closing).
func status_screen() -> void:
	if refused(0x8E92AE):
		return
	full_screen_enter()
	if stopped():
		return
	put(ring_ACTOR, ring_BOY)
	status_draw()                           # 8D:9F56
	if stopped():
		return
	put(ring_SCREEN, 0)                     # the screen on, brightening a step a frame to full
	put(ring_SCREEN_TARGET, 0x800F)
	if not status_loop():                   # 8D:A50F
		return
	status_leave()                          # 8E:92F1


## 8E:9325: the dog's status screen (B on the dog's first entry): 8E:92AE's head and leave (8E:9368, 8E:92F1's
## shape), the dog acting ($4C), the dog's draw (8D:A7B9) and loop (8D:AD91).
func dog_status_screen() -> void:
	if refused(0x8E9325):
		return
	full_screen_enter()
	if stopped():
		return
	put(ring_ACTOR, ring_DOG)
	status_draw(true)                       # 8D:A7B9
	if stopped():
		return
	put(ring_SCREEN, 0)
	put(ring_SCREEN_TARGET, 0x800F)
	if not status_loop(true):               # 8D:AD91
		return
	status_leave()                          # 8E:9368


## The head the full screens of the ring's commands share (8E:92AE, 8E:939C, 8E:9450, 8E:9534): the ring's level
## left (no inner levels, the owner keeps its ring position), the screen faded out (8E:E53B), the sprites' frame end
## (80:8FED), a frame, the map buffer cleared and queued (8C:B2EA), the full screen's picture (8C:BB0A: mode 4
## registers, colours, VRAM).
func full_screen_enter() -> void:
	put(ring_DEPTH, 0)
	put(word(ring_OWNER) + ring_POSITION, ring_position)
	put(0x02, 0x0010)
	put(0x04, 0x00E0)
	fade_out()                              # 8E:E53B
	if stopped():
		return
	Small.run(h, 0x808FED)
	if stopped():
		return
	wait_frame()
	if stopped():
		return
	clear_map()                             # 8C:B2EA
	if stopped():
		return
	NameScreen.new(h).picture_setup(ring_DATA_BANK)   # 8C:BB0A


## 8E:939C: B on the weapon-skill entry: the full screen's head, then the weapon-skill window (8D:88C6).
func weapon_skills() -> void:
	if refused(0x8E939C):
		return
	full_screen_enter()
	if stopped():
		return
	var windows := Windows.new(self)
	windows.skills_frame()                  # 8D:88C6
	if stopped():
		return
	# 8E:93D5: the page of the weapon in hand's class (C5:0042 by its kind): its draw, the screen on, its loop
	var page := rom16(ring_WEAPON_PAGES + word(ring_WEAPON_IN_HAND))
	if page != 0:
		ring_stop("8E:93E6 (the weapon-skill window's page %d) is not brought back" % page)
		return
	windows.sword_page()                    # 8D:8B80
	if stopped():
		return
	put(ring_SCREEN, 0)
	put(ring_SCREEN_TARGET, 0x800F)
	if not windows.skills_loop():           # 8D:90F6
		return
	status_leave()                          # 8E:941C (8E:92F1's tail)


## 8E:9450: B on the behaviour entry: the full screen's head, then the behaviour window (8D:8274).
func behaviour_window() -> void:
	if refused(0x8E9450):
		return
	full_screen_enter()
	if stopped():
		return
	var windows := Windows.new(self)
	windows.behaviour_frame()               # 8D:8274
	if stopped():
		return
	put(ring_SCREEN, 0)
	put(ring_SCREEN_TARGET, 0x800F)
	if not windows.behaviour_loop():        # 8D:8584
		return
	status_leave()                          # 8E:948E (8E:92F1's tail)


## 8E:94C2: B on the controller entry: the full screen's head, then the controller edit (8D:9C9E draws it, 8D:9E23
## runs it until Y or START) and the leave the full screens share (8E:9500, 8E:92F1's tail).
func controller_edit() -> void:
	if refused(0x8E94C2):
		return
	full_screen_enter()
	if stopped():
		return
	var windows := Windows.new(self)
	windows.controls_draw()                 # 8D:9C9E
	if stopped():
		return
	put(ring_SCREEN, 0)
	put(ring_SCREEN_TARGET, 0x800F)
	if not windows.controls_loop():         # 8D:9E23
		return
	status_leave()                          # 8E:9500


## 8E:9534: B on the window-design entry: the full screen's head, then the window design screen (8D:9A71).
func window_design() -> void:
	if refused(0x8E9534):
		return
	full_screen_enter()
	if stopped():
		return
	var windows := Windows.new(self)
	windows.design_draw()                   # 8D:9A71
	if stopped():
		return
	put(ring_SCREEN, 0)
	put(ring_SCREEN_TARGET, 0x800F)
	if not windows.design_loop():           # 8D:9BBB
		return
	status_leave()                          # 8E:9572 (8E:92F1's tail)


## 8E:917A: B on the target entry: the B press's command index out of the pressed latch (80:8597), the target
## choice's mode ($05AD) and its list ($0B71), then the choice itself (8C:8C6A, the character's last target in Y).
func target_choice(index: int) -> int:
	if refused(0x8E917A):
		return 0
	clear_pressed(index)                    # 80:8597
	put(ring_TARGET_MODE, 0x0012)
	put(ring_TARGET_LIST, 0x3916)
	var chosen := choose_target(word(ring_LAST_TARGET))   # 8C:8C6A
	if stopped():
		return 0
	if not chosen:
		return 0x0004                       # Y: back to the ring (8E:A2CF)
	# 8E:919A: the target chosen: the boy's target ($1451) and its definition ($1453); the ring left to play
	var target := word(word(ring_TARGET_LIST))
	put(ring_BOY_TARGET, target)
	put(ring_BOY_TARGET + 2, word(target + ring_ENTITY_DEFINITION))
	ring_leave_to_play()                    # 8E:AD67
	return 0


## 8E:AD67: the ring left straight to play (no closing spin): no inner levels, the ring's open bit cleared (the
## owner keeps its ring position when it was set), the zone's colours (90:D043) and sprite palettes back (90:CC8C),
## the title box closed (8C:B1AC) and the second box with flag bit 0, the ring's flags and offsets cleared. The ring
## returns from its level (as a full screen does).
func ring_leave_to_play() -> void:
	put(ring_DEPTH, 0)
	var state := word(ring_STATE)
	put(ring_STATE, state & ~ring_STATE_OPEN)
	if state & ring_STATE_OPEN:
		put(word(ring_OWNER) + ring_POSITION, ring_position)
	put(0x02, 0x0010)
	put(0x04, 0x00E0)
	zone_colours()                          # 90:D043
	if stopped():
		return
	restore_sprite_palettes()               # 90:CC8C
	if stopped():
		return
	put(ring_FOCUS, 0)
	h.text_box_close(ring_TITLE_RECORD, true)   # 8C:B1AC
	if stopped():
		return
	var flags := word(ring_FLAGS)
	put(ring_FLAGS, flags & ~0x0001)
	if flags & 0x0001:
		h.text_box_close(ring_SIDE_RECORD, true)
		if stopped():
			return
	put(ring_DISPLAY_FLAGS, word(ring_DISPLAY_FLAGS) & ~0x4000)
	put(ring_SHIFT_X, 0)
	put(ring_SHIFT_Y, 0)
	put(ring_LIST, 0)
	put(ring_FLAGS, 0)
	ended = true


## 8C:8C6A: the target choice (`last`: the character's last target): the cursor object ($087A: attribute 6, script
## record $5D72), the colour queue's lock cleared ($1280), the cursor's colours (90:CFDB, slot 6); the mode's bit 0
## cleared and its banner bit 8 set; with mode bit 9 every target in view first (8C:8B39); the first target
## (8C:8AB7: the last one when it can still be chosen, else the first in the entity list); none: back to the ring.
## Without mode bit 1 a wrap past the list's end chooses every target in view again (8C:8B39). Then per frame the
## banner (8C:8D7D, when asked), the cursor
## over every listed target (8C:8C2D) and a pass of play under the banner (8E:E48C), until a button: Up / Left the
## previous target (8C:8B00), Down / Right the next (8C:8AD3), both wrapping around the list; Y back to the ring
## (false), B the target chosen into $05AF (true).
func choose_target(last: int) -> bool:
	if refused(0x8C8C6A):
		return false
	put(ring_TARGET_CURSOR + ring_OBJECT_ATTRIBUTE, 0x0006)
	script_record(ring_TARGET_CURSOR, ring_TARGET_CURSOR_SCRIPT)   # 90:817B
	put(ring_COLOUR_LOCK, 0)
	load_palette(0xA930, 0x0006)            # 90:CFDB
	if stopped():
		return false
	put(ring_TARGET_MODE, (word(ring_TARGET_MODE) & ~0x0001) | 0x0100)
	var found := false
	if word(ring_TARGET_MODE) & 0x0200:
		var every: Array = all_targets()    # 8C:8B39
		if stopped():
			return false
		found = bool(every[0])
		last = int(every[1])
	if not found and not first_target(last):   # 8C:8AB7
		return false
	var list := word(ring_TARGET_LIST)
	while true:
		var mode := word(ring_TARGET_MODE)
		if mode & 0x0100:
			put(ring_TARGET_MODE, mode & ~0x0100)
			target_banner()                 # 8C:8D7D
			if stopped():
				return false
		target_cursors()                    # 8C:8C2D
		if stopped():
			return false
		play_under_banner()                 # 8E:E48C
		if stopped():
			return false
		var pressed := word(ring_PRESSED) & 0xCF00
		if pressed == 0:
			continue
		clear_pressed(pressed)              # 80:8597
		mode = word(ring_TARGET_MODE)
		if pressed & 0x0A00:
			if mode & 0x0200:
				continue
			if not (mode & 0x0001):
				if previous_target(word(list)):        # 8C:8B00
					continue
				if stopped():
					return false
				if not (word(ring_TARGET_MODE) & 0x0002):
					all_targets()           # 8C:8B39
					if stopped():
						return false
					continue
			previous_target(0)              # 8C:8B00: from the list's end
			put(ring_TARGET_MODE, word(ring_TARGET_MODE) & ~0x0001)
			continue
		if pressed & 0x0500:
			if mode & 0x0200:
				continue
			if not (mode & 0x0001):
				if next_target(word(list)):        # 8C:8AD3
					continue
				if stopped():
					return false
				if not (word(ring_TARGET_MODE) & 0x0002):
					all_targets()           # 8C:8B39
					if stopped():
						return false
					continue
			next_target(0)                  # 8C:8AD3: from the list's start
			put(ring_TARGET_MODE, word(ring_TARGET_MODE) & ~0x0001)
			continue
		if pressed & 0x4000:
			return false
		if pressed & 0x8000:
			var target := word(list)
			if target == 0:
				return false
			put(ring_LAST_TARGET, 0 if word(list + 2) != 0 else target)
			return true
	return false


## 8C:8AB7: the first target: `last` when it can be chosen (8C:89F6), else the first that can in the entity list
## (from $3DDF along +$5E). The list's first entry holds it (the second cleared); none: the list cleared. The
## original answers in the carry, set when none was found (first_target's answer inverted).
func no_first_target(last: int) -> bool:
	return not first_target(last)


# first_target: whether a first target was found (8C:8AB7 above, carry clear)
func first_target(last: int) -> bool:
	put(ring_TARGET_MODE, word(ring_TARGET_MODE) | 0x0100)
	var list := word(ring_TARGET_LIST)
	if last != 0 and can_target(last):
		put(list, last)
		put(list + 2, 0)
		return true
	return scan_targets(list, word(ring_ENTITY_FIRST))


## 8C:8B39: every target in view: the list filled with the entities that can be chosen (8C:89F6, from $3DDF along
## +$5E, at most eight; a zero ends it). None: [false, the list] (the caller's 8C:8AB7 takes the list as its Y); a
## single one: the first target from the list (8C:8AB7, its answer); more: mode bit 0 set and [true, the first]
## (with mode bit 13 and four or more, the group choice 8C:8B95 stops by name).
func all_targets() -> Array:
	put(ring_TARGET_MODE, word(ring_TARGET_MODE) | 0x0100)
	var list := word(ring_TARGET_LIST)
	var at := list
	put(ring_SCRATCH, (list + 0x0010) & 0xFFFF)
	var entity := word(ring_ENTITY_FIRST)
	while true:
		if can_target(entity):
			put(at, entity)
			at = (at + 2) & 0xFFFF
			if at == word(ring_SCRATCH):
				break
		entity = word(entity + ring_ENTITY_NEXT)
		if entity == 0:
			break
	put(at, 0)
	var first := word(list)
	put(ring_SCRATCH, first)
	if first == 0:
		return [false, list]
	if word(list + 2) == 0:
		return [first_target(list), 0]
	put(ring_TARGET_MODE, word(ring_TARGET_MODE) | 0x0001)
	if word(ring_TARGET_MODE) & 0x2000 and not negative(w16(w16(at - list) - 0x0008)):
		ring_stop("8C:8B95 (the group target choice) is not brought back")
		return [false, first]
	return [true, first]


## 8C:8AD3: the next target after `current` (0: from the entity list's start).
func next_target(current: int) -> bool:
	put(ring_TARGET_MODE, word(ring_TARGET_MODE) | 0x0100)
	var list := word(ring_TARGET_LIST)
	return scan_targets(list, word(ring_ENTITY_FIRST) if current == 0 else word(current + ring_ENTITY_NEXT))


## 8C:8AE8: from `entity` along the entity list, the first that can be chosen goes into the list (true); none: the
## list cleared (false).
func scan_targets(list: int, entity: int) -> bool:
	while entity != 0:
		if can_target(entity):
			put(list, entity)
			put(list + 2, 0)
			return true
		entity = word(entity + ring_ENTITY_NEXT)
	put(list, 0)
	put(list + 2, 0)
	return false


## 8C:8B00: the target before `current` in the entity list: the last that can be chosen ahead of it (true when one
## is found before meeting `current`; with `current` 0 the walk reaches the list's end: the last one is kept, false).
func previous_target(current: int) -> bool:
	put(ring_TARGET_MODE, word(ring_TARGET_MODE) | 0x0100)
	var list := word(ring_TARGET_LIST)
	put(list, 0)
	put(list + 2, 0)
	var entity := word(ring_ENTITY_FIRST)
	if entity == 0 or entity == current:
		return false
	while true:
		if can_target(entity):
			put(list, entity)
		entity = word(entity + ring_ENTITY_NEXT)
		if entity == 0:
			return false
		if entity == current:
			return word(list) != 0
	return false


## 8C:89F6: whether `entity` can be chosen under the mode $05AD: in view unless bit 2 (x within -8..$107 and y
## within -8..$F7 of the camera); bit 11: only the boy, bit 10: only the dog, bit 14: by its definition's bit 3;
## else by its flags (+$10: bit 14 never, bit 1 with mode bit 5 and its definition's bit 2, bit 2 with mode bit 3,
## the rest with mode bit 4); then the living (+$2A zero: mode bits 7 or 12; else not with mode bit 12) and the
## flag-12 ones only with mode bit 6. The original answers in the carry, set when it cannot (can_target inverted).
func cannot_target(entity: int) -> bool:
	return not can_target(entity)


# can_target: whether `entity` can be chosen (8C:89F6 above, carry clear)
func can_target(entity: int) -> bool:
	var mode := word(ring_TARGET_MODE)
	if not (mode & 0x0004):
		var x := w16(word(entity + ring_ENTITY_X) - word(ring_CAMERA_X))
		if negative(w16(x - 0xFFF8)) or not negative(w16(x - 0x0108)):
			return false
		var y := w16(word(entity + ring_ENTITY_Y) - word(ring_CAMERA_Y))
		if negative(w16(y - 0xFFF8)) or not negative(w16(y - 0x00F8)):
			return false
	if mode & 0x0800:
		if entity != ring_BOY:
			return false
	elif mode & 0x0400:
		if entity != ring_DOG:
			return false
	elif mode & 0x4000:
		if not (h.rd16(ring_DEFINITIONS + 7 + word(entity + ring_ENTITY_DEFINITION)) & 0x0008):
			return false
	else:
		var flags := word(entity + ring_ENTITY_FLAGS)
		if flags & 0x4000:
			return false
		if flags & 0x0002:
			if not (mode & 0x0020) or not (h.rd16(ring_DEFINITIONS + 7 + word(entity + ring_ENTITY_DEFINITION)) & 0x0004):
				return false
		elif flags & 0x0004:
			if not (mode & 0x0008):
				return false
		elif not (mode & 0x0010):
			return false
	if word(entity + ring_ENTITY_DOWN) == 0:
		if not (mode & 0x1080):
			return false
	elif mode & 0x1000:
		return false
	if word(entity + ring_ENTITY_FLAGS) & 0x1000 and not (mode & 0x0040):
		return false
	return true


## 8C:8D7D: the banner in the title box (cleared, 8C:B2F2): the chosen target's name (its definition's name stream,
## 8E:0000 + the definition, long), or with mode bit 0 the text at C5:20AA.
func target_banner() -> void:
	var caller_value := ring_NAME_BANK
	if word(ring_TARGET_MODE) & 0x0001:
		put(ring_TEXT_POINTER, 0x20AA)
		put(ring_TEXT_POINTER + 2, ring_NAME_BANK)
	else:
		var definition := word(word(word(ring_TARGET_LIST)) + ring_ENTITY_DEFINITION)
		put(ring_TEXT_POINTER, h.rd16(ring_DEFINITIONS + definition))
		caller_value = h.rd16(ring_DEFINITIONS + 1 + definition)
		put(ring_TEXT_POINTER + 1, caller_value)
	h.text_window_fill(ring_TITLE_RECORD, caller_value, 0x8C8DB4)   # 8C:B2F2
	if stopped():
		return
	h.text_run(ring_TITLE_RECORD)           # 8C:A198


## 8C:8C2D: the cursor object's script (90:80D2), then the cursor drawn (90:81BD, flags $36) over each listed target
## (its position less the camera, plus its cursor offsets +$42 / +$44, y $18 higher).
func target_cursors() -> void:
	h.run_scripts(ring_TARGET_CURSOR)       # 90:80D2
	if stopped():
		return
	var at := word(ring_TARGET_LIST)
	while word(at) != 0:
		var entity := word(at)
		put(ring_EMIT_X, w16(word(entity + ring_ENTITY_X) - word(ring_CAMERA_X) + word(entity + ring_ENTITY_CURSOR_X)))
		# sec; sbc camera; sbc #$18 (the second subtraction keeps the first one's borrow)
		var y := word(entity + ring_ENTITY_Y)
		var borrow := 0 if y >= word(ring_CAMERA_Y) else 1
		put(ring_EMIT_Y, w16(y - word(ring_CAMERA_Y) - 0x0018 - borrow + word(entity + ring_ENTITY_CURSOR_Y)))
		put(ring_EMIT_FLAGS, 0x0036)
		emit_object(ring_TARGET_CURSOR)     # 90:81BD
		if stopped():
			return
		at = w16(at + 2)


## 8E:E48C: a pass of play under the banner: 8C:CA8E, the map pass's camera and scroll (90:987B), the sprite pass
## (8F:C5B3, 80:96BA, 80:8FED) and the entity loop (8F:97C8), the direct-page word $7E kept around them. Each call
## is a top-level call of the pass skeleton's kind (pass/skeleton.gd call_system: the small systems, the sprite
## pipeline and the entity loop by discovery; the camera step is the ring's own 90:987B), with the host's call
## hooks around it: the runner places the pass's NMIs from its banner row (runner.gd banner_begin), the entity loop's
## poll round among them.
const banner_CALLS := [[0x8EE494, 0x8CCA8E], [0x8EE498, 0x90987B], [0x8EE49C, 0x8FC5B3], [0x8EE4A0, 0x8096BA],
		[0x8EE4A4, 0x808FED], [0x8EE4A8, 0x8F97C8]]
static var banner_skeleton: RefCounted = null

func play_under_banner() -> void:
	if refused(0x8EE48C):
		return
	if banner_skeleton == null:
		banner_skeleton = Skeleton.new()
		banner_skeleton.discover()
	h.interrupt_point("banner_begin", 0)
	if stopped():
		return
	var saved_dp: int = h.rd16(0x00007E)
	banner_skeleton.order = []
	for call in banner_CALLS:
		if int(call[1]) == 0x90987B:
			camera_call(int(call[0]), int(call[1]))
		else:
			banner_skeleton.call_system(h, int(call[0]), int(call[1]))
		if stopped():
			break
	if not stopped():
		h.store(0x00007E, saved_dp, 2)
	h.interrupt_point("banner_end", 0)

## the banner pass's camera call (90:987B, the ring's map_step) with the skeleton's call hooks around it
func camera_call(site: int, target: int) -> void:
	h.interrupt_point("call:%d" % banner_skeleton.order.size(), banner_skeleton.order.size())
	h.call_begin(site, target)
	map_step()
	banner_skeleton.order.append([site, target, "ring"])
	h.call_end(site, target, "ring")


## 8E:92F1: leaving the status screen: the fade out (8E:E53B), the sprites' frame end (80:8FED), a frame, the map
## buffer cleared and queued (8C:B2EA), the display registers (8E:E08B); then the zone's picture loads again
## (90:92CC).
func status_leave() -> void:
	fade_out()                              # 8E:E53B
	if stopped():
		return
	Small.run(h, 0x808FED)
	if stopped():
		return
	wait_frame()
	if stopped():
		return
	clear_map()                             # 8C:B2EA
	if stopped():
		return
	h.mode_init_display(ring_DATA_BANK)     # 8E:E08B
	if stopped():
		return
	zone_picture_again()                    # 90:92CC
	if stopped():
		return
	wait_frame()
	if stopped():
		return
	h.mode_init_text_windows(ring_DATA_BANK)   # 8C:AED7
	if stopped():
		return
	put(ring_FOCUS, 0)
	h.hud_first_frame()                     # 8F:87D4
	if stopped():
		return
	put(ring_SCREEN, 0)
	put(ring_SCREEN_TARGET, 0x800F)


## 90:92CC: the zone's picture again after a full screen (the screen off): the layer and colour-math registers from
## their shadows, the zone's colours (90:D043), its tiles and animated tiles (scene_zone.gd tiles_again, on the mode
## host's zone surface), the sprite colours back (90:CC8C), the camera on the view's centre (90:94D2). The frames
## the reload outlasts take their NMIs at its end (blanked, every upload goes at once: nothing they ship moves).
func zone_picture_again() -> void:
	if refused(0x9092CC):
		return
	if not (word(ring_SCREEN) & 0x0080):
		ring_stop("90:92CC (the zone's picture again with the screen on: its queued uploads) is not brought back")
		return
	put(0x0F3C, w16(word(0x0F3C) + 1))
	put(0x0F3E, w16(word(0x0F3E) + 1))
	for shadow in ring_LAYER_SHADOWS:
		h.mode_io(0x90, int(shadow[1]), byte(int(shadow[0])), 1, 0x9092D5)
	# 90:D043 leaves the carry its subtraction left when the zone has no colour records past the first (else 0)
	var zone := word(0x8B) | (byte(0x8D) << 16)
	var carry := 1 if (h.rd8(zone_bus(zone, word(0x0F9E))) & 0x00FF) == word(0x2437) else 0
	zone_colours()                          # 90:D043
	if stopped():
		return
	h.mode_zone_tiles(carry)               # 90:92F5..932F
	if stopped():
		return
	restore_sprite_palettes()               # 90:CC8C
	if stopped():
		return
	put(0x0F3C, w16(word(0x0F3C) - 1))
	put(0x0F3E, w16(word(0x0F3E) - 1))
	camera_on(w16(word(ring_VIEW_X) + 0x0080), w16(word(ring_VIEW_Y) + 0x0070))   # 90:94D2
	if stopped():
		return
	for k in ring_RELOAD_NMIS:
		h.interrupt_point("ring_overrun", 0)
		if stopped():
			return


## 90:94D2: the view centred on (x, y) inside the zone's bounds ($23E9..$23EF), its camera mode's scroll (90:8E6D by
## $241F), both BG maps redrawn (objpass.gd redraw_map: 90:937E, 90:93AF).
func camera_on(x: int, y: int) -> void:
	put(0x0F3C, w16(word(0x0F3C) + 1))
	for axis in 2:
		var view := ring_VIEW_X + 2 * axis
		var camera := ring_CAMERA_X + 2 * axis
		var half := 0x0080 if axis == 0 else 0x0070
		var span := 0x0100 if axis == 0 else 0x00E0
		var low := word(0x23E9 + 2 * axis)
		var high := word(0x23ED + 2 * axis)
		var shown := w16((x if axis == 0 else y) - half)
		put(view, shown)
		put(camera, shown)
		if negative(w16(shown - low)):
			put(view, low)
			put(camera, low)
		elif not negative(w16(shown + span - high)):
			put(view, w16(high - span))
			put(camera, w16(high - span))
	var target := rom16(ring_CAMERA_MODES + 2 * word(0x241F))
	match target:
		0x9A9D, 0x9B7A, 0x9B93:
			MapSystem.run(h, 0x900000 | target)
		ring_WAVE_MODE:
			wave_camera()                   # 90:9D4A
		_:
			ring_stop("90:953C (the camera mode 90:%04X) is not brought back" % target)
			return
	if stopped():
		return
	h.redraw_map(true)                      # 90:937E
	h.redraw_map(false)                     # 90:93AF
	put(0x0F3C, w16(word(0x0F3C) - 1))


## 8D:A50F: the status screen's sprites: five colour records, the five stat bars (objects with their x, y and
## length), the weapon in hand's icon and the screen's cursor object; then a frame at a time the bars' values
## (each capped at its length), the objects' scripts and sprites, the frame (8C:BA02) until Y or START. Returns
## false when stopped. The dog's loop (8D:AD91, `dog`): four colour records (no $AA90), the dog's stats on the bars,
## its worn piece's icon in place of the weapon's (none worn: no icon).
## R swaps to the other character's screen (8D:AF3E from the dog's loop, 8D:A78B from the boy's): the fade out, a
## frame, the map buffer cleared, the other character acting and its status drawn, the screen on again, and the
## other character's loop from its head (the original jumps to it; Y or START in it leaves through the screen's
## own leave, so the screens keep swapping as long as R is pressed).
func status_loop(dog := false) -> bool:
	var cur := dog
	while true:
		if refused(0x8DAD91 if cur else 0x8DA50F):
			return false
		for colours in (ring_DOG_STATUS_COLOURS if cur else ring_STATUS_COLOURS):
			load_palette(int(colours[0]), int(colours[1]))     # 90:CFDB
			if stopped():
				return false
		h.interrupt_point("ring_overrun", 0)   # the draw's last in-work frame ends here (after the colour loads)
		if stopped():
			return false
		for bar in ring_STATUS_BARS:
			var obj := int(bar[0])
			put(obj + ring_BAR_X, int(bar[1]))
			put(obj + ring_BAR_Y, 0x0078)
			put(obj + ring_BAR_LENGTH, int(bar[2]))
			put(obj + ring_OBJECT_ATTRIBUTE, 0x000A)
			script_record(obj, ring_BAR_SCRIPT)  # 90:817B
		var icon := ring_STATUS_ICON
		if cur:
			# 8D:AE63: the dog's worn piece's icon (object $06C3)
			icon = ring_DOG_ICON
			if word(ring_DOG_WORN) != 0:
				ring_stop("8D:AE68 (the dog's worn piece's icon in its status screen) is not brought back")
				return false
		else:
			var weapon := word(ring_WEAPON_IN_HAND)
			if weapon == 0:
				ring_stop("8D:A611 (the status screen without a weapon in hand) is not brought back")
				return false
			for cell in ring_STATUS_WORN.slice(1):
				if word(int(cell)) != 0:
					ring_stop("8D:A616 (a worn piece's icon in the status screen) is not brought back")
					return false
			var entry := rom16(ring_ITEM_ENTRY + rom16(ring_ITEM_INDEX + weapon))
			put(ring_STATUS_ICON + ring_OBJECT_ATTRIBUTE, 0x0002)
			script_record(ring_STATUS_ICON, rom16(ring_RECORD_SCRIPT + rom16(ring_ENTRY_RECORDS + entry)))   # 90:817B
		put(ring_STATUS_CURSOR + ring_OBJECT_ATTRIBUTE, 0x0008)
		script_record(ring_STATUS_CURSOR, ring_STATUS_CURSOR_SCRIPT)                                      # 90:817B
		var stats: Array = ring_DOG_STATUS_STATS if cur else ring_STATUS_STATS
		var has_icon := not cur                 # the dog's icon only with a worn piece (none: set aside above)
		var leave := false
		while true:
			for k in ring_STATUS_BARS.size():
				var bar: Array = ring_STATUS_BARS[k]
				var value := word(int(stats[k]))
				if not negative(w16(value - int(bar[2]))):
					value = int(bar[2])
				put(int(bar[0]) + ring_BAR_VALUE, value)
				h.run_scripts(int(bar[0]))       # 90:80D2
				if stopped():
					return false
			if has_icon:
				put(ring_EMIT_X, 0x0084)
				put(ring_EMIT_Y, 0x0030)
				put(ring_EMIT_FLAGS, 0x0030)
				h.run_scripts(icon)             # 90:80D2
				if stopped():
					return false
				emit_object(icon)               # 90:81BD
				if stopped():
					return false
			h.run_scripts(ring_STATUS_CURSOR)   # 90:80D2
			if stopped():
				return false
			status_frame_sprite()               # 8D:AF6C
			if stopped():
				return false
			Small.run(h, 0x808FED)
			if stopped():
				return false
			status_frame()                      # 8C:BA02
			if stopped():
				return false
			var pressed := word(ring_PRESSED) & (ring_BUTTON_Y | ring_BUTTON_START | ring_BUTTON_R)
			clear_pressed(pressed)              # 80:8597
			if pressed & ring_BUTTON_R:
				break                           # 8D:AF3E / 8D:A78B: the other character's status
			if pressed & (ring_BUTTON_Y | ring_BUTTON_START):
				leave = true
				break
		if leave:
			return true
		# 8D:AF3E (from the dog's loop) / 8D:A78B (from the boy's): R, the other character's status screen
		fade_out()                              # 8E:E53B
		if stopped():
			return false
		Small.run(h, 0x808FED)
		if stopped():
			return false
		status_frame()                          # 8C:BA02
		if stopped():
			return false
		clear_map()                             # 8C:B2EA
		if stopped():
			return false
		put(ring_ACTOR, ring_BOY if cur else ring_DOG)   # the other character acting ($4C)
		status_draw(not cur)                    # 8D:A7B9 (the dog's) / 8D:9F56 (the boy's)
		if stopped():
			return false
		put(ring_SCREEN, 0)                     # the screen on, brightening a step a frame to full
		put(ring_SCREEN_TARGET, 0x800F)
		cur = not cur                           # JMP $AD91 / JMP $A50F: the other character's loop from its head
	return false


## 90:817B: an object's script record (its start, cursor and bank from the record in bank $C4), the tick count
## cleared and the duration 1.
func script_record(obj: int, record: int) -> void:
	var start := rom16(ring_SCRIPT_RECORDS | record)
	put(obj + ring_OBJECT_RESTART, start)
	put(obj, start)
	put(obj + ring_OBJECT_TICKS, 0)
	put8(obj + 2, h.rom8(ring_SCRIPT_RECORDS | ((record + 2) & 0xFFFF)))
	put8(obj + ring_OBJECT_DURATION, 1)


## 8D:AF6C: the screen's frame sprite (CD:4747 at x $A0, y $0E, flags $36), drawn by 80:9032.
func status_frame_sprite() -> void:
	put(ring_EMIT_RECORD, ring_STATUS_FRAME_SPRITE & 0xFFFF)
	put(ring_EMIT_RECORD + 2, ring_STATUS_FRAME_SPRITE >> 16)
	put(ring_EMIT_FLAGS, 0x0036)
	put(ring_EMIT_X, 0x00A0)
	put(ring_EMIT_Y, 0x000E)
	SpriteSystem.run(h, 0x809032)


## 8C:BA02: the brightness step (8E:E5BD: toward the target $0B83 while it is active and the screen is not
## blanked), the music fade step (8C:89B7), the frame wait.
func status_frame() -> void:
	var target := word(ring_SCREEN_TARGET)
	if not (word(ring_SCREEN) & 0x0080) and (target & 0x8000):
		var level := target & 0xFF
		var current := byte(ring_SCREEN)
		if current != level:
			current += 1 if level > current else -1
			put8(ring_SCREEN, current)
		if current == level:
			put(ring_SCREEN_TARGET, 0)
	Small.run(h, 0x8C89B7)
	if stopped():
		return
	wait_frame()


## 8D:9F56: the status screen's draw: its text records' layouts, the map buffer from the PPU product (8C:B3B2), the
## screen's panel (8C:BA0E) queued (8C:B397), its boxes opened (8C:B051). The dog's draw (8D:A7B9, `dog`) has the
## same shape.
func status_draw(dog := false) -> void:
	if refused(0x8DA7B9 if dog else 0x8D9F56):
		return
	for field in ring_STATUS_LAYOUT_A:
		put(int(field[0]), int(field[1]))
	h.mode_fill_multiplication_rows(ring_DATA_BANK)   # 8C:B3B2
	if stopped():
		return
	NameScreen.new(h).draw_panel(ring_DATA_BANK, 1, 4, 0x1E, 0x16)   # 8C:BA0E
	if stopped():
		return
	h.hud_upload_map()                      # 8C:B397
	for field in ring_STATUS_LAYOUT_B:
		put(int(field[0]), int(field[1]))
	h.text_box_open(ring_STATUS_FOOT_RECORD)   # 8C:B051
	if stopped():
		return
	for field in ring_STATUS_LAYOUT_C:
		put(int(field[0]), int(field[1]))
	h.text_box_open(ring_TITLE_RECORD)      # 8C:B051
	if stopped():
		return
	status_draw_rows(dog)


## 8D:A068: the status screen's two column boxes, the character's name with its possessive in the foot box, the
## rows' titles and numbers (8C:A198 text runs, 8C:A761 line feeds, 80:B255 numbers into the text buffer $2FF4).
## The screen is blanked while it draws: the NMIs of the frames the draw outlasts come inside it (status_nmi_point).
## The dog's rows (8D:A8CB, `dog`): no layout bit on the boxes, the dog's name, level, experience, threshold and
## stats, its own operand sites, and its left column (status_dog_column).
func status_draw_rows(dog := false) -> void:
	status_nmis = 0
	for field in ring_STATUS_LAYOUT_D:
		put(int(field[0]), int(field[1]))
	h.text_box_open(ring_STATUS_LEFT_RECORD)    # 8C:B051
	if stopped():
		return
	for field in ring_STATUS_LAYOUT_E:
		put(int(field[0]), int(field[1]))
	h.text_box_open(ring_STATUS_RIGHT_RECORD)   # 8C:B051
	if stopped():
		return
	if not dog:
		for rec in [ring_TITLE_RECORD, ring_STATUS_LEFT_RECORD, ring_STATUS_RIGHT_RECORD]:
			put(rec + ring_RECORD_FLAGS, word(rec + ring_RECORD_FLAGS) | ring_RECORD_WIDE)
	# the foot box: the character's name, then "s Status" (or "' Status" after a final s)
	var name_text := ring_DOG_NAME_TEXT if dog else ring_NAME_TEXT
	put(ring_TEXT_POINTER, name_text)
	put(ring_TEXT_POINTER + 1, 0x7E00 | (name_text >> 8))
	if not status_run(ring_STATUS_FOOT_RECORD):
		return
	put(ring_TEXT_POINTER, name_text)
	var length: int = NameScreen.new(h).name_length()     # 80:B159
	var last: int = h.rd16(0x7E0000 | w16(name_text + length - 1))
	var lower_s := ring_DOG_POSSESSIVE_LOWER_S if dog else ring_POSSESSIVE_LOWER_S
	var upper_s := ring_DOG_POSSESSIVE_UPPER_S if dog else ring_POSSESSIVE_UPPER_S
	if last == rom16(lower_s) or last == rom16(upper_s):
		ring_stop("%s (the possessive after a name ending in s: C5:213E) is not brought back"
				% ("8D:A977" if dog else "8D:A120"))
		return
	if not status_text(ring_STATUS_FOOT_RECORD, ring_STATUS_POSSESSIVE):
		return
	# the title box: the row titles, a line each
	for k in ring_STATUS_TITLES.size():
		if not status_text(ring_TITLE_RECORD, int(ring_STATUS_TITLES[k])):
			return
		if k + 1 < ring_STATUS_TITLES.size() and not status_line(ring_TITLE_RECORD):
			return
	# the four counters (24-bit, at $0AC6, $0AC9, $0ACC, $0ACF) right-aligned in the title box from x $10
	put(ring_TITLE_RECORD + ring_RECORD_PEN_Y, 0x0034)
	put(ring_TITLE_RECORD + ring_RECORD_PEN_X, 0x0010)
	put(ring_TITLE_RECORD + ring_RECORD_LEFT, 0x0010)
	for k in ring_STATUS_COUNTERS.size():
		var cell := int(ring_STATUS_COUNTERS[k])
		put(ring_EMIT_X, word(cell))
		put(ring_EMIT_Y, word(cell + 2) & 0x00FF)
		status_number_buffer()
		number_text()                       # 80:B255
		if k == 0:
			put(ring_TITLE_RECORD + ring_RECORD_FLAGS, word(ring_TITLE_RECORD + ring_RECORD_FLAGS) | ring_RECORD_RIGHT)
			put(ring_TITLE_RECORD + ring_RECORD_PEN_X, 0)
			put(ring_TITLE_RECORD + ring_RECORD_LEFT, 0)
		if not status_run(ring_TITLE_RECORD):
			return
		if k + 1 < ring_STATUS_COUNTERS.size() and not status_line(ring_TITLE_RECORD):
			return
	# the character's rows from the box's top: health / its maximum, then the character's two stats and its experience
	status_column_top(ring_TITLE_RECORD, true)
	put(ring_TITLE_RECORD + ring_RECORD_FLAGS, word(ring_TITLE_RECORD + ring_RECORD_FLAGS) | ring_RECORD_RIGHT)
	var actor := word(ring_ACTOR)
	put(ring_EMIT_X, word(actor + ring_CHARACTER_HEALTH))
	put(ring_EMIT_Y, 0)
	status_number_buffer()
	var end := number_text()                # 80:B255 (the exit X: the buffer's end)
	end = w16(word(ring_TEXT_POINTER) + end)
	put(end, rom16(ring_DOG_SLASH_OPERAND if dog else ring_SLASH_OPERAND))
	put(ring_TEXT_POINTER, w16(end + 1))
	var stats := word(actor + ring_CHARACTER_STATS)
	put(ring_EMIT_X, h.rd16(ring_DATA_BANK << 16 | w16(stats + ring_STATS_MAX_HEALTH)))
	number_text()                           # 80:B255
	put(ring_TEXT_POINTER, ring_NUMBER_TEXT)
	put(ring_TEXT_POINTER + 2, 0x007E)
	if not status_run(ring_TITLE_RECORD) or not status_line(ring_TITLE_RECORD):
		return
	put(ring_EMIT_X, h.rd16(ring_DATA_BANK << 16 | w16(stats + ring_STATS_SECOND)))
	put(ring_EMIT_Y, 0)
	number_text()                           # 80:B255 (at the text pointer the last run left)
	if not status_run(ring_TITLE_RECORD) or not status_line(ring_TITLE_RECORD):
		return
	status_number_buffer()
	put(ring_EMIT_X, h.rd16(ring_DATA_BANK << 16 | w16(stats + ring_STATS_EXPERIENCE)))
	put(ring_EMIT_Y, h.rd16(ring_DATA_BANK << 16 | w16(stats + ring_STATS_EXPERIENCE + 2)))
	number_text()                           # 80:B255
	if not status_run(ring_TITLE_RECORD) or not status_line(ring_TITLE_RECORD):
		return
	# the experience to the next level (below level 99): the next level's threshold less the experience
	var level := ring_DOG_LEVEL if dog else ring_LEVEL
	var experience := ring_DOG_EXPERIENCE if dog else ring_EXPERIENCE
	var next_level := ring_DOG_NEXT_LEVEL if dog else ring_NEXT_LEVEL
	if not negative(w16(word(level) - 99)):
		if dog:
			ring_stop("8D:AB49 (the dog's status screen at level 99: 8D:AB55) is not brought back")
		else:
			ring_stop("8D:A2F2 (the status screen at level 99: 8D:A2FE) is not brought back")
		return
	var low: int = h.rd16(next_level) - word(experience)
	var borrow := 1 if low < 0 else 0
	put(ring_EMIT_X, w16(low))
	put(ring_EMIT_Y, w16(h.rd16(next_level + 2) - word(experience + 2) - borrow))
	status_number_buffer()
	number_text()                           # 80:B255
	if not status_run(ring_TITLE_RECORD) or not status_line(ring_TITLE_RECORD):
		return
	# the two bars' ends: a dash at x 0 on the lines y $2A and y $5E
	put(ring_TITLE_RECORD + ring_RECORD_LETTER_GAP, 0)
	put(ring_TITLE_RECORD + ring_RECORD_PEN_X, 0)
	put(ring_TITLE_RECORD + ring_RECORD_PEN_Y, 0x002A)
	put(ring_TITLE_RECORD + ring_RECORD_FLAGS, word(ring_TITLE_RECORD + ring_RECORD_FLAGS) & ~ring_RECORD_RIGHT)
	var bar_text := ring_DOG_STATUS_BAR if dog else ring_STATUS_BAR
	var dashes: Array = ring_DOG_DASH_OPERANDS if dog else ring_DASH_OPERANDS
	put(ring_TEXT_POINTER, bar_text & 0xFFFF)
	put(ring_TEXT_POINTER + 2, bar_text >> 16)
	for k in 2:
		if k == 1:
			put(ring_TITLE_RECORD + ring_RECORD_PEN_X, 0)
			put(ring_TITLE_RECORD + ring_RECORD_PEN_Y, 0x005E)
			put(ring_TEXT_POINTER, bar_text & 0xFFFF)
		if not status_run(ring_TITLE_RECORD):
			return
		put(ring_TITLE_RECORD + ring_RECORD_PEN_X, w16(word(ring_TITLE_RECORD + ring_RECORD_PEN_X) - 1))
		if not status_char(ring_TITLE_RECORD, rom16(int(dashes[k]))):
			return
	# the left column: the weapon in hand and the three worn pieces (their names, a line each)
	put(ring_TEXT_POINTER + 2, ring_NAME_BANK)
	if dog:
		if not status_dog_column():
			return
	for k in (0 if dog else ring_STATUS_WORN.size()):
		var item := word(int(ring_STATUS_WORN[k]))
		if k == 0:
			if item == 0:
				ring_stop("8D:A39D (an empty hand in the status screen) is not brought back")
				return
			put(ring_TEXT_POINTER, rom16(ring_ITEM_NAMES_LONG + rom16(ring_ITEM_INDEX + item)))
			if not status_run(ring_STATUS_LEFT_RECORD):
				return
		elif item != 0:
			ring_stop("8D:A%03X (a worn piece's name in the status screen: C4:0004) is not brought back"
					% [0x3A9, 0x3BF, 0x3D5][k - 1])
			return
		if k + 1 < ring_STATUS_WORN.size() and not status_line(ring_STATUS_LEFT_RECORD):
			return
	# the right column: the stat titles, then their values right-aligned from the box's top
	for k in ring_STATUS_STAT_TITLES.size():
		if not status_text(ring_STATUS_RIGHT_RECORD, int(ring_STATUS_STAT_TITLES[k])):
			return
		if not status_line(ring_STATUS_RIGHT_RECORD):
			return
	put(ring_TEXT_POINTER, ring_NUMBER_TEXT)
	put(ring_TEXT_POINTER + 2, 0x007E)
	status_column_top(ring_STATUS_RIGHT_RECORD, false)
	put(ring_STATUS_RIGHT_RECORD + ring_RECORD_FLAGS, word(ring_STATUS_RIGHT_RECORD + ring_RECORD_FLAGS) | ring_RECORD_RIGHT)
	for cell in (ring_DOG_STATUS_STATS if dog else ring_STATUS_STATS):
		put(ring_TEXT_POINTER, ring_NUMBER_TEXT)
		put(ring_EMIT_X, word(int(cell)))
		put(ring_EMIT_Y, 0)
		number_text()                       # 80:B255
		if not status_run(ring_STATUS_RIGHT_RECORD) or not status_line(ring_STATUS_RIGHT_RECORD):
			return


## 8D:ABD8: the dog's left column: its worn piece's name (none worn: an empty line), a line feed, the attack level's
## title, then the attack level and the hundredths of its progress ((progress x 100) >> 8, the hardware multiplier)
## after a colon, right-aligned on the title's line. Returns false when stopped.
func status_dog_column() -> bool:
	if word(ring_DOG_WORN) != 0:
		ring_stop("8D:ABE5 (the dog's worn piece's name in its status screen: C4:0004) is not brought back")
		return false
	if not status_line(ring_STATUS_LEFT_RECORD):
		return false
	if not status_text(ring_STATUS_LEFT_RECORD, ring_DOG_ATTACK_TITLE):
		return false
	status_number_buffer()
	put(ring_EMIT_X, byte(ring_DOG_ATTACK_LEVEL))
	put(ring_EMIT_Y, 0)
	var written := number_text()            # 80:B255 (the exit Y: the characters written)
	var colon := w16(word(ring_TEXT_POINTER) + written)
	put(colon, rom16(ring_DOG_COLON_OPERAND))
	put(ring_TEXT_POINTER, w16(colon + 1))
	h.mode_io(ring_DATA_BANK, h.mode_MULTIPLICAND, byte(ring_DOG_ATTACK_PROGRESS) | 0x6400, 2, ring_DOG_PERCENT_SITE)
	put(ring_EMIT_X, (h.rd16((ring_DATA_BANK << 16) | h.mode_PRODUCT) >> 8) & 0xFF)
	put(ring_EMIT_Y, 0)
	number_text()                           # 80:B255
	put(ring_TEXT_POINTER, ring_NUMBER_TEXT)
	var flags := ring_STATUS_LEFT_RECORD + ring_RECORD_FLAGS
	put(flags, word(flags) | ring_RECORD_RIGHT)
	if not status_run(ring_STATUS_LEFT_RECORD):
		return false
	put(flags, word(flags) & ~ring_RECORD_RIGHT)
	return true


## A box's pen back at its top-left corner (the pen's y to the box's top, its x to 0, and its left edge to 0 when
## `left`).
func status_column_top(rec: int, left: bool) -> void:
	put(rec + ring_RECORD_PEN_Y, word(rec + ring_RECORD_TOP))
	put(rec + ring_RECORD_PEN_X, 0)
	if left:
		put(rec + ring_RECORD_LEFT, 0)


func status_number_buffer() -> void:
	put(ring_TEXT_POINTER, ring_NUMBER_TEXT)
	put(ring_TEXT_POINTER + 2, 0x007E)


## a text run of the stream at `bus` (bank $C5 text) in the record
func status_text(rec: int, bus: int) -> bool:
	put(ring_TEXT_POINTER, bus & 0xFFFF)
	put(ring_TEXT_POINTER + 2, bus >> 16)
	return status_run(rec)


## 8C:A198 at the record, then the draw's NMI point
func status_run(rec: int) -> bool:
	h.text_run(rec)
	if stopped():
		return false
	status_nmi_point()
	return not stopped()


# status_line: 8C:A761 (below) with a line feed
func status_line(rec: int) -> bool:
	return status_char(rec, 0x000A)


## 8C:A761: the character `code` (A) put at the text record `rec` (Y) by its class (8C:A8BC's glyphs, the control
## codes by their table), then the draw's NMI point
func status_char(rec: int, code: int) -> bool:
	h.text_put_char(rec, code)
	if stopped():
		return false
	status_nmi_point()
	return not stopped()


## The status screen draws blanked and outlasts frames: their NMIs come inside the draw (a CPU-time race: the
## recorded clock's NMI-wait column decides on the check path; the native clock's guess is one NMI every
## ring_STATUS_NMI_SPACING text calls). Blanked, the NMI changes no picture and ships no queued request. The last
## of those frames ends in the loop's set-up after its colour loads (ring_LEAVE_LAST; status_loop takes it).
func status_nmi_point() -> void:
	status_nmis += 1
	h.interrupt_point("ring_overrun", ring_LEAVE_LAST | (1 if status_nmis % ring_STATUS_NMI_SPACING == 0 else 0))


## 8E:E53B: the screen fades out: from its brightness one step a frame (the blank bit kept), then blanked (80:85D8).
func fade_out() -> void:
	if refused(0x8EE53B):
		return
	put(ring_FADE_LEVEL, word(ring_SCREEN) & 0x000F)
	while true:
		wait_frame()
		if stopped():
			return
		var screen := (word(ring_SCREEN) & 0x0080) | word(ring_FADE_LEVEL)
		put(ring_SCREEN, screen)
		if negative(screen):
			break
		put(ring_FADE_LEVEL, w16(word(ring_FADE_LEVEL) - 1))
		if word(ring_FADE_LEVEL) == 0:
			break
	put(ring_FADE_LEVEL, 0)
	blank_screen()                          # 80:85D8


## 80:85D8: a frame, the NMI hook back to the plain return (80:857F), the screen blanked, a frame, no frame work.
func blank_screen() -> void:
	if refused(0x8085D8):
		return
	wait_frame()
	if stopped():
		return
	put(ring_NMI_HOOK_HIGH, 0x8085)         # 80:857F
	put(ring_NMI_HOOK, 0x858B)
	put(ring_SCREEN, 0x008F)
	wait_frame()
	if stopped():
		return
	put(ring_FRAME_WORK, 0)


## 8C:B2EA: the map buffer filled from the PPU product (8C:B3B2) and queued to VRAM (8C:B397).
func clear_map() -> void:
	if refused(0x8CB2EA):
		return
	h.mode_fill_multiplication_rows(ring_DATA_BANK)
	if stopped():
		return
	h.hud_upload_map()


## 8E:A456: the weapon ring's handler: per entry the frame, the entry's name and (for a weapon) the attack of the
## weapon in hand and of the entry's weapon, `a->b`, in the title box; then the input. After the first input the
## ring keeps flag bit 1 (Y then leaves only when no entry is marked).
func weapon_handler() -> int:
	if refused(0x8EA456):
		return 0
	while true:
		frame()                             # 8E:AE85
		if stopped():
			return 0
		h.text_window_fill(ring_TITLE_RECORD, 0, 0x8EA461)   # 8C:B2F2
		if stopped():
			return 0
		var list := word(ring_LIST)
		var entry := word(list + ring_LIST_ENTRIES + 2 * word(list + ring_LIST_CURSOR))
		var record := rom16(ring_ENTRY_RECORDS + entry)
		put(ring_TEXT_POINTER, rom16(ring_RECORD_TEXT + record))
		put(ring_TEXT_POINTER + 2, ring_NAME_BANK)
		h.text_run(ring_TITLE_RECORD)       # 8C:A198
		if stopped():
			return 0
		nmi_before_last_request()
		if stopped():
			return 0
		put(ring_TITLE_LAYOUT, word(ring_TITLE_LAYOUT) | 0x0020)
		var weapon := rom16(ring_RECORD_COMMAND + record)
		if weapon != ring_NO_WEAPON:
			# the attack of the weapon in hand, the arrow, the attack of the entry's weapon, into the text buffer
			put(ring_EMIT_X, rom16(ring_ITEM_STATS + rom16(ring_ITEM_INDEX + word(ring_WEAPON_IN_HAND))))
			put(ring_EMIT_Y, 0)
			put(ring_TEXT_POINTER, ring_NUMBER_TEXT)
			put(ring_TEXT_POINTER + 2, 0x007E)
			var written := number_text()    # 80:B255
			put(w16(ring_NUMBER_TEXT + written), ring_ARROW_CHARACTER)
			put(ring_TEXT_POINTER, w16(word(ring_TEXT_POINTER) + written + 1))
			put(ring_EMIT_X, rom16(ring_ITEM_STATS + rom16(ring_ITEM_INDEX + weapon)))
			put(ring_EMIT_Y, 0)
			number_text()                   # 80:B255
			put(ring_TEXT_POINTER, ring_NUMBER_TEXT)
			h.text_run(ring_TITLE_RECORD)   # 8C:A198
			if stopped():
				return 0
		put(ring_TITLE_LAYOUT, word(ring_TITLE_LAYOUT) & ~0x0020)
		if weapon == ring_NO_WEAPON:
			put(ring_FLAGS, word(ring_FLAGS) & ~0x0002)
		var answer := input()               # 8E:ADBC
		if stopped():
			return 0
		put(ring_FLAGS, word(ring_FLAGS) | 0x0002)
		if not bool(answer.leave):
			continue
		if int(answer.value) & 0x0040:
			weapon_take(weapon)             # 8E:A514
			return 0
		return int(answer.value)
	return 0


## 8E:A514 -> 8E:91AC: B on the weapon ring (the entry marked already, or the ring without a mark): the sound $12
## (8C:8662), the entry's weapon (the item of its record) stored for play ($7E2441) and the ring left straight to
## play (8E:AD67, no closing spin). The empty hand ($1A: 8E:9A2F, which comes back to the ring) is not brought back.
func weapon_take(weapon: int) -> void:
	sound(0x12)                             # 8C:8662
	if stopped():
		return
	if weapon == ring_NO_WEAPON:
		ring_stop("8E:9A2F (B on the weapon ring's empty hand: item $1A) is not brought back")
		return
	put(ring_TAKEN_WEAPON, weapon)          # 8E:91E8
	ring_leave_to_play()                    # 8E:AD67


## The weapon ring's name overruns its frame: the frame's NMI comes while the name's last VRAM request is being
## queued (80:8650 before it moves the queue's end $013D), so that NMI ships the queue without the last request.
func nmi_before_last_request() -> void:
	var end := word(ring_VRAM_QUEUE_END)
	put(ring_VRAM_QUEUE_END, (end - ring_VRAM_REQUEST) & 0x01FF)
	h.interrupt_point("ring_overrun", 1)
	put(ring_VRAM_QUEUE_END, end)


## 80:B255: the number at dp $02 (32 bits) as decimal characters at the text pointer [$22] (digits '0' + n, a
## space before each group of three, no leading zeros, a 0 after the last); returns the characters written.
func number_text() -> int:
	if refused(0x80B255):
		return 0
	var at := word(ring_TEXT_POINTER) | (byte(ring_TEXT_POINTER + 2) << 16)
	if word(ring_EMIT_X) == 0 and word(ring_EMIT_Y) == 0:
		h.store(at, 0x0030, 2)              # "0" and the end
		return 1
	number_bcd()                            # 80:B2B9
	var written := 0
	var k := 6                              # the BCD bytes $06..$0B, the highest first
	while true:
		k -= 1
		if byte(ring_BCD + k) != 0:
			break
	var high_digit := (byte(ring_BCD + k) & 0xF0) != 0
	while true:
		var pair := byte(ring_BCD + k)
		if high_digit:
			h.store(text_at(at, written), 0x30 + (pair >> 4), 1)
			written += 1
			if k == 1 or k == 4:
				h.store(text_at(at, written), 0x20, 1)
				written += 1
		high_digit = true
		h.store(text_at(at, written), 0x30 + (pair & 0x0F), 1)
		written += 1
		if k == 3:
			h.store(text_at(at, written), 0x20, 1)
			written += 1
		k -= 1
		if k < 0:
			break
	h.store(text_at(at, written), 0x00, 1)
	return written

static func text_at(at: int, offset: int) -> int:
	return (at & 0xFF0000) | ((at + offset) & 0xFFFF)


## 80:B2B9: the 32-bit number at dp $02 as twelve BCD digits at dp $06..$0B: for every set bit (from the top of
## the high word, then of the low word) the BCD value of its power of two (the tables 80:B370 / B330 / B310, by
## the bit) added in decimal.
func number_bcd() -> void:
	if refused(0x80B2B9):
		return
	put(ring_BCD, 0)
	put(ring_BCD + 2, 0)
	put(ring_BCD + 4, 0)
	for half in [[ring_EMIT_Y, -2], [ring_EMIT_X, 0x1E]]:
		var bits := word(int(half[0]))
		var index := int(half[1])
		while bits != 0:
			index += 2
			var top := (bits & 0x8000) != 0
			bits = (bits << 1) & 0xFFFF
			if not top:
				continue
			var low := bcd_add(word(ring_BCD), rom16(ring_BCD_LOW + index), 0)
			put(ring_BCD, int(low[0]))
			var middle := bcd_add(word(ring_BCD + 2), rom16(ring_BCD_MIDDLE + index), int(low[1]))
			put(ring_BCD + 2, int(middle[0]))
			if int(half[1]) < 0:
				var high := bcd_add(word(ring_BCD + 4), rom16(ring_BCD_HIGH + index), int(middle[1]))
				put(ring_BCD + 4, int(high[0]))
			elif int(middle[1]) != 0:
				put(ring_BCD + 4, w16(word(ring_BCD + 4) + 1))   # a binary step of the top word

## A 16-bit decimal add with carry in, as the processor does it digit by digit: [sum, carry out].
static func bcd_add(a: int, b: int, carry: int) -> Array:
	var sum := 0
	for shift in [0, 4, 8, 12]:
		var digit: int = ((a >> shift) & 0xF) + ((b >> shift) & 0xF) + carry
		if digit > 9:
			digit += 6
		carry = 1 if digit > 0xF else 0
		sum |= (digit & 0xF) << shift
	return [sum, carry]


## 8E:ADBC: frames until a button; Right spins the ring (and the handler shows the new entry), Y leaves the ring.
func input() -> Dictionary:
	if refused(0x8EADBC):
		return {"leave": false, "value": 0}
	while true:
		frame()                             # 8E:AE85
		if stopped():
			return {"leave": false, "value": 0}
		var pressed := word(ring_PRESSED)
		if pressed == 0:
			continue
		if pressed & 0x0200:
			spin_back()                     # 8E:AFF4
			return {"leave": false, "value": 0}
		if pressed & 0x0100:
			spin()                          # 8E:AF1E
			return {"leave": false, "value": 0}
		if pressed & 0x0400:
			if table_word(0) == 1:
				continue                    # one ring: Down does nothing
			return {"leave": true, "value": 0x0001}
		if pressed & 0x0800:
			if table_word(0) == 1:
				continue
			return {"leave": true, "value": 0x0002}
		if pressed & 0x8000:
			# 8E:AE05: B: the B press cleared; on a ring with flag bit 1 B marks the entry
			clear_pressed(0x8000)
			if word(ring_FLAGS) & 0x0002:
				# 8E:AE13: the cursor's entry not the marked one: it becomes the marked one and the input goes on;
				# the marked one again: the mark is taken back and B answers
				var cursor := word(word(ring_LIST) + ring_LIST_CURSOR)
				var marked := mark_after_b(word(ring_SELECTED), cursor)
				put(ring_SELECTED, marked)
				if marked == cursor:
					continue                # JMP $ADBC
			return {"leave": true, "value": 0x0040}
		if pressed & 0x4000:
			# 8E:AE34: Y leaves: the Y press cleared (80:8597), then the latch's bits of the ring flags
			clear_pressed(0x4000)
			var cleared := word(ring_FLAGS)
			if cleared & 0x0002:
				# 8E:AE42: an entry marked: Y takes the mark back and the input goes on; none marked: Y leaves
				# (the latch cleared by the mark's word, $FFFF: every button)
				if not negative(word(ring_SELECTED)):
					put(ring_SELECTED, 0xFFFF)
					continue                # JMP $ADBC
				cleared = word(ring_SELECTED)
			clear_pressed(cleared)          # 8E:AE50
			return {"leave": true, "value": 0x0000}
		# 8E:AE59: any other button: X switches to the other character's ring when that character can take it
		if word(ring_FLAGS) & 0x0001:
			continue
		if word((word(ring_OWNER) ^ ring_OTHER_CHARACTER) + 0x10) & 0x1021:
			continue
		if (word(ring_PRESSED) & 0x0040) == 0:
			continue
		# 8E:AE79: X: the X press cleared, the other character's ring
		clear_pressed(0x0040)
		return {"leave": true, "value": 0x0020}
	return {"leave": false, "value": 0}


## 8E:AE13: the marked entry ($FFFF: none) after B on the entry `cursor`: that entry when another one (or none) was
## marked, $FFFF when it was the marked one (the mark is taken back and B answers).
static func mark_after_b(marked: int, cursor: int) -> int:
	return 0xFFFF if cursor == marked else cursor


## 80:8597: the given buttons out of the pressed latch.
func clear_pressed(buttons: int) -> void:
	put(ring_PRESSED, word(ring_PRESSED) & ~buttons)


# ================================================================================================== the frames
## The field's object runners while the ring has flag bit 0 (8E:AE8D and the like).
func field_scripts() -> void:
	if word(ring_FLAGS) & 0x0001:
		for slot in ring_FIELD_SCRIPTS:
			h.run_scripts(slot)
			if stopped():
				return

## The sprite pass and the frame wait every ring frame ends with.
func frame_end() -> void:
	SpriteSystem.run(h, 0x8096BA)
	if stopped():
		return
	SpriteSystem.run(h, 0x8FC5B3)
	if stopped():
		return
	SpriteSystem.run(h, 0x8096BA)
	if stopped():
		return
	overrun_point()
	if stopped():
		return
	Small.run(h, 0x808FED)
	if stopped():
		return
	wait_frame()

## 8E:AE85
func frame() -> void:
	if refused(0x8EAE85):
		return
	field_scripts()
	if stopped():
		return
	map_step()                              # 90:987B
	if stopped():
		return
	centre_sprite()                         # 8E:B520
	if stopped():
		return
	place_icons()                           # 8E:B33D
	if stopped():
		return
	frame_end()


## 90:987B: the map pass's camera, its camera mode's scroll copy, the background streaming and the map edits (no
## palette, edit schedule, animation or shake steps while the ring is open).
func map_step() -> void:
	if refused(0x90987B):
		return
	put(ring_MAP_EDIT_X, 0)
	put(ring_MAP_EDIT_Y, 0)
	MapSystem.run(h, 0x909E98)
	if stopped():
		return
	var target := rom16(ring_CAMERA_MODES + 2 * word(0x241F))
	match target:
		0x9A9D, 0x9B7A, 0x9B93:
			MapSystem.run(h, 0x900000 | target)
		ring_WAVE_MODE:
			wave_camera()
		_:
			ring_stop("90:9889 (the camera mode 90:%04X) is not brought back" % target)
			return
	if stopped():
		return
	MapSystem.run(h, 0x9098FF)
	if stopped():
		return
	MapSystem.run(h, 0x90A4AB)


## 90:9D4A: the camera mode of the waving background: the scroll copies from the camera (y one less), then the
## line table the HDMA does not read now ($151C or $1540 by $151A, dp $0C): from its second word, per entry of the
## two step tables (90:9DD4 and 90:9DDE, a negative step ends them) the middle word of (camera x + the wave phase
## $0B19, ten bits) times the step (80:AD27) at +$0C and at +$18; then from its second word again the line counts
## of 90:9DCA less the camera y while within 0..$DE, and $FFFF after them.
func wave_camera() -> void:
	var camera_y := word(ring_CAMERA_Y)
	put(ring_BG1_SCROLL_Y, w16(camera_y - 1))
	put(ring_BG2_SCROLL_Y, w16(camera_y - 1))
	var camera_x := word(ring_CAMERA_X)
	put(ring_BG1_SCROLL_X, camera_x)
	put(ring_BG2_SCROLL_X, camera_x)
	var table := ring_WAVE_TABLE_A
	if word(ring_WAVE_TABLE_SHOWN) == ring_WAVE_TABLE_A:
		table = ring_WAVE_TABLE_B
	put(ring_WAVE_TABLE, table)
	put(ring_WAVE_PHASE, (word(ring_WAVE_SHIFT) + camera_x) & 0x03FF)
	var y := (table + 2) & 0xFFFF
	var x := 2
	while true:
		put(ring_FACTOR, word(ring_WAVE_PHASE))
		var step := rom16(ring_WAVE_STEPS_A + x)
		if negative(step):
			break
		product_wide(step)                  # 80:AD27
		put(ring_WAVE_TABLE + y, word(ring_PRODUCT_MIDDLE))
		put(ring_FACTOR, word(ring_WAVE_PHASE))
		product_wide(rom16(ring_WAVE_STEPS_B + x))   # 80:AD27
		put(0x0018 + y, word(ring_PRODUCT_MIDDLE))
		x += 2
		y = (y + 2) & 0xFFFF
	x = 2
	y = (table + 2) & 0xFFFF
	while true:
		var line := rom16(ring_WAVE_LINES + x)
		if negative(line):
			break
		line = w16(line - word(ring_CAMERA_Y))
		if negative(line) or line >= 0x00DF:
			break
		put(y, line)
		x += 2
		y = (y + 2) & 0xFFFF
	put(y, 0xFFFF)


## 80:AD27: the 32-bit product of A (16 bits) and the word at dp $06 into dp $02..$05: the low byte's product
## (80:ACF4) kept at dp $16/$18, the high byte's added a byte up.
func product_wide(a: int) -> void:
	product_byte(a & 0x00FF)                # 80:ACF4
	put(0x0016, word(0x0002))
	put(0x0018, word(0x0004))
	product_byte((a >> 8) & 0x00FF)         # 80:ACF4
	var low := (word(0x0001) & 0xFF00) + word(0x0016)
	var carry := 1 if low > 0xFFFF else 0
	put(0x0004, word(0x0018) + word(0x0003) + carry)
	put(0x0002, low)


## 80:ACF4: the 24-bit product of the byte `a` and the word at dp $06 into dp $02..$04 (dp $05 cleared, dp $12
## keeps `a`), by the hardware multiplier's two byte products: the high byte's at dp $03, the low byte's added.
func product_byte(a: int) -> void:
	put(0x0004, 0)
	put(0x0002, 0)
	put(ring_SCRATCH, a)
	put(0x0003, a * (word(ring_FACTOR) >> 8))
	var sum := a * (word(ring_FACTOR) & 0x00FF) + word(0x0002)
	put(0x0002, sum)
	if sum > 0xFFFF:
		put(0x0004, word(0x0004) + 1)


## 8E:B520: the sprite at the ring's centre, three quarters of the radius above the centre.
func centre_sprite() -> void:
	if refused(0x8EB520):
		return
	var x := w16(word(ring_CENTRE_X) - word(ring_CAMERA_X))
	put(ring_EMIT_X, x)
	var lift := (product_of(swap16(word(ring_RADIUS)) | 0x0003) >> 2) & 0xFFFF
	put(ring_SCRATCH, lift)
	var centre_y := word(ring_CENTRE_Y)
	var borrow := 1 if centre_y < lift else 0       # the second subtraction takes the first one's borrow
	put(ring_EMIT_Y, w16(centre_y - lift - word(ring_CAMERA_Y) - borrow))
	put(ring_EMIT_FLAGS, 0x003C)
	put(ring_EMIT_RECORD, ring_CENTRE_SPRITE & 0xFFFF)
	put(ring_EMIT_RECORD + 2, ring_CENTRE_SPRITE >> 16)
	SpriteSystem.run(h, 0x809032)


## 8E:B33D: the icons at their places on the ring: icon k at the angle (ring turn - k's share of the turn), x from
## the sine and y from the cosine (a quarter turn on) of the sine table, the y axis squashed to 3/4; each icon's
## script steps, then its sprite (the marked entry blinks).
func place_icons() -> void:
	if refused(0x8EB33D):
		return
	var list := word(ring_LIST)
	var count := word(list + ring_LIST_COUNT)
	put(ring_ICON_TOTAL, count)
	put(ring_ICON_COUNT, 0)
	put(ring_ICON_OBJECT, ring_ICONS)
	var radius := word(ring_RADIUS)
	var k := 0
	while true:
		var share := position_angle(k, count)
		var index := (w16(word(ring_ANGLE) - share) << 1) & 0x01FF
		# x: the sine at the icon's angle
		var sine := rom16(ring_SINE + index)
		var dx := 0
		if not negative(sine):
			dx = swap16((product_of(swap16(sine >> 1) | radius) << 1) & 0xFFFF) & 0x01FF
			put(ring_EMIT_X, w16(word(ring_CENTRE_X) - dx))
		else:
			put(ring_SCRATCH, index)
			var magnitude := (w16(-sine) >> 1) & 0x00FF
			dx = swap16((product_of(swap16(magnitude) | radius) << 1) & 0xFFFF) & 0x01FF
			put(ring_EMIT_X, w16(dx + word(ring_CENTRE_X)))
		index = (index + 0x0080) & 0x01FF
		# y: the cosine, 3/4 of it
		var cosine := rom16(ring_SINE + index)
		var magnitude_y := (cosine >> 1) if not negative(cosine) else (w16(-cosine) >> 1)
		var high := product_of(swap16(magnitude_y) | radius) & 0xFF00
		var dy := (product_of(high | 0x0003) >> 1) & 0x01FF
		if not negative(cosine):
			put(ring_EMIT_Y, w16(word(ring_CENTRE_Y) - dy))
		else:
			put(ring_EMIT_Y, w16(dy + word(ring_CENTRE_Y)))
		# the icon's script, then its sprite at the place on screen
		var icon := word(ring_ICON_OBJECT)
		h.run_scripts(icon)                 # 90:80D2
		if stopped():
			return
		var place_x := word(ring_EMIT_X)
		var place_y := word(ring_EMIT_Y)
		put(ring_EMIT_X, w16(place_x - word(ring_CAMERA_X) + word(ring_SHIFT_X)))
		put(ring_EMIT_Y, w16(place_y - word(ring_CAMERA_Y) + word(ring_SHIFT_Y)))
		if word(ring_FLAGS) & 0x007C:
			icon_mark(k)                    # 8E:B458
			if stopped():
				return
		if k != word(ring_SELECTED) or (word(ring_FRAME) & 0x0008) != 0:
			put(ring_EMIT_FLAGS, 0x0030)
			emit_object(icon)               # 90:81BD
			if stopped():
				return
		put(ring_EMIT_Y, place_y)
		put(ring_EMIT_X, place_x)
		put(ring_ICON_OBJECT, w16(icon + ring_ICON_STEP))
		k += 1
		if k == count:
			return
		put(ring_ICON_COUNT, k)


## 8E:B458: the mark beside icon `k` on a ring with flags $7C: on a ring with flag $40 the entry's command equal to
## the weapon in hand; on a ring with flag $08 the entry's item worn (one of $0AC0 / $0AC4 / $0AC2: the first mark;
## $0ABE: the mark of the armour by $2363); the mark's sprite at the icon's place (80:9032).
func icon_mark(k: int) -> void:
	var list := word(ring_LIST)
	var entry := word(list + ring_LIST_ENTRIES + 2 * k)
	var command := rom16(ring_RECORD_COMMAND + rom16(ring_ENTRY_RECORDS + entry))
	put(ring_SCRATCH, command)
	var flags := word(ring_FLAGS)
	var mark := -1
	if flags & 0x0040:
		if word(ring_WEAPON_IN_HAND) == command:
			mark = 0
	elif flags & 0x0008:
		var kind := rom16(ring_WORN_KINDS + command)
		if kind == word(0x0AC0) or kind == word(0x0AC4) or kind == word(0x0AC2):
			mark = 0
		elif kind == word(0x0ABE):
			mark = rom16(ring_MARK_OF_ARMOUR + word(0x2363))
	if mark < 0:
		return
	put(ring_EMIT_RECORD, rom16(ring_MARK_RECORDS + mark))
	put(ring_EMIT_RECORD + 1, rom16(ring_MARK_RECORDS + 1 + mark))
	put(ring_EMIT_FLAGS, rom16(ring_MARK_FLAGS + mark) | 0x0030)
	SpriteSystem.run(h, 0x809032)


## 90:81BD: an object's sprite (its record, bank and attribute bits into the emit's cells), drawn by 80:9032.
func emit_object(obj: int) -> void:
	var record := word(obj + ring_OBJECT_SPRITE)
	if record == 0:
		return
	put(ring_EMIT_RECORD, record)
	put8(ring_EMIT_RECORD + 2, byte(obj + ring_OBJECT_SPRITE + 2))
	put8(ring_EMIT_FLAGS, byte(ring_EMIT_FLAGS) | byte(obj + ring_OBJECT_ATTRIBUTE))
	SpriteSystem.run(h, 0x809032)


## 8E:B0CF: the opening: the ring shrinks from radius $FC by 10 a frame while it turns back 4 a frame, to the cursor's
## angle, then one frame at radius $28 before it rests at $2A.
func open_spin() -> void:
	if refused(0x8EB0CF):
		return
	sound(1)
	put(ring_RADIUS, 0x00FC)
	var list := word(ring_LIST)
	put(ring_ANGLE, w16(position_angle(word(list + ring_LIST_CURSOR), word(list + ring_LIST_COUNT)) + 0x0054))
	while true:
		map_step()
		if stopped():
			return
		place_icons()
		if stopped():
			return
		frame_end()
		if stopped():
			return
		var radius := w16(word(ring_RADIUS) - 0x000A)
		if negative(radius - 0x002A):
			break
		put(ring_RADIUS, radius)
		put(ring_ANGLE, (word(ring_ANGLE) - 4) & 0x00FF)
	put(ring_ANGLE, position_angle(word(list + ring_LIST_CURSOR), word(list + ring_LIST_COUNT)))
	put(ring_RADIUS, 0x0028)
	map_step()
	if stopped():
		return
	place_icons()
	if stopped():
		return
	frame_end()
	put(ring_RADIUS, 0x002A)


## 8E:B1DA: the closing: the ring grows by 10 a frame while it turns on 4 a frame, until the radius would pass $FF.
func close_spin() -> void:
	if refused(0x8EB1DA):
		return
	sound(2)
	while true:
		var radius := w16(word(ring_RADIUS) + 0x000A)
		if not negative(radius - 0x00FF):
			return
		put(ring_RADIUS, radius)
		put(ring_ANGLE, (word(ring_ANGLE) + 4) & 0x00FF)
		field_scripts()
		if stopped():
			return
		map_step()
		if stopped():
			return
		place_icons()
		if stopped():
			return
		frame_end()
		if stopped():
			return


## 8E:B232: the switch spin onto a new ring: a frame at radius $15 a step behind the cursor's angle, a frame at
## radius $2A at the cursor's angle, a frame at radius $2C, then the ring rests at $2A.
func switch_spin() -> void:
	if refused(0x8EB232):
		return
	var list := word(ring_LIST)
	put(ring_RADIUS, 0x0015)
	put(ring_ANGLE, w16(position_angle(word(list + ring_LIST_CURSOR), word(list + ring_LIST_COUNT)) - 4))
	switch_frame()
	if stopped():
		return
	put(ring_RADIUS, 0x002A)
	list = word(ring_LIST)
	put(ring_ANGLE, position_angle(word(list + ring_LIST_CURSOR), word(list + ring_LIST_COUNT)))
	switch_frame()
	if stopped():
		return
	put(ring_RADIUS, 0x002C)
	switch_frame()
	if stopped():
		return
	put(ring_RADIUS, 0x002A)

## a frame of the switch spin: the field's runners (flag bit 0), the map step, the icons, the frame's end
func switch_frame() -> void:
	field_scripts()
	if stopped():
		return
	map_step()                              # 90:987B
	if stopped():
		return
	place_icons()                           # 8E:B33D
	if stopped():
		return
	frame_end()


## 8E:B19B: the step into the ring before the next ring: a frame at radius $15, the ring a step on (no first sprite
## pass: 8F:C5B3, 80:96BA, 80:8FED, the frame wait).
func step_in() -> void:
	if refused(0x8EB19B):
		return
	put(ring_RADIUS, 0x0015)
	put(ring_ANGLE, w16(word(ring_ANGLE) - 4))
	field_scripts()
	if stopped():
		return
	map_step()                              # 90:987B
	if stopped():
		return
	place_icons()                           # 8E:B33D
	if stopped():
		return
	SpriteSystem.run(h, 0x8FC5B3)
	if stopped():
		return
	SpriteSystem.run(h, 0x8096BA)
	if stopped():
		return
	overrun_point()
	if stopped():
		return
	Small.run(h, 0x808FED)
	if stopped():
		return
	wait_frame()


## 8E:AF1E: Right: the cursor one entry back (wrapping to the last), the ring turns 4 a frame toward the cursor's
## angle (no map step meanwhile); the spin sound when it arrives, a further spin when Right is pressed again.
func spin() -> void:
	if refused(0x8EAF1E):
		return
	spin_cursor_step()
	while true:
		field_scripts()
		if stopped():
			return
		centre_sprite()
		if stopped():
			return
		place_icons()
		if stopped():
			return
		frame_end()
		if stopped():
			return
		var next_angle := (word(ring_ANGLE) - 4) & 0x00FF
		put(ring_SCRATCH, next_angle)
		var left := (word(ring_TARGET) - next_angle) & 0x00FF
		if negative(left - 4):
			sound(3)
			if word(ring_PRESSED) & 0x0100:
				spin_cursor_step()
			else:
				put(ring_ANGLE, word(ring_TARGET))
				return
		put(ring_ANGLE, word(ring_SCRATCH))

## 8E:AFF4: Left: the cursor one entry on (after the last the first), the ring turns 4 a frame the other way toward
## the cursor's angle (no map step meanwhile); the spin sound when it arrives, a further step when Left is pressed
## again (8E:B085: its angle kept to a byte), else the ring rests on the cursor's angle.
func spin_back() -> void:
	if refused(0x8EAFF4):
		return
	spin_back_cursor_step(false)
	while true:
		field_scripts()
		if stopped():
			return
		centre_sprite()                     # 8E:B520
		if stopped():
			return
		place_icons()                       # 8E:B33D
		if stopped():
			return
		frame_end()
		if stopped():
			return
		var next_angle := (word(ring_ANGLE) + 4) & 0x00FF
		put(ring_SCRATCH, next_angle)
		var left := (next_angle - word(ring_TARGET)) & 0x00FF
		if negative(left - 4):
			sound(3)
			if word(ring_PRESSED) & 0x0200:
				spin_back_cursor_step(true)
			else:
				put(ring_ANGLE, word(ring_TARGET))   # 8E:B0C8
				return
		put(ring_ANGLE, word(ring_SCRATCH))   # 8E:B0C0

## the cursor one entry on (wrapping to the first) and the spin's target angle (`to_byte`: the angle's high byte
## dropped, as the held step 8E:B0BA does)
func spin_back_cursor_step(to_byte: bool) -> void:
	var list := word(ring_LIST)
	var cursor := w16(word(list + ring_LIST_CURSOR) + 1)
	if not negative(w16(cursor - word(list + ring_LIST_COUNT))):
		cursor = 0
	put(list + ring_LIST_CURSOR, cursor)
	var angle := position_angle(cursor, word(list + ring_LIST_COUNT))
	put(ring_TARGET, angle & 0x00FF if to_byte else angle)

func spin_cursor_step() -> void:
	var list := word(ring_LIST)
	var cursor := w16(word(list + ring_LIST_CURSOR) - 1)
	if negative(cursor):
		cursor = w16(word(list + ring_LIST_COUNT) - 1)
	put(list + ring_LIST_CURSOR, cursor)
	put(ring_TARGET, position_angle(cursor, word(list + ring_LIST_COUNT)))


# ================================================================================================ the icons
## 8E:AEBC: one icon object per ring entry from $06A3 on: its colour record in a sprite palette slot (90:CF10, the
## slot into the object's attribute), its script started (90:80CE); no entry marked.
func create_icons() -> void:
	if refused(0x8EAEBC):
		return
	var list := word(ring_LIST)
	var count := word(list + ring_LIST_COUNT)
	put(ring_ICON_COUNT, count)
	var icon := ring_ICONS
	var at := list
	while true:
		var entry := word(at + ring_LIST_ENTRIES)
		at += 2
		var record := rom16(ring_ENTRY_RECORDS + entry)
		var slot := palette_slot(rom16(ring_RECORD_PALETTE + record))
		put(icon + ring_OBJECT_ATTRIBUTE, slot)
		start_object(icon, rom16(ring_RECORD_SCRIPT + record))
		if stopped():
			return
		icon = w16(icon + ring_ICON_STEP)
		count = w16(word(ring_ICON_COUNT) - 1)
		put(ring_ICON_COUNT, count)
		if count == 0:
			break
	put(ring_SELECTED, 0xFFFF)


## 90:80CE: the object's script record (90:817B: start, bank), then one run of its script (90:80D2).
func start_object(obj: int, record: int) -> void:
	var start := rom16(ring_SCRIPT_RECORDS | record)
	put(obj + ring_OBJECT_RESTART, start)
	put(obj, start)
	put(obj + ring_OBJECT_TICKS, 0)
	put8(obj + 2, h.rom8(ring_SCRIPT_RECORDS | ((record + 2) & 0xFFFF)))
	put8(obj + ring_OBJECT_DURATION, 1)
	h.run_scripts(obj)


## 90:CF10: the sprite palette slot of a colour record: the slot already holding it, else the first free slot
## (the record loaded into it, 90:CFDB), else 0. Returns the slot's offset (0, 2, 4).
func palette_slot(record: int) -> int:
	if refused(0x90CF10):
		return 0
	for slot in [0, 2, 4]:
		if word(ring_PALETTE_SLOTS + slot) == record:
			return slot
	put(ring_SCRATCH, record)
	for slot in [0, 2, 4]:
		if word(ring_PALETTE_SLOTS + slot) == 0:
			put(ring_PALETTE_SLOTS + slot, record)
			load_palette(record, slot)
			return slot
	return 0


## 90:CFDB: 15 colours of a bank-$90 colour record (after its first colour) to sprite palette `slot` (colour
## slot x 8 + $81), queued for CGRAM (80:85FA).
func load_palette(record: int, slot: int) -> void:
	if refused(0x90CFDB):
		return
	put(ring_UPLOAD_COLOUR, 0x0001)
	put(ring_UPLOAD_SOURCE, w16(record + 2))
	put(ring_UPLOAD_SOURCE + 2, 0x0090)
	put(ring_UPLOAD_COLOUR, w16(slot * 8 + 0x0080 + 1))
	SpriteSystem.run(h, 0x8085FA, 0, 0x001E)


# ======================================================================================= the ring's set-up and end
## 90:CCD8: the field sprites' colour record to slot 8; every character whose bits $0300 are set takes palette 8;
## the three ring palette slots free.
func reset_sprite_palettes() -> void:
	if refused(0x90CCD8):
		return
	load_palette(ring_ICON_PALETTE & 0xFFFF, 8)
	var character := ring_CHARACTERS_FIRST
	while true:
		if word(character + 0x10) & 0x0300:
			put(character + ring_OBJECT_ATTRIBUTE, 0x0008)
		character = w16(character + ring_CHARACTER_STEP)
		if character == ring_BOY:
			break
	for slot in [0, 2, 4]:
		put(ring_PALETTE_SLOTS + slot, 0)


## 90:CC8C: the characters' palettes back: the colour staging word $6303 from $0F52, the staged sprite colours
## ($FE bytes from 7E:6289 to colour $81) queued, every character's attribute from its saved palette bits.
func restore_sprite_palettes() -> void:
	if refused(0x90CC8C):
		return
	put(0x6303, word(0x0F52))
	put(ring_UPLOAD_SOURCE, 0x6289)
	put(ring_UPLOAD_SOURCE + 2, 0x007E)
	put(ring_UPLOAD_COLOUR, 0x0081)
	SpriteSystem.run(h, 0x8085FA, 0, 0x00FE)
	var character := ring_CHARACTERS_FIRST
	while true:
		put(character + ring_OBJECT_ATTRIBUTE, word(character + 0x74) & 0x000E)
		character = w16(character + ring_CHARACTER_STEP)
		if character == ring_BOY:
			break


## 90:D013: the screen dims: the $6F staged colours from 7E:61A9 halved (each channel shifted down one bit), then
## queued for CGRAM from colour $11.
func dim_screen() -> void:
	if refused(0x90D013):
		return
	put(ring_UPLOAD_SOURCE, ring_DIM_FIRST)
	var cell := ring_DIM_FIRST
	for i in 0x6F:
		put(cell, (word(cell) >> 1) & 0x3DEF)
		cell += 2
	put(ring_UPLOAD_SOURCE + 2, 0x007E)
	put(ring_UPLOAD_COLOUR, 0x0011)
	SpriteSystem.run(h, 0x8085FA, 0, 0x00DE)


## 90:D043: the zone's colour records back into the staging buffer (from the zone's first animated record, at most
## seven of $20 bytes from the bank-$9D records), then the zone's colours queued for CGRAM from colour $10.
func zone_colours() -> void:
	if refused(0x90D043):
		return
	var first := word(0x2437)
	put(0x0F8C, first)
	var zone := word(0x8B) | (byte(0x8D) << 16)
	var at := word(0x0F9E)
	var records := w16((h.rd8(zone_bus(zone, at)) & 0x00FF) - first)
	if records == 0 or negative(records):
		return
	if not negative(records - 8):
		records = 7
	var y := w16((first << 1) + at + 1)
	put(ring_UPLOAD_SOURCE, ring_ZONE_COLOURS & 0xFFFF)
	put8(ring_UPLOAD_SOURCE + 2, 0x7E)
	var target := ring_ZONE_COLOURS & 0xFFFF
	for i in records:
		var colour_record: int = h.rd16(zone_bus(zone, y))
		y = w16(y + 2)
		var shifted := (colour_record << 5) & 0xFFFF
		var carry := (colour_record >> 11) & 1          # the last shift's carry joins the add
		var source := (shifted + 0xC323 + carry) & 0xFFFF
		for k in 0x20:
			put8(target + k, h.rom8(ring_COLOUR_RECORDS | ((source + k) & 0xFFFF)))
		target += 0x20
	var colours: int = h.rd8(zone_bus(zone, at)) & 0x00FF
	put(ring_UPLOAD_COLOUR, 0x0010)
	SpriteSystem.run(h, 0x8085FA, 0, (colours << 5) & 0xFFFF)

static func zone_bus(zone: int, offset: int) -> int:
	return (zone & 0xFF0000) | ((zone + offset) & 0xFFFF)


# ================================================================================================= the gathering
## 8E:99D2: the item entries: per item kind (13, from the last) whose cell has its mask bit, the kind's name entry
## into the list $07A8 (the last kind a fixed entry $40), the current kind's place remembered ($07A6).
func gather_items() -> void:
	if refused(0x8E99D2):
		return
	put(0x07A4, 0)
	put(0x07A6, 0)
	put(ring_SCRATCH2, 0)
	var kind := 0x001A
	while true:
		var cell := rom16(ring_ITEM_CELLS + kind)
		if (rom16(ring_ITEM_MASKS + kind) & word(cell)) != 0:
			put(ring_SCRATCH, kind)
			if kind == 0x001A:
				put(0x07A8 + word(ring_SCRATCH2), 0x0040)
			else:
				put(0x07A8 + word(ring_SCRATCH2), rom16(ring_ITEM_NAMES + rom16(ring_ITEM_INDEX + kind)))
			if word(0x0ABA) == kind:
				put(0x07A6, word(0x07A4))
			put(0x07A4, w16(word(0x07A4) + 1))
			put(ring_SCRATCH2, w16(word(ring_SCRATCH2) + 2))
			kind = word(ring_SCRATCH)
		kind -= 2
		if kind == 0:
			break


## 8E:9B6F: the spell entries: a first entry $9E when any flagged event (8C:C7BB) or any counter (8C:C7DE) is set,
## then one entry per known spell (8 flags from 7E:2315); the cursor $07CA reset when it is past the count.
func gather_spells() -> void:
	if refused(0x8E9B6F):
		return
	put(ring_COUNTER, 0x0008)
	var y := 0x0004
	put(0x07C8, 0)
	if count_flags() != 0 or sum_counters() != 0:
		put(0x07CC, 0x009E)
		put(0x07C8, w16(word(0x07C8) + 1))
		y += 2
	put(ring_SCRATCH, 0)
	while true:
		var i := word(ring_SCRATCH)
		if (word(0x2315 + i) & 0x00FF) != 0:
			put(0x07C8 + y, rom16(ring_SPELL_NAMES + 2 * i))
			y += 2
			put(0x07C8, w16(word(0x07C8) + 1))
		put(ring_SCRATCH, w16(i + 1))
		put(ring_COUNTER, w16(word(ring_COUNTER) - 1))
		if word(ring_COUNTER) == 0:
			break
	if not negative(word(0x07CA) - word(0x07C8)):
		put(0x07CA, 0)


## 8C:C7BB: how many of the 20 flagged cells have their mask bits set.
func count_flags() -> int:
	if refused(0x8CC7BB):
		return 0
	put(ring_SCRATCH, 0)
	var i := 0x0026
	while i >= 0:
		put(ring_SCRATCH2, rom16(ring_FLAG_CELLS + i))
		if (word(word(ring_SCRATCH2)) & rom16(ring_FLAG_MASKS + i)) != 0:
			put(ring_SCRATCH, w16(word(ring_SCRATCH) + 1))
		i -= 2
	return word(ring_SCRATCH)


## 8C:C7DE: the sum of the 13 counters from 7E:2517.
func sum_counters() -> int:
	if refused(0x8CC7DE):
		return 0
	put(ring_SCRATCH, 0)
	var i := 0x0018
	while i >= 0:
		put(ring_SCRATCH, w16(word(0x2517 + i) + word(ring_SCRATCH)))
		i -= 2
	return word(ring_SCRATCH)


## 8E:9B3A: the ally entries: per party cell $0AD2..$0ADA (from the last) with bit 7 clear, its name entry into
## the list $07EC; the cursor $07EE reset when it is past the count.
func gather_allies() -> void:
	if refused(0x8E9B3A):
		return
	put(ring_SCRATCH, 0x0004)
	put(0x07EC, 0)
	var y := 8
	while y >= 0:
		var member := byte(0x0AD2 + y)
		if (member & 0x80) == 0:
			var at := word(ring_SCRATCH)
			put(0x07EC + at, rom16(ring_ALLY_NAMES + member))
			put(ring_SCRATCH, w16(at + 2))
			put(0x07EC, w16(word(0x07EC) + 1))
		y -= 1
	if not negative(word(0x07EE) - word(0x07EC)):
		put(0x07EE, 0)


# ===================================================================================================== the shop
## 8E:9BF4: build the first price class's ring entries from the terminated shop list.
## Other price classes have separate entries (8E:9BC1 / 8E:9C28), left named until a call records them.
func gather_shop_entries() -> void:
	put(0x12, 0)
	put(0x0BA3, 0)
	var index := 0
	while (byte(0x0B97 + index) & 0x80) == 0:
		var item := byte(0x0B97 + index)
		put(0x0BA7 + word(0x12), rom16(0xC50114 + 2 * item))
		put(0x12, w16(word(0x12) + 2))
		index += 1
		put(0x0BA3, w16(word(0x0BA3) + 1))
	if not negative(word(0x0BA5) - word(0x0BA3)):
		put(0x0BA5, 0)


## 90:CCC7: the shop frees the palette slots without resetting the field's palettes (90:CCD8).
func clear_shop_palettes() -> void:
	for slot in [0, 2, 4]:
		put(ring_PALETTE_SLOTS + slot, 0)


## 8E:9FA8: the fetch operator's shop entry, jumping to the shared ring level at 8E:A0DE.
## `stack_top` is the fetch caller's stack after its JSL; the ring keeps its position below it.
func shop(stack_top: int) -> void:
	if word(0x0E6E) & 0x0004:
		ring_stop("8E:9BC1 shop price class is not brought back")
		return
	if word(0x0E6E) & 0x0008:
		ring_stop("8E:9C28 shop price class is not brought back")
		return
	gather_shop_entries()                    # 8E:9BF4
	put(0x02, 0x0010)
	put(0x04, 0x00E0)
	dim_screen()                            # 90:D013
	clear_shop_palettes()                    # 90:CCC7
	put(ring_STATE, word(ring_STATE) & ~0x0030)
	put(0x0DF9, palette_slot(0xAAD0))
	put(0x0DE9, palette_slot(0xAAF0))
	script_record(0x0DDD, 0x5D2A)
	script_record(0x0DED, 0x5D26)
	if stopped():
		return
	for field in [[0x03E7, 0], [0x03E9, 0], [0x03E1, 4], [0x03E3, 1], [0x03E5, 0],
			[0x03F3, 0x0D], [0x03F1, 0x14], [0x03F9, 8], [0x03FB, 2], [0x03FD, 0x10],
			[0x0401, 0], [0x0405, 0], [0x0403, 0x1F64], [0x0407, 1]]:
		put(int(field[0]), int(field[1]))
	h.text_box_open(ring_SIDE_RECORD)
	if stopped():
		return
	h.text_window_fill(ring_SIDE_RECORD, 0, 0x8EA064)
	if stopped():
		return
	var currency := byte(0x2348)
	put(0x02, word(0x0AC6 + currency))
	put(0x04, word(0x0AC8 + currency) & 0xFF)
	status_number_buffer()
	number_text()
	h.text_run(ring_SIDE_RECORD)
	if stopped():
		return
	level_stack = w16(stack_top - 2)
	ring_body()


## 8E:A9AB: the first price class's item name, owned count and asking price, then the ring input.
func shop_handler() -> int:
	while true:
		frame()
		if stopped():
			return 0
		h.text_window_fill(ring_TITLE_RECORD, 0, 0x8EA9B6)
		if stopped():
			return 0
		var list := word(ring_LIST)
		var cursor := word(list + ring_LIST_CURSOR)
		var entry := word(list + ring_LIST_ENTRIES + 2 * cursor)
		var record := rom16(ring_ENTRY_RECORDS + entry)
		put(ring_TEXT_POINTER, rom16(ring_RECORD_TEXT + record))
		put(ring_TEXT_POINTER + 2, ring_NAME_BANK)
		h.text_run(ring_TITLE_RECORD)
		if stopped():
			return 0
		# Character codes come from the draw's own immediate operands, not copied text.
		h.text_put_char(ring_TITLE_RECORD, rom16(0x8EA9DD))
		h.text_put_char(ring_TITLE_RECORD, rom16(0x8EA9E4))
		var item := rom16(ring_RECORD_COMMAND + record)
		put(0x02, byte(0x2315 + item))
		put(0x04, 0)
		status_number_buffer()
		number_text()
		h.text_run(ring_TITLE_RECORD)
		if stopped():
			return 0
		put(0x02, word(0x0BC7 + 2 * word(list + ring_LIST_CURSOR)))
		put(0x04, 0)
		status_number_buffer()
		number_text()
		put(ring_TITLE_LAYOUT, word(ring_TITLE_LAYOUT) | 0x0020)
		put(0x034D, 0x0010)
		put(0x0357, 0x0010)
		h.text_run(ring_TITLE_RECORD)
		if stopped():
			return 0
		put(ring_TITLE_LAYOUT, word(ring_TITLE_LAYOUT) & ~0x0020)
		put(0x0357, 4)
		text_drawn = true
		var answer := input()
		if stopped():
			return 0
		if not bool(answer.leave):
			continue
		if int(answer.value) & 0x0040:
			shop_attempt()                  # 8E:8E39; the recorded domain cannot afford the item
			return 0
		return int(answer.value)
	return 0


## 8E:8E39: try to buy the marked entry. The insufficient-money arm sets bit 4 and leaves the ring;
## the VM uses the fetch result to draw the refusal, then opens the shop again.
func shop_attempt() -> void:
	clear_pressed(0x0040)
	var list := word(ring_LIST)
	var cursor := word(list + ring_LIST_CURSOR)
	var record := rom16(ring_ENTRY_RECORDS + word(list + ring_LIST_ENTRIES + 2 * cursor))
	put(0x12, rom16(ring_RECORD_COMMAND + record))
	put(0x02, word(0x0BC7 + 2 * cursor))
	var currency := byte(0x2348)
	put(0x0C, word(0x0AC8 + currency) & 0xFF)
	var difference := word(0x0AC6 + currency) - word(0x02)
	put(0x0A, difference)
	if difference < 0:
		put(0x0C, w16(word(0x0C) - 1))
		if negative(word(0x0C)):
			put(ring_STATE, word(ring_STATE) | 0x0010)
			ring_leave_to_play()
			return
	ring_stop("8E:8E92 shop purchase with enough money is not brought back")

