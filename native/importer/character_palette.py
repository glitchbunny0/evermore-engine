#!/usr/bin/env python3
"""character_palette.py — port-034: the zone loader's run-time palette inputs, produced.

The three inputs import_zone used to carry as anchors (obj_records_97,
hud_style_0B17, pal_start_2437) are produced here from their producers:

  $0A2F / $0A79  the characters' palette record words, written by the character
                 setup from the ROM's character data (m=0, x=0 code):
                   char1 (the apply tail 8F:9334 JML 8F:81C9, store 8F:8255):
                     mode $23BF = 0: def = W($C4:3EB4 + form) (8F:81DB
                       LDA $C43EB4,X, X = the applied form $0ABA); form $1A
                       (the dog form) instead def = W($C4:3ECE + B($2349))
                       (8F:81D5); record = W($C4:0004 + def) (8F:8251
                       LDA $C40004,X), overriden by $23CD + $A7D0 when the
                       alternate-palette cell $23CD is set (8F:8246..824F).
                     mode $23BF != 0: the dog-only block 8F:92C5..9333 runs
                       when the applied-form cell $1436 is non-zero at 8F:92CA
                       (it then stores 0 to it); the record is the in-code
                       constant of 8F:9323 LDA #$AD10, overriden by
                       $23CD + $A7D0 (8F:9318..9321). When $1436 is zero the
                       block writes nothing — not on the measured path: every
                       demo setup follows a form apply, so $1436 holds the
                       previous form (receipts probes/probe-dog.txt, f3441:
                       $1436=2 at entry, zeroed inside).
                   char2 (8F:9441 LDX $2443; BNE 8F:9447; store 8F:94F9):
                     def2 = W($8F:9433 + idx2) (8F:944D LDA $8F9433,X — the
                     def2 table is byte-indexed by the raw idx2 word and ends
                     at the routine head 8F:9441; its last full word is
                     8F:943F); record = W($8F:0006 + def2) (8F:94F5), overriden
                     by $23CF + $A7D0 (8F:94EA..94F3).
                 The per-zone inputs the demo loads with: the character boot's
                 request constants (8F:808D LDA #2 STA $2443, 8F:8093 LDA #2
                 STA $2441) for the zones before any store runs, and for the
                 later demo zones the character-setup stores of the previous
                 scene's script — the event-VM word store (opcode $18,
                 8C:DBBA: dest = W(script) + $2258, value = the fetch
                 evaluator's constant byte, $B0+v for v<16, $D0+v for
                 16<=v<32). Each named state is verified at build time against
                 the scene script bank's own store instructions.

  $0F52          the word the object loader's copier uploads to colour $BE
                 (90:CC6C): the screen-fade system's staging word, PRODUCED by
                 the fade law below (the driver tail 90:D832..D87A, the blend
                 90:D2C9, the four fade-start task entries 90:D6B2/D6E7/D6F5/
                 D706 and the task program at 90:D67E). The store is the sole
                 value-changing writer of the cell (90:D861, through a WRAM
                 bank mirror — a $7E:0F52 watch never fires on it); the tail
                 runs once per driver pass (the per-frame JSL chain at 8E:E46D)
                 and blends start $0F54 -> end $0F56 at counter $0F58 stepped
                 by rate $0F5A. The fade's timing is RNG-shifted per recording,
                 so runtime_cells takes the recording's fade stream (its task
                 entries and tail passes, captured as engine calls) and
                 produces the word; with no stream the value is the power-on /
                 completed-fade rest value 0 — the value at every loader
                 completion the measured path reaches when no fade is in
                 flight (the fresh-Recording cases that overlap a fade produce
                 the mid-blend word instead; receipts probes/fade1-default,
                 probes/hunts).

  $0B17          the HUD style, the index into the $8C:B03B source table of
                 the HUD colour upload at 8C:AFDD (LDX $0B17; LDA $8CB03B,X):
                 never written and never nonzero anywhere over f1..6650 on
                 both sessions (same watches) — power-on 0.

  $2437          the zone palette start: the loader's own TDC / STA $7E:2437
                 at 90:9082 (inside import_zone's opcode-checked zone_pal_call
                 site) stores the loader's direct page; the loader's own code
                 restores that page to the immediate of its LDA #$0000 / TCD
                 at 90:924D (the fill window's 90:920A TCD #$2100 is closed by
                 this restore), so the produced value is that immediate. Both
                 loader call paths run with dp = 0 (the watch rows' dp at
                 every 90:9082 stop).

Synthetic tests in native/checks/test_zone_import.py; the oracle comparison
(cells + CGRAM ranges) is native/checks/zone_check.py.
"""
import hashlib
import struct

