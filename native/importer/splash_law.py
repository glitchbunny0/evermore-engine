#!/usr/bin/env python3
"""splash_law.py — the splash routine importer (port-026; was the M502 splash
timeline importer, rung 2).

BUILD OUTPUT (port-026, the measured path): splash_routine.json — every
immediate, store target and table the native splash ROUTINE
(native/engine/splash/splash_routine.gd, the transcription of 80:B5EC..80:B760)
consumes, each read at its named instruction site of the owner ROM behind the
shared ROM gate and opcode checked: the 15 law sites below, the six shadow
stores of the init block, the three force-blank shadow writes, the BG3 shadow
writes, the CGRAM index write, the exit path's force-blank shadow write, and the two
16-entry wobble tables (32-word windows, the ROM words the engine consumes).
It carries NO capture-sourced constant: no T_LOADS, LAG, PLAG,
BLANK_END_OFFSET and no driver-blank boundary (the routine's load pass end is
the tape's recorded wait flag, poweron-tape/2; the presentation is the shared
NMI upload convention; the blank end is the exit path's own frames).

CHECK-ONLY REFERENCE (--timeline-reference, never on the build list): the M502
timeline law below, kept for native/checks/splash_timeline_check.py:

Transcribes the splash timeline law of the lead spike
spikes/05-timeline-law/s05.py (architect ratified, unchanged) as an importer:
every parameter is read at its named instruction site in the owner ROM behind
the shared ROM gate, opcode checked per site. The two wobble tables are read
at the addresses held by the two `adc long,X` operands. The four
capture-sourced anchors of the ratified method are carried with their values
and the spike that fixed them (T_LOADS, LAG, PLAG, blank end = loop end + 3);
they are the only run-time constants of the LAW that are not read from the
ROM. The INIDISP schedule (boot / driver-blank / on / end) is display
provenance: its values are read at named ROM sites, its pre-law boundary
(the driver-blank start frame) is named separately in the manifest as a
capture-sourced boundary, not a law constant.

Native output (--out, a private/generated directory, never committed):
  splash_routine.json   (default, the build) the routine resource described above
  splash_timeline.json  (--timeline-reference only) the check-side timeline resource: the 15 parameters with sites,
                        the two 16-entry tables, the four anchors, the
                        INIDISP display values with sites, the site table
                        (addresses and opcodes only — no ROM bytes beyond
                        the table words the engine consumes as native data)
  manifest.json         provenance: tool md5s, gate row, counts

SNES layouts (VRAM/CGRAM/OAM/WRAM images) exist nowhere in this importer —
the timeline law reads instruction operands and table words, nothing else.
"""
import argparse
import hashlib
import json
import os
import sys

sys.dont_write_bytecode = True

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# ---------------------------------------------------------------- sites
# The timeline law, every parameter at its named instruction site
# (address = PC of the opcode; the value is the instruction's immediate).
# Site list and opcode law: lead spike s05.py P/expect_op (unchanged).
LDA_IMM, SBC_IMM, ADC_IMM, AND_IMM, CMP_IMM = 0xA9, 0xE9, 0x69, 0x29, 0xC9
ADC_LONG_X = 0x7F
P = dict(h1_init=0x80B633, v1_init=0x80B639, h2_init=0x80B63F, v2_init=0x80B645,
         inidisp_on=0x80B669, wait_n=0x80B66F, ctr_init=0x80B69C,
         h_step=0x80B6A6, v_step=0x80B6B6, x_step=0x80B6DB, x_mask=0x80B6DE,
         fade_in_end=0x80B6F1, fade_out_end=0x80B724, fade_out_base=0x80B72E,
         v_end=0x80B736)
EXPECT_OP = dict(h1_init=LDA_IMM, v1_init=LDA_IMM, h2_init=LDA_IMM, v2_init=LDA_IMM,
                 inidisp_on=LDA_IMM, wait_n=LDA_IMM, ctr_init=LDA_IMM,
                 h_step=SBC_IMM, v_step=ADC_IMM, x_step=ADC_IMM, x_mask=AND_IMM,
                 fade_in_end=CMP_IMM, fade_out_end=CMP_IMM,
                 fade_out_base=ADC_IMM, v_end=CMP_IMM)
T1_OPERAND, T2_OPERAND = 0x80B6AC, 0x80B6C7   # the two adc long,X table reads

