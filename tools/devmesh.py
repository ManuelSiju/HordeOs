#!/usr/bin/env python3
"""Phone fleet helper behind the root Makefile (`make help`).

Stdlib only, so it runs with the system python3 (no venv needed).
Every command works on ALL connected Android devices unless --dev SERIAL
(Makefile: DEV=SERIAL) picks one. Each output line starts with
"<serial> <model>" so you always know which phone said what.

    python3 tools/devmesh.py --pkg dev.hordeos.hordeos doctor
    python3 tools/devmesh.py --pkg dev.hordeos.hordeos failover-test --runs 5
"""

import argparse
import csv
import datetime
import json
import pathlib
import re
import shutil
import statistics
import subprocess
import sys
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
APK_DIR = ROOT / "drone_app" / "build" / "app" / "outputs" / "flutter-apk"
RELEASE_DIR = ROOT / "release"
CONTROL_PORT = 7700
FAILOVER_CSV = ROOT / "metrics" / "failover.csv"
RECORDINGS = ROOT / "recordings"


class Fail(Exception):
    """A clear, user-facing error: printed without a traceback, exit code 1."""


# ----------------------------------------------------------------------------- adb plumbing
def run(cmd, timeout=60, check=False):
    """Run a command, return (exit code, stdout+stderr as text)."""
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return 124, f"timed out after {timeout} s: {' '.join(cmd)}"
    out = (p.stdout + p.stderr).strip()
    if check and p.returncode != 0:
        raise Fail(f"command failed ({p.returncode}): {' '.join(cmd)}\n{out}")
    return p.returncode, out


# Phones that must never be touched (docs/OWNER_GUIDE.md "Devices": the Galaxy M52 is a
# personal phone). Matched as a prefix of ro.product.model.
PERSONAL_MODELS = ("SM-M526",)


class Device:
    def __init__(self, serial):
        self.serial = serial
        self.model = self.prop("ro.product.model") or "?"
        self.hw_serial = self.prop("ro.serialno") or serial

    @property
    def tag(self):
        return f"{self.serial} {self.model}"

    @property
    def over_wifi(self):
        return ":" in self.serial  # ip:port = ADB over Wi-Fi

    def adb(self, *args, timeout=60, check=False):
        return run(["adb", "-s", self.serial, *args], timeout=timeout, check=check)

    def shell(self, command, timeout=30):
        return self.adb("shell", command, timeout=timeout)[1]

    def prop(self, name):
        return self.shell(f"getprop {name}").strip()

    def abis(self):
        abilist = self.prop("ro.product.cpu.abilist")
        return [a for a in abilist.split(",") if a] or [self.prop("ro.product.cpu.abi")]

    def wlan_ip(self):
        """IPv4 of wlan0; falls back to any non-mobile interface (hotspot = swlan0/ap0)."""
        out = self.shell("ip -o -4 addr show")
        found = {}
        for line in out.splitlines():
            m = re.search(r"^\d+:\s+(\S+)\s+inet\s+(\d+\.\d+\.\d+\.\d+)/", line)
            if m:
                found[m.group(1)] = m.group(2)
        if "wlan0" in found:
            return "wlan0", found["wlan0"]
        for iface, ip in found.items():
            if iface != "lo" and not iface.startswith(("rmnet", "dummy", "ccmni", "r_rmnet")):
                return iface, ip
        return "", ""

    def installed_version(self, pkg):
        """versionName if installed, else None."""
        if f"package:" not in self.shell(f"pm path {pkg}"):
            return None
        m = re.search(r"versionName=(\S+)", self.shell(f"dumpsys package {pkg}"))
        return m.group(1) if m else "?"

    def battery(self):
        out = self.shell("dumpsys battery")
        level = re.search(r"level:\s*(\d+)", out)
        plugged = any(re.search(rf"{k} powered:\s*true", out) for k in ("AC", "USB", "Wireless"))
        temp = re.search(r"temperature:\s*(\d+)", out)
        txt = f"{level.group(1) if level else '?'} %"
        txt += " charging" if plugged else " on battery"
        if temp:
            txt += f", {int(temp.group(1)) / 10:.1f} °C"
        return txt


def adb_serials():
    """Return (ready serials, [(serial, state)] not ready). Raises Fail if adb missing."""
    if not shutil.which("adb"):
        raise Fail("adb not found. Install: sudo apt install adb  (or add Android SDK platform-tools to PATH)")
    _, out = run(["adb", "devices"])
    ready, other = [], []
    for line in out.splitlines()[1:]:
        parts = line.split()
        if len(parts) < 2:
            continue
        serial, state = parts[0], parts[1]
        if state == "device":
            ready.append(serial)
        else:
            other.append((serial, state))
    return ready, other


def devices(dev=None):
    """Connected devices, deduplicated (a phone on USB *and* Wi-Fi ADB counts once, USB preferred)."""
    ready, other = adb_serials()
    for serial, state in other:
        hint = {
            "unauthorized": "unlock the phone and accept the 'Allow USB debugging?' prompt",
            "offline": "replug the cable, or run: adb kill-server && adb start-server",
        }.get(state, "")
        print(f"{serial} ({state}) skipped. {hint}")
    if dev:
        if dev not in ready:
            raise Fail(f"DEV={dev} is not a ready device. Ready: {', '.join(ready) or 'none'}")
        d = Device(dev)
        if d.model.startswith(PERSONAL_MODELS):
            raise Fail(f"{d.tag} is the personal phone (Galaxy M52): never used")
        return [d]
    if not ready:
        raise Fail("No Android device connected. Plug in a phone with USB debugging on "
                   "(Settings > Developer options), set USB mode to 'File transfer', accept the prompt, "
                   "then check: adb devices -l")
    by_hw = {}
    for serial in sorted(ready, key=lambda s: ":" in s):  # USB first
        d = Device(serial)
        if d.model.startswith(PERSONAL_MODELS):
            print(f"{d.tag}: personal phone (Galaxy M52): skipped, never used")
            continue
        if d.hw_serial in by_hw:
            print(f"{d.tag}: same phone as {by_hw[d.hw_serial].serial}, using the USB connection")
            continue
        by_hw[d.hw_serial] = d
    return list(by_hw.values())


def require_installed(d, pkg):
    if d.installed_version(pkg) is None:
        raise Fail(f"{d.tag}: {pkg} is not installed. Run: make install DEV={d.serial}")


def http_json(url, timeout=0.6):
    """GET a JSON document, or None if the drone does not answer."""
    try:
        with urllib.request.urlopen(url, timeout=timeout) as r:
            return json.loads(r.read().decode("utf-8"))
    except Exception:
        return None


def forward(d):
    """adb-forward a free laptop port to the phone's 7700, so the laptop reaches the drone even
    when it is not on the phones' Wi-Fi. Returns the laptop port."""
    code, out = d.adb("forward", "tcp:0", f"tcp:{CONTROL_PORT}")
    if code != 0 or not out.strip().isdigit():
        raise Fail(f"{d.tag}: adb forward failed: {out}")
    return int(out.strip())


# ----------------------------------------------------------------------------- commands
def cmd_doctor(a):
    print("== flutter doctor")
    if shutil.which("flutter"):
        print(run(["flutter", "doctor"], timeout=180)[1])
    else:
        print("flutter not on PATH. Install: https://docs.flutter.dev/get-started/install/linux")
    print("\n== adb devices -l")
    print(run(["adb", "devices", "-l"])[1] if shutil.which("adb") else "adb missing")
    print("\n== devices")
    for d in devices(a.dev):
        iface, ip = d.wlan_ip()
        ver = d.installed_version(a.pkg)
        print(f"{d.tag}")
        print(f"    Android {d.prop('ro.build.version.release')} (SDK {d.prop('ro.build.version.sdk')}), "
              f"ABI {','.join(d.abis())}, maker {d.prop('ro.product.manufacturer')}")
        print(f"    battery {d.battery()}")
        print(f"    Wi-Fi {iface + ' ' + ip if ip else 'no IPv4 (not on Wi-Fi?)'}")
        print(f"    app {a.pkg}: {'v' + ver if ver else 'not installed'}")
    print("\n== optional tools")
    print(f"scrcpy: {shutil.which('scrcpy') or 'missing (make mirror/record). Install: sudo apt install scrcpy  or  sudo snap install scrcpy'}")