# ------- opcode-checked law sites (address, length, md5).
SITES = {
    "char1_form_path": (0x8F81C9, 178, "21eb8ea1cbdd164d78b8a1917cfe7b3d"),
    "char1_dogonly": (0x8F92C5, 112, "a60924da2499d25bfc47fca1a7a1fd72"),
    "char2_path": (0x8F9447, 196, "fcc16bfb1b56d98a153a84f11b1eef07"),
    "char_init": (0x8F807E, 31, "444f768850ecb532f9abab2e1107a585"),
    "vm_word_store": (0x8CDBBA, 21, "b818843a9e30e307d499ab948479f39e"),
    "loader_dp_restore": (0x90924D, 6, "a10707f45bb45cfc82638f13d75f2f33"),
    # the screen-fade system that owns $0F52 (the colour-$BE staging word)
    "fade_tail": (0x90D832, 0x49, "2089470bb9e9f39f9dee5b44023bfda9"),
    "fade_blend": (0x90D2C9, 0xA6, "70edb12a52962161588560732cae8e04"),
    "fade_entry_colour": (0x90D6B2, 0x35, "9ab443a0145cffd2f47597fa1cc7864a"),
    "fade_entry_black": (0x90D6E7, 0x0E, "08e2bed4d45e78d22bf4585318d67c5e"),
    "fade_entry_white": (0x90D6F5, 0x11, "4bb3412d75301dcfa3bab5a96c5ba805"),
    "fade_entry_rate": (0x90D706, 0x08, "d4f2691aff091f12b0e69dc5c27c0aac"),
    "fade_program": (0x90D67E, 0x24, "a3d4d496a76f33e19b21f6c501addc5d"),
}

FORM_DOG = 0x1A                    # the CPX #$001A bound at 8F:81C9
RECORD_SHIFT = 0                   # the check's off-by-one negative only; the CLI never sets it
SCENE_DIR = 0x93801B               # the zone-thread directory the VM spawns scenes from


class Refusal(Exception):
    """Named refusal of this importer module (before any output is written)."""


def md5b(b):
    return hashlib.md5(b).hexdigest()


def fo(a):
    return a & 0x3FFFFF


def check_sites(rom):
    rows = []
    for name, (addr, n, want) in sorted(SITES.items()):
        got = md5b(bytes(rom[fo(addr):fo(addr) + n]))
        if got != want:
            raise Refusal("site %s (%06X): bytes differ from the law" % (name, addr))
        rows.append({"site": "%06X" % addr, "name": name, "bytes": n})
    return rows


def opnd(rom, site, off, opcode, n):
    """the n-byte operand at site+off whose opcode byte (at site+off-1) must be `opcode`."""
    a = fo(SITES[site][0]) + off
    if rom[a - 1] != opcode:
        raise Refusal("site %s +%X: opcode %02X is not %02X" % (site, off - 1, rom[a - 1], opcode))
    v = 0
    for i in range(n):
        v |= rom[a + i] << (8 * i)
    return v


def W(rom, a):
    a = fo(a)
    return rom[a] | rom[a + 1] << 8


