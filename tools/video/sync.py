"""Line up the phone recordings by the clock in each phone's status bar.

scrcpy only writes a frame when the screen changes, so a file's t=0 is its first
change, not the moment recording started. The status-bar clock gives a shared
time base: where the minute rolls over in a file we know the exact time of day
of that file time. Both phones keep network time, so this lines them up to a
fraction of a second.

  python3 tools/video/sync.py                  -> docs/video/work/sync.json
  {"B10_oppo.mp4": {"off": 83412.25, "rollovers": [[t, "23:17"], ...]}, ...}
  time of day (s) = file time + off  (after midnight counts as 24:xx)
"""
import json
import pathlib
import re
import subprocess
import sys
import tempfile

import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[2] / "docs" / "video"
# Clock digits in the status bar (x, y, w, h) at the phone's native size.
CLOCK = {"oppo": (24, 20, 76, 32), "a73": (60, 38, 112, 42)}
FPS = 4


def frames(path, box):
    x, y, w, h = box
    out = subprocess.run(["ffmpeg", "-v", "error", "-i", str(path), "-vf", f"fps={FPS},crop={w}:{h}:{x}:{y},format=gray",
                          "-f", "rawvideo", "-"], capture_output=True, check=True).stdout
    return np.frombuffer(out, np.uint8).reshape(-1, h, w)


def ocr(img, who):
    with tempfile.TemporaryDirectory() as d:
        raw = pathlib.Path(d) / "c.gray"
        png = pathlib.Path(d) / "c.png"
        raw.write_bytes(img.tobytes())
        h, w = img.shape
        subprocess.run(["convert", "-size", f"{w}x{h}", "-depth", "8", f"gray:{raw}", "-resize", "400%",
                        "-negate", str(png)], check=True)
        txt = subprocess.run(["tesseract", str(png), "-", "--psm", "7", "-c", "tessedit_char_whitelist=0123456789:"],
                             capture_output=True, text=True).stdout
    m = re.search(r"(\d{1,2}):?(\d{2})", txt)
    if not m:
        return None
    h, mi = int(m.group(1)), int(m.group(2))
    if who == "a73":  # 12-hour clock; every take is between 21:00 and 01:00
        h = 24 if h == 12 else h + 12
    elif h < 12:
        h += 24  # after midnight
    return h * 60 + mi


def analyse(path, who):
    f = frames(path, CLOCK[who]).astype(np.int16)
    if len(f) < 2:
        return None
    diff = np.abs(f[1:] - f[:-1]).mean(axis=(1, 2))
    rolls = []
    for i in np.nonzero(diff > 6)[0]:
        a, b = ocr(f[i].astype(np.uint8), who), ocr(f[i + 1].astype(np.uint8), who)
        if a is not None and b is not None and b == a + 1:
            rolls.append(((i + 1) / FPS, b))
    any_minute = ocr(f[len(f) // 2].astype(np.uint8), who)
    offs = [m * 60 - t for t, m in rolls]
    return {"off": float(np.median(offs)) if offs else None,
            "rollovers": [[t, f"{m // 60 % 24:02d}:{m % 60:02d}"] for t, m in rolls],
            "mid_minute": any_minute, "frames": len(f)}


def main():
    out = {}
    for p in sorted((ROOT / "raw").glob("B*_*.mp4")):
        who = "oppo" if p.stem.endswith("oppo") else "a73"
        r = analyse(p, who)
        out[p.name] = r
        print(p.name, r and {k: r[k] for k in ("off", "rollovers")}, file=sys.stderr)
    (ROOT / "work" / "sync.json").write_text(json.dumps(out, indent=1))


if __name__ == "__main__":
    main()
