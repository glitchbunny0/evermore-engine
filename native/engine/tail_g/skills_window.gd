## skills_window.gd - the weapon-skill window's frame loop (mission port-228, tail G).
##
## ring/windows.gd holds the window's set-up (skills_loop, 8D:90F6) and the pieces of its frame; the loop's frame
## starts at 8D:91DB. This file runs the loop from a frame's start as the original does and carries the two row
## moves the window's loop leaves as named stops: Up or Left moves the highlight a row up and Down or Right a row
## down (rows 0, 2, 4, 6; the move is refused at the ends), each redrawing the old row's panel plain, the hand's
## icon for the new row and the new row's highlight, then the sound 3; the next frame's hint follows because the
## shown-row cell keeps the old row. R (the next page) is still a named stop: no recorded session reaches it.
## Nothing here is wired into the engine's dispatch: the recorded-call check drives the entry.
extends "res://engine/ring/windows.gd"

const win_PANEL_COLUMN := 0x0001
const win_PANEL_WIDTH := 0x0014
const win_PANEL_HEIGHT := 0x0004
const win_ROW_LAST := 0x0006
const win_BUTTONS_UP := 0x0A00         # Up, Left
const win_BUTTONS_DOWN := 0x0500       # Down, Right
const win_BUTTON_NEXT_PAGE := 0x0010   # R
const win_BUTTONS_LEAVE := 0x5000      # Y, Start
const win_PAD_MASK := 0xDF10           # the buttons the repeat watches
const win_ROW_MOVE_SOUND := 0x0003


## 8D:91DB - one run of the weapon-skill window's frames from a frame's start: the icons (8D:99E8), the header's
## button sprites (8D:93B4) and the hand's sprite (8D:99C5), the sprite pass (80:8FED) and the frame end (8C:BA02);
## then the pad: a button that passes the repeat (80:8838) moves the row (Up, Down), asks for the next page (R, a
## named stop) or leaves (Y, Start: true); with nothing held the repeat is reset and a changed row redraws its hint
## (8D:9202). Returns false when the run stopped.
func skill_window_frames() -> bool:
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
		h.interrupt_point("ring_overrun", 0)    # a frame whose work overran takes its NMI here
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
			var passing: int = NameScreen.new(h).auto_repeat(pressed & win_PAD_MASK)   # 80:8838
			if passing & win_BUTTONS_UP:
				skill_row_move(false)
			elif passing & win_BUTTONS_DOWN:
				skill_row_move(true)
			elif passing & win_BUTTON_NEXT_PAGE:
				r.ring_stop("8D:9308 (R in the weapon-skill window: the next weapon page) is not brought back")
				return false
			elif passing & win_BUTTONS_LEAVE:
				return true
			continue
		NameScreen.new(h).auto_repeat(0)    # 80:8838
		var shown := word(win_SKILL_ROW)
		if shown != word(win_SKILL_ROW_SHOWN):
			put(win_SKILL_ROW_SHOWN, shown)
			skills_hint(shown)              # 8D:9202
	return false


## 8D:9244 / 8D:92A3 - the highlight one row up (the row 0 stays) or down (the last row, 6, stays): the shown-row
## cell keeps the old row, the old row's panel is drawn plain (8C:BA0E), the hand's icon follows the new row
## (8D:936A), the new row is highlighted (8C:BA8C), the map goes up (8C:B397) and the sound 3 plays (8C:8662).
func skill_row_move(down: bool) -> void:
	var row := word(win_SKILL_ROW)
	if row == (win_ROW_LAST if down else 0):
		return
	put(win_SKILL_ROW_SHOWN, row)
	var moved := (row + 2) & 0xFFFF if down else (row - 2) & 0xFFFF
	put(win_SKILL_ROW, moved)
	NameScreen.new(h).draw_panel(win_DATA_BANK, win_PANEL_COLUMN, rom16(win_SKILL_ROW_Y + row),
			win_PANEL_WIDTH, win_PANEL_HEIGHT)      # 8C:BA0E
	skills_hand_icon()                      # 8D:936A
	if stopped():
		return
	highlight_panel(win_PANEL_COLUMN, rom16(win_SKILL_ROW_Y + moved), win_PANEL_WIDTH, win_PANEL_HEIGHT)   # 8C:BA8C
	h.hud_upload_map()                      # 8C:B397
	r.sound(win_ROW_MOVE_SOUND)
