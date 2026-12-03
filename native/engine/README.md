# native/engine — the game's RNG (port-007)

What is here: the native RNG object the port's consumers will draw from, and the instrument that proves it
against the oracle's RNG call log. Nothing here runs a game consumer. No port of the dog pathfinder, the lightning
bolt routine or the VM threads is in this directory: those are later missions.

## Files

    rng.gd          class NativeRng: four 16-bit words, step(carry_in) -> value, seed_from_power_on(resource)
    test_rng.gd     headless Godot job runner and self-tests (usage in the file header)
    README.md       this file (the declared power-on state)

Outside the engine (the seed importer and the checks):

    ../importer/rng_seed.py       reads the seed loop's constants and structure from named ROM sites, writes
                                  rng_seed.json into the gen root (private; never in the repository)
    ../checks/rng_log_check.py    oracle side: capture (one interactive --accurate session, one record per RNG
                                  call), boot (the seed loop's reads), check (the port against the logs)
    ../checks/test_rng_log.py     second method: an independent Python step and boot model against the GDScript

No SNES memory image, no ROM byte and no cell address is read at run time. The resource holds the seed constants
and the declared power-on inputs (below); rng.gd holds the algorithm only.

## The RNG

State: four 16-bit words, index 0..3. The game keeps them in four consecutive RAM words; the importer and the
check name the addresses, the engine does not.

One call `step(carry_in)`: four rounds, each one: load a word; rotate it left through the carry (the bit rotated
out decides whether the next word is incremented); add another word plus that bit; store the sum. The carry out of
each add feeds the next round. The carry into the first round is the caller's (it is an input; the game's callers
supply it). The value a call returns is word 0 after the call.

## Power-on state (the port's declared convention)

1. WRAM, VRAM and CGRAM are zero at power-on. bsnes `Entropy::None` (the oracle default, `system.cpp:183`):
   `random.array()` fills with zero (`sfc/cpu/cpu.cpp:102`, `sfc/ppu/ppu.cpp`). At the seed loop's first read the
   oracle shows VRAM and CGRAM all zero and WRAM with 15 nonzero bytes. Those bytes are the boot code's own writes,
   and the seed path does not read WRAM (its branch skips the `$2180` read).
2. PPU latches and open-bus values as bsnes `Entropy::None` (`sfc/ppu/ppu.cpp:91-104`): `random()` returns 0, so
   the PPU latches (vram, oam, cgram, bgofs, mode7) and the H/V counter latches start at 0. `random.bias(0xff)`
   returns 0xFF, so both PPU open-bus values (`ppu1.mdr`, `ppu2.mdr`) start at 0xFF. The CPU open-bus value of
   the loop's `$2137` read is the last byte the CPU fetched for that instruction: the high operand byte of the
   `LDA $2137` (21), as the oracle shows.
3. The RNG state is the seed the boot loop writes. It is computed by `seed_from_power_on(resource)`:
   the loop's accumulator (16-bit) after its reads, XORed with the loop's eight constants at the four store
   points. Word i is the accumulator after the constants up to its store.

The boot loop's inputs, with their status:

| input | value | status |
|---|---|---|
| entry carry into the loop | 1 | derived: the reset path clears C then XCE, and XCE leaves C = E = 1 at reset; no carry-setting instruction lies between |
| open-bus value of the first $2137 read | the loop instruction's operand byte | derived from the ROM operand byte (importer) |
| OAM data read | 0 | convention; oracle-verified (boot probe) |
| CGRAM data read (first byte) | 0 | convention; oracle dump of CGRAM is all zero at the read |
| VRAM and WRAM data reads | not on the executed path | the loop's branch skips them; the engine keeps both as declared zero for the other branch (the oracle shows VRAM and CGRAM all zero at the loop; WRAM holds only the boot's own variable writes) |
| H counter low byte latched by the $2137 read | declared | boot timing: depends on the master-clock count from power-on to the latch, which includes the three boot DMA blocks (channel 0, fixed source). Not derivable here without a cycle model. Oracle-verified (boot probe) |
| V counter low byte latched by the $2137 read | declared | boot timing, as above; oracle-verified |

So the seed is computed natively from the ROM constants and the boot's operand bytes, with the H and V counter
bytes as declared power-on timing. A cycle-accurate boot model would replace the two declared bytes; until then the
seed holds only for the boot timing it was verified against.

The values are in the seed resource (`boot` section), not in rng.gd.

## The seed resource

`rng_seed.json` (importer output, schema `rng-seed/1`): the `boot` section (the inputs above), `eor_constants`
(the eight constants in application order) and `stores` (after how many constants each word is stored). The engine
loads it with `NativeRng.load_seed_resource(path)` and refuses a malformed one (`validate`).

## Checks

    python3 native/importer/rng_seed.py                 # gen root: 07-rng/rng_seed/rng_seed.json
    python3 native/checks/rng_log_check.py capture --out DIR            # the default log
    python3 native/checks/rng_log_check.py capture --entropy High --out DIR
    python3 native/checks/rng_log_check.py boot --out DIR
    python3 native/checks/rng_log_check.py check --gen GENDIR --default DIR --high DIR --boot DIR --receipts DIR
    python3 native/checks/test_rng_log.py               # second method, synthetic cases

The capture is deterministic: two fresh captures of the default convention give equal logs (equal calls.jsonl
md5). The High log is not reproducible: its power-on values are random per process (bsnes `Entropy::High` seeds
its generator from the clock), so two High captures differ in their call-0 state and in their call count. Its
check uses its own logged states, and the High control is that the port seed differs from every High call 0.

## Log convention (the capture)

Each log header says the state is the state BEFORE the call (the four words of the routine's state block, the
exec halt at the routine's first instruction). A record also holds the entry carry (P bit 0), the caller site
(return word - 3) and the frame.

The run stops at the frame limit (1640). The state there is the post-state of the last call; it is stored as the
header's `terminal` record and is NOT a call (in the default run its PC is 8F:A36A, not the routine). So a log of N calls has N+1
states, and the step law is checked over N pairs: N-1 call-to-call pairs plus the last call to the terminal. The
lab's "3295 calls" counted this terminal record as a call: 3294 routine entries plus the terminal is 3295 records.

## Known gaps (stated, not hidden)

- The two boot timing bytes are declared, not derived (see the table). The seed is exact for the boot timing the
  oracle shows; a different boot timing would change the seed, and the boot check would fail by name.
- The step law is verified over the oracle's calls (default: 3294 calls and the terminal state, 3294 of 3294
  pairs; High: 3322 calls, every pair) and 10254 synthetic cases. 254 of the 256 carry paths are reached by a
  witness. The other two (c1 = 1, r2..c4 = 0,0,0,0,1,1, r1 free) are unreachable: the proof is in
  `test_rng_log.py`'s docstring.
- The High log's call count and call-0 state change from run to run (two High captures in the final run:
  3322 and 3314 calls). The High check is per log; nothing is claimed for a fixed High trajectory.
- No consumer draws from this RNG yet.
