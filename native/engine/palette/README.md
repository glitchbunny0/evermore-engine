# palette.gd — the title's sprite-palette window, native (mission port-012)

The title's text lines fade in and out, and the press-start line fades in, by colour-memory changes on the
sprite palette rows (CGRAM words 129..255, rows 8..15). The colour memory never holds a computed colour
directly: the game keeps a 127-word source window in WRAM ($7E:6289..6386, the ROM palette pieces), a fade
step blends that window toward the event's target colour into a 127-word staging window ($7E:66F3..67F0,
the port-008 window wE), and a DMA ships the staging window over CGRAM words 129..255 (bytes 258..511).
Two thread loads refresh pieces of the source window and ship them directly. This module reproduces the
whole pipeline from the director's events and the draw's pass flags; `native/checks/palette_check.py`
proves its colour memory equal to the oracle's on every frame of the title window in two power-on draws.

## The law

- **Blend** (soe-re scene-binding part 12, the callee's form): a copy when the factor is zero, the target
  when the factor is at least 0x100, otherwise per channel field
  `floor(((0x100 - factor) * a + factor * b) / 0x100)` through the 8x8 hardware multiplier. The step is
  single-step: every event blends from the source window, never from the previous staging content.
- **Deltas**: after the blend the seven values' channel deltas add in 16-bit signed arithmetic with each
  channel in its packed field position; a negative sum goes to zero, a sum below the field limit keeps,
  otherwise the field ceiling. Masks 0x001F / 0x03E0 / 0x7C00, limits 0x0020 / 0x0400 / 0x8000 (the packed
  field limits). On the title flow all deltas are zero, so the clamp branches are an identity there.
- **The fade lands** at the state after frame E+1 for an event at pass-entry frame E: the blend's stores
  straddle the frame boundary on a straddled pass (the M388 capture saw the shipping call's word stores on
  two consecutive frames), but the split never reaches colour memory — the DMA always ships the completed
  blend.
- **The upload delay** (the fact this module exists to state): the staging window ships to CGRAM words
  129..255 at the state after frame X+2, where X is the EXIT frame of the pass that ran the blend — the
  frame the pass is still running on at its scheduler-exit halt. X = E when the pass completes within its
  frame, X = E+1 when it straddles. On the default draw 13 of the 42 fade passes straddle; on a High draw
  the straddle set differs; both follow the same rule.
- **Thread loads**: a `thread_spawn` whose arg0 is in the resource's load map at frame E refreshes the
  source window's byte range from the ROM pieces so it is visible at the state after E+1, and colour memory
  receives the range at the state after E+2. Arg0 25625 loads window bytes 128..190 (the pieces at
  $90:BEB2 and $90:BED2), arg0 25685 loads window bytes 160..190 (the piece at $90:BEF2 — the M388 law's
  interval d with its zero tail).
- **The module opens** at the title pass start: CGRAM words 129..255 hold the composed window words,
  except the twenty text slots the resource's black set names (window word offsets 64..77, 80..84 and 94),
  which hold black until their load lands. Words 0..128 are not this module's rows: the BG rows and the
  static word 128 never change in the title window, they read zero here, and the title segment overlays
  them from the intro engine's rows.

## Inputs (nothing is read from a memory image)

- the resource `title_palette.json` (importer `native/importer/title_palette.py`): the 127 window words
  composed from the fill byte at $80:8000 and the four ROM pieces, the two thread loads with their images,
  and the black set; every ROM range is pinned by md5 and a mismatch refuses by name;
- the director's events (mission 09's native VM run): `palette_fade` with its seven values (deltas dr dg
  db, factor, target, word offset, colour count) and `thread_spawn` (arg0 selects the load). Every other
  event name is ignored;
- the draw's pass flags: `set_pass(entry, exit)` before the events of each pass. The pair is the pass
  entry/exit the oracle's scheduler halts report (mission 09's capture records both).

## Outputs

- `cgram_words()`: 256 words as the PPU sees them on the next frame (the module's rows are 129..255).

## Check entry points

- `native/checks/palette_check.py capture|check` — the oracle captures (per-frame colour memory, the
  source and staging windows and the factor word, plus the director halts) and the acceptance numbers:
  the S52/S58 known answers, `cgram_frames_equal` per draw, the M388 law at frame 2067, the independent
  Python model, the negatives and the live measure.
- `native/checks/test_palette.py` — the unit tests and the blend sweep (every factor value over every
  window word against the independent Python model).
