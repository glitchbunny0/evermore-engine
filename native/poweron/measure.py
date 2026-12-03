#!/usr/bin/env python3
"""measure.py — the power-on frame measure of the native port.

  measure.py --json [--frames H] [--re-pin P] [--store S]
      runs the power-on runner (ONE Godot process,
      `xvfb-run -d ~/.local/bin/godot --path native
      res://poweron/poweron.tscn --rendering-driver opengl3`) for the
      horizon H (default 2070), scores the raw RGBA8 frame stream against
      the oracle reference store and prints ONE JSON line
      {"goal":"port","value":V,"unit":"frames from power-on equal to the
      oracle (of 2070)","detail":{...},"sources":{...}}. V = the longest
      prefix f1..k whose port frame, reduced to RGB555 (channel >> 3), is
      byte-equal to the reference frame image md5.

  measure.py score --raw R [--frames H] [--store S] [--open-log L]
      scores an arbitrary raw RGBA8 stream (test and control path; the
      runner has no playback mode). --open-log applies the same
      anti-playback audit guard to a runner-produced open log.

Guards (exit codes): 4 the runner's open log lists a path inside the
reference store or another forbidden directory, OR (build-on runs) an
opened path under the gen root that exists on disk and is not an output
file of this build's importer rows — "read of a gen-root file this build
did not write": a leftover in a kept gen root can no longer make the
measure read high (value 0, detail.refused names the path; an open whose
file is missing never refused anyone — the honest low value stands);
3 fewer frames in the stream
than the horizon (truncated: true — the horizon never shrinks); 2
reference store missing or refused by name (inside a git work tree, or
--re-pin ROM does not match); 1 the runner itself failed. 0 otherwise —
whatever the score is.

Forbidden directories beyond the store come from env
POWERON_FORBID_PATHS (colon-separated) — use it to name oracle
capture/tuple directories.

The input tape (port-016) is THE DEFAULT input of the measure: the runner is
fed the original's pass schedule and random draws like joypad input
(native/poweron/tape.py, format poweron-tape/1; the runner reads it from env
POWERON_TAPE) — goals.yaml decision t_5d0f38b3, Timo's title-scoring
ruling: the measurement replays the original's draws and skipped frames
like joypad input, everything else native, frames exact. With no tape flag,
and with a bare `--tape`, the tape is the poweron-tape/2 one next to
rows.jsonl in the private reference store (tape-v2.json, port-026: it adds
the NMI-wait column, the original's recorded pass ends the splash routine's
load pass reads — Timo's ruling A, decision t_eefbf066; the poweron-tape/1
tape.json beside it stays byte-identical for trees without port-026),
recorded from one --accurate oracle session by tape.py when absent. `--tape FILE` feeds FILE instead.
`--no-tape` is the opt-out: the untaped run. The measure audits the tape's
closed schema BEFORE the build or the runner starts (a field beyond
schedule, draws and controller input, a malformed shape, or a tape of
another ROM: value 0, detail.refused, exit 4, like the open-log refusal),
copies it into the run directory (the runner never opens a path inside the
store) and passes it by env. The runner's tape report (consumed, unused and
exhausted entries) and the title-VM log header land in detail.tape, present
on a taped run (the default) and absent under --no-tape.
"""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import zlib

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import numpy as np  # noqa: E402
import build as poweron_build  # noqa: E402  the build step (same directory)
import tape as poweron_tape  # noqa: E402  the input tape (same directory)

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
NATIVE = os.path.join(REPO, "native")
RUNNER_SCENE = "res://poweron/poweron.tscn"
GODOT = os.path.expanduser("~/.local/bin/godot")
ORACLE_DEFAULT = os.path.expanduser("~/tools/bsnes-oracle")
REF_ROOT_DEFAULT = os.path.expanduser("~/.local/share/evermore/port-ref")

IMG_W, IMG_H = 256, 224
FRAME_BYTES = IMG_W * IMG_H * 4
WORD_BYTES = IMG_W * IMG_H * 2
DEFAULT_HORIZON = 2070

EXIT_OK = 0
EXIT_RUNNER_FAILED = 1
EXIT_NO_STORE = 2
EXIT_TRUNCATED = 3
EXIT_AUDIT_REFUSED = 4

UNIT_TEMPLATE = "frames from power-on equal to the oracle (of %d)"

# port-049: the test seams of the demo path. A measure whose environment holds any of these names is refused
# (value 0, exit 4, the name printed), independent of any provenance label a record source reports:
# POWERON_DEMO_CAPTURE feeds 40-demo recorded records (the CaptureSource), POWERON_DEMO_EVENTS (port-052) feeds the
# native record source recorded events, the others are check-side negatives.
TEST_ONLY_ENVS = ("POWERON_DEMO_CAPTURE", "POWERON_PIPE_NEG", "POWERON_DEMO_BEGIN", "POWERON_REPLAY_LATE",
                  "POWERON_SEGMENT_ONLY", "POWERON_DEMO_EVENTS", "POWERON_PAD", "POWERON_PAD_DEVICE")


