#!/usr/bin/env python3
"""tape.py — the measure's input tape (mission port-016): recorded draws and pass schedule, fed to the
power-on runner like joypad input.

  tape.py record  [--store S | --out FILE] [--entropy M] [--frames T] [--re-pin P] [--rom R] [--force]
                  [--logic-out FILE [--logic-hi H]]
      ONE interactive --accurate bsnes-oracle session from power-on (live recorder, exec arms only):
        8C:D3E2  frame-logic VM pass entry            -> schedule[f].vm  = 1
        90:80D6  object-runner entry                  -> schedule[f].obj = 1
        80:858C  NMI-wait entry (any caller)          -> schedule[f].wait = 1   (poweron-tape/2, port-026)
        8C:F05B  return of the RNG call at 8C:F057    -> draws += [8CF057, A]   (the flicker site)
        91:CAB7  return of the RNG call at 91:CAB3    -> draws += [91CAB3, A]   (the bolt site)
      A = the call's return value (16 bit), read at the return; the recorder cross-checks it against $0133.
      --logic-out (port-026, check-side): in the SAME session, the splash routine's cells at every frame
      boundary 1..H (run_to f, status, mem_read — logic_state_check.py's boundary) are written as an oracle
      logic-state/2 log (set splash), so the tape and the oracle cell log come from ONE session.
      The tape (poweron-tape/2) lands next to rows.jsonl in the private reference store as tape-v2.json (a NEW
      file: the poweron-tape/1 tape.json stays byte-identical, so trees without port-026 still measure), or at
      --out.
  tape.py from-capture --capture DIR --out FILE [--frames T] [--rom R] [--re-pin P]
      The same tape built from a title_vm_check.py capture (events.jsonl: SCHED, RUN and RNG records with
      the state before the call and the entry carry; the draw is the first word of the RNG step law applied
      to them). Used by native/checks/title_runner_check.py so the tape and the oracle event stream come
      from ONE session (a High session is a fresh draw each time).
  tape.py intro-nmis --capture DIR --tape FILE --out FILE2 [--force]
      port-118: (re)derive a v3 tape's vm_intro_nmis column from its capture's seg order (passes.jsonl) and
      write the tape to FILE2. The column's rows are cross-checked against the tape's timing (a row's count
      never exceeds the call's run rows there); a disagreement refuses.
  tape.py audit FILE      the schema audit (exit 0 clean, 4 refused); prints the refusals
  tape.py info FILE       sizes and counts

The tape (file format poweron-tape/2 — poweron-tape/1 is still read — one JSON object, closed schema — nothing
else is allowed):
  schema    "poweron-tape/2" (or "poweron-tape/1")
  rom_md5   md5 of the gated ROM the session ran     (provenance, 32 hex)
  oracle_md5  md5 of the oracle binary               (provenance, 32 hex)
  frames    T, the number of frames the tape covers (1..T)
  schedule  T rows [vm, obj, wait] (poweron-tape/2) or [vm, obj] (poweron-tape/1): the VM pass flag, the
            object-runner pass flag and the NMI-wait flag (an entry of the wait routine 80:858C, any caller) of
            frame f (row f-1), each 0 or 1. The wait flag carries the original's recorded pass ends (a CPU-bound
            pass ends at the first frame whose wait flag is set — the splash routine's load pass, port-026)
  draws     rows [site, value]: the raw RNG return values in the game's call order, with the call site of
            each; sites are limited to AUTHORIZED_SITES (the flicker site 8C:F057, the bolt site 91:CAB3)
  joypad    rows [frame, buttons]: controller input (port-096: the word the original's NMI of host frame `frame`
            stored at 7E:0EC8, a little-endian word in the $4218 layout, Start = 0x1000; written by
            native/checks/combined_capture.py tape from a pressed session; frames without a row read 0; the runner's
            every NMI reads its frame's word, tape and hybrid clocks)
  nmi_frames  (poweron-tape/3, optional; required when joypad has rows) rows [n, frame]: the timing of the
            original's NMIs, in the game's NMI order: the n-th NMI since power-on ran in host frame `frame`, and
            the NMIs after it ran one per frame (n + k in frame + k) up to the next row; a row only where a frame
            without an NMI breaks that run. Written by combined_capture.py tape from the capture's per-boundary
            frame counter (every NMI steps it by one, 80:8460). The runner keys each NMI's joypad frame by this
            column and its own NMI count, so an NMI whose picture record is placed late (an in-call or load-phase
            NMI) still reads the word of its own frame. A joypad row on a frame where no NMI ran is refused.
  obj_nmi_draws  (poweron-tape/3, optional) rows [f, call, [k, ...]]: port-108: where in the object pass 8F:AF5F
            of the timing pass `f` (its top-level call index `call`) each NMI the original took inside it fell,
            counted in the object pass's RNG draws before it (one k per NMI, in order; exactly the timing's run
            entries of that call). Written by combined_capture.py tape from passes.jsonl; the runner fires such an
            NMI right after the object pass's k-th draw (k = 0: at the pass's start).
  flight_frames  (poweron-tape/3, optional) rows [entry, poll] or [entry, poll, loop]: port-112: per escape-flight scene (80:BC00 entered
            in frame `entry`), the frame of the first entry of its loop setup's vblank poll 80:C1A4 (frame labels
            as capture_firsts.py prints them: the NMI of host frame L runs before the logic labelled L): the setup's
            work is CPU time (the song upload with NMIs off, the decompression), so the NMIs nmi_frames places in
            frames up to `poll` are the setup's. Written by combined_capture.py tape --flight-firsts from capture_firsts.py's
            firsts file (hits E7 = 80:BC00 and E7p = 80:C1A4 gated after E7).
            port-113: the optional third element `loop` = the frame of the loop 80:C284's first entry (hit E7l): the
            NMIs between the poll and the loop are loop - poll (2: the poll waits for the vblank NMI, then the frame
            wait 80:858C takes one; 1: the setup ended inside the vblank of its last NMI, so the poll passes at once
            and only the frame wait takes an NMI) - CPU time, read from the recording.
  vm_nmi_fades  (poweron-tape/3, optional) rows [f, call, [k, ...]]: port-108: per VM loop call 8C:D3E2 (no nested
            passes) of the timing pass `f`, one k per run entry of the call: k > 0 = the NMI came after the call had
            appended k CGRAM queue entries and found the CGRAM lock 7E:0F3E released (a completed palette fade, op
            97), k = 0 = the start rule. Written by combined_capture.py tape from passes.jsonl; the runner fires a
            k > 0 NMI right after the fade at which the call's appended entries reach k.
  call_nmi_stores  (poweron-tape/3, optional) rows [f, call, [k, ...]]: port-108: where in a single-stepped pass call
            (the message queue step 8C:C7F9) of the timing pass `f` each 'call' NMI the original took inside it fell,
            counted in the bytes the call's store instructions wrote into bank $7F (the text boxes' tile buffers the
            NMI ships) before it (one k per NMI, in order; exactly the timing's call entries of that call). Written
            by combined_capture.py tape from capture_firsts.py's stepped file; the runner fires such an NMI right
            after the call's k-th bank-$7F byte (k = 0: at the call's start).
  map_nmi_edits (poweron-tape/3, optional) rows [f, call, [k, ...]]: port-109: a map-call NMI's protected-edit
            position: 1 means the edit operation has begun but not released its VRAM lock, 0 retains the ordinary
            run index. Derived from that recording's boundary writes, paired with the call's run NMIs; no stored
            lock value or edit data is applied. The native map routine acquires its own lock before the NMI.
  vm_intro_nmis (poweron-tape/3, optional) rows [f, call, k]: port-118: per VM loop call 8C:D3E2 of the timing pass
            `f` (its top-level call index `call`) the count `k` of the call's run NMIs the original took in the
            call's intro work, before the call's first RNG sweep (its first rng_step seg): the first nested pass's
            ambient sweep 8F:DBFD then reads the frame clock such an NMI already bumped, and the idle stamp test
            8F:DC01 hands the ambient draw 8F:DCCF the other carry. Derived from the capture's seg order
            (tape.py intro-nmis; the same attribution chain_check's timing uses: a seg belongs to the last call
            seg, a skeleton closes it, a boundary re-report and a before-call NMI are not run rows). k >= 1; a call
            the column does not name (and a tape without the column) keeps the poll placement (port-106: the run
            queue drains at the nested polls), which is what a recording that took no intro NMI did. Pairs with a
            chain-timing/3 tape (its run rows are the queued entries the count draws from).
No camera, WRAM cell, object handle or result, spawn record, seed, palette, tile, VRAM, sprite or pixel, and no
lookup keyed by output: a tape whose schema carries any other field (or any other shape of these) is refused
by `audit` (measure.py maps a refusal to value 0, exit 4).

ROM access goes through the shared banked gate (tools/rom_gate.py of a soe-re pin export, revision G) before
the oracle starts; a refusal prints "REFUSED rom-hash-gate: ..." and exits 2 with no output file. Nothing is
written inside a git work tree.
"""
import argparse
import hashlib
import json
import subprocess
import os
import sys
import time

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
CHECKS = os.path.join(os.path.dirname(HERE), "checks")