# ------- the character tables (the producers' ROM data reads)
def record_words(rom, state, record_shift=0):
    """(record1, record2) = the words the copier feeds read for `state`.

    `state` is char_state()'s row (mode, form, idx2, alt1, alt2, dog_idx).
    record_shift moves both def-table reads one entry (the check's negative).
    """
    record_shift = record_shift or RECORD_SHIFT
    if state is None:
        return None, None
    alt1 = state.get("alt1", 0)
    if state.get("mode", 0):
        # the dog-only block 8F:92C5..9333: in-code constant, or the alternate override
        base = opnd(rom, "char1_dogonly", 0x5F, 0xA9, 2)             # 8F:9323 LDA #record
        if opnd(rom, "char1_dogonly", 0x5A, 0x69, 2) != 0xA7D0:      # 8F:931E ADC #$A7D0
            raise Refusal("dog-only alternate-palette step is not $A7D0")
        rec1 = (alt1 + 0xA7D0) & 0xFFFF if alt1 else base
    else:
        bound = opnd(rom, "char1_form_path", 1, 0xE0, 2)             # 8F:81C9 CPX #$001A
        form = state["form"]
        if form == bound:
            dog = state.get("dog_idx", 0)
            if not 0 <= dog <= 0xFF:
                raise Refusal("dog index byte out of range")
            deff = opnd(rom, "char1_form_path", 0x0D, 0xBF, 3) + dog      # 8F:81D5 LDA $C43ECE,X
        else:
            if not 0 <= form < bound:
                raise Refusal("form word %d outside the table bound %d" % (form, bound))
            deff = opnd(rom, "char1_form_path", 0x13, 0xBF, 3) + form + 2 * record_shift
        rec1 = W(rom, opnd(rom, "char1_form_path", 0x89, 0xBF, 3) + W(rom, deff))  # 8F:8251 LDA $C40004,X
        if alt1:
            if opnd(rom, "char1_form_path", 0x84, 0x69, 2) != 0xA7D0:      # 8F:824C ADC #$A7D0
                raise Refusal("char1 alternate-palette step is not $A7D0")
            rec1 = (alt1 + 0xA7D0) & 0xFFFF
    alt2 = state.get("alt2", 0)
    idx2 = state["idx2"]
    tab = opnd(rom, "char2_path", 0x07, 0xBF, 3)                     # 8F:944D LDA $8F9433,X
    end = fo(SITES["char2_path"][0]) - 8                              # the table's last full word 8F:943F
    if not 0 <= idx2 <= end - fo(tab):
        raise Refusal("idx2 word %d outside the def2 table" % idx2)
    def2 = W(rom, fo(tab) + idx2 + 2 * record_shift)
    rec2 = W(rom, opnd(rom, "char2_path", 0xAF, 0xBF, 3) + def2)     # 8F:94F5 LDA $8F0006,X
    if alt2:
        if opnd(rom, "char2_path", 0xAA, 0x69, 2) != 0xA7D0:         # 8F:94F0 ADC #$A7D0
            raise Refusal("char2 alternate-palette step is not $A7D0")
        rec2 = (alt2 + 0xA7D0) & 0xFFFF
    return rec1, rec2