class Refusal(Exception):
    """named refusal (store placement/missing, audit, gate mismatch)"""


def md5_bytes(data):
    return hashlib.md5(data).hexdigest()


def md5_file(path):
    with open(path, "rb") as fh:
        return hashlib.md5(fh.read()).hexdigest()


def black_image_md5():
    """md5 of the all-black 256x224 RGB555 image (computed, never stored)."""
    return md5_bytes(bytes(WORD_BYTES))


def inside(parent, child):
    try:
        return os.path.commonpath([os.path.realpath(parent),
                                   os.path.realpath(child)]) == \
            os.path.realpath(parent)
    except ValueError:
        return False


def inside_git_tree(path):
    probe = os.path.realpath(os.path.expanduser(path))
    while True:
        if os.path.exists(os.path.join(probe, ".git")):
            return True
        parent = os.path.dirname(probe)
        if parent == probe:
            return False
        probe = parent


def port_words(frame_bytes):
    """one raw RGBA8 frame -> the (224, 256) RGB555 words (channel >> 3)."""
    a = np.frombuffer(frame_bytes, dtype=np.uint8).reshape(IMG_H, IMG_W, 4)
    r = a[..., 0].astype(np.uint16) >> 3
    g = a[..., 1].astype(np.uint16) >> 3
    b = a[..., 2].astype(np.uint16) >> 3
    return ((r << 10) | (g << 5) | b)


# ----------------------------------------------------------- the store
def load_store(store):
    """rows {f: md5} + meta; refuses anything but a complete store."""
    rows_path = os.path.join(store, "rows.jsonl")
    meta_path = os.path.join(store, "meta.json")
    for needed in (rows_path, meta_path, os.path.join(store, "img")):
        if not os.path.exists(needed):
            raise Refusal("reference store incomplete, missing %s" % needed)
    meta = json.load(open(meta_path))
    rows = {}
    for line in open(rows_path):
        row = json.loads(line)
        rows[int(row["f"])] = row["md5"]
    if sorted(rows) != list(range(1, len(rows) + 1)):
        raise Refusal("reference rows not contiguous from f1: %s" % store)
    return rows, meta, md5_file(rows_path)


def resolve_store(args):
    if args.store:
        store = os.path.abspath(os.path.expanduser(args.store))
        if inside_git_tree(store):
            raise Refusal("reference store %s lies inside a git work tree"
                          % store)
        return store
    oracle = os.path.expanduser(os.environ.get("BSNES_ORACLE") or ORACLE_DEFAULT)
    if not os.path.isfile(oracle):
        raise Refusal("oracle not present: %s" % oracle)
    oracle_md5 = md5_file(oracle)
    root = os.path.expanduser(os.environ.get("PORT_REF_ROOT") or REF_ROOT_DEFAULT)
    if not os.path.isdir(root):
        raise Refusal("no reference store root: %s" % root)
    candidates = []
    for name in sorted(os.listdir(root)):
        meta_path = os.path.join(root, name, "meta.json")
        if os.path.isfile(meta_path):
            try:
                meta = json.load(open(meta_path))
            except ValueError:
                continue
            if meta.get("oracle_md5") == oracle_md5:
                candidates.append(os.path.join(root, name))
    if not candidates:
        raise Refusal("no reference store under %s for oracle md5 %s"
                      % (root, oracle_md5))
    if len(candidates) > 1:
        raise Refusal("ambiguous reference stores for this oracle: %s"
                      % ", ".join(candidates))
    return candidates[0]


def gate_matches(args, meta):
    """when --re-pin is given, the gated ROM must be the store's ROM."""
    if not getattr(args, "re_pin", None):
        return
    pin = args.re_pin
    gate_path = os.path.join(pin, "tools", "rom_gate.py")
    if not os.path.isfile(gate_path):
        raise Refusal("tools/rom_gate.py not found at %s" % gate_path)
    sys.path.insert(0, os.path.dirname(gate_path))
    import rom_gate  # noqa: E402  the shared banked gate, imported unmodified
    try:
        _data, revision, rom_md5 = rom_gate.gate_file(
            os.environ.get("POWERON_ROM") or
            os.path.expanduser("~/roms/soe/soe-G.sfc"))
    except rom_gate.RomGateRefusal as exc:
        raise Refusal("rom gate: %s" % exc)
    if rom_md5 != meta.get("rom_md5"):
        raise Refusal("gated ROM %s (%s) is not the reference ROM %s"
                      % (rom_md5, revision, meta.get("rom_md5")))


# ------------------------------------------------------- the audit guard
def audit_entries(log_path):
    if not log_path:
        return [], None
    if not os.path.isfile(log_path):
        raise Refusal("open log missing: %s" % log_path)
    doc = json.load(open(log_path))
    if not isinstance(doc, dict) or "opened" not in doc:
        raise Refusal("open log is not a runner audit document: %s" % log_path)
    return doc.get("opened", []), doc.get("segments", [])