SCHEMA_V1 = "poweron-tape/1"
SCHEMA_V2 = "poweron-tape/2"
SCHEMA = SCHEMA_V2                 # what record writes
SCHEMA_V3 = "poweron-tape/3"       # port-049: v2 + the chain timing and the boot timing of the session
SCHEMA_V4 = "poweron-tape/4"       # port-150: v3 + the text NMI splits (text_nmi_splits); v3 tapes still load
SCHEMAS = {SCHEMA_V1: 2, SCHEMA_V2: 3, SCHEMA_V3: 3, SCHEMA_V4: 3}   # schema -> schedule row width (all are read)
TIMED = (SCHEMA_V3, SCHEMA_V4)     # the schemas with the chain timing and the boot timing
STORE_TAPE_V1 = "tape.json"
STORE_TAPE_V2 = "tape-v2.json"
STORE_TAPE_V3 = "tape-v3.json"
WAIT_SITE = 0x80858C
FRAMES_DEFAULT = 2070
FLICKER_SITE = 0x8CF057
BOLT_SITE = 0x91CAB3
AUTHORIZED_SITES = {FLICKER_SITE: "flicker (8C:F057)", BOLT_SITE: "bolt (91:CAB3)"}
# exec arms of the live recorder: pc -> (kind, call site)
ARMS = {0x8CD3E2: ("SCHED", None), 0x9080D6: ("RUN", None),
        0x8CF05B: ("RET", FLICKER_SITE), 0x91CAB7: ("RET", BOLT_SITE),
        WAIT_SITE: ("WAIT", None)}
TOP_KEYS = ("schema", "rom_md5", "oracle_md5", "frames", "schedule", "draws", "joypad")
TIMING_KEYS = ("timing", "boot_timing")   # port-049: tape v3 only (chain_check's chain-timing doc and boot timing)
NMI_KEY = "nmi_frames"                    # port-096: tape v3 only, optional (the frame of every NMI, see above)
OBJ_KEY = "obj_nmi_draws"                 # port-108: tape v3 only, optional (object pass NMI positions, see above)
FADE_KEY = "vm_nmi_fades"                 # port-108: tape v3 only, optional (VM loop NMIs after a fade, see above)
STORE_KEY = "call_nmi_stores"             # port-108: tape v3 only, optional (stepped call NMI positions, see above)
EDIT_KEY = "map_nmi_edits"                # port-109: optional map-call position at its protected edit operation
FLIGHT_KEY = "flight_frames"              # port-112: optional, the escape flight's setup end (see above)
SPLIT_KEY = "text_nmi_splits"             # port-150: tape v4 only, optional (see split_rows_rule)
BANNER_KEY = "banner_passes"              # port-152: tape v4 only, optional (see banner_rows_rule)
BANNER_CALLS = 6                          # port-152: the banner pass 8E:E48C's top-level calls (entity loop last)
SPLIT_CLASSES = (0, 1, 2, 3, 4, 5)        # wait, glyph store, enqueue before / after the end moves, fill DMA, other
INTRO_KEY = "vm_intro_nmis"               # port-118: optional, per VM-loop call its run NMIs taken before the
                                          # call's first RNG sweep (see the column's docstring above)
VM_LOOP = "8CD3E2"                        # the frame-logic VM loop call (chain_check RUN_CALLS' timing member)
MAX_BYTES = 16 << 20
MAX_FRAMES = 200000         # port-167: the forest fight, the calm after and the walk east
MAX_DRAWS_PER_FRAME = 16
REF_ROOT_DEFAULT = os.path.expanduser("~/.local/share/evermore/port-ref")
ORACLE_DEFAULT = os.path.expanduser(os.environ.get("BSNES_ORACLE", "~/tools/bsnes-oracle"))
ROM_DEFAULT = os.path.expanduser("~/roms/soe/soe-G.sfc")
RE_PIN_DEFAULT = os.path.expanduser(os.environ.get("SOERE_PATH", "~/repos/soe-re"))
EXPECT_REVISION = "G"
EXIT_REFUSED_AUDIT = 4

