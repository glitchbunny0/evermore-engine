"""native/play/test_movie.py — movie.py's a2 judge on synthetic wavs (port-093): the leading-silence law at the PAL
rate (640 samples per movie frame), a clean lossless stream (the whole tap and only zeros after it), a dropped sample
(named by its index, or by the run of equal samples it falls in), a zeroed input, a wav shorter than the tap, a
nonzero tail after the compared span, and the law-vs-first-nonzero cross-check. Also the exit law (port-097): the
exit code follows a1, a2 and a script-clean run over every a1/a2/a3 combination — a3, the in-step diagnostic, never
moves it — and a refusal exits 2."""
import argparse
import os
import sys
import wave

import numpy as np

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import movie  # noqa: E402

# the calibration (receipts/port-093/logs/calib-r1.txt): playback started on movie frame k -> the generator's first
# sample at wav index S = 512*ceil(640*k/512) + 194, exact at every k tried
CALIBRATED = {0: 194, 1: 1218, 2: 1730, 3: 2242, 5: 3778, 10: 6850, 37: 24258, 100: 64194, 2587: 1656002}


def test_per_frame_is_the_pal_rate():
    assert movie.per_frame() == 640 and movie.MODES[50]["rate"] == 32000
    assert movie.MODES[60]["rate"] == 31947 and movie.MODES[60]["rate"] // 60 == 532


def test_law_matches_the_calibration():
    assert {k: movie.leading_silence_law(k) for k in CALIBRATED} == CALIBRATED


