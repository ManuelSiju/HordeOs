"""Record a beat on both phones at once with scrcpy (docs/video/script.md).

  rec = Rec("B05"); rec.start(); ... drive the phones ...; rec.stop()

Writes docs/video/raw/<beat>_oppo.mp4 and <beat>_a73.mp4 (+ <beat>_laptop.mkv
when laptop=True) and appends the wall-clock start of each file to
docs/video/raw/<beat>_times.json, so the edit can line the two phones up (then
fine-tuned on an event both screens show).
"""
import json
import os
import pathlib
import signal
import subprocess
import time

ROOT = pathlib.Path(__file__).resolve().parents[2] / "docs" / "video" / "raw"
SCRCPY = os.path.expanduser("~/.local/opt/scrcpy/scrcpy")
ENV = dict(os.environ, ADB="/home/x4alpha/Android/Sdk/platform-tools/adb")
PHONES = {"oppo": "192.168.1.9:5555", "a73": "192.168.1.6:5555"}
USB = {"oppo": "SSE6HQ5SWCAAGIAU", "a73": "RZCW11V6TLT"}


def _serials():
    """USB when the phone is plugged in (Wi-Fi adb stalls when the owner walks away), else Wi-Fi."""
    out = subprocess.run([ENV["ADB"], "devices"], capture_output=True, text=True).stdout
    live = {l.split()[0] for l in out.splitlines()[1:] if l.endswith("device")}
    return {who: (USB[who] if USB[who] in live else ip) for who, ip in PHONES.items()}


class Rec:
    def __init__(self, beat, take=1, laptop=False):
        self.beat, self.take, self.laptop = beat, take, laptop
        self.procs, self.times = {}, {}
        ROOT.mkdir(parents=True, exist_ok=True)

    def name(self, who, ext="mp4"):
        t = "" if self.take == 1 else f"_t{self.take}"
        return ROOT / f"{self.beat}{t}_{who}.{ext}"

    def start(self):
        for who, serial in PHONES.items():
            out = self.name(who)
            self.procs[who] = subprocess.Popen(
                [SCRCPY, "-s", serial, "--no-window", "--no-audio", "--max-fps", "30", "--video-bit-rate", "12M",
                 "--record", str(out)],
                stdout=subprocess.DEVNULL, stderr=open(str(out) + ".log", "w"), env=ENV)
            self.times[who] = time.time()
        if self.laptop:
            out = self.name("laptop", "mkv")
            self.procs["laptop"] = subprocess.Popen(
                ["ffmpeg", "-v", "error", "-y", "-f", "x11grab", "-framerate", "30", "-i", ":0",
                 "-c:v", "libx264", "-preset", "ultrafast", "-crf", "18", str(out)],
                stdin=subprocess.PIPE, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            self.times["laptop"] = time.time()
        time.sleep(1.5)  # scrcpy needs a moment before the first frame
        return self

    def mark(self, label):
        """Note the wall-clock time of an action (e.g. 'tap Start'), for the edit."""
        self.times.setdefault("marks", []).append([label, time.time()])

    def stop(self):
        time.sleep(0.8)
        for who, p in self.procs.items():
            if who == "laptop":
                try:
                    p.communicate(b"q", timeout=10)
                except Exception:
                    p.kill()
            else:
                p.send_signal(signal.SIGINT)  # scrcpy finalises the mp4 on SIGINT
        for p in self.procs.values():
            try:
                p.wait(timeout=15)
            except subprocess.TimeoutExpired:
                p.kill()
        self.times["stop"] = time.time()
        t = "" if self.take == 1 else f"_t{self.take}"
        (ROOT / f"{self.beat}{t}_times.json").write_text(json.dumps(self.times, indent=1))
        return {who: self.name(who, "mkv" if who == "laptop" else "mp4") for who in self.procs}


# ---- command line: recordings that span several commands -------------------------
#   python3 tools/video/rec.py start B06 [--laptop] [--take 2]
#   python3 tools/video/rec.py mark B06 "Oppo taps Camera"
#   python3 tools/video/rec.py stop B06
def _state(beat):
    return ROOT / f".{beat}.state.json"


def cli(argv):
    import sys as _s
    cmd, beat = argv[0], argv[1]
    take = int(argv[argv.index("--take") + 1]) if "--take" in argv else 1
    st = _state(beat)
    if cmd == "start":
        r = Rec(beat, take=take, laptop="--laptop" in argv)
        # Detached children: they keep recording after this command returns.
        for who, serial in _serials().items():
            out = r.name(who)
            p = subprocess.Popen([SCRCPY, "-s", serial, "--no-window", "--no-audio", "--max-fps", "30",
                                  "--video-bit-rate", "12M", "--record", str(out)],
                                 stdout=subprocess.DEVNULL, stderr=open(str(out) + ".log", "w"), env=ENV,
                                 start_new_session=True)
            r.procs[who] = p.pid
            r.times[who] = time.time()
        if r.laptop:
            out = r.name("laptop", "mkv")
            p = subprocess.Popen(["ffmpeg", "-v", "error", "-y", "-f", "x11grab", "-framerate", "30", "-i", ":0",
                                  "-c:v", "libx264", "-preset", "ultrafast", "-crf", "18", str(out)],
                                 stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                 start_new_session=True)
            r.procs["laptop"] = p.pid
            r.times["laptop"] = time.time()
        st.write_text(json.dumps({"take": take, "pids": r.procs, "times": r.times}))
        time.sleep(1.5)
        print(f"recording {beat} take {take}: {', '.join(r.procs)}")
    elif cmd == "mark":
        s = json.loads(st.read_text())
        s["times"].setdefault("marks", []).append([argv[2], time.time()])
        st.write_text(json.dumps(s))
    elif cmd == "stop":
        s = json.loads(st.read_text())
        time.sleep(0.8)
        for who, pid in s["pids"].items():
            try:
                os.kill(pid, signal.SIGINT)
            except ProcessLookupError:
                pass
        for _ in range(30):
            alive = []
            for pid in s["pids"].values():
                try:
                    os.kill(pid, 0)
                    alive.append(pid)
                except ProcessLookupError:
                    pass
            if not alive:
                break
            time.sleep(0.5)
        s["times"]["stop"] = time.time()
        t = "" if s["take"] == 1 else f"_t{s['take']}"
        (ROOT / f"{beat}{t}_times.json").write_text(json.dumps(s["times"], indent=1))
        st.unlink()
        for f in sorted(ROOT.glob(f"{beat}{t}_*.m*")):
            if f.suffix in (".mp4", ".mkv"):
                d = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(f)],
                                   capture_output=True, text=True).stdout.strip()
                print(f"{f.name}: {d} s")


if __name__ == "__main__":
    import sys
    cli(sys.argv[1:])