M16 = 0xFFFF


class Refusal(Exception):
    """named refusal (gate, placement, audit, protocol)"""


# ------------------------------------------------------------------ the RNG law (second method of rng.gd)
def rng_step(words, carry):
    """one call of the game's RNG (80:859B): the four words after it; words[0] is the return value"""
    w = list(words)
    c = carry & 1
    for src, inc, add, dst in ((3, 2, 1, 3), (2, 1, 0, 2), (1, 0, 2, 1), (0, 3, 3, 0)):
        v = w[src]
        out = v >> 15
        acc = ((v << 1) & M16) | c
        if out:
            w[inc] = (w[inc] + 1) & M16
        total = acc + w[add] + out
        w[dst] = total & M16
        c = total >> 16
    return w


# ------------------------------------------------------------------ the schema audit
def _is_int(v):
    return type(v) is int


def audit_doc(doc):
    """Closed-schema audit of a parsed tape. Returns a list of refusals {field, rule}; empty = clean."""
    ref = []

    def bad(field, rule):
        ref.append({"field": field, "rule": rule})

    if not isinstance(doc, dict):
        bad("<root>", "the tape is not an object")
        return ref
    keys = TOP_KEYS + TIMING_KEYS if doc.get("schema") in TIMED else TOP_KEYS
    allowed = keys + (NMI_KEY, OBJ_KEY, STORE_KEY, FADE_KEY, EDIT_KEY, FLIGHT_KEY, INTRO_KEY) if doc.get("schema") in TIMED else keys
    if doc.get("schema") == SCHEMA_V4:
        allowed = allowed + (SPLIT_KEY, BANNER_KEY)
    for k in doc:
        if k not in allowed:
            bad(str(k), "forbidden field: the tape schema carries only %s" % ", ".join(allowed))
    for k in keys:
        if k not in doc:
            bad(k, "required field missing")
    if ref:
        return ref
    if doc["schema"] not in SCHEMAS:
        bad("schema", "schema is not %s, %s, %s or %s" % (SCHEMA_V4, SCHEMA_V3, SCHEMA_V2, SCHEMA_V1))
        return ref
    if doc["schema"] in TIMED:
        # the timing objects are validated by chain_check's own validators (imported: a timing kind added there
        # flows through on re-record); a refusal names the field
        CC = _cc()
        for k, fn in (("timing", CC.validate_timing), ("boot_timing", CC.validate_boot)):
            try:
                fn(doc[k])
            except CC.Refusal as exc:
                bad(k, "chain_check refused it: %s" % exc)
            except (KeyError, TypeError, AttributeError) as exc:
                bad(k, "chain_check could not read it: %r" % exc)
    width = SCHEMAS[doc["schema"]]
    for k in ("rom_md5", "oracle_md5"):
        v = doc[k]
        if not (isinstance(v, str) and len(v) == 32 and all(c in "0123456789abcdef" for c in v)):
            bad(k, "not a 32-hex md5")
    n = doc["frames"]
    if not (_is_int(n) and 1 <= n <= MAX_FRAMES):
        bad("frames", "frames must be an integer 1..%d" % MAX_FRAMES)
        return ref
    sched = doc["schedule"]
    if not isinstance(sched, list) or len(sched) != n:
        bad("schedule", "schedule must hold exactly `frames` rows")
    else:
        for i, row in enumerate(sched):
            if not (isinstance(row, list) and len(row) == width and all(_is_int(x) and x in (0, 1) for x in row)):
                bad("schedule[%d]" % i, "a schedule row is [vm_pass, object_runner_pass, nmi_wait], each 0 or 1"
                    if width == 3 else "a schedule row is [vm_pass, object_runner_pass], each 0 or 1")
                break
    draws = doc["draws"]
    if not isinstance(draws, list) or len(draws) > MAX_DRAWS_PER_FRAME * n:
        bad("draws", "draws must be a list of at most %d rows" % (MAX_DRAWS_PER_FRAME * n))
    else:
        for i, row in enumerate(draws):
            if not (isinstance(row, list) and len(row) == 2 and all(_is_int(x) for x in row)):
                bad("draws[%d]" % i, "a draw row is [call site, raw return value] (two integers)")
                break
            if row[0] not in AUTHORIZED_SITES:
                bad("draws[%d]" % i, "call site %06X is not an authorized consumer site" % row[0])
                break
            if not 0 <= row[1] <= M16:
                bad("draws[%d]" % i, "a raw RNG return value is 16 bit")
                break
    pad = doc["joypad"]
    if not isinstance(pad, list) or len(pad) > n:
        bad("joypad", "joypad must be a list of at most `frames` rows")
    else:
        last = 0
        for i, row in enumerate(pad):
            if not (isinstance(row, list) and len(row) == 2 and all(_is_int(x) for x in row)
                    and 1 <= row[0] <= n and last <= row[0] and 0 <= row[1] <= M16):
                bad("joypad[%d]" % i, "a joypad row is [frame, buttons] in frame order")
                break
            last = row[0]
    if ref:
        return ref
    rule = obj_nmi_draws_rule(doc.get(OBJ_KEY), n)
    if rule:
        bad(OBJ_KEY, rule)
        return ref
    rule = position_rows_rule(doc.get(STORE_KEY), n, STORE_KEY)
    if rule:
        bad(STORE_KEY, rule)
        return ref
    rule = position_rows_rule(doc.get(FADE_KEY), n, FADE_KEY)
    if rule:
        bad(FADE_KEY, rule)
        return ref
    rule = flight_frames_rule(doc.get(FLIGHT_KEY), n)
    if rule:
        bad(FLIGHT_KEY, rule)
        return ref
    rule = position_rows_rule(doc.get(EDIT_KEY), n, EDIT_KEY)
    if not rule and any(k not in (0, 1) for r in doc.get(EDIT_KEY, []) for k in r[2]):
        rule = "map edit positions are 0 (ordinary run index) or 1 (protected edit operation)"
    if rule:
        bad(EDIT_KEY, rule)
        return ref
    rule = intro_rows_rule(doc.get(INTRO_KEY), n)
    if rule:
        bad(INTRO_KEY, rule)
        return ref
    rule = banner_rows_rule(doc.get(BANNER_KEY), n)
    if rule:
        bad(BANNER_KEY, rule)
    rule = split_rows_rule(doc.get(SPLIT_KEY), n)
    if rule:
        bad(SPLIT_KEY, rule)
        return ref
    rows = doc.get(NMI_KEY)
    if rows is None:
        if pad:
            bad(NMI_KEY, "joypad rows need the nmi_frames column (the frame of every NMI)")
        return ref
    rule = nmi_frames_rule(rows, n)
    if rule:
        bad(NMI_KEY, rule)
        return ref
    for i, row in enumerate(pad):
        if nmi_of_frame(rows, row[0]) is None:
            bad("joypad[%d]" % i, "no NMI ran in frame %d (nmi_frames): a joypad row is the word of an NMI" % row[0])
            break
    return ref


