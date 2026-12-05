"""Cut the demo video from the raw takes (docs/video/script.md, takes in docs/video/takes.md).

  python3 tools/video/edit.py            -> docs/video/out/hordeos_demo_1080p.mp4, _720p.mp4, .srt
  python3 tools/video/edit.py --only B10  (render one segment to work/seg/ to check it)

How it fits together:
- Every take is two scrcpy files (+ a laptop grab for B12). scrcpy writes a frame
  only when the screen changes, so each file starts at its own first change. The
  per-take DELAY (s from the recorder start to the file's t=0) comes from the
  status-bar clocks (tools/video/sync.py) and is checked against an event both
  phones show (a finding, a pop-up); the Oppo's clock runs ~6.8 s ahead of the A73.
- A part is a window of real time in one take ("wall" = seconds since the take's
  recorder started). Inside a part nothing is sped up or cut. Parts of a segment
  are joined with hard cuts; segments with 0.3 s crossfades.
- Blur boxes are in each phone's native pixels and in its own file time.
- Captions are the voiceover text, split at sentence/comma breaks and timed by
  length across the cleaned clip.
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2] / "docs" / "video"
RAW, WORK, OUT, CARDS = ROOT / "raw", ROOT / "work", ROOT / "out", ROOT / "cards"
SEG = WORK / "seg"
FONTS = WORK / "fonts"
F_TITLE = FONTS / "Geist-SemiBold.otf"
F_LABEL = FONTS / "Geist-Medium.otf"
BG = "0x09090B"
W, H, FPS = 1920, 1080, 30
PH = 880          # phone height on screen
PY = 100          # phone top
XF = 0.3          # crossfade between segments

# Seconds from a take's recorder start to each file's first frame.
DELAY = {
    "B04": {"oppo": 0, "a73": 0},
    "B05": {"oppo": 75.85, "a73": 1.4},
    "B06": {"oppo": 35.88, "a73": 2.93},
    "B07": {"oppo": 0, "a73": 0},
    "B08": {"oppo": 1.0, "a73": 1.5},
    "B10": {"oppo": 2.7, "a73": 1.63},
    "B12": {"oppo": 1.0, "a73": 1.5, "laptop": 0.3},
    "B13": {"oppo": 1.9, "a73": 1.5},
    "B14": {"oppo": 0, "a73": 0},
    "B15": {"oppo": 1.0, "a73": 1.52},
    "B16": {"oppo": 1.2, "a73": 2.0},
    "B17": {"oppo": 0, "a73": 3.69},
    "B17_t2": {"oppo": 0, "a73": 0.35},
    "B19": {"oppo": 28.3, "a73": 0.24},
    "B20_t2": {"oppo": 1.19, "a73": 0.19},
}

# Blur boxes: (x, y, w, h, from, to) in native pixels and file seconds.
INVITE = (60, 760, 960, 1410)
BLUR = {
    ("B05", "a73"): [(*INVITE, 18, 999)],                       # join QR + code + IP on the invite sheet
    ("B05", "oppo"): [(0, 60, 720, 1190, 5.0, 18.0)],           # the QR in the Oppo's scanner view
    ("B12", "a73"): [(185, 1476, 245, 60, 30, 999), (185, 1772, 245, 60, 30, 999)],  # attacker IP in Events
    ("B12", "laptop"): [(50, 84, 990, 28, 0, 999), (175, 136, 165, 30, 0, 999),
                        (175, 240, 165, 30, 0, 999), (48, 368, 145, 58, 0, 999)],   # IPs + mesh id
    ("B16", "a73"): [(450, 960, 560, 150, 51.0, 999)],         # SOS location (Where)
    ("B17_t2", "a73"): [(390, 1236, 630, 96, 8.3, 999)],       # SOS location on the Console card
}


def vo(n):
    return WORK / "vo" / f"VO-{n}.wav"


def slide(n):
    return CARDS / (f"slide-{n:02d}.png" if isinstance(n, int) else f"slide-{n}.png")


LAPTOP_CAP = "Person shown on a laptop screen for this demo"

# Segments in order. Parts: {"slide": n, "dur": s} or {"take": t, "w": (w0, w1)}.
SEGMENTS = [
    dict(id="B01", parts=[dict(slide=2, dur=13.9)], vo=[("01", 0.4)]),
    dict(id="B02", parts=[dict(slide=4, dur=13.1)], vo=[("02", 0.4)]),
    dict(id="B03", parts=[dict(slide=1, dur=12.1)], vo=[("03", 0.4)]),
    dict(id="B04", title="Setup", parts=[dict(slide=5, dur=6.0), dict(take="B04", w=(0, 16.4))], vo=[("04", 0.4)]),
    dict(id="B05", title="Join", parts=[dict(take="B05", w=(5, 9)), dict(take="B05", w=(82, 96))], vo=[("05", 0.4)]),
    dict(id="B06", title="Consent", parts=[dict(take="B06", w=(43.9, 56.4))], vo=[("06", 0.4)]),
    dict(id="B07", title="Roles", parts=[dict(take="B07", w=(0, 18.2))], vo=[("07", 0.4)]),
    dict(id="B08", title="Goal to plan", parts=[dict(take="B08", w=(10.5, 18)), dict(take="B08", w=(43, 45.8))],
         vo=[("08", 0.4)]),
    dict(id="B09", title="Person found", caption=LAPTOP_CAP,
         parts=[dict(take="B08", w=(296, 306)), dict(take="B08", w=(325, 333))], vo=[("09", 0.4)]),
    dict(id="B10", title="Leader recovery",
         parts=[dict(take="B10", w=(3.5, 13)), dict(take="B10", w=(18.7, 22)), dict(take="B10", w=(31, 36))],
         vo=[("10", 0.4)]),
    dict(id="B12", title="Rejected message", laptop=True,
         parts=[dict(take="B12", w=(2.5, 12)), dict(take="B12", w=(31, 37))], vo=[("12", 0.4)]),
    dict(id="B13", title="Horde message", parts=[dict(take="B13", w=(17.5, 27))], vo=[("13", 0.4)]),
    dict(id="B14", title="Horde radar", parts=[dict(take="B14", w=(0, 11.6))], vo=[("14", 0.4)]),
    dict(id="B15", title="Goal to Beacon", parts=[dict(take="B15", w=(9, 17)), dict(take="B15", w=(31.5, 34.6))],
         vo=[("15", 0.4)]),
    dict(id="B16", title="SOS",
         parts=[dict(take="B16", w=(19.5, 22.5)), dict(take="B16", w=(35, 39.5)), dict(take="B16", w=(47.5, 57))],
         vo=[("16", 0.4)]),
    dict(id="B17", title="Finder",
         parts=[dict(take="B17", w=(116.69, 130.69), oppo_note=["Across the room,", "sending SOS"]),
                dict(take="B17_t2", w=(6, 13)), dict(take="B17_t2", w=(19.5, 24.5))],
         vo=[("17", 10.8)]),
    dict(id="B18", title="SOS out", parts=[dict(take="B17_t2", w=(24.5, 34.5))], vo=[("18B", 0.4)]),
    dict(id="B19", title="Ears",
         parts=[dict(take="B19", w=(52, 60)), dict(take="B19", w=(69.5, 77)), dict(take="B19", w=(88.5, 95))],
         vo=[("19", 0.4)]),
    dict(id="B20", title="Seek", caption=LAPTOP_CAP,
         parts=[dict(take="B20_t2", w=(1.5, 12)), dict(take="B20_t2", w=(33, 39)), dict(take="B20_t2", w=(44, 52)),
                dict(take="B20_t2", w=(64.5, 72))],
         vo=[("20", 0.4)]),
    dict(id="B21", parts=[dict(slide=13, dur=20.3)], vo=[("21", 0.4)]),
    dict(id="B22", parts=[dict(slide=8, dur=14.4)], vo=[("22", 0.4)]),
    # slide 18 without its GitHub / demo-link placeholder lines (cards/slide-18-clean.png)
    dict(id="B23", parts=[dict(slide="18-clean", dur=8.0)], vo=[("23", 0.4)]),
]


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        sys.stderr.write(" ".join(map(str, cmd))[:3000] + "\n" + r.stderr[-3000:])
        raise SystemExit(1)
    return r


def dur_of(p):
    return float(run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(p)]).stdout)


def esc(s):
    # drawtext text escaping
    return s.replace("\\", "\\\\").replace(":", "\\:").replace("'", "’").replace("%", "\\%")


def text(s, font, size, x, y, color="white"):
    return f"drawtext=fontfile='{font}':text='{esc(s)}':fontsize={size}:fontcolor={color}:x={x}:y={y}"


def source_chain(label_in, take, who, f0, f1, label_out, height, crop=None, width=None):
    """fps 30, blur boxes, hold the last frame, cut [f0, f1] (file time), scale."""
    ch = [f"[{label_in}]fps={FPS}"]
    parts = []
    k = 0
    cur = "s0"
    parts.append(",".join(ch) + f"[{label_out}_{cur}]")
    for (x, y, w, h, a, b) in BLUR.get((take, who), []):
        x, y, w, h = x // 2 * 2, y // 2 * 2, (w + 1) // 2 * 2, (h + 1) // 2 * 2  # even, for 4:2:0 chroma
        k += 1
        nxt = f"s{k}"
        parts.append(f"[{label_out}_{cur}]format=yuv444p,split[{label_out}_m{k}][{label_out}_b{k}]")
        parts.append(f"[{label_out}_b{k}]crop={w}:{h}:{x}:{y},gblur=sigma={60 if w * h > 150000 else 14}:steps=3[{label_out}_bb{k}]")
        parts.append(f"[{label_out}_m{k}][{label_out}_bb{k}]overlay={x}:{y}:enable='between(t,{a},{b})'[{label_out}_{nxt}]")
        cur = nxt
    pre = max(0.0, -f0)
    tail = [f"tpad=stop_mode=clone:stop_duration=120", f"trim=start={max(0.0, f0):.3f}:end={f1:.3f}",
            "setpts=PTS-STARTPTS"]
    if pre:
        tail.append(f"tpad=start_mode=clone:start_duration={pre:.3f}")
    if crop:
        tail.append("crop=%d:%d:%d:%d" % crop)  # w:h:x:y
    # phones: fit an 880x880 box, so a phone that turns to landscape (the A73 on relaunch) still fits
    tail.append(f"scale={width}:-2" if width else
                f"scale={height}:{height}:force_original_aspect_ratio=decrease:force_divisible_by=2:eval=frame")
    tail.append("setsar=1")
    parts.append(f"[{label_out}_{cur}]" + ",".join(tail) + f"[{label_out}]")
    return parts


def render_part(seg, i, part, out):
    if "slide" in part:
        run(["ffmpeg", "-v", "error", "-y", "-loop", "1", "-framerate", str(FPS), "-t", f"{part['dur']:.3f}",
             "-i", str(slide(part["slide"])), "-vf", f"scale={W}:{H},format=yuv420p,setsar=1",
             "-c:v", "libx264", "-preset", "veryfast", "-crf", "12", "-r", str(FPS), str(out)])
        return part["dur"]
    take = part["take"]
    w0, w1 = part["w"]
    d = w1 - w0
    laptop = seg.get("laptop")
    note = part.get("oppo_note")
    ins = ["-f", "lavfi", "-t", f"{d:.3f}", "-i", f"color=c={BG}:s={W}x{H}:r={FPS}"]
    fil = []
    srcs = [] if note else ["oppo"]
    srcs.append("a73")
    if laptop:
        srcs.append("laptop")
    labels = {}
    for n, who in enumerate(srcs, start=1):
        f = RAW / f"{take}_{who}.{'mkv' if who == 'laptop' else 'mp4'}"
        f0 = w0 - DELAY[take][who]
        f1 = w1 - DELAY[take][who]
        ss = max(0.0, f0 - 60)
        ins += ["-ss", f"{ss:.3f}", "-copyts", "-i", str(f)]
        if who == "laptop":
            fil += source_chain(f"{n}:v", take, who, f0, f1, who, None, crop=(1280, 420, 0, 30), width=800)
        else:
            fil += source_chain(f"{n}:v", take, who, f0, f1, who, PH)
        labels[who] = who
    # layout
    ox, ax = (300, 1620) if laptop else (480, 1440)
    chain = "[0:v]"
    steps = []
    if note:
        # The Oppo's recording link dropped when it went across the room; say so instead of a frozen frame.
        bw, bx = 417, ox - 208
        steps.append(f"drawbox=x={bx}:y={PY}:w={bw}:h={PH}:color=0x18181B:t=fill")
        steps.append(f"drawbox=x={bx}:y={PY}:w={bw}:h={PH}:color=0x3F3F46:t=2")
        for j, line in enumerate(note):
            steps.append(text(line, F_LABEL, 30, f"{ox}-tw/2", PY + PH // 2 - 40 + j * 44, "0xD4D4D8"))
    fil.append(chain + (",".join(steps) if steps else "null") + "[bg0]")
    cur = "bg0"
    if not note:
        fil.append(f"[{cur}][oppo]overlay=x={ox}-w/2:y={PY}+({PH}-h)/2[bg1]")
        cur = "bg1"
    fil.append(f"[{cur}][a73]overlay=x={ax}-w/2:y={PY}+({PH}-h)/2[bg2]")
    cur = "bg2"
    if laptop:
        fil.append(f"[{cur}][laptop]overlay=x=960-w/2:y=360[bg3]")
        cur = "bg3"
    over = [text("Oppo A11k", F_LABEL, 26, f"{ox}-tw/2", 64, "0xA1A1AA"),
            text("Galaxy A73", F_LABEL, 26, f"{ax}-tw/2", 64, "0xA1A1AA")]
    if laptop:
        over.append(text("Laptop outside the horde (no key)", F_LABEL, 24, "960-tw/2", 320, "0xA1A1AA"))
    if seg.get("title"):
        over.append(text(seg["title"], F_TITLE, 34, 40, 16))
    if seg.get("caption"):
        over.append(f"drawtext=fontfile='{F_LABEL}':text='{esc(seg['caption'])}':fontsize=24:fontcolor=0xFACC15:"
                    f"x=960-tw/2:y=26:box=1:boxcolor=0x09090BCC:boxborderw=8")
    over.append("format=yuv420p")
    fil.append(f"[{cur}]" + ",".join(over) + "[v]")
    run(["ffmpeg", "-v", "error", "-y", *ins, "-filter_complex", ";".join(fil), "-map", "[v]", "-t", f"{d:.3f}",
         "-c:v", "libx264", "-preset", "veryfast", "-crf", "12", "-r", str(FPS), str(out)])
    return d


def render_segment(seg):
    SEG.mkdir(parents=True, exist_ok=True)
    files, total = [], 0.0
    for i, p in enumerate(seg["parts"]):
        f = SEG / f"{seg['id']}_{i}.mp4"
        total += render_part(seg, i, p, f)
        files.append(f)
    lst = SEG / f"{seg['id']}.txt"
    lst.write_text("".join(f"file '{f}'\n" for f in files))
    out = SEG / f"{seg['id']}.mp4"
    run(["ffmpeg", "-v", "error", "-y", "-f", "concat", "-safe", "0", "-i", str(lst), "-c", "copy", str(out)])
    need = max(off + dur_of(vo(n)) + 0.6 for n, off in seg["vo"])
    if total + 1e-3 < need:
        print(f"WARNING {seg['id']}: footage {total:.1f} s < voice {need:.1f} s", file=sys.stderr)
    return out, total


# ---- captions -------------------------------------------------------------------------
def vo_text():
    t = (ROOT / "script.md").read_text()
    res = {}
    for m in re.finditer(r"^VO-(\w+) (?:\([^)]*\) )?(.+)$", t, re.M):
        res[m.group(1)] = m.group(2).strip()
    return res


def chunks(s, maxc=64):
    """Split at sentence ends, then commas, so each caption fits one line."""
    out = []
    for sent in re.split(r"(?<=[.?!])\s+", s):
        while len(sent) > maxc:
            cut = max((m.end() for m in re.finditer(r"[,;] ", sent[:maxc + 1])), default=0)
            if cut < 20:
                cut = sent.rfind(" ", 0, maxc) + 1
            out.append(sent[:cut].strip())
            sent = sent[cut:].strip()
        if sent:
            out.append(sent)
    return out


def captions(timeline):
    texts = vo_text()
    cues = []
    for t0, n in timeline:
        d = dur_of(vo(n))
        s, e = t0 + 0.3, t0 + d - 0.3  # clips keep 0.3 s of silence at each end
        cs = chunks(texts[n])
        total = sum(len(c) for c in cs)
        t = s
        for c in cs:
            dt = (e - s) * len(c) / total
            cues.append((t, t + dt, c))
            t += dt
    return cues


def ts(t, sep=","):
    h, r = divmod(t, 3600)
    m, s = divmod(r, 60)
    return f"{int(h):02d}:{int(m):02d}:{int(s):02d}{sep}{int(round((s % 1) * 1000)):03d}"


def write_srt(cues, path):
    path.write_text("".join(f"{i}\n{ts(a)} --> {ts(b)}\n{c}\n\n" for i, (a, b, c) in enumerate(cues, 1)))


def write_ass(cues, path):
    def at(t):
        h, r = divmod(t, 3600)
        m, s = divmod(r, 60)
        return f"{int(h)}:{int(m):02d}:{s:05.2f}"
    head = f"""[Script Info]
