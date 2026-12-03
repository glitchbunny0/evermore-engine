#!/usr/bin/env python3
"""intro_timeline.py — port-003 intro timeline importer: the intro camera
path (two straight legs after a zone-entry set) and the intro fade-in as a
native timeline law whose numbers come from the owner ROM.

Engine law (witnessed live on the oracle, receipts r04-r09 of this
mission; the lead spikes S09/S20 fixed the observable phases first):

  zone entry (f505, $90:94D2 block): camera := (entity_x - $80,
    entity_y - $70) at the SBC immediates $90:94DA / $90:9509.
  per frame (f506 on, $90:9E98): target := previous camera ($12/$14);
    camera := anchor ($242B/$242D) in absolute mode (BPL at $90:9EA9);
    then the seek steps camera toward the target by speed
    ($16 = $242F >> 4, the LSR x4 law at $90:9F29) per axis, landing
    exactly ($90:9F46..9F90).
  The anchors/speed are event-VM script stores (bank $8C): each anchor
  word is (operand byte & $FF) << 3 read through the 24-bit script
  pointer dp$82/$83/$84 (LDA [$82] at $8C:DB6A/DB77, AND #$00FF, ASL x3,
  STA $0000,X/Y at $8C:DB74/DB81). The operand bytes live in ROM bank
  $93 (the VM program frames; file == bus witnessed): x0/y0 at
  $93:E488/E489, the leg re-assert x / leg-2 y target at $93:E4FE/E4FF.
  The fade-in: the counter cell $7E:107E is stepped INA per frame
  ($8F:DC0C, store $8F:DC0D) and presents one frame later clamped at 15.

Capture-sourced anchors (the only run-time constants NOT read from the
ROM; each carries its value and the spike that fixed it): the zone-entry
frame, the first updater pass, the speed word, the leg-2 start, the
fade counter start/lag/clamp, the pre-fade blank value, the window.
Anchor table (values; full provenance in intro_timeline.json and the
mission receipts progress doc):
  SET_FRAME 505, LEG1_START 506, SPEED_WORD 0x0010 (speed = >>4 = 1),
  LEG2_START 1018, COUNTER_START 507, FADE_LAG 1, BRIGHT_CLAMP 15,
  BLANK_VALUE 0x8F, WINDOW [480, 2100] - 9 anchors.

Native output (--out, a private/generated directory, never committed):
  intro_timeline.json  the law resource: constants with provenance rows
                       (rom_site with bank/address/opcode, or anchor with
                       value + spike), the derived leg boundaries, the
                       consistency notes
  manifest.json        provenance: tool md5s, gate row, site/anchor counts

SNES layouts (WRAM/VRAM images) exist nowhere in this importer — the law
reads instruction opcodes/immediates and the four script operand bytes,
nothing else.
"""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# ---------------------------------------------------------------- sites
# Every law site: address -> (expected bytes, name). The expected bytes are
# the instruction encoding witnessed live and read from the ROM file.
# Banks $8C/$90/$8F are code banks; bank $93 is the VM script stream.
SITES = {
    # the VM anchor handler: fetch (dp$82 = 24-bit script pointer), mask,
    # <<3, store to the anchor word indexed by X ($242B) / Y ($242D)
    "vm_fetch_x":      (0x8CDB6A, [0xA7, 0x82]),        # LDA [$82]
    "vm_inc_ptr_x":    (0x8CDB6C, [0xE6, 0x82]),        # INC $82
    "vm_mask_x":       (0x8CDB6E, [0x29, 0xFF, 0x00]),  # AND #$00FF
    "vm_shift_x":      (0x8CDB71, [0x0A, 0x0A, 0x0A]),  # ASL x3
    "vm_store_x":      (0x8CDB74, [0x9D, 0x00, 0x00]),  # STA $0000,X
    "vm_fetch_y":      (0x8CDB77, [0xA7, 0x82]),        # LDA [$82]
    "vm_inc_ptr_y":    (0x8CDB79, [0xE6, 0x82]),        # INC $82
    "vm_mask_y":       (0x8CDB7B, [0x29, 0xFF, 0x00]),  # AND #$00FF
    "vm_shift_y":      (0x8CDB7E, [0x0A, 0x0A, 0x0A]),  # ASL x3
    "vm_store_y":      (0x8CDB81, [0x99, 0x00, 0x00]),  # STA $0000,Y
    # the per-frame camera updater
    "up_target_x_ld":  (0x909E9E, [0xA5, 0xBF]),        # LDA $BF
    "up_target_x_st":  (0x909EA0, [0x85, 0x12]),        # STA $12
    "up_target_y_ld":  (0x909EA2, [0xA5, 0xC1]),        # LDA $C1
    "up_target_y_st":  (0x909EA4, [0x85, 0x14]),        # STA $14
    "up_mode_ld":      (0x909EA6, [0xAD, 0x2B, 0x24]),  # LDA $242B
    "up_mode_bmi":     (0x909EA9, [0x30, 0x0A]),        # BMI -> chase mode;
                                                       # fall-through = absolute
    "up_abs_x":        (0x909EAB, [0x85, 0xBF]),        # STA $BF
    "up_abs_y_ld":     (0x909EAD, [0xAD, 0x2D, 0x24]),  # LDA $242D
    "up_abs_y":        (0x909EB0, [0x85, 0xC1]),        # STA $C1
    "up_speed_ld":     (0x909F26, [0xAD, 0x2F, 0x24]),  # LDA $242F
    "up_speed_lsr":    (0x909F29, [0x4A, 0x4A, 0x4A, 0x4A]),  # LSR x4
    "up_speed_st":     (0x909F2D, [0x85, 0x16]),        # STA $16
    "up_seekx_ld":     (0x909F46, [0xA5, 0xBF]),        # LDA $BF
    "up_seekx_sbc":    (0x909F49, [0xE5, 0x12]),        # SBC $12
    "up_seekx_up":     (0x909F54, [0xA5, 0x12, 0x18, 0x65, 0x16,
                                     0x85, 0xBF]),      # x = target + speed
    "up_seekx_dn":     (0x909F5D, [0x49, 0xFF, 0xFF]),  # EOR #$FFFF
    "up_seekx_dn_st":  (0x909F64, [0xA5, 0x12, 0x38, 0xE5, 0x16,
                                     0x85, 0xBF]),      # x = target - speed
    "up_seeky_ld":     (0x909F6B, [0xA5, 0xC1]),        # LDA $C1
    "up_seeky_sbc":    (0x909F6E, [0xE5, 0x14]),        # SBC $14
    "up_seeky_up":     (0x909F79, [0xA5, 0x14, 0x18, 0x65, 0x16,
                                     0x85, 0xC1]),      # y = target + speed
    "up_seeky_dn":     (0x909F82, [0x49, 0xFF, 0xFF]),  # EOR #$FFFF
    "up_seeky_dn_st":  (0x909F89, [0xA5, 0x14, 0x38, 0xE5, 0x16,
                                     0x85, 0xC1]),      # y = target - speed
    # the zone-entry camera set
    "ze_x_sbc":        (0x9094DA, [0xE9, 0x80, 0x00]),  # SBC #$0080
    "ze_x_st":         (0x9094DD, [0x85, 0xBF]),        # STA $BF
    "ze_y_sbc":        (0x909509, [0xE9, 0x70, 0x00]),  # SBC #$0070
    "ze_y_st":         (0x90950C, [0x85, 0xC1]),        # STA $C1
    # the fade-in stepper
    "fade_step":       (0x8FDC0C, [0x1A]),              # INA
    "fade_store":      (0x8FDC0D, [0x8D, 0x7E, 0x10]),  # STA $107E
}