def flight_frames_rule(rows, frames):
    """port-112: the shape rule of the flight_frames column (absent is fine); '' when it holds"""
    if rows is None:
        return ""
    if not isinstance(rows, list) or len(rows) > 8:
        return "flight_frames must be a list of at most 8 rows"
    for i, r in enumerate(rows):
        if not (isinstance(r, list) and len(r) in (2, 3) and all(_is_int(x) for x in r) and 1 <= r[0] < r[1] <= frames
                and (len(r) == 2 or r[1] < r[2] <= min(frames, r[1] + 2))):
            return ("flight_frames[%d]: a row is [entry frame, poll frame] or [entry, poll, loop] (integers, entry < poll"
                    " <= frames, poll < loop <= poll + 2)" % i)
    return ""


def obj_nmi_draws_rule(rows, frames):
    """port-108: the shape rule of the obj_nmi_draws column (absent is fine); '' when it holds"""
    return position_rows_rule(rows, frames, OBJ_KEY)


def position_rows_rule(rows, frames, key):
    """port-108: the shape rule of an in-call NMI position column (obj_nmi_draws, call_nmi_stores; absent is fine):
    rows [f, call index, [k, ...]] rising in f; '' when it holds"""
    if rows is None:
        return ""
    if not isinstance(rows, list) or not rows:
        return "%s must be a non-empty list when present" % key
    prev = 0
    for i, r in enumerate(rows):
        if not (isinstance(r, list) and len(r) == 3 and _is_int(r[0]) and _is_int(r[1]) and isinstance(r[2], list)
                and r[2] and all(_is_int(k) and k >= 0 for k in r[2])) or not 1 <= r[0] <= frames or r[1] < 0:
            return "%s[%d]: a row is [f, call index, [k, ...]] (f 1..frames, k >= 0)" % (key, i)
        if r[0] <= prev:
            return "%s[%d]: rows rise in f" % (key, i)
        prev = r[0]
    return ""


def intro_rows_rule(rows, frames):
    """port-118: the shape rule of the vm_intro_nmis column (absent is fine); '' when it holds"""
    if rows is None:
        return ""
    if not isinstance(rows, list) or not rows:
        return "%s must be a non-empty list when present" % INTRO_KEY
    prev = 0
    named = set()
    for i, r in enumerate(rows):
        if not (isinstance(r, list) and len(r) == 3 and all(_is_int(x) for x in r)
                and 1 <= r[0] <= frames and r[1] >= 0 and r[2] >= 1):
            return ("%s[%d]: a row is [f, call index, k] (f 1..frames, call >= 0, k >= 1; a call the column "
                    "does not name keeps the poll placement)" % (INTRO_KEY, i))
        if r[0] < prev or (r[0], r[1]) in named:
            return "%s[%d]: rows rise in f and name a call once per pass" % (INTRO_KEY, i)
        prev = r[0]
        named.add((r[0], r[1]))
    return ""


def banner_rows_rule(rows, frames):
    """port-152: the shape rule of the banner_passes column (absent is fine); '' when it holds.  One row per pass of
    play under the target banner (8E:E48C, outside every frame pass): {f, nmi}, the timing passes' row shape with
    the banner's own call indexes 0..5 (8C:CA8E, 90:987B, 8F:C5B3, 80:96BA, 80:8FED, the entity loop 8F:97C8): the
    entity loop's [5, poll, k] exactly once, other NMIs [ci, call, 0] / [ci, before, 0]; f rises strictly.  Positions
    only, never a value."""
    if rows is None:
        return ""
    if not isinstance(rows, list) or not rows or len(rows) > frames:
        return "%s must be a non-empty list of at most `frames` rows when present" % BANNER_KEY
    prev = 0
    for i, r in enumerate(rows):
        if not (isinstance(r, dict) and set(r) == {"f", "nmi"} and _is_int(r["f"]) and 1 <= r["f"] <= frames
                and isinstance(r["nmi"], list)):
            return "%s[%d]: a row is {f, nmi} (f 1..frames)" % (BANNER_KEY, i)
        polls = 0
        for e in r["nmi"]:
            if not (isinstance(e, list) and len(e) == 3 and _is_int(e[0]) and 0 <= e[0] < BANNER_CALLS
                    and e[1] in ("poll", "call", "before") and _is_int(e[2]) and e[2] >= 0
                    and (e[1] == "poll") == (e[0] == BANNER_CALLS - 1 and e[1] == "poll")
                    and (e[1] == "poll" or e[2] == 0)):
                return ("%s[%d]: an entry is [call 0..5, poll|call|before, k] (poll only on the entity loop, "
                        "k 0 otherwise)" % (BANNER_KEY, i))
            polls += e[1] == "poll"
        if polls != 1:
            return "%s[%d]: the entity loop's poll entry must appear exactly once" % (BANNER_KEY, i)
        if r["f"] <= prev:
            return "%s[%d]: rows rise strictly in f" % (BANNER_KEY, i)
        prev = r["f"]
    return ""