def test_law_at_60fps_is_port090s():
    # port-090's calibrated law (512*ceil(532*k/512)+194) under the diagnostic mode's constants
    assert movie.leading_silence_law(0, 532, 194) == 194
    assert movie.leading_silence_law(2587, 532, 194) == 512 * -(-532 * 2587 // 512) + 194


def _case(tmp_path, drawn, tap, pushed, tail=0, tail_nonzero=0):
    """wav = S zeros + `pushed` + `tail` more frames (tail_nonzero of them nonzero): the tail is what the drain adds"""
    s = movie.leading_silence_law(drawn)
    body = np.concatenate([np.zeros((s, 2), np.int64), pushed])
    if tail:
        extra = np.zeros((tail, 2), np.int64)
        if tail_nonzero:
            extra[:tail_nonzero] = 7
        body = np.concatenate([body, extra])
    wav = np.rint(body / 32768.0 * 2147483647.0).astype("<i4")
    wp = str(tmp_path / "f.wav")
    with wave.open(wp, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(4)
        w.setframerate(movie.MODES[50]["rate"])
        w.writeframes(wav.tobytes())
    tp = str(tmp_path / "tap.raw")
    tap.astype("<i2").tofile(tp)
    line = "play-scene status=playing play_drawn=%d pid=1" % drawn
    return movie.judge_a2(str(tmp_path), (line, movie.audible.summary_fields(line)), tp, wp)


def _tap(n=5000, lead=300):
    rng = np.random.default_rng(7)
    t = rng.integers(-32768, 32767, size=(n, 2))
    t[:lead] = 0
    t[2000:2010] = 5          # a run of equal samples
    return t


def test_clean_lossless(tmp_path):
    tap = _tap()
    ok, info = _case(tmp_path, 3, tap, tap, tail=2596, tail_nonzero=0)
    assert ok and info["first_mismatch"] is None and info["compared"] == 5000 and info["tap_missing"] == 0
    assert info["tail_samples"] == 2596 and info["tail_nonzero"] == 0
    assert info["law_vs_first_nonzero"] == "agree"


def test_clean_whole_tap_short_tail(tmp_path):
    tap = _tap()
    ok, info = _case(tmp_path, 3, tap, tap, tail=10)
    assert ok and info["compared"] == len(tap) == 5000 and info["tail_samples"] == 10


def test_drop_is_named(tmp_path):
    tap = _tap()
    ok, info = _case(tmp_path, 3, tap, np.delete(tap, 1234, axis=0)[:4000])
    assert not ok and info["first_mismatch"] == 1234 and info["equal_run_from"] == 1234


def test_drop_inside_a_run(tmp_path):
    tap = _tap()
    ok, info = _case(tmp_path, 3, tap, np.delete(tap, 2003, axis=0)[:4000])
    assert not ok and info["equal_run_from"] == 2000 and info["first_mismatch"] == 2009


def test_drop_in_the_leading_zeros_trips_the_law_cross_check(tmp_path):
    # a zero sample dropped from the tap's leading zeros makes the wav's sound start one sample early: the
    # law-vs-first-nonzero cross-check fails (port-090's judge needed the run-end heuristic for this case)
    tap = _tap()
    ok, info = _case(tmp_path, 3, tap, np.delete(tap, 10, axis=0)[:4000])
    assert not ok and info["law_vs_first_nonzero"] == "DISAGREE"
    assert info["leading_silence_by_first_nonzero"] == movie.leading_silence_law(3) - 1


def test_zeroed_input(tmp_path):
    tap = _tap()
    ok, info = _case(tmp_path, 3, tap, np.zeros((4000, 2), np.int64))
    assert not ok and info["law_vs_first_nonzero"] == "DISAGREE" and info.get("first_mismatch") is None


def test_tap_shorter_than_the_wav_is_now_missing(tmp_path):
    # lossless (port-093): a wav body shorter than the tap leaves tap_missing > 0 (the old judge ignored the rest)
    tap = _tap()
    ok, info = _case(tmp_path, 3, tap, tap[:3000])
    assert not ok and info["compared"] == 3000 and info["tap_missing"] == 2000


def test_nonzero_tail_after_the_compared_span_fails(tmp_path):
    tap = _tap()
    ok, info = _case(tmp_path, 3, tap, tap, tail=640, tail_nonzero=3)
    assert not ok and info["first_mismatch"] is None and info["tail_nonzero"] == 3


def test_law_disagreeing_with_first_nonzero_fails(tmp_path):
    # the wav's first nonzero sits 5 samples later than the law's S: the cross-check must fail the judge
    s = movie.leading_silence_law(3)
    tap = _tap()
    body = np.concatenate([np.zeros((s + 5, 2), np.int64), tap[:4000]])
    wav = np.rint(body / 32768.0 * 2147483647.0).astype("<i4")
    wp = str(tmp_path / "f.wav")
    with wave.open(wp, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(4)
        w.setframerate(movie.MODES[50]["rate"])
        w.writeframes(wav.tobytes())
    tp = str(tmp_path / "tap.raw")
    tap.astype("<i2").tofile(tp)
    line = "play-scene status=playing play_drawn=3 pid=1"
    ok, info = movie.judge_a2(str(tmp_path), (line, movie.audible.summary_fields(line)), tp, wp)
    assert not ok and info["law_vs_first_nonzero"] == "DISAGREE"
    assert info["leading_silence_by_first_nonzero"] == s + 5


# ---------------------------------------------------------------- a3 (port-094): the step log in step with the picture
CAPACITY = 4


def _a3_case(tmp_path, rows, frames=200, cap=CAPACITY):
    """a synthetic capture index (one point per frame, 640*k samples) + the feeder's step log rows
    {frame: (made, unhanded)}; the pipe census of the measure doc says `cap`"""
    idx_path = str(tmp_path / "idx.txt")
    with open(idx_path, "w") as fh:
        fh.write("# synthetic\n")
        for k in range(0, frames + 2):
            fh.write("s %d %d\n" % (k, 640 * k))
    step_path = str(tmp_path / "step.txt")
    with open(step_path, "w") as fh:
        for k in sorted(rows):
            made, unhanded = rows[k]
            fh.write("m %d %d %d\n" % (k, made, unhanded))
    points = [(k, 1000 * k) for k in range(0, frames + 2)]      # point k completed at 1000*k
    mdoc = {"detail": {"demo": {"pipe": {"capacity": cap}}}}
    args = argparse.Namespace(frames=frames)
    return movie.judge_a3(args, str(tmp_path), step_path, idx_path, points, mdoc, {})


def test_a3_in_step_passes(tmp_path):
    rows = {k: (640 * k, 1000 * (k + 3) - 1) for k in range(1, 201)}   # made == idx(k), a write 3 frames ahead
    ok, info = _a3_case(tmp_path, rows)
    assert ok and info["a3_below"] == 0 and info["a3_above"] == 0 and info["a3_missing"] == 0
    assert info["largest_lead_frames"] == 0.0


def test_a3_leading_frames_pass(tmp_path):
    # the runner may sit up to capacity+1 frames ahead: made == idx(k+5) is the bound's edge
    rows = {k: (640 * min(k + CAPACITY + 1, 201), -1) for k in range(1, 201)}
    ok, info = _a3_case(tmp_path, rows)
    assert ok and info["a3_above"] == 0


def test_a3_ahead_of_the_bound_fails_at_that_frame(tmp_path):
    rows = {k: (640 * k, -1) for k in range(1, 201)}
    rows[100] = (640 * (100 + CAPACITY + 2), -1)                       # a delivery ran the chip past k+5
    ok, info = _a3_case(tmp_path, rows)
    assert not ok and info["a3_above"] == 1
    line = (tmp_path / "judge.a3.txt").read_text().splitlines()
    assert line[100].startswith("100 %d %d %d FAIL delivery_ran_ahead" % (640 * 106, 640 * 100, 640 * 105))


def test_a3_skipped_advance_fails_below_at_that_frame(tmp_path):
    rows = {k: (640 * k, 1000 * (k + 3) - 1) for k in range(1, 201)}
    rows[100] = (640 * 99, 1000 * 100 - 1)      # the advance was skipped on frame 100: made one frame behind
    ok, info = _a3_case(tmp_path, rows)
    assert not ok and info["a3_below"] == 1
    line = (tmp_path / "judge.a3.txt").read_text().splitlines()
    assert line[100].startswith("100 %d %d %d FAIL" % (640 * 99, 640 * 100, 640 * 105))
    assert "engine_had_not_delivered" in line[100]      # the first write before point 100 was not delivered


def test_a3_missing_row_fails(tmp_path):
    rows = {k: (640 * k, -1) for k in range(1, 201) if k != 55}
    ok, info = _a3_case(tmp_path, rows)
    assert not ok and info["a3_missing"] == 1


def test_a3_without_the_pipe_capacity_fails(tmp_path):
    rows = {k: (640 * k, -1) for k in range(1, 201)}
    idx_path = str(tmp_path / "idx.txt")
    step_path = str(tmp_path / "step.txt")
    with open(idx_path, "w") as fh:
        for k in range(0, 202):
            fh.write("s %d %d\n" % (k, 640 * k))
    with open(step_path, "w") as fh:
        for k in sorted(rows):
            fh.write("m %d %d -1\n" % (k, rows[k][0]))
    args = argparse.Namespace(frames=200)
    ok, info = movie.judge_a3(args, str(tmp_path), step_path, idx_path, [], {"detail": {}}, {})
    assert not ok and info["violations"] is None


# ---------------------------------------------------------------- the exit law (port-097)
def test_exit_law_every_a1_a2_a3_combination():
    # exit 0 exactly when a1 and a2 pass and the run had no script error; a3 (in step) is the result line's
    # diagnostic and never moves the code: every combination reads the same with a3 True or False
    for a1 in (True, False):
        for a2 in (True, False):
            for a3 in (True, False):
                want = movie.EXIT_OK if (a1 and a2) else movie.EXIT_DIFF
                assert movie.exit_code(a1, a2, a3, True) == want, (a1, a2, a3)


def test_exit_law_script_error_fails_the_run():
    # the run's script errors stay blocking on their own (the drain intercept's one expected abort excepted)
    assert movie.exit_code(True, True, True, False) == movie.EXIT_DIFF
    assert movie.exit_code(False, True, True, False) == movie.EXIT_DIFF
    assert movie.exit_code(True, False, True, False) == movie.EXIT_DIFF


def test_exit_law_a3_counted_again_differs():
    # the port-094 law (a3 counted) read this combination as a failure; port-097's reads the diagnostic as no bar
    assert movie.exit_code(True, True, False, True) == movie.EXIT_OK
    assert movie.exit_code(True, False, False, True) == movie.EXIT_DIFF


def test_refusal_exit_stays_2(capsys):
    rc = movie.refused_exit(movie.audible.Refused("capture: no samples.bin.idx (the prefill rule needs the "
                                                  "capture's own comparison points)"))
    assert rc == movie.EXIT_REFUSED == 2
    out = capsys.readouterr().out
    assert out.startswith("REFUSED capture: no samples.bin.idx")
    assert out.endswith("comparison points)\n")