def pick_apk(d, override=None):
    """Which APK to install on phone d:
    1. APK=<file> (or a folder holding the release APKs), if given;
    2. a fresh build: the split APK for the phone's preferred ABI (demo flavor
       first, what `make build` makes, then store, then unflavored), else universal;
    3. the prebuilt files in release/ (`make release`, or downloaded from the
       GitHub release): hordeos-<version>-demo-<abi>.apk."""
    if override:
        o = pathlib.Path(override).expanduser()
        if o.is_file():
            return o, "given"
        if not o.is_dir():
            raise Fail(f"APK={override}: no such file or folder")
        dirs = [o]
    else:
        for flavor in ("-demo", "-store", ""):
            for abi in d.abis():
                apk = APK_DIR / f"app-{abi}{flavor}-release.apk"
                if apk.exists():
                    return apk, abi
            fat = APK_DIR / f"app{flavor}-release.apk"
            if fat.exists():
                return fat, "universal"
        dirs = [RELEASE_DIR]
    for folder in dirs:
        for abi in d.abis():
            found = sorted(folder.glob(f"hordeos-*-demo-{abi}.apk"))
            if found:
                return found[-1], abi
    raise Fail(f"No APK for ABIs {d.abis()} in {APK_DIR} or {dirs[0]}. "
               "Download the APK from the GitHub release into release/ (or pass APK=<file>), or run: make build")


def cmd_install(a):
    for d in devices(a.dev):
        apk, abi = pick_apk(d, getattr(a, "apk", None))
        print(f"{d.tag}: installing {apk.name} ({abi}, {apk.stat().st_size / 1e6:.1f} MB)...")
        code, out = d.adb("install", "-r", str(apk), timeout=300)
        if code == 0 and "Success" in out:
            print(f"{d.tag}: installed v{d.installed_version(a.pkg)}")
            continue
        hint = ""
        if "USER_RESTRICTED" in out or "INSTALL_CANCELED" in out:
            hint = ("\n  Phone blocked the install. Oppo/ColorOS: Developer options > enable 'Install via USB' "
                    "and 'Disable permission monitoring', and tap Install on the phone's prompt.")
        elif "UPDATE_INCOMPATIBLE" in out or "SIGNATURES" in out:
            hint = f"\n  Different signing key on the phone. Uninstall first: adb -s {d.serial} uninstall {a.pkg}"
        raise Fail(f"{d.tag}: install failed: {out.splitlines()[-1] if out else '?'}{hint}")


def runtime_permissions(d, pkg):
    """Runtime ("dangerous") permissions the installed app requests.

    = the app's "requested permissions" (dumpsys) that the phone lists as dangerous
    (pm list permissions -d). Normal permissions (INTERNET, WAKE_LOCK...) are granted
    at install and can't be pm-granted. Older Android (9) omits never-granted runtime
    permissions from dumpsys's "runtime permissions:" block, hence this approach."""
    requested, in_block = set(), False
    for line in d.shell(f"dumpsys package {pkg}").splitlines():
        s = line.strip()
        if s == "requested permissions:":
            in_block = True
            continue
        if in_block:
            m = re.match(r"([\w.]+)$", s.split(",")[0].split(":")[0]) if s else None
            if m and "." in m.group(1) and not s.endswith(":"):
                requested.add(m.group(1))
            else:
                in_block = False
    dangerous = set(re.findall(r"permission:([\w.]+)", d.shell("pm list permissions -d -g")))
    return sorted(requested & dangerous)


def cmd_grant(a):
    for d in devices(a.dev):
        require_installed(d, a.pkg)
        perms = runtime_permissions(d, a.pkg)
        if not perms:
            print(f"{d.tag}: no runtime permissions to grant")
            continue
        for perm in perms:
            code, out = d.adb("shell", "pm", "grant", a.pkg, perm)
            short = perm.replace("android.permission.", "")
            print(f"{d.tag}: {short:<24} {'granted' if code == 0 and not out else 'FAILED: ' + out}")


def cmd_prep(a):
    for d in devices(a.dev):
        _, out = d.adb("shell", "svc", "power", "stayon", "usb")
        print(f"{d.tag}: screen stays on while on USB {'(' + out + ')' if out else 'ok'}")
        _, out = d.adb("shell", "dumpsys", "deviceidle", "whitelist", f"+{a.pkg}")
        print(f"{d.tag}: battery-optimisation whitelist: {out or 'ok'}")


def cmd_launch(a):
    for d in devices(a.dev):
        require_installed(d, a.pkg)
        _, out = d.adb("shell", "monkey", "-p", a.pkg, "-c", "android.intent.category.LAUNCHER", "1")
        ok = "Events injected: 1" in out
        print(f"{d.tag}: {'launched' if ok else 'launch FAILED: ' + out.splitlines()[-1]}")


def cmd_stop(a):
    for d in devices(a.dev):
        d.adb("shell", "am", "force-stop", a.pkg)
        print(f"{d.tag}: force-stopped {a.pkg}")


def single(a, what):
    devs = devices(a.dev)
    if len(devs) > 1:
        raise Fail(f"{what} needs one phone. Pick one: " + ", ".join(f"DEV={d.serial} ({d.model})" for d in devs))
    return devs[0]


def cmd_logs(a):
    d = single(a, "make logs")
    print(f"{d.tag}: logcat tag HordeOS (+ crashes). Ctrl-C to stop.", flush=True)
    subprocess.call(["adb", "-s", d.serial, "logcat", "-v", "time",
                     "HordeOS:V", "AndroidRuntime:E", "flutter:E", "*:S"])


def cmd_ips(a):
    for d in devices(a.dev):
        iface, ip = d.wlan_ip()
        print(f"{d.tag}: {ip + ' (' + iface + ')' if ip else 'no Wi-Fi IPv4'}")


def cmd_dashboard(a):
    for d in devices(a.dev):
        _, ip = d.wlan_ip()
        if not ip:
            print(f"{d.tag}: no Wi-Fi IPv4, no dashboard URL")
            continue
        state = http_json(f"http://127.0.0.1:{forward(d)}/api/state", timeout=1.5)
        if state is None:
            note = "app not answering (make launch)"
        else:
            note = f"drone '{state['name']}', term {state['term']}, leader {state['leader_name'] or 'none'}"
        print(f"{d.tag}: http://{ip}:{CONTROL_PORT}   [{note}]")


def cmd_wifi_adb(a):
    for d in devices(a.dev):
        if d.over_wifi:
            print(f"{d.tag}: already on Wi-Fi ADB")
            continue
        _, ip = d.wlan_ip()
        if not ip:
            print(f"{d.tag}: not on Wi-Fi, skipped")
            continue
        d.adb("tcpip", "5555")
        time.sleep(2)  # adbd restarts in TCP mode
        _, out = run(["adb", "connect", f"{ip}:5555"], timeout=15)
        print(f"{d.tag}: {out}")
    print("Unplug now. The laptop must be on the same Wi-Fi. Back to USB later: adb usb")


