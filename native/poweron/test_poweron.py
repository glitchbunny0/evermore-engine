"""pytest for the power-on measure: the scorer on synthetic frames, the
decimate/forward doubling law, store placement refusals and the
anti-playback open-audit guard.

Synthetic data only — no ROM bytes, no oracle, no Godot run: every frame
image here is a deterministic function of its indices.
"""
import json
import os
import shutil
import sys
import zlib

import numpy as np
import pytest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import measure    # noqa: E402
import reference  # noqa: E402

W, H = 256, 224
FRAME_BYTES = W * H * 4


# ------------------------------------------------------------ synthetic
@pytest.fixture(scope="session")
def store_root(tmp_path_factory):
    """a base directory for synthetic stores that is OUTSIDE every git
    work tree — the store guard refuses a store inside one, and pytest
    temp dirs can legitimately sit inside one (TMPDIR under a Hermes
    home that is itself a work tree)."""
    base = str(tmp_path_factory.getbasetemp())
    if not measure.inside_git_tree(base):
        yield base
        return
    import tempfile
    for candidate in ("/tmp", "/var/tmp"):
        if os.path.isdir(candidate) and not measure.inside_git_tree(candidate):
            path = tempfile.mkdtemp(prefix="poweron-test-stores-", dir=candidate)
            try:
                yield path
            finally:
                shutil.rmtree(path, ignore_errors=True)
            return
    pytest.skip("no directory outside a git work tree for test stores")


