#!/usr/bin/env python3
"""pace_check.py — port-139 (PACED-SOUND): the transport judge of a paced run.

    pace_check.py compare <capture.raw> <tap.raw> [--json FILE]
    pace_check.py mutate <capture.raw> <out.raw> <delete|duplicate|swap|gap64> [--at FRAME]
    pace_check.py run --out DIR --frames N [--press FILE] [--ipl FILE] [--extension FILE]
                      [--project-view DIR] [--timeout S] [--hold N]

compare judges the transport law (S398): what the audio server's mixer consumed (the
capture seam NATIVE_PLAY_CAPTURE writes: the Master bus, int16 stereo little-endian)
equals the chip's tap (NATIVE_AUDIO_TAP_DUMP, the same format) sample for sample,
aligned on the first nonzero sample of each: every tap sample appears in the capture at
the aligned offset, over the WHOLE tap, and only zero samples follow it (the drain's
tail). PASS prints `verdict=equal` and exits 0; a violation names the first mismatching
tap frame (or the alignment / tail clause) and exits 1. Malformed inputs are REFUSED by
name (exit 2): a missing file, a byte count that is not whole stereo int16 frames. A
capture or tap with no nonzero sample cannot be aligned and is judged not_equal by name
(exit 1), as is an offset that would start the capture's sound before the tap's.

On a software-rendered host the law is host-timing dependent mid-sound (S398 r11: one
underrun gap), so compare also prints the mismatch diagnostics — the differing frame
count and the longest zero run inside the compared span (an underrun's inserted
silence) — and the verdict is the DIAGNOSTIC it is: compare never gates a mission
clause by itself, the mutation control below does.

mutate writes the judge's own mutation of a real capture (the n2 control's inputs):
`delete` / `duplicate` / `swap` one stereo frame, or `gap64` (64 zero frames inserted —
an underrun gap). The frame is `--at FRAME`, by default a deterministic frame well
inside the sound (halfway from the first nonzero sample to the capture's end).

run performs a paced play run (the person's shape by default, or --press FILE, the
chipref --press/--release token file, held at the runner's boundary labels) with the
capture seam and the tap dump armed, in a PRIVATE project view whose audio server mixes
at the tap's rate (32000; movie.py's idiom: the view is native/ plus `[audio]
driver/mix_rate`, written under --out, never inside the repo) — the one configuration in
which the transport law is sample-exact — and then judges the two files with compare.
The view carries the built audio extension: native/audio/bin's library when present,
else --extension FILE (the run is REFUSED by name when neither exists). Outputs (the
view, the run's log, rows, summaries, capture and tap) stay under --out, outside every
repo.
"""
import argparse
import array
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True
REPO = Path(__file__).resolve().parents[2]
MIX_RATE = 32000
FRAME = 4            # one stereo int16 frame in bytes
GAP_FRAMES = 64      # gap64: an underrun's inserted silence (S398 neg398's shape)
DEFAULT_IPL = Path('~/.local/share/evermore/chipref/audible-run1/ipl.rom').expanduser()
EXT_SO = 'libsoe_audio.linux.template_debug.x86_64.so'


def die(msg):
    print('REFUSED ' + msg)
    sys.exit(2)


def load_frames(path):
    """A raw int16-stereo-LE file as a list of (left, right) int pairs; whole frames only."""
    p = Path(path)
    if not p.is_file():
        die('missing file: ' + str(p))
    data = p.read_bytes()
    if len(data) % FRAME:
        die('not whole int16 stereo frames (%d bytes): %s' % (len(data), p))
    out = []
    for i in range(0, len(data), FRAME):
        out.append((int.from_bytes(data[i:i + 2], 'little', signed=True),
                    int.from_bytes(data[i + 2:i + 4], 'little', signed=True)))
    return out


def first_nonzero(frames):
    return next((i for i, f in enumerate(frames) if f[0] or f[1]), None)


