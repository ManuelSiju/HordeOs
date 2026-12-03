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

## Status (honest, 3 Dec 2026, end of M3 core)

✅ = seen working on real phones (phones only, no laptop drone) · 🟡 = built, partly verified ·
⏳ = built, not yet run on the device it needs · ❌ = not built. Edge cases with measured results:
[docs/edge-cases.md](docs/edge-cases.md).

| Challenge goal | How HordeOS does it | State |
|---|---|---|
| Multi-device discovery | Signed UDP beacon (broadcast + unicast to known peers) | ✅ A73 + Oppo, incl. a phone that drops all broadcast (M-2) |
| Capability exchange | Manifest: tools, hardware + sensor list, battery, thermal, consent, measured model latency | ✅ |
| Workload distribution | Leader turns a mission file into tasks, leases each to the best consenting drone | ✅ Sweep: Eyes → Brain on A73 + Oppo |
| Distributed execution | Eyes streams frames straight to the Brain (EfficientDet-Lite0); rescuers scan BLE | ✅ |
| Device failure handling | Election by terms; tasks moved as soon as a drone is silent 3 s | ✅ leader failover 5/5, median 2738 ms (M-1) |
| Workload migration | Crash, graceful leave, consent withdrawn, low battery → task moves with a new attempt id | ✅ Brain crash → first result 4233 ms; leave → 661 ms (T-1..T-6). ⏳ J7 Max as second Brain (T-9) |
| Result aggregation | Leader rules → Findings; one SOS card fused from every rescuer | ✅ single rescuer; ⏳ several rescuers on phones (B-6, unit tests pass) |
| Security controls | HMAC on every message, replay window, expected-winner check, remove + key rotation | ✅ rogue_sender rejected and counted (M-4); other hordes on the same Wi-Fi ignored, not counted (M-5); removal re-keys (S-1..S-4) |
| Latency handling | Newest frame only (drop, never queue), motion skip, measured infer ms in the Brain score | 🟡 works; live infer ms on the A73 is well above its 45 ms benchmark (open issue) |
| Intermittent connectivity | State every 1 s on every drone; SOS store-and-forward until the leader confirms; Gateway retries | ✅ SOS held while no Gateway (B-5) |
| Privacy | Consent OFF by default, frames in memory only, SOS id random per SOS | ✅ |

| Feature (brief) | State |
|---|---|
| Sweep: person in front of a camera → Finding with snapshot | ✅ on phones; ⏳ "< 2 s on the iPhone" not measured yet |
| Console, Mission launcher, Finding (full-screen takeover, actions), Consent sheet, QR join | ✅ |
| Beacon: SOS button, foreground-service BLE advert, rescuer Finder (hot/cold), contact over GATT, last location + age | ✅ Oppo SOS → A73 rescuer: heard < 1 s after mission start, contact 2 s later |
| Beacon: Gateway sends the SOS by SMS (demo flavor) | 🟡 no-SIM path ✅; ⏳ real SMS from the J7 Prime |
| Beacon: SOS phone that cannot advertise scans and posts to `/sos` (B-1) | ❌ capability logged only (roadmap) |
| Fall check: "Are you OK?" 30 s → auto-SOS | ✅ stillness (5 min) on the Oppo; ⏳ drop test |
| Battery roles: Relay < 25 %, heartbeat-only < 10 %, stability in the leader score | ✅ Relay in/out (R-1), low-battery fallback leader (R-2) |
| Predictive handoff: predicted time to empty / to throttle → work moves before the phone fails, measured downtime | 🟡 leader handoff on the Oppo → laptop drone, failover 32 ms (P-2); prediction shown (P-3); ⏳ Brain handoff between two phones with measured downtime (P-1) |
| Web app served by every phone; iPhone opens the Console from the invite QR | ✅ headless Chrome with no internet; ⏳ iPhone 8 Safari |
| Finder compass arrow (turn a full circle; strongest side, body-shadow method) | 🟡 built, compass verified on the Oppo; ⏳ a real turn test |
| Seek: photo → face code on the Brain (photo deleted) → each Eyes phone matches on its own camera → only a possible match leaves the phone → Confirm / Not them; 2 h expiry | 🟡 enrolment + privacy ✅ on the Oppo (code in 0.9 s, nothing private in `state`/`/view`); ⏳ a real person in front of an Eyes camera |
| Watch, Pi drone, ESP32 lite drone, LLM planner, MCP bridge | ❌ extras, after the phone features (Python laptop drone exists) |
| Metrics CSV export, store kit | ❌ M4 |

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

## Release APKs