def forbidden_dirs(store):
    extra = os.environ.get("POWERON_FORBID_PATHS", "")
    dirs = [store]
    dirs += [d for d in extra.split(":") if d]
    return [os.path.realpath(os.path.expanduser(d)) for d in dirs]


def audit_refusals(entries, store):
    """paths opened inside the store or an oracle capture/tuple dir."""
    refusals = []
    for d in forbidden_dirs(store):
        for entry in entries:
            path = os.path.expanduser(str(entry.get("path", "")))
            if not path:
                continue
            if inside(d, path):
                refusals.append({"path": path, "rule": "inside %s" % d})
    return refusals


def written_outputs(build_rows):
    """the realpath set of every file this build's importer rows wrote
    (a row's outputs are relative to its out_dir, which a name like
    ../18-objects/title_objects may spell with a climb)."""
    written = set()
    for row in build_rows or []:
        base = row.get("out_dir")
        outputs = row.get("outputs") or {}
        if not base:
            continue
        for fn in outputs:
            written.add(os.path.realpath(os.path.join(base, fn)))
    return written


GENROOT_RULE = "read of a gen-root file this build did not write"


def genroot_refusals(entries, gen_root, build_rows):
    """opened paths under the runner's gen root that this build's importer
    rows did not write (the leftover guard of port-025: a kept gen root
    can no longer make the measure read high off a file no build step
    writes). Needs the build rows of THIS run (the default build-on path);
    with none (a --no-build run) the guard is off and the caller says so.
    A logged open whose file is MISSING never refused anyone: nothing was
    read, the engine takes its named missing-resource note and the honest
    low value stands (the gap itself is a value, never a refusal)."""
    if not gen_root or not build_rows:
        return []
    written = written_outputs(build_rows)
    root = os.path.realpath(gen_root)
    refusals = []
    for entry in entries:
        path = os.path.expanduser(str(entry.get("path", "")))
        if not path or path.startswith("res://"):
            continue
        rp = os.path.realpath(path)
        if inside(root, rp) and rp not in written and os.path.exists(rp):
            refusals.append({"path": path, "rule": GENROOT_RULE})
    return refusals


# ------------------------------------------------------------ the score
def score_stream(raw_path, rows, horizon, store):
    size = os.path.getsize(raw_path)
    frames_in_stream = size // FRAME_BYTES
    black_md5 = black_image_md5()
    limit = min(horizon, frames_in_stream)
    equal = 0
    nonblack_equal = 0
    first_divergent = None
    with open(raw_path, "rb") as fh:
        for frame in range(1, limit + 1):
            chunk = fh.read(FRAME_BYTES)
            digest = md5_bytes(port_words(chunk).astype("<u2").tobytes())
            ref = rows.get(frame)
            if digest == ref:
                equal += 1
                if ref != black_md5:
                    nonblack_equal += 1
            elif first_divergent is None:
                first_divergent = frame
    if first_divergent is None and limit < horizon:
        first_divergent = limit + 1
    value = horizon if first_divergent is None else first_divergent - 1

    first_divergent_pixels = None
    if first_divergent is not None and first_divergent <= frames_in_stream:
        ref_md5 = rows.get(first_divergent)
        if ref_md5:
            with open(os.path.join(store, "img", ref_md5 + ".z"), "rb") as fh:
                ref_words = np.frombuffer(zlib.decompress(fh.read()),
                                          dtype="<u2").reshape(IMG_H, IMG_W)
            with open(raw_path, "rb") as fh:
                fh.seek((first_divergent - 1) * FRAME_BYTES)
                got = port_words(fh.read(FRAME_BYTES))
            first_divergent_pixels = int(np.count_nonzero(ref_words != got))

    black_baseline = 0
    for frame in range(1, min(horizon, len(rows)) + 1):
        if rows.get(frame) == black_md5:
            black_baseline = frame
        else:
            break

    return {
        "value": value,
        "horizon": horizon,
        "equal_frames": equal,
        "black_baseline": black_baseline,
        "nonblack_equal_frames": nonblack_equal,
        "first_divergent": first_divergent,
        "first_divergent_pixels": first_divergent_pixels,
        "frames_in_stream": frames_in_stream,
        "truncated": frames_in_stream < horizon,
        "partial_tail_bytes": size % FRAME_BYTES,
    }


# ---------------------------------------------------------- the runner
def gated_rom_path():
    """the ROM path the build gates (env POWERON_ROM or build.py's default), absolute (port-049: handed to the
    runner as env POWERON_ROM; the demo provider refuses any image but the one its importer gated)"""
    return os.path.abspath(os.path.expanduser(os.environ.get("POWERON_ROM") or poweron_build.ROM_DEFAULT))


