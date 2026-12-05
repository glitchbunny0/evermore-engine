## text_gate.gd — the two waits on the message box that open and close the event VM's text record (mission port-222).
##
## A message is on the screen while bit 6 of the box state word $0B79 is set, and going while bit 7 is: the two
## routines below are the VM opcodes' bodies for "open the text record, then wait until the message is gone" and
## "wait until the message is done, then close the record". They run over the mode host the ring menu runs on
## (ring/ring.gd, whose text record opening and closing they call) and the name screen's queue reset
## (chain/name_screen.gd). A wait is a nested frame-logic pass per frame (the host's text wait), which the mode host
## meets only where the runner has set its nested-pass hook; without it the wait stops by name.
##
## Nothing here is wired into the playthrough: the VM's opcode arms keep calling the box routines through the adapter.
extends "res://engine/ring/ring.gd"

const MESSAGE_STATE := 0x0B79          # the box state word
const MESSAGE_SHOWN := 0x0040          # bit 6: a message is on the screen
const MESSAGE_GOING := 0x0080          # bit 7: a message is going
const WAIT_DONE_VALUE := 0x0080        # the value the open-and-wait leaves when the box is quiet


## 8C:C9A5 - open the text record (8C:C906), reset its queue (8C:C8B9), then wait while a message is shown. Hands
## back the box state word when it holds bits other than the shown bit and no message is shown; otherwise, once the
## shown bit is clear, the quiet value $0080.
func open_record_and_wait_shown() -> int:
	open_text_record()
	if stopped():
		return word(MESSAGE_STATE)
	NameScreen.new(h).reset_text_queue()
	if stopped():
		return word(MESSAGE_STATE)
	var state: int = word(MESSAGE_STATE)
	if (state & MESSAGE_SHOWN) == 0 and (state & 0xFFBF) != 0:
		return state
	if (state & MESSAGE_SHOWN) != 0:
		h.text_wait_message_state(MESSAGE_SHOWN, "8CC9BF")
	return WAIT_DONE_VALUE


## 8C:C9CC - unless a message is shown, wait while one is going (a nested pass per frame), then close the text
## record (8C:C920). Hands back the box state word when a message is shown, else what the close leaves in A: the
## record's pending run bits.
func wait_going_and_close_record() -> int:
	var state: int = word(MESSAGE_STATE)
	if (state & MESSAGE_SHOWN) != 0:
		return state
	h.text_wait_message_state(MESSAGE_GOING, "8CC9D9")
	if stopped():
		return word(MESSAGE_STATE)
	close_text_record()
	return word(ring_TEXT_STATE) & ring_TEXT_PENDING


## 8C:E290 - the VM's open-the-record opcode (5A): the open-and-wait of 8C:C9A5, then the slot goes on.
func open_record_opcode() -> bool:
	open_record_and_wait_shown()
	return true


## 8C:E296 - the VM's close-the-record opcode (5B): the wait-and-close of 8C:C9CC, then the slot goes on.
func close_record_opcode() -> bool:
	wait_going_and_close_record()
	return true