def compare_words(cap, tap):
    """The transport law's words: aligned on the first nonzero sample, equal over the
    whole tap, zero tail. `equal` only when all three clauses hold."""
    words: dict = {}
    ci, ti = first_nonzero(cap), first_nonzero(tap)
    words['frames_cap'] = len(cap)
    words['frames_tap'] = len(tap)
    words['first_nonzero_cap'] = -1 if ci is None else ci
    words['first_nonzero_tap'] = -1 if ti is None else ti
    if ci is None:
        return words, 'capture has no nonzero sample'
    if ti is None:
        return words, 'tap has no nonzero sample'
    off = ci - ti
    words['offset_frames'] = off
    if off < 0:
        return words, 'alignment: the capture sounds before the tap'
    n = min(len(cap) - off, len(tap))
    words['compared_frames'] = n
    mism = next((i for i in range(n) if cap[off + i] != tap[i]), None)
    words['first_mismatch_tap_frame'] = -1 if mism is None else mism
    words['mismatch_frames'] = sum(1 for i in range(n) if cap[off + i] != tap[i])
    run = best = 0
    first_gap = -1
    runs = []
    for i in range(n):
        if cap[off + i][0] == 0 and cap[off + i][1] == 0 and tap[i] != (0, 0):
            if run == 0:
                first_gap = i if first_gap < 0 else first_gap
            run += 1
            best = max(best, run)
        else:
            if run:
                runs.append(i - run)
            run = 0
    if run:
        runs.append(n - run)
    words['capture_zero_run_frames'] = best       # an underrun's inserted silence, in frames
    words['first_gap_tap_frame'] = first_gap
    # the gap count: zero runs that begin at or before the first mismatch — after it the streams are
    # shifted, and the capture's natural silence reads as gaps over the tap's sound (host timing)
    words['gap_count'] = sum(1 for start in runs
                             if mism is None or start <= mism)
    tail = cap[off + len(tap):]
    words['tail_frames'] = len(tail)
    words['tail_nonzero'] = sum(1 for f in tail if f[0] or f[1])
    clause = None
    if mism is not None:
        clause = 'first mismatch at tap frame %d' % mism
    elif n < len(tap):
        clause = 'capture shorter than the tap (%d of %d frames)' % (n, len(tap))
    elif words['tail_nonzero']:
        clause = 'nonzero tail after the tap (%d frames)' % words['tail_nonzero']
    return words, clause


def print_verdict(words, clause):
    line = 'pace ' + ' '.join('%s=%s' % kv for kv in words.items())
    print(line)
    if clause is None:
        print('verdict=equal')
        return 0
    print('verdict=not_equal (' + clause + ')')
    return 1


def mutate_frames(frames, kind, at):
    """The judge's own mutations of a real capture (n2): one frame deleted, duplicated,
    swapped with its neighbour, or a 64-frame zero gap inserted."""
    k = at if at is not None else None
    if k is None:
        nz = first_nonzero(frames)
        if nz is None:
            die('capture has no nonzero sample to mutate inside')
        k = nz + (len(frames) - nz) // 2
    if not 0 <= k < len(frames) or (kind == 'swap' and k + 1 >= len(frames)):
        die('mutation frame %d outside the capture (%d frames)' % (k, len(frames)))
    if kind == 'delete':
        return frames[:k] + frames[k + 1:], k
    if kind == 'duplicate':
        return frames[:k + 1] + frames[k:], k
    if kind == 'swap':
        return frames[:k] + [frames[k + 1], frames[k]] + frames[k + 2:], k
    if kind == 'gap64':
        return frames[:k] + [(0, 0)] * GAP_FRAMES + frames[k:], k
    die('unknown mutation: ' + str(kind))


def store_frames(path, frames):
    buf = array.array('h')
    for left, right in frames:
        buf.append(left)
        buf.append(right)
    Path(path).write_bytes(buf.tobytes())


def build_project_view(view, extension=None, native=None):
    """A private project view whose audio server mixes at the tap's rate: native/ copied
    under `view` (never written inside the repo), project.godot gaining `[audio]
driver/mix_rate=32000` (movie.py's idiom; refused when native/project.godot already has
    an [audio] section), and the built extension's library in audio/bin (from
    native/audio/bin when present, else `extension`)."""
    native = Path(native) if native else REPO / 'native'
    src = (native / 'project.godot').read_text()
    if '[audio]' in src:
        die('project: native/project.godot already has an [audio] section (the view adds it)')
    so = native / 'audio' / 'bin' / EXT_SO
    if not so.is_file() and extension:
        so = Path(extension).expanduser()
    if not so.is_file():
        die('extension not built (%s missing; build audio/godot-host/build.sh or pass --extension FILE)' % EXT_SO)
    if view.exists():
        shutil.rmtree(view)
    view.mkdir(parents=True)
    for p in native.rglob('*'):
        if '.godot' in p.parts or 'bin' in p.parts:
            continue
        if p.is_file():
            dst = view / p.relative_to(native)
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(p, dst)
    (view / 'audio' / 'bin').mkdir(parents=True, exist_ok=True)
    shutil.copyfile(so, view / 'audio' / 'bin' / EXT_SO)
    (view / 'project.godot').write_text(src.rstrip('\n') + '\n\n[audio]\n\ndriver/mix_rate=%d\n' % MIX_RATE)
    return view / 'audio' / 'bin' / EXT_SO