# ------- the per-zone character state
# The demo sequence (port-029's law): the zones load in the order below. The first
# three load with the character boot's request constants (no scene store touches a
# character cell before scene 24's $23BF — the write watches over f1..6650 show the
# first scene stores run at the zone-24 halt f2717, before zone 10's load f3384).
# Every later zone loads with the character-setup stores of the previous scene's
# script, executed between the previous zone's loader completion and this zone's
# load (the zone column names the zone whose halt starts the segment):
#   receipts probes/trace2-default/trace.json + probes/trace2-high/trace.json
#   (per-zone store lists; the store values are script constants, identical on
#   both recordings, the frames differ per recording),
#   probes/watch2-default/rows.txt + probes/watch2-high/rows.txt (the write
#   watches: writer PCs, frames, cells at every loader completion).
# The halt record words witnessed there (the writers 8F:8258/8F:9329 and
# 8F:94FC, cells at every loader-completion row, both recordings):
#   97/24/10: 0A2F=AD70 0A79=AE10 | 25: AD10/AE30 | 26/16/84: ADF0/AE50.
SCENE_STORE_ZONES = {
    10: {"prev_scene": 24, "cells": {"mode": 0},
         "spike": "scene 24's script store (94:D6C5 $23BF=$B0) at f2717; form/idx2 stay the boot constants"},
    25: {"prev_scene": 10, "cells": {"mode": 1, "form": 0x12, "idx2": 6},
         "spike": "scene 10's script stores (97:B815 $23BF=$B1, 97:B5AE $2441=$E2, 97:B5B2 $2443=$B6) at f3440"},
    26: {"prev_scene": 25, "cells": {"mode": 0, "form": 0x0E, "idx2": 8},
         "spike": "scene 25's script stores (9A:D9C4 $23BF=$B0, 9A:D83E $2441=$BE, 9A:D842 $2443=$B8) at f4038"},
    16: {"prev_scene": 26, "cells": {"mode": 0, "form": 0x0E, "idx2": 8},
         "spike": "scene 26's script stores (9A:DC3E $23BF=$B0, 9A:DB2D $2441=$BE, 9A:DB29 $2443=$B8) at f4190"},
    84: {"prev_scene": 16, "cells": {"form": 0x06, "idx2": 8},
         "mode_from": {"prev_scene": 26, "value": 0},
         "spike": "scene 16's script stores (9A:824D $2441=$B6, 9A:8251 $2443=$B8) at f4737; no $23BF store in "
                  "scene 16's script — mode carries scene 26's $23BF=$B0"},
}
INIT_ZONES = (97, 24, 10)


def init_state(rom):
    """the character boot's request state: the constants of 8F:807E..809C,
    read from the opcode-checked site."""
    S = "char_init"
    for off, cell in ((0x13, 0x2443), (0x19, 0x2441)):
        if opnd(rom, S, off, 0x8D, 2) != cell:
            raise Refusal("character boot does not store the request cell $%04X" % cell)
    idx2 = opnd(rom, S, 0x10, 0xA9, 2)       # 8F:808D LDA #idx2
    form = opnd(rom, S, 0x16, 0xA9, 2)       # 8F:8093 LDA #form
    return {"mode": 0, "form": form, "idx2": idx2, "alt1": 0, "alt2": 0, "dog_idx": 0,
            "source": "character boot 8F:808D/8093 (LDA # constants)"}


def store_byte(v):
    """the fetch evaluator's constant byte for a word 0..31: the $B0..$BF class
    ($B0+v, v<16) or the $D0..$EF class ($D0+v) — port-032's evaluator law."""
    if 0 <= v < 16:
        return 0xB0 + v
    if 16 <= v < 32:
        return 0xD0 + v
    raise Refusal("store value %d outside the constant classes" % v)


def scene_thread_bank(rom, scene):
    """the bank the VM spawns scene `scene`'s zone thread into (the directory at
    $93:801B + 5*scene and the slot law: bank = ((byte<<1)|word>>15) + $93)."""
    a = fo(SCENE_DIR) + 5 * scene
    w = rom[a] | rom[a + 1] << 8
    b = rom[a + 2]
    return (((b << 1) | (w >> 15)) + 0x93) & 0xFF


def _verify_stores(rom, scene, cells):
    """every (cell name -> value) must appear as scene `scene`'s own script
    store instructions: opcode $18, dest word + $2258 (the 8C:DBBA law), value
    byte = store_byte(v). Refuses by name when the script bank holds no such
    store."""
    bank = scene_thread_bank(rom, scene)
    page = opnd(rom, "vm_word_store", 1, 0xA9, 2)          # 8C:DBBA LDA #$2258
    base = fo(bank << 16)
    area = bytes(rom[base:base + 0x10000])
    hits = {}
    for key, v in sorted(cells.items()):
        cell = {"mode": 0x23BF, "form": 0x2441, "idx2": 0x2443}[key]
        pat = bytes([0x18]) + struct.pack("<H", cell - page) + bytes([store_byte(v)])
        n = area.count(pat)
        if n == 0:
            raise Refusal("scene %d's script bank %02X holds no store of %s=%d"
                          % (scene, bank, key, v))
        hits[key] = {"bank": "%02X" % bank, "stores": n, "byte": "%02X" % store_byte(v)}
    return hits