# port-026: the routine's stores, at named sites (address = PC of the opcode).
STA_ABS, STZ_ABS = 0x8D, 0x9C
# the init block's shadow stores: site -> (expected opcode, target cell)
INIT_STORES = dict(bg1h=(0x80B636, STA_ABS, 0x010E), bg1v=(0x80B63C, STA_ABS, 0x0110),
                   bg2h=(0x80B642, STA_ABS, 0x0112), bg2v=(0x80B648, STA_ABS, 0x0114),
                   bg3h=(0x80B64B, STZ_ABS, 0x0116), bg3v=(0x80B651, STA_ABS, 0x0118),
                   inidisp=(0x80B66C, STA_ABS, 0x0106))
BG3V_SITE = 0x80B64E        # LDA #imm16 ; STA $0118 (the BG3 vertical scroll shadow)
CG_INDEX_SITE = 0x80B656    # LDA #imm8 (m8) ; STA $2121 (the CGRAM index of the fade words)
CG_INDEX_STORE = 0x80B658
EXIT_SITE = 0x8085E0        # LDA #imm16 ; STA $0106 at 80:85E3 (the exit path's force-blank shadow)
EXIT_STORE = 0x8085E3
ENTRY_ARG_SITE = 0x80B5EC   # PEA #imm16: the word the routine pulls into $0E6B (80:B61D PLA ; STA $0E6B)
PEA = 0xF4

# INIDISP display values at named sites (address = PC of the opcode).
# boot: the power-on display state the splash is entered under;
# blank: the driver's force-blank shadow writes (three sites, one value);
# end: the $8F shadow write the splash exit path restores.
BOOT_SITE = 0x808020        # LDA #$8F ; STA $2100
BLANK_SITES = [(0x80B603, 0x80B606), (0x80B614, 0x80B617), (0x80B625, 0x80B628)]
END_SITE = 0x808175         # LDA #$8F ; STA $0106 (shadow)