def run_lane(args):
    """A paced play run with the capture seam and the tap dump armed, then the judge."""
    out = Path(args.out).expanduser().resolve()
    out.mkdir(parents=True, exist_ok=True)
    view = Path(args.project_view).expanduser() if args.project_view else out / 'project'
    so = build_project_view(view, args.extension)
    ipl = Path(args.ipl).expanduser() if args.ipl else DEFAULT_IPL
    if not ipl.is_file():
        die('no ipl (NATIVE_AUDIO_IPL unset and the default %s missing)' % ipl)
    press = ''
    if args.press:
        here = str(REPO / 'native/checks')
        sys.path.insert(0, here)
        try:
            import native_play_check as npc
            press = npc.press_to_native(npc.press_events({'press': str(args.press), 'press_args': None}))
        except Exception as exc:
            die('press script %s: %s' % (args.press, exc))
        finally:
            sys.path.remove(here)
        if press == '':
            die('press script holds no presses: %s' % args.press)
    env = dict(os.environ)
    env.update(TMPDIR=str(out / 'tmp'), HOME=env.get('HOME', str(Path.home())),
               NATIVE_PLAY_FRAMES=str(args.frames), NATIVE_PLAY_LOG=str(out / 'rows.csv'),
               NATIVE_PLAY_SUMMARY=str(out / 'play-summary.txt'),
               NATIVE_PLAY_CAPTURE=str(out / 'capture.raw'), NATIVE_AUDIO_TAP_DUMP=str(out / 'tap.raw'),
               NATIVE_AUDIO_IPL=str(ipl))
    if args.hold is not None:
        env['NATIVE_PLAY_HOLD'] = str(args.hold)
    if press:
        env.update(NATIVE_PLAY_PRESS=press, NATIVE_PLAY_PRESS_MODE='label',
                   NATIVE_PLAY_PAD_REPORT=str(out / 'press.report.txt'))
    (out / 'tmp').mkdir(parents=True, exist_ok=True)
    xvfb = shutil.which('xvfb-run')
    if not xvfb:
        die('xvfb-run: not on PATH (the play scene needs a display)')
    godot = shutil.which('godot') or str(Path.home() / '.local/bin/godot')
    # -d (auto-display), the port's display policy (port-133): two tools must never share one X server
    cmd = [xvfb, '-d', godot, '--path', str(view), 'res://play/play.tscn',
           '--rendering-driver', 'opengl3', '--audio-driver', 'Dummy']
    started = time.monotonic()
    with (out / 'run.out').open('w') as fo, (out / 'run.err').open('w') as fe:
        rc = subprocess.run(cmd, stdout=fo, stderr=fe, env=env, cwd=str(view),
                            timeout=args.timeout, stdin=subprocess.DEVNULL).returncode
    wall = time.monotonic() - started
    print('pace run rc=%d wall_s=%.1f view=%s extension=%s presses=%s' % (
        rc, wall, view, so, 'yes' if press else 'none'))
    if rc not in (0,):
        print('run ended rc=%d (a stop by name exits 3; see %s)' % (rc, out / 'run.out'))
    cap, tap = out / 'capture.raw', out / 'tap.raw'
    if not cap.is_file() or not tap.is_file():
        die('run left no capture or tap (see %s)' % (out / 'run.out'))
    words, clause = compare_words(load_frames(cap), load_frames(tap))
    words['run_rc'] = rc
    words['wall_s'] = round(wall, 1)
    return print_verdict(words, clause)


def main(argv=None):
    argv = list(sys.argv[1:] if argv is None else argv)
    if argv[:1] == ['compare']:
        ap = argparse.ArgumentParser(prog='pace_check.py compare')
        ap.add_argument('capture')
        ap.add_argument('tap')
        ap.add_argument('--json')
        a = ap.parse_args(argv[1:])
        words, clause = compare_words(load_frames(a.capture), load_frames(a.tap))
        if a.json:
            Path(a.json).write_text(json.dumps(dict(words, clause=clause), indent=1, sort_keys=True) + '\n')
        return print_verdict(words, clause)
    if argv[:1] == ['mutate']:
        ap = argparse.ArgumentParser(prog='pace_check.py mutate')
        ap.add_argument('capture')
        ap.add_argument('out')
        ap.add_argument('kind', choices=['delete', 'duplicate', 'swap', 'gap64'])
        ap.add_argument('--at', type=int)
        a = ap.parse_args(argv[1:])
        frames, at = mutate_frames(load_frames(a.capture), a.kind, a.at)
        store_frames(a.out, frames)
        print('mutated %s at frame %d -> %s (%d frames)' % (a.kind, at, a.out, len(frames)))
        return 0
    if argv[:1] == ['run']:
        ap = argparse.ArgumentParser(prog='pace_check.py run')
        ap.add_argument('--out', required=True)
        ap.add_argument('--frames', type=int, required=True)
        ap.add_argument('--press')
        ap.add_argument('--ipl')
        ap.add_argument('--extension')
        ap.add_argument('--project-view')
        ap.add_argument('--timeout', type=int, default=2400)
        ap.add_argument('--hold', type=int)
        a = ap.parse_args(argv[1:])
        if a.frames < 1:
            die('frames must be positive')
        return run_lane(a)
    print(__doc__.strip().splitlines()[0])
    print('usage: pace_check.py compare|mutate|run ... (see --help per command)')
    return 2


if __name__ == '__main__':
    sys.exit(main())