# the four script operand bytes (ROM bank $93; the VM program stream):
# name -> (snes address, <<3 value). The word the VM stores is byte << 3.
OPERANDS = {
    "x_start":  (0x93E488, 0x00 << 3),   # anchor x at VM start   -> 0
    "y_start":  (0x93E489, 0x42 << 3),   # anchor y at VM start   -> 528
    "x_end":    (0x93E4FE, 0x40 << 3),   # leg re-assert x target -> 512
    "y_end":    (0x93E4FF, 0x00 << 3),   # leg-2 y target         -> 0
}

# capture-sourced anchors: value + the spike that fixed it. The zone-entry
# frame and the first updater pass are the zone-load-relative start the
# brief names (zone load f387..397, black window from f311; driver = VM
# script timing, not decoded to a wait command).
ANCHORS = {
    "SET_FRAME": {"value": 505,
                  "spike": "S20 (spikes/20-camera-writer/s20.out) zone-entry "
                           "stores at f505; r02 series A/B: y[505]=0, y[506]=528",
                  "note": "zone-load-relative start: the zone loads "
                          "f387..f397 and the black window runs from f311 "
                          "(lead S09); the camera set lands 118 frames "
                          "after the zone locator fires. The driver is the "
                          "event VM, not decoded to a wait command"},
    "LEG1_START": {"value": 506,
                   "spike": "S20 first absolute-path stores at f506; r06 "
                            "updater-entry probe: passes from f506 only",
                   "note": "first per-frame updater pass; the speed word is "
                           "VM-stored in the same window"},
    "SPEED_WORD": {"value": 0x0010,
                   "spike": "r05 anchor watch: $8C:DBCD store a=0010 x=242F "
                            "at f506",
                   "note": "the $242F word; speed = SPEED_WORD >> 4 (the "
                           "LSR x4 law at $90:9F29). The operand byte that "
                           "feeds this store is consumed by a VM expression "
                           "(JSL chain), so the word itself is the anchor"},
    "LEG2_START": {"value": 1018,
                   "spike": "r05/r07: the $242B/$242D re-assert stores "
                            "(a=0200, a=0000) at f1018",
                   "note": "equals LEG1_START + (x_end - x_start)/speed "
                           "(the leg-2 anchor write lands on the leg-1 "
                           "arrival); carried as a consistency note"},
    "COUNTER_START": {"value": 507,
                      "spike": "r15 counter watch: first $107E store f507 "
                               "(value 1), one per frame to f525 (19)",
                      "note": "the fade counter cell $7E:107E starts one "
                              "frame after LEG1_START"},
    "FADE_LAG": {"value": 1,
                 "spike": "r15 store values vs the M364 trace (r03 A/B): "
                          "store 1 in window f507 presents as INIDISP $01 "
                          "at f508",
                 "note": "frames from a counter store to its presentation"},
    "BRIGHT_CLAMP": {"value": 15,
                     "spike": "r03 traces A/B: display stops at $0F at f522 "
                              "while the counter passes 15",
                     "note": "the applied clamp of the ramp; the applier "
                             "site (a DMA feed, no CPU $2100 writes in "
                             "window) was not decoded"},
    "BLANK_VALUE": {"value": 0x8F,
                    "spike": "r03 traces A/B: f311..f507 all $8F",
                    "note": "force blank with brightness 15 before the ramp"},
    "WINDOW": {"value": [480, 2100],
               "spike": "the mission brief check window; r02 series A/B and "
                        "r03 traces A/B cover it",
               "note": "check window lo/hi (dump frames)"},
}