def split_rows_rule(rows, frames):
    """port-150: the shape rule of the text_nmi_splits column (absent is fine); '' when it holds.  A row is
    [f, class, stores, enqueues, fills, return pc, direct page]: the NMI that ends frame f (the port's frame, the
    oracle's NMI label - 1) came after text work since the previous NMI; class (SPLIT_CLASSES) is where it split it
    (0 a frame wait, 1 a glyph-draw tile-buffer store, 2 / 3 a request enqueue before / after its queue end moved,
    4 a window-fill tile DMA, 5 other work); stores / enqueues / fills are the counts of the glyph draw's tile-buffer
    stores, the completed queue enqueues (80:8650, the end moved) and the fill's tile DMAs since the previous NMI.
    The return pc and the direct page at the NMI entry are evidence: the port never reads them."""
    if rows is None:
        return ""
    if not isinstance(rows, list) or not rows or len(rows) > frames:
        return "%s must be a non-empty list of at most `frames` rows when present" % SPLIT_KEY
    prev = 0
    for i, r in enumerate(rows):
        if not (isinstance(r, list) and len(r) == 7 and all(_is_int(x) for x in r) and 1 <= r[0] <= frames
                and r[1] in SPLIT_CLASSES and min(r[2:5]) >= 0 and 0 <= r[5] <= 0xFFFFFF and 0 <= r[6] <= M16):
            return ("%s[%d]: a row is [f, class 0..5, stores, enqueues, fills, return pc, direct page] (f 1..frames, "
                    "counts >= 0)" % (SPLIT_KEY, i))
        if r[0] <= prev:
            return "%s[%d]: rows rise strictly in f (one NMI ends a frame)" % (SPLIT_KEY, i)
        prev = r[0]
    return ""


def nmi_frames_rule(rows, frames):
    """the shape rule of the nmi_frames column; '' when it holds"""
    if not isinstance(rows, list) or not rows or len(rows) > frames:
        return "nmi_frames must be a non-empty list of at most `frames` rows"
    prev = None
    for i, row in enumerate(rows):
        if not (isinstance(row, list) and len(row) == 2 and all(_is_int(x) for x in row)
                and 1 <= row[0] and 1 <= row[1] <= frames):
            return "nmi_frames[%d]: a row is [n, frame] (integers, n >= 1, frame 1..frames)" % i
        if prev is None:
            if row[0] != 1:
                return "nmi_frames[0]: the column starts at the first NMI (n = 1)"
        elif not (row[0] > prev[0] and row[1] - row[0] > prev[1] - prev[0]):
            return "nmi_frames[%d]: rows rise in n, and a row starts after the previous run's frames" % i
        prev = row
    return ""


def frame_of_nmi(rows, n):
    """the host frame of the n-th NMI (n >= 1) under the nmi_frames column"""
    at = None
    for r in rows:
        if r[0] > n:
            break
        at = r
    return None if at is None else at[1] + (n - at[0])


def nmi_of_frame(rows, frame):
    """the n of the NMI that ran in `frame`, or None when no NMI ran there"""
    for i, r in enumerate(rows):
        nxt = rows[i + 1] if i + 1 < len(rows) else None
        last = (r[1] + nxt[0] - r[0] - 1) if nxt else None
        if r[1] <= frame and (last is None or frame <= last):
            return r[0] + frame - r[1]
    return None


def load_file(path, check=True):
    """parse a tape file; with check, a malformed or non-clean tape raises Refusal"""
    size = os.path.getsize(path)
    if size > MAX_BYTES:
        raise Refusal("tape %s is %d bytes (cap %d)" % (path, size, MAX_BYTES))
    with open(path, "rb") as fh:
        raw = fh.read()
    try:
        doc = json.loads(raw.decode("utf-8"))
    except (ValueError, UnicodeDecodeError) as exc:
        raise Refusal("tape %s is not JSON: %s" % (path, exc))
    if check:
        ref = audit_doc(doc)
        if ref:
            raise Refusal("tape %s refused: %s" % (path, "; ".join("%s: %s" % (r["field"], r["rule"]) for r in ref)))
    return doc


def md5_file(path):
    h = hashlib.md5()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def md5_bytes(b):
    return hashlib.md5(b).hexdigest()


def dump(doc):
    return json.dumps(doc, sort_keys=True, separators=(",", ":")).encode("utf-8")


def stats(doc):
    sites = {}
    for s, _v in doc["draws"]:
        sites["%06X" % s] = sites.get("%06X" % s, 0) + 1
    extra = {}
    if doc.get("schema") in (SCHEMA_V2, SCHEMA_V3, SCHEMA_V4):
        extra = {"wait_frames": sum(r[2] for r in doc["schedule"])}
    if doc.get("schema") == SCHEMA_V4:
        extra["text_nmi_splits"] = len(doc.get(SPLIT_KEY, []))
        extra["banner_passes"] = len(doc.get(BANNER_KEY, []))
    if doc.get("schema") in TIMED:
        extra["timing_passes"] = len(doc["timing"]["passes"])
        extra["timing_modes"] = len(doc["timing"]["modes"])
        extra["boot_nmi"] = len(doc["boot_timing"]["boot_nmi"])
    return {"schema": doc.get("schema"), **extra, "frames": doc["frames"], "vm_passes": sum(r[0] for r in doc["schedule"]),
            "obj_passes": sum(r[1] for r in doc["schedule"]),
            "vm_without_obj": sum(1 for r in doc["schedule"] if r[0] and not r[1]),
            "obj_without_vm": sum(1 for r in doc["schedule"] if r[1] and not r[0]),
            "draws": len(doc["draws"]), "draws_by_site": sites, "joypad_rows": len(doc["joypad"]),
            "nmi_frames_rows": len(doc.get(NMI_KEY) or [])}


# ------------------------------------------------------------------ building a tape from raw observations
def assemble(rom_md5, oracle_md5, frames, vm_frames, obj_frames, draws, wait_frames=None):
    """vm_frames/obj_frames: iterables of frames (a frame twice is a refusal: the flag is 0/1). wait_frames None
    builds a poweron-tape/1 tape (from-capture), a list builds poweron-tape/2 (several wait entries in one frame
    are one flag)."""
    vm, obj = {}, {}
    wait = {f: 1 for f in (wait_frames or []) if 1 <= f <= frames}
    for name, src, dst in (("VM pass", vm_frames, vm), ("object-runner pass", obj_frames, obj)):
        for f in src:
            if f < 1 or f > frames:
                continue
            if f in dst and name == "VM pass":
                raise Refusal("two %s entries in frame %d: the flag is 0/1" % (name, f))
            dst[f] = 1
    v2 = wait_frames is not None
    doc = {"schema": SCHEMA_V2 if v2 else SCHEMA_V1, "rom_md5": rom_md5, "oracle_md5": oracle_md5, "frames": frames,
           "schedule": [[vm.get(f, 0), obj.get(f, 0)] + ([wait.get(f, 0)] if v2 else [])
                        for f in range(1, frames + 1)],
           "draws": [[int(s), int(v)] for s, v in draws], "joypad": []}
    ref = audit_doc(doc)
    if ref:
        raise Refusal("the recorded tape fails its own audit: %s" % ref[:3])
    return doc


