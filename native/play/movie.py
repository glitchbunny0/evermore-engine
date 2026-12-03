#!/usr/bin/env python3
"""native/play/movie.py — the port's run as a movie: its picture and the live chip's sound, recorded by Godot's movie
writer and checked sample for sample (missions port-090, port-093 and port-094, charter G2 milestone 4).

    movie.py --capture DIR [--ipl FILE] [--out DIR] [--frames N] [--fps {50,60}] [--no-prefill]
             [--test-change I] [--test-drop I] [--test-skip F] [--test-zero] [--drop-pngs]

DIR is a chip capture (audio/chipref/chipref.sh capture), the same input native/audio/audible.py takes. The tool

1. refuses before any run (`REFUSED <reason>`, exit 2) when the capture is missing or malformed (also when it has no
   samples.bin.idx: the prefill rule needs the capture's own comparison points), the IPL is missing or malformed, the
   extension is not built (native/audio/bin/, audio/godot-host/build.sh) or built without the sample tap, or godot /
   xvfb-run are missing (audible.py's checks for the first three);
2. writes the positions-only schedule (audible.py's write_schedule) and a private movie project under --out:
   native/project.godot plus `[audio] driver/mix_rate` and `[editor] movie_writer/mix_rate` = the mode's rate (32000;
   31947 under --fps 60), every other entry of native/ a symlink (the repo is never written);
3. runs the port's measure run, native/poweron/measure.py --json --frames N (its build, tape, open audit and frame
   scoring as they are), with ONE change: its runner is the play scene (native/play/play.tscn, which hosts the
   unchanged runner poweron.tscn) under `xvfb-run -d godot --rendering-driver opengl3 --write-movie <out>/movie/f.png
   --fixed-fps 50` (the PAL game's own rate: soe-G runs 50.007 frames per second, one game frame per 50 fps movie
   frame, 32000/50 = 640 samples mixed per movie frame, no writer warning), the feeder on (NATIVE_AUDIO_*, as
   audible.py sets it), the sample tap armed with its raw dump (NATIVE_AUDIO_TAP, NATIVE_AUDIO_TAP_DUMP), the play
   scene's knobs set for the mode: the generator at 32000 Hz (31947 under --fps 60) and the prefill = the capture's
   first two comparison points' sample count (1 under --no-prefill; the diagnostics of the card) — and, since
   port-094, the frame advance on: the play scene hands every game frame k to the feeder
   (NATIVE_AUDIO_STEP_LOG names the step log), asking the chip to reach that frame's point; immediate deliveries
   can still advance it further, which the in-step diagnostic a3 below detects (a3 never blocks the exit code:
   port-097);
4. judges
   a1  the sound in the run: the feeder's point records (md5 = the one it printed) judged by
       audio/chipref/chipref_compare.py against the capture, printed as audible.py prints it
           audible frames=<n> equal_prefix=<n> first_diff_frame=<f|none> delivered=<d> recorded=<r> extra=<e> missing=<m> stopped=<frame|none>
       plus `movie a1 ... same_process=<True|False>` (the feeder's and the play scene's process ids are equal: the
       chip that was judged is the chip that fed the movie); PASS only when audible.py would exit 0 and the ids match;
   a2  LOSSLESS delivery (port-093): the movie's wav (round(v / 65536) per channel) against the tap's raw dump after
       the leading silence S = 512 * ceil(PER_FRAME * D / 512) + LEAD, where D is the movie frame playback started on
       (the play scene prints it), PER_FRAME = mix_rate // fps (640 at 50 fps) and LEAD the generator's start latency
       (194: the law the receipts' calibration measured at this mode, exact at every start frame it tried). PASS only
       when ALL of
           - the law's S equals first-nonzero(wav) - first-nonzero(tap) (both printed; a disagreement fails),
           - the wav's first S samples are zero,
           - every wav sample from S on equals the tap sample of the same index, over the WHOLE tap (compared = the
             tap's total: every sample the chip made in the run; tap_missing 0; first_mismatch none),
           - after the compared span the wav holds only zero samples (tail_nonzero 0)
       hold. A mismatch prints the first tap index that differs and the run of equal tap samples it closes (a sample
       dropped anywhere in that run shows there).
   a3  IN STEP (port-094): the feeder's step log (one row `m <frame> <made> <unhanded>` per game frame the play scene
       hands to the movie) against the capture's samples.bin.idx: for every k in 1..frames,
           idx(k) <= made(k) <= idx(k + capacity + 1)
       with idx the capture's row for point k and capacity the pipe's own capacity field of this run's measure detail
       (the runner may be one record into producing the next). Every frame's row is written to judge.a3.txt; a
       violation names its side (made below idx(k): the engine had not delivered the write that lands before point k;
       made above idx(k + capacity + 1): a delivery ran the chip past the frames the runner may be ahead).
       A DIAGNOSTIC since port-097: judged and printed every run (the result line's a3_diag and judge.a3.txt); it
       never moves the exit code.
   The drain behind a2: the play scene intercepts the runner's own quit (it takes the runner node out of the tree
   inside run_finished, so the runner's get_tree().quit(0) aborts on the null tree — exactly one expected SCRIPT
   ERROR, whitelisted below and cross-checked against the scene's quit_intercepted) and keeps the movie running, the
   last picture repeating, until the tap is empty and the generator has played out; only then the wav is final.
   exit 0 when a1 and a2 pass and the run has no script error; 1 when a1 or a2 fails, or the run or a judge fails
   (the failing clause prints its `FAILED ...` line). a3 is the in-step diagnostic (port-097): judged and printed
   every run, it never moves the exit code.
5. prints diagnostics (never blocking): sync at game frames 500, 2587, 4000 and 6581 (samples made by the chip
   against samples taken by the movie since playback started, and the offset in milliseconds), the largest lead
   made(k) - idx(k) in frames, the underrun count (the generator's skips: silence inserted after the prefill), the
   drain length, the first game frame with chip samples, the movie's pictures against the reference store's frames
   (RGB555 md5, as measure.py scores them) and against the run's own read-back frames, the measure's frame value of
   this same run, samples per game frame, generator skips, the generator's fill and the tap backlog at the end, the
   sound's lag behind the picture, wall times.

Modes (each non-default mode prints `movie diag ...` first): --fps 60 is port-090's NTSC assumption (31947 Hz, 532
samples per movie frame, the picture 1.2x too fast: does a2 still hold with the drain?); --no-prefill starts
playback at the first pending sample (S230: the stream underruns without a prefill once the chip runs from frame 1 —
today the first samples arrive as one burst, so both diagnostics are expected to hold until ONE-RUN lands). Test
switches (off unless named; each run that uses one prints `movie test-switch` first; negative controls only):
--test-change I (the feeder delivers engine byte I with its low bit flipped: audible.py's switch), --test-drop I (tap
sample I is never pushed into the generator), --test-skip F (the feeder skips the frame advance on game frame F:
fails a3 at that frame), --test-zero (the generator is fed zeros). The tap's dump keeps every
sample under every switch.

Everything goes to --out (default: a new directory under $TMPDIR): schedule.txt, ipl.rom, points.bin, feeder.txt,
step.txt, play.txt, play-rows.csv, tap.raw, tap.idx, movie/ (f*.png, f.wav), measure.json/.err, godot.out/.err,
judge.*, project/. The capture, the movie and the tap are cartridge-derived: keep them outside every repo (C1). The
runner's raw frame stream is deleted after the diagnostics; --drop-pngs deletes the PNG frames after the diagnostics
too.
"""
import argparse
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
import time
import wave

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
NATIVE = os.path.join(REPO, "native")
sys.path.insert(0, os.path.join(NATIVE, "audio"))
import audible  # noqa: E402  (native/audio/audible.py: capture, IPL and library checks, schedule, judge paths)