def char_state(rom, zone):
    """the character state zone `zone` loads with, or None when not on the law."""
    if zone in INIT_ZONES:
        st = init_state(rom)
        if zone in SCENE_STORE_ZONES:
            spec = SCENE_STORE_ZONES[zone]
            st["mode_verified"] = _verify_stores(rom, spec["prev_scene"], spec["cells"])
            st["mode_source"] = spec["spike"]
        return st
    if zone in SCENE_STORE_ZONES:
        spec = SCENE_STORE_ZONES[zone]
        cells = dict(spec["cells"])
        if "mode" not in cells and "mode_from" in spec:
            cells["mode"] = spec["mode_from"]["value"]
        st = {"mode": cells.get("mode", 0), "form": cells["form"], "idx2": cells["idx2"],
              "alt1": 0, "alt2": 0, "dog_idx": 0, "source": spec["spike"]}
        st["verified"] = _verify_stores(rom, spec["prev_scene"],
                                        {k: v for k, v in spec["cells"].items()})
        if "mode_from" in spec:
            st["mode_verified"] = _verify_stores(rom, spec["mode_from"]["prev_scene"],
                                                 {"mode": spec["mode_from"]["value"]})
        return st
    return None


# ------- the cells the check prints
def loader_dp(rom):
    """$2437 = the loader's direct page: the TDC/STA $7E:2437 pair at 90:9082
    (inside import_zone's zone_pal_call site) stores D; the loader's own
    LDA #$imm/TCD at 90:924D closes its fill window ($2100 from 90:920A), so
    the page the loader runs its walk at is that immediate."""
    v = opnd(rom, "loader_dp_restore", 1, 0xA9, 2)
    if rom[fo(SITES["loader_dp_restore"][0]) + 3] != 0x5B:      # TCD (A9 lo hi 5B)
        raise Refusal("loader dp restore is not LDA #imm / TCD")
    return v


HUD_SHIFT = 0                      # the check's table-index negative only; the CLI never sets it


def hud_style(rom):
    """$0B17 = 0: the HUD style cell has no writer and never holds a nonzero
    value over f1..6650 (write watches, default and High entropy — the
    receipts probes/watch2-default/rows.txt and probes/watch2-high/rows.txt),
    so it keeps its power-on zero; the consumer is import_zone's
    opcode-checked LDX $0B17 at 8C:AFDD."""
    return HUD_SHIFT