def from_events(events_path, frames, rom_md5, oracle_md5):
    """a tape from a title_vm_check.py capture (events.jsonl)"""
    rows = [json.loads(l) for l in open(events_path)]
    rows = rows[1:]
    vm, obj, draws = [], [], []
    for r in rows:
        if r["f"] > frames:
            continue
        if r["k"] == "SCHED":
            vm.append(r["f"])
        elif r["k"] == "RUN":
            obj.append(r["f"])
        elif r["k"] == "RNG" and r["site"] in AUTHORIZED_SITES:
            draws.append((r["site"], rng_step(r["state"], r["carry"])[0]))
    return assemble(rom_md5, oracle_md5, frames, vm, obj, draws)


# ------------------------------------------------------------------ the oracle (live recorder)
def _rl():
    sys.path.insert(0, CHECKS)
    import rng_log_check as RL  # noqa: E402  sibling check: Oracle session class, ROM gate
    return RL


def inside_git_tree(path):
    probe = os.path.realpath(os.path.expanduser(path))
    while True:
        if os.path.exists(os.path.join(probe, ".git")):
            return True
        parent = os.path.dirname(probe)
        if parent == probe:
            return False
        probe = parent


def resolve_store(oracle_path):
    oracle_md5 = md5_file(oracle_path)
    root = os.path.expanduser(os.environ.get("PORT_REF_ROOT") or REF_ROOT_DEFAULT)
    found = []
    if os.path.isdir(root):
        for name in sorted(os.listdir(root)):
            mp = os.path.join(root, name, "meta.json")
            if os.path.isfile(mp):
                try:
                    meta = json.load(open(mp))
                except ValueError:
                    continue
                if meta.get("oracle_md5") == oracle_md5:
                    found.append(os.path.join(root, name))
    if len(found) != 1:
        raise Refusal("expected exactly one reference store for oracle md5 %s under %s, found %d" % (
            oracle_md5, root, len(found)))
    return found[0]


def record(args):
    RL = _rl()
    rom = os.path.expanduser(args.rom)
    rom_md5 = RL.gate_rom(args.re_pin, rom)          # refuses a changed ROM BEFORE anything is written
    oracle_path = os.path.expanduser(os.environ.get("BSNES_ORACLE") or ORACLE_DEFAULT)
    if not os.path.isfile(oracle_path):
        raise Refusal("oracle not present: %s" % oracle_path)
    oracle_md5 = md5_file(oracle_path)
    out = os.path.expanduser(args.out) if args.out else os.path.join(resolve_store(oracle_path), STORE_TAPE_V2)
    out = os.path.abspath(out)
    if inside_git_tree(out):
        raise Refusal("tape path %s lies inside a git work tree" % out)
    if os.path.exists(out) and not args.force:
        raise Refusal("tape already present: %s (--force to replace)" % out)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    frames = args.frames
    t0 = time.time()
    oracle = RL.Oracle(rom, frames + 10, out + ".session.log", entropy=args.entropy)
    vm, obj, wait, draws, pending, bad_ret = [], [], [], [], 0, []
    nrec = 0
    logic = None
    next_b = None
    if getattr(args, "logic_out", None):
        sys.path.insert(0, CHECKS)
        import logic_state_check as LS  # noqa: E402  the shared comparator's splash cell set
        lpath = os.path.abspath(os.path.expanduser(args.logic_out))
        if inside_git_tree(lpath) or os.path.exists(lpath):
            raise Refusal("logic log %s must be fresh and outside every git work tree" % lpath)
        logic = open(lpath, "w")
        logic.write(json.dumps({"schema": LS.SCHEMA2, "set": "splash", "cells": LS.SPLASH_CELLS, "rom_md5": rom_md5,
                                "entropy": args.entropy, "boundary": "run_to f, status, mem_read; before logic f",
                                "session": "the tape session (tape.py record --logic-out)"}) + "\n")
        next_b = 1
    try:
        for a in ARMS:
            oracle.cmd(cmd="bp_add", kind="exec", addr=a)
        last = None
        while True:
            target = next_b if next_b is not None and next_b <= args.logic_hi else frames + 5
            oracle.cmd(cmd="run_to", frame=target)
            st = oracle.cmd(cmd="status")
            if "hit_pc" not in st:
                if target == next_b:
                    if st["frame"] != next_b:
                        raise Refusal("oracle did not reach frame boundary %d" % next_b)
                    vals = {}
                    for start, size in LS.SPLASH_WINDOWS:
                        vals.update({start + i: v for i, v in enumerate(oracle.mem(0x7E0000 | start, size))})
                    logic.write(json.dumps({"f": next_b, "values": [vals[c] for c in LS.SPLASH_CELLS]}) + "\n")
                    next_b += 1
                    continue
                break
            pc = st["hit_pc"] & 0xFFFFFF
            arm = ARMS.get(pc)
            if arm is None:                          # a mirror form of an armed site (bank 00/C0 of 80:858C)
                arm = ARMS.get((pc & 0x3FFFFF) | 0x800000) if (pc & 0x3FFFFF) == (WAIT_SITE & 0x3FFFFF) else None
            if arm is None:
                continue
            kind, site = arm
            f = st["frame"]
            if kind == "RET":
                rg = oracle.cmd(cmd="regs")
                w = oracle.mem(0x7E0133, 2)
                value = rg["a"] & M16
                if value != (w[0] | w[1] << 8):
                    bad_ret.append((f, site, value))
                last = None
                if f <= frames:
                    draws.append((site, value))
            elif kind == "WAIT":
                if not wait or wait[-1] != f:
                    wait.append(f)
            else:
                key = (pc, f)
                if key == last:
                    continue
                last = key
                (vm if kind == "SCHED" else obj).append(f)
            nrec += 1
    finally:
        oracle.close()
        if logic is not None:
            logic.close()
    if bad_ret:
        raise Refusal("the return value in A differs from $0133 at %d RNG returns (first %s)" % (
            len(bad_ret), bad_ret[0]))
    doc = assemble(rom_md5, oracle_md5, frames, vm, obj, draws, wait_frames=wait)
    blob = dump(doc)
    tmp = out + ".tmp"
    with open(tmp, "wb") as fh:
        fh.write(blob)
    os.replace(tmp, out)
    s = stats(doc)
    print(json.dumps({"tape": out, "bytes": len(blob), "md5": md5_bytes(blob), "entropy": args.entropy or "None",
                      "halts": nrec, "wall_s": round(time.time() - t0, 1), "stats": s}, sort_keys=True))
    return 0