def run_runner(horizon, run_dir, gen_dir, tape_path=None, extra_env=None):
    out_path = os.path.join(run_dir, "frames.raw")
    log_path = os.path.join(run_dir, "openlog.json")
    env = dict(os.environ)
    env["POWERON_ROM"] = gated_rom_path()
    if extra_env:
        env.update(extra_env)
    env.pop("POWERON_TAPE", None)
    env.pop("POWERON_TITLE_LOG", None)
    if tape_path:
        env["POWERON_TAPE"] = tape_path
        env["POWERON_TITLE_LOG"] = os.path.join(run_dir, "title.jsonl")
    env["POWERON_OUT"] = out_path
    env["POWERON_FRAMES"] = str(horizon)
    env["POWERON_OPEN_LOG"] = log_path
    env["NATIVE_GEN_DIR"] = gen_dir or ""
    xvfb = shutil.which("xvfb-run") or "/usr/bin/xvfb-run"
    cmd = [xvfb, "-d", GODOT, "--path", NATIVE, RUNNER_SCENE,
           "--rendering-driver", "opengl3"]
    started = time.time()
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=600,
                              cwd=REPO, env=env, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        return {"rc": None, "wall_s": round(time.time() - started, 1),
                "raw": out_path, "log": log_path, "stdout": "",
                "stderr": "runner timeout"}
    return {"rc": proc.returncode, "wall_s": round(time.time() - started, 1),
            "raw": out_path, "log": log_path,
            "stdout": proc.stdout.strip(), "stderr": proc.stderr.strip()[-400:]}


# ---------------------------------------------------------- the build
def build_step(args, sources):
    """Build the native resources (default on; --no-build skips). Returns
    (gen_root, detail) or (None, refusal detail). The default path uses the
    same ROM/pin resolution the measure uses: --re-pin if given, else the
    build default (env SOERE_PATH, ~/repos/soe-re)."""
    bargs = poweron_build.argparse.Namespace(
        rom=os.environ.get("POWERON_ROM") or
        poweron_build.ROM_DEFAULT,
        re_pin=getattr(args, "re_pin", None),
        gen_root=None, segments=poweron_build.SEGMENTS_DIR)
    try:
        gen_root, rows, meta = poweron_build.build(bargs)
    except poweron_build.BuildRefusal as exc:
        return None, {"refused": str(exc)}
    detail = {"gen_root": gen_root, "importers": [
        {k: row[k] for k in ("segment", "name", "out_dir", "rc", "wall_s",
                             "outputs", "emptied")}
        for row in rows], "meta": meta}
    sources["build"] = "native/poweron/build.py"
    return gen_root, detail


# ------------------------------------------------------------ the tape
class TapeRefusal(Exception):
    """the tape fails its closed-schema audit or is not this ROM's tape"""


def tape_step(args, store, meta, horizon, sources):
    """Resolve, audit and return (raw bytes, path in the store or given, detail). The audit refuses (TapeRefusal)
    before anything is built or run."""
    given = args.tape if args.tape != "auto" else None
    if given:
        path = os.path.abspath(os.path.expanduser(given))
        recorded = False
    else:
        path = os.path.join(store, poweron_tape.STORE_TAPE_V2)    # port-026: the poweron-tape/2 store tape
        if os.path.isfile(os.path.join(store, poweron_tape.STORE_TAPE_V3)):
            path = os.path.join(store, poweron_tape.STORE_TAPE_V3)   # port-049: tape v3 when present
        recorded = False
        if not os.path.isfile(path):
            rec_args = poweron_tape.argparse.Namespace(
                rom=os.environ.get("POWERON_ROM") or poweron_tape.ROM_DEFAULT,
                re_pin=getattr(args, "re_pin", None) or poweron_tape.RE_PIN_DEFAULT,
                out=path, entropy=None, frames=max(horizon, poweron_tape.FRAMES_DEFAULT), force=False)
            try:
                rc = poweron_tape.record(rec_args)
            except poweron_tape.Refusal as exc:
                raise TapeRefusal("tape recording refused: %s" % exc)
            if rc != 0 or not os.path.isfile(path):
                raise TapeRefusal("tape recording failed (rc %s)" % rc)
            recorded = True
    if not os.path.isfile(path):
        raise TapeRefusal("tape missing: %s" % path)
    raw = open(path, "rb").read()
    try:
        doc = json.loads(raw.decode("utf-8"))
    except (ValueError, UnicodeDecodeError) as exc:
        raise TapeRefusal("tape is not JSON: %s" % exc)
    ref = poweron_tape.audit_doc(doc)
    if ref:
        raise TapeRefusal("tape schema audit refused: " + "; ".join(
            "%s: %s" % (r["field"], r["rule"]) for r in ref))
    if doc["rom_md5"] != meta.get("rom_md5"):
        raise TapeRefusal("tape rom_md5 %s is not the reference ROM %s" % (doc["rom_md5"], meta.get("rom_md5")))
    if doc["frames"] < horizon:
        raise TapeRefusal("tape covers %d frames, the horizon is %d (the horizon never shrinks)" % (doc["frames"], horizon))
    sources["tape"] = "native/poweron/tape.py"
    return raw, path, {"source": path, "recorded_now": recorded, "bytes": len(raw), "md5": md5_bytes(raw),
                       "stats": poweron_tape.stats(doc), "audit": "clean"}