# ------- the screen-fade system that owns $0F52 (the colour-$BE staging word)
def fade_law(rom):
    """validates the fade-law sites' instruction shapes and returns the law's
    constants, every one read from the opcode-checked ROM (never embedded):

      tail (90:D832..D87A), once per driver pass (the JSL chain at 8E:E46D):
        counter $0F58 += rate $0F5A, negative -> 0, > $0100 -> $0100
        (the CMP #$0100 / LDA #$0100 pair); if the counter moved, blend
        $0F54 -> $0F56 at t = the new counter (JSL $90:D2C9); if the word
        changed, store it to $0F52 (90:D861, the sole value-changing writer,
        through a WRAM bank mirror) and upload 2 bytes to CGRAM $00BE.
      blend (90:D2C9): t == 0 -> start; t & $FF == 0 -> end; else per 5-bit
        channel v = s + ((d*t)>>8) with d = e - s (the $4202/$4203 unsigned
        multiply, high byte; the <<2/<<3 channel lanes and their ORA #$03 /
        #$07 borrow guards change nothing — verified against the executed
        store timeline, receipts probes/fade1-default).
      task entries (one-shots inside the palette-task driver's step programs):
        colour (90:D6B2): $0F54 = the slot's colour word, $0F56 = $0F54,
                          $0F58 = 1, $0F5A = $FFFF (reset; the tail then
                          blends at t=0 -> the start colour)
        black  (90:D6E7): $0F56 = 0, $0F58 = 0, $0F5A = 8
        white  (90:D6F5): $0F56 = $7FFF, $0F58 = 0, $0F5A = $10
        rate   (90:D706): $0F5A = $FFF0 (blend back toward the start)
    """
    law = {}
    # the tail: the clamp pair, the counter cell, the blend call, the store
    # (operand offsets: the opcode sits one byte below each operand)
    if opnd(rom, "fade_tail", 0x01, 0xAD, 2) != 0x0F58:          # LDA $0F58
        raise Refusal("fade tail: the counter cell is not $0F58")
    if opnd(rom, "fade_tail", 0x05, 0x6D, 2) != 0x0F5A:          # ADC $0F5A
        raise Refusal("fade tail: the rate cell is not $0F5A")
    if opnd(rom, "fade_tail", 0x0B, 0xC9, 2) != 0x0100:          # CMP #$0100
        raise Refusal("fade tail: the counter clamp is not $0100")
    if opnd(rom, "fade_tail", 0x10, 0xA9, 2) != 0x0100:          # LDA #$0100
        raise Refusal("fade tail: the counter clamp value is not $0100")
    if opnd(rom, "fade_tail", 0x13, 0xCD, 2) != 0x0F58:          # CMP $0F58
        raise Refusal("fade tail: the counter compare is not $0F58")
    if opnd(rom, "fade_tail", 0x18, 0x8D, 2) != 0x0F58:          # STA $0F58
        raise Refusal("fade tail: the counter store is not $0F58")
    if opnd(rom, "fade_tail", 0x27, 0x22, 3) != SITES["fade_blend"][0]:   # JSL blend
        raise Refusal("fade tail: the blend call does not target the blend site")
    if opnd(rom, "fade_tail", 0x2B, 0xCD, 2) != 0x0F52:          # CMP $0F52
        raise Refusal("fade tail: the staging cell is not $0F52")
    if opnd(rom, "fade_tail", 0x30, 0x8D, 2) != 0x0F52:          # STA $0F52
        raise Refusal("fade tail: the store target is not $0F52")
    law["cgram_colour"] = opnd(rom, "fade_tail", 0x3D, 0xA9, 2)  # LDA #$00BE
    law["upload_words"] = opnd(rom, "fade_tail", 0x42, 0xA2, 2)  # LDX #$0002
    # the blend: the multiply port
    if opnd(rom, "fade_blend", 0x13, 0x8D, 2) != 0x4202:          # STA $4202
        raise Refusal("fade blend: the multiply port is not $4202")
    # the task entries
    if opnd(rom, "fade_entry_colour", 0x04, 0xCD, 2) != 0x0F54:   # CMP $0F54
        raise Refusal("fade colour entry: the compare cell is not $0F54")
    if opnd(rom, "fade_entry_colour", 0x09, 0x8D, 2) != 0x0F54:   # STA $0F54
        raise Refusal("fade colour entry: the start cell is not $0F54")
    if opnd(rom, "fade_entry_colour", 0x22, 0xAD, 2) != 0x0F54:   # LDA $0F54
        raise Refusal("fade colour entry: the end source is not $0F54")
    if opnd(rom, "fade_entry_colour", 0x25, 0x8D, 2) != 0x0F56:   # STA $0F56
        raise Refusal("fade colour entry: the end cell is not $0F56")
    if opnd(rom, "fade_entry_colour", 0x2B, 0x8D, 2) != 0x0F58:   # STA $0F58
        raise Refusal("fade colour entry: the counter cell is not $0F58")
    if opnd(rom, "fade_entry_colour", 0x31, 0x8D, 2) != 0x0F5A:   # STA $0F5A
        raise Refusal("fade colour entry: the rate cell is not $0F5A")
    law["counter_reset"] = opnd(rom, "fade_entry_colour", 0x28, 0xA9, 2)  # LDA #$0001
    law["rate_reset"] = opnd(rom, "fade_entry_colour", 0x2E, 0xA9, 2)     # LDA #$FFFF
    law["rate_black"] = opnd(rom, "fade_entry_black", 0x07, 0xA9, 2)      # LDA #rate
    law["white"] = opnd(rom, "fade_entry_white", 0x01, 0xA9, 2)           # LDA #white
    law["rate_white"] = opnd(rom, "fade_entry_white", 0x0A, 0xA9, 2)      # LDA #rate
    law["rate_down"] = opnd(rom, "fade_entry_rate", 0x01, 0xA9, 2)        # LDA #rate
    if opnd(rom, "fade_entry_black", 0x0A, 0x8D, 2) != 0x0F5A or \
       opnd(rom, "fade_entry_white", 0x0D, 0x8D, 2) != 0x0F5A or \
       opnd(rom, "fade_entry_rate", 0x04, 0x8D, 2) != 0x0F5A:
        raise Refusal("fade task entry: a rate store does not target $0F5A")
    # the task program: 4-byte [routine ptr][delay] steps; the fade-critical
    # steps must run the four parameter entries as one-shots (delay 1), in the
    # law's order colour -> white -> rate -> black
    steps = fade_program(rom)
    ents = {SITES["fade_entry_colour"][0] & 0xFFFF: "colour",
            SITES["fade_entry_white"][0] & 0xFFFF: "white",
            SITES["fade_entry_rate"][0] & 0xFFFF: "rate",
            SITES["fade_entry_black"][0] & 0xFFFF: "black"}
    idx = {}
    for i, (p, d) in enumerate(steps):
        if ents.get(p) and d == 1:
            idx.setdefault(ents[p], i)
    if set(ents.values()) - set(idx):
        raise Refusal("fade program: a parameter entry is missing or not a one-shot")
    if not idx["colour"] < idx["white"] < idx["rate"] < idx["black"]:
        raise Refusal("fade program: the parameter entries are not in the law's order")
    law["program"] = [{"routine": "%04X" % p, "delay": d} for p, d in steps]
    return law


