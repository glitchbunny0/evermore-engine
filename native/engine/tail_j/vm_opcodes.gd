## vm_opcodes.gd — the event VM's remaining handler entries, one per head (mission port-232, tail J).
##
## The handlers bound here are the ones the fixed sessions run whose table entries (the handler table the slot loop
## jumps through at 8C:ECBE, one word per opcode) still had no readable entry: the variable-page byte store, the
## message and text-record arms, the two move-to-cells forms, the scripted-move release and halt families, the
## object call, the party placement, the screen fade, the two sprite-upload selectors, the object hold drop, the
## entity pair words and the slot link. Each function below is the readable entry of one head: it seats the VM on
## the host at the handler's entry the way vm_ops/ops_vm.gd does (the direct-page cells the slot loop holds read
## from the host, put back after the handler) and runs the landed handler of vm/handlers.gd where one exists
## (through ops_vm.gd's `_handle`, the adapter's engine arm included), or the original's own flow transcribed from
## the disassembly where the landed VM keeps only an event or nothing. Every function returns the handler's
## verdict, the original's carry: set when the slot's loop goes on with the next opcode, clear when the thread
## leaves its slot. Nothing here is wired into the playthrough: the slot loop keeps calling the handlers through
## the adapter.
extends "res://engine/vm_ops/ops_vm.gd"

const Handlers_ = preload("res://engine/vm/handlers.gd")

const PAGE_B_BASE := 0x2834            # the second variable page's base (the first is $2258)
const DP_SELECTED_OBJECT := 0x4C       # 8C:F08F stores the object it fetched here
const DP_MODE_WORD := 0x12            # the move tail's mode word
const BOY_OBJECT := 0x4E89
const DOG_OBJECT := 0x4F37
const OBJECT_HOLD_WORD := 0x3E         # a record's hold count (the linked-object bookkeeping)
const SLOT_LINKED_WORD := 0x0D         # a slot's linked object record
const TEXT_RECORD := 0x034D


## 8C:DBE8 - store the fetched expression into a byte of the variable page at $2834 (opcodes 11 and 15): the word
## that follows is the cell's offset from the page base, the expression after it the value; the store is the
## original's eight-bit form (its SEP sets the accumulator width and the carry together, so the verdict is always
## continue). The fetched value's low byte is the one stored; the accumulator word the evaluator leaves in dp $02
## keeps both.
func set_page_b_byte() -> bool:
	cur_op = 0x11
	vmx_dispatch_word = 0x0022
	vmx_continue_slot = true
	var cell: int = (PAGE_B_BASE + rw()) & 0xFFFF
	vmx_dispatch_word = cell              # the evaluator's first raw-word operator sees the high byte of this word
	wr8(cell, fetch() & 0xFF)
	_put_back()
	return true


## 8C:DD87 - show a message (opcode 52): unless messages are held (7E:23D3) a pending text run is finished first
## (8C:C8B9 through the landed handler), the word that follows selects the text (8C:D0F6, packed text into the
## rotating buffer) and its pointer joins the text log (8C:C8E4). The whole arm runs with the data bank $80, which
## the landed handler's host calls carry.
func show_message() -> bool:
	return _handle(0x52)


## The text record's run (opcode 51, 8C:DDF3) — written but not registered: the landed handler's arm is exact on
## every call that does not run the text run's nested frame-logic pass, and those that do (a box printing or
## waiting: JSL 8E:E3EF at 8C:A6DE / A5E2, served only by the chain runner's nested-pass seat) stop by name in the
## unit harness, so no row binds it (the class and first difference are in unregistered.txt).
func run_text_at_record() -> bool:
	return _handle(0x51)


## 8C:DE49 - move the fetched object to two byte coordinates times eight (opcode 6E), the arrival mode word set:
## the object (8C:F08F into dp $4C), then the two operand bytes as the cell coordinates, then the move tail.
func move_object_to_cells() -> bool:
	return _handle(0x6E)


## 8C:DE50 - the same with the arrival mode word clear (opcode 6C, the move tail's mode 0).
func move_object_to_cells_mode_zero() -> bool:
	return _handle(0x6C)


## 8C:DEAE - end the scripted move of the boy (opcode BD, the mask dispatcher 8C:DEC4 with mask 1: 8F:CCE2 on the
## object the mask bit names).
func release_move_mask_one() -> bool:
	return _handle(0xBD)


## 8C:DEB3 - end the scripted move of the dog (opcode BF, the mask dispatcher with mask 2).
func release_move_mask_two() -> bool:
	return _handle(0xBF)


## 8C:DEB8 - end the scripted move of the boy and the dog (opcode C1, the mask dispatcher with mask 3).
func release_move_mask_three() -> bool:
	return _handle(0xC1)


## 8C:DEBD - end the scripted moves the operand byte's mask names (opcode 2D: bit 3 the slot's linked object, bit 1
## the boy, bit 2 the dog; 8F:CCE2 on each).
func release_move_by_mask() -> bool:
	return _handle(0x2D)