def _cc():
    """native/checks/chain_check.py (its validators and timing derivations), imported unmodified"""
    if CHECKS not in sys.path:
        sys.path.insert(0, CHECKS)
    import chain_check  # noqa: E402
    return chain_check


def record_v3(args):
    """port-049: tape v3 = the store's tape v2 + the chain timing (chain_check timing) and the boot timing
    (chain_check boot-timing) of ONE chain_check capture --boot of the default session (--chain-cap; recorded now
    into a private directory when absent). Written beside rows.jsonl as tape-v3.json (or --out)."""
    RL = _rl()
    rom = os.path.expanduser(args.rom)
    rom_md5 = RL.gate_rom(args.re_pin, rom)
    oracle_path = os.path.expanduser(os.environ.get("BSNES_ORACLE") or ORACLE_DEFAULT)
    store = resolve_store(oracle_path)
    v2_path = os.path.abspath(os.path.expanduser(args.tape_v2 or os.path.join(store, STORE_TAPE_V2)))
    out = os.path.abspath(os.path.expanduser(args.out or os.path.join(store, STORE_TAPE_V3)))
    if inside_git_tree(out):
        raise Refusal("tape path %s lies inside a git work tree" % out)
    if os.path.exists(out) and not args.force:
        raise Refusal("tape %s exists (use --force to re-record)" % out)
    v2 = load_file(v2_path)
    if v2["schema"] != SCHEMA_V2 or v2["rom_md5"] != rom_md5:
        raise Refusal("tape v2 %s is not a %s tape of ROM %s" % (v2_path, SCHEMA_V2, rom_md5))
    work = os.path.abspath(os.path.expanduser(args.work or (out + ".work")))
    if inside_git_tree(work):
        raise Refusal("work dir %s lies inside a git work tree" % work)
    os.makedirs(work, exist_ok=True)
    cc_py = os.path.join(CHECKS, "chain_check.py")
    cap = os.path.abspath(os.path.expanduser(args.chain_cap)) if args.chain_cap else os.path.join(work, "chain-cap")
    if not args.chain_cap:
        cmd = [sys.executable, cc_py, "capture", "--boot", "--f0", "400", "--out", cap, "--rom", rom,
               "--re-pin", args.re_pin]
        print("tape v3: recording the default chain capture: %s" % " ".join(cmd))
        subprocess.run(cmd, check=True, stdin=subprocess.DEVNULL)
    t_path = os.path.join(work, "chain-timing.json")
    b_path = os.path.join(work, "boot-timing.json")
    subprocess.run([sys.executable, cc_py, "timing", "--cap", cap, "--out", t_path], check=True,
                   stdin=subprocess.DEVNULL)
    subprocess.run([sys.executable, cc_py, "boot-timing", "--cap", cap, "--out", b_path], check=True,
                   stdin=subprocess.DEVNULL)
    doc = dict(v2)
    doc["schema"] = SCHEMA_V3
    doc["timing"] = json.load(open(t_path))
    doc["boot_timing"] = json.load(open(b_path))
    ref = audit_doc(doc)
    if ref:
        raise Refusal("tape v3 refused by its own audit: %s" % "; ".join("%s: %s" % (r["field"], r["rule"])
                                                                          for r in ref))
    blob = dump(doc)
    if len(blob) > MAX_BYTES:
        raise Refusal("tape v3 is %d bytes (cap %d)" % (len(blob), MAX_BYTES))
    with open(out, "wb") as fh:
        fh.write(blob)
    print(json.dumps({"tape": out, "bytes": len(blob), "md5": md5_bytes(blob), "v2": v2_path,
                      "v2_md5": md5_file(v2_path), "chain_cap": cap, "timing_md5": md5_file(t_path),
                      "boot_timing_md5": md5_file(b_path), "stats": stats(doc)}, sort_keys=True))
    return 0


def cmd_extract(args):
    """port-049: the timing fields of a v3 tape, unchanged, as chain_check's timing and boot-timing files"""
    doc = load_file(args.file)
    if doc["schema"] not in TIMED:
        raise Refusal("tape %s is %s, not %s or %s" % (args.file, doc["schema"], SCHEMA_V3, SCHEMA_V4))
    for k, p in (("timing", args.timing), ("boot_timing", args.boot_timing)):
        if inside_git_tree(os.path.abspath(p)):
            raise Refusal("%s lies inside a git work tree" % p)
        with open(p, "w") as fh:
            json.dump(doc[k], fh, separators=(",", ":"))
        print("extract %s -> %s md5=%s" % (k, p, md5_file(p)))
    return 0


def from_capture(args):
    RL = _rl()
    rom = os.path.expanduser(args.rom)
    rom_md5 = RL.gate_rom(args.re_pin, rom)
    oracle_path = os.path.expanduser(os.environ.get("BSNES_ORACLE") or ORACLE_DEFAULT)
    oracle_md5 = md5_file(oracle_path)
    out = os.path.abspath(os.path.expanduser(args.out))
    if inside_git_tree(out):
        raise Refusal("tape path %s lies inside a git work tree" % out)
    doc = from_events(os.path.join(os.path.expanduser(args.capture), "events.jsonl"), args.frames, rom_md5, oracle_md5)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    blob = dump(doc)
    with open(out, "wb") as fh:
        fh.write(blob)
    print(json.dumps({"tape": out, "bytes": len(blob), "md5": md5_bytes(blob), "stats": stats(doc)}, sort_keys=True))
    return 0