def scrcpy_or_fail():
    if not shutil.which("scrcpy"):
        raise Fail("scrcpy is not installed. Install: sudo apt install scrcpy   (or: sudo snap install scrcpy)")


def cmd_mirror(a):
    scrcpy_or_fail()
    d = single(a, "make mirror")
    subprocess.call(["scrcpy", "-s", d.serial, "--window-title", d.tag])


def cmd_record(a):
    scrcpy_or_fail()
    d = single(a, "make record")
    RECORDINGS.mkdir(exist_ok=True)
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    out = RECORDINGS / f"{re.sub(r'[^A-Za-z0-9_-]', '_', d.model)}-{stamp}.mp4"
    print(f"{d.tag}: recording to {out} (close the window or Ctrl-C to stop)")
    subprocess.call(["scrcpy", "-s", d.serial, "--window-title", d.tag, "--record", str(out)])


# ----------------------------------------------------------------------------- failover test
def snapshot(watch):
    """{label: /api/state or None} for every watched drone."""
    return {label: http_json(url) for label, url in watch.items()}


def agreed_leader(states):
    """(leader id, term) if every answering drone agrees, else (None, None)."""
    alive = [s for s in states.values() if s]
    leaders = {(s["leader"], s["term"]) for s in alive}
    if len(alive) >= 2 and len(leaders) == 1:
        leader, term = leaders.pop()
        if leader:
            return leader, term
    return None, None


def wait_for(cond, timeout, step=0.25):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        v = cond()
        if v:
            return v
        time.sleep(step)
    return None


def cmd_failover_test(a):
    devs = devices(None)  # always all phones: we need a leader and at least one survivor
    watch = {}  # label -> /api/state URL (laptop-side, via adb forward)
    by_label = {}
    for d in devs:
        require_installed(d, a.pkg)
        watch[d.tag] = f"http://127.0.0.1:{forward(d)}/api/state"
        by_label[d.tag] = d
    for url in a.watch or []:  # extra observers, e.g. a laptop Python drone
        watch[url] = url.rstrip("/") + "/api/state"

    if len(watch) < 2:
        raise Fail("Failover test needs at least 2 drones (2 phones, or 1 phone + WATCH=http://127.0.0.1:7700).")

    # Start any phone whose app is not running.
    for label, s in snapshot(watch).items():
        if s is None and label in by_label:
            print(f"{label}: app not answering, launching")
            cmd_launch(argparse.Namespace(pkg=a.pkg, dev=by_label[label].serial))

    FAILOVER_CSV.parent.mkdir(exist_ok=True)
    new_file = not FAILOVER_CSV.exists()
    results = []
    with FAILOVER_CSV.open("a", newline="") as f:
        w = csv.writer(f)
        if new_file:
            w.writerow(["utc", "run", "killed_serial", "killed_model", "old_leader", "new_leader", "observer",
                        "measured_ms", "drone_reported_ms", "term_before", "term_after", "drones", "result"])
        for run_no in range(1, a.runs + 1):
            print(f"\n== run {run_no}/{a.runs}")
            def stable():
                st = snapshot(watch)
                return st if agreed_leader(st)[0] else None

            got = wait_for(stable, 30, 0.5)
            if not got:
                print("drones do not agree on one leader within 30 s:")
                for label, s in snapshot(watch).items():
                    print(f"  {label}: {'no answer' if s is None else 'leader ' + (s['leader_name'] or '-') + ', term ' + str(s['term'])}")
                raise Fail("Mesh not stable. Check all phones run the app on the same horde and Wi-Fi.")
            states = got
            leader, term = agreed_leader(states)
            victim = next((lbl for lbl, s in states.items() if s and s["me"] == leader and lbl in by_label), None)
            if victim is None:
                raise Fail(f"Leader {leader[:8]} is not a phone under adb (laptop drone?); can't force-stop it.")
            old_name = states[victim]["name"]
            observers = {lbl: url for lbl, url in watch.items() if lbl != victim and states[lbl]}
            print(f"leader {old_name} on {victim}, term {term}; force-stopping it. Watching: {', '.join(observers)}")

            d = by_label[victim]
            d.adb("shell", "am", "force-stop", a.pkg)
            t0 = time.monotonic()  # process is dead once force-stop returns

            seen = None
            while time.monotonic() - t0 < a.timeout:
                for lbl, url in observers.items():
                    s = http_json(url, timeout=0.3)
                    if s and s["leader"] and s["leader"] != leader:
                        seen = (lbl, s, (time.monotonic() - t0) * 1000)
                        break
                if seen:
                    break
                time.sleep(0.1)

            utc = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
            if seen:
                lbl, s, ms = seen
                time.sleep(0.3)  # let the observer record its own failover figure
                s2 = http_json(observers[lbl]) or s
                print(f"NEW LEADER {s2['leader_name']} (term {s2['term']}) seen by {lbl} after {ms:.0f} ms "
                      f"(drone-reported {s2.get('last_failover_ms')} ms)")
                w.writerow([utc, run_no, d.serial, d.model, old_name, s2["leader_name"], lbl, round(ms),
                            s2.get("last_failover_ms"), term, s2["term"], len(watch), "pass"])
                results.append(ms)
            else:
                print(f"FAIL: no new leader within {a.timeout:.0f} s")
                w.writerow([utc, run_no, d.serial, d.model, old_name, "", "", "", "", term, "", len(watch), "fail"])
            f.flush()

            print(f"relaunching {victim}")
            cmd_launch(argparse.Namespace(pkg=a.pkg, dev=d.serial))
            back = wait_for(lambda: (s := http_json(watch[victim])) and s["leader"] and s["leader"] != leader, 30, 0.5)
            print(f"{victim}: {'rejoined' if back else 'did NOT rejoin within 30 s'}")
            time.sleep(a.settle)

    print(f"\n== {len(results)}/{a.runs} runs passed; appended to {FAILOVER_CSV.relative_to(ROOT)}")
    if results:
        print(f"failover ms (force-stop -> new leader seen): min {min(results):.0f}, "
              f"median {statistics.median(results):.0f}, max {max(results):.0f}")
    if len(results) < a.runs:
        sys.exit(1)


# ----------------------------------------------------------------------------- torture (phones)
def http_post(url, timeout=1.5):
    """POST to a drone's localhost-only test hook (demo build); JSON reply or None."""
    try:
        req = urllib.request.Request(url, data=b"", method="POST")
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return json.loads(r.read().decode("utf-8"))
    except Exception:
        return None


