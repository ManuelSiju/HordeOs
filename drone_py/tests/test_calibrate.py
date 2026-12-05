"""tools/calibrate.py: threshold rule and the in-place mission-file edit (item 16)."""

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import calibrate  # noqa: E402
import pytest  # noqa: E402


def test_separated_data_gives_midpoint():
    neg = [0, 0, 31, 35, 42]          # empty scene, worst false alarm 42
    pos = [70, 72, 75, 80, 85, 88, 90, 91, 93, 95]
    s = calibrate.suggest(neg, pos, floor=30)
    assert s["threshold"] == (72 + 42 + 1) // 2 == 57
    assert not s["overlap"] and s["neg_false_pct"] == 0 and s["pos_hit_pct"] == 100


def test_overlap_means_no_false_findings_in_recording():
    neg = [10, 50, 66]
    pos = [40, 60, 70, 80]
    s = calibrate.suggest(neg, pos, floor=30)
    assert s["overlap"] and s["threshold"] == 67 and s["neg_false_pct"] == 0 and s["pos_hit_pct"] == 50


def test_floor_and_errors():
    assert calibrate.suggest([0], [1, 2], floor=30)["threshold"] == 30
    with pytest.raises(ValueError):
        calibrate.suggest([], [50])


def test_histogram_buckets():
    lines = calibrate.histogram([5, 15, 15, 100])
    assert len(lines) == 11 and lines[1].rstrip().endswith("2") and lines[10].rstrip().endswith("1")


def test_set_min_confidence_edits_only_that_rule():
    text = (ROOT / "missions" / "sweep.yaml").read_text()
    new, old = calibrate.set_min_confidence(text, "vision.detect", 57, "person")
    assert old == 60
    changed = [(a, b) for a, b in zip(text.splitlines(), new.splitlines()) if a != b]
    assert len(changed) == 1 and "min_confidence: 57" in changed[0][1] and "on: vision.detect" in changed[0][1]
    # mic rules (three lines, different labels) are untouched; ambiguous edits refuse.
    with pytest.raises(ValueError):
        calibrate.set_min_confidence(text, "mic.keywords", 70)
    seek = (ROOT / "missions" / "seek.yaml").read_text()
    new, old = calibrate.set_min_confidence(seek, "face.match", 64)
    assert old == 60 and "min_confidence: 64" in new