ScriptType: v4.00+
PlayResX: {W}
PlayResY: {H}
WrapStyle: 0

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Cap,Geist Medium,38,&H00FFFFFF,&H00FFFFFF,&H40000000,&H40000000,0,0,0,0,100,100,0,0,3,10,0,2,80,80,24,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
"""
    path.write_text(head + "".join(f"Dialogue: 0,{at(a)},{at(b)},Cap,,0,0,0,,{c}\n" for a, b, c in cues))


# ---- audio ----------------------------------------------------------------------------
def build_audio(timeline, total, path):
    ins, fil, labels = [], [], []
    for i, (t0, n) in enumerate(timeline):
        ins += ["-i", str(vo(n))]
        ms = int(round(t0 * 1000))
        fil.append(f"[{i}:a]aresample=48000,adelay={ms}:all=1[v{i}]")
        labels.append(f"[v{i}]")
    k = len(timeline)
    fil.append("".join(labels) + f"amix=inputs={k}:normalize=0:dropout_transition=0,apad,atrim=0:{total:.3f}[voice]")
    # music: the synthesized pad twice with a crossfade (long enough), about -22 LUFS, ducked under the voice
    pad = WORK / "pad.wav"
    ins += ["-i", str(pad), "-i", str(pad)]
    fil.append(f"[{k}:a][{k + 1}:a]acrossfade=d=6,aresample=48000,volume=8dB,atrim=0:{total:.3f},"
               f"afade=t=in:d=2,afade=t=out:st={total - 4:.3f}:d=4[mus]")
    fil.append("[voice]asplit[vo1][vo2]")
    fil.append("[mus][vo2]sidechaincompress=threshold=0.02:ratio=6:attack=30:release=600:makeup=1[duck]")
    fil.append("[vo1][duck]amix=inputs=2:normalize=0[mix]")
    pre = path.with_suffix(".pre.wav")
    run(["ffmpeg", "-v", "error", "-y", *ins, "-filter_complex", ";".join(fil), "-map", "[mix]",
         "-ar", "48000", "-ac", "2", "-c:a", "pcm_s24le", str(pre)])
    err = run(["ffmpeg", "-hide_banner", "-nostats", "-i", str(pre), "-af",
               "loudnorm=I=-14:TP=-1.5:LRA=11:print_format=json", "-f", "null", "-"]).stderr
    m = json.loads(err[err.rindex("{"):err.rindex("}") + 1])
    ln = (f"loudnorm=I=-14:TP=-1.5:LRA=11:measured_I={m['input_i']}:measured_TP={m['input_tp']}:"
          f"measured_LRA={m['input_lra']}:measured_thresh={m['input_thresh']}:offset={m['target_offset']}:linear=true")
    run(["ffmpeg", "-v", "error", "-y", "-i", str(pre), "-af", ln, "-ar", "48000", "-c:a", "pcm_s24le", str(path)])


def main():
    only = sys.argv[sys.argv.index("--only") + 1] if "--only" in sys.argv else None
    segs = [s for s in SEGMENTS if not only or s["id"] == only]
    rendered = []
    for s in segs:
        f, d = render_segment(s)
        rendered.append((s, f, d))
        print(f"{s['id']}: {d:.1f} s", file=sys.stderr)
    if only:
        return
    # timeline with crossfades
    starts, t = [], 0.0
    for s, f, d in rendered:
        starts.append(t)
        t += d - XF
    total = t + XF
    timeline = [(st + off, n) for (s, f, d), st in zip(rendered, starts) for n, off in s["vo"]]
    OUT.mkdir(parents=True, exist_ok=True)
    cues = captions(timeline)
    srt = OUT / "hordeos_demo_1080p.srt"
    write_srt(cues, srt)
    ass = WORK / "captions.ass"
    write_ass(cues, ass)
    audio = WORK / "mix.wav"
    build_audio(timeline, total, audio)
    # video: crossfade chain + captions
    ins, fil = [], []
    for i, (s, f, d) in enumerate(rendered):
        ins += ["-i", str(f)]
    prev = "0:v"
    for i in range(1, len(rendered)):
        off = starts[i]
        fil.append(f"[{prev}][{i}:v]xfade=transition=fade:duration={XF}:offset={off:.3f}[x{i}]")
        prev = f"x{i}"
    fil.append(f"[{prev}]subtitles='{ass}':fontsdir='{FONTS}',format=yuv420p[v]")
    n = len(rendered)
    final = OUT / "hordeos_demo_1080p.mp4"
    run(["ffmpeg", "-v", "error", "-y", *ins, "-i", str(audio), "-filter_complex", ";".join(fil),
         "-map", "[v]", "-map", f"{n}:a", "-c:v", "libx264", "-preset", "slow", "-crf", "18", "-r", str(FPS),
         "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", "-t", f"{total:.3f}", str(final)])
    run(["ffmpeg", "-v", "error", "-y", "-i", str(final), "-vf", "scale=1280:720", "-c:v", "libx264", "-preset",
         "medium", "-crf", "23", "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart",
         str(OUT / "hordeos_demo_720p_preview.mp4")])
    (WORK / "timeline.json").write_text(json.dumps(
        [{"id": s["id"], "start": round(st, 2), "dur": round(d, 2)} for (s, f, d), st in zip(rendered, starts)], indent=1))
    print(f"total {total:.1f} s", file=sys.stderr)


if __name__ == "__main__":
    main()
