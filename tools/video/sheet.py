"""Contact sheet of one take (both phones), to pick edit windows.

  python3 tools/video/sheet.py B08 [--take 2] --from 280 --to 340 --step 4 --out /tmp/x.png

Top row Oppo, bottom row A73, one frame every STEP seconds of file time, each
labelled with its time in the file.
"""
import argparse
import pathlib
import subprocess

RAW = pathlib.Path(__file__).resolve().parents[2] / "docs" / "video" / "raw"
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"


def row(src, t0, t1, step, h=360):
    n = max(1, int((t1 - t0) / step) + 1)
    vf = (f"fps=1/{step}:start_time={t0},scale=-2:{h},pad=iw+6:ih+30:3:30:black,"
          f"drawtext=fontfile={FONT}:text='%{{pts\\:hms}}':x=6:y=6:fontsize=20:fontcolor=yellow,"
          f"tile={n}x1")
    return ["-ss", str(t0), "-t", str(t1 - t0 + 0.5), "-copyts", "-i", str(src)], vf, n


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("beat")
    ap.add_argument("--take", type=int, default=1)
    ap.add_argument("--from", dest="t0", type=float, default=0)
    ap.add_argument("--to", dest="t1", type=float, default=30)
    ap.add_argument("--step", type=float, default=3)
    ap.add_argument("--who", default="oppo,a73")
    ap.add_argument("--h", type=int, default=360)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    t = "" if a.take == 1 else f"_t{a.take}"
    rows = []
    for who in a.who.split(","):
        src = RAW / f"{a.beat}{t}_{who}.{'mkv' if who == 'laptop' else 'mp4'}"
        args, vf, _ = row(src, a.t0, a.t1, a.step, a.h)
        out = f"{a.out}.{who}.png"
        subprocess.run(["ffmpeg", "-v", "error", "-y", *args, "-vf", vf, "-frames:v", "1", out], check=True)
        rows.append(out)
    subprocess.run(["convert", "-background", "black", *rows, "-append", a.out], check=True)
    for r in rows:
        pathlib.Path(r).unlink()

if __name__ == "__main__":
    main()
