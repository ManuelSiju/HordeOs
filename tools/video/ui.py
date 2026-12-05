"""Drive a phone's screen over adb for the demo video (docs/video/script.md).

Finds elements by their on-screen text (uiautomator dump), taps their centre,
types text, waits for text to appear. Used by tools/video/beats.py and by hand:

  python3 tools/video/ui.py <serial> tap "Start a new horde"
  python3 tools/video/ui.py <serial> wait "You are now Leader" 15
  python3 tools/video/ui.py <serial> type "search this area for people"
  python3 tools/video/ui.py <serial> dump            (texts + bounds on screen)
"""
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

ADB = "adb"


class Phone:
    def __init__(self, serial):
        self.serial = serial

    def sh(self, *args, timeout=30):
        r = subprocess.run([ADB, "-s", self.serial, "shell", *args], capture_output=True, text=True, timeout=timeout)
        return r.stdout

    def nodes(self):
        """[(text, (x1, y1, x2, y2), clickable)] for every node with text or content-desc."""
        for _ in range(3):
            out = self.sh("rm -f /sdcard/hos_ui.xml; timeout 8 uiautomator dump /sdcard/hos_ui.xml >/dev/null 2>&1; cat /sdcard/hos_ui.xml 2>/dev/null")
            if "<hierarchy" in out:
                break
            time.sleep(0.5)
        else:
            return []
        root = ET.fromstring(out[out.index("<hierarchy"):out.rindex("</hierarchy>") + len("</hierarchy>")])
        res = []
        for n in root.iter("node"):
            t = (n.get("text") or "") or (n.get("content-desc") or "")
            b = [int(v) for v in re.findall(r"\d+", n.get("bounds", ""))]
            if t and len(b) == 4:
                res.append((t, tuple(b), n.get("clickable") == "true"))
        return res

    def find(self, text, exact=False):
        hits = [n for n in self.nodes() if (n[0].strip() == text if exact else text.lower() in n[0].lower())]
        # Prefer the smallest matching box (the label itself, not a big container).
        hits.sort(key=lambda n: (n[1][2] - n[1][0]) * (n[1][3] - n[1][1]))
        return hits[0] if hits else None

    def tap_xy(self, x, y):
        self.sh("input", "tap", str(int(x)), str(int(y)))

    def tap(self, text, exact=False, wait=8.0):
        end = time.time() + wait
        while True:
            n = self.find(text, exact)
            if n:
                x1, y1, x2, y2 = n[1]
                self.tap_xy((x1 + x2) / 2, (y1 + y2) / 2)
                return n
            if time.time() > end:
                raise RuntimeError(f"{self.serial}: no '{text}' on screen")
            time.sleep(0.4)

    def wait(self, text, timeout=15.0):
        end = time.time() + timeout
        while time.time() < end:
            n = self.find(text)
            if n:
                return n
            time.sleep(0.5)
        return None

    def type(self, text):
        # adb input text: spaces as %s; escape shell-special characters.
        esc = "".join("\\" + c if c in "()<>|;&*\\~\"'`$?!#" else c for c in text).replace(" ", "%s")
        self.sh("input", "text", esc)

    def key(self, code):
        self.sh("input", "keyevent", str(code))

    def long_press(self, text, ms=1200):
        n = self.find(text)
        if not n:
            raise RuntimeError(f"{self.serial}: no '{text}' on screen")
        x1, y1, x2, y2 = n[1]
        x, y = (x1 + x2) // 2, (y1 + y2) // 2
        self.sh("input", "swipe", str(x), str(y), str(x), str(y), str(ms))

    def screencap(self, path):
        with open(path, "wb") as f:
            subprocess.run([ADB, "-s", self.serial, "exec-out", "screencap", "-p"], stdout=f, check=True)


if __name__ == "__main__":
    p = Phone(sys.argv[1])
    cmd = sys.argv[2]
    if cmd == "dump":
        for t, b, c in p.nodes():
            print(f"{'*' if c else ' '} {b} {t!r}")
    elif cmd == "tap":
        print(p.tap(sys.argv[3]))
    elif cmd == "wait":
        print(p.wait(sys.argv[3], float(sys.argv[4]) if len(sys.argv) > 4 else 15))
    elif cmd == "type":
        p.type(sys.argv[3])
    elif cmd == "longpress":
        p.long_press(sys.argv[3])
