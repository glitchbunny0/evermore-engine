"""test_pace_check.py — port-139: pace_check.py's transport judge on synthetic streams.

The judge law (S398): what the mixer consumed (the capture seam, int16 stereo LE) equals
the tap sample for sample, aligned on the first nonzero sample, over the whole tap, with
only zero samples after it; the judge's own mutations of a real capture (one frame
deleted, duplicated, swapped; a 64-frame zero gap) must all fail it. Refusals are named
(missing files, partial frames, nothing to align on). The run lane's private project view
is built from a synthetic native tree (movie.py's idiom: project.godot gains the audio
mix rate; the extension comes from audio/bin or --extension).
"""
import json
import sys
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(HERE))
import pace_check as pc  # noqa: E402


def write_frames(path, frames):
    pc.store_frames(path, frames)


def stream(lead_zeros, body, tail_zeros=0, gap_at=None, gap=0):
    """A stereo stream: `lead_zeros` silent frames, the body, an optional zero gap inside
    it, then `tail_zeros` silent frames."""
    frames = [(0, 0)] * lead_zeros + body
    if gap_at is not None:
        frames = frames[:gap_at] + [(0, 0)] * gap + frames[gap_at:]
    return frames + [(0, 0)] * tail_zeros


def body(n, seed=1):
    """A deterministic nonzero body (every frame carries both channels)."""
    return [((seed * i + 7) % 30000 - 15000, (seed * i * 3 + 101) % 30000 - 15000) for i in range(n)]


def words_of(out):
    line = next(l for l in out.splitlines() if l.startswith('pace '))
    return dict(t.split('=', 1) for t in line[len('pace '):].split())


def test_equal_law_holds_on_a_clean_transport(tmp_path, capsys):
    tap = stream(100, body(300))
    cap = stream(130, body(300), tail_zeros=40)   # the generator's start latency, then the tap, then the drain
    tp, cp = tmp_path / 'tap.raw', tmp_path / 'cap.raw'
    write_frames(tp, tap)
    write_frames(cp, cap)
    rc = pc.main(['compare', str(cp), str(tp)])
    out = capsys.readouterr().out
    assert rc == 0 and 'verdict=equal' in out
    w = words_of(out)
    assert int(w['first_nonzero_tap']) == 100 and int(w['first_nonzero_cap']) == 130
    assert int(w['offset_frames']) == 30 and int(w['compared_frames']) == 400
    assert int(w['tail_frames']) == 40 and int(w['tail_nonzero']) == 0


def test_alignment_is_on_the_first_nonzero_sample(tmp_path, capsys):
    # more leading silence in the capture than the prefill's worth: still equal
    tap = stream(50, body(200))
    cap = stream(999, body(200))
    tp, cp = tmp_path / 'tap.raw', tmp_path / 'cap.raw'
    write_frames(tp, tap)
    write_frames(cp, cap)
    rc = pc.main(['compare', str(cp), str(tp)])
    out = capsys.readouterr().out
    assert rc == 0 and 'verdict=equal' in out
    assert int(words_of(out)['offset_frames']) == 949


def test_mutations_of_a_real_capture_all_fail_the_law(tmp_path, capsys):
    # n2 in miniature: the judge's own mutations of a clean capture each break equality
    tap = stream(10, body(500))
    cap = stream(30, body(500), tail_zeros=5)
    tp, cp, mp = tmp_path / 'tap.raw', tmp_path / 'cap.raw', tmp_path / 'mut.raw'
    write_frames(tp, tap)
    write_frames(cp, cap)
    assert pc.main(['compare', str(cp), str(tp)]) == 0
    capsys.readouterr()
    for kind in ('delete', 'duplicate', 'swap', 'gap64'):
        assert pc.main(['mutate', str(cp), str(mp), kind, '--at', '300']) == 0
        rc = pc.main(['compare', str(mp), str(tp)])
        out = capsys.readouterr().out
        assert rc == 1, (kind, out)
        assert 'verdict=not_equal' in out and 'first mismatch at tap frame' in out, (kind, out)


def test_gap64_reports_the_zero_run(tmp_path, capsys):
    tap = stream(10, body(500))
    cap = stream(30, body(500), tail_zeros=5)
    tp, cp, mp = tmp_path / 'tap.raw', tmp_path / 'cap.raw', tmp_path / 'mut.raw'
    write_frames(tp, tap)
    write_frames(cp, cap)
    pc.main(['mutate', str(cp), str(mp), 'gap64', '--at', '300'])
    capsys.readouterr()
    rc = pc.main(['compare', str(mp), str(tp)])
    out = capsys.readouterr().out
    w = words_of(out)
    assert rc == 1 and int(w['capture_zero_run_frames']) >= 64


def test_shorter_capture_and_nonzero_tail_are_not_equal(tmp_path, capsys):
    tap = stream(10, body(500))
    tp = tmp_path / 'tap.raw'
    write_frames(tp, tap)
    short = tmp_path / 'short.raw'
    write_frames(short, stream(30, body(100)))       # the capture ends mid-sound
    rc = pc.main(['compare', str(short), str(tp)])
    out = capsys.readouterr().out
    assert rc == 1 and 'capture shorter than the tap' in out
    tail = tmp_path / 'tail.raw'
    write_frames(tail, stream(30, body(500), tail_zeros=5) + body(3))   # sound after the tap
    rc = pc.main(['compare', str(tail), str(tp)])
    out = capsys.readouterr().out
    assert rc == 1 and 'nonzero tail' in out


