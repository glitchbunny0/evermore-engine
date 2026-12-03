## cells.gd — the named WRAM cells, record fields and ROM tables of the VM's engine hosts (mission port-060).
## Game state keeps the original memory layout: every name below is an original address (bank $7E/$7F WRAM, the
## direct page at bank 0, or a cartridge table by address; no cartridge byte lives here).
extends RefCounted

const WRAM := 0x7E0000
const WRAM_HIGH := 0x7F0000

# ---- direct page (D = 0)
const ARG_02 := 0x02                 # first argument word (unpack scratch in 8C:D147; list position in 90:A2A7)
const CREATE_DEFINITION := 0x02      # 8F:DE42: the definition of the object to create
const UNPACK_SCRATCH := 0x04         # 8C:D147: nibble / repeat scratch
const ARG_06 := 0x06                 # 90:A2A7: the animation group code; 8C:D147: scratch
const CREATE_FLAGS := 0x08           # object creation flags; bit 15: the alternate ring
const CREATE_ALTERNATE := 0x8000
const ANIM_START := 0x0A             # 90:A2A7: start frame ($FF: keep the slot's timing)
const ANIM_END := 0x0C               # 90:A2A7: end frame
const ANIM_ABSOLUTE := 0x0D          # 90:A2A7: nonzero: the end frame is taken as it is
const SCRATCH := 0x12
const SCRATCH_2 := 0x14
const TEXT_PTR := 0x22               # the text being shown: word $22, bank $24
const TEXT_BANK := 0x24
const RECORD_PTR := 0x26             # the text record: word $26, bank $28
const RECORD_BANK := 0x28
const WALK_CLASS := 0x44
const TARGET_X := 0x46               # target position, pixels
const TARGET_Y := 0x48
const OBJECT := 0x4C                 # the object (its slot address) the call works on
const TRACK := 0x4E                  # the path track the call works on
const PAUSE_LATCH := 0x72
const SCRIPT := 0x7E                 # the running VM script's slot
const CELL_INDEX_PTR := 0x8B         # far pointer to the zone's cell-list index
const FONT_PTR := 0x90               # the font record: word $90, bank $94
const GLYPH_WIDTHS := 0x92
const FONT_BANK := 0x94
const ANIM_RECORDS_PTR := 0xA7       # far pointer to the zone animation records
const CELL_LISTS_PTR := 0xAA         # far pointer to the zone cell lists
const EDIT_GRID_PTR := 0xAD          # far pointer into the map grid (bank $7F) at the edited cell
const EDIT_PTR := 0xB0               # far pointer to the map edit's data (0: no edit pending)
const SPRITE_COUNTERS := [0xCB, 0xCD, 0xCF, 0xD1]
const SPRITE_BUDGET := 0xD8
const SPRITE_BUDGET_FULL := 0x96
const SPRITE_RESET := 0xD9           # the frame's sprite-list reset request

# ---- map tiles and walk classes
const TILE_CLASS_BITS := 0x0030
const TILE_UPPER_LAYER := 0x2000     # a tile with bit $2000 puts the walker on the upper layer
const WALK_UPPER := 0x0040

# ---- object records (fields relative to the object's slot address, bank $7E)
const OBJ_FLAGS_10 := 0x10
const F10_SCRIPT_MOVE := 0x0020
const F10_KEEP_ON_STOP := 0xDFDE
const OBJ_FLAGS_12 := 0x12
const F12_KEEP_ON_STOP := 0xFCFF
const F12_KEEP_ON_COUNT := 0xFB87
const OBJ_FLAGS_14 := 0x14
const F14_MOVING := 0x0800
const OBJ_PALETTE := 0x0C
const OBJ_WALK_CLASS := 0x18
const OBJ_X := 0x1A
const OBJ_Y := 0x1C
const OBJ_COUNTER := 0x2A
const OBJ_GRID_INDEX := 0x3A
const OBJ_TILE := 0x3C
const OBJ_DEFINITION := 0x60
const OBJ_CELL := 0x62                # row << 8 | column
const OBJ_PATH_TRACK := 0x6A
const OBJ_MOVE_TRACK := 0x6C
const OBJ_PALETTE_PAIR := 0x74
const OBJ_COUNTER_TIMER := 0x76
const OBJ_MOVE_TIMER := 0x78
const OBJ_FOLLOW_TRACK := 0x98        # party members only
const PARTY_FIRST := 0x4E89           # objects from here on are the party
const NO_TRACK := 0xFFFF
const PLAIN_PALETTE := 0x0008
const PLAIN_PALETTE_PAIR := 0x0808

