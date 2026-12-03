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
        return [Device(dev)]
    if not ready:
        raise Fail("No Android device connected. Plug in a phone with USB debugging on "
                   "(Settings > Developer options), set USB mode to 'File transfer', accept the prompt, "
                   "then check: adb devices -l")
    by_hw = {}
    for serial in sorted(ready, key=lambda s: ":" in s):  # USB first
        d = Device(serial)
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


def pick_apk(d):
    """The split APK matching the phone's preferred ABI, else the universal APK.
    Demo flavor first (what `make build` makes), then store, then unflavored."""
    for flavor in ("-demo", "-store", ""):
        for abi in d.abis():
            apk = APK_DIR / f"app-{abi}{flavor}-release.apk"
            if apk.exists():
                return apk, abi
        fat = APK_DIR / f"app{flavor}-release.apk"
        if fat.exists():
            return fat, "universal"
    raise Fail(f"No APK in {APK_DIR} for ABIs {d.abis()}. Run: make build")


def cmd_install(a):
    for d in devices(a.dev):
        apk, abi = pick_apk(d)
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


# ----------------------------------------------------------------------------- main
def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--pkg", required=True, help="Android application id")
    p.add_argument("--dev", default=None, help="only this adb serial")
    sub = p.add_subparsers(dest="cmd", required=True)
    for name in ("doctor", "install", "grant", "prep", "launch", "stop", "logs", "ips", "dashboard",
                 "wifi-adb", "mirror", "record"):
        sub.add_parser(name)
    f = sub.add_parser("failover-test")
    f.add_argument("--runs", type=int, default=1)
    f.add_argument("--timeout", type=float, default=15.0, help="seconds to wait for a new leader")
    f.add_argument("--settle", type=float, default=5.0, help="seconds to wait between runs")
    f.add_argument("--watch", action="append", help="extra drone base URL to observe, e.g. http://127.0.0.1:7700")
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
