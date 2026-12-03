# native/engine/bolt — the title lightning bolt (port-010)

What is here: the native bolt of the title (frames 1635 to 1753 in the default draw) and the instruments that check
it entry for entry against the oracle's sprite list.

## Files

    bolt.gd         class NativeBolt: the direction function, the segment walk, the sprite emit, the child pool
    test_bolt.gd    headless Godot job runner and self-tests (usage in the file header)
    README.md       this file

Outside the engine:

    ../../importer/title_bolt.py   reads the bolt's data from named ROM sites into the gen root (private)
    ../../checks/bolt_check.py     oracle side: capture; check (the port against the captures, negatives)
    ../../checks/test_bolt.py      second method: an independent Python model, grid and logged-call agreement

## What the bolt is

A ring of eight pooled child objects. In every logic pass the title's event thread spawns three children (start
point, target point, life of one pass, palette slot). The object pass then walks the pool in slot order; a child
whose life is not negative after its decrement draws one bolt, and a child with a negative life is freed without
drawing. A bolt is a segment walk:

1. offset = target - position; angle = direction(offset) (a tangent-table angle, 0 to 255, east 0, south 64);
2. stop when the larger absolute offset is below the stop distance (no draw is taken);
3. take one draw (entry carry 1); half the masked draw, minus the jitter offset (with the borrow of that
   subtraction), plus the angle (with the carry of that subtraction), quantised to a multiple of 8;
4. index/8 selects one of 32 records: a sprite frame and a step (dx, dy);
5. emit the frame at the current position, then add the step; repeat.

The direction function is the game's: eight octants, a divide of the smaller offset (low byte times 64) by the larger
offset's low byte, the quotient indexing a tangent table. Only low bytes feed the divide, so offsets above 255 wrap
exactly as the game's do; the port keeps that, and divisor zero indexes the bank-wrapped last entry.

## Inputs and outputs

In: the resource `title_bolt.json` (made by the importer: 32 records, their frames, the tangent table, the routine's
constants); a draw source with `draw(carry) -> value` (the port's RNG in play: `NativeBolt.RngDraws`; the logged draws
at check time, each value `rng.gd` `step_words(state before, entry carry)[0]`); the spawns of the pass; the camera.
Nothing is read from a memory image at run time, and no ROM byte is read at run time.

Out: per pass the sprite entries in the game's emit order, each x, y (signed), tile (tile identity), palette,
priority, hflip, vflip, size. The OAM tile slot and name-table bit belong to the tile cache and are not in an entry.

## Findings that change the brief

- The three children of a pass are NOT set by the manager object's script ($3F01, 219 ops per life). That script
  only picks graphics and waits. The children are spawned by the event VM (the op at 8C:EC2C..EC5C calls the spawn
  routine 90:DCE3, observed in a stepped trace of a bolt pass; 104 passes of three spawns each in the captures);
  their start point and targets come from the VM's expressions (the VM also draws, site 8C:F057, a different
  consumer from the bolt). The port therefore takes the pass's spawns as an input (mission 09's
  director supplies them); at check time they are read from the spawn call's registers.
- The pool is a ring: the spawn takes the cursor's slot whether or not it is free, and the walk order is slot
  order, not spawn order. The first pass fixes the cursor (an input).
- The palette slot of a child is a palette-allocator result ($0C of the child); it is an input of the spawn too.

## Not modelled (named)

- The tile cache's first-use load path. The first bolt pass loads the bolt's eight tiles; a load is refused when the
  pass's load budget is spent. The check proves the first pass drops no entry (all entries equal).
- The packing of the OAM high table (the size and x bit 8). Every entry this emit path writes has size 1; the
  check reads the size from the shadow and compares it.
- Any emit form other than the one-entry alt form. The importer refuses a frame of another form by name.

## Which OAM entries are the bolt's, and how that is known

The emit routine is entered at its first entry only by the bolt routine (every halt at the first entry has the bolt
routine's emit call as caller); the other title emitter enters at the second entry (one call a pass, from 80:96E2)
and writes one tile identity, outside the bolt's set of nine. The bolt's entries are the OAM offsets written at the entry store point straight after a first-entry
call from the bolt. The check reads those offsets from the OAM shadow after the pass and proves for every entry that
the shadow's slot equals the store's slot and the shadow's position bytes equal the store's.

## Run

    python3 native/importer/title_bolt.py                       # gen root: 10-bolt/title_bolt/title_bolt.json
    python3 native/checks/bolt_check.py capture --out DIR [--entropy High]
    python3 native/checks/bolt_check.py check --gen GENDIR --default-a A --default-b B --high-a H --receipts DIR
    python3 native/checks/test_bolt.py                          # self-tests (the importer output is rebuilt in /tmp)
    godot --headless --path native --script res://engine/bolt/test_bolt.gd -- JOB.json OUT.json