def cmd_torture(a):
    """Leader-switching torture on phones: kills (force-stop), graceful leaves and
    predictive handoffs (simulated drain) on whichever phone leads, in a fixed
    shuffled order. Per event it asserts: a new leader every phone agrees on within
    --max-failover s; exactly one leader and no flip-back for --hold s; with a mission
    running, no task left on the phone that went away and no duplicate Finding.
    Needs the demo build (test hooks answer only through adb forward)."""
    import random
    devs = devices(None)
    if len(devs) < 2:
        raise Fail("Torture needs at least 2 phones.")
    base = {}
    for d in devs:
        require_installed(d, a.pkg)
        base[d.tag] = f"http://127.0.0.1:{forward(d)}"
    by_tag = {d.tag: d for d in devs}

    def state(tag, timeout=0.4):
        return http_json(base[tag] + "/api/state", timeout=timeout)

    def states():
        return {t: state(t) for t in base}

    def dev(tag, cmd, **q):
        qs = "&".join(f"{k}={v}" for k, v in q.items())
        return http_post(f"{base[tag]}/api/dev/{cmd}" + (f"?{qs}" if qs else ""))

    def agreed(sts, need=None):
        """Leader id if every answering phone agrees and exactly one of them leads."""
        up = {t: s for t, s in sts.items() if s}
        if need is not None and len(up) < need:
            return None
        views = {(s["leader"], s["term"]) for s in up.values()}
        if len(up) < 1 or len(views) != 1:
            return None
        (lid, _), = views
        leaders = [t for t, s in up.items() if s["me"] == s["leader"]]
        return lid if lid and len(leaders) == 1 else None

    # Every phone up, on one leader, and answering the test hooks (demo build).
    for t, s in states().items():
        if s is None:
            print(f"{t}: app not answering, launching")
            cmd_launch(argparse.Namespace(pkg=a.pkg, dev=by_tag[t].serial))
    if not wait_for(lambda: agreed(states(), need=len(base)), 40, 0.5):
        raise Fail("Phones do not agree on one leader within 40 s (same horde and Wi-Fi?).")
    for t in base:
        if dev(t, "status") is None:
            raise Fail(f"{t}: no test hooks. Install the demo build of this version (make install).")
    if not wait_for(lambda: all((s or {}).get("linked") for s in states().values()), 15, 0.5):
        raise Fail("A phone hears the leader's beacons but cannot connect to it: the Wi-Fi blocks "
                   "phone-to-phone traffic (client isolation, often 2.4 GHz only). Use a phone hotspot "
                   "or put every phone on one band without isolation.")
    lead = agreed(states())
    lead_tag = next(t for t, s in states().items() if s and s["me"] == lead)
    if a.mission:
        dev(lead_tag, "mission", id=a.mission)
        print(f"mission {a.mission} started from {lead_tag}")
        time.sleep(4)

    events = ["kill"] * a.kills + ["leave"] * a.leaves + ["handoff"] * a.handoffs
    random.Random(a.seed).shuffle(events)
    times = {"kill": [], "leave": [], "handoff": []}
    failures, preempts = [], 0
    for n, ev in enumerate(events, 1):
        lid = wait_for(lambda: agreed(states(), need=len(base)), 40, 0.3)
        if not lid:
            failures.append(f"#{n} {ev}: no agreed leader before the event")
            print(f"FAIL #{n} no agreed leader before the event; stopping")
            break
        sts = states()
        victim = next(t for t, s in sts.items() if s and s["me"] == lid)
        old_name = sts[victim]["name"]
        others = [t for t in base if t != victim]
        problem = ""

        if ev == "kill":
            by_tag[victim].adb("shell", "am", "force-stop", a.pkg)
            t0 = time.monotonic()  # the process is dead once force-stop returns
        elif ev == "leave":
            dev(victim, "leave", down=a.down)
            time.sleep(0.3)  # the hook replies, then leaves 300 ms later
            t0 = time.monotonic()
        else:
            dev(victim, "drain")
            # The handoff clock starts when the leader gives up (prediction crosses
            # HANDOFF_S, then <= 8 s for its own tasks); wait for that moment.
            if not wait_for(lambda: (s := state(victim)) and s["leader"] != s["me"], 40, 0.1):
                problem = "leader never handed off (no drain prediction?)"
            t0 = time.monotonic()

        def new_leader():
            # Survivors (and for a handoff the old leader too) agree on someone else.
            sts2 = {t: state(t, 0.3) for t in (base if ev == "handoff" else others)}
            x = agreed(sts2, need=len(sts2))
            return x if x and x != lid else None

        nid = None if problem else wait_for(new_leader, a.max_failover + 4, 0.1)
        took = time.monotonic() - t0
        if not problem and not nid:
            problem = f"no new agreed leader within {a.max_failover + 4:.1f} s"
        if nid:
            times[ev].append(took)
            if took > a.max_failover:
                problem = f"failover {took:.2f} s > {a.max_failover} s"
            # Hold: one leader, the same one, sampled for --hold s.
            end = time.monotonic() + a.hold
            while time.monotonic() < end and not problem:
                sts2 = {t: state(t, 0.3) for t in (base if ev == "handoff" else others)}
                up = {t: s for t, s in sts2.items() if s}
                n_lead = sum(1 for s in up.values() if s["me"] == s["leader"])
                if n_lead != 1:
                    problem = f"{n_lead} leaders at once"
                elif any(s["leader"] != nid for s in up.values()):
                    problem = "leader flipped back during the hold"
                time.sleep(0.15)
        new_tag = next((t for t in base if (s := state(t)) and s["me"] == nid), None) if nid else None
        # Tasks: none left on the phone that went away (kill/leave) or is draining (handoff).
        if not problem and a.mission and new_tag:
            def tasks_ok():
                st = dev(new_tag, "status")
                if not st:
                    return None
                bad = [x for x in st["tasks"] if x["status"] in ("assigned", "running") and
                       (x["assigned"] == sts[victim]["me"] or
                        x["assigned"] not in set(st["alive"]) | {st["me"]})]
                return "ok" if not bad else None
            if not wait_for(tasks_ok, 8, 0.5):
                st = dev(new_tag, "status") or {"tasks": []}
                problem = "tasks still on a gone/draining phone: " + ", ".join(
                    f"{x['tool']}@{x['assigned'][:8]}" for x in st["tasks"] if x["status"] in ("assigned", "running"))

        # Restore the phone that went away.
        if ev == "kill":
            cmd_launch(argparse.Namespace(pkg=a.pkg, dev=by_tag[victim].serial))
        elif ev == "handoff":
            dev(victim, "drain")  # stop the simulation
        back = wait_for(lambda: agreed(states(), need=len(base)), 45, 0.5)
        if not back and not problem:
            problem = f"{old_name} did not come back into one agreed horde within 45 s"
        elif back and back != nid and nid:
            preempts += 1  # designed (docs/OWNER_GUIDE.md "Election, scores and roles", preemption): a clearly better phone takes back over after 10 s
        if a.mission and new_tag and not problem:
            st = dev(next(t for t in base if (s := state(t)) and s["me"] == back), "status") or {"findings": []}
            seen = {}
            for f in st["findings"]:
                seen.setdefault((f["label"], f["source"]), []).append(f["id"])
            dups = {k: v for k, v in seen.items() if len(v) > 1}
            if dups and not a.allow_repeat_findings:
                problem = f"duplicate Findings: {dups}"
            elif dups:
                print(f"     note: same camera + label in several Findings {dups} (person left and came back?)")
        if problem or (ev != "kill" and took > 1.5):
            # Diagnosis: what each phone said about leadership lately.
            for t in base:
                v = http_json(base[t] + "/api/view", 1.5) or {}
                rows = [e for e in v.get("events", []) if e.get("kind") in ("election", "peer")][-8:]
                for e in rows:
                    print(f"      {v.get('name', t)[:10]:<10} {e['text'][:150]}")
        status = "ok  " if not problem else "FAIL"
        name_new = (state(new_tag) or {}).get("name", "?") if new_tag else "-"
        print(f"{status} #{n:>2} {ev:<8} {old_name:<10} -> {name_new:<10} {took * 1000:6.0f} ms  {problem}", flush=True)
        if problem:
            failures.append(f"#{n} {ev}: {problem}")
        time.sleep(a.settle)

    if a.mission:
        lid = agreed(states())
        t = next((t for t, s in states().items() if s and s["me"] == lid), None)
        if t:
            st = dev(t, "status") or {}
            print(f"\nFindings at the end: {len(st.get('findings', []))}")
            dev(t, "mission", id="")
    print()
    for ev, ts in times.items():
        if ts:
            print(f"{ev:<8} n={len(ts):>2}  median {statistics.median(ts) * 1000:.0f} ms  max {max(ts) * 1000:.0f} ms")
    print(f"designed preemptions after a phone came back: {preempts}")
    print(f"\n{len(events) - len(failures)}/{len(events)} events passed")
    for f in failures:
        print("  -", f)
    if failures:
        sys.exit(1)