def demo_census(log_path):
    """port-049: the 40-demo census from the runner's open log (diagnostics, never blocking): the title's exit,
    records taken, pictures, the pipe's waits and depth, the end-of-stream boundary and reason, a stop by name,
    the splash replay"""
    try:
        doc = json.load(open(log_path)).get("demo") or {}
    except (OSError, ValueError):
        return None
    seg = doc.get("segment") or {}
    return {"title_exit": doc.get("title_exit"), "source": seg.get("source"), "begin": seg.get("begin"),
            "records_taken": seg.get("records_taken"), "pictures": seg.get("pictures"),
            "first_picture": seg.get("first_picture"), "last_picture": seg.get("last_picture"),
            "pipe": seg.get("pipe"), "end_boundary": seg.get("end_boundary"), "end_reason": seg.get("end_reason"),
            "stop": seg.get("stop"), "wall_ms": seg.get("wall_ms"), "replay": doc.get("replay"),
            "end_rule": seg.get("end_rule"), "native": seg.get("native")}


def title_log_header(path):
    """the first line of the title-VM log (counts only)"""
    try:
        with open(path) as fh:
            head = json.loads(fh.readline())
    except (OSError, ValueError):
        return None
    return {k: head.get(k) for k in ("log", "note", "passes", "ops", "events", "draws_used", "camera_rows", "handles", "stopped")} | \
        {"unset_reads": len(head.get("unset_reads", []))}


def engine_stop(run_dir):
    """port-096: the engine's stop by name from the runner's result (native-out.json in the run dir): the last
    segment's non-empty stop is the stop the run ended on; every named stop and the pad census beside it (the pad
    cells stay in the file, named by path)"""
    path = os.path.join(run_dir, "native-out.json")
    try:
        doc = json.load(open(path))
    except (OSError, ValueError):
        return {"stop": "", "stops": [], "out": None}
    stops = [str(sg.get("stop") or "") for sg in doc.get("segments") or []]
    named = [x for x in stops if x]
    errors = [str(e) for e in doc.get("errors") or []]
    pad = dict(doc.get("pad") or {})
    cells = pad.pop("cells", None)
    pad["cells"] = len(cells) if isinstance(cells, list) else None
    if isinstance(cells, list) and cells:
        # port-101: the per-NMI pad words ([NMI number, word read], in the game's NMI order) as one digest, so two
        # runs of one session (tape rows / scripted Godot input) compare in one field
        pad["words_md5"] = hashlib.md5(json.dumps([[c[-1], c[-2]] for c in cells]).encode()).hexdigest()
    # a run whose last segment ended without a named stop but on a runner error ends on that error, by name
    stop = named[-1] if named and stops and stops[-1] else ("runner error: " + errors[0] if errors else
                                                           (named[-1] if named else ""))
    return {"stop": stop, "stops": named, "errors": errors, "segments": len(stops), "pad": pad, "out": path}


# -------------------------------------------------------------- output
def emit(value, detail, sources, unit_horizon, stop=None):
    doc = {"goal": "port", "value": value,
           "unit": UNIT_TEMPLATE % unit_horizon,
           "detail": detail, "sources": sources}
    if stop is not None:
        doc["stop"] = stop
    print(json.dumps(doc, sort_keys=True))
    return doc


def reference_detail(store, meta, rows_md5):
    return {"store": store, "oracle_md5": meta.get("oracle_md5"),
            "rom_md5": meta.get("rom_md5"), "rows_md5": rows_md5}


def test_seam_refusal():
    """the names of the test-only envs present in this process's environment (port-049)"""
    return [k for k in TEST_ONLY_ENVS if k in os.environ]