# capture-sourced anchors of the ratified method (values from the lead's
# spikes; the negatives that fixed them ran in S05 and are re-run by the
# check against fresh oracle rows).
ANCHORS = {
    "T_LOADS": {"value": 29, "source": "capture",
                "spike": "S03/S05 (spikes/05-timeline-law)",
                "note": "frame of the scroll/palette init writes"},
    "LAG": {"value": 2, "source": "capture",
            "spike": "S05 (unique fit, next best 240/280)",
            "note": "frames from a shadow write to its presentation"},
    "PLAG": {"value": 1, "source": "capture",
             "spike": "S05 (unique fit, next best 240/280)",
             "note": "frames from a direct CGRAM write to its presentation"},
    "BLANK_END_OFFSET": {"value": 3, "source": "capture",
                         "spike": "S03/S05",
                         "note": "blank end = loop end + 3"},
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


def word_at(rom, a):
    return rom[fo(a)] | rom[fo(a) + 1] << 8


# ------------------------------------------------------------ SNES reads
def read_law(rom):
    """Read the 15 parameters, the two table addresses and the two tables
    at their named sites, opcode checked. Returns the native timeline
    dict (tables as int lists — the engine's native data)."""
    params = {}
    site_rows = []
    for name, addr in P.items():
        op = rom[fo(addr)]
        if op != EXPECT_OP[name]:
            raise ImportRefusal(
                "site %06X (%s): opcode %02X is not %02X"
                % (addr, name, op, EXPECT_OP[name]))
        params[name] = imm16(rom, addr)
        site_rows.append({"site": "%06X" % addr, "opcode": "%02X" % op,
                          "param": name, "immediate": "%04X" % params[name]})
    for addr in (T1_OPERAND, T2_OPERAND):
        if rom[fo(addr)] != ADC_LONG_X:
            raise ImportRefusal(
                "table read site %06X: opcode %02X is not %02X (adc long,X)"
                % (addr, rom[fo(addr)], ADC_LONG_X))
    t1_addr = imm16(rom, T1_OPERAND) | rom[fo(T1_OPERAND) + 3] << 16
    t2_addr = imm16(rom, T2_OPERAND) | rom[fo(T2_OPERAND) + 3] << 16
    # each table is 16 entries (32 B); the x-walk (step 4, mask $3F) reads a
    # 64-B window from the base, so the native data carries 32 words: T1's
    # window is T1 followed by T2, T2's window is T2 plus the following words
    t1 = [word_at(rom, t1_addr + 2 * i) for i in range(32)]
    t2 = [word_at(rom, t2_addr + 2 * i) for i in range(32)]
    site_rows.append({"site": "%06X" % T1_OPERAND, "opcode": "%02X" % ADC_LONG_X,
                      "param": "t1_operand", "immediate": "%06X" % t1_addr})
    site_rows.append({"site": "%06X" % T2_OPERAND, "opcode": "%02X" % ADC_LONG_X,
                      "param": "t2_operand", "immediate": "%06X" % t2_addr})

    # INIDISP display values at their named sites
    boot_op = rom[fo(BOOT_SITE)]
    if boot_op != LDA_IMM:
        raise ImportRefusal("boot INIDISP site %06X: opcode %02X is not %02X"
                            % (BOOT_SITE, boot_op, LDA_IMM))
    ini_boot = rom[fo(BOOT_SITE) + 1]
    blanks = []
    for lda_site, sta_site in BLANK_SITES:
        if rom[fo(lda_site)] != LDA_IMM:
            raise ImportRefusal("blank INIDISP site %06X: opcode %02X is not %02X"
                                % (lda_site, rom[fo(lda_site)], LDA_IMM))
        if rom[fo(sta_site)] != 0x8D:
            raise ImportRefusal("blank INIDISP store %06X: opcode %02X is not STA"
                                % (sta_site, rom[fo(sta_site)]))
        tgt = rom[fo(sta_site) + 1] | rom[fo(sta_site) + 2] << 8
        if tgt != 0x0106:
            raise ImportRefusal(
                "blank INIDISP store %06X does not store to the $0106 shadow "
                "(stores to $%04X)" % (sta_site, tgt))
        blanks.append(imm16(rom, lda_site))
    if len(set(blanks)) != 1:
        raise ImportRefusal("the three blank shadow writes disagree: %r" % blanks)
    ini_blank = blanks[0]
    end_op = rom[fo(END_SITE)]
    if end_op != LDA_IMM:
        raise ImportRefusal("end INIDISP site %06X: opcode %02X is not %02X"
                            % (END_SITE, end_op, LDA_IMM))
    ini_end = rom[fo(END_SITE) + 1]

    return {
        "mission": "M502 splash timeline rung 2",
        "params": params,
        "tables": {"t1": {"address": "%06X" % t1_addr, "words": t1},
                   "t2": {"address": "%06X" % t2_addr, "words": t2}},
        "anchors": ANCHORS,
        "ini_schedule": {
            "boot": {"value": ini_boot, "site": "%06X" % BOOT_SITE,
                     "note": "display state the splash is entered under"},
            "blank": {"value": ini_blank,
                      "sites": ["%06X" % s[0] for s in BLANK_SITES],
                      "note": "driver force-blank shadow writes ($0106); "
                              "the start frame is a capture-sourced boundary, "
                              "not a law constant"},
            "on": {"value": params["inidisp_on"], "site": "%06X" % P["inidisp_on"],
                   "note": "display on, presented at T_LOADS + LAG"},
            "end": {"value": ini_end, "site": "%06X" % END_SITE,
                    "note": "shadow write restored on the splash exit path; "
                            "presented at loop end + BLANK_END_OFFSET"},
            "blank_start": {"source": "capture",
                            "spike": "S03 rows (first force-blank frame)",
                            "note": "carried by the check's series rows, "
                                    "verified per run, not a law constant"},
        },
        "site_table": site_rows,
    }


def read_routine(rom):
    """port-026: the routine resource (the build output). Every value at its
    named, opcode-checked site; no capture-sourced constant."""
    tl = read_law(rom)
    sites = list(tl["site_table"])
    for name, (site, op, target) in INIT_STORES.items():
        got = rom[fo(site)]
        tgt = rom[fo(site) + 1] | rom[fo(site) + 2] << 8
        if got != op or tgt != target:
            raise ImportRefusal("init store %06X (%s): %02X $%04X is not %02X $%04X"
                                % (site, name, got, tgt, op, target))
        sites.append({"site": "%06X" % site, "opcode": "%02X" % got, "param": "store_" + name,
                      "immediate": "%04X" % tgt})
    vals = {}
    for name, site, store, width in (("bg3v_init", BG3V_SITE, None, 2),
                                     ("cg_index", CG_INDEX_SITE, CG_INDEX_STORE, 1),
                                     ("exit_inidisp", EXIT_SITE, EXIT_STORE, 2)):
        if rom[fo(site)] != LDA_IMM:
            raise ImportRefusal("site %06X (%s): opcode %02X is not %02X"
                                % (site, name, rom[fo(site)], LDA_IMM))
        vals[name] = imm16(rom, site) if width == 2 else rom[fo(site) + 1]
        sites.append({"site": "%06X" % site, "opcode": "%02X" % LDA_IMM, "param": name,
                      "immediate": "%04X" % vals[name]})
    if rom[fo(ENTRY_ARG_SITE)] != PEA:
        raise ImportRefusal("site %06X (entry_arg): opcode %02X is not %02X (PEA)"
                            % (ENTRY_ARG_SITE, rom[fo(ENTRY_ARG_SITE)], PEA))
    vals["entry_arg"] = imm16(rom, ENTRY_ARG_SITE)
    sites.append({"site": "%06X" % ENTRY_ARG_SITE, "opcode": "%02X" % PEA, "param": "entry_arg",
                  "immediate": "%04X" % vals["entry_arg"]})
    if rom[fo(CG_INDEX_STORE)] != STA_ABS or imm16(rom, CG_INDEX_STORE) != 0x2121:
        raise ImportRefusal("CGRAM index store %06X is not STA $2121" % CG_INDEX_STORE)
    if rom[fo(EXIT_STORE)] != STA_ABS or imm16(rom, EXIT_STORE) != 0x0106:
        raise ImportRefusal("exit store %06X is not STA $0106" % EXIT_STORE)
    return {
        "resource": "splash-routine/1",
        "mission": "port-026 splash routine",
        "params": dict(tl["params"], **vals),
        "blank_inidisp": tl["ini_schedule"]["blank"]["value"],
        "blank_sites": tl["ini_schedule"]["blank"]["sites"],
        "tables": tl["tables"],
        "site_table": sites,
    }


# ------------------------------------------------------- the timeline law
def s16(v):
    return v - 0x10000 if v & 0x8000 else v


def law(prm, t_loads, lag, t1=None, t2=None, hi=460):
    """The lead s05.py law, verbatim (parameter names kept). Returns
    (ev, last_k): iteration frame -> shadow/palette values after that
    frame's work. A shadow write in iteration frame k is presented at
    k + LAG; direct CGRAM writes at k + PLAG."""
    t1 = prm["t1_words"] if t1 is None else t1
    t2 = prm["t2_words"] if t2 is None else t2
    M = 0xFFFF
    ev = {}
    h1, v1, h2, v2 = prm["h1_init"], prm["v1_init"], prm["h2_init"], prm["v2_init"]
    sh = dict(bg1h=h1, bg1v=v1, bg2h=h2, bg2v=v2,
              ini=prm["inidisp_on"] & 0xFF, w2=0, w3=0)
    k = t_loads
    ev[k] = dict(sh)
    k += prm["wait_n"]                      # wait loop: n frame waits
    x, c = 0, prm["ctr_init"]
    while True:
        # the table read is word(base + x): x steps +4 masked $3F, so the
        # window is 32 words from each table base (s05.py word(t1+x), x<64)
        h1 = (h1 - prm["h_step"]) & M
        sh["bg1h"] = (h1 + t1[x >> 1]) & M
        v1 = (v1 + prm["v_step"]) & M
        sh["bg1v"] = v1
        h2 = (h2 - prm["h_step"]) & M
        sh["bg2h"] = (h2 + t2[x >> 1]) & M
        v2 = (v2 + prm["v_step"]) & M
        sh["bg2v"] = v2
        x = (x + prm["x_step"]) & prm["x_mask"]
        ev[k] = dict(sh)                    # shadows written in this iteration frame
        k += 1                              # jsl wait-frame
        a = c
        if s16((a - prm["fade_in_end"]) & M) < 0:   # cmp #fade_in_end ; bpl -> out
            a = (a + 1) & M
            c = a
            val = None if a & 0x8000 else a
        else:
            c = (c + 1) & M
            if s16((a - prm["fade_out_end"]) & M) >= 0:
                val = None
            else:
                a = (a - 1) & M
                a ^= M
                a = (a + prm["fade_out_base"]) & M
                a >>= 1
                val = a
        if val is not None:
            sh["w2"] = (val >> 2) & 0xFF    # lsr lsr; the low byte is stored
            sh["w3"] = ((val >> 2) & 0xFF) >> 1
            ev.setdefault(k, dict(sh)).update(w2=sh["w2"], w3=sh["w3"])
        if s16((v1 - prm["v_end"]) & M) >= 0:
            break
    return ev, k


def predict(prm, t_loads, lag, plag, **kw):
    """The lead s05.py predict(), verbatim: register-side values present at
    frame f = last shadow event with k <= f - LAG, palette with k <= f - PLAG."""
    ev, last_k = law(prm, t_loads, lag, **kw)
    out = {}
    for f in range(t_loads, 470):
        ks = [k for k in ev if k <= f - lag]
        kp = [k for k in ev if k <= f - plag]
        if not ks or not kp:
            continue
        r = ev[max(ks)]
        p = ev[max(kp)]
        out[f] = (r["bg1h"], r["bg1v"], r["bg2h"], r["bg2v"], p["w2"], p["w3"])
    return out, last_k


def ini_schedule(tl, blank_start, hi=460):
    """Per-frame INIDISP for f1..hi from the display values and the
    boundaries: boot until blank_start-1, blank until T_LOADS+LAG-1, on
    until loop_end+BLANK_END_OFFSET-1, end from loop_end+BLANK_END_OFFSET."""
    a = tl["anchors"]
    t_loads, lag = a["T_LOADS"]["value"], a["LAG"]["value"]
    _, loop_end = predict({**tl["params"],
                           "t1_words": tl["tables"]["t1"]["words"],
                           "t2_words": tl["tables"]["t2"]["words"]},
                          t_loads, lag, a["PLAG"]["value"])
    blank_end = loop_end + a["BLANK_END_OFFSET"]["value"]
    on_begin = t_loads + lag
    s = tl["ini_schedule"]
    out = []
    for f in range(1, hi + 1):
        if f < blank_start:
            v = s["boot"]["value"]
        elif f < on_begin:
            v = s["blank"]["value"]
        elif f < blank_end:
            v = s["on"]["value"]
        else:
            v = s["end"]["value"]
        out.append({"f": f, "inidisp": v})
    return out, loop_end, blank_end


def timeline_rows(tl, blank_start, hi=460):
    """The native timeline's per-frame display state table:
    rows f(on_begin)..hi with the presented scroll/palette words, plus the
    full INIDISP schedule f1..hi."""
    a = tl["anchors"]
    prm = dict(tl["params"])
    prm["t1_words"] = tl["tables"]["t1"]["words"]
    prm["t2_words"] = tl["tables"]["t2"]["words"]
    pred, loop_end = predict(prm, a["T_LOADS"]["value"], a["LAG"]["value"],
                             a["PLAG"]["value"], hi=hi)
    ini, loop_end2, blank_end = ini_schedule(tl, blank_start, hi=hi)
    assert loop_end == loop_end2
    rows = []
    for f in sorted(pred):
        if f > hi:
            continue
        bg1h, bg1v, bg2h, bg2v, w2, w3 = pred[f]
        rows.append({"f": f, "bg1h": bg1h, "bg1v": bg1v,
                     "bg2h": bg2h, "bg2v": bg2v, "w2red": w2, "w3red": w3})
    return rows, ini, dict(loop_end=loop_end, blank_end=blank_end,
                           on_begin=a["T_LOADS"]["value"] + a["LAG"]["value"],
                           blank_start=blank_start)


# --------------------------------------------------------------- module
def resolve_module(pin, rel, fallback):
    if pin:
        p = os.path.join(pin, rel)
        if os.path.isfile(p):
            return p
        raise ImportRefusal("%s not found under pin %s" % (rel, pin))
    here = os.path.dirname(os.path.abspath(__file__))
    p = os.path.join(here, "..", "..", "..", rel)
    return os.path.normpath(p)


def import_rom_gate(re_pin):
    path = resolve_module(re_pin, os.path.join("tools", "rom_gate.py"),
                          os.path.join("tools", "rom_gate.py"))
    if not os.path.isfile(path):
        raise ImportRefusal("tools/rom_gate.py not found at %s" % path)
    directory = os.path.dirname(path)
    if directory not in sys.path:
        sys.path.insert(0, directory)
    import rom_gate  # noqa: E402  the shared banked gate, imported unmodified
    return rom_gate, path


def write_routine(rom, rev, rom_md5, gate_path, out, ROM_GATE):
    """the build output: splash_routine.json + manifest.json (no anchors)"""
    try:
        rt = read_routine(rom)
    except ImportRefusal as e:
        sys.stderr.write("%s: %s\n" % (ROM_GATE.REFUSAL_PREFIX, e))
        return 2
    rt["rom"] = {"md5": rom_md5, "revision": rev}
    rt["tools"] = {"rom_gate.py": {"path_used": gate_path, "md5": md5_file(gate_path)},
                   "splash_law.py": {"md5": md5_file(os.path.abspath(__file__))}}
    os.makedirs(out, exist_ok=True)
    rp = os.path.join(out, "splash_routine.json")
    with open(rp, "w") as f:
        json.dump(rt, f, indent=1, sort_keys=True)
    man = {"mission": "port-026 splash routine", "rom": rt["rom"], "tools": rt["tools"],
           "site_counts": {"opcode_checked_sites": len(rt["site_table"]),
                           "table_window_words_each": 32},
           "tables": {"t1": rt["tables"]["t1"]["address"], "t2": rt["tables"]["t2"]["address"]},
           "native_resources": {"splash_routine.json": md5_file(rp)}}
    with open(os.path.join(out, "manifest.json"), "w") as f:
        json.dump(man, f, indent=1, sort_keys=True)
    print("IMPORT OK:", out)
    print("routine sites", len(rt["site_table"]), "checked; tables", man["tables"])
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom", required=True)
    ap.add_argument("--re-pin", default=None,
                    help="soe-re pin export root (banked rom_gate)")
    ap.add_argument("--out", required=True,
                    help="generated native resources dir (private)")
    ap.add_argument("--blank-start", type=int, default=None,
                    help="(--timeline-reference only) capture-sourced driver-blank "
                         "start frame (manifest provenance only)")
    ap.add_argument("--timeline-reference", action="store_true",
                    help="write the CHECK-ONLY M502 timeline resource "
                         "(splash_timeline.json, with its four capture-sourced "
                         "anchors) instead of the routine resource; never on the "
                         "build list (port-026)")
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

    if not args.timeline_reference:
        return write_routine(rom, rev, rom_md5, gate_path, args.out, ROM_GATE)
    try:
        tl = read_law(rom)
    except ImportRefusal as e:
        sys.stderr.write("%s: %s\n" % (ROM_GATE.REFUSAL_PREFIX, e))
        return 2

    tl["rom"] = {"md5": rom_md5, "revision": rev}
    tl["tools"] = {"rom_gate.py": {"path_used": gate_path,
                                   "md5": md5_file(gate_path)},
                   "splash_law.py": {"md5": md5_file(os.path.abspath(__file__))}}
    tl["anchors_source"] = {"note": "the four capture-sourced anchors of the "
                                    "ratified method are the only run-time "
                                    "constants of the LAW not read from the ROM",
                            "spikes": "P-003-splash-native/spikes"}
    if args.blank_start is not None:
        tl["ini_schedule"]["blank_start"]["observed_value"] = args.blank_start

    os.makedirs(args.out, exist_ok=True)
    with open(os.path.join(args.out, "splash_timeline.json"), "w") as f:
        json.dump(tl, f, indent=1, sort_keys=True)
    man = {
        "mission": "M502 splash timeline rung 2",
        "rom": {"md5": rom_md5, "revision": rev},
        "tools": tl["tools"],
        "site_counts": {"opcode_checked_law_sites": len(P),
                        "table_operand_sites": 2,
                        "table_entries_each": 16,
                        "table_window_words_each": 32,
                        "inidisp_value_sites": 1 + len(BLANK_SITES) + 1},
        "anchors": {k: v["value"] for k, v in ANCHORS.items()},
        "params_hex": {k: "%04X" % v for k, v in tl["params"].items()},
        "tables": {"t1": tl["tables"]["t1"]["address"],
                   "t2": tl["tables"]["t2"]["address"]},
        "native_resources": {"splash_timeline.json":
                             md5_file(os.path.join(args.out,
                                                   "splash_timeline.json"))},
    }
    with open(os.path.join(args.out, "manifest.json"), "w") as f:
        json.dump(man, f, indent=1, sort_keys=True)
    print("IMPORT OK:", args.out)
    print("law sites", len(P), "checked; tables",
          man["tables"], "; anchors", man["anchors"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