class ImportRefusal(Exception):
    """Named refusal of the importer (before any output is written)."""


def md5b(b):
    return hashlib.md5(b).hexdigest()


def md5_file(p):
    return md5b(open(p, "rb").read())


def fo(a):
    return a & 0x3FFFFF


def imm16(rom, insn_addr):
    return rom[fo(insn_addr) + 1] | rom[fo(insn_addr) + 2] << 8


# ------------------------------------------------------------ SNES reads
def read_law(rom):
    """Read every law site (opcode checked) and the four operand bytes;
    return the native law dict with per-constant provenance."""
    site_rows = []
    for name, (addr, expect) in sorted(SITES.items()):
        got = rom[fo(addr):fo(addr) + len(expect)]
        if list(got) != list(expect):
            raise ImportRefusal(
                "site %06X (%s): bytes %s are not %s"
                % (addr, name, got.hex(" ").upper(),
                   " ".join("%02X" % b for b in expect)))
        site_rows.append({"site": "%06X" % addr, "bytes":
                          " ".join("%02X" % b for b in expect),
                          "name": name})

    ops = {}
    for name, (addr, witnessed) in sorted(OPERANDS.items()):
        b = rom[fo(addr)]
        ops[name] = {"byte": b, "word": b << 3, "site": "%06X" % addr,
                     "owner_rom_witnessed_word": witnessed}

    speed = ANCHORS["SPEED_WORD"]["value"] >> 4
    if speed <= 0 or (ANCHORS["SPEED_WORD"]["value"] & 0x0F) != 0:
        raise ImportRefusal(
            "speed word %04X: speed nibble must be positive and the "
            "fraction nibble zero (the witnessed law has no sub-pixel "
            "carry)" % ANCHORS["SPEED_WORD"]["value"])

    ze_x_off = imm16(rom, SITES["ze_x_sbc"][0])
    ze_y_off = imm16(rom, SITES["ze_y_sbc"][0])

    constants = {
        "x_start": {"value": ops["x_start"]["word"], "kind": "rom_site",
                    "site": ops["x_start"]["site"], "law": "operand byte << 3"},
        "y_start": {"value": ops["y_start"]["word"], "kind": "rom_site",
                    "site": ops["y_start"]["site"], "law": "operand byte << 3"},
        "x_end": {"value": ops["x_end"]["word"], "kind": "rom_site",
                  "site": ops["x_end"]["site"], "law": "operand byte << 3"},
        "y_end": {"value": ops["y_end"]["word"], "kind": "rom_site",
                  "site": ops["y_end"]["site"], "law": "operand byte << 3"},
        "speed": {"value": speed, "kind": "anchor_derived",
                  "anchor": "SPEED_WORD", "law": "SPEED_WORD >> 4"},
        "fade_step": {"value": 1, "kind": "rom_site",
                      "site": "%06X" % SITES["fade_step"][0],
                      "law": "INA opcode 1A"},
        "zone_entry_x_offset": {"value": ze_x_off, "kind": "rom_site",
                                "site": "%06X" % SITES["ze_x_sbc"][0],
                                "law": "SBC immediate"},
        "zone_entry_y_offset": {"value": ze_y_off, "kind": "rom_site",
                                "site": "%06X" % SITES["ze_y_sbc"][0],
                                "law": "SBC immediate"},
    }
    for k in ("SET_FRAME", "LEG1_START", "SPEED_WORD", "LEG2_START",
              "COUNTER_START", "FADE_LAG", "BRIGHT_CLAMP", "BLANK_VALUE",
              "WINDOW"):
        a = ANCHORS[k]
        v = a["value"]
        constants[k.lower()] = {"value": v, "kind": "anchor",
                                "spike": a["spike"], "note": a["note"]}

    # derived boundaries and consistency notes (no refusal: a mutated ROM
    # legitimately breaks them; the check asserts them on the owner ROM)
    leg1_frames = (constants["x_end"]["value"] - constants["x_start"]["value"]) \
        // speed
    leg2_frames = (constants["y_start"]["value"] - constants["y_end"]["value"]) \
        // speed
    derived = {
        "leg1_arrival": ANCHORS["LEG1_START"]["value"] + leg1_frames,
        "leg2_end": ANCHORS["LEG2_START"]["value"] + leg2_frames,
        "fade_first_display": ANCHORS["COUNTER_START"]["value"]
        + ANCHORS["FADE_LAG"]["value"],
        "leg2_start_matches_leg1_arrival":
            ANCHORS["LEG2_START"]["value"]
            == ANCHORS["LEG1_START"]["value"] + leg1_frames,
    }
    return {
        "mission": "port-003 intro timeline",
        "constants": constants,
        "operands": ops,
        "anchors": {k: dict(v) for k, v in ANCHORS.items()},
        "derived": derived,
        "site_table": site_rows,
        "engine_law": {
            "cells": {"camera_x": "$7E:00BF", "camera_y": "$7E:00C1",
                      "anchor_x": "$7E:242B", "anchor_y": "$7E:242D",
                      "speed_word": "$7E:242F", "fade_counter": "$7E:107E",
                      "script_ptr": "dp $82/$83/$84"},
            "updater": "per frame from LEG1_START: target := previous "
                       "camera; camera := anchor; seek target by speed "
                       "per axis (exact landing)",
            "anchor_law": "anchor word = (script operand byte & $FF) << 3, "
                          "stored by the event VM (bank $8C) through the "
                          "script pointer dp$82",
            "fade_law": "counter $107E steps INA per frame from "
                        "COUNTER_START; presents FADE_LAG later, clamped "
                        "at BRIGHT_CLAMP; blank releases at the first "
                        "presented step",
        },
    }