MEASURE = os.path.join(NATIVE, "poweron", "measure.py")
SCENE = "res://play/play.tscn"
GODOT = os.path.expanduser("~/.local/bin/godot")
# the modes: fps -> (mix rate, samples per movie frame, the generator's start latency in samples)
#   50: the PAL game's own rate (this card); LEAD calibrated by scripts/calib/ at 32000/640 (receipts/calib-r1.txt)
#   60: port-090's NTSC assumption (a diagnostic mode; its law is port-090's calibrated 194 at 31947/532)
MODES = {50: {"rate": 32000, "lead": 194}, 60: {"rate": 31947, "lead": 194}}
FPS = 50
CHUNK = 512                          # the audio server's mix chunk
GEN_CAPACITY = 16384                 # AudioStreamGenerator room at 32000 Hz x 0.5 s (next power of two)
FRAMES = 6581
SYNC_FRAMES = (500, 2587, 4000, 6581)  # the card's sync diagnostics (game frames)
TAP_MARK = b"tap_push"
QUIT_ABORT = "Cannot call method 'quit' on a null value."   # the intercepted quit's expected abort text
QUIT_WHERE = "res://poweron/poweron.gd"                      # ... at the runner's own quit line
EXIT_OK, EXIT_DIFF, EXIT_REFUSED = 0, 1, 2
RUN_TIMEOUT = 2700


def mode_fps():
    return FPS


def per_frame():
    return MODES[FPS]["rate"] // FPS  # the movie writer mixes mix_rate // fps samples per frame (integer division)


def lead():
    return MODES[FPS]["lead"]