# ----------------------------------------------------------------------------- seek calibration
def cmd_seek_calibrate(a):
    """Set the Seek threshold from data: enrol a photo, then hold the SAME person,
    then OTHER people in front of the Eyes phone(s); print the best similarity per
    checked frame for each phase and suggest a threshold. Only numbers leave the
    phones (no images, no face codes). Needs the demo build (localhost test hooks)."""
    import base64
    if a.from_file:
        d = json.loads(pathlib.Path(a.from_file).read_text())
        finish_calibration("seek", d["other_people"], d["same_person"], a.apply)
        return
    if not a.photo:
        raise Fail("PHOTO=face.jpg is needed to record (or FROM=metrics/seek_calibration_....json)")
    photo = pathlib.Path(a.photo).expanduser()
    if not photo.is_file():
        raise Fail(f"No photo at {photo}")
    devs = devices(None)
    base = {d.tag: f"http://127.0.0.1:{forward(d)}" for d in devs}
    sts = {t: http_json(u + "/api/state", 1.0) for t, u in base.items()}
    lead = next((t for t, s in sts.items() if s and s["me"] == s["leader"]), None)
    if not lead:
        raise Fail("No phone is leading (run make demo-reset).")
    eyes = [t for t, s in sts.items() if s and (s.get("consent") or {}).get("camera")]
    if not eyes:
        raise Fail("No phone lends its camera (consent).")

    def post(t, cmd, body=b""):
        try:
            req = urllib.request.Request(base[t] + "/api/dev/" + cmd, data=body, method="POST")
            with urllib.request.urlopen(req, timeout=5) as r:
                return json.loads(r.read().decode())
        except Exception:
            return None

    post(lead, "mission?id=")
    time.sleep(2)
    post(lead, "mission?id=seek", base64.b64encode(photo.read_bytes()))
    print(f"Seek started with {photo.name}; matching on: {', '.join(eyes)}")
    print("Waiting 15 s for the face code to reach the Eyes phones...")
    time.sleep(15)

    def phase(title):
        input(f"\n{title}\nPress Enter to start a {a.seconds:.0f} s recording... ")
        for t in eyes:
            post(t, "face?clear=1")
        time.sleep(a.seconds)
        sims = []
        for t in eyes:
            sims += (post(t, "face") or {}).get("sims", [])
        if sims:
            q = sorted(sims)
            print(f"  {len(q)} frames: min {q[0]}  p10 {q[len(q) // 10]}  median {statistics.median(q):.0f}  "
                  f"p90 {q[(len(q) * 9) // 10]}  max {q[-1]}")
        else:
            print("  no faces seen (face the camera, more light, closer)")
        return sorted(sims)

    same = phase("Phase 1: the SAME person as the photo looks at the camera (turn the head a little, move closer/further).")
    other = phase("Phase 2: OTHER people (or printed photos of other people) look at the camera.")
    post(lead, "mission?id=")
    print("\nSeek stopped (face codes wiped).")
    save_calibration("seek", {"unit": "best face similarity % per checked frame", "eyes": eyes,
                              "same_person": same, "other_people": other})
    if same and other:
        finish_calibration("seek", other, same, a.apply)


# Which rule each calibration sets, and the lowest threshold it may get (the
# detector reports nothing under 30 %; face similarity under 40 % is noise).
CALIBRATION = {
    "sweep": ("missions/sweep.yaml", "vision.detect", "person", 30, "empty scene", "person in view"),
    "seek": ("missions/seek.yaml", "face.match", None, 40, "other people", "same person"),
}


def finish_calibration(kind, neg, pos, apply):
    """Distributions + suggestion (tools/calibrate.py); with --apply, write the
    threshold into the mission file. Rebuild the app afterwards."""
    import calibrate
    path, tool, label, floor, neg_name, pos_name = CALIBRATION[kind]
    s = calibrate.report(kind, neg_name, neg, pos_name, pos, floor)
    f = ROOT / path
    text = f.read_text()
    if not apply:
        print(f"Not written. To set it: make {kind}-calibrate FROM=<saved json> APPLY=1  (or edit {path})")
        return
    new, old = calibrate.set_min_confidence(text, tool, s["threshold"], label)
    f.write_text(new)
    print(f"{path}: {tool} min_confidence {old} -> {s['threshold']}. Rebuild: make apk (and make webapp).")


def save_calibration(kind, data):
    """Keep the raw numbers (no images, no face codes) for the README and for setting
    thresholds later: metrics/<kind>_calibration_<local time>.json."""
    out = ROOT / "metrics" / f"{kind}_calibration_{time.strftime('%Y%m%d-%H%M%S')}.json"
    out.parent.mkdir(exist_ok=True)
    out.write_text(json.dumps(data, indent=1) + "\n")
    print(f"Raw numbers saved: {out.relative_to(ROOT)}")


def cmd_sweep_calibrate(a):
    """Set the Sweep person threshold from data: run Sweep, record the Brain's best
    person confidence per processed frame with an EMPTY scene, then with a PERSON in
    view of the Eyes phone. 0 = nothing at or above the detector floor (30 %). Only
    numbers leave the phones. Needs the demo build (localhost test hooks)."""
    if a.from_file:
        d = json.loads(pathlib.Path(a.from_file).read_text())
        finish_calibration("sweep", d["empty_scene"], d["person"], a.apply)
        return
    devs = devices(None)
    base = {d.tag: f"http://127.0.0.1:{forward(d)}" for d in devs}
    sts = {t: http_json(u + "/api/state", 1.0) for t, u in base.items()}
    lead = next((t for t, s in sts.items() if s and s["me"] == s["leader"]), None)
    if not lead:
        raise Fail("No phone is leading (run make demo-reset).")
    brains = [t for t, s in sts.items() if s and (s.get("consent") or {}).get("compute")]
    eyes = [t for t, s in sts.items() if s and (s.get("consent") or {}).get("camera")]
    if not brains or not eyes:
        raise Fail(f"Need a phone lending compute (Brain) and one lending its camera (Eyes); "
                   f"compute: {brains or 'none'}, camera: {eyes or 'none'}.")

    def post(t, cmd):
        try:
            req = urllib.request.Request(base[t] + "/api/dev/" + cmd, data=b"", method="POST")
            with urllib.request.urlopen(req, timeout=5) as r:
                return json.loads(r.read().decode())
        except Exception:
            return None

    post(lead, "mission?id=")
    time.sleep(2)
    post(lead, "mission?id=sweep")
    print(f"Sweep started. Eyes: {', '.join(eyes)}  Brain: {', '.join(brains)}")
    print("Waiting 10 s for the camera and the model to start...")
    time.sleep(10)

    def phase(title):
        input(f"\n{title}\nPress Enter to start a {a.seconds:.0f} s recording... ")
        for t in brains:
            post(t, "person?clear=1")
        time.sleep(a.seconds)
        confs = []
        for t in brains:
            confs += (post(t, "person") or {}).get("confs", [])
        q = sorted(confs)
        if q:
            seen = sum(1 for x in q if x > 0)
            print(f"  {len(q)} frames, person seen in {seen}: min {q[0]}  p10 {q[len(q) // 10]}  "
                  f"median {statistics.median(q):.0f}  p90 {q[(len(q) * 9) // 10]}  max {q[-1]}")
        else:
            print("  no frames reached the Brain (Eyes connected? camera covered?)")
        return q

    empty = phase("Phase 1: EMPTY scene. Nobody in view of the Eyes camera (normal background, lights as when filming).")
    person = phase("Phase 2: a PERSON in view: stand, walk across, sit, near and far, partly hidden.")
    post(lead, "mission?id=")
    print("\nSweep stopped.")
    save_calibration("sweep", {"unit": "best person confidence % per Brain frame (0 = below 30)",
                               "eyes": eyes, "brains": brains, "empty_scene": empty, "person": person})
    if empty and person:
        finish_calibration("sweep", empty, person, a.apply)