# ------------------------------------------------------ the timeline law
def law_values(c, lo, hi, mut=None):
    """The per-frame table (dump-frame indexed). Frame f is drawn with the
    camera after window f-1's pass (the lead's S10 law), so a store in
    window w presents at dump f = w+1. mut: optional dict of constant
    overrides (the negatives)."""
    g = {k: v["value"] for k, v in c.items()}
    if mut:
        g.update(mut)
    x0, y0 = g["x_start"], g["y_start"]
    xe, ye = g["x_end"], g["y_end"]
    s = g["speed"]
    f_set = g["set_frame"]
    f1 = g["leg1_start"]
    f2 = g["leg2_start"]
    step = g["fade_step"]
    fstart = g["counter_start"] + g["fade_lag"]
    clamp = g["bright_clamp"]
    blank = g["blank_value"]
    rows = []
    for f in range(lo, hi + 1):
        if f <= f1:
            x = x0
        else:
            x = x0 + min((f - f1) * s, max(xe - x0, 0))
        if f <= f_set:
            y = 0
        elif f <= f2:
            y = y0
        else:
            y = max(y0 - (f - f2) * s, ye)
        if f < fstart:
            ini = blank
        else:
            ini = min(step * (f - fstart + 1), clamp)
        rows.append({"f": f, "x": x, "y": y, "inidisp": ini,
                     "bright": ini & 0x0F, "blank": ini >> 7})
    return rows