def fade_program(rom):
    """the palette-task step program at the gated site: [(routine, delay)]."""
    a = fo(SITES["fade_program"][0])
    n = SITES["fade_program"][1]
    if n % 4:
        raise Refusal("fade program site is not a whole number of steps")
    out = []
    for i in range(0, n, 4):
        out.append((W(rom, a + i), W(rom, a + i + 2)))
    return out


def fade_blend(start, end, t):
    """the blend word at counter t (the 90:D2C9 law): t == 0 -> start,
    t & $FF == 0 -> end, else per 5-bit channel s + ((d*t)>>8), d = e - s."""
    if t == 0:
        return start
    if t & 0xFF == 0:
        return end
    out = 0
    for shift in (0, 5, 10):
        s = (start >> shift) & 0x1F
        e = (end >> shift) & 0x1F
        d = e - s
        v = s + ((d * t) >> 8) if d >= 0 else s - (((-d) * t) >> 8)
        out |= (v & 0x1F) << shift
    return out


class FadeState(object):
    """the fade cells ($0F52/$0F54/$0F56/$0F58/$0F5A) from power-on, stepped by
    the recording's own engine calls: a task entry ("colour"/"black"/"white"/
    "rate", applied when the entry runs — before the same pass's tail) and a
    tail pass ("tail"). The oracle's own driver cadence drives the stepping;
    no frame arithmetic anywhere."""

    def __init__(self, law):
        self.law = law
        self.F52 = self.F54 = self.F56 = self.F58 = self.F5A = 0

    def entry(self, kind, colour=None):
        if kind == "colour":
            self.F54 = (colour or 0) & 0xFFFF
            self.F56 = self.F54
            self.F58 = self.law["counter_reset"]
            self.F5A = self.law["rate_reset"]
        elif kind == "black":
            self.F56 = 0
            self.F58 = 0
            self.F5A = self.law["rate_black"]
        elif kind == "white":
            self.F56 = self.law["white"]
            self.F58 = 0
            self.F5A = self.law["rate_white"]
        elif kind == "rate":
            self.F5A = self.law["rate_down"]
        else:
            raise Refusal("unknown fade stream row %r" % (kind,))

    def tail(self):
        c = (self.F58 + self.F5A) & 0xFFFF
        if c & 0x8000:                      # BPL fails -> TDC (dp 0) -> 0
            c = 0
        elif c > 0x100:                     # CMP #$0100 / BMI
            c = 0x100
        if c == self.F58:                   # BEQ: nothing moves
            return None
        self.F58 = c
        w = fade_blend(self.F54, self.F56, c)
        if w != self.F52:
            self.F52 = w                    # the store at 90:D861
            return w
        return None