# ----------------------------------------------------------------------------- demo reset
# The DEMO profile for filming (D20), matched by ro.product.model prefix: name shown in
# the horde, the consent preset (what the owner lends; everything else stays OFF), and
# extras. Roles fall out of consent: only the A73 lends compute (Brain), only the J7 Max
# a camera (Eyes, back camera), only the J7 Prime SMS/internet (Gateway). The A73's
# leader score is pinned (it wins every election it is eligible for) and no phone takes
# over from a healthy leader; leadership still moves on kill, leave or predictive handoff.
# The Oppo stays OUT of the horde, on the Join screen, as the SOS phone (Beacon).
# The iPhone (Commander) opens the web app from the checklist URL by hand.
DEMO_CAST = [
    # bluetooth on every horde phone: each is a Finder when the Beacon mission runs.
    # location everywhere: every horde phone shows on the Horde radar (D23).
    ("SM-A736", "A73", {"compute": True, "bluetooth": True, "location": True}, {"pin_leader": True}),  # Leader + Brain
    ("SM-G615", "J7 Max", {"camera": True, "bluetooth": True, "location": True}, {}),                  # Eyes (back camera)
    ("SM-G610", "J7 Prime", {"internet": True, "sms": True, "bluetooth": True, "location": True}, {}), # Gateway (SIM)
    ("CPH2083", "Oppo A11k", {}, {"join": False}),                                      # Beacon only: SOS
]
PROVISION_PATH = "/sdcard/Android/data/{pkg}/files/provision.json"


def cast_of(d):
    """(name, consent, extras) of a connected phone; (None, {}, {}) if not in the cast."""
    for prefix, name, consent, extras in DEMO_CAST:
        if d.model.startswith(prefix):
            return name, consent, extras
    return None, {}, {}


def join_string(key, peers):
    """Same format as drone_py/hordeos_drone/crypto.py make_join_string (stdlib only here)."""
    import base64
    import hashlib
    mesh = hashlib.sha256(key).hexdigest()[:8]
    k = base64.urlsafe_b64encode(key).decode().rstrip("=")
    return f"hordeos://join?m={mesh}&k={k}&p={','.join(peers)}"


def push_provision(d, pkg, doc):
    """Hand the app its setup through a file only adb (or the app) can write on modern
    Android: the app's own external files folder. The app (demo flavor only) reads it
    once at start and deletes it at once. The file holds the mesh key: it is written to
    a private temp file here, pushed, and the temp file is deleted."""
    import os
    import tempfile
    path = PROVISION_PATH.format(pkg=pkg)
    d.shell(f"mkdir -p {path.rsplit('/', 1)[0]}")
    fd, tmp = tempfile.mkstemp(prefix="hordeos-provision-", suffix=".json")
    try:
        with os.fdopen(fd, "w") as f:
            json.dump(doc, f)
        code, out = d.adb("push", tmp, path)
    finally:
        os.unlink(tmp)
    if code != 0:
        raise Fail(f"{d.tag}: could not push the setup file: {out}")


def api_state(port):
    return http_json(f"http://127.0.0.1:{port}/api/state", timeout=1.0)


def cmd_demo_reset(a):
    import os
    devs = devices(a.dev)
    cast = {d.serial: cast_of(d) for d in devs}
    # SOS phone(s): set up, but left on the Join screen, out of the horde.
    outside = [d for d in devs if cast[d.serial][2].get("join") is False]
    members = [d for d in devs if d not in outside]
    if not members:
        raise Fail("no phone to form the horde (only the SOS phone is connected)")
    lead = next((d for d in members if cast[d.serial][0] == "A73"), None)
    if lead is None:
        lead = members[0]
        print(f"!! no Galaxy A73 connected: {lead.tag} creates the horde instead (not pinned)")
    order = [lead] + [d for d in members if d is not lead]
    everyone = order + outside
    names = {d.serial: cast[d.serial][0] or d.model for d in devs}
    for d in devs:
        if cast[d.serial][0] is None:
            print(f"!! {d.tag}: not in the demo cast: joins with nothing lent")

    print("\n== 1/6 install the current build")
    for d in everyone:
        try:
            cmd_install(argparse.Namespace(pkg=a.pkg, dev=d.serial))
        except Fail as e:
            if "Different signing key" not in str(e):
                raise
            # Old build signed with another key (e.g. debug before `make keystore`).
            # Its data is wiped in step 2 anyway, so uninstall and install fresh.
            print(f"{d.tag}: installed build has another signing key: uninstalling it first")
            d.adb("uninstall", a.pkg)
            cmd_install(argparse.Namespace(pkg=a.pkg, dev=d.serial))
    print("\n== 2/6 clear app state (horde, name, consent, ids)")
    for d in everyone:
        d.adb("shell", "am", "force-stop", a.pkg)
        _, out = d.adb("shell", "pm", "clear", a.pkg)
        print(f"{d.tag}: {out or 'cleared'}")
    print("\n== 3/6 permissions + keep awake on USB")
    for d in everyone:
        cmd_grant(argparse.Namespace(pkg=a.pkg, dev=d.serial))
        cmd_prep(argparse.Namespace(pkg=a.pkg, dev=d.serial))

    print("\n== 4/6 one new horde, every phone seeded with every phone's IP")
    ips = {}
    for d in order:
        iface, ip = d.wlan_ip()
        if not ip:
            raise Fail(f"{d.tag}: no Wi-Fi IP. Connect it to the horde Wi-Fi first.")
        ips[d.serial] = ip
    nets = {ip.rsplit(".", 1)[0] for ip in ips.values()}
    if len(nets) > 1:
        print(f"!! phones are on different subnets {sorted(nets)}: they may not see each other")
    key = os.urandom(32)  # fresh mesh key; never printed (Invite sheet shows the code)
    code = join_string(key, [f"{ips[d.serial]}:{CONTROL_PORT}" for d in order])
    for d in order:
        name, consent, extras = cast[d.serial]
        # profile "demo" = no voluntary leader moves (D20); pin_leader only on the A73.
        pin = bool(extras.get("pin_leader")) and d is lead
        push_provision(d, a.pkg, {"v": 1, "join": code, "name": name or d.model, "consent": consent,
                                  "profile": "demo", "pin_leader": pin})
        lent = ", ".join(k for k, v in consent.items() if v) or "nothing"
        print(f"{d.tag}: setup pushed: name {names[d.serial]}, lends {lent}{', leader pinned' if pin else ''}")
    del key, code
    for d in outside:
        # No join code: the app only takes the name and stays on the Join screen (SOS button).
        push_provision(d, a.pkg, {"v": 1, "name": names[d.serial]})
        print(f"{d.tag}: setup pushed: name {names[d.serial]}, stays OUT of the horde (SOS phone)")

    print("\n== 5/6 start: the horde's first phone, then the others")
    ports = {d.serial: forward(d) for d in order}
    cmd_launch(argparse.Namespace(pkg=a.pkg, dev=lead.serial))
    first = wait_for(lambda: (s := api_state(ports[lead.serial])) and s.get("leader") == s.get("me") and s, 25, 0.5)
    if not first:
        raise Fail(f"{lead.tag}: not leading 25 s after launch (is the app on the Join screen? "
                   f"the setup file needs the demo build)")
    print(f"{lead.tag}: leading {first.get('mesh_name', '')} (term {first.get('term')})")
    for d in order[1:] + outside:
        cmd_launch(argparse.Namespace(pkg=a.pkg, dev=d.serial))
    want = len(order)

    def all_in():
        states = {d.serial: api_state(ports[d.serial]) for d in order}
        ok = all(s and s.get("leader") == first["me"] for s in states.values())
        online = 1 + sum(1 for p in (states[lead.serial] or {}).get("peers", []) if p.get("status") == "alive")
        return states if ok and online >= want else None

    states = wait_for(all_in, 45, 1.0)
    # Beacons arrive but no TCP link (a phone that ignores broadcast ARP, see D10 and
    # drone.dart linkTrouble): a Wi-Fi reconnect makes the phone announce itself again.
    for d in order[1:]:
        linked = wait_for(lambda: (api_state(ports[d.serial]) or {}).get("linked", True), 10, 1.0)
        s = api_state(ports[d.serial]) or {}
        if s.get("leader") == first["me"] and not linked:
            print(f"{d.tag}: hears the leader but cannot connect to it; reconnecting its Wi-Fi")
            d.shell("svc wifi disable")
            time.sleep(3)
            d.shell("svc wifi enable")
            wait_for(lambda: (api_state(ports[d.serial]) or {}).get("linked"), 45, 1.0)
    states = all_in() or states

    print("\n== 6/6 dashboard on the browser phone")
    url = f"http://{ips[lead.serial]}:{CONTROL_PORT}"
    browser = None
    if a.browser:
        browser = next((d for d in devs if a.browser in (d.serial, names[d.serial]) or d.model.startswith(a.browser)), None)
        if browser is None:
            print(f"!! BROWSER={a.browser} is not a connected phone (use a serial, a cast name or a model)")
        else:
            browser.adb("shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", url)
            print(f"{browser.tag}: opened {url}")
    else:
        print("(no BROWSER= given: open the URL below on the viewing phone)")

    # ---- ready checklist
    states = states or {d.serial: api_state(ports[d.serial]) for d in order}
    print("\n================ READY CHECKLIST ================")
    ready = True

    def line(ok, text):
        nonlocal ready
        ready = ready and ok
        print(f"[{'x' if ok else ' '}] {text}")

    for d in order:
        s = states.get(d.serial)
        name, consent, _ = cast[d.serial]
        lent = sorted(k for k, v in consent.items() if v)
        if s is None:
            line(False, f"{names[d.serial]:<10} {d.model:<10} {ips[d.serial]:<15} app not answering")
            continue
        shown = sorted(k for k, v in (s.get("consent") or {}).items() if v)
        # In the horde = follows the leader AND has a working connection to it (beacons
        # alone are not enough: Wi-Fi client isolation passes UDP broadcast, blocks TCP).
        in_horde = s.get("leader") == first["me"] and s.get("linked", True)
        batt = f"{s.get('battery', '?')} %{' charging' if s.get('charging') else ''}"
        line(in_horde and shown == lent,
             f"{names[d.serial]:<10} {d.model:<10} {ips[d.serial]:<15} {'leader' if d is lead else 'in horde' if in_horde else 'NO LINK' if s.get('leader') == first['me'] else 'NOT in horde':<12} "
             f"lends {', '.join(shown) or 'nothing'}{'' if shown == lent else ' (expected ' + (', '.join(lent) or 'nothing') + ')'} · {batt}")
    for d in outside:
        running = bool(d.shell(f"pidof {a.pkg}").strip())
        line(running, f"{names[d.serial]:<10} {d.model:<10} {'':<15} {'SOS phone':<12} "
                      f"{'app open on the Join screen (tap SOS when filming)' if running else 'app not running'}")
    lead_state = states.get(lead.serial) or {}
    if not lead_state.get("charging"):
        print("[ ] A73 on a charger (charging + still = steadiest leader)")
    line(bool(states and all(states.values())), f"{len(order)} phones online in one horde")
    if lead_state.get("leader") != lead_state.get("me"):
        line(False, f"{names[lead.serial]} is the leader")
    print(f"    Dashboard (any browser):   {url}")
    print(f"    Console web app (iPhone):  {url}/app/")
    print("    Manual: router internet OFF · iPhone on the same Wi-Fi · Bluetooth ON (Beacon) ·")
    print("            Do Not Disturb ON · screen brightness up · recording: make record DEV=...")
    print("=================================================")
    if not ready:
        sys.exit(1)