def timeline_table(tl, lo, hi, mut=None):
    return law_values(tl["constants"], lo, hi, mut)


# --------------------------------------------------------------- module
def resolve_module(pin, rel):
    if pin:
        p = os.path.join(pin, rel)
        if os.path.isfile(p):
            return p
        raise ImportRefusal("%s not found under pin %s" % (rel, pin))
    here = os.path.dirname(os.path.abspath(__file__))
    p = os.path.join(here, "..", "..", "..", rel)
    return os.path.normpath(p)


def import_rom_gate(re_pin):
    path = resolve_module(re_pin, os.path.join("tools", "rom_gate.py"))
    if not os.path.isfile(path):
        raise ImportRefusal("tools/rom_gate.py not found at %s" % path)
    directory = os.path.dirname(path)
    if directory not in sys.path:
        sys.path.insert(0, directory)
    import rom_gate  # noqa: E402  the shared banked gate, imported unmodified
    return rom_gate, path


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom", required=True)
    ap.add_argument("--re-pin", default=None,
                    help="soe-re pin export root (banked rom_gate)")
    ap.add_argument("--out", required=True,
                    help="generated native resources dir (private)")
    args = ap.parse_args(argv)

    ROM_GATE = None
    gate_path = None
    try:
        ROM_GATE, gate_path = import_rom_gate(args.re_pin)
    except ImportRefusal as e:
        sys.stderr.write("REFUSED: %s\n" % e)
        return 2
    try:
        rom, rev, rom_md5 = ROM_GATE.gate_file(args.rom)
    except ROM_GATE.RomGateRefusal as e:
        sys.stderr.write("%s: %s\n" % (ROM_GATE.REFUSAL_PREFIX, e))
        return 2

    try:
        tl = read_law(rom)
    except ImportRefusal as e:
        sys.stderr.write("%s: %s\n" % (ROM_GATE.REFUSAL_PREFIX, e))
        return 2

    tl["rom"] = {"md5": rom_md5, "revision": rev}
    tl["tools"] = {"rom_gate.py": {"path_used": gate_path,
                                   "md5": md5_file(gate_path)},
                   "intro_timeline.py": {"md5": md5_file(
                       os.path.abspath(__file__))}}
    tl["anchors_source"] = {
        "note": "the capture-sourced anchors are the only run-time "
                "constants of the LAW not read from the ROM",
        "spikes": "L/spikes/09-intro-engine, L/spikes/20-camera-writer "
                  "(lead) and port-003 receipts r02-r15 (worker)"}

    os.makedirs(args.out, exist_ok=True)
    with open(os.path.join(args.out, "intro_timeline.json"), "w") as f:
        json.dump(tl, f, indent=1, sort_keys=True)
    man = {
        "mission": "port-003 intro timeline",
        "rom": {"md5": rom_md5, "revision": rev},
        "tools": tl["tools"],
        "site_counts": {"opcode_checked_law_sites": len(SITES),
                        "script_operand_sites": len(OPERANDS)},
        "anchor_count": len(ANCHORS),
        "anchors": {k: v["value"] for k, v in ANCHORS.items()},
        "constants": {k: v["value"] for k, v in tl["constants"].items()},
        "derived": tl["derived"],
        "native_resources": {"intro_timeline.json":
                             md5_file(os.path.join(args.out,
                                                   "intro_timeline.json"))},
    }
    with open(os.path.join(args.out, "manifest.json"), "w") as f:
        json.dump(man, f, indent=1, sort_keys=True)
    print("IMPORT OK:", args.out)
    print("law sites", len(SITES), "checked; operands",
          {k: v["word"] for k, v in tl["operands"].items()},
          "; anchors", len(ANCHORS))
    return 0


if __name__ == "__main__":
    sys.exit(main())