def leading_silence_law(drawn, per=None, latency=None):
    """the wav index of the generator's first sample when playback starts on movie frame `drawn`"""
    p = per_frame() if per is None else per
    l = lead() if latency is None else latency
    return CHUNK * -(-p * drawn // CHUNK) + l


# ------------------------------------------------------------------ the measure host (inner process)
def measure_host(cfg_path):
    """measure.py's own run, its runner replaced by the play scene in movie mode (stdout = measure's JSON)"""
    cfg = json.load(open(cfg_path))
    sys.path.insert(0, os.path.join(NATIVE, "poweron"))
    import measure

    def movie_runner(horizon, run_dir, gen_dir, tape_path=None, extra_env=None):
        out_path = os.path.join(run_dir, "frames.raw")
        log_path = os.path.join(run_dir, "openlog.json")
        env = dict(os.environ)
        env["POWERON_ROM"] = measure.gated_rom_path()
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
        cmd = [cfg["xvfb"], "-d", cfg["godot"], "--path", cfg["project"], SCENE, "--rendering-driver", "opengl3",
               "--write-movie", cfg["movie"], "--fixed-fps", str(cfg["fps"])]
        with open(cfg["cmd_log"], "w") as fh:
            fh.write(" ".join(cmd) + "\n")
        started = time.time()
        try:
            proc = subprocess.run(cmd, capture_output=True, text=True, timeout=RUN_TIMEOUT, cwd=REPO, env=env,
                                  stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired:
            return {"rc": None, "wall_s": round(time.time() - started, 1), "raw": out_path, "log": log_path,
                    "stdout": "", "stderr": "runner timeout"}
        with open(cfg["godot_out"], "w") as fh:
            fh.write(proc.stdout)
        with open(cfg["godot_err"], "w") as fh:
            fh.write(proc.stderr)
        return {"rc": proc.returncode, "wall_s": round(time.time() - started, 1), "raw": out_path, "log": log_path,
                "stdout": proc.stdout.strip(), "stderr": proc.stderr.strip()[-400:]}

    measure.run_runner = movie_runner
    measure.RUNNER_SCENE = SCENE
    argv = ["--json", "--frames", str(cfg["frames"])]
    if cfg.get("tape"):
        argv += ["--tape", cfg["tape"]]
    return measure.main(argv)


# ------------------------------------------------------------------ the movie project
def make_project(dst, rate):
    """a private project: native/project.godot + the movie's mix rates; every other native/ entry a symlink"""
    src = os.path.join(NATIVE, "project.godot")
    text = open(src).read()
    for section in ("[audio]", "[editor]"):
        if section in text:
            raise audible.Refused("project: native/project.godot already has %s (the movie project adds it)" % section)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    with open(os.path.join(dst, "project.godot"), "w") as fh:
        fh.write(text.rstrip("\n") + "\n\n[audio]\n\ndriver/mix_rate=%d\n\n[editor]\n\nmovie_writer/mix_rate=%d\n"
                 % (rate, rate))
    linked = 0
    for name in sorted(os.listdir(NATIVE)):
        if name in ("project.godot", ".godot", ".gitignore"):
            continue
        os.symlink(os.path.join(NATIVE, name), os.path.join(dst, name))
        linked += 1
    return linked


# ------------------------------------------------------------------ judges
def read_fields(path):
    if not os.path.isfile(path):
        return None, None
    line = open(path).read().strip()
    return line, audible.summary_fields(line)


def judge_a1(args, out, feeder, play):
    """the sound in the run, as audible.py judges it, plus the same-process check"""
    line, fields = feeder
    if fields is None:
        print("FAILED a1: the feeder wrote no summary")
        return False
    print("movie feeder %s" % line)
    if fields.get("status") != "on":
        print("FAILED a1: sound off inside the run: %s" % fields.get("reason", "?").replace("_", " "))
        return False
    points_path = os.path.join(out, "points.bin")
    if not os.path.isfile(points_path) or audible.md5_file(points_path) != fields.get("points_md5"):
        print("FAILED a1: the point records on disk are not the ones the feeder wrote (md5)")
        return False
    jp = os.path.join(out, "judge")
    j = subprocess.run([sys.executable, "-B", audible.COMPARE, os.path.join(os.path.abspath(args.capture), "points.bin"),
                        points_path, "--table", jp + ".table", "--json", jp + ".json"], capture_output=True, text=True)
    with open(jp + ".txt", "w") as fh:
        fh.write(j.stdout)
    for jl in j.stdout.splitlines():
        print("audible judge %s" % jl)
    if j.returncode not in (0, 1):
        print("FAILED a1: judge rc %d" % j.returncode)
        return False
    jd = json.load(open(jp + ".json"))
    frames, prefix = int(jd["frames"]), int(jd["equal_prefix"])
    first = "none" if jd["first_diff"] is None else str(jd["first_diff"][0])
    delivered, recorded = int(fields["delivered"]), int(fields["recorded"])
    extra, missing, stopped = int(fields["extra"]), int(fields["missing"]), fields["stopped"]
    print("audible frames=%d equal_prefix=%d first_diff_frame=%s delivered=%d recorded=%d extra=%d missing=%d "
          "stopped=%s" % (frames, prefix, first, delivered, recorded, extra, missing, stopped))
    ok = (frames == args.frames and prefix == args.frames and delivered == recorded and extra == 0 and missing == 0
          and stopped == "none")
    pline, pf = play
    feeder_pid = fields.get("pid")
    play_pid = pf.get("pid") if pf else None
    same = feeder_pid is not None and feeder_pid == play_pid
    print("movie a1 audible_ok=%s feeder_pid=%s play_pid=%s same_process=%s result=%s"
          % (ok, feeder_pid, play_pid, same, "PASS" if ok and same else "FAIL"))
    return ok and same


def judge_a2(out, play, tap_path, wav_path):
    """the movie's wav against the tap's raw dump: LOSSLESS (the whole tap, sample for sample, after the silence"""
    import numpy as np
    pline, pf = play
    if pf is None:
        print("FAILED a2: the play scene wrote no summary")
        return False, {}
    print("movie play %s" % pline)
    if not os.path.isfile(wav_path):
        print("FAILED a2: the movie has no wav (%s)" % wav_path)
        return False, {}
    if not os.path.isfile(tap_path):
        print("FAILED a2: no tap dump (%s)" % tap_path)
        return False, {}
    w = wave.open(wav_path)
    ch, width, rate, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
    raw = w.readframes(n)
    w.close()
    if ch != 2 or width != 4:
        print("FAILED a2: the wav is %d channels x %d bytes, not stereo 32-bit" % (ch, width))
        return False, {}
    wav = np.frombuffer(raw, dtype="<i4").reshape(-1, 2).astype(np.int64)
    v = np.rint(wav / 65536.0).astype(np.int64)
    inexact = int(np.count_nonzero(wav != v * 65536))
    tap = np.fromfile(tap_path, dtype="<i2").reshape(-1, 2).astype(np.int64)
    info = {"wav_samples": n, "wav_rate": rate, "tap_samples": len(tap), "wav_md5": audible.md5_file(wav_path),
            "tap_md5": audible.md5_file(tap_path)}
    print("movie wav samples=%d rate=%d channels=%d width=%d md5=%s inexact=%d tap_samples=%d tap_md5=%s"
          % (n, rate, ch, width, info["wav_md5"], inexact, len(tap), info["tap_md5"]))
    if pf.get("status") != "playing":
        print("movie a2 result=FAIL reason=playback_never_started (play status %s)" % pf.get("status"))
        return False, info
    drawn = int(pf["play_drawn"])
    p, l = per_frame(), lead()
    s = leading_silence_law(drawn)
    # the cross-check the card pins: the law's S must equal first-nonzero(wav) - first-nonzero(tap)
    wnz = np.nonzero(np.any(v != 0, axis=1))[0]
    tnz = np.nonzero(np.any(tap != 0, axis=1))[0]
    s_obs = int(wnz[0] - tnz[0]) if len(wnz) and len(tnz) else None
    agree = s_obs is not None and s_obs == s
    info.update({"leading_silence": s, "play_drawn": drawn, "leading_silence_by_first_nonzero": s_obs,
                 "law_vs_first_nonzero": "agree" if agree else "DISAGREE"})
    print("movie a2 leading_silence=%d play_drawn=%d law=%d*ceil(%d*%d/%d)+%d leading_silence_by_first_nonzero=%s "
          "law_vs_first_nonzero=%s" % (s, drawn, CHUNK, p, drawn, CHUNK, l, s_obs,
                                       "agree" if agree else "DISAGREE"))
    if not agree:
        print("movie a2 result=FAIL reason=leading_silence_law_disagrees_with_first_nonzero")
        return False, info
    if s > n:
        print("movie a2 leading_silence=%d wav_samples=%d result=FAIL reason=wav_shorter_than_its_silence" % (s, n))
        return False, info
    lead_nonzero = int(np.count_nonzero(np.any(v[:s] != 0, axis=1)))
    body = n - s
    have = min(body, len(tap))
    tail = body - have
    tail_nonzero = int(np.count_nonzero(np.any(v[s + have:] != 0, axis=1))) if tail > 0 else 0
    diff = np.nonzero(np.any(v[s:s + have] != tap[:have], axis=1))[0]
    first = int(diff[0]) if len(diff) else None
    missing = len(tap) - have
    info.update({"compared": have, "tap_missing": missing, "first_mismatch": first, "lead_nonzero": lead_nonzero,
                 "tail_samples": tail, "tail_nonzero": tail_nonzero})
    if first is not None:
        k = first
        r0 = k
        while r0 > 0 and np.array_equal(tap[r0 - 1], tap[k]):
            r0 -= 1
        shifted = bool(k + 1 < len(tap) and have - k > 1 and
                       np.array_equal(v[s + k:s + have - 1], tap[k + 1:have]))
        info.update({"equal_run_from": r0, "shifted_by_one_after": shifted, "mismatches": int(len(diff))})
        print("movie a2 first_mismatch_tap_index=%d equal_run_from=%d (a tap sample dropped anywhere in %d..%d shows "
              "here) wav=%d,%d tap=%d,%d mismatches=%d wav_equals_tap_shifted_by_one_from_there=%s"
              % (k, r0, r0, k, v[s + k][0], v[s + k][1], tap[k][0], tap[k][1], len(diff), shifted))
    ok = lead_nonzero == 0 and first is None and missing == 0 and tail_nonzero == 0 and have > 0
    print("movie a2 wav_samples=%d leading_silence=%d compared=%d tap_samples=%d tap_missing=%d first_mismatch=%s "
          "tail_samples=%d tail_nonzero=%d result=%s"
          % (n, s, have, len(tap), missing, "none" if first is None else first, tail, tail_nonzero,
             "PASS" if ok else "FAIL"))
    return ok, info


# ------------------------------------------------------------------ diagnostics
def read_step(path):
    """rows `m <frame> <made> <unhanded>` -> {frame: (made, unhanded_boundary)}"""
    rows = {}
    if not os.path.isfile(path):
        return rows
    with open(path) as fh:
        for line in fh:
            t = line.split()
            if len(t) == 4 and t[0] == "m":
                rows[int(t[1])] = (int(t[2]), int(t[3]))
    return rows


def frame_equiv(idx, value):
    """the frame position of `value` samples on the capture's index curve (interpolated)"""
    import bisect
    vals = [v for _f, v in idx]
    i = bisect.bisect_left(vals, value)
    if i <= 0:
        return 0.0
    if i >= len(vals):
        return float(idx[-1][0])
    f0, v0 = idx[i - 1]
    f1, v1 = idx[i]
    return f0 + (f1 - f0) * (value - v0) / max(1, v1 - v0)


def judge_a3(args, out, step_path, ref_idx_path, points, mdoc, info):
    """a3 IN STEP (port-094): the feeder's step log against the capture's index, per frame"""
    idx = read_index(ref_idx_path)
    idict = dict(idx)
    last_frame = idx[-1][0] if idx else -1
    rows = read_step(step_path)
    demo = (mdoc.get("detail", {}) or {}).get("demo", {}) if isinstance(mdoc, dict) else {}
    pipe = demo.get("pipe") or {}
    cap = pipe.get("capacity")
    pdict = dict(points)
    table_path = os.path.join(out, "judge.a3.txt")
    if cap is None:
        print("movie a3 step_rows=%d capacity=missing (the run's measure detail has no demo.pipe.capacity) "
              "result=FAIL" % len(rows))
        with open(table_path, "w") as fh:
            fh.write("k made idx_lo idx_hi ok cause unhanded lead_frames\n")
        return False, {"rows": len(rows), "violations": None}
    below, above, missing = [], [], []
    lead_max, lead_at = -1.0, None
    with open(table_path, "w") as fh:
        fh.write("k made idx_lo idx_hi ok cause unhanded lead_frames\n")
        for k in range(1, args.frames + 1):
            lo = idict.get(k)
            hi = idict.get(min(k + cap + 1, last_frame))
            row = rows.get(k)
            if row is None or lo is None or hi is None:
                missing.append(k)
                fh.write("%d - - - FAIL row_missing - -\n" % k)
                continue
            made, unhanded = row
            lead = frame_equiv(idx, made) - k if made >= 0 else None
            if lead is not None and lead > lead_max:
                lead_max, lead_at = lead, k
            if made < lo:
                # the chip could not reach point k: the log names the first write the engine had not delivered
                cause = ("engine_had_not_delivered" if unhanded >= 0 and unhanded < pdict.get(k, 1 << 60)
                         else "behind")
                below.append(k)
                ok = False
            elif made > hi:
                cause = "delivery_ran_ahead"
                above.append(k)
                ok = False
            else:
                cause = "ok"
                ok = True
            fh.write("%d %d %d %d %s %s %d %s\n" % (k, made, lo, hi, "ok" if ok else "FAIL", cause, unhanded,
                                                    "-" if lead is None else "%.2f" % lead))

    def windows(ks):
        outw = []
        for k in ks:
            if outw and k == outw[-1][1] + 1:
                outw[-1][1] = k
            else:
                outw.append([k, k])
        return outw

    bw, aw = windows(below), windows(above)
    violations = len(below) + len(above) + len(missing)
    print("movie a3 rows=%d frames=%d capacity=%s (demo.pipe.capacity) violations=%d below=%d above=%d "
          "row_missing=%d largest_lead_frames=%.2f at_frame=%s table=%s"
          % (len(rows), args.frames, cap, violations, len(below), len(above), len(missing), lead_max, lead_at,
             table_path))
    for name, ws in (("below", bw), ("above", aw)):
        for a, b in ws[:6]:
            k = a
            row = rows.get(k, (-1, -1))
            print("movie a3 first %s k=%d..%d (%d frames): made=%s idx(k)=%s idx(k+%d)=%s unhanded=%s"
                  % (name, a, b, b - a + 1, row[0], idict.get(k), cap + 1,
                     idict.get(min(k + cap + 1, last_frame)), row[1]))
        if len(ws) > 6:
            print("movie a3 %s: %d more windows (see %s)" % (name, len(ws) - 6, table_path))
    ok = violations == 0
    info.update({"a3_rows": len(rows), "a3_below": len(below), "a3_above": len(above),
                 "a3_missing": len(missing), "a3_capacity": cap, "largest_lead_frames": lead_max})
    print("movie a3 result=%s" % ("PASS" if ok else "FAIL"))
    return ok, info


def script_error_counts(out_path, err_path, intercepted):
    """SCRIPT ERROR lines split into the one expected quit abort (the play scene's drain intercept) and the rest"""
    lines = []
    for p in (out_path, err_path):
        if os.path.isfile(p):
            lines += open(p, errors="replace").read().splitlines()
    expected, unexpected = 0, []
    for i, line in enumerate(lines):
        if not line.startswith("SCRIPT ERROR"):
            continue
        where = next((lines[j] for j in range(i + 1, min(i + 4, len(lines))) if " at: " in lines[j]), "")
        if QUIT_ABORT in line and QUIT_WHERE in where:
            expected += 1
        else:
            unexpected.append(line.strip())
    if not intercepted and expected:
        unexpected += ["(unexpected quit abort: the scene did not intercept)"]
        expected = 0
    return expected, unexpected


def picture_diag(out, movie_dir, raw_path, frames, measure_mod):
    """movie PNG k (game frame k+1) against the reference store's frame and the run's own read-back frame"""
    import numpy as np
    from PIL import Image
    pngs = sorted(f for f in os.listdir(movie_dir) if f.endswith(".png"))
    try:
        store = measure_mod.resolve_store(argparse.Namespace(store=None))
        rows, _meta, _rmd5 = measure_mod.load_store(store)
    except Exception as exc:  # a diagnostic: name it and go on
        print("movie pictures reference_store=unavailable (%s)" % exc)
        rows = None
    fb = measure_mod.FRAME_BYTES
    raw_md5 = []
    if os.path.isfile(raw_path):
        with open(raw_path, "rb") as fh:
            while True:
                chunk = fh.read(fb)
                if len(chunk) < fb:
                    break
                raw_md5.append(measure_mod.md5_bytes(measure_mod.port_words(chunk).astype("<u2").tobytes()))
    png_md5 = []
    size_bad = 0
    for name in pngs:
        im = Image.open(os.path.join(movie_dir, name)).convert("RGBA")
        if im.size != (256, 224):
            size_bad += 1
            png_md5.append(None)
            continue
        png_md5.append(measure_mod.md5_bytes(measure_mod.port_words(im.tobytes()).astype("<u2").tobytes()))
    judged = min(frames, len(png_md5))
    eq_ref = first_ref = None
    if rows is not None:
        eq_ref = sum(1 for k in range(judged) if png_md5[k] is not None and png_md5[k] == rows.get(k + 1))
        first_ref = next((k for k in range(judged) if png_md5[k] != rows.get(k + 1)), None)
    eq_raw = {}
    for d in (-1, 0, 1):
        eq_raw[d] = sum(1 for k in range(judged) if 0 <= k + d < len(raw_md5) and png_md5[k] == raw_md5[k + d])
    first_raw = next((k for k in range(judged) if k >= len(raw_md5) or png_md5[k] != raw_md5[k]), None)
    raw_ref = None
    if rows is not None and raw_md5:
        raw_ref = sum(1 for k in range(min(frames, len(raw_md5))) if raw_md5[k] == rows.get(k + 1))
    print("movie pictures pngs=%d judged=%d wrong_size=%d equal_to_reference=%s first_not_equal_png=%s "
          "(game frame %s)" % (len(pngs), judged, size_bad, eq_ref, first_ref,
                               None if first_ref is None else first_ref + 1))
    print("movie pictures raw_frames=%d raw_equal_to_reference=%s png_equal_to_raw_same_frame=%d "
          "png_equal_to_raw_frame_before=%d png_equal_to_raw_frame_after=%d first_png_not_equal_raw=%s"
          % (len(raw_md5), raw_ref, eq_raw[0], eq_raw[-1], eq_raw[1], first_raw))
    if len(pngs) > frames:
        last = png_md5[frames - 1] if frames - 1 < len(png_md5) else None
        rest = [png_md5[k] for k in range(frames, len(png_md5))]
        eq_last = sum(1 for m in rest if m == last)
        first_bad = next((k for k, m in zip(range(frames, len(png_md5)), rest) if m != last), None)
        print("movie pictures extra_pngs=%d (drain + the frame the movie writer adds after the quit; the last picture "
              "repeats) equal_to_last=%d first_not_equal_png=%s" % (len(rest), eq_last, first_bad))
    return {"pngs": len(pngs), "equal_to_reference": eq_ref, "first_not_equal": first_ref,
            "png_equal_raw": eq_raw[0]}


def read_rows(path):
    """the play scene's CSV rows -> [[frame, drawn, tap_total, pending, pushed, room, skips]]"""
    rows = []
    if not os.path.isfile(path):
        return rows
    with open(path) as fh:
        next(fh)
        for line in fh:
            t = [int(x) for x in line.strip().split(",")]
            rows.append(t)
    return rows


def rows_diag(rows_path, info, play_fields):
    """samples per game frame, skips, the generator's fill and the backlog at the end, the lag"""
    rows = read_rows(rows_path)
    if not rows:
        print("movie samples rows=missing")
        return
    game = [r for r in rows if r[0] >= 0]
    drain = [r for r in rows if r[0] < 0]
    totals = [r[2] for r in game]
    growth = [b - a for a, b in zip(totals, totals[1:])]
    live = [r for r in game if r[5] >= 0]
    first_tap = next((r[0] for r in game if r[2] > 0), None)
    cap = int(play_fields.get("generator_capacity", GEN_CAPACITY))
    print("movie samples game_frames=%d first_frame_with_tap_samples=%s tap_growth_per_frame_min=%s "
          "tap_growth_per_frame_max=%s frames_with_zero_growth=%d" % (
              len(game), first_tap, min(growth) if growth else None, max(growth) if growth else None,
              sum(1 for g in growth if g == 0)))
    print("movie samples underrun_after_prefill=%s (silence inserted would break a2's sample-for-sample equality: "
          "%s; the generator's own skip counter says %s)"
          % ("0" if (info.get("first_mismatch") is None and info.get("tap_missing") == 0) else "unknown",
             "a2 holds the whole tap" if info.get("first_mismatch") is None else "a2 failed",
             play_fields.get("skips")))
    if live:
        pushed = [r[4] for r in live[1:]]
        print("movie samples playback_frames=%d first_push_frame=%d first_push=%d pushed_per_frame_min=%s "
              "pushed_per_frame_max=%s skips_end=%d generator_room_end=%d generator_capacity=%d generator_fill_end=%d "
              "tap_backlog_end=%d" % (len(live), live[0][0], live[0][4], min(pushed) if pushed else None,
              max(pushed) if pushed else None, live[-1][6], live[-1][5], cap, cap - live[-1][5],
              int(play_fields.get("pending_end", -1))))
    if drain:
        print("movie samples drain_rows=%d drain_pushed=%s tap_backlog_drain_start=%d"
              % (len(drain), play_fields.get("drain_pushed"), drain[0][3]))


def sync_diag(rows_path, play_fields, info):
    """the card's sync diagnostic: samples made by the chip against samples taken by the movie, at named game frames"""
    rows = read_rows(rows_path)
    if not rows:
        print("movie sync rows=missing")
        return
    game = [r for r in rows if r[0] >= 0]
    drawn0 = int(play_fields["play_drawn"]) if play_fields.get("play_drawn") not in (None, "-1") else None
    p = per_frame()
    made_taken = []
    for f in SYNC_FRAMES:
        row = next((r for r in reversed(game) if r[0] <= f), None)
        if row is None:
            continue
        taken = max(0, p * (row[1] - drawn0)) if drawn0 is not None and row[1] >= drawn0 else 0
        made_taken.append((f, row[2], taken))
    print("movie sync per_game_frame=%s (made = the tap's total at that game frame, taken = %d per movie frame since "
          "play_drawn=%s; sync is not this card's claim)" % ("; ".join("frame %d: made=%d taken=%d made_minus_taken=%d "
              "(%+.0f ms)" % (f, m, t, m - t, (m - t) * 1000.0 / MODES[FPS]["rate"]) for f, m, t in made_taken), p,
              drawn0))
    if info.get("frames") and info.get("wav_samples") is not None and drawn0 is not None:
        n = info["wav_samples"]
        print("movie sync movie_frames_after_run=%d drain_steps=%s drain=%s wav_movie_frames=%.1f"
              % (max(0, len([r for r in rows if r[0] < 0])), play_fields.get("drain_steps"),
                 play_fields.get("drain"), n / p))


def read_index(path):
    """rows `s <frame> <samples>` -> [(frame, samples)]"""
    out = []
    with open(path) as fh:
        for line in fh:
            t = line.split()
            if len(t) == 3 and t[0] == "s":
                out.append((int(t[1]), int(t[2])))
    return out


def index_diag(path, ref_path, info):
    """the chip's samples per game frame (the tap's count at each comparison point), the original's per-point counts
    (the capture's samples.bin.idx), and where in the game the movie's sound is"""
    import bisect
    if not os.path.isfile(path):
        print("movie chip-frames index=missing")
        return
    idx = read_index(path)
    per = [b[1] - a[1] for a, b in zip(idx, idx[1:])]
    print("movie chip-frames points=%d samples_at_last_point=%d samples_per_game_frame_min=%s "
          "samples_per_game_frame_max=%s samples_per_game_frame_mean=%.3f index_md5=%s" % (
              len(idx), idx[-1][1] if idx else -1, min(per) if per else None, max(per) if per else None,
              (idx[-1][1] - idx[0][1]) / max(1, idx[-1][0] - idx[0][0]) if idx else 0.0, audible.md5_file(path)))
    if os.path.isfile(ref_path):
        ref = read_index(ref_path)
        print("movie chip-frames original_index_points=%d equal_to_original=%s" % (len(ref), ref == idx))
    s = info.get("leading_silence")
    if s is None or not idx:
        return
    n = info["wav_samples"]
    cum = [c for _f, c in idx]
    last = n - s - 1                                   # the tap index of the wav's last sample
    chip_last = idx[min(bisect.bisect_right(cum, last), len(idx) - 1)][0]
    print("movie sync leading_silence_movie_frames=%.1f wav_movie_frames=%.1f last_wav_sample_tap_index=%d "
          "chip_frame_of_last_wav_sample=%d (the movie's last frame shows game frame %d: the sound runs %d game frames "
          "behind the picture there)" % (s / per_frame(), n / per_frame(), last, chip_last, info.get("frames", FRAMES),
                                         info.get("frames", FRAMES) - chip_last))


# ------------------------------------------------------------------ the exit law (port-097)
def exit_code(a1, a2, a3, script_ok):
    """the exit law (port-097): a1 and a2 and a script-clean run decide; a3 (in step) is the result line's
    diagnostic and never moves the code. A failed run or judge shows here as a1 or a2 False or script_ok False."""
    return EXIT_OK if (a1 and a2 and script_ok) else EXIT_DIFF


def refused_exit(exc):
    """a refusal before any run: `REFUSED <reason>` and exit 2, unchanged by port-097"""
    print("REFUSED %s" % exc)
    return EXIT_REFUSED


# ------------------------------------------------------------------ main
def main(argv=None):
    global FPS
    argv = list(sys.argv[1:] if argv is None else argv)
    if argv[:1] == ["--measure-host"]:
        return measure_host(argv[1])
    ap = argparse.ArgumentParser(prog="movie.py", description=__doc__.split("\n")[0])
    ap.add_argument("--capture", required=True)
    ap.add_argument("--ipl", default=None)
    ap.add_argument("--tape", default=None,
                    help="feed this poweron tape to the engine's run (measure.py --tape; default: the reference "
                         "store's tape). A fresh capture only matches the engine when the tape comes from the SAME "
                         "oracle session (native/diag/heldout-sound/record.py records both)")
    ap.add_argument("--out", default=None)
    ap.add_argument("--frames", type=int, default=FRAMES)
    ap.add_argument("--fps", type=int, choices=sorted(MODES), default=FPS,
                    help="diagnostic mode: 50 (the PAL game's own rate, default) or 60 (port-090's NTSC assumption)")
    ap.add_argument("--no-prefill", action="store_true",
                    help="diagnostic mode: playback starts at the first pending sample (no prefill)")
    ap.add_argument("--test-change", type=int, default=None, help="test switch: the feeder delivers engine byte I changed")
    ap.add_argument("--test-drop", type=int, default=None, help="test switch: tap sample I is never pushed")
    ap.add_argument("--test-skip", type=int, default=None,
                    help="test switch: the feeder skips the frame advance on game frame F (fails a3 at F)")
    ap.add_argument("--test-zero", action="store_true", help="test switch: the generator is fed zeros")
    ap.add_argument("--drop-pngs", action="store_true", help="delete the PNG frames after the diagnostics")
    args = ap.parse_args(argv)
    FPS = args.fps
    rate = MODES[FPS]["rate"]
    t_start = time.time()

    out = os.path.abspath(args.out) if args.out else tempfile.mkdtemp(prefix="movie-", dir=os.environ.get("TMPDIR"))
    os.makedirs(out, exist_ok=True)
    xvfb = shutil.which("xvfb-run")
    try:
        writes, points = audible.read_capture(os.path.abspath(args.capture))
        idx_path = os.path.join(os.path.abspath(args.capture), "samples.bin.idx")
        if not os.path.isfile(idx_path):
            raise audible.Refused("capture: no samples.bin.idx (the prefill rule needs the capture's own comparison "
                                  "points)")
        prefill = read_index(idx_path)[2][1]           # the first two comparison points' count (S230's prefill)
        ipl_source, ipl_md5 = audible.get_ipl(args.ipl, os.path.join(out, "ipl.rom"))
        if not os.path.isfile(audible.LIBRARY):
            raise audible.Refused("extension: %s missing (build it with audio/godot-host/build.sh)" % audible.LIBRARY)
        with open(audible.LIBRARY, "rb") as fh:
            if TAP_MARK not in fh.read():
                raise audible.Refused("extension: %s has no sample tap (an older build: run audio/godot-host/build.sh)"
                                      % audible.LIBRARY)
        if not os.path.isfile(GODOT):
            raise audible.Refused("godot: %s missing" % GODOT)
        if not xvfb:
            raise audible.Refused("xvfb-run: not on PATH (the movie writer needs a display; --headless crashes)")
        linked = make_project(os.path.join(out, "project"), rate)
    except audible.Refused as exc:
        return refused_exit(exc)
    if args.no_prefill:
        prefill = 1
    lib_md5 = audible.md5_file(audible.LIBRARY)
    print("movie inputs capture=%s writes=%d points=%d prefill=%d%s ipl_md5=%s ipl_source=%s library_md5=%s "
          "project_links=%d" % (os.path.abspath(args.capture), len(writes), len(points), prefill,
          " (no-prefill)" if args.no_prefill else "", ipl_md5, ipl_source, lib_md5, linked))
    if args.fps != 50 or args.no_prefill:
        print("movie diag fps=%d mix_rate=%d per_movie_frame=%d prefill=%d (a diagnostic mode of the card: does a2 "
              "still hold?)" % (args.fps, rate, rate // args.fps, prefill))

    schedule = os.path.join(out, "schedule.txt")
    audible.write_schedule(schedule, writes, points)
    feed_test, play_test = [], []
    if args.test_change is not None:
        feed_test.append("change=%d" % args.test_change)
    if args.test_skip is not None:
        feed_test.append("skip=%d" % args.test_skip)
    if args.test_drop is not None:
        play_test.append("drop=%d" % args.test_drop)
    if args.test_zero:
        play_test.append("zero=1")
    if feed_test or play_test:
        print("movie test-switch %s (the live delivery or the generator's input is altered: a negative control, never "
              "a measurement)" % ",".join(feed_test + play_test))

    movie_dir = os.path.join(out, "movie")
    if os.path.isdir(movie_dir):
        shutil.rmtree(movie_dir)
    os.makedirs(movie_dir)
    paths = {k: os.path.join(out, v) for k, v in (
        ("points", "points.bin"), ("feeder", "feeder.txt"), ("play", "play.txt"), ("rows", "play-rows.csv"),
        ("tap", "tap.raw"), ("tap_index", "tap.idx"), ("step", "step.txt"), ("godot_out", "godot.out"),
        ("godot_err", "godot.err"), ("cmd", "godot.cmd"))}
    for p in paths.values():
        if os.path.exists(p):
            os.remove(p)
    tmp = os.path.join(out, "tmp")
    if os.path.isdir(tmp):
        shutil.rmtree(tmp)
    os.makedirs(tmp)
    cfg = {"xvfb": xvfb, "godot": GODOT, "project": os.path.join(out, "project"),
           "movie": os.path.join(movie_dir, "f.png"), "frames": args.frames, "fps": FPS,
           "godot_out": paths["godot_out"], "godot_err": paths["godot_err"], "cmd_log": paths["cmd"]}
    if args.tape:
        cfg["tape"] = os.path.abspath(args.tape)
    cfg_path = os.path.join(out, "movie-host.json")
    with open(cfg_path, "w") as fh:
        json.dump(cfg, fh, indent=1)
    env = dict(os.environ)
    env.update({"NATIVE_AUDIO_SCHEDULE": schedule, "NATIVE_AUDIO_IPL": os.path.join(out, "ipl.rom"),
                "NATIVE_AUDIO_POINTS": paths["points"], "NATIVE_AUDIO_SUMMARY": paths["feeder"],
                "NATIVE_AUDIO_STEP_LOG": paths["step"],
                "NATIVE_AUDIO_TAP": "1", "NATIVE_AUDIO_TAP_DUMP": paths["tap"],
                "NATIVE_AUDIO_TAP_INDEX": paths["tap_index"],
                "NATIVE_PLAY_LOG": paths["rows"], "NATIVE_PLAY_SUMMARY": paths["play"],
                "NATIVE_PLAY_MIX_RATE": str(rate), "NATIVE_PLAY_PREFILL": str(prefill),
                "TMPDIR": tmp, "PYTHONDONTWRITEBYTECODE": "1"})
    for k in ("NATIVE_AUDIO_TEST", "NATIVE_PLAY_TEST"):
        env.pop(k, None)
    if feed_test:
        env["NATIVE_AUDIO_TEST"] = ",".join(feed_test)
    if play_test:
        env["NATIVE_PLAY_TEST"] = ",".join(play_test)
    cmd = [sys.executable, "-B", os.path.abspath(__file__), "--measure-host", cfg_path]
    t0 = time.time()
    with open(os.path.join(out, "measure.json"), "w") as mo, open(os.path.join(out, "measure.err"), "w") as me:
        rc = subprocess.run(cmd, cwd=REPO, env=env, stdout=mo, stderr=me, stdin=subprocess.DEVNULL).returncode
    wall = time.time() - t0
    try:
        mdoc = json.load(open(os.path.join(out, "measure.json")))
    except (OSError, ValueError):
        mdoc = {}
    det = mdoc.get("detail", {}) if isinstance(mdoc, dict) else {}
    print("movie run measure_rc=%s frame_value=%s equal_frames=%s runner_rc=%s runner_wall_s=%s wall_s=%.1f out=%s"
          % (rc, mdoc.get("value"), det.get("equal_frames"), det.get("runner_rc"), det.get("runner_wall_s"), wall, out))
    play = read_fields(paths["play"])
    intercepted = bool(play[1] and play[1].get("quit_intercepted", "").lower() == "true")
    expected_aborts, unexpected = script_error_counts(paths["godot_out"], paths["godot_err"], intercepted)
    if os.path.isfile(paths["godot_out"]):
        for line in open(paths["godot_out"]):
            if line.startswith(("sound ", "play:", "poweron frames", "Movie Maker", "Done recording")) or \
                    "frames at" in line:
                print("movie godot %s" % line.rstrip())
    print("movie godot script_errors=%d expected_quit_intercept=%d unexpected_script_errors=%d (the drain intercept: "
          "the runner's own quit aborts on the null tree, at %s)" % (len(unexpected), expected_aborts, len(unexpected),
                                                                     QUIT_WHERE))

    feeder = read_fields(paths["feeder"])
    a1 = judge_a1(args, out, feeder, play)
    a2, info = judge_a2(out, play, paths["tap"], os.path.join(movie_dir, "f.wav"))
    info["frames"] = args.frames
    a3, info = judge_a3(args, out, paths["step"], idx_path, points, mdoc, info)
    if args.test_skip is not None:
        row = read_step(paths["step"]).get(args.test_skip)
        idx_rows = dict(read_index(idx_path))
        _cap = ((mdoc.get("detail", {}) or {}).get("demo", {}) or {}).get("pipe", {}).get("capacity", 4)
        print("movie test-skip frame=%d made=%s idx(k)=%s idx(k+%d)=%s (the skipped advance: the bound fails at "
              "this frame when made < idx(k))" % (args.test_skip, row[0] if row else None,
              idx_rows.get(args.test_skip), _cap + 1, idx_rows.get(args.test_skip + _cap + 1)))

    # diagnostics
    raw_path = None
    for root, _dirs, files in os.walk(tmp):
        if "frames.raw" in files:
            raw_path = os.path.join(root, "frames.raw")
    sys.path.insert(0, os.path.join(NATIVE, "poweron"))
    import measure as measure_mod
    try:
        picture_diag(out, movie_dir, raw_path or "", args.frames, measure_mod)
    except Exception as exc:  # a diagnostic never blocks
        print("movie pictures diagnostic failed: %r" % (exc,))
    rows_diag(paths["rows"], info, play[1] or {})
    sync_diag(paths["rows"], play[1] or {}, info)
    index_diag(paths["tap_index"], idx_path, info)
    for root, _dirs, files in os.walk(tmp):
        for name in files:
            if name == "frames.raw":
                os.remove(os.path.join(root, name))
    if args.drop_pngs:
        for name in os.listdir(movie_dir):
            if name.endswith(".png"):
                os.remove(os.path.join(movie_dir, name))
    script_ok = not unexpected and expected_aborts == (1 if intercepted else 0)
    code = exit_code(a1, a2, a3, script_ok)
    print("movie result a1=%s a2=%s a3_diag=%s script_errors=%d expected_quit_intercept=%d library_md5=%s wav_md5=%s "
          "tap_md5=%s wall_s=%.1f exit=%d (a3_diag is the in-step diagnostic: judged and printed every run, it never "
          "moves the exit code)" % ("PASS" if a1 else "FAIL", "PASS" if a2 else "FAIL",
          "PASS" if a3 else "FAIL", len(unexpected),
          expected_aborts, lib_md5, info.get("wav_md5"), info.get("tap_md5"), time.time() - t_start, code))
    return code


if __name__ == "__main__":
    sys.exit(main())