`make keystore` once (release key in `~/.config/hordeos/release/`, password in the
gitignored `drone_app/android/key.properties`; back both up, never commit them), then
`make release`: signed, split per ABI, copied to `release/` with `SHA256SUMS`. It refuses
APKs signed with the debug key. Each phone needs only the file for its ABI (`make doctor`
prints it; `make install` picks it automatically). Demo flavor, 1.0.0, 3 Dec:

| File | Size | Which phone |
|---|---|---|
| `hordeos-1.0.0-demo-arm64-v8a.apk` | 64.2 MB | 64-bit Android: Oppo A11k (installed and run with this file), Galaxy A73 |
| `hordeos-1.0.0-demo-armeabi-v7a.apk` | 54.6 MB | phones running a 32-bit Android; check the J7 Max and J7 Prime with `make doctor` |
| `hordeos-1.0.0-demo-x86_64.apk` | 69.7 MB | emulators only (no demo phone) |

Most of each file is the two bundled models and the web app (served to the iPhone at `/app/`).
Phones that had a debug-signed build must uninstall it once (`make demo-reset` does this).
The store flavor (`make build-store`, no SEND_SMS) is packed with `python3 tools/release.py pack --flavor store`.

## Quick start (phones only)

1. Plug in the phones (USB debugging on) and run `make onboard`. It builds per-ABI release
   APKs, installs the right one on each phone, grants the permissions, keeps the screen on
   while on USB, exempts the app from battery optimisation and launches it.
2. Put all phones on the same Wi-Fi (a router or one phone's hotspot; internet not needed).
3. Phone A: **Create a new horde**. Tap the QR icon (top right) for the invite QR.
4. Other phones: **Scan QR to join**. An iPhone points its Camera app at the same QR: Safari
   opens the Console, served by the phone (`make build` bundles the web app into the APK).
5. The read-only dashboard is at `http://<any phone>:7700/` in any browser on the Wi-Fi.
6. Force-stop the leader app: another phone becomes leader within about 3 s, and the
   event log says why.

## Phone fleet commands (`make help`)

Every target acts on all connected phones; add `DEV=<serial>` for one. Logic is in
`tools/devmesh.py` (Python stdlib only).

| Command | What it does |
|---|---|
| `make doctor` | flutter doctor, adb devices, model / Android / ABI / battery / Wi-Fi IP / app version per phone |
| `make onboard` | build + install + grant + prep + launch (one command for a fresh phone) |
| `make demo-reset BROWSER=…` | demo from scratch on every phone on USB: install, wipe app state, fresh horde on the A73, others join, consent preset per phone, dashboard opened on the browser phone, ready checklist (never prints the key; skips the personal M52) |
| `make soak MINUTES=30` | every 30 s per phone: memory (TOTAL PSS), battery, temperature, app alive (pid), camera/detection fps, dropped frames, crash.log entries → `metrics/soak.csv`; then a summary of anything abnormal (restarts, memory growth, heat, fast drain, new crashes, leader changes) in `metrics/soak-summary.txt`. Each phone keeps its own crash log (native uncaught exceptions + Dart/Flutter errors) at `/sdcard/Android/data/dev.hordeos.hordeos/files/crash.log` |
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
- Anyone who sees the invite QR can join the horde (it carries the key). Don't film it for a
  horde you keep using; remove a drone to rotate the key.
- Beacon: BLE adverts and `/sos` are unauthenticated by design (anyone in trouble must be
  able to call); spoofed SOS adverts are possible and shown as "unverified" until a rescuer
  makes contact. Signal zones are RSSI bands (near / close / far), never metres.
- Fall check is a heuristic, not a medical device, and works only while the app is open
  (Android stops sensor events for background apps). Dropping the phone also counts as a fall,
  which is why it asks "Are you OK?" for 30 s first.
- The store flavor cannot send SMS itself (Play policy): the Gateway opens a pre-filled SMS for
  its owner to send. HTTP uplink for SOS is roadmap.
- `make demo-reset` hands each phone a setup file over adb (join code, name, consent preset).
  Only the sideloaded **demo** build reads it (once, then deletes it); the store build ignores
  it, because it presets consent without the owner touching the phone. On Android ≤ 10 an app
  with storage permission could plant such a file for the demo build.
- Directed broadcast assumes /24 networks (Dart cannot read netmasks).
- iPhone joins through the Flutter **web** build in Safari. A native iOS app is roadmap
  (needs a Mac to build).
- Android 7.0+ (minSdk 24, the floor of the Flutter version used).
- Seek: a match is a lead for a person to check, not an identification. The similarity
  threshold is not tuned on live faces yet. A leader failover loses the face code for new Eyes
  phones (re-launch Seek). Models: MobileFaceNet (Qualcomm AI Hub export, Apache-2.0) and ML
  Kit face detection (bundled, offline).