# ----------------------------------------------------------------------------- soak test
SOAK_CSV = ROOT / "metrics" / "soak.csv"
SOAK_FIELDS = ["t_s", "phone", "model", "alive", "pid", "pss_mb", "battery", "charging", "temp_c",
               "role", "leader", "online", "cam_fps", "det_fps", "frames_dropped", "tte_s", "errors"]
CRASH_PATH = "/sdcard/Android/data/{pkg}/files/crash.log"


def pss_mb(d, pkg):
    """TOTAL PSS of the app from dumpsys meminfo (MB), or None when it is not running."""
    out = d.shell(f"dumpsys meminfo {pkg}", timeout=30)
    m = re.search(r"TOTAL(?: PSS)?:?\s+(\d+)", out)
    return round(int(m.group(1)) / 1024, 1) if m else None


def crash_entries(d, pkg):
    """Entries in the phone's crash.log (CrashLog.kt): list of first lines."""
    out = d.shell(f"cat {CRASH_PATH.format(pkg=pkg)} 2>/dev/null")
    return [line for line in out.splitlines() if line.startswith("=== ")]


def soak_sample(d, pkg, port, t):
    pid = d.shell(f"pidof {pkg}").strip()
    bat = d.shell("dumpsys battery")
    lvl = re.search(r"level:\s*(\d+)", bat)
    temp = re.search(r"temperature:\s*(\d+)", bat)
    charging = any(re.search(rf"{k} powered:\s*true", bat) for k in ("AC", "USB", "Wireless"))
    s = api_state(port) or {}
    live = s.get("live") or {}
    online = 1 + sum(1 for p in s.get("peers", []) if p.get("status") == "alive") if s else 0
    return {
        "t_s": round(t), "phone": d.serial, "model": d.model,
        "alive": int(bool(pid) and bool(s)), "pid": pid.split()[0] if pid else "",
        "pss_mb": pss_mb(d, pkg) if pid else "",
        "battery": lvl.group(1) if lvl else "", "charging": int(charging),
        "temp_c": int(temp.group(1)) / 10 if temp else "",
        "role": s.get("role", ""), "leader": s.get("leader_name", ""), "online": online,
        "cam_fps": live.get("cam_fps10", 0) / 10 if live else "",
        "det_fps": live.get("det_fps10", 0) / 10 if live else "",
        "frames_dropped": live.get("frames_dropped", "") if live else "",
        "tte_s": s.get("tte_s") if s.get("tte_s") is not None else "",
        "errors": len(crash_entries(d, pkg)),
    }