# ---- path tracks (fields at table address + track; tracks are $59 bytes apart, $216 ends the table)
const TRACK_FREE_HEAD := 0x7E3BC7
const TRK_NEXT_FREE := 0x3BC9
const TRK_GOAL_CELL := 0x3BF9
const TRK_GOAL_CLASS := 0x3BFB
const TRK_STATE := 0x3C12
const TRK_RELATIVE_MOVE := 0x0230
const TRK_OWNER := 0x3C14
const TRK_SCRIPT := 0x3C18            # the script waiting on the track
const TRK_WAKE_MASK := 0x3C1A         # the flags that wake it
const TRACK_SIZE := 0x59
const TRACK_TABLE_END := 0x216

# ---- object definitions (records in bank $8E, fields by address + definition)
const DEF_PALETTE_REQUEST := 0x8E0009
const DEF_PALETTE_SPECIAL := 0x8E000B
const DEF_COUNTER_LIMIT := 0x8E000F
const DEF_PALETTE := 0x8E0017

# ---- the alternate creation ring (records of $10 bytes)
const ALT_RING_CURSOR := 0x7E0EC2
const ALT_RING_END := 0x6183
const ALT_RECORD_SIZE := 0x10
const ALT_DEFINITION := 0x00
const ALT_X := 0x02
const ALT_Y := 0x04
const ALT_FLAGS := 0x06
const ALT_ZERO := 0x08
const ALT_CAMERA_X := 0x0A
const ALT_CAMERA_Y := 0x0C
const ALT_PALETTE := 0x0E
const ALT_RING_FULL_TEXT := 0x8FDE9A  # the message logged when the ring is full
const PALETTE_OVERRIDE := 0x7E23DD
const CAMERA_X := 0x7E2431
const CAMERA_Y := 0x7E2433

# ---- text
const TEXT_RECORD_STATE := 0x7E0B2B   # bit 15: the record is open; low bits: a run is pending
const TEXT_RECORD_OPEN := 0x8000
const TEXT_RECORD_PENDING := 0x7FFF
const TEXT_LOG_SHOWN := 0x7E0B2F
const TEXT_LOG_INDEX := 0x7E0B31
const TEXT_LOG := 0x7E0DFD             # ring of 3-byte text pointers
const TEXT_LOG_LAST := 0x18
const TEXT_RECORDS := 0x920000         # 92:8000 + record
const TEXT_RECORD_BASE := 0x8000
const TEXT_BANK_BASE := 0xC0
const TEXT_SUCCESSORS := 0x92A41E      # rows of 14 likely successors per previous byte
const UNPACKED_TEXT := 0x7FD81E
const MESSAGE_BUFFERS := 0xDC1E       # port-108: 8C:D0F6's rotating unpack buffers in bank $7F, $50 bytes each
const MESSAGE_BUFFER_SIZE := 0x50
const MESSAGE_BUFFER_WRAP := 0x280
const MESSAGE_BUFFER_STEP := 0x7E3BBF
const DMA_RECORD := 0x7E034D
const DMA_RECORD_INIT := [[0x0A, 0], [0x0C, 0], [0x04, 4], [0x06, 1], [0x08, 0], [0x16, 1], [0x14, 0x14],
		[0x1C, 0x1E], [0x1E, 2], [0x20, 0x10], [0x24, 0], [0x28, 0], [0x26, 0x1F64], [0x2A, 1]]