def cmd_measure(args):
    horizon = args.frames
    sources = {"measure": "native/poweron/measure.py"}
    seams = test_seam_refusal()
    if seams:
        for k in seams:
            print("measure: REFUSED test-only env %s is set (the official measure never takes a test seam)" % k,
                  file=sys.stderr)
        emit(0, {"horizon": horizon, "reason": "test-only environment: %s" % ", ".join(seams),
                 "refused": {"rule": "the environment holds a test-only name (port-049): the official measure "
                                     "refuses the demo capture source and the check-side negatives",
                             "names": seams}}, sources, horizon)
        return EXIT_AUDIT_REFUSED
    try:
        store = resolve_store(args)
        rows, meta, rows_md5 = load_store(store)
        gate_matches(args, meta)
    except Refusal as exc:
        emit(0, {"horizon": horizon, "reason": str(exc),
                 "store_refused": True},
             dict(sources, oracle=os.environ.get("BSNES_ORACLE") or ORACLE_DEFAULT),
             horizon)
        return EXIT_NO_STORE
    sources = dict(sources, store=store,
                   oracle=os.environ.get("BSNES_ORACLE") or ORACLE_DEFAULT)
    if horizon > len(rows):
        emit(0, {"horizon": horizon, "reason": "reference has only %d rows"
                 % len(rows), "store_refused": True}, sources, horizon)
        return EXIT_NO_STORE

    taped, _tape_file = tape_plan(args)
    tape_detail, tape_raw = None, None
    if taped:
        try:
            tape_raw, _tape_src, tape_detail = tape_step(args, store, meta, horizon, sources)
        except TapeRefusal as exc:
            emit(0, {"horizon": horizon, "reason": str(exc),
                     "refused": {"rule": "tape audit: the tape carries more than the schedule, the draws and the "
                                         "controller input, or is not this ROM's tape", "tape": str(exc)}},
                 sources, horizon)
            return EXIT_AUDIT_REFUSED

    run_dir = tempfile.mkdtemp(prefix="poweron-", dir=os.environ.get("TMPDIR"))
    tape_path = None
    if tape_raw is not None:
        tape_path = os.path.join(run_dir, "tape.json")
        with open(tape_path, "wb") as fh:
            fh.write(tape_raw)

    # the build step (default on): generate the native resources from the
    # ROM into the gen root, then hand the runner that gen root
    if args.no_build:
        gen_root, build_detail = None, {"skipped": True}
        try:
            bargs = poweron_build.argparse.Namespace(
                rom=os.environ.get("POWERON_ROM") or poweron_build.ROM_DEFAULT,
                re_pin=None, gen_root=None,
                segments=poweron_build.SEGMENTS_DIR)
            _, _rows, meta = poweron_build.resolve_only(bargs)
            gen_root = meta["gen_root"]
            build_detail["gen_root"] = gen_root
        except poweron_build.BuildRefusal as exc:
            build_detail["gen_root_refused"] = str(exc)
    else:
        gen_root, build_detail = build_step(args, sources)
        if gen_root is None:
            emit(0, {"horizon": horizon, "reason": "build refused: %s"
                 % build_detail.get("refused"), "build": build_detail,
                 "store_refused": False}, sources, horizon)
            return EXIT_RUNNER_FAILED
    gen_dir = os.environ.get("NATIVE_GEN_DIR") or gen_root or ""

    clock_env, clock_detail = clock_plan(args, tape_raw)
    if clock_detail.get("refused"):
        emit(0, {"horizon": horizon, "reason": clock_detail["refused"], "clock": clock_detail}, sources, horizon)
        return EXIT_RUNNER_FAILED
    pad_env, detail_pad = pad_plan(args)
    run = run_runner(horizon, run_dir, gen_dir, tape_path, dict(clock_env or {}, **pad_env) or None)
    detail = {"horizon": horizon, "runner_wall_s": run["wall_s"],
              "runner_rc": run["rc"], "build": build_detail}
    if clock_env:
        detail["clock"] = clock_detail
    if detail_pad is not None:
        detail["pad_input"] = detail_pad
    if tape_detail is not None:
        detail["tape"] = tape_detail
    if run["rc"] != 0 or not os.path.isfile(run["raw"]) or \
            os.path.getsize(run["raw"]) == 0:
        detail.update({"reason": "runner failed", "runner_stderr": run["stderr"],
                       "runner_stdout": run["stdout"]})
        emit(0, detail, dict(sources, runner={"scene": RUNNER_SCENE,
                                              "godot": GODOT}), horizon)
        return EXIT_RUNNER_FAILED

    try:
        entries, segments = audit_entries(run["log"])
    except Refusal as exc:
        detail.update({"reason": str(exc)})
        emit(0, detail, dict(sources, runner={"scene": RUNNER_SCENE,
                                              "godot": GODOT}), horizon)
        return EXIT_RUNNER_FAILED
    refusals = audit_refusals(entries, store)
    guard_rows = (build_detail or {}).get("importers") or []
    gen_refusals = genroot_refusals(entries, gen_dir, guard_rows)
    detail["open_audit"] = {"count": len(entries),
                            "refusals": refusals + gen_refusals,
                            "log": run["log"],
                            "gen_root": gen_dir or None,
                            "gen_root_guard": "on" if guard_rows else
                            "off (no build rows this run)"}
    detail["segments"] = segments or []
    if refusals or gen_refusals:
        detail["refused"] = {
            "rule": "open log lists a path inside the reference store or a "
                    "forbidden directory, or a read of a gen-root file this "
                    "build did not write",
            "refusals": refusals + gen_refusals}
        emit(0, detail, dict(sources, runner={"scene": RUNNER_SCENE,
                                              "godot": GODOT}), horizon)
        return EXIT_AUDIT_REFUSED
    if tape_detail is not None:
        # the tape audit on the runner side: the opened tape is the audited copy (same bytes), and the runner
        # reported its consumed / unused / exhausted entries
        log_doc = json.load(open(run["log"]))
        opened_tapes = [e for e in entries if str(e.get("path", "")) == tape_path]
        tape_detail["opened_by_runner"] = len(opened_tapes)
        tape_detail["md5_after_run"] = md5_file(tape_path)
        tape_detail["report"] = log_doc.get("tape")
        tape_detail["title_log"] = title_log_header(os.path.join(run_dir, "title.jsonl"))
        if tape_detail["md5_after_run"] != tape_detail["md5"] or not opened_tapes:
            detail["refused"] = {"rule": "the tape the runner opened is not the audited tape",
                                 "tape": tape_detail}
            emit(0, detail, dict(sources, runner={"scene": RUNNER_SCENE, "godot": GODOT}), horizon)
            return EXIT_AUDIT_REFUSED

    detail.update(score_stream(run["raw"], rows, horizon, store))
    value = detail.pop("value")
    detail["reference"] = reference_detail(store, meta, rows_md5)
    detail["runner_wall_s"] = run["wall_s"]
    detail["demo"] = demo_census(run["log"])
    print("measure: diagnostics runner_wall_s=%s demo=%s" % (run["wall_s"], json.dumps(detail["demo"],
          sort_keys=True)), file=sys.stderr)
    detail["engine"] = engine_stop(run_dir)
    print("measure: engine stop: %s (last picture %s; pad rows %s, NMIs that read a button %s)" % (
        detail["engine"]["stop"] or "none", (detail["demo"] or {}).get("last_picture"),
        detail["engine"].get("pad", {}).get("rows"), detail["engine"].get("pad", {}).get("nmis_read_nonzero")),
        file=sys.stderr)
    emit(value, detail,
         dict(sources, runner={"scene": RUNNER_SCENE, "godot": GODOT}),
         horizon, stop=detail["engine"]["stop"])
    if detail["truncated"]:
        return EXIT_TRUNCATED
    return EXIT_OK