## 8C:DEFA - the fetched object (8C:F08F into dp $4C) takes 8F:CCE2, its scripted move ends (opcode 2B).
func release_fetched_move() -> bool:
	return _handle(0x2B)


## 8C:DF04 - halt the boy (opcode BC): his track released and the halt flag word +$10 bit 5 set (8F:CD0D on the
## record dp $4C holds).
func halt_the_boy() -> bool:
	return _handle(0xBC)


## 8C:DF09 - halt the dog (opcode BE): the same call on the dog's record (the original branches into the shared
## mask dispatcher with mask 2, which names the dog alone).
func halt_the_dog() -> bool:
	cur_op = 0xBE
	vmx_dispatch_word = 0x017C
	vmx_continue_slot = true
	wr16(DP_SELECTED_OBJECT, DOG_OBJECT)
	host(0x8FCD0D, {"object": DOG_OBJECT}, [DP_SELECTED_OBJECT])
	_put_back()
	return true


## 8C:DF0E - halt the boy and the dog (opcode C0: the shared mask dispatcher with mask 3; the engine arm of the
## landed handler makes the two calls in the original's order).
func halt_boy_and_dog() -> bool:
	return _handle(0xC0)


## 8C:DF13 - halt the objects the operand byte's mask names (opcode 2C: bit 3 the slot's linked object, bit 1 the
## boy, bit 2 the dog; 8F:CD0D on each).
func halt_by_mask() -> bool:
	return _handle(0x2C)


## 8C:DF50 - call the fetched object (opcode 2A): the object (8C:F08F into dp $4C), then its call (8F:CD0D: the
## track released, the halt flag word +$10 bit 5 set).
func call_fetched_object() -> bool:
	cur_op = 0x2A
	vmx_dispatch_word = 0x0054
	vmx_continue_slot = true
	var obj: int = Handlers_._fetch_obj(self) & 0xFFFF
	host(0x8FCD0D, {"object": obj}, [DP_SELECTED_OBJECT])
	_put_back()
	return true


## 8C:DFD9 - place the party at the operand cell (opcode 20): the two operand bytes times eight into dp $46 / $48,
## dp $44 cleared, then the placement (8F:B3E5: the party placed at that point, their object scripts started) on
## the scene adapter's copy of the host's image. The handler leaves the carry set.
func place_party_at_cell() -> bool:
	cur_op = 0x20
	vmx_dispatch_word = 0x0040
	vmx_continue_slot = true
	var cell_x: int = rb() << 3
	var cell_y: int = rb() << 3
	SceneAdapter.new().place_on_vm(self, cell_x, cell_y)
	_put_back()
	return true


## 8C:DFF9 - fade the screen to dark (opcode 27): the fade-out latch words ($0B8B := $F, $0B83 := $8000); the frame
## loop steps the shared brightness shadow they name.
func fade_screen_to_dark() -> bool:
	return _handle(0x27)


## 8C:E075 - the sprite upload selector $F0 (opcode 59): dp $9B set, the screen invisible until the next upload,
## then the music fade call (8C:89B7) the engine arm of the landed handler makes.
func sprite_upload_selector_full() -> bool:
	return _handle(0x59)


## 8C:E088 - the sprite upload selector $10 (opcode 58): the same with the smaller step.
func sprite_upload_selector_small() -> bool:
	return _handle(0x58)


## 8C:E142 - the fetched object (8C:F08F into dp $4C) loses one hold (opcode 9C: its +$3E word decremented, no
## release call).
func drop_object_hold() -> bool:
	cur_op = 0x9C
	vmx_dispatch_word = 0x0138
	vmx_continue_slot = true
	var obj: int = Handlers_._fetch_obj(self) & 0xFFFF
	wr16(obj + OBJECT_HOLD_WORD, (rd16(obj + OBJECT_HOLD_WORD) - 1) & 0xFFFF)
	_put_back()
	return true


## 8C:E14C - the fetched entity's pair words (opcode 3D): its +$66 word := the operand word, its +$68 word := $40.
func set_entity_pair_words() -> bool:
	return _handle(0x3D)


## 8C:E1B1 - link the fetched object to the slot (opcode 4E): the object (8C:F08F into dp $4C) becomes the slot's
## linked record (slot +$0D): the old linked record loses one hold (+$3E), the new one gains one, and the slot's
## link word takes it.
func link_slot_to_object() -> bool:
	cur_op = 0x4E
	vmx_dispatch_word = 0x009C
	vmx_continue_slot = true
	Handlers_._fetch_obj(self)
	var slot: int = dp7e
	var linked: int = rd16(slot + SLOT_LINKED_WORD)
	if linked != 0:
		wr16(linked + OBJECT_HOLD_WORD, (rd16(linked + OBJECT_HOLD_WORD) - 1) & 0xFFFF)
	var new_obj: int = rd16(DP_SELECTED_OBJECT)
	if new_obj != 0:
		wr16(new_obj + OBJECT_HOLD_WORD, (rd16(new_obj + OBJECT_HOLD_WORD) + 1) & 0xFFFF)
	wr16(slot + SLOT_LINKED_WORD, new_obj)
	_put_back()
	return true
