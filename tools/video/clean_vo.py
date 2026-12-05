"""Clean the demo video's voiceover clips (docs/video/vo/*.m4a -> docs/video/work/vo/*.wav).

Per clip, originals untouched:
  1. trim leading/trailing silence, keeping 0.3 s at each end
  2. high-pass 80 Hz (rumble, handling noise)
  3. conservative FFT noise reduction (8 dB, noise floor measured per clip)
  4. gentle de-ess
  5. light compression (2:1 above -21 dB)
  6. two-pass loudnorm to -16 LUFS, true peak -1.5 dBTP
Then prints before/after loudness, duration and noise floor.

Usage: python3 tools/video/clean_vo.py [docs/video]
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "docs/video")
SRC, OUT = ROOT / "vo", ROOT / "work" / "vo"
TRIM = ("silenceremove=start_periods=1:start_threshold=-42dB:start_silence=0.3:detection=rms,"
        "areverse,silenceremove=start_periods=1:start_threshold=-42dB:start_silence=0.3:detection=rms,areverse")


def run(args):
    return subprocess.run(args, capture_output=True, text=True, check=True).stderr


def floor_db(path):
    err = run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(path), "-af",
               "astats=metadata=0:measure_overall=Noise_floor", "-f", "null", "-"])
    m = re.findall(r"Noise floor dB: (-?[\d.]+)", err)
    return float(m[-1]) if m else -60.0


def loudness(path):
    err = run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(path), "-af", "ebur128=peak=true", "-f", "null", "-"])
    i = re.findall(r"I:\s+(-?[\d.]+) LUFS", err)
    tp = re.findall(r"Peak:\s+(-?[\d.]+) dBFS", err)
    return float(i[-1]), float(tp[-1])


def duration(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
                         capture_output=True, text=True, check=True).stdout
    return float(out)


def clean(src, dst):
    nf = max(-80.0, min(-20.0, floor_db(src)))
    pre = f"{TRIM},highpass=f=80,afftdn=nr=8:nf={nf:.0f},deesser=i=0.25:m=0.5:f=0.5,"\
          "acompressor=threshold=-21dB:ratio=2:attack=15:release=200:makeup=1"
    # loudnorm pass 1: measure
    err = run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(src), "-af",
               f"{pre},loudnorm=I=-16:TP=-1.5:LRA=11:print_format=json", "-f", "null", "-"])
    m = json.loads(err[err.rindex("{"):err.rindex("}") + 1])
    ln = (f"loudnorm=I=-16:TP=-1.5:LRA=11:measured_I={m['input_i']}:measured_TP={m['input_tp']}:"
          f"measured_LRA={m['input_lra']}:measured_thresh={m['input_thresh']}:offset={m['target_offset']}:linear=true")
    run(["ffmpeg", "-hide_banner", "-nostats", "-y", "-i", str(src), "-af", f"{pre},{ln}",
         "-ar", "48000", "-ac", "1", "-c:a", "pcm_s24le", str(dst)])
    return nf


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    print(f"{'clip':7} {'in LUFS':>7} {'in s':>6} {'floor':>6} | {'out LUFS':>8} {'TP':>5} {'out s':>6} {'floor':>6}")
    for src in sorted(SRC.glob("VO-*.m4a")):
        dst = OUT / (src.stem + ".wav")
        i0, _ = loudness(src)
        nf = clean(src, dst)
        i1, tp1 = loudness(dst)
        print(f"{src.stem:7} {i0:7.1f} {duration(src):6.1f} {nf:6.0f} | {i1:8.1f} {tp1:5.1f} {duration(dst):6.1f} {floor_db(dst):6.0f}")


if __name__ == "__main__":
    main()
