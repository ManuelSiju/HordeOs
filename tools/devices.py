"""Find and deploy to every kind of drone (item 17): `make devices`, `make deploy`,
`make esp32-config`. Python stdlib only.

  devices        Android phones (adb), ESP32 boards (USB serial), Raspberry Pi (ssh)
  deploy         Android: install the APK; ESP32: compile + flash (arduino-cli);
                 Pi: copy the Python drone and run it as a service (camera Sentinel)
  esp32-config   write drone_esp32/hordeos_lite/config.h from a join string + Wi-Fi
                 (the key goes straight into the gitignored file, never to the screen)

The Pi host comes from PI=<host> (default: hordeos-pi.local, then raspberrypi.local);
ssh must work without a password (ssh-copy-id once). The Galaxy M52 is never used.
"""

from __future__ import annotations

import argparse
import os
import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
ESP_DIR = ROOT / "drone_esp32" / "hordeos_lite"
PERSONAL = ("SM-M526",)  # Galaxy M52: personal phone, never used
# USB-serial chips found on ESP32 boards (vendor id): Silicon Labs CP210x, WCH CH34x,
# Espressif native USB, FTDI. Phones also show up as ttyACM (Samsung 04e8): ignored.
ESP_VIDS = {"10c4": "CP210x", "1a86": "CH34x", "303a": "Espressif USB", "0403": "FTDI"}
PI_HOSTS = ("hordeos-pi.local", "raspberrypi.local")
FQBN = "esp32:esp32:esp32"


def run(cmd, timeout=10, **kw):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, **kw)
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return None


# ------------------------------------------------------------------ discovery
def android() -> list[tuple[str, str]]:
    r = run(["adb", "devices", "-l"])
    out = []
    for line in (r.stdout.splitlines()[1:] if r else []):
        parts = line.split()
        if len(parts) < 2 or parts[1] != "device":
            continue
        model = next((p.split(":", 1)[1] for p in parts if p.startswith("model:")), "?")
        out.append((parts[0], model))
    return out


def esp32_ports() -> list[tuple[str, str]]:
    out = []
    for tty in sorted(pathlib.Path("/sys/class/tty").glob("tty[UA][SC][BM]*")):
        dev = (tty / "device").resolve()
        for up in (dev, dev.parent, dev.parent.parent):
            vid = up / "idVendor"
            if vid.exists():
                chip = ESP_VIDS.get(vid.read_text().strip())
                if chip:
                    out.append((f"/dev/{tty.name}", chip))
                break
    return out


def pi_host(explicit: str | None) -> tuple[str, str] | None:
    for host in ([explicit] if explicit else PI_HOSTS):
        r = run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=3", host,
                 "tr -d '\\0' < /proc/device-tree/model"], timeout=8)
        if r and r.returncode == 0:
            return host, r.stdout.strip()
    return None


def cmd_devices(a) -> int:
    phones = android()
    print("Android (adb):")
    for serial, model in phones:
        note = "  personal phone: never used" if model.startswith(PERSONAL) else ""
        print(f"  {serial}  {model}{note}")
    if not phones:
        print("  none (USB debugging on, cable in, accept the prompt)")
    print("ESP32 (USB serial):")
    ports = esp32_ports()
    for port, chip in ports:
        print(f"  {port}  {chip}")
    if not ports:
        print("  none (plug the board in; some cables are power-only)")
    print("Raspberry Pi (ssh):")
    pi = pi_host(a.pi)
    print(f"  {pi[0]}  {pi[1]}" if pi else
          f"  none reachable ({a.pi or ' / '.join(PI_HOSTS)}; set PI=<host> and run ssh-copy-id <host> once)")
    print(f"arduino-cli: {'yes' if shutil.which('arduino-cli') else 'not installed (needed to flash the ESP32)'}")
    return 0


# ------------------------------------------------------------------- deploy
def deploy_android(a) -> bool:
    phones = [p for p in android() if not p[1].startswith(PERSONAL)]
    if not phones:
        print("Android: no phone connected, skipped")
        return True
    print(f"Android: installing on {', '.join(m for _, m in phones)}")
    return subprocess.call(["make", "-C", str(ROOT), "install"]) == 0


def deploy_esp32(a) -> bool:
    ports = esp32_ports()
    if not ports:
        print("ESP32: no board connected, skipped")
        return True
    if not (ESP_DIR / "config.h").exists():
        print("ESP32: no config.h yet. Run: make esp32-config JOIN='<join string>' SSID=<wifi> PASS=<password>")
        return False
    cli = shutil.which("arduino-cli")
    if not cli:
        print("ESP32: arduino-cli is not installed. Install it (https://arduino.github.io/arduino-cli/), then:\n"
              "  arduino-cli core install esp32:esp32\n  arduino-cli lib install WebSockets\n  make deploy")
        return False
    port = ports[0][0]
    print(f"ESP32: compiling and flashing {port}")
    ok = subprocess.call([cli, "compile", "--fqbn", FQBN, str(ESP_DIR)]) == 0
    return ok and subprocess.call([cli, "upload", "-p", port, "--fqbn", FQBN, str(ESP_DIR)]) == 0