def cmd_score(args):
    horizon = args.frames
    sources = {"measure": "native/poweron/measure.py", "raw": args.raw}
    try:
        store = resolve_store(args)
        rows, meta, rows_md5 = load_store(store)
    except Refusal as exc:
        emit(0, {"horizon": horizon, "reason": str(exc),
                 "store_refused": True},
             dict(sources, oracle=os.environ.get("BSNES_ORACLE") or ORACLE_DEFAULT),
             horizon)
        return EXIT_NO_STORE
    sources = dict(sources, store=store)
    if horizon > len(rows):
        emit(0, {"horizon": horizon, "reason": "reference has only %d rows"
                 % len(rows), "store_refused": True}, sources, horizon)
        return EXIT_NO_STORE
    if not os.path.isfile(args.raw):
        emit(0, {"horizon": horizon, "reason": "raw stream missing: %s"
                 % args.raw}, sources, horizon)
        return EXIT_RUNNER_FAILED

    try:
        entries, _segments = audit_entries(args.open_log)
    except Refusal as exc:
        emit(0, {"horizon": horizon, "reason": str(exc)}, sources, horizon)
        return EXIT_RUNNER_FAILED
    refusals = audit_refusals(entries, store)
    detail = {"horizon": horizon,
              "open_audit": {"count": len(entries), "refusals": refusals,
                             "log": args.open_log or None,
                             "note": "score path: no runner open log"
                             if not args.open_log else None}}
    if refusals:
        detail["refused"] = {"rule": "open log lists a path inside the "
                            "reference store or a forbidden directory",
                             "refusals": refusals}
        emit(0, detail, sources, horizon)
        return EXIT_AUDIT_REFUSED

    detail.update(score_stream(args.raw, rows, horizon, store))
    value = detail.pop("value")
    detail["reference"] = reference_detail(store, meta, rows_md5)
    detail["runner_wall_s"] = None
    detail["segments"] = []
    emit(value, detail, sources, horizon)
    if detail["truncated"]:
        return EXIT_TRUNCATED
    return EXIT_OK


def build_parser():
    """the measure's argparse (factored for the tape-default tests)."""
    ap = argparse.ArgumentParser(prog="measure.py")
    ap.add_argument("--json", action="store_true",
                    help="output is the one JSON line (always the case)")
    ap.add_argument("--frames", type=int, default=DEFAULT_HORIZON)
    ap.add_argument("--store", default=None)
    ap.add_argument("--re-pin", default=None)
    tape = ap.add_mutually_exclusive_group()
    tape.add_argument("--tape", nargs="?", const="auto", default=None, metavar="FILE",
                      help="feed the runner the input tape (port-016) from FILE; "
                           "without FILE, and by DEFAULT (no tape flag at all), "
                           "the store's tape-v2.json (recorded from one oracle "
                           "session when absent); audited before the build, "
                           "refusal = value 0, exit 4")
    tape.add_argument("--no-tape", action="store_true",
                      help="the opt-out: the untaped run, no input tape")
    ap.add_argument("--clock", choices=("tape", "hybrid", "native"), default="tape",
                    help="port-091: the chain's clock: tape (default, the tape's chain timing, unchanged), hybrid "
                         "(frame waits by rule + the policy input clock_check.py prep built from this tape), native "
                         "(the rule + the native policy, no timing input)")
    ap.add_argument("--policy", default=None,
                    help="port-091: the hybrid's policy input (default: ~/.local/share/evermore/clock-policy/"
                         "<tape md5>.json, clock_check.py prep's default output)")
    ap.add_argument("--clock-out", default=None,
                    help="port-091: write the timing the clock produced (chain-timing/3 + boot timing) here")
    ap.add_argument("--pad-input", choices=("tape", "scripted"), default="tape",
                    help="port-101: tape (default, unchanged: the engine reads the tape's pad rows) or scripted (the "
                         "check mode: the tape's joypad column played through real Godot InputEvents, the engine "
                         "reading the word the InputMap actions give; the tape clock as before)")
    ap.add_argument("--pad-device", choices=("key", "joy", "mixed"), default="key",
                    help="port-101: the scripted pad's event device (keyboard keys, joypad buttons, or both)")
    ap.add_argument("--no-build", action="store_true",
                    help="skip the native resource build step (the runner "
                         "still gets the resolved gen root; set "
                         "NATIVE_GEN_DIR to point it elsewhere)")
    return ap