def test_capture_sounding_before_the_tap_is_not_equal(tmp_path, capsys):
    tap = stream(200, body(100))
    cap = stream(5, body(100))                        # the sound starts earlier than the tap's
    tp, cp = tmp_path / 'tap.raw', tmp_path / 'cap.raw'
    write_frames(tp, tap)
    write_frames(cp, cap)
    rc = pc.main(['compare', str(cp), str(tp)])
    out = capsys.readouterr().out
    assert rc == 1 and 'the capture sounds before the tap' in out


def refused(capsys, argv, needle):
    """A REFUSED call: pace_check dies with exit 2 and the named reason (stdout+stderr)."""
    with pytest.raises(SystemExit) as exc:
        pc.main(argv)
    assert exc.value.code == 2
    caught = capsys.readouterr()
    assert needle in caught.out + caught.err


def test_refusals_are_named(tmp_path, capsys):
    tp = tmp_path / 'tap.raw'
    write_frames(tp, stream(5, body(50)))
    good = tmp_path / 'cap.raw'
    write_frames(good, stream(9, body(50)))
    missing = tmp_path / 'nope.raw'
    refused(capsys, ['compare', str(missing), str(tp)], 'REFUSED missing file')
    refused(capsys, ['compare', str(good), str(missing)], 'REFUSED missing file')
    odd = tmp_path / 'odd.raw'
    odd.write_bytes(good.read_bytes() + b'\x01')      # a partial stereo frame
    refused(capsys, ['compare', str(odd), str(tp)], 'not whole int16 stereo frames')
    # a stream with no nonzero sample cannot be aligned: judged not equal, by name (not refused)
    silent = tmp_path / 'silent.raw'
    write_frames(silent, stream(50, []))
    rc = pc.main(['compare', str(silent), str(tp)])
    out = capsys.readouterr().out
    assert rc == 1 and 'capture has no nonzero sample' in out and 'verdict=not_equal' in out
    rc = pc.main(['compare', str(good), str(silent)])
    out = capsys.readouterr().out
    assert rc == 1 and 'tap has no nonzero sample' in out and 'verdict=not_equal' in out


def test_mutate_default_frame_is_inside_the_sound(tmp_path, capsys):
    cap = stream(100, body(400))
    cp, mp = tmp_path / 'cap.raw', tmp_path / 'mut.raw'
    write_frames(cp, cap)
    assert pc.main(['mutate', str(cp), str(mp), 'delete']) == 0
    out = capsys.readouterr().out
    assert 'at frame 300' in out
    frames = pc.load_frames(mp)
    assert len(frames) == len(cap) - 1
    refused(capsys, ['mutate', str(cp), str(mp), 'swap', '--at=-5'], 'outside the capture')
    refused(capsys, ['mutate', str(cp), str(mp), 'explode'], 'usage:')


def test_compare_json_receipt(tmp_path, capsys):
    tap = stream(10, body(100))
    cap = stream(33, body(100))
    tp, cp, jp = tmp_path / 'tap.raw', tmp_path / 'cap.raw', tmp_path / 'words.json'
    write_frames(tp, tap)
    write_frames(cp, cap)
    assert pc.main(['compare', str(cp), str(tp), '--json', str(jp)]) == 0
    capsys.readouterr()
    doc = json.loads(jp.read_text())
    assert doc['clause'] is None and doc['offset_frames'] == 23


def synthetic_native(tmp_path, with_audio=False, with_bin=False):
    native = tmp_path / 'native'
    (native / 'audio' / 'bin').mkdir(parents=True)
    (native / 'play').mkdir()
    text = '[rendering]\n\nrenderer/rendering_method="gl_compatibility"\n'
    if with_audio:
        text += '\n[audio]\n\ndriver/mix_rate=44100\n'
    (native / 'project.godot').write_text(text)
    (native / 'play' / 'play.gd').write_text('extends Node\n')
    so = native / 'audio' / 'bin' / pc.EXT_SO
    if with_bin:
        so.write_bytes(b'built-lib')
    return native, so


def test_project_view_builds_the_audio_rate_and_carries_the_extension(tmp_path):
    native, _ = synthetic_native(tmp_path)
    ext = tmp_path / 'elsewhere' / pc.EXT_SO
    ext.parent.mkdir(parents=True)
    ext.write_bytes(b'built-lib')
    view = tmp_path / 'view'
    got = pc.build_project_view(view, extension=ext, native=native)
    assert got == view / 'audio' / 'bin' / pc.EXT_SO
    assert got.read_bytes() == b'built-lib'
    text = (view / 'project.godot').read_text()
    assert '[audio]' in text and 'driver/mix_rate=32000' in text
    assert 'renderer/rendering_method' in text
    assert (view / 'play' / 'play.gd').read_text() == 'extends Node\n'
    assert (native / 'project.godot').read_text().count('[audio]') == 0   # the repo tree is untouched


def test_project_view_takes_native_audio_bin_when_present(tmp_path):
    native, so = synthetic_native(tmp_path, with_bin=True)
    view = tmp_path / 'view'
    got = pc.build_project_view(view, native=native)
    assert got.read_bytes() == b'built-lib' and got == view / 'audio' / 'bin' / pc.EXT_SO


def test_project_view_refusals(tmp_path):
    native, _ = synthetic_native(tmp_path, with_audio=True, with_bin=True)
    with pytest.raises(SystemExit) as exc:
        pc.build_project_view(tmp_path / 'v1', native=native)
    assert exc.value.code == 2
    native2, _ = synthetic_native(tmp_path / 'two')
    (native2 / 'project.godot').write_text('[rendering]\n\nrenderer/rendering_method="gl_compatibility"\n')
    with pytest.raises(SystemExit) as exc:
        pc.build_project_view(tmp_path / 'v2', native=native2)
    assert exc.value.code == 2


def test_unknown_command_refuses(capsys):
    assert pc.main([]) == 2
    assert pc.main(['dance']) == 2
