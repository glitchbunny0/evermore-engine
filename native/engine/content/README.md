# engine/content — the save-slot screen routines behind 8D:D012 (mission port-207)

`load_screen.gd` holds readable routines for seven heads of the closure of 8D:D012: 8D:D16F, 8D:D18B, 8D:D1AF,
8D:D60B, 8D:DCE5, 8D:DD48 and 80:B148. They are not wired into the engine's dispatch: nothing the playthrough runs
reaches them. `native/checks/calls/call_check.py` checks them against calls recorded on the original (registry
`native/checks/calls/registry/content.json`, helper rows over the mode host).

## The system

8D:D012 builds a menu screen over the saved games: a panel per slot in the map buffer, each slot's texts, the
frame sprites and the slot cursor. Its parts here:

- the chosen slot's panel drawn highlighted (8D:D16F, through the ring windows' highlighted panel 8C:BA8C) or plain
  again (8D:D18B, through the name screen's panel 8C:BA0E); the slot's row comes from a ROM word table;
- the screen's two frame sprites (8D:D1AF; its right sprite alone is 8D:D60B, which 8D:D1AF ends in);
- the confirm row's four sprites (8D:DCE5) and the yes/no hand (8D:DD48);
- the zero-ended text copy 80:B148 (from the long pointer at dp $26 to the one at dp $22).

Every sprite goes through the formula screen's emit (80:9032).

## What is not here

The other seven heads of the closure (8D:D012, 8D:D628, 8D:CC49, 8D:D1E9, 8D:AF89, 8D:DBCC, 8D:DC80) read or write
the cartridge's battery RAM (bank $30 from $6000: the save slots). A recorded call holds WRAM only, and the
memory host refuses a battery RAM read by name, so those heads cannot be checked on recorded calls with today's
harness; they stay unwritten here.
