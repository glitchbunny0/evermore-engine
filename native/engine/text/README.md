# engine/text — the title's text sprites, native (mission port-011)

The two text lines of the title — the block of lines from f1802 and the press-start line from f2040 — are
sprites, but neither the landed sprite layer (it draws a given list) nor the bolt's one-entry emit produces
them. This module is the path that does, ported natively:

```
the object walk (8F:C5B3)                       per pass
  └─ the request writer (8F:C65A)               one record: position, attribute word, priority key,
       └─ the insert (80:9609)                  a 24-bit ROM sprite-frame pointer
            └─ the consumer (80:96BA)           per pass, in key order
                 └─ the multi-entry emit (80:903F)  one frame -> many entries
                      ├─ whole-frame precheck      the frame's box vs the screen
                      ├─ loop B (unsigned)         fully-on-screen frames
                      ├─ loop A (signed)           clipped frames, per-entry bounds
                      ├─ the 16x16 tile cache      hit = LRU move, miss = load request
                      └─ the stores (80:9449/944E) 4-byte entries + the high-table bit walk
```

## API (mission 11's title code calls this)

| call | meaning |
| --- | --- |
| `load_resource(path)` | the importer's `title_text.json` (cache tables, emit constants, the frame chain) |
| `on_event(name, args)` | the director's events: `object_position_call`, `object_gate_pass`, `thread_spawn` |
| `run_pass()` | one logic pass: the per-pass init, the object's script unit, the request, the emit, the tail hide |
| `sprite_entries() -> Array` | this path's OAM shadow entries in store order, `{x, y, tile, pal, prio, hflip, vflip, large}` (obj_layer.md's shape) |
| `tile_loads() -> Array` | this pass's OBJ tile loads: `[kind, tile id, cache slot, VRAM word]` |

`load_seed(seed)` (the check calls it before the passes) holds the window-start state: the object's fields,
the camera, the tile-cache lists and the budget refill. Nothing is read from a memory image or the ROM at
run time.

## The law (witnessed in both draws; see the mission's receipts)

* **The chain.** The object's script holds eight `[28 w 01 C1]` units at CA:5DF7 (imported). Op `0x28` sets
  the frame pointer, `0x01` marks the loop point, `0x41` yields a pass. A gate pass with state **0** jumps
  to the chain start and runs the first unit inside the gate pass (f1799, f2035); state **8** lets the
  script run one unit per pass (f2035..f2042); state **6** parks it after one more unit (f1800, f2042). A
  parked object keeps requesting its last frame every pass — that is why the block holds f1803..f2039 and
  the press-start blink runs f2044..f2076. The gate ops also set the request's attribute low bits
  (`obj+$0C = 0x0A`, the importer's witnessed `gate_w`).
* **The request.** `x = obj.x - cam.x`, `y = obj.y` (camera 0x200/0 in the window), attribute word
  `0xCC30 | 0x0A = 0xCC3A`, priority key `0x0100 + y` (the allocator's two additions from the ROM).
  An object whose frame pointer is zero requests nothing (f1756..f1798).
* **The emit.** The frame's bytes 2..5 are a signed x/y origin and an unsigned x/y extent. A box fully on
  the screen takes loop B (unsigned coordinates, no bounds); anything else takes loop A (signed
  coordinates, per-entry bounds; entries may clip). Off-screen boxes store nothing — that is why the
  first two requests (y = 0x100) draw nothing and the text appears only when the position call brings the
  object to y = 0x70.
* **The cache.** 16x16 slots: a hit moves the slot to the loaded list's head; a miss pops the free cursor,
  stages a load (the slot's VRAM word from the ROM table) and pays 7 of the shared budget (refilled every
  pass; it never gates a text load in the window — every text entry reaches the shadow).
* **The shadow.** 4-byte entries at the store cursor, the x-bit-8/size pair walked into the high table.
  At the pass end every entry between the new extent and the previous pass's extent is filled with `E0`
  (the whole entry — the oracle holds `E0 E0 E0 E0` in dropped slots), which is how 18 entries become 4
  at f2039 and 6 become 4 at f2041.

## Not modelled (named)

* The NMI ship timing: staged loads ship on later frames' DMA — the check maps the native load
  frames onto the oracle's ship frames (+3 once, then +2 each), compares load lists per pass span
  and the VRAM content after the ship.
* The one mid-pass frame of the opening emit: the oracle's first 18-entry emit (f1801) is interrupted by
  the frame end after 12 stores and finishes its last 6 at f1802 — a timing race, not a state law; the
  check names that boundary (f1802) and compares completed-pass states everywhere else.
* The pass duration and the load budget's shared consumers (other paths also spend the budget; the model
  refills it per pass).

## The checks

`native/checks/text_check.py` captures the oracle (default ×2, one `--entropy High`) and proves the port:
per-frame entry equality on f1756..f2076 in both draws, the tile-load list and VRAM content, the S52
known answers, and the negatives (cross-draw events, a perturbed frame field, a flipped ROM byte refused
before output). `native/checks/test_text.py` holds the second method (an independent Python model of the
builder) and the hermetic unit tests.
