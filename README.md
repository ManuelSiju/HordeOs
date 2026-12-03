# HordeOS

> *Many devices. One mind.*

Nearby phones cooperatively become one computer over local Wi-Fi, with **no internet**.
Every device runs a **drone**. Drones find each other, publish what they can do, elect a
**leader**, and (from M2) the leader splits a mission into tasks and leases each one to the
best drone. If a drone dies, leaves or runs low on battery, its work moves elsewhere.
Every message is signed.

SpectoV National Hackathon 2026 · App Development · SNH-AD-04 *DeviceMesh*.

**Phone-first:** every core feature runs on phones alone. Laptop, Raspberry Pi and ESP32
are optional extras ("open protocol: any device can join").

## Status (honest)

| Milestone | What | State |
|---|---|---|
| M1 | Signed protocol (Dart + Python, shared test vectors) | ✅ 38/38 vectors pass in both |
| M1 | UDP discovery, peer table, leader election with terms, failover | ✅ automated tests (Python cluster, Dart parity 40/40) |
| M1 | Flutter app: create/join, status, peers, events, leave | ✅ builds (APK + web) |
| M1 | Dashboard served by every drone, phone layout, failover reconnect | ✅ checked in a headless browser against virtual drones |
| M1 | **Phones-only acceptance** (A73 + Oppo, kill leader → new leader) | ✅ discovery, one leader, failover 5/5 (`make failover-test RUNS=5`); ⏳ dashboard opened in a phone browser |
| M2 | Tasks, roles, consent, QR join, Sweep: camera → person detection → Finding | not started |
| M3 | Migration, rogue sender demo, revoke, Beacon (BLE SOS), Seek (find a face) | not started |
| M4 | Metrics export, polish, store kit | not started |

Measured on phones only (Galaxy A73, Android 16 + Oppo A11k, Android 9; home Wi-Fi, no
laptop drone), 5 force-stops of the leader alternating between the two phones, 2 Dec 2026:

| Measure | min | median | max |
|---|---|---|---|
| force-stop → new leader seen via `/api/state` (laptop clock, 100 ms polling) | 2641 ms | 2738 ms | 3037 ms |
| last contact with old leader → new leader accepted (drone's own clock) | 3012 ms | 3107 ms | 3184 ms |

The first is shorter because the old leader's last heartbeat came up to 1 s before it was
killed. Laptop virtual drones on localhost: 3.1–3.6 s, graceful leave < 1.5 s.
Found on the way: the Oppo drops all incoming UDP broadcast (ColorOS) even with a
MulticastLock, so beacons are also unicast to known peers (CLAUDE.md D10).

## Quick start (phones only)

1. Plug in the phones (USB debugging on) and run `make onboard`. It builds per-ABI release
   APKs, installs the right one on each phone, grants the permissions, keeps the screen on
   while on USB, exempts the app from battery optimisation and launches it.
2. Put all phones on the same Wi-Fi (a router or one phone's hotspot; internet not needed).
3. Phone A: **Create a new horde**. Tap the QR icon (top right) to see the join code and
   the dashboard URL.
4. Phone B: paste the join code and tap **Join horde**. For development you can type it over
   USB: `adb shell "input text 'hordeos://join?m=...&k=...&p=...'"`.
5. Open the dashboard URL (for example `http://192.168.43.1:7700/`) in any phone browser on
   the same Wi-Fi.
6. Force-stop the leader app: another phone becomes leader within about 3 s, and the
   event log says why.

## Phone fleet commands (`make help`)

Every target acts on all connected phones; add `DEV=<serial>` for one. Logic is in
`tools/devmesh.py` (Python stdlib only).

| Command | What it does |
|---|---|
| `make doctor` | flutter doctor, adb devices, model / Android / ABI / battery / Wi-Fi IP / app version per phone |
| `make onboard` | build + install + grant + prep + launch (one command for a fresh phone) |
| `make logs DEV=…` | logcat for tag `HordeOS` (every drone event) plus crashes |
| `make ips` / `make dashboard` | each phone's Wi-Fi IP / its dashboard URL and whether the drone answers |
| `make failover-test RUNS=5` | finds the leader phone, force-stops it, polls `GET /api/state` on the others every 100 ms, prints the failover ms, appends `metrics/failover.csv`, relaunches the old leader |
| `make wifi-adb` | ADB over Wi-Fi (port 5555) so phones can be unplugged for filming |
| `make mirror DEV=…` / `make record DEV=…` | scrcpy window / recording to `recordings/` |
| `make virtual N=3 JOIN='hordeos://…'` | Python virtual drones on the laptop (dev only) |

`GET /api/state` on any drone (port 7700) returns `{me, name, term, leader, leader_name,
last_failover_ms, peers:[{id, name, role, status, ip}]}`.

## Developer tools (laptop, optional)

```bash
cd drone_py && python3 -m venv .venv && .venv/bin/pip install aiohttp psutil pytest pytest-asyncio
.venv/bin/pytest                                              # protocol, election, live cluster tests
.venv/bin/python -m hordeos_drone --create --virtual 5        # 5 simulated drones, REPL: list / kill i / battery i N ...
.venv/bin/python -m hordeos_drone --join "hordeos://join?..." # laptop joins a phone horde as an extra drone
cd ../drone_app && flutter test                               # Dart vectors + election parity with Python
dart run tool/headless_drone.dart "hordeos://join?..."        # the phone core, headless, for interop runs
```

Regenerate shared vectors after a protocol change: `drone_py/.venv/bin/python tests/gen_vectors.py`
and `tests/gen_election_vectors.py`.

## Architecture (M1)

- **Discovery:** signed UDP beacon on port 7701 every second, to 255.255.255.255 and the
  /24 directed broadcast; Android holds a `MulticastLock`. Every beacon is also unicast to
  the join-code IPs and to every peer already heard, because some phones (our Oppo A11k,
  ColorOS) drop incoming broadcast even with the lock held.
- **Control:** WebSocket on port 7700, star around the leader: drones send `hello` and
  1 Hz `heartbeat`; the leader sends `state` every second. HTTP on the same port serves the
  dashboard.
- **Election:** integer scores, deterministic expected winner, terms. Details in
  [docs/protocol.md](docs/protocol.md).
- **Runtimes:** `drone_app/` (Flutter: Android, Linux, web), `drone_py/` (Python asyncio,
  laptop/Pi + virtual drones). Same protocol, same test vectors.

## Limits (stated, not hidden)

- Shared mesh key: a compromised member can sign messages until it is removed (Console →
  tap a phone → Remove rotates the key, see docs/protocol.md). It could also have tampered
  with key-exchange values before the removal; per-device keys are roadmap. Python/ESP32
  drones can't be re-keyed and drop out on rotation.
- The dashboard feed (`/view`) is read-only and unsigned: anyone on the same Wi-Fi can
  watch mesh state (no camera frames or snapshots are ever sent on it).
- The benchmark is synthetic (hashing) until a real model runs in M2; it is labelled
  "synthetic" wherever it appears.
- Directed broadcast assumes /24 networks (Dart cannot read netmasks).
- iPhone joins through the Flutter **web** build in Safari. A native iOS app is roadmap
  (needs a Mac to build).
- Android 7.0+ (minSdk 24, the floor of the Flutter version used).
