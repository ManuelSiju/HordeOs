# HordeOS — Owner guide

> *Many devices. One mind.*

This is the one document you need to understand, run, change and release HordeOS. It assumes you know some programming but nothing about this project. Read it front to back once; after that, use it as a reference (each chapter stands on its own).

Code comments point into this guide by chapter name, for example `docs/OWNER_GUIDE.md "Protocol"`, or by decision number, for example `docs/OWNER_GUIDE.md D13`. Chapter names and decision numbers therefore never change.

**Contents**

1. [What HordeOS is](#what-hordeos-is)
2. [Words you will meet](#words-you-will-meet)
3. [Project rules](#project-rules)
4. [Devices](#devices)
5. [Repo layout](#repo-layout)
6. [Setting up a computer from zero](#setting-up-a-computer-from-zero)
7. [Architecture](#architecture)
8. [One horde, start to finish](#one-horde-start-to-finish)
9. [Protocol](#protocol)
10. [Election, scores and roles](#election-scores-and-roles)
11. [Tasks](#tasks)
12. [Missions](#missions)
13. [Beacon](#beacon)
14. [Seek](#seek)
15. [Security](#security)
16. [Privacy](#privacy)
17. [UI and design](#ui-and-design)
18. [Other features](#other-features)
19. [Commands](#commands)
20. [Testing](#testing)
21. [Edge cases](#edge-cases)
22. [Measured results](#measured-results)
23. [Running a demo](#running-a-demo)
24. [Troubleshooting](#troubleshooting)
25. [Release and Play Store](#release-and-play-store)
26. [Decisions D1–D25](#decisions-d1d25)
27. [Known issues and limits](#known-issues-and-limits)
28. [Hardware checks still to do](#hardware-checks-still-to-do)
29. [Questions people ask](#questions-people-ask)
30. [Milestones](#milestones)

---

## What HordeOS is

**The problem.** In a disaster (a landslide, a collapsed building, a flood, a lost child in a crowd) the phone network is often the first thing to fail. The people on the scene still carry phones with cameras, microphones, GPS, Bluetooth and fast processors, but each phone works alone, and most helpful apps need the cloud.

**The idea.** HordeOS lets nearby devices form one temporary computer over local Wi-Fi with **no internet**. Every device runs the same program, called a **drone**. Drones:

1. find each other on the Wi-Fi,
2. publish what they can do (camera, mic, compute, battery, internet, ...) and what their owner agreed to lend,
3. elect a **leader**,
4. the leader splits a **mission** into **tasks** and leases each task to the best drone,
5. when a drone dies, leaves, overheats or runs low on battery, its work moves elsewhere automatically,
6. results are turned into **Findings** that a person acts on.

Every message is signed with a shared horde key; every owner chooses what their device lends, and everything starts switched off.

**Origin.** Built solo for the SpectoV National Hackathon 2026, App Development track, challenge **SNH-AD-04 DeviceMesh: Phones That Cooperatively Become One Computer**. The challenge asked for: multi-device discovery, capability exchange, workload distribution, distributed execution, device failure handling, workload migration, result aggregation, security controls, latency handling, intermittent connectivity and privacy. Every one of those is shown working on real phones.

**The four missions** (all run on the same engine; a mission is a YAML file):

| Mission | In one line |
|---|---|
| **Sweep** (main) | Volunteers' phone cameras search an area; one phone runs person detection; a Finding with a snapshot reaches whoever started the mission. |
| **Beacon** | A person in trouble taps **SOS** without joining anything. Their phone becomes a Bluetooth beacon. Rescuer phones hear it, a hot/cold Finder guides a rescuer in, the full SOS is read up close and relayed until a phone with a SIM texts it out. |
| **Seek** | Find one person by face in a crowd. A photo becomes a face code and is deleted; each camera phone compares faces on the phone itself; only a possible match leaves the phone, and a person confirms it. |
| **Watch** (experimental, hidden) | Old phones and an ESP32 water sensor guard a fence or a water level. |

Mission names in the app are exactly **Sweep, Beacon, Seek, Watch**. No event or place names (festivals, disasters) appear in the UI; they belong only in pitch material.

---

## Words you will meet

| Word | Meaning |
|---|---|
| **Horde** | A group of drones that share one horde key. One Wi-Fi network per horde. |
| **Drone** | One running copy of HordeOS on a device (phone app, browser page, Python process, ESP32). |
| **Mesh key / horde key** | Random 256-bit secret every member holds. Signs every message. Carried in the invite QR. |
| **Mesh id** | First 8 hex characters of SHA-256(mesh key). Shown as `HORDE-9043`. Lets drones tell hordes apart without the key. |
| **Join string / invite** | `hordeos://join?m=<mesh id>&k=<key>&p=<ip:port,...>` (plus Wi-Fi details when a phone hosts the hotspot). Shown as a QR. Anyone who sees it can join. |
| **Envelope** | The JSON wrapper around every message: version, mesh id, sender, sequence number, type, term, body, signature. |
| **Term** | Election round number. Goes up by one at every election. Higher term always wins. |
| **Leader** | The elected drone: keeps the task table, gives out tasks, turns results into Findings, broadcasts the horde state every second. |
| **Role** | What a drone does in the current mission: Brain, Eyes, Ears, Gateway, Relay, Sentinel, Commander, Beacon, Standby. Leader is a badge on top of a role. |
| **Tool** | One capability a drone offers, e.g. `camera.stream`, `vision.detect`, `face.match`, `ble.scan`, `sms.send`. |
| **Manifest** | A drone's self-description: tools, hardware, live stats (battery, heat, load), consent switches. Sent in every beacon and heartbeat. |
| **Consent / lending** | Per-capability switches the owner sets (camera, mic, location, compute, internet, share frames, Bluetooth, SMS). All OFF on a new phone. |
| **Task** | One unit of work: "run `vision.detect` for camera X". Has an id, an attempt number and a lease. |
| **Lease** | How long a task stays with a drone without hearing from it (3 s). Renewed by heartbeats. Expiry → the task moves, with a new attempt number. |
| **Finding** | Something a person should look at: "Person found 93 %", "SOS", "Possible match". Has buttons (Acknowledge, Guide me, Confirm...). |
| **Mission pack** | A `missions/*.yaml` file: inputs, roles, tools, rules, Finding layout, buttons. |
| **Commander** | The person/device that started the mission. |
| **Console** | The coordinator screen: missions, Findings, phones, metrics. Works on a phone, in a browser and on a wide screen. |
| **Dashboard** | A single HTML page every phone serves at `http://<phone>:7700`. Read-only view for any browser. |
| **DEMO profile** | `make demo-reset`: a fixed setup for filming (which phone leads, which lends what). |
| **Predictive handoff** | A drone that predicts it will run empty or overheat within 2 minutes hands its work over before it fails. |

---

## Project rules

These rules came from the original brief and still bind every change.

- **Phone first.** Every core capability (discovery, election, roles, failover, detection, Beacon SOS, Seek, Findings, dashboard) must run on phones alone. The laptop, Raspberry Pi and ESP32 are optional extras and are never required.
- **The dashboard lives on a phone.** It is served by a phone and viewed on a phone browser, so it must read well on a portrait phone screen.
- **iOS = Flutter web.** The iPhone joins through the web build of the same app in Safari. Never claim a native iOS app (building one needs a Mac; it is on the roadmap).
- **Working software over features.** Never stub a feature and present it as done. Anything not built is listed as roadmap or experimental.
- **The mesh never depends on an LLM.** Mission packs are the default planner. Any AI planner output is validated, with a rules fallback.
- **No wall clock** for security or leases (phone clocks differ by seconds). Use per-sender counters and leader-local monotonic timers. Clock time is for display only.
- **Privacy defaults:** every consent switch starts OFF; camera frames live in memory only; audio never leaves the Ears phone.
- **No cloud, no internet at runtime.** Models are bundled at build time.
- **Never queue frames, never store frames or bystander faces, never log raw audio.**
- **Never claim accuracy or scale that was not measured.** Every number in the README has a device and a date.
- **Readable code** for a solo developer strong in Python/Java, OK in Dart, weak in JavaScript: comment the non-obvious, prefer small files, no build step for the dashboard.
- **Secrets never in git:** the mesh key, join codes, the release keystore, `drone_app/android/key.properties`, `drone_esp32/hordeos_lite/config.h`.
- **Never use the Galaxy M52** (the owner's personal phone). The tools skip it.

---

## Devices

| Device | Notes | Typical role |
|---|---|---|
| Galaxy A73 (8 GB, Snapdragon) | strongest phone | Leader + Brain |
| Galaxy J7 Max | mid/old | Eyes |
| Galaxy J7 Prime (3 GB, SIM) | old Android | Gateway / Ears / Relay |
| Oppo A11k (2 GB, Android 9, ColorOS) | very weak; ignores UDP broadcast and broadcast ARP | Eyes, or the SOS phone |
| iPhone 8 | no Mac → **web build in Safari** only | Commander |
| Raspberry Pi Zero 2 W + camera | Python drone | Sentinel camera (optional) |
| ESP32 | Arduino lite drone | water sensor + siren (optional) |
| Linux laptop | optional drone + dev machine | test tools, attacker for the demo |
| Galaxy M52 | **personal phone — never used** | — |

Android minimum is 7.0 (minSdk 24, D1). Features that need newer Android degrade gracefully (thermal status needs API 29+, some Wi-Fi tricks only work up to Android 9).

---

## Repo layout

```
README.md                 public overview for evaluators
LICENSE                   MIT
THIRD_PARTY_NOTICES.md    licences of every package and model
Makefile                  every command (make help)
config/scoring.yaml       leader and Brain score weights, read by every runtime (D22)
missions/                 sweep.yaml, beacon.yaml, seek.yaml, watch.yaml: the only place a mission is defined
docs/
  OWNER_GUIDE.md          this guide
  privacy-policy.md       privacy policy (also shown in the app and served at /privacy)
  assets/logo.svg
drone_app/                Flutter app: Android, Linux desktop, web
  lib/core/               protocol + horde logic, pure Dart (no dart:io), runs on web too
  lib/net/                transport: transport_io.dart (phones: UDP, server), transport_web.dart (browser: WebSocket client)
  lib/platform/           wrappers around Android platform channels (BLE, compass, hotspot, SMS, storage, ...)
  lib/tools/              what a phone can do: camera, detector, faces, ears, Bluetooth scan, SMS, presence
  lib/ui/                 theme.dart, screens/ (join, drone, console), overlays/, widgets/
  lib/app_state.dart      glue between the drone and the UI
  android/app/src/main/kotlin/dev/hordeos/hordeos/   Kotlin platform channels
  assets/dashboard/index.html   the dashboard (one file, vanilla JS)
  test/                   Flutter unit tests
drone_py/                 Python drone (laptop, Raspberry Pi), --virtual N test clusters, tests
drone_esp32/hordeos_lite/ Arduino lite drone (own SHA-256/HMAC/JSON), host test
tests/                    shared vectors: protocol_vectors.json, election_vectors.json (+ generators)
tools/                    phone fleet control, failover/torture tests, calibration, rogue sender, release
store/                    Play Store listing, permissions table, icon, feature graphic, screenshots
metrics/                  measured results (CSV + summaries)
```

### Inside `drone_app/lib/core/` (the heart)

| File | What it does |
|---|---|
| `canonical.dart` | Canonical JSON encoder, byte-identical to Python's (D3). |
| `crypto.dart` | Key generation, mesh id, join strings, HMAC. |
| `envelope.dart` | `seal()` a message, `open()` and check one (the drop checks in "Protocol"). |
| `replay.dart` | 64-wide sliding replay window per sender (D5). |
| `rekey.dart` | Key rotation after a drone is removed (X25519 + ChaCha20-Poly1305). |
| `scores.dart` | Leader and Brain scores from `config/scoring.yaml`. |
| `election.dart` | Who may lead, expected winner, claims. |
| `peers.dart` | Peer table: alive / suspect / dead. |
| `drone.dart` | The orchestrator (biggest file): peers, election, state, tasks, Findings, events, reports. |
| `tasks.dart`, `scheduler.dart` | Task table, leases, attempts; picking the best drone for each task. |
| `missions.dart` | Loads a mission YAML into a typed object. |
| `findings.dart` | Mission `rules` → Findings. |
| `secrets.dart`, `facecode.dart` | Seek: private inputs that never enter the shared state; face-code maths. |
| `sos.dart` | Beacon: fuses rescuer readings into one SOS Finding; SMS text; floor estimate. |
| `drain.dart` | Predictive handoff: time to empty / time to overheat. |
| `geo.dart`, `direction.dart` | Radar and sighting maths; Bluetooth direction from one slow turn. |
| `fall_rule.dart` | Fall / stillness check rules. |
| `goal_planner.dart`, `intent_prompt.dart`, `ask.dart` | Goal chat: typed goal → mission; optional remote AI reading (D25). |
| `preflight.dart`, `report.dart` | "Is the horde ready?" checklist; end-of-mission report. |
| `notes.dart` | Horde messages ("Message the horde"). |
| `events.dart` | Event log ring buffer (plain-language rows). |
| `profile.dart` | DEMO profile and provisioning keys (D20). |
| `runner.dart` | Runs the tool for each task this drone holds. |

### Kotlin platform channels (`drone_app/android/.../hordeos/`)

| File | What it does |
|---|---|
| `MainActivity.kt` | Registers the channels; multicast lock; system info. |
| `SystemChannel.kt` | Battery, thermal status, wake lock, Wi-Fi details, web-app file serving. |
| `BleChannel.kt` | Bluetooth advertise, scan, GATT server/client for SOS contact. |
| `SosService.kt` | Foreground service that keeps the SOS advertising alive when the app is swiped away. |
| `FaceChannel.kt` | ML Kit face detection + alignment for Seek (EXIF-rotated input). |
| `FrameChannel.kt` | Fast camera frame conversion. |
| `EarsChannel.kt` | Microphone DSP: whistle, knock; offline "help" recognition. |
| `SmsChannel.kt` | Gateway SMS (direct in `demo`, pre-filled intent in `store`). |
| `CompassChannel.kt`, `Motion.kt`, `MotionChannel.kt`, `Baro.kt` | Heading, stillness/fall, barometer. |
| `Hotspot.kt` | A phone hosts its own Wi-Fi (LocalOnlyHotspot). |
| `CrashLog.kt` | Writes native crashes to `crash.log`. |

### Python drone (`drone_py/hordeos_drone/`)

Same protocol as the app: `canonical.py`, `crypto.py`, `envelope.py`, `replay.py`, `scores.py`, `election.py`, `peers.py`, `drone.py` (orchestrator), `server.py` (aiohttp HTTP + WebSocket on one port), `session.py`, `hub.py`, `tasks.py`, `camera.py` (Pi camera / OpenCV), `water.py` (water level, or `--water sim`), `cli.py`.

---

## Setting up a computer from zero

You need Linux (tested), `make`, `git`, Python 3.11+, and for the app: Flutter 3.41+ with the Android SDK, JDK 17 and `adb`.

1. **Clone** the repo and `cd` into it.
2. **`make setup`**: creates `drone_py/.venv`, installs Python deps, runs `flutter pub get`, downloads the AI models (`make models`: EfficientDet-Lite0 4.4 MB, MobileFaceNet 4 MB), and prints anything missing.
3. **`make test`**: every unit test (Python, Flutter + analyzer, ESP32 host test). All must pass.
4. **Try without phones:** `make try` starts 3 virtual drones and the dashboard at http://127.0.0.1:7700/. Type `kill 0` to kill the leader; another drone takes over in about 3 s. `list` shows terms and scores. Ctrl-C ends.
5. **Phones:** turn on USB debugging (Settings → About → tap Build number 7×, then Developer options → USB debugging), plug in, accept the prompt (choose "Always allow"). `make doctor` lists what each phone has. Then `make onboard` builds, installs, grants permissions, keeps the screen on and launches.
6. **Without Flutter:** put the APKs in `release/` and run `make phones`.
7. **Release signing (once):** `make keystore` creates the key in `~/.config/hordeos/release/` and `drone_app/android/key.properties` (gitignored). **Back both up**: without them you can never update a published app.

To use the app by hand on two phones: phone 1 **Start a new horde**; phone 2 **Scan QR to join** (the QR icon, top right on phone 1). Tap the lending pill at the bottom of each phone and switch on what it lends. Console → **Mission** → Sweep → **Start Sweep**.

---

## Architecture

### One protocol, three runtimes

| Runtime | Where | Notes |
|---|---|---|
| `drone_app/` (Flutter) | Android phones, Linux desktop, **web** | The web build cannot use `dart:io`, UDP or host a server: it is a WebSocket client to a phone and fails over to other known phones. Conditional imports keep `lib/core/` pure Dart. |
| `drone_py/` (Python 3.11 asyncio) | laptop, Raspberry Pi | `--virtual N` runs N drones in one process for testing election and migration without phones. |
| `drone_esp32/` (Arduino C++) | ESP32 | Lite drone: beacon, heartbeat, tools only; never leader. |

All three sign the same message the same way, proven by the shared vectors in `tests/`.

### Network

- **Local Wi-Fi**: a router with the internet unplugged, or one phone's hotspot (the app can host one itself, see "Other features").
- **Discovery**: a signed UDP **beacon** on port **7701** every second, broadcast to the subnet **and** unicast to every known peer and to the addresses in the join string (D10: some phones drop all broadcast). Android needs a `WifiManager.MulticastLock` or broadcasts are dropped.
- **Control channel**: WebSocket + JSON on port **7700**, a star around the leader. The same port serves HTTP: the dashboard at `/`, the web app at `/app/`, `/report.txt`, `/report.csv`, `/privacy`, and `/view` (dashboard feed).
- **Data channel**: direct drone-to-drone WebSocket with binary frames (16-byte header: task-id hash, frame number; then a JPEG). Heavy data never goes through the leader.

### State

Everything is **in memory**. The leader broadcasts the full state (term, roles, task table, Findings, version) every second and every drone keeps the latest copy, so a new leader resumes without losing work. The event log is a ring buffer, exportable as CSV.

```mermaid
flowchart LR
  subgraph Horde["Local Wi-Fi, no internet"]
    L["Leader phone<br/>election · task table · rules → Findings"]
    B["Brain phone<br/>person detection / face code"]
    E1["Eyes phone"]
    E2["Eyes phone"]
    G["Gateway phone (SIM)"]
    C["Commander: iPhone Safari"]
  end
  S(("SOS phone<br/>not in the horde"))
  E1 -- "frames, direct" --> B
  E2 -- frames --> B
  B -- "task.result" --> L
  E1 -. "heartbeat 1 Hz" .-> L
  L -. "state 1 Hz" .-> E2
  L -- "task.assign" --> G
  C <-- "WebSocket" --> L
  S -- "Bluetooth" --> E2
```

---

## One horde, start to finish

Follow one horde through its life; every step names the code that does it.

1. **Create.** Phone A taps **Start a new horde**. It generates a 256-bit key and a mesh id (`crypto.dart`), stores them, and starts its drone (`drone.dart`). It listens 3 s for an existing leader, hears none, and makes itself leader at term 1.
2. **Invite.** Phone A shows a QR: `http://<A's ip>:7700/app/#hordeos://join?...`. The join string is after `#`, so browsers never send it to a server.
3. **Join.** Phone B scans it (Join → **Scan QR to join**). B now knows the key and A's address. Both send beacons every second (`transport_io.dart`); each sees the other's manifest and adds it to its peer table (`peers.dart`).
4. **Connect.** B opens a WebSocket to the leader and sends `hello` with its manifest. The leader answers `welcome`. From now on B sends a `heartbeat` every second and receives `state` every second.
5. **Consent.** B's owner opens the Consent sheet and lends Camera. B's manifest now says `consent.camera = true`; the leader sees it in the next heartbeat.
6. **Mission.** Someone presses **Start Sweep** (or types a goal: "search this area for people" → the goal planner picks Sweep). A `mission` message goes to the leader; the sender becomes Commander.
7. **Plan.** The leader reads `missions/sweep.yaml`. Roles: Brain needs `vision.detect`, Eyes needs `camera.stream`. It creates tasks and gives each to the best drone that lends what it needs (`scheduler.dart`): Brain to the best brain score with compute lent, Eyes to every phone lending its camera.
8. **Run.** B (Eyes) captures up to 5 fps, resizes to 480 px JPEG, skips frames with no motion, and sends frames **directly** to the Brain. The Brain keeps only the newest frame per camera and runs EfficientDet-Lite0.
9. **Find.** The Brain sends `task.result` with detections. The leader's rule (`person ≥ 60 %`, `findings.dart`) creates a Finding "Person found" with the snapshot, place and time. It is high priority, so it opens full screen on every phone.
10. **Act.** Someone presses **Acknowledge**. The leader records who did it; every screen shows "Acknowledged by A73".
11. **Failure.** Phone A (leader + Brain) is killed. B misses 3 heartbeats (or sees its link close, then waits 1.5 s), raises the term, and, being the expected winner, claims leadership. It already has the last state, so it re-creates the Brain task on the best remaining drone. Measured on phones: new leader in a median 1.66 s.
12. **End.** The Commander presses **End**. Tasks stop, secrets are wiped, and every drone keeps its own mission report (Console → report; `GET /report.txt`).

---

## Protocol

This chapter is the wire reference. Every runtime must pass `tests/protocol_vectors.json`.

### Envelope

```json
{"body":{},"from":"<uuid>","mesh":"<8 hex>","seq":1,"term":0,"type":"beacon","v":1}
```

| Field | Meaning |
|---|---|
| `v` | protocol version, `1` |
| `mesh` | first 8 hex chars of SHA-256(mesh key) |
| `from` | sender drone UUID (made on first launch and kept) |
| `seq` | `boot_count × 2^32 + n`, increasing per process (D6) |
| `type` | message type (below) |
| `term` | sender's current election term |
| `body` | type-specific object |

A drone that sees its own UUID used from another address regenerates the UUID if it is the newer process.

### Canonical JSON (what gets signed)

Byte-identical to Python `json.dumps(obj, sort_keys=True, separators=(',',':'), ensure_ascii=True)` (D3):

- keys sorted, ASCII only, no whitespace;
- **integers only** (D2). Floats and NaN are rejected by every encoder; |n| ≤ 2^53−1. That is why battery load is `load_pct` 0–100 and scores are 0–1000;
- strings escape `\" \\ \b \f \n \r \t`; other characters below 0x20 and every character above 0x7e become `\uXXXX` (lowercase hex, UTF-16 units, so an emoji becomes a surrogate pair);
- `true`, `false`, `null` as usual.

### Signature and wire form (D4)

```
canon = canonical(envelope without "sig")
sig   = hex(HMAC-SHA256(mesh_key, canon))        # 64 lowercase hex chars
wire  = canon[:-1] + ',"sig":"' + sig + '"}'
```

The receiver never re-canonicalizes: it checks the HMAC over the raw bytes with the signature suffix cut off. That keeps Dart, Python and C++ in agreement.

### Receive checks, in order

The first failure drops the message and (except where said) counts a security event with that reason.

1. `size`: wire ≤ 65 536 bytes (binary frames ≤ 200 KB). Oversize is rejected, never queued.
2. `format`: ends with `,"sig":"<64 hex>"}`.
3. `mesh`: the wire's last `"mesh":"…"` equals our mesh id. Plain text search, before any HMAC (D14). **Another horde is not an attack:** its messages are ignored silently and counted only as "N other hordes nearby". A mesh id our own horde used before a key rotation is a security drop `oldkey`.
4. `sig`: HMAC matches (constant-time compare).
5. `json`: parses to an object with the 7 envelope fields of the right types.
6. `version`: `v == 1`.
7. `mesh` again, on the parsed envelope.
8. `replay`: `seq` inside the sender's 64-wide window and not seen before (D5).
9. `term`: `term ≥ our term`, skipped for `beacon` and `hello` (D7).

Messages from our own UUID are ignored (we hear our own broadcasts). After a drone's `leave`, anything it sent earlier (lower seq) is dropped, so a late beacon cannot revive a leader that left (D18).

### Message types

| Type | Channel | Body |
|---|---|---|
| `beacon` | UDP 7701, 1 Hz | `{manifest, port, leader, uptime_s}` |
| `election` | UDP + WS | `{candidate, score}`; the envelope term is the claimed term |
| `hello` | WS drone → leader | `{manifest}` |
| `welcome` | WS leader → drone | `{leader, ok:true}` or `{leader, ok:false, redirect:"ip:port"}` |
| `heartbeat` | WS drone → leader, 1 Hz | `{live, uptime_s, tasks:[[id, attempt], ...]}`; running tasks renew their leases |
| `state` | WS leader → all, 1 Hz | `{version, leader, drones, mission, tasks, findings, notes, relays, ...}` |
| `leave` | UDP + WS | `{reason}` |
| `mission` | WS any → leader | `{action:"start"/"stop", id, inputs}`; the sender becomes Commander |
| `task.assign` | WS leader → assignee | the task, plus `secret` for Seek (D13) |
| `task.ack` | WS assignee → leader | `{id, attempt}`: started, lease renewed |
| `task.result` | WS assignee → leader | `{id, attempt, result}`; wrong (id, attempt, sender) → stale, discarded, counted |
| `task.fail` | WS assignee → leader | `{id, attempt, reason}`; back to pending, or failed after 3 attempts |
| `finding.action` | WS any → leader | a person pressed a Finding button |
| `note` | WS any → leader | horde message (≤ 200 chars); leader keeps the last 5 in `state.notes` |
| `ask`, `ask.reply` | WS via leader | remote AI goal reading (D25, off by default) |
| `revoke` | WS | remove a drone and rotate the key (see "Security") |
| `frame` | data channel | signed envelope only to open the session; then binary frames |

Beacon readings and SOS records are not separate types: they travel as `task.result` of the `ble.scan` and `sms.send` tools; consent travels in the manifest (D24).

### Task object

```json
{"id":"t-91","mission":"sweep","role":"brain","tool":"vision.detect","needs":["compute"],
 "input":{},"assigned":"<uuid or empty>","attempt":2,"lease_ms":3000,
 "status":"running","retries":1,"reason":"<why, in words>"}
```

Lease deadlines are leader-local monotonic times and are never sent. A new leader gives every adopted lease one fresh period.

### Manifest

```json
{"id":"...","name":"Galaxy A73","platform":"android","tools":["camera.stream","vision.detect"],
 "hw":{"ram_gb":8,"cores":8,"camera":true,"mic":true,"gps":true,"ble":true,"telephony":true,
       "sensors":["accelerometer","gyroscope","compass","light","proximity","steps"]},
 "live":{"battery":82,"charging":true,"thermal":"none","load_pct":20,"infer_ms":180,"link":80,
         "bench":"efficientdet_lite0","still":false},
 "consent":{"camera":false,"mic":false,"location":false,"compute":false,"internet":false,
            "share_frames":false,"bluetooth":false,"sms":false},
 "leader_eligible":true}
```

- `platform` ∈ android, linux, web, python, esp32. `thermal` ∈ none, light, moderate, severe, critical, emergency, shutdown. `link` 0–100 (Wi-Fi signal). `bench` says how `infer_ms` was measured.
- Optional live fields: `tte_s` (seconds to empty), `ttt_s` (seconds to throttle), `temp_dc` (battery °C × 10), `draining` + `drain_why` (D15), `still`, `screen_off`, `attended`, `geo` + `hdg` (radar, D23), `pinned` (D20).
- `kx`: the drone's X25519 public key (base64url), made fresh at every start, for key rotation.

### Dashboard feed (`GET /view`, WebSocket)

Read-only and **unsigned** (D8: browsers have no WebCrypto on plain-http LAN pages). Once per second: the serving drone, the horde (drones, roles, live stats, scores), mission and its display text, tasks, Findings **without snapshots**, metrics (online, rejected, last failover, last migration, fps, frames dropped, Brain ms, findings) and the last 60 events. It never carries the key, the join code or images.

### Web app (`GET /app/…`)

Every Android phone also serves the Flutter **web build** of the same app (`make webapp` builds it with `--no-web-resources-cdn --base-href /app/`; `tools/pack_webapp.py` packs it into the APK assets). An iPhone scans the invite QR with its Camera app; Safari opens the app from the phone, joins from the link fragment and opens the Console. The browser drone is a normal signed member (`platform: web`): never leader, never Relay, no tools; it can launch missions and press Finding buttons.

### Test hooks (demo build only, D17)

`POST /api/dev/{status,leave,drain,mission,touch,goal,radar,invite,person,face}` exist only in the `demo` build and answer only `127.0.0.1` (reached with `adb forward` from the laptop, never over Wi-Fi). `make torture`, `make demo-reset` and `make web-check` use them. The store build has none.

---

## Election, scores and roles

### Scores

All scores are integers 0–1000, computed from `config/scoring.yaml` (D22). Every drone computes **every** drone's score from the manifests, so every drone must use the same file; the Dart defaults are tested to equal it and the Python drone reads it.

```
leader = 0.35·energy + 0.25·spec + 0.15·thermal + 0.15·link + 0.10·idle
brain  = 0.40·speed + 0.20·energy + 0.15·thermal + 0.10·link + 0.05·load + 0.10·stable
```

| Part | How it is scored |
|---|---|
| energy | 1000 when charging, else battery % × 10, and 0 below 15 % |
| spec | average of RAM (8 GB = full), CPU cores (8 = full) and measured speed |
| thermal | the worse of Android's thermal status and battery temperature (35 °C full → 45 °C zero) |
| link | Wi-Fi signal (−90…−40 dBm → 0…1000) |
| idle / stable | not in someone's hand: 500 if still for 60 s + 500 if the screen is off |
| load | 1 − CPU load |
| speed | **measured** inference time (2 s benchmark at start, then the average of real work) |

A phone lying still on a charger with its screen off makes the best leader; one in a pocket makes a poor one. The election reason lists every part ("leader score 812: energy 1000 (charging), spec 875, …").

`election:` in the same file: `hysteresis_s: 10`, `preempt_margin: 200`, `pin_bonus: 2000` (DEMO profile, D20).

### Who may lead

Leader-eligible means all of: not an ESP32 or a browser; battery > 20 % or charging; ≥ 3 GB RAM (unknown RAM is not held against it); thermal below `moderate`; not `draining`; protocol current (D20). If nobody qualifies **only because of battery**, the best platform-ok drone leads anyway (D12, `can_lead`), so a horde of tired phones still has a leader.

### Election rules

| Rule | Behaviour |
|---|---|
| Boot | listen 3 s for an existing leader before claiming |
| Leader lost | 3 missed leader heartbeats (3 s), or a closed link to the leader and 1.5 s of silence (D18), or the leader said `leave` |
| Claim | only the **expected winner** (best leader score among eligible known peers; ties → lower UUID) claims `term + 1` |
| Judging a claim | accepted if the claimant is eligible and within 50 of our own expected winner; claims that don't match are ignored |
| Silent winner | if the expected winner hasn't claimed within 2 s, skip it and recompute |
| Higher term | always wins; a leader seeing a higher term steps down at once |
| Two leaders, same term | the better (score, UUID) stays; the other steps down |
| Preemption | a healthy leader is replaced only when beaten by > 200 for > 10 s (no flapping). Demo phones set `noPreempt`: no take-over from a healthy leader at all |
| Partition heal | higher term wins; task tables merge by task id |

Failover time is measured on each drone as (new leader accepted) − (last message from the old leader), on its own monotonic clock.

### Roles

Roles are rechecked every 5 s and change only when clearly better for 5 s. Every change emits an event with a human-readable reason, a 420 ms colour flood on the RoleCard and a toast ("You are now Relay: battery 14 %").

| Role | Who gets it |
|---|---|
| **Leader** (crown badge, on top of another role) | elected, see above |
| **Brain** | best brain score among drones lending compute |
| **Eyes** | every drone lending its camera |
| **Ears** | a drone lending its mic |
| **Gateway** | a drone with a SIM lending SMS (or internet) |
| **Relay** | battery < 25 % and not charging (leaves at 30 % or when charging), or `draining`. No tool work; its tasks move at once (D12, D15) |
| **Sentinel** | a fixed device (ESP32, Pi) |
| **Commander** | the person who started the mission |
| **Beacon** | a phone in SOS mode; never leader-eligible, usually not in the horde at all |
| **Standby** | in a horde, nothing to do yet |

Battery < 10 %: the Drone screen says "heartbeat only, plug in now". A mission can rename a role on the RoleCard (Beacon rescuers show **Finder** in Beacon orange); the role itself is unchanged.

### Predictive handoff (D15)

Each drone predicts its own time to empty (`tte_s`, from whole-percent battery drops) and time to throttle (`ttt_s`, battery temperature trend to 45 °C; Android thermal ≥ severe = now). Below 120 s it sets `draining`: it may not lead, the leader makes it Relay and moves its tasks while it still runs. A draining leader moves its own tasks, waits up to 8 s for them to run elsewhere, then says `leave` so the others elect at once. The leader measures downtime (new holder's first ack/result − old holder's last). For filming: long-press the battery on the Drone screen (simulated, logged as simulated).

### Hot cameras (D21)

Camera work leaves a phone whose battery is above 40 °C while a cooler phone lends its camera, and may come back below 38 °C. A lone hot camera keeps working.

---

## Tasks

- **Status:** pending → assigned → running → done | failed.
- **Lease:** 3 s, renewed by heartbeats. Expiry → reassigned with a **new attempt number**; late results carrying an old attempt are discarded and counted as stale.
- **Fast moves:** a drone silent for more than 3 s loses its tasks at once (no wait for the lease). A drone that says `leave` loses them immediately.
- **Fail after 3 real failures** → alert, no infinite loop. 20 s of healthy running restores the retry budget. A tool that cannot start (permission dialog open, no SMS number) hands the task back with the reason and that phone is skipped for that role for 15 s.
- **Consent revoked mid-task** → cancelled at once, handed back without using up an attempt, reassigned.
- **Nobody can do it** → stays pending with a visible reason ("1 drone offers camera.stream, none lends camera").
- **Link health (D18):** the leader gives tasks only to drones with a live control connection.
- **Per-phone roles (D19):** when a phone leaves, its spare pending task for a per-phone role (Eyes, `default`) closes; one stays, with its reason, only when nobody holds the role.
- **Frame pipeline:** Eyes captures ≤ 5 fps, resizes to 480 px JPEG q70, skips frames with no motion, sends straight to its Brain. The Brain keeps **only the newest frame per camera** (drop, never queue). With several Brains, cameras are spread across them.

---

## Missions

### Missions are data

A mission is one file in `missions/`. The app has no mission-specific screen: it renders any mission from its file. To add a mission you write a YAML file (and a tool implementation only if it needs new AI).

```yaml
id: seek
title: Seek                      # name in the UI (only title/subtitle are shown)
subtitle: Find one person by face
goal: Find one missing person across every camera   # one-line plan summary
keywords: [missing, lost, child, photo, face]       # goal chat matches these
priority: 3
hidden: false                    # true = not in the launcher or goal chat (D19)
expires_after_min: 120           # optional; secrets wiped on expiry
privacy: "text shown under the launcher inputs"

requires:                        # goal chat feasibility
  min_devices: 2
  needs:  [{role: eyes, tool: face.match, label: "a phone lending its camera", hardware: camera}]
  extras: [{id: ears, role: ears, tool: mic.keywords, label: "..."}]
  outside_contact: false

inputs:                          # generic form fields in the Mission launcher
  - {key: photo, type: photo, label: "Photo of the missing person", required: true}
  - {key: name, type: text, label: "Name"}

roles:                           # tools per role + what that role's Drone screen shows
  brain: {tools: [face.embed], live_surface: none, exclusive: false}
  eyes:  {tools: [face.match], live_surface: face_boxes}

rules:                           # tool result -> Finding
  - {on: face.match, match: {label: match}, min_confidence: 60, label: "Possible match", priority: high}

finding:                         # what a Finding shows
  label: "Possible match"
  evidence_image: true
  reference_image: true
  note: "A match is a lead for a person to check, not an identification."
  fields: [confidence, source, place, time]

actions:                         # buttons on the Finding
  - {id: confirm, label: "Confirm", style: primary}
  - {id: reject, label: "Not them", style: secondary}
```

Schema rules:

- `live_surface`: `camera_boxes`, `face_boxes`, `sound_level`, `signal_finder`, `sos`, `outbox`, `none`. Unknown values fall back to `none`.
- A role may set `label` and `hue` (rename on the RoleCard), `optional: true`, `many: true`, `exclusive: false` (that drone may hold other roles too).
- `roles.default` applies to every drone the file doesn't list ("every other drone is a rescuer").
- Input `type`: `photo`, `text`, `number`. Photo inputs are **private** (D13).
- `rules`: `{on: <tool>, match: {...}, min_confidence, min_seconds, min_value, label, priority, evidence_image}`; `$key` refers to a launcher input. `priority: high` → full-screen takeover on every phone; otherwise a card in the feed.
- Finding fields come from one vocabulary the FindingCard knows: `confidence`, `source`, `place`, `time` (leader-local), `who`, `battery`, `signal`, `heard_by`, `location_age`, `last_moved`, `height`, `delivered`.
- Action `final: false` keeps the card open after the press (Beacon's **Guide me**).

### How to add a mission

1. Copy `missions/sweep.yaml` to `missions/<id>.yaml`; change `id`, `title`, `subtitle`, `goal`, `keywords`.
2. List the roles and the tools each one runs. Use existing tools if you can (`make doctor` and the manifests show which tools phones offer).
3. Write `rules` that turn tool results into Findings, and the `finding` + `actions`.
4. Rebuild (the app bundles `missions/` through the `drone_app/assets/missions` link, and `config/` the same way), and check the goal chat picks it from a typed goal (`drone_app/test/goal_planner_test.dart` shows how).
5. If it needs a new tool: implement it in `drone_app/lib/tools/`, register it in `tools.dart`, and offer it in the manifest only when the hardware and consent allow.

### Sweep (find people)

Eyes phones stream frames to the Brain; the Brain runs EfficientDet-Lite0 (COCO, person class) via `tflite_flutter`. Rule: person ≥ 60 % → "Person found" (high priority) with snapshot, place, time; Acknowledge / Dismiss. Optional Ears (`mic.keywords`: "help", knocking, whistle), Relay, Gateway. Note: ML Kit object detection has **no person class**, so it is not used for people.

### Beacon (SOS)

See chapter "Beacon".

### Seek (find a face)

See chapter "Seek".

### Watch (experimental, hidden)

Eyes + Brain detect movement at a fence; a Sentinel (ESP32) reports water level and can sound a siren ("Sound siren" / "Dismiss"). Tested with the Python stand-in (`--water sim`) and unit tests, never with the real board, so `hidden: true`. To make it visible, pass the hardware check in "Hardware checks still to do" and set `hidden: false`.

---

## Beacon

Beacon is the mission for a person who needs help and cannot join anything.

### The SOS phone (role Beacon)

- **SOS** button on the Join screen: works without joining a horde. The screen goes black and dim and shows battery and "N rescuers hear you".
- Starts an Android **foreground service** (`SosService.kt`) that survives the app being swiped away, stops all other HordeOS work and **advertises over Bluetooth**.
- Advert: service UUID `6f8b0001-4a1c-4d6e-9c2a-7b3e5d1f0a11`; scan response = manufacturer data `0xFFFF` with 8 bytes `[0x11, id×4, battery %, seq hi, seq lo]`. `id` is random per SOS (not the drone id); `seq` bumps on every payload change.
- Advertising slows as the battery drops: > 50 % low latency, 20–50 % balanced, < 20 % low power with 10 s on / 20 s off.
- At start every phone logs whether it can advertise. If it can't, it only logs that (the scan-and-post fallback is roadmap).
- **Contact:** when a rescuer's smoothed signal is ≥ −80 dBm it connects over GATT and reads characteristic `6f8b0002-…`: `{id, seq, message, name, battery, fix:{lat_e6, lon_e6, accuracy_m, age_s}}` (ints only; `age_s` from elapsed-realtime, no wall clock). It writes its name to `6f8b0003-…`, so the SOS phone shows "N rescuers reached you".
- A **fall / stillness check** (Consent sheet, off by default) can start SOS by itself: no movement for 5 min, or a fall, then "Are you OK?" for 30 s.

### Rescuers

- Every drone lending Bluetooth is a rescuer (role `default`, shown as **Finder**). One **continuous** filtered scan per phone (Android throttles more than 5 scan starts per 30 s and returns nothing for unfiltered scans with the screen off).
- Signal smoothed (EMA) per SOS id; `ble.scan` results to the leader at ≤ 1 Hz: `{beacons:[{id, rssi, battery, seq, age_ms}], contacts:[{...GATT record, by, rssi, held_s}]}`.
- **Finder** screen (**Guide me** on the SOS card): cold → warm → hot meter from the rescuer's own signal. Optional compass arrow: hold the phone flat at the chest and turn slowly once; each reading is filed by compass heading (12 × 30°); an arrow appears only when ≥ 9 sectors are covered and the best is ≥ 4 dB above the median. Your body blocks the signal behind you, which is what makes this work.

### Fusion and relay (leader)

- One Finding per SOS (`fields.key = "sos:<id>"`, deduped by `(id, seq)`): who, battery, last moved, signal, heard by, place, floor (barometer, only when both phones have one), location age, delivered, time. Closest rescuer = strongest smoothed signal. Distances are bands (very close / nearby / farther away), **never metres**.
- **Store-and-forward:** contact records are resent by rescuers until the leader's state shows it has them; every drone keeps SOS records in memory, so they survive a leader change.
- **Gateway:** a phone with a SIM lending SMS and a number in its Consent sheet sends the SOS (`sms.send`), with a map link. `demo` build: sent directly (SmsManager). `store` build: opens the SMS app pre-filled (Play policy forbids SEND_SMS). The number never leaves the Gateway phone; only its last 3 digits are shown. No Gateway yet → the card says "waiting for a Gateway"; a failed send retries every 30 s.
- Buttons: **Guide me** (opens the Finder on this phone, card stays) / **Mark found**.

### Security of SOS

Bluetooth adverts are unauthenticated by design: anyone in trouble must be able to call. They are size- and rate-limited, shown as **UNVERIFIED** until a rescuer makes contact, and everything inside the horde is re-signed as normal messages. Spoofed SOS adverts are a stated limit.

---

## Seek

Seek finds one person by face while protecting everyone else's face (D13).

1. **Launch.** The Commander picks a photo (resized to ≤ 400 px, ≤ 48 000 base64 chars so the message stays under 64 KB) and a name. The leader keeps every `photo` input in its own memory; `state` shows only `{"photo": true}`.
2. **Enrol.** The Brain gets the photo **only** inside its signed `task.assign` (`secret`). `face.embed` finds the face (ML Kit; the image is turned upright from its EXIF orientation first), aligns it, and makes a 128-number MobileFaceNet face code (L2-normalised, sent as ints −127…127). The Brain drops the photo; the leader deletes its copy when the code arrives. Until then Eyes tasks wait: "waiting for the face code from the Brain".
3. **Match.** Each Eyes phone gets the code and threshold in its own `task.assign`. It runs face detection and matching on its own camera, **on the phone**. A face counts only with two plausible eyes (this stopped a keyboard scoring 73 %). Similarity = cosine × 100. Bystanders are boxed on that phone's preview only; nothing about them is stored, sent or logged.
4. **Report.** Only a possible match ≥ threshold (60 %) leaves the phone, at most once a second: a ≤ 320 px crop, the score, the camera, place and time. The Finding shows the crop next to the enrolled photo with the note "A match is a lead for a person to check, not an identification." **Confirm** / **Not them**.
5. **Expiry.** After 120 minutes (leader-local timer; the remaining time travels as `expires_in_s`, so a new leader keeps the deadline) Seek stops and every secret is wiped. Stopping it by hand wipes them too.

Limit: a new leader after a failover has no photo or code. Running Eyes keep matching; new Eyes say "start Seek again".

---

## Security

- **Pairing.** The first drone creates a random 256-bit key. Any member shows the invite QR (mesh id, key, addresses). ESP32 and Pi get it through `config.h` / the command line.
- **Every message** is HMAC-SHA256 signed over canonical JSON, has a per-sender sequence number (64-wide replay window) and the election term. Wrong horde, bad signature, replay or stale term → dropped and counted ("Blocked messages" on the Console and dashboard).
- **Leader claims** are checked against the expected winner, so a member cannot simply declare itself leader.
- **Remove a drone (revoke + key rotation):**
  1. Any Console asks the leader to remove a drone.
  2. The leader makes a new key. For every remaining peer with a `kx` key it derives `wrap = HKDF-SHA256(X25519(leader, peer), info="hordeos-rekey-v1|<old mesh id>|<peer id>")` and seals the new key with ChaCha20-Poly1305.
  3. It tells the removed drone (a well-behaved app leaves and shows "removed by …"), then sends everyone else their sealed copy, signed with the old key.
  4. Followers switch; the leader switches 300 ms later. For 2 s old-key messages are still accepted (in flight) except from the removed drone.
  5. The mesh id changes (HORDE-9043 → HORDE-09A5); old invites stop working; the removed drone's messages are dropped as `revoked`, then `oldkey`.
  Drones without `kx` (Python, ESP32) drop out on rotation ("not re-keyed").
- **Attack demo:** `drone_py/.venv/bin/python tools/rogue_sender.py` sniffs beacons and sends a forged alert, a re-signed beacon and an exact replay over UDP and WebSocket. Every one is rejected and counted.
- **Test hooks** exist only in the demo build and only answer localhost (D17).

**Stated limits:** the key is shared, so a compromised member can sign until it is removed (per-device keys are roadmap); links are signed, **not encrypted**; the `/view` feed is unsigned and readable by anyone on the Wi-Fi (state only, never images); anyone who sees the invite QR can join; Bluetooth SOS is unauthenticated by design; a forgery with a made-up mesh id is ignored rather than counted (never accepted).

---

## Privacy

- **Consent switches** for camera, mic, location, compute, internet, share frames, Bluetooth and SMS. All OFF on a new phone. Turning one off cancels the task that uses it immediately. A persistent pill shows what is lent ("Camera lent to Brain (A73)"); tap it to stop.
- **Frames** live in memory only, newest frame only, never stored.
- **Audio** never leaves the Ears phone; only the event and a confidence do.
- **Seek**: photo deleted once the code exists; bystander faces never stored, sent or logged; 2 h expiry wipe; private inputs never in `state` (D13).
- **SMS number** never leaves the Gateway phone.
- No accounts, no servers, no analytics. Leaving the horde or uninstalling removes everything.
- The full policy is `docs/privacy-policy.md`, shown in the app (Consent sheet → "Privacy policy") and served by every phone at `/privacy`. `drone_app/assets/privacy-policy.md` is a link to it; `privacy_test.dart` checks they match.

---

## UI and design

### Screens and overlays

The app has **exactly three screens** and **three overlays**; screens only compose widgets from `lib/ui/widgets/`.

| Screen | What it is |
|---|---|
| **Join** | Device check, name, **Start a new horde**, **Scan QR to join**, "Have a join code? Paste it", "Host the Wi-Fi on this phone", and the orange **SOS** button (no horde needed). |
| **Drone** | What every device shows: StatusBar (connection dot, HORDE-xxxx · online count, LEADER badge, battery, invite), optional banner, RoleCard (role name, reason, two key numbers), LiveSurface for its role, tabs HORDE (radar) / EVENTS, LendingPill, **Console**, **Leave**. |
| **Console** | One responsive screen. Phone width: header, goal chat ("Describe a goal…" + **Plan**), Preflight, Findings, phones in the horde, metric tiles. Wide (≥ 900 px): dashboard layout. |

| Overlay | What it is |
|---|---|
| **Consent sheet** | "What this phone lends": one switch per capability, all OFF; place name; fall check; SMS number; privacy policy link. |
| **Mission launcher** | MissionTiles, the chosen mission's inputs as generic fields, its privacy text, **Start <Mission>**. |
| **Finding** | A FindingCard in the feed; high priority → full-screen takeover on every phone. Renders the mission's `finding` and `actions`. |

Small helper sheets (confirm Leave / End / Stop SOS, invite QR, QR scanner, horde message) are not mission overlays.

Widgets: StatusBar, RoleCard, LiveSurface (camera_surface, sound_level, signal_finder, sos_surface, ...), LendingPill, PhoneNode, FindingCard, EventRow, MetricTile, MissionTile, form fields, ReasonToast, HordeRadar, GoalChat, PreflightPanel, ReportPanel, OkPrompt, HordeMark.

### Look and feel

- Flutter UI uses **shadcn_ui** with Lucide icons and bundled Geist / Geist Mono fonts, and **flutter_animate**. No runtime font or icon downloads (the web app must work offline: every UI string uses only glyphs in the bundled fonts).
- Monochrome zinc dark base: bg `#09090B`, surface `#111114`, elevated `#18181B`, border `#27272A`, border-strong `#3F3F46`, fg `#FAFAFA`, muted `#A1A1AA`, subtle `#71717A`.
- One hue per role, **always with its icon and name** (never colour alone):

| Role | Hex | Lucide icon |
|---|---|---|
| Leader | `#FACC15` | crown |
| Brain | `#A78BFA` | cpu |
| Eyes | `#22D3EE` | eye |
| Ears | `#F472B6` | mic |
| Gateway | `#34D399` | globe |
| Relay | `#94A3B8` | repeat-2 |
| Sentinel | `#60A5FA` | shield |
| Commander | `#FAFAFA` | flag |
| Beacon / Finder | `#FB923C` | radio |
| Standby | `#A1A1AA` | circle-dot |
| **Alert red** (reserved for alerts, high-priority Findings, destructive actions) | `#EF4444` | triangle-alert |

Status: ok `#34D399`, warn `#F59E0B`, dead `#52525B`. Code: `drone_app/lib/ui/theme.dart` (`HordeColors`, `HordeRole`, `HordeType`) and the dashboard's `:root` CSS variables.

- **Type:** role name 42 (800), key numbers 32 (Geist Mono, tabular; 24 in tiles), screen title 28, body ≥ 16, metadata ≥ 14. Nothing under 14 on a phone.
- **Motion:** role change = 420 ms flood on the RoleCard (≤ 600 ms) + haptic + ReasonToast. Toasts: max 3, 3.4 s each. **Relay never animates** (dimmed to 72 %). Continuous motion only on the wide Console map. Reduced-motion setting → no motion.
- **Text** is plain language with the reason: "Leader changed: A73 · Recovery time 1663 ms", "A73 is now Relay: battery 18 % (below 25 %)", "Rejected a message".
- **App icon:** three nodes in a triangle, the leader node yellow (`docs/assets/logo.svg`, `HordeMark` widget, adaptive launcher icon in `res/mipmap-anydpi-v26/`).
- **Wake lock** on during missions. Onboarding to a working role in under 15 s.

### HTML dashboard

`drone_app/assets/dashboard/index.html`: one file, vanilla JS, hand-written CSS with the same tokens, system fonts, no build step. Every drone serves it at `http://<drone>:7700`. Portrait first (graph on top, panels stacked); wide layout mirrors the Console. Metric tiles: drones online, detection fps, last failover ms, findings, rejected messages. It reconnects to another drone within 2 s if its server dies. **It never shows the join code or QR** (the feed is unauthenticated); its empty state says "Open Invite on a horde phone to get the join code".

---

## Other features

| Feature | What it does | Code | State |
|---|---|---|---|
| **Goal chat** | Type a goal ("someone is trapped after the landslide, tell the control room") → the mission-pack planner matches `keywords`, checks what the horde can do now (`requires`), shows the plan ("Can do · Beacon", who does what) → **Start**. Goals outside HordeOS get a clear "Not something HordeOS does". | `goal_planner.dart`, `goal_chat.dart` | Built, default |
| **AI goal reading** | An on-device LLM (Qwen2.5-0.5B via `flutter_gemma`, CPU) may read the goal instead, for itself or for phones without the model, through the leader (D25). Validated, rules fallback. | `intent_llm*.dart`, `ask.dart` | Experimental, **off** (`--dart-define=AI_GOAL=true`) |
| **Horde radar** | One head-up disc that is compass + radar (D23). You are the centre; close phones (GPS ≤ 30 m with good fixes, or heard over Bluetooth) are dots in the inner circle; far phones are arrows on the rim. Indoors, direction comes only from one slow turn. Open Findings with a sighting are drawn on every phone. No metres without good GPS. | `horde_radar.dart`, `presence.dart`, `geo.dart`, `direction.dart` | Indoor verified; outdoor GPS: hardware check |
| **Sighting location** | Camera azimuth from the compass (phone upright) → "E of Oppo A11k"; two cameras → a crossing point with an error circle. Place names from the Consent sheet. | `geo.dart` (`cameraBearing`, `crossBearings`) | One camera verified; two: hardware check |
| **Ears** | On-phone DSP: whistle (one strong tone holding half the energy) and knocking; offline speech for "help". Only the event leaves the phone. | `EarsChannel.kt`, `ears_tool.dart` | Whistle 96–99 %, knock 85 % on the Oppo; "help" needs an offline language pack |
| **Fall check** | Off by default. No movement for 5 min, or free fall → impact → quiet, → "Are you OK?" 30 s → SOS by itself. Never asks while charging or while the phone works for the horde (D16). Works only while the app is open. | `fall_rule.dart`, `Motion.kt` | Stillness verified; drop test: hardware check |
| **Barometer floor** | SOS phone and rescuer both with a barometer → "about 1 floor above B" (12 Pa/m, 3 m floor). Hidden unless both have one. | `Baro.kt`, `sos.dart` | Experimental (no demo phone has a barometer) |
| **Horde message** | Console → message icon → text to every phone; pop-up "Message from …"; one per 3 s per phone. | `notes.dart`, `note_sheet.dart` | Verified |
| **Self-hosted Wi-Fi** | Join → "Host the Wi-Fi on this phone": LocalOnlyHotspot; the invite carries the Wi-Fi name and password and a Wi-Fi QR. Android ≤ 9 joiners switch by themselves; Android 10+ asks once. A restarted host gets a new name and password. | `Hotspot.kt`, `hotspot.dart` | Host verified; joiners: hardware check |
| **Self-healing link** | A follower that hears the leader but fails 3 connects shows a red banner with the fix; Android ≤ 9 phones toggle their own Wi-Fi (D18, D21). | `drone.dart`, `SystemChannel.kt` | Verified on the Oppo |
| **Preflight** | Console panel: phones, leader, links, batteries, heat, each mission's readiness, browser Console; each item gives the exact fix. | `preflight.dart`, `preflight_panel.dart` | Verified |
| **Mission report** | Every drone records its own (survives failover): devices, roles, timeline (+mm:ss monotonic). Console → Copy / Save; `GET /report.txt`, `/report.csv`. | `report.dart`, `report_panel.dart` | Verified |
| **Calibration** | Record score histograms on real phones and write the threshold into the mission file. | `tools/calibrate.py` | Tools verified; real data not recorded yet |
| **Python drone / Pi** | Joins any horde, offers `camera.stream` (Pi camera / OpenCV) and `water.level`. | `drone_py/` | Laptop verified; Pi board: hardware check |
| **ESP32 lite drone** | Beacon, heartbeat, water level, siren; own SHA-256/HMAC/JSON. | `drone_esp32/hordeos_lite/` | Host test 28/28; never flashed |

### Turning on AI goal reading (experimental)

1. Build with the switch: `cd drone_app && flutter build apk --release --split-per-abi --flavor demo --dart-define=AI_GOAL=true`, then `make install`.
2. Copy a model to the strongest phone once (it is not bundled). Qwen2.5-0.5B (Apache-2.0) as a MediaPipe `.task` file, or Gemma 3 1B (accept its licence on Hugging Face first):
   `adb -s <serial> shell mkdir -p /sdcard/Android/data/dev.hordeos.hordeos/files/models`
   `adb -s <serial> push <model>.task /sdcard/Android/data/dev.hordeos.hordeos/files/models/`
3. Relaunch. The phone loads the model on the CPU and runs one test goal; if it answers within 8 s it offers `ai.goal`, and goals typed on any phone are read there (the reply says "Understanding your goal on …"). Otherwise the rules plan as before.
4. Measure: `adb -s <serial> forward tcp:27800 tcp:7700 && curl -X POST "http://127.0.0.1:27800/api/dev/goal?text=find%20my%20lost%20son"` gives `ms` and `source`; `tools/ai_goal_eval.py` runs the 16-goal check (`metrics/ai_goal_eval_2026-12-05.txt`).

---

## Commands

Run from the repo root. `make` alone prints the list. Phone targets act on every connected phone; `DEV=<serial>` picks one.

| Job | Command |
|---|---|
| First time on a computer | `make setup` |
| All unit tests | `make test` |
| Laptop-only demo | `make try` (`N=3`; `kill 0` kills the leader) |
| Laptop drones joining real phones | `make virtual N=5 JOIN='hordeos://…'` (or the saved horde) |
| What is plugged in | `make doctor` (phones), `make devices` (phones, ESP32, Pi) |
| Download models | `make models` |
| Build | `make build` (demo APKs per ABI, includes `make webapp`), `make build-store` |
| Put it on phones | `make onboard` (build + install + grant + prep + launch) or `make install`, `make grant`, `make prep`, `make launch`, `make stop` |
| Prebuilt APK, no Flutter | `make phones` (`APK=<file>` or `release/`) |
| Filming setup | `make demo-reset` (DEMO profile, D20; `BROWSER="J7 Prime"`) |
| Watch a phone | `make logs DEV=…`, `make mirror DEV=…`, `make record DEV=…` |
| Addresses | `make ips`, `make dashboard` |
| Unplug USB | `make wifi-adb` (adb over Wi-Fi, port 5555) |
| Failover timing | `make failover-test RUNS=20` → `metrics/failover.csv` |
| Stress | `make torture` (20 kills + 10 leaves + 10 handoffs with Sweep running) |
| Long run | `make soak MINUTES=30` → `metrics/soak.csv` + summary |
| Web Console check | `make web-check` (headless Chrome joins by invite, presses a Finding button) |
| Calibrate | `make sweep-calibrate SECONDS=30 [APPLY=1]`, `make seek-calibrate PHOTO=face.jpg [APPLY=1]`, or `FROM=metrics/…json` |
| Pi / ESP32 | `make deploy ONLY=pi PI=<host> JOIN='…'`, `make esp32-config JOIN='…' SSID=… PASS=…`, `make deploy ONLY=esp32`, `make esp32-test` |
| Release | `make keystore` (once), `make release` → `release/`, `make store` → `store/build/` |
| Clean | `make clean` (keeps recordings/ and metrics/) |
| Attack demo | `drone_py/.venv/bin/python tools/rogue_sender.py` |

The Python drone by hand: `cd drone_py && .venv/bin/python -m hordeos_drone --create|--join '<join>' [--name] [--port] [--virtual N] [--no-udp] [--camera <dev or file>] [--water sim]`. In virtual mode the prompt accepts `list`, `kill i`, `battery i N`, `charge i on|off`, `drain i [off]`.

---

## Testing

`make test` runs:

| Suite | Where | Count (6 Dec 2026) |
|---|---|---|
| Flutter unit tests + `flutter analyze` | `drone_app/test/` | 209 |
| Python tests (pytest) | `drone_py/tests/` | 63 |
| ESP32 host test (g++) | `drone_esp32/` | 28 |

**Shared vectors** keep the three runtimes in step: `tests/gen_vectors.py` (Python is the reference) writes `tests/protocol_vectors.json` (ASCII, Malayalam, emoji, control characters, nesting, max seq, negative ints; and negative cases: tampered body, wrong key, wrong mesh, replay, oversize, float). `tests/gen_election_vectors.py` writes `tests/election_vectors.json` from `config/scoring.yaml` (peer tables → scores → expected winner, including all-low-battery pools). If you change the scoring file, regenerate the election vectors and run every suite.

Important Flutter tests: `protocol_vectors_test`, `election_vectors_test`, `scoring_test` (Dart defaults = the YAML), `tasks_test` (leases, attempts, stale results), `secrets_test` (Seek secrets never in state), `sos_test`, `direction_test`, `geo_test`, `fall_rule_test`, `goal_planner_test`, `rekey_test`, `privacy_test`.

Python cluster tests run real drones on localhost ports: 5 drones converge to one leader; killing it gives a new leader at term + 1; forged/replayed messages are dropped; small score changes cause no flapping.

On phones: `make failover-test`, `make torture`, `make soak`, `make web-check` (see "Commands").

---

## Edge cases

Every row was tested on phones only unless marked. ✅ pass · 🟡 partly · ⏳ not tested yet · 🚧 not built.

### Mesh

| # | Case | Expected | Result |
|---|---|---|---|
| M-1 | Leader app force-stopped | New leader within ~3 s of last contact, reason logged; old leader rejoins as follower | ✅ 20/20, median 1663 ms (4 Dec) |
| M-2 | Phone drops all UDP broadcast (Oppo) | Still found: beacons also unicast (D10) | ✅ |
| M-3 | Two phones start at once, both claim term 1 | Lower-ranked steps down | ⏳ |
| M-4 | Forged / replayed message | Dropped, counted, shown | ✅ every one rejected on both phones |
| M-5 | Two hordes on one Wi-Fi | Ignored silently, "N other hordes nearby", nothing counted as blocked | ✅ |

### Security

| # | Case | Expected | Result |
|---|---|---|---|
| S-1 | Member removed | New key sealed per drone; removed phone leaves; its tasks move | ✅ HORDE-9043 → HORDE-09A5 |
| S-2 | Removed drone keeps sending | `revoked` during the 2 s grace, then `oldkey` | ✅ |
| S-3 | Others get the new key | Switch without leaving | ✅ |
| S-4 | Join with an old invite | Every message rejected, never joins | ✅ |

### Tasks and migration

| # | Case | Expected | Result |
|---|---|---|---|
| T-1 | Brain phone crashes | Task moves after 3 s of silence; Eyes relink | ✅ moved 3.1 s, first result 4233 ms |
| T-2 | Leader + Brain crashes | New leader resumes, moves the Brain at once | ✅ new leader 3166 ms, first result 4497 ms |
| T-3 | Brain leaves gracefully | Reassigned < 1 s | ✅ first result 661 ms |
| T-4 | Leader + Brain leaves | Followers elect at once | ✅ new leader 48 ms |
| T-5 | Nobody can take the task | Pending with both reasons | ✅ |
| T-6 | Consent withdrawn mid-task | Cancelled, no attempt used, reassigned | ✅ |
| T-7 | Drone keeps failing | Failed after 3, no loop | ✅ unit test; ⏳ phones |
| T-8 | Late result from an old attempt | Discarded, counted | ✅ unit test |
| T-9 | Brain moves to a third phone | Same as T-1 | ⏳ needs the J7 Max |

### Beacon

| # | Case | Expected | Result |
|---|---|---|---|
| B-1 | SOS phone cannot advertise | Logged; scan-and-post fallback | 🚧 log built; fallback is roadmap |
| B-2 | App swiped away during SOS | Foreground service keeps advertising | ⏳ built, swipe test not run |
| B-3 | Scan throttling, screen off | One continuous filtered scan | ⏳ built; screen-off run not done |
| B-4 | Stale GPS fix | Shown with its age, never as current | ✅ "location 23 s old", counting |
| B-5 | No Gateway / Gateway can't send | Held, "waiting for a Gateway" / "retrying" | ✅ no-SIM path; ⏳ real SMS |
| B-6 | Same SOS via several rescuers | One card, deduped, `heard_by` lists all | ✅ unit tests; ⏳ 3 rescuers |
| B-7 | Tool can't start (permission dialog) | Back with reason, phone skipped 15 s | ✅ (fixed a 6 300-task loop) |
| B-8 | Compass arrow | Arrow only with ≥ 9 sectors and a clear best | 🟡 unit tests + compass events; ⏳ person turning |

### Fall check

| # | Case | Expected | Result |
|---|---|---|---|
| F-1 | No movement 5 min | Prompt, then SOS after 30 s | ✅ prompt at 300 s, SOS at +30 s |
| F-2 | Real fall | Prompt at once; "I'm OK" cancels | ⏳ drop test |
| F-3 | Fall check while in a horde | Graceful stop, Stop SOS rejoins | ⏳ |
| F-4 | App in background | Only works with the app open | stated limit |

### Battery and roles

| # | Case | Expected | Result |
|---|---|---|---|
| R-1 | Battery < 25 % | Relay with reason, tasks move; leaves at 30 % / charging | ✅ (`adb shell dumpsys battery set level 18`) |
| R-2 | Every phone ≤ 20 % | Best phone still leads (D12) | ✅ |
| R-3 | Still + charging vs moving | Higher leader score | ✅ vectors; ⏳ on screen |
| R-4 | Battery < 10 % | "heartbeat only" banner | ⏳ |

### Predictive handoff

| # | Case | Expected | Result |
|---|---|---|---|
| P-1 | Follower Brain predicted empty | Relay, Brain moved, downtime toast | ✅ torture (10 handoffs, median 17 ms) |
| P-2 | Leader predicted empty | Moves tasks, then `leave`; failover ≈ 0 | ✅ 32 ms |
| P-3 | Prediction shown | "97% · ~2 min" | ✅ |
| P-4 | Charger / simulation stopped | Cleared, can work again | 🟡 simulation only |
| P-5 | Debug trigger | Logged as simulated | ✅ |

### Browser and iPhone

| # | Case | Expected | Result |
|---|---|---|---|
| W-1 | iPhone opens invite with no internet | Safari loads `/app/` from the phone | ✅ headless Chrome with every host blocked; ⏳ iPhone 8 |
| W-2 | Finding button in the browser | Leader logs it with the browser's name | ✅ headless Chrome; ⏳ iPhone |
| W-3 | Browser as a drone | Never leader/Relay, Standby | ✅ |
| W-4 | Serving phone dies | Web client moves to another drone | ⏳ |
| W-5 | Glyph missing offline | Only bundled-font glyphs | ✅ |

### Seek

| # | Case | Expected | Result |
|---|---|---|---|
| K-1 | Photo/code in `state` or `/view` | Never | ✅ |
| K-2 | Eyes before the code | Waits, assigned the moment it arrives | ✅ code in 887 ms |
| K-3 | Photo after enrolment | Deleted on Brain and leader | ✅ one phone; ⏳ separate phones |
| K-4 | No face in the photo | "No face found in the photo" | ✅ unit test; ✅ seen on the A73 with a sideways photo, which led to the EXIF fix |
| K-5 | Bystanders | Boxes on that phone only, nothing sent | ⏳ needs people |
| K-6 | Threshold | 60 % | 🟡 owner's face 79–80 % live; bystander range not measured |
| K-7 | Expiry | Wipe; deadline survives a leader change | ⏳ built |
| K-8 | Leader fails during Seek | Running Eyes continue; new Eyes ask to restart | stated limit |

### Long run

| # | Case | Expected | Result |
|---|---|---|---|
| L-1 | 30 min Sweep | No restarts or crashes, memory flat, one leader | ✅ 20 min: 0 crashes, 0 errors |
| L-2 | Crash logging | Native and Dart errors in `crash.log` | ✅ |

---

## Measured results

Phones: Galaxy A73 (Android 16, 8 GB) and Oppo A11k (Android 9, 2 GB) on home Wi-Fi. Measuring tools write CSVs to `metrics/` (kept local); the summaries in `metrics/` are committed.

| Metric | Value | Date | How |
|---|---|---|---|
| Leader failover | 20/20 · min 1626, **median 1663**, max 2367 ms | 4 Dec | `make failover-test RUNS=20` |
| Leader kill under load | median 1829 · max 2352 ms | 4 Dec | `make torture` |
| Graceful leave | median 334 · max 660 ms | 4 Dec | `make torture` |
| Predictive handoff | median 17 · max 39 ms | 4 Dec | `make torture` |
| Torture total | 39/40 (the failure, a lone hot phone, was fixed afterwards; not re-run) | 4 Dec | `make torture` |
| Brain crash → first result from new Brain | 4233 ms | 3 Dec | T-1 |
| Soak with Sweep | 20 min · 0 crashes · 0 errors · A73 171–196 MB, Oppo 134–156 MB, Oppo up to 41 °C | 4 Dec | `make soak` |
| Seek face code | 887 ms on the Oppo | 4 Dec | K-2 |
| Seek live match (enrolled person) | 79–80 % (threshold 60 %) | 5 Dec | Oppo camera |
| Sweep person | 84–93 % live | 5 Dec | A73 Brain |
| Detection | 218–325 ms per frame on the A73 (45 ms startup benchmark) | 5 Dec | `/view` metrics |
| Ears | whistle 96–99 %, knock 85 % | 5 Dec | Oppo |
| Remote AI goal reading | Oppo → A73 median 2992 ms; 8/16 goals right (worse than rules → off) | 5 Dec | `tools/ai_goal_eval.py` |
| Python camera drone → A73 Brain | 75 frames, 0 dropped | 5 Dec | laptop webcam |
| 12 virtual drones | one leader; after a kill, 11 agree on a new one | 5 Dec | `--virtual 12` |
| APK sizes (demo) | arm64 111.8 MB · armeabi-v7a 77.5 MB · x86_64 103.2 MB | 5 Dec | `make release` |

**Not measured:** Sweep Finding latency on the iPhone; Seek bystander score range on phones; any outdoor GPS accuracy.

---

## Running a demo

### Cast (DEMO profile, `make demo-reset`, D20)

| Device | Starts as |
|---|---|
| Galaxy A73 (charger, lying flat, `pinned`) | Leader + Brain |
| Galaxy J7 Max | Eyes (back camera) |
| Galaxy J7 Prime (SIM) | Gateway (SMS + internet lent) |
| Oppo A11k | stays on the Join screen as the SOS phone |
| iPhone 8 | Commander in Safari |
| Laptop (off camera) | attacker (`rogue_sender.py`), screen recording; not a drone |

Every demo phone has `noPreempt`: leadership moves only on kill, leave or handoff. Provisioning keys `profile`, `pin_leader` are kept until the phone leaves the horde.

### 30 minutes before

1. Wi-Fi: a router with the internet cable **unplugged**, or a phone hotspot with mobile data off. All devices on it.
2. `make build`, then with the Android phones on USB: `make demo-reset BROWSER="J7 Prime"`. It installs the build, wipes app state, creates a fresh horde on the A73 (new key, never printed), joins the others, presets consent and prints a checklist (exit 1 if anything is off). Then `make wifi-adb` and unplug.
3. Bluetooth on all Androids; each log says `BLE advertising: yes`. On rescuers lend Bluetooth (and location).
4. J7 Prime: set the SMS number to a second phone you hold (never a stranger).
5. iPhone: Safari open, Wi-Fi joined, Low Power Mode off, auto-lock Never.
6. Batteries > 60 %; A73 on its charger. Console **Preflight** all green (or the reason).
7. Never show the M52, and never show the join code or QR readable on camera (it carries the key). Don't reuse a filmed horde, or remove a drone to rotate the key.

### Script (≈ 4 min)

1. Five devices, router WAN unplugged. "No internet."
2. iPhone scans the invite QR → Console, "5 online", crown on the A73.
3. Oppo Consent sheet: all OFF; lend Camera → "Lending camera".
4. Type "search this area for people" → Plan → "Can do · Sweep" → Start. Person walks in front of a camera → full-screen "Person found" → **Acknowledge**.
5. Force-stop the A73 → "Leader is now …", recovery time ~1.7 s, work moves.
6. `rogue_sender.py` → "Blocked messages" goes up.
7. Relaunch the A73 → rejoins as a member.
8. Type "someone is trapped after the landslide" → Beacon → Start. Rescuers turn orange "Finder".
9. Oppo: Leave → **SOS**. Walk a rescuer away and back: Finder cold → hot. SOS card: who, battery, signal, heard by, location + age; Gateway SMS.
10. **Mark found**. Optional: Ears (whistle / knock), Seek, battery → Relay (`adb shell dumpsys battery unplug; adb shell dumpsys battery set level 18`, then `dumpsys battery reset`).

Filming risks: the Oppo heats to ~41 °C with the camera on; a dark scene ("camera sees only darkness"); a person standing still is checked about once a second (walk in); A73 adb dropping to "unauthorized" (allow Always); "Wave phone in a figure 8" compass prompt (do it first); the Google app holding the Oppo's mic (turn off "Hey Google").

---

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Red "can't reach the leader" banner, though the phone sees the others | The Oppo (ColorOS) ignores broadcast ARP, so peers forget its address; TCP dies while UDP works | Android ≤ 9 resets its own Wi-Fi after 3 failures; otherwise Wi-Fi off/on, or use a phone hotspot |
| Phones never see each other | Router client isolation ("AP isolation", guest network) | Use a phone hotspot: Join → **Host the Wi-Fi on this phone** |
| "1 other horde nearby" | Another HordeOS horde (or an old key) on the Wi-Fi | Harmless; ignored, not an attack |
| Oppo dialog "GoogleRecording, therefore HordeOS temporarily unable to record" | The Google app holds the mic | Tap OK; turn off "Hey Google"/Voice Match, or don't lend the Oppo's mic |
| Sweep runs, no Finding | Camera not lent, scene too dark, threshold too high | Check the Eyes screen; `make sweep-calibrate` |
| Seek: "no face found in the photo" | No clear front-facing face; (before 6 Dec: sideways camera photo, EXIF ignored) | Use a clear front-facing photo |
| Seek matches nothing / too much | Threshold not tuned | `make seek-calibrate PHOTO=face.jpg`, then `APPLY=1` |
| A task says "waiting for …" | Nobody lends what it needs | Console **Preflight** names it; lend it on a phone |
| The wrong phone leads | Scores favour charging, still, screen-off, ≥ 3 GB phones | Put the intended leader on a charger, lying still; or `make demo-reset` (pins the A73) |
| SOS phone not heard | Bluetooth not lent on rescuers, or Location off (Android ≤ 11 needs it to scan) | Lend Bluetooth + Location; check "N rescuers hear you" |
| Radar shows "no position" indoors | No GPS indoors | Turn the phone slowly in a full circle |
| App killed in the background | Battery optimisation | `make prep` |
| `make release` refuses | APK signed with the debug key | `make keystore` once, then again |
| iPhone page blank | Safari opened the dashboard, not the Console | Scan the **invite** QR (it opens `/app/`) |
| adb "unauthorized" | Phone revoked the laptop's key | Unlock the phone, accept the prompt, tick "Always allow" |
| A phone leads right after relaunch and the mission ends | Known issue, see "Known issues and limits" | Start the mission again |

---

## Release and Play Store

### Two build flavors

| Flavor | For | Differences |
|---|---|---|
| `demo` | sideloading (hackathon) | Gateway sends SMS directly (`SEND_SMS` declared only here); localhost test hooks (D17) |
| `store` | Google Play | no `SEND_SMS` (Play policy): Gateway opens a pre-filled SMS; no test hooks |

### Build

```sh
make keystore   # once: key in ~/.config/hordeos/release/ + drone_app/android/key.properties. BACK BOTH UP.
make release    # demo APKs per ABI -> release/ + SHA256SUMS + SIZES.md (refuses debug-signed)
make store      # store AAB + split APKs -> store/build/ + SHA256SUMS
```

Which APK: `hordeos-1.0.0-demo-arm64-v8a.apk` for almost every phone from the last 6 years (A73, Oppo); `…-armeabi-v7a.apk` for older 32-bit Androids; the `.aab` is for the Play upload only. `adb shell getprop ro.product.cpu.abi` tells you. The iPhone installs nothing.

Models are downloaded at build time (`make models`) and never committed. The web app is packed into the APK by `make webapp` (part of `make build`).

### Play Store kit (`store/`)

| File | What |
|---|---|
| `build/` | AAB, split APKs, SHA256SUMS, SIZES.md (built, not in git) |
| `icon-512.png` | hi-res icon (from `docs/assets/logo.svg`; `tools/make_icons.py`) |
| `feature-graphic-1024x500.png` | feature graphic |
| `screenshots/` | 5 real screenshots from the Oppo A11k (no faces) |
| `listing.md` | name, short description (77/80), full description |
| `permissions.md` | every permission and why |
| `../docs/privacy-policy.md` | privacy policy (in the app and at `/privacy`) |

**Data safety form answers:** data collected by the developer: none (no servers, analytics or accounts). Shared with third parties: none. Processed on the device and shared only with phones in the owner's own horde over the local network: location (when lent), photos (camera frames and Finding snapshots, in memory only), app info (battery, device name). Encryption in transit: signed (HMAC-SHA256), not encrypted (stated). Deletion: leaving the horde or uninstalling removes everything.

### Android permissions

INTERNET, ACCESS_NETWORK_STATE, ACCESS_WIFI_STATE, CHANGE_WIFI_STATE, CHANGE_WIFI_MULTICAST_STATE, WAKE_LOCK, CAMERA, RECORD_AUDIO, ACCESS_FINE_LOCATION, VIBRATE; BLUETOOTH + BLUETOOTH_ADMIN (max SDK 30), BLUETOOTH_SCAN, BLUETOOTH_ADVERTISE, BLUETOOTH_CONNECT (API 31+); FOREGROUND_SERVICE + FOREGROUND_SERVICE_CONNECTED_DEVICE (API 34+); POST_NOTIFICATIONS (API 33+); SEND_SMS only in `demo`. `android:usesCleartextTraffic="true"` (plain ws:// on the LAN). Reasons per permission: `store/permissions.md`.

### Publishing the code

Never commit `key.properties`, the keystore, `drone_esp32/hordeos_lite/config.h`, a mesh key or a join code. Before pushing, run a search for them (`git grep -n "hordeos://join?m="` must find only examples).

---

## Decisions D1–D25

Decisions made during the build that refine the rules above. Code refers to them by number.

- **D1 — minSdk 24.** Flutter 3.41 cannot target API < 24. All test phones run Android ≥ 7.0.
- **D2 — Integers only in signed JSON.** No floats anywhere in envelopes (`load` → `load_pct` 0–100, scores 0–1000). Dart-web prints `1.0` as `1`, Python as `1.0`, so floats would break cross-language canonical JSON. Ints must fit ±(2^53−1).
- **D3 — Canonical form** = Python `json.dumps(obj, sort_keys=True, separators=(',',':'), ensure_ascii=True)`. Dart and C++ have small hand-written encoders matching it byte for byte (`\uXXXX` lowercase escapes for non-ASCII and control characters). Object keys must be ASCII.
- **D4 — Wire form** = canonical bytes of the envelope without `sig`, with `,"sig":"<64 lowercase hex>"` inserted before the final `}`. Receivers verify the HMAC over the raw bytes with that suffix stripped (no re-canonicalization on receive).
- **D5 — Replay window.** Per-sender 64-wide sliding window (IPsec style) instead of strict `seq > last`, because one counter covers UDP beacons and WebSocket messages, which can reorder across channels.
- **D6 — `seq = boot_count × 2^32 + n`.** `boot_count` is persisted and bumped every start so a restarted drone is not mistaken for a replay. Multiplication, never `<<` (dart2js shifts truncate to 32 bits).
- **D7 — Term check exemptions.** `beacon` and `hello` skip the `term < current` drop; they are how new or stale drones learn the current term.
- **D8 — Dashboard `/view` feed** is unsigned and read-only. Browsers lack `crypto.subtle` on plain-http LAN origins. It shows mesh state only, never images or the key.
- **D9 — Python stack:** aiohttp (HTTP + WebSocket server/client on one port) + psutil, in `drone_py/.venv`. Code stays Python 3.11-compatible for the Pi.
- **D10 — Beacons are broadcast and unicast.** Every beacon also goes by unicast to the join-string seeds and to every peer in the table. Measured: the Oppo A11k (ColorOS, Android 9) drops all incoming UDP broadcast even with a MulticastLock but receives unicast. Receivers drop byte-identical copies (2 s dedupe).
- **D11 — Stability in the leader score.** A phone lying still on a charger makes a better leader than one in a pocket. *(Formula superseded by D22.)*
- **D12 — Low-battery leader fallback.** If no known drone is leader-eligible only because of battery (all ≤ 20 % and not charging), the best platform-ok drone leads anyway (`can_lead`). Relay (< 25 %, out at 30 % or charging) is a leader decision shared in `state.relays`.
- **D13 — Private mission inputs never enter `state`.** `state` and `/view` reach everyone, so a `photo` input stays in the leader's memory and is handed out only in the direct, signed `task.assign` (`secret`) to the drone whose tool needs it (`face.embed` gets the photo, `face.match` the code + threshold). The photo is deleted once the code exists; all secrets are wiped on stop/expiry. Expiry travels as `expires_in_s`. Limit: a new leader after failover has no secrets.
- **D14 — Mesh id before HMAC; other hordes are not attacks.** Receivers read `"mesh":"…"` from the raw wire right after the format check. Another horde → dropped silently, counted as "N other hordes nearby" (30 s window), one log line per new horde. A mesh id our horde used before a key rotation → security drop `oldkey`. Limit: forgeries with a made-up mesh id are ignored instead of counted (never accepted). `rogue_sender.py` uses each target's own mesh id.
- **D15 — Predictive handoff.** Each drone predicts `tte_s` (battery) and `ttt_s` (temperature; thermal ≥ severe = 0). Below `HANDOFF_S` (120) it sets `live.draining` (+ `drain_why`): not leader-eligible; the leader makes it Relay and moves its tasks; downtime = new holder's first ack/result − old holder's last (≥ 0). A draining leader moves its own tasks, waits ≤ 8 s, then sends `leave`. Debug trigger: long-press the battery on the Drone screen (simulated, logged as such).
- **D16 — A person behind the leader.** `live.attended` = screen touched within 600 s and the app on screen. *(No longer scored since D22; still reported.)* The fall check's "no movement" question is skipped while the phone charges or runs tasks for the horde.
- **D17 — Test hooks.** `POST /api/dev/*` exist only in the `demo` build and answer only 127.0.0.1 (`adb forward`). The store build has none.
- **D18 — Link health.** (a) The leader gives tasks only to drones with a live control connection; a follower that hears the leader's beacons but fails 3 connects shows a red banner with the fix (`/api/state.linked`). Cause: the Oppo ignores broadcast ARP. (b) The UDP socket is re-bound after a Wi-Fi drop. (c) A closed control link to the leader starts the election after 1.5 s unless the leader is heard again; failover is still measured from the last real contact. (d) `stop()` cancels timers before the goodbye, and receivers drop anything a drone sent before its `leave`.
- **D19 — Hidden missions.** `hidden: true` keeps a mission out of the launcher and goal chat (Watch). Per-phone roles close a departed phone's spare pending task; one stays, with its reason, only when nobody holds the role.
- **D20 — Leader floor + filming profile.** Leader-eligible also needs `ram_gb` ≥ 3 (unknown not held against it) and thermal below `moderate`; the `can_lead` fallback still crowns the best platform-ok drone when nobody qualifies. `make demo-reset` applies the DEMO profile (cast in "Running a demo"); the A73 gets `live.pinned` (+2000). Every demo phone has `noPreempt`.
- **D21 — Self-healing link, cool cameras.** (a) After 3 failed connects to a leader whose beacons arrive, Android ≤ 9 phones turn Wi-Fi off/on themselves (`CHANGE_WIFI_STATE`; retried every 30 failures); Android 10+ can't, so the banner stays. (b) Camera work leaves a phone above 40 °C while a cooler phone lends its camera; may come back below 38 °C. A lone hot camera keeps working. (c) `make web-check` drives the web Console in headless Chrome.
- **D22 — Scoring from `config/scoring.yaml`** (supersedes D11's formula and D16's bonus). Formulas in "Election, scores and roles". Weights in whole percent, integer maths; Dart defaults equal the file (test); Python reads it with a tiny parser. Election reasons list every part.
- **D23 — Horde radar.** While a phone lends location, it puts `live.geo` = `{lat_e7, lon_e7, acc_m, age_s}` and `live.hdg` in its beacons/heartbeats at 1 Hz. One head-up disc per phone: you in the middle; close phones (GPS ≤ 30 m with good fixes, else a "very close"/"nearby" Bluetooth signal, else poor fixes still clearly apart) as dots; far phones as rim arrows. Direction: good GPS, else the slow-turn Bluetooth direction, else a rough GPS bearing; a close phone with no direction still gets a dot ("direction unknown"). No metres without good GPS.
- **D24 — Fewer message types.** Beacon readings and SOS records travel as `task.result` of `ble.scan` and `sms.send`; consent travels in the manifest; data frames use the binary header with a signed `frame` envelope only to open the session. Fixes are ints (`lat_e6`/`lon_e6`).
- **D25 — Remote AI goal reading (experimental, off).** A phone holding a model file loads it at start (CPU only: the GPU back end crashed the A73) and runs one test goal; under 8 s it offers `ai.goal`. Other phones send signed `ask` messages through the leader to the best linked `ai.goal` phone (10 s each, then the next; lost leader link → rules at once). The model returns only `{mission, outside}`; the feasibility planner is unchanged. Off by default (`AI_GOAL`): routing works (median 2992 ms) but Qwen2.5-0.5B read only 8/16 goals right.

---

## Known issues and limits

### Known issues (bugs not fixed yet)

- **Restarted leader can win before it has the state.** Seen while filming (5 Dec): after the pinned A73 was force-stopped and relaunched, it won the election (term 8) before it had received the horde's state, so it led with no mission and the running Sweep ended. The Oppo's step-down reason said "battery 99 %" although the real cause was the D20 RAM floor (2 GB). Where: `drone.dart` (`_reclaim`, `_outranks`). Fix idea: a relaunched drone must receive one `state` from the current leader before it may claim, and the step-down reason should name the failing eligibility rule. Not changed yet because election changes need a full phone re-test (`make failover-test`, `make torture`). Workaround: start the mission again.
- **Seek photo orientation** was fixed on 6 Dec (EXIF rotation in `FaceChannel.kt`); the fix compiles and all tests pass, but it is not yet re-tested on a phone with a sideways camera photo.

### Limits (by design or not built)

- Shared horde key until revoke; per-device keys are roadmap.
- Links are signed, not encrypted. `/view` is unsigned and readable on the Wi-Fi (state only).
- Anyone who sees the invite QR can join.
- Bluetooth SOS is unauthenticated (shown "UNVERIFIED" until contact). Distances are signal bands, never metres. Phones that cannot advertise have no fallback yet.
- A Seek match is a lead, not an identification. Threshold not tuned on many faces. Failover loses the face code.
- Fall check is a heuristic, not a medical device, and needs the app open.
- Store build cannot send SMS itself. No HTTP uplink for SOS yet.
- iPhone only through Safari. One Wi-Fi network per horde; star topology around the leader limits very large hordes.
- Android 7.0+.

### Roadmap

Native iOS app (needs a Mac) · per-device keys · encrypted links · SOS scan-and-post fallback · HTTP uplink for SOS · multi-hop hordes across networks (Wi-Fi Direct / Nearby) · Watch out of experimental once the ESP32 is tested · calibrated Seek thresholds · MCP bridge and laptop LLM planner (from the original plan; not built).

---

## Hardware checks still to do

Each needs the owner's hands and real devices. Write the result (pass/fail, numbers, date) into "Edge cases" and the README.

1. **iPhone 8 Safari Console.** Scan the invite QR with the Camera app → Safari Console → press **Acknowledge** on a Finding → the leader logs it.
2. **Real SMS from the J7 Prime.** SIM in, lend SMS, set the number to your second phone, run Beacon with an SOS → the SMS arrives with a map link.
3. **Several rescuers on one SOS (B-6).** Three phones lending Bluetooth near one SOS phone → one card, three names in "heard by".
4. **Fall check drop (F-2).** Consent → Fall check on, unplugged. Drop onto a bed from ~50 cm → "Are you OK?" → **I'm OK**. Once let it run out (SOS starts). On a charger: nothing happens; the log says "Drop-like movement, but charging: not asking".
5. **Compass Finder (B-8).** SOS phone in another room; rescuer opens **Guide me**, turns slowly once → an arrow; walk that way and the meter warms.
6. **Outdoor radar and two-camera sighting.** Outside, two camera phones lend Camera + Location with place names, 10–20 m apart, looking at the same spot. Person walks in → "≈ 12 m NE of J7 Max at North gate (±6 m, cameras J7 Max + A73; approximate)". Note how far the real spot was: that is the honest accuracy figure.
7. **"help" by voice.** On the A73/J7 lending Mic, say "help, help me" from 1–2 m. If it says "needs an offline language pack": Settings → Google → Voice → Offline speech recognition → English. Then 2 quiet minutes: no Findings.
8. **Barometer floor.** Needs two phones with a barometer (`adb shell dumpsys sensorservice | grep -i pressure`). SOS phone one floor up → "about 1 floor above".
9. **Self-hosted Wi-Fi joiners.** A73 hosts; J7 Max (Android ≤ 9) scans → joins in ~20 s; an Android 10+ phone asks once; iPhone joins the Wi-Fi QR then the horde QR.
10. **ESP32.** Install arduino-cli, `arduino-cli core install esp32:esp32`, `arduino-cli lib install WebSockets`. Water sensor on GPIO 34, siren via a transistor on GPIO 26. `make esp32-config JOIN='…' SSID=… PASS=…`, `make deploy ONLY=esp32`; serial (115200) shows "Wi-Fi up", "connected to the leader". Calibrate WATER_DRY / WATER_WET in `config.h`.
11. **Raspberry Pi Zero 2 W.** On the Pi: `sudo apt install -y python3-aiohttp python3-psutil python3-opencv python3-picamera2`; on the laptop `ssh-copy-id <pi>`, `make deploy ONLY=pi PI=<host> JOIN='…'` → "Pi camera" gets an Eyes task.
12. **Watch end to end.** Leader: `adb forward tcp:27800 tcp:7700; curl -X POST "localhost:27800/api/dev/mission?id=watch"`. Wet the sensor (≥ 70 %) → "Water rising" → **Sound siren** → 10 s siren. If it passes, set `hidden: false` in `missions/watch.yaml`.
13. **Calibration.** `make sweep-calibrate APPLY=1` (empty scene, then a person standing, walking, sitting, near, far, half hidden). `make seek-calibrate PHOTO=~/me.jpg APPLY=1` (that person, then other people). Commit the YAML change and the metrics JSON (numbers only).
14. **Re-run on the final build.** `make failover-test RUNS=20`, `make torture` (expect 40/40), `make soak MINUTES=30` with Sweep, Seek on two phones (also checks the EXIF fix with a sideways gallery photo).

---

## Questions people ask

- **What happens when the leader dies?** Followers notice 3 missed heartbeats (or a closed link, after 1.5 s), raise the term, and the phone every drone agrees is best claims it. Measured on phones: median 1.66 s, 20/20.
- **Can there be two leaders?** Briefly, during a network split. When it heals the higher term wins, same-term conflicts go to the better score, and task tables merge by task id.
- **How is it secure?** Every message is HMAC-signed with the horde key and has a replay counter; forged, replayed and old-term messages are dropped and counted. Removing a phone rotates the key. Limit: a shared key.
- **Why not Wi-Fi Direct / Nearby Connections?** Plain Wi-Fi works on every phone, the iPhone and a laptop alike; a phone can host its own hotspot when there is no router. Multi-hop is roadmap.
- **Does it need internet or a cloud AI?** No. Detection, face matching and sound detection run on the phones. The mesh never depends on an LLM.
- **What about bystanders in Seek?** Each phone compares faces on itself; nothing is stored, sent or logged unless it's a possible match, which a person confirms. The photo is deleted once the face code exists, and everything is wiped after 2 h.
- **How accurate is it?** Only measured numbers: live match 79–80 % similarity for the enrolled person (threshold 60 %), person 84–93 %, whistle 96–99 %, knock 85 %. No other accuracy claims.
- **How far does SOS reach?** Bluetooth range: tens of metres in the open, less through walls. Signal bands, never metres. The SOS is relayed through the horde and out by SMS from any phone with a SIM.
- **Does it scale?** 12 virtual drones agree on one leader and fail over cleanly; the star around the leader is the limit for very large hordes.
- **iPhone?** Joins through the web build every phone serves; a native app needs a Mac (roadmap).
- **What did AI do in development?** Built with AI-assisted development (Claude Code). Architecture, decisions, testing and hardware validation by the author.

---

## Milestones

How the project was built (2–6 Dec 2026), for context.

| Milestone | Content | Acceptance |
|---|---|---|
| **M1** Drones find each other | Envelope + canonical JSON + HMAC in Dart and Python with shared vectors; beacons, multicast lock, peer table, heartbeat, election with terms; minimal UI; dashboard; Python `--virtual N` | A73 + Oppo see each other; dashboard served by a phone; leader killed → new leader in ~3 s with reason ✅ |
| **M2** First mission end to end | Tasks, leases, attempts, roles; Drone screen, Consent sheet, Console, Mission launcher, Finding; join QR; mission YAML loader; Sweep; mission-pack planner | Person in front of a phone camera → Finding on another device ✅ (iPhone: hardware check) |
| **M3** Resilience, security, Beacon, Seek | Migration on crash/leave; battery/thermal roles; rogue sender; revoke; Beacon; Seek; edge cases; then extras (Pi, ESP32, LLM goal reading) | Edge cases tested on phones (see "Edge cases") |
| **M4** Polish, metrics, store kit | Animations, metric tiles, CSV export, README, signed release, Play Store kit | Built and signed ✅ |