# ---- fonts
const FONT_RECORDS := 0xC40000
const GLYPH_WIDTH := 0x7E0B3D
const GLYPH_BYTES := 0x7E0B3F
const GLYPH_DATA := 0x7E0B41
const GLYPH_HEIGHT := 0x7E0B43
const GLYPH_COUNT_HI := 0xA000         # high byte $A0 of the second product: the glyph widths follow $A0 glyphs

# ---- hardware multiplier (stores keep the bus address the original uses: its data bank)
const MULTIPLY_LONG := 0x004202
const MULTIPLY_DB80 := 0x804202
const MULTIPLY_DB90 := 0x904202
const MULTIPLY_RESULT := 0x004216

# ---- map
const MAP_WIDTH := 0x7E08EE
const MAP_HEIGHT := 0x7E08EF
const MAP_ROW_BYTES := 0x7E0F48
const GRID_TILE := 0x0004              # a grid entry's tile word

# ---- zone animations (per-slot bytes)
const ANIM_TIMER := 0x7E4FE6
const ANIM_COUNTER := 0x7E5018
const ANIM_FRAME := 0x7E504A
const ANIM_GROUPS := 0x7E507D          # record positions of the zone's animation groups (negative ends)

# ---- zone cell lists and their map edits
const CELL_INDEX_BASE := 0x7E0FA4
const CELL_LISTS_ACTIVE := 0x7E0FB2
const CELL_TARGET := 0x7E1080
const CELL_FRAME := 0x7E10D0
const CELL_SETTLED := 0x7E1120
const EDIT_BUSY := 0x7E0F3C
const WINDOW_UPPER := 0x7E0F8E         # row min, row max, column min, column max of the upper tiles' window
const WINDOW_LOWER := 0x7E0F96         # the same for the lower tiles
const EDIT_VRAM_ROW := 0x7E0FB6
const EDIT_LINE_START := 0x7E0FB8
const EDIT_COLUMN := 0x7E0FBA
const EDIT_ROW := 0x7E0FBC
const EDIT_COLUMN_START := 0x7E0FBE
const EDIT_COLUMN_END := 0x7E0FC0
const EDIT_ROW_END := 0x7E0FC2
const EDIT_FLAGS := 0x7E0FC4
const EDIT_RING_ROOM := 0x7E1170
const EDIT_RING_REFILL := 0x1E
const EDIT_RING_POS := 0x7E1172
const EDIT_TILE_RING := 0x7E1176
const EDIT_ADDR_RING := 0x7E11F6
const EDIT_RING_SIZE := 0x80
const VRAM_LOWER_HALF := 0x0400

# ---- frames, screen, sprites
const FRAME_COUNTER := 0x7E0100
const SCREEN_STATE := 0x7E0106        # bit 7: forced blank
const FORCED_BLANK := 0x008F
const NMI_HOOK := 0x7E0128
const NMI_HOOK_IDLE := 0x80858B
# [used head, used end, free tail, next links, previous links, empty mark, end mark]
const SPRITE_LIST_BIG := [0x972F, 0x97B1, 0x97B0, 0x96AE, 0x9730, 0x81, 0x80]
const SPRITE_LIST_SMALL := [0xABDD, 0xAC3F, 0xAC3E, 0xAB7C, 0xABDE, 0x61, 0x60]

# ---- the attract cycle's far exit (80:84C9)
const CYCLE_LATCH := 0x7E0E67
const CYCLE_LATCH_2 := 0x7E0E6D
const SCREEN_OFF_STORE := 0x7E2100
const INTERRUPTS_OFF_STORE := 0x7E4200
const HDMA_OFF_STORE := 0x7E420C
const SCREEN_OFF := 0x50