SERVICE = """[Unit]
Description=HordeOS drone (Pi camera Sentinel)
After=network-online.target

[Service]
WorkingDirectory=%h/hordeos/drone_py
ExecStart=/usr/bin/python3 -m hordeos_drone --name "{name}" --camera pi --lend camera --quiet
Restart=always
RestartSec=3

[Install]
WantedBy=default.target
"""


def deploy_pi(a) -> bool:
    pi = pi_host(a.pi)
    if not pi:
        print("Pi: none reachable, skipped (PI=<host>, ssh-copy-id <host>)")
        return True
    host = pi[0]
    print(f"Pi: deploying to {host} ({pi[1]})")
    run(["ssh", host, "mkdir -p ~/hordeos/drone_py ~/hordeos/config ~/.config/systemd/user"], timeout=15)
    for src, dst in ((ROOT / "drone_py" / "hordeos_drone", "~/hordeos/drone_py/"),
                     (ROOT / "config" / "scoring.yaml", "~/hordeos/config/")):
        r = run(["scp", "-q", "-r", str(src), f"{host}:{dst}"], timeout=60)
        if not r or r.returncode != 0:
            print(f"Pi: copy failed: {src.name}")
            return False
    join = os.environ.get("JOIN", "")
    if join:
        # The join string goes over ssh stdin into the Pi's private config, never argv.
        code = ("import sys,pathlib; sys.path.insert(0, str(pathlib.Path.home()/'hordeos'/'drone_py'));"
                "from hordeos_drone.crypto import parse_join_string; from hordeos_drone.config import save_mesh, DEFAULT_HOME;"
                "k, s = parse_join_string(sys.stdin.read().strip()); save_mesh(DEFAULT_HOME, k, s); print('horde key saved')")
        r = run(["ssh", host, f"python3 -c \"{code}\""], timeout=20, input=join)
        print("Pi: " + (r.stdout.strip() if r and r.returncode == 0 else "could not save the horde key"))
    unit = SERVICE.format(name=a.name)
    r = run(["ssh", host, "cat > ~/.config/systemd/user/hordeos.service && systemctl --user daemon-reload && "
             "systemctl --user enable --now hordeos.service && loginctl enable-linger $USER"], timeout=30, input=unit)
    if not r or r.returncode != 0:
        print("Pi: service not started. On the Pi: sudo apt install -y python3-aiohttp python3-psutil "
              "python3-opencv python3-picamera2; then make deploy again")
        return False
    print("Pi: running (journalctl --user -u hordeos -f on the Pi shows its log)")
    return True


def cmd_deploy(a) -> int:
    ok = True
    for name, fn in (("android", deploy_android), ("esp32", deploy_esp32), ("pi", deploy_pi)):
        if a.only and name not in a.only.split(","):
            continue
        ok = fn(a) and ok
    return 0 if ok else 1


def cmd_esp32_config(a) -> int:
    sys.path.insert(0, str(ROOT / "drone_py"))
    from hordeos_drone.crypto import parse_join_string  # noqa: E402
    join = os.environ.get("JOIN", "")
    if not join or not a.ssid:
        print("Usage: make esp32-config JOIN='<join string>' SSID=<wifi name> PASS=<wifi password> [NAME='Water sensor']")
        return 1
    key, _ = parse_join_string(join)
    text = (ESP_DIR / "config.h.example").read_text()
    def put(name, value):
        nonlocal text
        lines = [f'#define {name} "{value}"' if ln.startswith(f"#define {name} ") else ln for ln in text.splitlines()]
        text = "\n".join(lines) + "\n"
    put("WIFI_SSID", a.ssid)
    put("WIFI_PASS", os.environ.get("PASS", ""))
    put("MESH_KEY_HEX", key.hex())
    put("DRONE_NAME", a.name)
    out = ESP_DIR / "config.h"
    out.write_text(text)
    out.chmod(0o600)
    print(f"Wrote {out.relative_to(ROOT)} (gitignored, mode 600). Next: make deploy ONLY=esp32")
    return 0


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    d = sub.add_parser("devices")
    d.add_argument("--pi")
    e = sub.add_parser("deploy")
    e.add_argument("--pi")
    e.add_argument("--only", help="android,esp32,pi")
    e.add_argument("--name", default="Pi camera")
    c = sub.add_parser("esp32-config")
    c.add_argument("--ssid")
    c.add_argument("--name", default="Water sensor")
    a = p.parse_args()
    return {"devices": cmd_devices, "deploy": cmd_deploy, "esp32-config": cmd_esp32_config}[a.cmd](a)


if __name__ == "__main__":
    sys.exit(main())