def intro_nmis_rows(capture_dir):
    """port-118: per VM-loop call the count of its in-call NMI segs that precede the call's first rng_step seg.

    Walks the capture's prepared pass records (passes.jsonl) in seg order with chain_check's timing attribution:
    a seg belongs to the last call seg seen, a skeleton seg closes the call, a boundary re-report (parent 'irq')
    and a before-call NMI are not run rows. Returns ([f, call index, k], census)."""
    rows = []
    census = {"vm_calls": 0, "intro_rows": 0, "intro_nmis": 0}
    path = os.path.join(capture_dir, "passes.jsonl")
    with open(path) as fh:
        for line in fh:
            rec = json.loads(line)
            f = rec.get("f")
            ci = -1
            cur = None
            seen_rng = False
            k = 0

            def _flush():
                if cur is not None and str(cur.get("name")) == VM_LOOP and k > 0:
                    rows.append([f, ci, k])
                    census["intro_rows"] += 1
                    census["intro_nmis"] += k
            for s in rec.get("segs", []):
                kind = s.get("kind")
                if kind == "call":
                    _flush()
                    ci += 1
                    cur = s
                    if str(cur.get("name")) == VM_LOOP:
                        census["vm_calls"] += 1
                    seen_rng = False
                    k = 0
                    continue
                if kind == "skel":
                    _flush()
                    cur = None
                    continue
                if kind == "event" and s.get("name") == "rng_step":
                    seen_rng = True          # the call's sweeps run: later NMIs are not intro work
                    continue
                if kind == "irq" and cur is not None and str(cur.get("name")) == VM_LOOP \
                        and s.get("parent") != "irq" and not s.get("before_call") and not seen_rng:
                    k += 1
            _flush()
    return rows, census


def cmd_intro_nmis(args):
    """port-118: (re)derive the vm_intro_nmis column of a v3 tape from its capture and write the new tape"""
    doc = load_file(args.tape)
    if doc["schema"] not in TIMED:
        raise Refusal("tape %s is %s, not %s or %s" % (args.tape, doc["schema"], SCHEMA_V3, SCHEMA_V4))
    rows, census = intro_nmis_rows(os.path.expanduser(args.capture))
    # the column draws from the timing's run rows: every count must fit the call's run rows of that pass
    timing_runs = {}
    for p in doc["timing"]["passes"]:
        timing_runs[int(p["f"])] = {}
        for e in p["nmi"]:
            if e[1] == "run":
                ci = timing_runs[int(p["f"])]
                ci[int(e[0])] = ci.get(int(e[0]), 0) + 1
    for r in rows:
        have = timing_runs.get(r[0], {}).get(r[1], 0)
        if r[2] > have:
            raise Refusal("pass f%d call %d took %d intro NMIs but the timing holds only %d run rows there"
                          % (r[0], r[1], r[2], have))
    doc.pop(INTRO_KEY, None)
    if rows:
        doc[INTRO_KEY] = rows
    ref = audit_doc(doc)
    if ref:
        raise Refusal("the derived tape is refused by its own audit: %s" % ref[:3])
    out = os.path.abspath(os.path.expanduser(args.out))
    if inside_git_tree(out):
        raise Refusal("tape path %s lies inside a git work tree" % out)
    if os.path.exists(out) and not args.force:
        raise Refusal("tape %s exists (use --force to replace)" % out)
    blob = dump(doc)
    if len(blob) > MAX_BYTES:
        raise Refusal("tape is %d bytes (cap %d)" % (len(blob), MAX_BYTES))
    with open(out, "wb") as fh:
        fh.write(blob)
    print(json.dumps({"tape": out, "bytes": len(blob), "md5": md5_bytes(blob), "capture": args.capture,
                      "intro_rows": len(rows), "intro_nmis": census["intro_nmis"],
                      "vm_calls": census["vm_calls"],
                      "rows_head": rows[:8]}, sort_keys=True))
    return 0


def cmd_audit(args):
    try:
        raw = open(args.file, "rb").read()
        doc = json.loads(raw.decode("utf-8"))
    except (OSError, ValueError, UnicodeDecodeError) as exc:
        print("REFUSED tape unreadable: %s" % exc)
        return EXIT_REFUSED_AUDIT
    ref = audit_doc(doc)
    for r in ref:
        print("REFUSED %s: %s" % (r["field"], r["rule"]))
    if not ref:
        print("tape clean %s md5=%s" % (args.file, md5_bytes(raw)))
    return EXIT_REFUSED_AUDIT if ref else 0


def cmd_info(args):
    doc = load_file(args.file)
    print(json.dumps(stats(doc), sort_keys=True))
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description="power-on measure input tape (port-016)")
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("record")
    r.add_argument("--store", default=None, help="(informational) the store is resolved by the oracle md5")
    r.add_argument("--out", default=None)
    r.add_argument("--entropy", default=None)
    r.add_argument("--frames", type=int, default=FRAMES_DEFAULT)
    r.add_argument("--rom", default=ROM_DEFAULT)
    r.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    r.add_argument("--force", action="store_true")
    r.add_argument("--logic-out", default=None, help="(check-side) the splash cells' oracle log of the SAME session")
    r.add_argument("--logic-hi", type=int, default=460)
    c = sub.add_parser("from-capture")
    c.add_argument("--capture", required=True)
    c.add_argument("--out", required=True)
    c.add_argument("--frames", type=int, default=FRAMES_DEFAULT)
    c.add_argument("--rom", default=ROM_DEFAULT)
    c.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    n = sub.add_parser("intro-nmis")
    n.add_argument("--capture", required=True)
    n.add_argument("--tape", required=True)
    n.add_argument("--out", required=True)
    n.add_argument("--force", action="store_true")
    v3 = sub.add_parser("record-v3")
    v3.add_argument("--chain-cap", default=None, help="a chain_check capture --boot dir of the default session")
    v3.add_argument("--tape-v2", default=None)
    v3.add_argument("--out", default=None)
    v3.add_argument("--work", default=None)
    v3.add_argument("--force", action="store_true")
    v3.add_argument("--rom", default=ROM_DEFAULT)
    v3.add_argument("--re-pin", default=RE_PIN_DEFAULT)
    x = sub.add_parser("extract")
    x.add_argument("file")
    x.add_argument("--timing", required=True)
    x.add_argument("--boot-timing", required=True)
    a = sub.add_parser("audit")
    a.add_argument("file")
    i = sub.add_parser("info")
    i.add_argument("file")
    args = ap.parse_args(argv)
    try:
        if args.cmd == "record":
            return record(args)
        if args.cmd == "from-capture":
            return from_capture(args)
        if args.cmd == "intro-nmis":
            return cmd_intro_nmis(args)
        if args.cmd == "record-v3":
            return record_v3(args)
        if args.cmd == "extract":
            return cmd_extract(args)
        if args.cmd == "audit":
            return cmd_audit(args)
        if args.cmd == "info":
            return cmd_info(args)
    except (Refusal, _rl().Refusal) as exc:        # this module's refusals and the shared gate's
        sys.stderr.write("REFUSED %s\n" % exc)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