FADE_ROWS = ("colour", "black", "white", "rate", "tail")


def fade_word(rom, stream):
    """run the fade law over `stream` (ordered ("colour", c)/("black", None)/
    ("white", None)/("rate", None)/("tail", None) rows — the recording's own
    engine calls) and return the produced $0F52."""
    st = FadeState(fade_law(rom))
    for kind, val in stream:
        if kind == "tail":
            st.tail()
        else:
            st.entry(kind, val)
    return st.F52


def runtime_cells(rom, zone, record_shift=0, fade_stream=None):
    """the five produced cells for `zone` (+ provenance rows for the manifest).

    fade_stream: the recording's ordered fade rows (("colour", c), ("black",
    None), ("white", None), ("rate", None), ("tail", None) — the engine calls
    zone_check captures at the task entries and the driver tail). With a
    stream, $0F52 is the fade law's word after those calls (the value at the
    recording's loader completion); with None it is the power-on /
    completed-fade rest value 0 — the build path, and the value at every
    loader completion the measured path reaches when no fade is in flight."""
    state = char_state(rom, zone)
    rec1, rec2 = record_words(rom, state, record_shift)
    if fade_stream is None:
        cells = {"0F52": 0, "0B17": hud_style(rom), "2437": loader_dp(rom)}
        fade_prov = {"law": "power-on rest value (no fade stream); the system: "
                            "character_palette.fade_law", "rows": 0, "events": 0}
    else:
        for kind, _val in fade_stream:
            if kind not in FADE_ROWS:
                raise Refusal("fade stream row %r is not a law row" % (kind,))
        cells = {"0F52": fade_word(rom, fade_stream), "0B17": hud_style(rom),
                 "2437": loader_dp(rom)}
        fade_prov = {"law": "character_palette.fade_law over the recording's own "
                            "engine calls (task entries + driver tail passes)",
                     "rows": len(fade_stream),
                     "events": sum(1 for k, _v in fade_stream if k != "tail")}
    if state is not None:
        cells["0A2F"] = rec1
        cells["0A79"] = rec2
    else:
        cells["0A2F"] = None
        cells["0A79"] = None
    prov = {
        "zone": zone,
        "state": None if state is None else {k: state[k] for k in sorted(state)
                                             if k not in ("verified", "mode_verified")},
        "state_verification": None if state is None else state.get("verified"),
        "mode_verification": None if state is None else state.get("mode_verified"),
        "cells": cells,
        "fade": fade_prov,
        "producers": [
            "$0A2F/$0A79: char1 8F:8255 (form) / 8F:9326 (dog-only) and char2 8F:94F9, "
            "from the C4/8F character tables",
            "$0F52: the screen-fade law (tail 90:D832, blend 90:D2C9, entries "
            "90:D6B2/D6E7/D6F5/D706, program 90:D67E); consumer 90:CC6C",
            "$0B17: no writer on the measured path (power-on 0); consumer 8C:AFDD",
            "$2437: TDC/STA $7E:2437 at 90:9082 stores the loader's dp (the 90:924D restore)",
        ],
    }
    return cells, prov