def word_image(frame):
    """deterministic RGB555 image for frame `frame` (f 0 = all black)."""
    if frame == 0:
        return np.zeros((H, W), dtype=np.uint16)
    y, x = np.mgrid[0:H, 0:W]
    r = (x + 3 * frame) % 32
    g = (y + 5 * frame) % 32
    b = ((x + y) // 2 + 7 * frame) % 32
    return ((r << 10) | (g << 5) | b).astype(np.uint16)


def rgba_bytes(words):
    """bit-replicated RGBA8 render of an RGB555 image (the port stream)."""
    r = ((words >> 10) & 31).astype(np.uint8)
    g = ((words >> 5) & 31).astype(np.uint8)
    b = (words & 31).astype(np.uint8)
    rr = (r << 3) | (r >> 2)
    gg = (g << 3) | (g >> 2)
    bb = (b << 3) | (b >> 2)
    aa = np.full((H, W), 255, dtype=np.uint8)
    return np.dstack([rr, gg, bb, aa]).astype(np.uint8).tobytes()


def raw_stream(frames):
    return b"".join(rgba_bytes(f) for f in frames)


def make_store(path, frame_numbers):
    """a synthetic reference store: rows.jsonl + img/<md5>.z + meta.json."""
    os.makedirs(os.path.join(path, "img"), exist_ok=True)
    rows = []
    for f, num in enumerate(frame_numbers, start=1):
        words = word_image(num)
        data = words.astype("<u2").tobytes()
        digest = measure.md5_bytes(data)
        with open(os.path.join(path, "img", digest + ".z"), "wb") as fh:
            fh.write(zlib.compress(data, 6))
        rows.append({"f": f, "md5": digest,
                     "nonzero": int(np.count_nonzero(words)), "law_ok": True})
    with open(os.path.join(path, "rows.jsonl"), "w") as fh:
        for row in rows:
            fh.write(json.dumps(row) + "\n")
    meta = {"oracle_md5": "0" * 32, "rom_md5": "1" * 32, "n": len(rows)}
    with open(os.path.join(path, "meta.json"), "w") as fh:
        json.dump(meta, fh)
    return path


def run_score(capsys, raw, store, frames=None, open_log=None):
    argv = ["score", "--raw", str(raw), "--store", str(store)]
    if frames is not None:
        argv += ["--frames", str(frames)]
    if open_log is not None:
        argv += ["--open-log", str(open_log)]
    rc = measure.main(argv)
    out = capsys.readouterr().out.strip().splitlines()
    return rc, json.loads(out[-1])


# ------------------------------------------------------------- scorer
def test_score_exact_prefix(tmp_path, store_root, capsys):
    store = make_store(os.path.join(store_root, "exact"), [0, 0, 1, 2, 3])
    raw = tmp_path / "exact.raw"
    raw.write_bytes(raw_stream([word_image(n) for n in [0, 0, 1, 2, 3]]))
    rc, doc = run_score(capsys, raw, store, frames=5)
    assert rc == 0
    assert doc["value"] == 5
    assert doc["detail"]["equal_frames"] == 5
    assert doc["detail"]["nonblack_equal_frames"] == 3
    assert doc["detail"]["first_divergent"] is None
    assert doc["detail"]["truncated"] is False
    assert doc["detail"]["frames_in_stream"] == 5
    assert doc["unit"].endswith("(of 5)")
    assert doc["detail"]["reference"]["store"] == str(store)


def test_score_one_frame_shift(tmp_path, store_root, capsys):
    # rows: black, black, P1, P2, P3 — stream: black inserted at the front
    store = make_store(os.path.join(store_root, "shift"), [0, 0, 1, 2, 3])
    raw = tmp_path / "shift.raw"
    raw.write_bytes(raw_stream([word_image(0)] +
                               [word_image(n) for n in [0, 0, 1, 2]]))
    rc, doc = run_score(capsys, raw, store, frames=5)
    assert rc == 0
    # port f3 shows P0-black? no: stream f3 = word_image(0) (black), rows
    # f3 = P1 -> first divergence at f3
    assert doc["value"] == 2
    assert doc["detail"]["first_divergent"] == 3


def test_score_truncation(tmp_path, store_root, capsys):
    store = make_store(os.path.join(store_root, "trunc"), [0, 1, 2, 3, 4])
    raw = tmp_path / "trunc.raw"
    raw.write_bytes(raw_stream([word_image(n) for n in [0, 1, 2]][:3]))
    rc, doc = run_score(capsys, raw, store, frames=5)
    assert rc == 3
    assert doc["value"] == 3
    assert doc["detail"]["truncated"] is True
    assert doc["detail"]["frames_in_stream"] == 3
    assert doc["detail"]["first_divergent"] == 4


def test_score_corrupt_pixel(tmp_path, store_root, capsys):
    store = make_store(os.path.join(store_root, "corrupt"), [0, 1, 2, 3, 4])
    data = bytearray(raw_stream([word_image(n) for n in [0, 1, 2, 3, 4]]))
    # frame 3, pixel (10, 20): flip bit 3 of the blue byte -> RGB555 blue
    # word changes by exactly 1 (the (c<<3)|(c>>2) bit replication makes
    # byte>>3 recover c, and bit 3 is the low bit of that field)
    off = 2 * FRAME_BYTES + (20 * W + 10) * 4 + 2
    data[off] ^= 8
    raw = tmp_path / "corrupt.raw"
    raw.write_bytes(bytes(data))
    rc, doc = run_score(capsys, raw, store, frames=5)
    assert rc == 0
    assert doc["value"] == 2
    assert doc["detail"]["equal_frames"] == 4
    assert doc["detail"]["first_divergent"] == 3
    assert doc["detail"]["first_divergent_pixels"] == 1


def test_score_static_frame_scores_zero(tmp_path, store_root, capsys):
    store = make_store(os.path.join(store_root, "static"), [0, 1, 2, 3])
    raw = tmp_path / "static.raw"
    raw.write_bytes(raw_stream([word_image(3)] * 4))
    rc, doc = run_score(capsys, raw, store, frames=4)
    assert rc == 0
    assert doc["value"] == 0
    assert doc["detail"]["first_divergent"] == 1


def test_black_baseline_is_computed_not_hardcoded(tmp_path, store_root, capsys):
    # two stores whose leading all-black runs differ: the baseline must
    # follow the rows, never a constant
    for lead in (2, 4):
        store = make_store(os.path.join(store_root, "black%d" % lead),
                           [0] * lead + [1, 2])
        raw = tmp_path / ("black%d.raw" % lead)
        raw.write_bytes(raw_stream([word_image(0)] * (lead + 2)))
        rc, doc = run_score(capsys, raw, store, frames=lead + 2)
        assert rc == 0
        assert doc["detail"]["black_baseline"] == lead
        assert doc["value"] == lead
    store = make_store(os.path.join(store_root, "noblack"), [1, 2, 3])
    raw = tmp_path / "noblack.raw"
    raw.write_bytes(raw_stream([word_image(0)] * 3))
    rc, doc = run_score(capsys, raw, store, frames=3)
    assert doc["detail"]["black_baseline"] == 0


# ---------------------------------------------------------- image law
def test_decimate_forward_round_trip():
    image = word_image(7)
    frame = reference.forward(image)
    assert reference.decimate(frame).shape == (H, W)
    assert np.array_equal(reference.decimate(frame), image)
    assert reference.law_ok(frame)


def test_planted_blur_law_failure():
    image = word_image(9)
    frame = reference.forward(image).copy()
    assert reference.law_ok(frame)
    frame[100, 101] ^= 0x0010   # a word the doubling law cannot reproduce
    assert not reference.law_ok(frame)


# ------------------------------------------------------------ refusals
def test_store_inside_git_tree_refused(tmp_path, store_root, capsys):
    inside_dir = tmp_path / "worktree"
    store = inside_dir / "port-ref" / "store"
    store.mkdir(parents=True)
    (inside_dir / ".git").mkdir()
    assert reference.inside_git_tree(str(store)) is True
    # the negative control must be a location guaranteed OUTSIDE every
    # git work tree (pytest temp dirs can sit inside one)
    assert reference.inside_git_tree(
        os.path.join(store_root, "elsewhere")) is False
    make_store(store, [0, 1, 2])
    raw = tmp_path / "raw.raw"
    raw.write_bytes(raw_stream([word_image(0)] * 3))
    rc, doc = run_score(capsys, raw, store, frames=3)
    assert rc == 2
    assert doc["value"] == 0
    assert doc["detail"]["store_refused"] is True


def test_missing_store_refused(tmp_path, capsys):
    empty = tmp_path / "empty"
    empty.mkdir()
    raw = tmp_path / "raw.raw"
    raw.write_bytes(raw_stream([word_image(0)]))
    rc, doc = run_score(capsys, raw, empty, frames=1)
    assert rc == 2
    assert doc["value"] == 0


def test_open_audit_refusal(tmp_path, store_root, capsys):
    store = make_store(os.path.join(store_root, "audit"), [0, 1, 2, 3])
    raw = tmp_path / "raw.raw"
    raw.write_bytes(raw_stream([word_image(n) for n in [0, 1, 2, 3]]))
    # a clean log: only the raw output was opened -> no refusal
    clean = tmp_path / "clean.json"
    clean.write_text(json.dumps(
        {"opened": [{"path": str(raw), "purpose": "raw frame stream"}],
         "segments": []}))
    assert measure.audit_refusals(json.load(open(clean))["opened"],
                                  str(store)) == []
    rc, doc = run_score(capsys, raw, store, frames=4, open_log=clean)
    assert rc == 0
    assert doc["value"] == 4
    # a planted log: one opened path inside the reference store
    planted = tmp_path / "planted.json"
    planted.write_text(json.dumps(
        {"opened": [{"path": str(raw), "purpose": "raw frame stream"},
                    {"path": os.path.join(str(store), "rows.jsonl"),
                     "purpose": "reference playback"}],
         "segments": []}))
    assert len(measure.audit_refusals(json.load(open(planted))["opened"],
                                      str(store))) == 1
    rc, doc = run_score(capsys, raw, store, frames=4, open_log=planted)
    assert rc == 4
    assert doc["value"] == 0
    assert doc["detail"]["refused"]["refusals"][0]["path"].endswith(
        "rows.jsonl")
    assert doc["detail"]["open_audit"]["count"] == 2


def test_open_audit_forbidden_extra_dir(tmp_path, store_root, capsys, monkeypatch):
    store = make_store(os.path.join(store_root, "extra"), [0, 1])
    raw = tmp_path / "raw.raw"
    raw.write_bytes(raw_stream([word_image(n) for n in [0, 1]]))
    capture = tmp_path / "oracle-captures"
    capture.mkdir()
    planted = tmp_path / "planted.json"
    planted.write_text(json.dumps(
        {"opened": [{"path": str(capture / "f0200.rfmr"),
                     "purpose": "oracle tuple"}], "segments": []}))
    monkeypatch.setenv("POWERON_FORBID_PATHS", str(capture))
    rc, doc = run_score(capsys, raw, store, frames=2, open_log=planted)
    assert rc == 4
    assert doc["value"] == 0


def test_distinct_synthetic_images_have_distinct_md5():
    digests = {measure.md5_bytes(word_image(n).astype("<u2").tobytes())
               for n in range(12)}
    assert len(digests) == 12


# ------------------------------------------- port-002: the build step
def test_build_step_refused_when_rom_missing(tmp_path, monkeypatch):
    """the measure's build step refuses (does not crash) with no ROM"""
    monkeypatch.setenv("POWERON_ROM", str(tmp_path / "no-rom.sfc"))
    args = measure.argparse.Namespace(re_pin=None)
    sources = {}
    gen_root, detail = measure.build_step(args, sources)
    assert gen_root is None
    assert "ROM not present" in detail["refused"]


def test_measure_parses_no_build_flag_default_off(monkeypatch):
    """--no-build exists on the measure parser and defaults off: the goal
    wrapper's plain `measure.py --json` call builds"""
    captured = {}

    def fake_cmd(args):
        captured["args"] = args
        return 0

    monkeypatch.setattr(measure, "cmd_measure", fake_cmd)
    assert measure.main(["--json"]) == 0
    assert captured["args"].no_build is False
    assert measure.main(["--json", "--no-build"]) == 0
    assert captured["args"].no_build is True


# ------------------------- port-002: the composer's integer laws
sys.path.insert(0, os.path.join(HERE, "splash"))
import compose  # noqa: E402  the check-side splash composer


def _words(n):
    rng = np.random.default_rng(1234 + n)
    r = rng.integers(0, 32, 1000)
    g = rng.integers(0, 32, 1000)
    b = rng.integers(0, 32, 1000)
    return (r | (g << 5) | (b << 10)).astype(np.uint16)


def test_compose_rgb555_swap_is_involutive():
    for w in _words(0):
        swapped = compose.to_rgb555(np.array([w], dtype=np.uint16))[0]
        back = int(compose.to_rgb555(np.array(
            [compose.to_rgb555(np.array([w], dtype=np.uint16))[0]],
            dtype=np.uint16))[0])
        # SNES word r|g<<5|b<<10 -> port r<<10|g<<5|b and back
        r, g, b = w & 31, (w >> 5) & 31, (w >> 10) & 31
        assert swapped == (r << 10) | (g << 5) | b
        assert back == (b << 10) | (g << 5) | r


def test_compose_rgba8_bit_replication_is_exact():
    """channel >> 3 of the raw stream recovers the 5-bit value exactly —
    the law the measure's readback scoring relies on"""
    words = _words(1)
    img = compose.to_rgb555(words)
    rgba = compose.to_rgba8(img)
    r5 = (rgba[..., 0].astype(np.uint16) >> 3)
    g5 = (rgba[..., 1].astype(np.uint16) >> 3)
    b5 = (rgba[..., 2].astype(np.uint16) >> 3)
    assert np.array_equal(r5, img >> 10)
    assert np.array_equal(g5, (img >> 5) & 31)
    assert np.array_equal(b5, img & 31)
    assert np.all(rgba[..., 3] == 255)


def _blend_scalar(x, y, halve):
    """bsnes screen.cpp blend (addition), scalar reference"""
    if not halve:
        s = x + y
        carry = (s - ((x ^ y) & 0x0421)) & 0x8420
        return (s - carry) | (carry - (carry >> 5))
    return (x + y - ((x ^ y) & 0x0421)) >> 1


def test_compose_blend_matches_scalar_bsnes_law():
    xs, ys = _words(2), _words(3)
    for halve in (False, True):
        got = compose.blend_add(xs, ys, halve)
        want = np.array([_blend_scalar(int(x), int(y), halve)
                         for x, y in zip(xs, ys)], dtype=np.uint16)
        assert np.array_equal(got, want)
        assert np.all(got <= 0x7FFF)  # the addition saturates at 15 bits


def test_compose_blend_with_fixed_zero_nohalve_is_identity():
    """the no-halve rule with fixed colour 0 keeps the above pixel: this is
    why an un-exercised rule cannot change the image"""
    xs = _words(4)
    zeros = np.zeros_like(xs)
    assert np.array_equal(compose.blend_add(xs, zeros, False), xs)
    # and why dropping the rule WOULD matter wherever it is exercised
    assert not np.array_equal(compose.blend_add(xs, zeros, True),
                              compose.blend_add(xs, zeros, False))
