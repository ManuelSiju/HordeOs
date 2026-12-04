"""Check the web Console (the iPhone's Commander screen) end to end, from the laptop.

Opens the same web build the iPhone uses, in headless Chrome, through the leader's
invite link (as the iPhone camera does with the QR), waits for a Finding, presses one
of its action buttons with a real pointer click, and checks that the leader recorded
the action from the browser drone.

    drone_py/.venv/bin/python tools/web_check.py [--mission sweep] [--action Acknowledge]
    make web-check MISSION=sweep

Needs: the demo build on a USB phone that leads (localhost test hooks, D17), the
laptop on the horde Wi-Fi, google-chrome, aiohttp (drone_py/.venv). The invite link
holds the mesh key: it goes straight to Chrome and is never printed. Nothing from the
page (no screenshots, no snapshots) is saved.
"""

import argparse
import asyncio
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request

import aiohttp

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import devmesh  # noqa: E402  (adb helpers, port forwarding)

# Mission -> the action a Commander presses first (missions/*.yaml `actions`).
FIRST_ACTION = {"sweep": "Acknowledge", "seek": "Confirm", "beacon": "Mark found", "watch": "Dismiss"}
CDP_PORT = 9339


def post(base, cmd):
    try:
        req = urllib.request.Request(base + "/api/dev/" + cmd, data=b"", method="POST")
        with urllib.request.urlopen(req, timeout=5) as r:
            return json.loads(r.read().decode())
    except Exception:
        return None


class Page:
    """Minimal Chrome DevTools Protocol client for one tab."""

    def __init__(self, ws):
        self.ws = ws
        self.n = 0

    async def call(self, method, **params):
        self.n += 1
        my = self.n
        await self.ws.send_json({"id": my, "method": method, "params": params})
        while True:
            msg = await self.ws.receive_json(timeout=30)
            if msg.get("id") == my:
                if "error" in msg:
                    raise RuntimeError(f"{method}: {msg['error']}")
                return msg.get("result", {})

    async def js(self, expr):
        r = await self.call("Runtime.evaluate", expression=expr, returnByValue=True, awaitPromise=True)
        return (r.get("result") or {}).get("value")

    async def click(self, x, y):
        for kind in ("mouseMoved", "mousePressed", "mouseReleased"):
            await self.call("Input.dispatchMouseEvent", type=kind, x=x, y=y, button="left", clickCount=1)


# Flutter web draws on a canvas; its accessibility tree (turned on by clicking the
# hidden placeholder) gives each button a DOM node with its label and position.
FIND_BUTTON = """
(() => {
  const want = %s;
  const ph = document.querySelector('flt-semantics-placeholder');
  if (ph) ph.click();
  for (const e of document.querySelectorAll('flt-semantics, [role=button]')) {
    const text = (e.getAttribute('aria-label') || e.textContent || '').trim();
    if (text === want || text.startsWith(want + '\\n')) {
      const r = e.getBoundingClientRect();
      if (r.width > 0 && r.height > 0) return {x: r.x + r.width / 2, y: r.y + r.height / 2, text};
    }
  }
  return null;
})()
"""


