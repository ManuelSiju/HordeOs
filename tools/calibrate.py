"""Calibration maths for `make sweep-calibrate` / `make seek-calibrate` (item 16).

Pure stdlib, no phones: devmesh.py records the numbers, this file turns them into
a score distribution, a suggested threshold, and (with --apply) writes that
threshold into the mission file's rule line, keeping every comment and the rest
of the file byte for byte.

Threshold rule (same for both missions):
  neg = scores that must NOT raise a Finding (empty scene / other people)
  pos = scores that SHOULD (a person in view / the same person)
  - If 90 % of pos is above every neg: the midpoint between the 10th percentile
    of pos and the highest neg (round up).
  - Otherwise the data overlap: highest neg + 1 (no false Findings in the
    recording), and the report says how many pos frames that misses.
  - Never below the detector's floor.
"""

from __future__ import annotations

import re


def percentile(sorted_vals: list[int], p: int) -> int:
    """Nearest-rank style used by the old devmesh output: index len*p//100."""
    if not sorted_vals:
        raise ValueError("no values")
    i = min(len(sorted_vals) - 1, (len(sorted_vals) * p) // 100)
    return sorted_vals[i]


def suggest(neg: list[int], pos: list[int], floor: int = 0) -> dict:
    """Suggested threshold and what it means on the recorded data."""
    if not neg or not pos:
        raise ValueError("need both phases recorded")
    neg, pos = sorted(neg), sorted(pos)
    lo_pos = percentile(pos, 10)
    hi_neg = neg[-1]
    if lo_pos > hi_neg:
        thr = (lo_pos + hi_neg + 1) // 2
        overlap = False
    else:
        thr = hi_neg + 1
        overlap = True
    thr = max(floor, min(100, thr))
    return {
        "threshold": thr,
        "overlap": overlap,
        "pos_hit_pct": sum(1 for x in pos if x >= thr) * 100 // len(pos),
        "neg_false_pct": sum(1 for x in neg if x >= thr) * 100 // len(neg),
        "pos_p10": lo_pos,
        "neg_max": hi_neg,
    }


def histogram(vals: list[int], width: int = 30, step: int = 10) -> list[str]:
    """Text histogram over 0..100 in `step` buckets: '60-69 ████ 12'."""
    if not vals:
        return ["  (no data)"]
    buckets = [0] * (100 // step + 1)
    for v in vals:
        buckets[max(0, min(100, int(v))) // step] += 1
    top = max(buckets) or 1
    lines = []
    for i, n in enumerate(buckets):
        lo = i * step
        label = f"{lo:3d}" if lo == 100 else f"{lo:3d}-{lo + step - 1:<3d}"
        lines.append(f"  {label:7s} {'█' * round(n * width / top):<{width}s} {n}")
    return lines


def set_min_confidence(text: str, tool: str, value: int, label: str | None = None) -> tuple[str, int]:
    """Rewrite `min_confidence: N` on the one rules line `{on: <tool>, ...}` (and
    `match: {label: <label>}` if given). Returns (new text, old value). Raises if
    there is not exactly one such line, so a wrong file is never half-edited."""
    if not 0 <= value <= 100:
        raise ValueError("threshold must be 0..100")
    pat = re.compile(r"^(\s*-\s*\{on:\s*" + re.escape(tool) + r"\b.*)$", re.M)
    lines = [m for m in pat.finditer(text)
             if label is None or re.search(r"match:\s*\{label:\s*" + re.escape(label) + r"\s*\}", m.group(1))]
    if len(lines) != 1:
        raise ValueError(f"expected one rule for {tool}{' / ' + label if label else ''}, found {len(lines)}")
    m = lines[0]
    line = m.group(1)
    mc = re.search(r"min_confidence:\s*(\d+)", line)
    if not mc:
        raise ValueError(f"rule for {tool} has no min_confidence")
    new_line = line[:mc.start(1)] + str(value) + line[mc.end(1):]
    return text[:m.start(1)] + new_line + text[m.end(1):], int(mc.group(1))


def report(kind: str, neg_name: str, neg: list[int], pos_name: str, pos: list[int], floor: int) -> dict:
    """Print both distributions and the suggestion; return suggest()'s dict."""
    for name, vals in ((neg_name, neg), (pos_name, pos)):
        print(f"\n{name}: {len(vals)} frames")
        for line in histogram(vals):
            print(line)
    s = suggest(neg, pos, floor)
    print(f"\nSuggested {kind} threshold: {s['threshold']} %")
    print(f"  {pos_name} frames at or above it: {s['pos_hit_pct']} %")
    print(f"  {neg_name} frames at or above it: {s['neg_false_pct']} %")
    if s["overlap"]:
        print("  The two sets overlap: chosen so the recording gives no false Findings; "
              "record more varied data or improve light/distance.")
    return s