def soak_summary(rows, minutes, crashes_before):
    """Plain findings from the samples: what a human should look at."""
    out = []
    by_phone = {}
    for r in rows:
        by_phone.setdefault(r["phone"], []).append(r)
    for phone, rs in by_phone.items():
        name = f"{phone} {rs[0]['model']}"
        dead = [r for r in rs if not r["alive"]]
        if dead:
            out.append(f"{name}: app not answering in {len(dead)}/{len(rs)} samples (first at {dead[0]['t_s']} s)")
        pids = [r["pid"] for r in rs if r["pid"]]
        restarts = sum(1 for a, b in zip(pids, pids[1:]) if a != b)
        if restarts:
            out.append(f"{name}: app process restarted {restarts}x (pid changed): crash or kill")
        mem = [r["pss_mb"] for r in rs if r["pss_mb"] != ""]
        if len(mem) >= 3:
            first, last, peak = mem[0], mem[-1], max(mem)
            if last - first > 50 or (first and last / first > 1.3):
                out.append(f"{name}: memory grew {first} -> {last} MB (peak {peak}): possible leak")
        temps = [r["temp_c"] for r in rs if r["temp_c"] != ""]
        if temps and max(temps) >= 42:
            out.append(f"{name}: battery temperature reached {max(temps)} °C")
        bats = [(r["t_s"], int(r["battery"])) for r in rs if r["battery"] != "" and not r["charging"]]
        if len(bats) >= 2 and bats[-1][0] > bats[0][0]:
            per_h = (bats[0][1] - bats[-1][1]) * 3600 / (bats[-1][0] - bats[0][0])
            if per_h >= 20:
                out.append(f"{name}: battery drained {per_h:.0f} %/h on battery")
        new_err = rs[-1]["errors"] - crashes_before.get(phone, 0)
        if new_err > 0:
            out.append(f"{name}: {new_err} new crash.log entries (see metrics/soak-crash-*.log)")
        lead = {r["leader"] for r in rs if r["alive"]}
        if len(lead) > 1:
            out.append(f"{name}: saw {len(lead)} different leaders: {', '.join(sorted(lead))}")
        if any(r["cam_fps"] not in ("", 0, 0.0) for r in rs):
            zero = [r for r in rs if r["role"] == "eyes" and r["cam_fps"] in (0, 0.0)]
            if zero:
                out.append(f"{name}: Eyes at 0 fps in {len(zero)} samples")
        drops = [r["frames_dropped"] for r in rs if r["frames_dropped"] != ""]
        if len(drops) >= 2 and drops[-1] > drops[0]:
            out.append(f"{name}: {drops[-1] - drops[0]} frames dropped (newest-frame-only Brain; "
                       f"expected under load, worrying if it grows every sample)")
    return out


def cmd_soak(a):
    devs = devices(a.dev)
    ports = {d.serial: forward(d) for d in devs}
    for d in devs:
        require_installed(d, a.pkg)
        if api_state(ports[d.serial]) is None:
            print(f"{d.tag}: app not answering, launching")
            cmd_launch(argparse.Namespace(pkg=a.pkg, dev=d.serial))
    crashes_before = {d.serial: len(crash_entries(d, a.pkg)) for d in devs}
    SOAK_CSV.parent.mkdir(exist_ok=True)
    new = not SOAK_CSV.exists()
    rows = []
    start = time.monotonic()
    end = start + a.minutes * 60
    print(f"Soak {a.minutes} min, sample every {a.every:.0f} s, {len(devs)} phones -> {SOAK_CSV.relative_to(ROOT)}"
          " (Ctrl-C stops early and still summarises)")
    try:
        with SOAK_CSV.open("a", newline="") as f:
            w = csv.DictWriter(f, fieldnames=SOAK_FIELDS)
            if new:
                w.writeheader()
            while True:
                t = time.monotonic() - start
                for d in devs:
                    try:
                        r = soak_sample(d, a.pkg, ports[d.serial], t)
                    except Exception as e:  # noqa: BLE001 - a phone dropping off USB must not end the soak
                        r = {k: "" for k in SOAK_FIELDS} | {"t_s": round(t), "phone": d.serial, "model": d.model,
                                                            "alive": 0, "errors": crashes_before[d.serial]}
                        print(f"{d.tag}: sample failed ({e})")
                    rows.append(r)
                    w.writerow(r)
                    print(f"{r['t_s']:>5}s {d.model:<10} {'up ' if r['alive'] else 'DOWN'} {r['pss_mb'] or '-':>6} MB "
                          f"{r['battery']:>3}% {r['temp_c']}°C {r['role'] or '-':<9} cam {r['cam_fps']} det {r['det_fps']} "
                          f"drop {r['frames_dropped']} err {r['errors']}")
                f.flush()
                if time.monotonic() + a.every > end:
                    break
                time.sleep(max(0.0, a.every - (time.monotonic() - start - t)))
    except KeyboardInterrupt:
        print("\n(stopped early)")
    # Keep each phone's new crash entries next to the CSV.
    for d in devs:
        entries = crash_entries(d, a.pkg)
        if len(entries) > crashes_before[d.serial]:
            out = SOAK_CSV.parent / f"soak-crash-{d.model}.log"
            out.write_text(d.shell(f"cat {CRASH_PATH.format(pkg=a.pkg)}"))
    findings = soak_summary(rows, a.minutes, crashes_before)
    print(f"\n== Soak summary ({len(rows)} samples, {(time.monotonic() - start) / 60:.1f} min)")
    for line in findings or ["nothing abnormal"]:
        print(f"  - {line}")
    (SOAK_CSV.parent / "soak-summary.txt").write_text("\n".join(findings or ["nothing abnormal"]) + "\n")

# ----------------------------------------------------------------------------- main
def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--pkg", required=True, help="Android application id")
    p.add_argument("--dev", default=None, help="only this adb serial")
    sub = p.add_subparsers(dest="cmd", required=True)
    i = sub.add_parser("install")
    i.add_argument("--apk", default=None, help="APK file (or folder of release APKs) instead of the build output")
    for name in ("doctor", "grant", "prep", "launch", "stop", "logs", "ips", "dashboard",
                 "wifi-adb", "mirror", "record"):
        sub.add_parser(name)
    f = sub.add_parser("failover-test")
    f.add_argument("--runs", type=int, default=1)
    f.add_argument("--timeout", type=float, default=15.0, help="seconds to wait for a new leader")
    f.add_argument("--settle", type=float, default=5.0, help="seconds to wait between runs")
    f.add_argument("--watch", action="append", help="extra drone base URL to observe, e.g. http://127.0.0.1:7700")
    t = sub.add_parser("torture")
    t.add_argument("--kills", type=int, default=20)
    t.add_argument("--leaves", type=int, default=10)
    t.add_argument("--handoffs", type=int, default=10)
    t.add_argument("--max-failover", type=float, default=3.5)
    t.add_argument("--hold", type=float, default=3.0)
    t.add_argument("--down", type=int, default=6, help="seconds a leaving phone stays out")
    t.add_argument("--settle", type=float, default=2.0)
    t.add_argument("--seed", type=int, default=7)
    t.add_argument("--mission", default="sweep", help="mission to run during the test ('' = none)")
    t.add_argument("--allow-repeat-findings", action="store_true",
                   help="only warn on a repeated camera+label Finding (people walking in and out)")
    c = sub.add_parser("seek-calibrate")
    c.add_argument("--photo", help="photo of the person to enrol (JPEG)")
    c.add_argument("--seconds", type=float, default=20)
    c.add_argument("--from", dest="from_file", help="recompute from a saved metrics/seek_calibration_*.json")
    c.add_argument("--apply", action="store_true", help="write the threshold into missions/seek.yaml")
    w = sub.add_parser("sweep-calibrate")
    w.add_argument("--seconds", type=float, default=30)
    w.add_argument("--from", dest="from_file", help="recompute from a saved metrics/sweep_calibration_*.json")
    w.add_argument("--apply", action="store_true", help="write the threshold into missions/sweep.yaml")
    k = sub.add_parser("soak")
    k.add_argument("--minutes", type=float, default=30)
    k.add_argument("--every", type=float, default=30, help="seconds between samples")
    r = sub.add_parser("demo-reset")
    r.add_argument("--browser", default="", help="phone that opens the dashboard: serial, cast name (J7 Prime) or model")
    a = p.parse_args()
    if a.dev == "":
        a.dev = None
    try:
        globals()["cmd_" + a.cmd.replace("-", "_")](a)
    except Fail as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(130)


if __name__ == "__main__":
    main()