async def run(a):
    devs = devmesh.devices(None)
    base = {d.tag: f"http://127.0.0.1:{devmesh.forward(d)}" for d in devs}
    states = {t: devmesh.api_state(int(u.rsplit(":", 1)[1])) for t, u in base.items()}
    lead = next((t for t, s in states.items() if s and s["me"] == s["leader"]), None)
    if not lead:
        raise devmesh.Fail("No USB phone is leading.")
    link = (post(base[lead], "invite") or {}).get("link", "")
    if not link.startswith("http"):
        raise devmesh.Fail("Leader gave no invite link (old build? no Wi-Fi IP?)")
    before = {p["id"] for p in states[lead].get("peers", [])}
    if a.mission:
        post(base[lead], "mission?id=")
        time.sleep(2)
        post(base[lead], f"mission?id={a.mission}")
        print(f"{lead}: started {a.mission}")
    status = post(base[lead], "status") or {}
    mission = status.get("mission") or a.mission
    action = a.action or FIRST_ACTION.get(mission or "", "Acknowledge")

    chrome = shutil.which("google-chrome") or shutil.which("chromium")
    if not chrome:
        raise devmesh.Fail("google-chrome not found")
    profile = tempfile.mkdtemp(prefix="hordeos-webcheck-")
    proc = subprocess.Popen([chrome, "--headless=new", f"--remote-debugging-port={CDP_PORT}",
                             f"--user-data-dir={profile}", "--window-size=390,844",
                             "--enable-unsafe-swiftshader", "--no-first-run", "about:blank"],
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        async with aiohttp.ClientSession() as http:
            target = None
            for _ in range(40):
                try:
                    async with http.get(f"http://127.0.0.1:{CDP_PORT}/json/list") as r:
                        target = next((t for t in await r.json() if t.get("type") == "page"), None)
                    if target:
                        break
                except aiohttp.ClientError:
                    pass
                await asyncio.sleep(0.25)
            if not target:
                raise devmesh.Fail("headless Chrome did not start")
            async with http.ws_connect(target["webSocketDebuggerUrl"], max_msg_size=0) as ws:
                page = Page(ws)
                t0 = time.monotonic()
                await page.call("Page.navigate", url=link)  # never printed: holds the key
                print("Web app opened from the invite link (390 x 844, like a phone)")

                web_id = None
                while time.monotonic() - t0 < 60 and not web_id:
                    s = devmesh.api_state(int(base[lead].rsplit(":", 1)[1])) or {}
                    new = [p for p in s.get("peers", []) if p["id"] not in before]
                    if new:
                        web_id = new[0]["id"]
                        print(f"Joined the horde in {time.monotonic() - t0:.1f} s as '{new[0]['name']}'")
                    await asyncio.sleep(0.5)
                if not web_id:
                    raise devmesh.Fail("the web app did not join within 60 s")

                print(f"Waiting up to {a.wait:.0f} s for a Finding ({mission or 'no mission running'}) ...")
                finding = None
                t1 = time.monotonic()
                while time.monotonic() - t1 < a.wait and not finding:
                    st = post(base[lead], "status") or {}
                    finding = next((f for f in st.get("findings", []) if f.get("status") == "new"), None)
                    await asyncio.sleep(1)
                if not finding:
                    raise devmesh.Fail("no open Finding to act on")
                print(f"Finding {finding['id']}: {finding['label']}")

                spot = None
                for _ in range(30):
                    spot = await page.js(FIND_BUTTON % json.dumps(action))
                    if spot:
                        break
                    await asyncio.sleep(0.5)
                if not spot:
                    raise devmesh.Fail(f"no '{action}' button on the web Console")
                t2 = time.monotonic()
                await page.click(spot["x"], spot["y"])
                print(f"Pressed '{action}' at ({spot['x']:.0f}, {spot['y']:.0f})")

                while time.monotonic() - t2 < 10:
                    st = post(base[lead], "status") or {}
                    f = next((x for x in st.get("findings", []) if x["id"] == finding["id"]), None)
                    if f and f.get("status") != "new":
                        ok = f.get("by") == web_id
                        print(f"Leader recorded '{f['status']}' by {'the web app' if ok else f.get('by')} "
                              f"{(time.monotonic() - t2) * 1000:.0f} ms after the click")
                        print("PASS" if ok else "FAIL: recorded, but not from the web app")
                        return ok
                    await asyncio.sleep(0.2)
                print("FAIL: the leader did not record the action within 10 s")
                return False
    finally:
        proc.terminate()
        proc.wait(timeout=10)
        shutil.rmtree(profile, ignore_errors=True)


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--mission", default="", help="start this mission first (sweep, seek, beacon)")
    p.add_argument("--action", default="", help="button to press (default: the mission's first action)")
    p.add_argument("--wait", type=float, default=120, help="seconds to wait for a Finding")
    a = p.parse_args()
    try:
        ok = asyncio.run(run(a))
    except devmesh.Fail as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(1)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