def clock_plan(args, tape_raw):
    """port-091: the runner environment of a non-tape clock ({} for the default tape clock: unchanged) and its
    detail; a hybrid needs a poweron-tape/3 tape with chain and boot timing and the policy input built from it"""
    ck = getattr(args, "clock", "tape") or "tape"
    out = getattr(args, "clock_out", None)
    if ck == "tape":
        return ({"POWERON_CLOCK_OUT": os.path.abspath(out)} if out else {}), {"clock": "tape"}
    env = {"POWERON_CLOCK": ck}
    det = {"clock": ck}
    if out:
        env["POWERON_CLOCK_OUT"] = os.path.abspath(out)
        det["clock_out"] = env["POWERON_CLOCK_OUT"]
    if ck == "hybrid":
        if tape_raw is None:
            det["refused"] = "clock hybrid: no tape (the policy input is built from a poweron-tape/3 tape)"
            return env, det
        try:
            doc = json.loads(tape_raw)
        except ValueError:
            doc = {}
        if doc.get("schema") != "poweron-tape/3":
            det["refused"] = "clock hybrid: tape schema %s is not poweron-tape/3 (no chain timing to build a policy " \
                             "input from)" % doc.get("schema")
            return env, det
        if not doc.get("boot_timing"):
            det["refused"] = "clock hybrid: the tape carries no boot timing"
            return env, det
        tmd5 = hashlib.md5(tape_raw).hexdigest()
        pol = os.path.abspath(os.path.expanduser(getattr(args, "policy", None) or os.path.join(
            os.path.expanduser("~/.local/share/evermore/clock-policy"), tmd5 + ".json")))
        det.update({"policy": pol, "tape_md5": tmd5})
        if not os.path.isfile(pol):
            det["refused"] = "clock hybrid: no policy input %s (run native/checks/clock_check.py prep --tape <tape>)" % pol
            return env, det
        pj = json.load(open(pol))
        if pj.get("schema") != "clock-policy/1" or pj.get("tape_md5") != tmd5:
            det["refused"] = "clock hybrid: policy input %s is not this tape's (schema %s, tape md5 %s, this tape %s)" % (
                pol, pj.get("schema"), pj.get("tape_md5"), tmd5)
            return env, det
        det["policy_md5"] = hashlib.md5(open(pol, "rb").read()).hexdigest()
        det["policy_fields"] = sorted(pj.keys())
        env["POWERON_CLOCK_POLICY"] = pol
    return env, det


def pad_plan(args):
    """port-101: the runner environment of the scripted pad ({} for the default tape pad: unchanged) and its detail"""
    if getattr(args, "pad_input", "tape") != "scripted":
        return {}, None
    dev = getattr(args, "pad_device", "key") or "key"
    return ({"POWERON_PAD": "scripted", "POWERON_PAD_DEVICE": dev},
            {"pad_input": "scripted", "device": dev})


def tape_plan(args):
    """(taped, tape FILE or None) — which input runs: no tape flag = the store
    tape (the default, Timo's title-scoring ruling, goals.yaml decision
    t_5d0f38b3), a bare --tape = the same, --tape FILE = that file,
    --no-tape = the untaped run."""
    if getattr(args, "no_tape", False):
        return False, None
    return True, (args.tape if args.tape not in (None, "auto") else None)


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if argv and argv[0] == "score":
        argv = argv[1:]
        ap = argparse.ArgumentParser(prog="measure.py score")
        ap.add_argument("--raw", required=True)
        ap.add_argument("--frames", type=int, default=DEFAULT_HORIZON)
        ap.add_argument("--store", default=None)
        ap.add_argument("--open-log", default=None)
        ap.add_argument("--re-pin", default=None)
        return cmd_score(ap.parse_args(argv))
    return cmd_measure(build_parser().parse_args(argv))


if __name__ == "__main__":
    sys.exit(main())
