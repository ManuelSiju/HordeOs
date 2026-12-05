<p align="center"><img src="docs/assets/logo.svg" width="112" alt="HordeOS logo: three linked devices, the leader in yellow"></p>

<h1 align="center">HordeOS — Many devices. One mind.</h1>

<p align="center">Nearby phones form one computer over local Wi-Fi, with no internet: they find each other, elect a leader, share out a mission, and move the work when a phone dies.</p>

<p align="center">SpectoV National Hackathon 2026 · App Development · SNH-AD-04 <i>DeviceMesh: Phones That Cooperatively Become One Computer</i></p>

<p align="center">
<img src="store/screenshots/1-drone-screen-radar.png" width="19%" alt="Drone screen: role card and horde radar">
<img src="store/screenshots/2-mission-launcher.png" width="19%" alt="Mission launcher: Sweep, Beacon, Seek">
<img src="store/screenshots/3-console-preflight.png" width="19%" alt="Console preflight checklist">
<img src="store/screenshots/4-consent-sheet.png" width="19%" alt="Consent sheet: what this phone lends">
<img src="store/screenshots/5-dashboard-in-phone-browser.png" width="19%" alt="Live dashboard in a phone browser">
</p>
<p align="center"><sub>Real screenshots from an Oppo A11k (Android 9, 2 GB RAM) in a two-phone horde, 5 Dec 2026.</sub></p>

**Demo video:** _link added on submission_

---

## Problem

When disaster strikes (a landslide, a collapsed building, a flood, a crowd that loses a child), the network is the first thing to go. Rescuers and volunteers still carry phones with cameras, microphones, GPS, Bluetooth and fast processors, but each phone works alone, and the apps that would help them need the cloud.

## Target users

- **Search-and-rescue teams and volunteers** who need to search an area, or reach a trapped person, without mobile coverage.
- **Relief-camp and event organisers** who need to reunite families or find a lost person in a crowd.
- **The person in trouble**, who should be able to call for help with one tap, without joining or setting up anything.

## Solution

Every phone runs a **drone**. Drones on the same Wi-Fi (a router, or one phone's hotspot) discover each other and publish what they can do: camera, mic, compute, battery, temperature and what their owner agreed to lend. They elect a **leader**. The leader turns a mission into tasks and leases each task to the best phone. When a phone dies, leaves, overheats or runs low, its work moves to another phone automatically, and the screen says why. Every message is signed, and every lending switch starts OFF.

A **mission is a YAML file**. The app has 3 screens and 3 overlays, and renders any mission from its file. No screen is mission-specific.

## Key features

| Challenge goal | How HordeOS does it |
|---|---|
| Multi-device discovery | Signed UDP beacon every second, broadcast **and** unicast to known peers (some phones drop all broadcast) |
| Capability exchange | Manifest in every heartbeat: tools, RAM, cores, sensors, battery, temperature, measured AI speed, consent |
| Workload distribution | Leader splits a mission into tasks; each task goes to the best phone that lends what it needs |
| Distributed execution | Camera phones stream frames straight to the AI phone (never via the leader); every rescuer scans Bluetooth |
| Device failure handling | Elections with terms; every phone computes the same expected winner; new leader in ~1.7 s on phones |
| Workload migration | Crash, leave, consent withdrawn, low battery or **predicted** failure → task moves with a new attempt id |
| Result aggregation | Leader rules turn tool results into Findings; one SOS card fused from every rescuer that hears it |
| Security controls | HMAC-SHA256 on every message, replay window, signed leader claims, remove a phone = new key |
| Latency handling | Newest frame only (drop, never queue), motion skip, measured inference time in the AI-phone score |
| Intermittent connectivity | Full state on every phone each second; SOS records are stored and forwarded until delivered |
| Privacy | Consent OFF by default; frames in memory only; audio never leaves the phone; Seek deletes the photo |

## Missions

| Mission | What happens | Roles |
|---|---|---|
| **Sweep**: find people in an area | Volunteer phones lend their cameras. The AI phone runs person detection (EfficientDet-Lite0). A Finding with a snapshot, place and time reaches whoever started the mission | Eyes, Brain, Ears, Gateway |
| **Beacon**: SOS without a network | A person taps **SOS** on the Join screen, with no horde needed. Their phone calls out over Bluetooth (foreground service, survives swipe-away). Rescuer phones hear it; the leader shows who is closest; a hot/cold Finder and a direction from one slow turn guide the rescuer in. Up close the rescuer reads the full SOS (message, last location and its age), and it is relayed to a phone with a SIM that sends it by SMS | Finder (every rescuer), Gateway |
| **Seek**: find one face | Built for **relief-camp reunification** and a **lost person at a crowded event**. The enrolled photo becomes a face code on one phone and is deleted. Only the code goes to camera phones, and each one compares faces from its own camera **on the phone**. Only a possible match (crop, score, place, time) leaves the phone, for a person to confirm. Bystander faces are never stored or sent. Seek ends by itself after 2 h and wipes the code | Eyes, Brain |
| **Watch** (experimental, hidden) | Old phones and an ESP32 water sensor guard a fence or a water level. Tested with a Python stand-in for the sensor, not with the real board yet | Eyes, Brain, Sentinel |

### Disaster → mission

| Situation | HordeOS answer | State |
|---|---|---|
| Landslide or building collapse: person trapped, phone network down | **Beacon** SOS over Bluetooth, store-and-forward relay, SMS out through any phone with a SIM; Ears hear knocking, whistles and calls for help | **Built** (SOS → rescuer verified on phones; real SMS from a SIM phone and multi-rescuer fusion: hardware checks) |
| Searching a flooded or damaged area | **Sweep** with volunteer phone cameras, findings with snapshot + place | **Built** |
| Families separated in a relief camp | **Seek** with an enrolled photo, human confirmation | **Built** (threshold still being tuned on live faces) |
| Child lost at a crowded festival or event | **Seek** | **Built** |
| No router at all | One phone hosts a local hotspot; the invite QR carries the Wi-Fi | **Built** (host verified; joiners: hardware check) |
| Phone dropped or owner collapsed | Fall / stillness check: "Are you OK?" for 30 s, then automatic SOS | **Built** (stillness verified; drop test: hardware check) |
| Rising water, animals at a fence at night | **Watch** with an ESP32 water sensor and a siren | **Experimental** |
| Finding the floor of a trapped person | Barometer difference between SOS phone and rescuer | **Experimental** (needs two phones with barometers) |
| Rescue across several Wi-Fi networks, per-device keys, native iOS | — | **Roadmap** |

## Architecture

```mermaid
flowchart LR
  subgraph Horde["Local Wi-Fi (router or a phone's hotspot) — no internet"]
    L["Leader phone<br/>election · task table · rules → Findings<br/>serves dashboard + web Console :7700"]
    B["Brain phone<br/>person detection / face code"]
    E1["Eyes phone<br/>camera, face match on-device"]
    E2["Eyes phone"]
    G["Gateway phone<br/>SIM: SOS out by SMS"]
    C["Commander<br/>iPhone Safari → web Console"]
  end
  S(("SOS phone<br/>not in the horde"))
  E1 -- "binary frames, direct (data channel)" --> B
  E2 -- frames --> B
  B -- "task.result (signed)" --> L
  E1 -. "heartbeat + manifest 1 Hz" .-> L
  L -. "state 1 Hz to every drone" .-> E2
  L -- "task.assign" --> G
  C <-- "WebSocket (signed)" --> L
  S -- "Bluetooth advert + GATT contact" --> E2
```

- **One protocol, three runtimes:** Flutter app (Android + web build for the iPhone), a Python drone (laptop / Raspberry Pi) and an ESP32 lite drone. They share test vectors, so the same message gets the same signature in Dart, Python and C++.
- **Discovery:** signed UDP beacon on port 7701. **Control:** WebSocket + JSON on port 7700, star around the leader. **Data:** direct phone-to-phone WebSocket with binary frames; heavy data never passes through the leader.
- **State** lives in memory only; the leader broadcasts it every second, so a new leader resumes without loss.
- Details: [docs/protocol.md](docs/protocol.md) (wire format), [docs/DEVELOPMENT_NOTES.md](docs/DEVELOPMENT_NOTES.md) (design brief and every decision D1–D24), [docs/edge-cases.md](docs/edge-cases.md) (each edge case with its result).

## Leader and role selection

Scores are integers 0–1000, from one file ([config/scoring.yaml](config/scoring.yaml)) that the Dart and Python drones both read:

```
leader = 0.35·energy + 0.25·spec + 0.15·thermal + 0.15·link + 0.10·idle
brain  = 0.40·speed  + 0.25·energy + 0.15·thermal + 0.10·link + 0.10·(1 − load)
```

- `energy` = 1000 when charging, else battery %, 0 below 15 %. `spec` = RAM, cores and **measured** AI speed. `thermal` = worse of Android's thermal status and battery temperature (35 °C full → 45 °C zero). `idle` = lying still with the screen off (a phone in someone's pocket or hand makes a worse leader).
- Leader-eligible: not a browser or ESP32, battery > 20 % or charging, ≥ 3 GB RAM, not hot. If nobody qualifies only because of battery, the best phone leads anyway.
- **Election:** 3 missed heartbeats → raise the term → claim only if you are the expected winner (every phone computes the same one; ties → lower id). Higher term always wins. A healthy leader is replaced only if beaten by > 200 for > 10 s (no flapping).
- **Roles** are rechecked every 5 s and change only if clearly better: Brain (best compute score), Eyes (lends camera), Ears (lends mic), Gateway (SIM / internet), Relay (battery < 25 %), Commander (the person who started the mission), Finder (rescuer in Beacon). Every change shows its reason: *"You are now Relay: battery 18 % (below 25 %)"*.
- **Predictive handoff:** each phone predicts its time to empty and time to overheat. Below 2 minutes it hands its work over **before** failing, and the leader measures the downtime.

## Security and privacy

- **Pairing:** the first phone creates a random 256-bit horde key; others join from a QR / invite link (mesh id, key, peer addresses).
- **Every message** carries an HMAC-SHA256 over canonical JSON, a per-sender sequence number (64-wide replay window) and the election term. Wrong horde, bad signature, replay or stale term → dropped and counted. No wall clock anywhere: phone clocks differ.
- **Remove a phone** → the key rotates; the removed phone can no longer sign.
- `tools/rogue_sender.py` sends forged and replayed messages; the dashboard counts them as blocked.
- **Consent:** camera, mic, compute, location, Bluetooth, SMS, internet and frame sharing each have a switch, all OFF on a new phone. Turning one off cancels the task that uses it at once.
- **Data minimisation:** frames live in memory, newest frame only; audio never leaves the Ears phone; Seek's photo is deleted once the face code exists, and private mission inputs never enter the shared state. Policy: [docs/privacy-policy.md](docs/privacy-policy.md).

## Measured results

All on real hardware. Phones: Galaxy A73 (Android 16, 8 GB) and Oppo A11k (Android 9, 2 GB) on home Wi-Fi, no laptop in the horde unless stated.

| Test | Date | Result |
|---|---|---|
| Leader failover, `make failover-test RUNS=20` (force-stop the leader, alternating phones) | 4 Dec 2026 | 20/20 · force-stop → new leader: min 1626, **median 1663**, max 2367 ms |
| `make torture`: 20 leader kills + 10 leaves + 10 predictive handoffs with Sweep running | 4 Dec 2026 | 39/40 · kill median 1829 ms · leave median 334 ms · handoff median 17 ms. The failure (a lone hot phone with nobody to hand over to) was fixed afterwards |
| Task migration after the Brain phone crashed | 3 Dec 2026 | task moved in 3.1 s, first result from the new Brain 4233 ms after the crash |
| Soak, 20 min with Sweep running | 4 Dec 2026 | 0 crashes, 0 errors, memory flat (A73 ~182 MB, Oppo ~152 MB) |
| Beacon: Oppo SOS → A73 rescuer | 3 Dec 2026 | SOS heard < 1 s after mission start, full SOS contact 2 s later; location age shown and counting |
| Seek: face code from the enrolled photo | 4 Dec 2026 | 0.9 s on the Oppo; nothing private in the shared state or dashboard feed |
| Seek: live match of the enrolled person (Oppo camera) | 5 Dec 2026 | 79–80 % similarity (threshold 60 %). A keyboard once scored 73 %, fixed by requiring two plausible eyes |
| Ears on the Oppo | 5 Dec 2026 | whistle 96–99 %, knocking 85 % |
| Forged and replayed messages (`rogue_sender.py`) | 3 Dec 2026 | every one rejected and counted on both phones |
| Python camera drone (laptop webcam) → A73 Brain | 5 Dec 2026 | 75 frames, 0 dropped |
| Scale: 12 virtual drones on the laptop | 5 Dec 2026 | one leader (term 1); leader killed → the 11 others agree on one new leader (term 2), no errors |
| Virtual 5-drone failover | 5 Dec 2026 | new leader 3017 ms after last contact (localhost, 1 s heartbeat) |
| Unit tests | 5 Dec 2026 | Flutter 202 · Python 63 · ESP32 host 28 — all pass; `flutter analyze` clean |

Not measured yet (listed in [docs/OWNER_GUIDE.md](docs/OWNER_GUIDE.md) → *Hardware checks*): the iPhone 8 Safari Console end to end, a real SMS from the J7 Prime, several rescuers fused on one SOS, a drop test for the fall check, ESP32 and Raspberry Pi on real boards.

## Tech stack

| Part | Stack |
|---|---|
| App | Flutter 3.41 / Dart 3.11, shadcn_ui + Lucide icons + Geist fonts (bundled), flutter_animate. Android minSdk 24 |
| Android native | Kotlin platform channels: multicast lock, BLE advertise / GATT server, SOS foreground service, ML Kit faces, SMS, compass, barometer, hotspot |
| iPhone | the Flutter **web** build, served by every phone at `/app/` and opened in Safari |
| Dashboard | one HTML file, vanilla JS, no build step, served by every phone on port 7700 |
| Python drone | Python 3.11+, aiohttp, psutil (laptop / Raspberry Pi; `--virtual N` for test clusters) |
| ESP32 lite drone | Arduino C++, own SHA-256 / HMAC / canonical JSON, host-tested |

## AI, models and datasets

| Model | Runs on | Used for | Licence |
|---|---|---|---|
| EfficientDet-Lite0 (TFLite, COCO) | the Brain phone, `tflite_flutter` | person detection (Sweep, Watch) | Apache-2.0 |
| ML Kit Face Detection (bundled, offline) | every Eyes phone | face boxes + eye landmarks (Seek) | ML Kit terms |
| MobileFaceNet (Qualcomm AI Hub export) | Brain + Eyes phones | 128-number face code, cosine similarity (Seek) | Apache-2.0 |
| On-device speech + DSP | the Ears phone | "help" (offline speech pack), whistle, knocking | Android / own code |
| Qwen2.5-0.5B or Gemma 3 1B (optional, **experimental, off**) | any phone holding the model file (`flutter_gemma`, CPU) | read which mission a typed goal means, for itself and for phones without the model; validated, with a rules fallback (the mesh never depends on it). Off by default: see Limits | Apache-2.0 / Gemma terms |

No dataset was collected or used for training. Thresholds come from calibration tools (`make sweep-calibrate`, `make seek-calibrate`) that record scores on the phones and write the threshold into the mission file. Models are downloaded at build time (`make models`), not stored in git. Licences: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## For evaluators: start in one command

Needs `make`, `git` and Python 3.11+ (tested on Linux). `make` alone lists every command, with these at the top.

| You have | Run | What happens |
|---|---|---|
| Only this computer | `make try` | Creates a Python venv, starts 3 virtual drones in a throwaway horde, and serves the live dashboard at http://127.0.0.1:7700/. Type `kill 0` to kill the leader and watch another drone take over in about 3 s (logged with the reason). `list` shows terms and scores. Ctrl-C ends. No Flutter, no phones. |
| Android phones + USB cable | `make phones` | Installs the right APK per phone (the file you downloaded into `release/`, or `APK=<file>`), grants the permissions, keeps the screen on, launches the app. Needs `adb` and USB debugging; no Flutter. Then follow the quick start below. |
| Flutter 3.41+ and the full toolchain | `make setup`, then `make test` or `make onboard` | `setup`: venv, Flutter packages, AI models, and a note for anything missing. `test`: every unit test (Python, Flutter + analyzer, ESP32 host test). `onboard`: build from source and put it on every connected phone. |

Useful after that: `make dashboard` (dashboard URL of every phone), `make doctor` (what each phone has), `make logs DEV=<serial>`.

## Quick start (phones only)

1. Install the APK for your phone (table below) on two or more Android phones on the same Wi-Fi. No router? On the first phone switch on **Host the Wi-Fi on this phone** before starting.
2. Phone 1: **Start a new horde**. Phone 2: **Scan QR to join**, pointed at the QR that phone 1 shows (QR icon, top right).
3. On each phone, tap the lending pill at the bottom and switch on what it lends (camera, processing, …).
4. **Console → Mission → Sweep → Start Sweep**. Stand in front of a lending camera: a Finding appears with a snapshot.
5. iPhone: scan the same QR with the Camera app → Safari opens the web Console.
6. Anyone on the Wi-Fi: `http://<any phone's IP>:7700` shows the live dashboard.

Building from source: `make setup`, then `make onboard` (or `make build install`); see [docs/OWNER_GUIDE.md](docs/OWNER_GUIDE.md).

### Which APK for which phone

| File | Size | For |
|---|---|---|
| `hordeos-1.0.0-demo-arm64-v8a.apk` | 111.8 MB | almost every Android phone from the last 6 years (64-bit): Galaxy A73, Oppo A11k |
| `hordeos-1.0.0-demo-armeabi-v7a.apk` | 77.5 MB | older phones running a 32-bit Android |
| `hordeos-1.0.0-store.aab` | 185.6 MB (all ABIs; Play delivers ~110 MB per phone) | Google Play upload (store build: no direct SMS, Gateway opens a pre-filled SMS) |

Not sure? `adb shell getprop ro.product.cpu.abi` prints the right one. The **demo** build sends SOS by SMS directly and is meant for sideloading. The **store** build is in [store/](store/) with its listing, permissions table and screenshots.

## Limits

- **Shared horde key:** a compromised member can sign messages until it is removed (which rotates the key). Per-device keys are on the roadmap.
- The local link is signed but **not encrypted**. The dashboard feed (`/view`) is read-only and unsigned (browsers lack WebCrypto on plain-http LAN pages): anyone on the same Wi-Fi can watch the horde's state, never camera frames or snapshots.
- **Anyone who sees the invite QR can join.** Don't film it for a horde you keep using.
- **Beacon:** Bluetooth SOS adverts are unauthenticated by design (anyone in trouble must be able to call), so spoofed adverts are possible; they show as "unverified" until a rescuer makes contact. Distances are signal bands (very close / nearby / farther), never metres. An SOS phone that cannot advertise only logs it (the scan-and-post fallback is roadmap).
- **Seek:** a match is a lead for a person to check, not an identification. The 60 % threshold is not yet tuned on many live faces. A leader failover loses the face code (re-launch Seek).
- **Fall check** is a heuristic, not a medical device, and runs only while the app is open.
- The **store** build cannot send SMS itself (Play policy). There is no HTTP uplink for SOS yet.
- Some phones (ColorOS) ignore broadcast and broadcast ARP; HordeOS unicasts and shows a fix-it banner, and Android ≤ 9 phones reset their own Wi-Fi. Routers with client isolation block phone-to-phone traffic: use a phone hotspot.
- **iPhone** joins only through the web build in Safari. One Wi-Fi network per horde.
- Android 7.0+ (minSdk 24).
- **Remote AI goal reading is experimental and off** (`--dart-define=AI_GOAL=true` turns it on). A phone with the model file that passes a speed check offers `ai.goal`; a phone without it sends the goal to that phone through the leader, which picks by brain score, gives each AI phone 10 s and falls back to the next, then to the built-in rules. Measured 5 Dec, Qwen2.5-0.5B on the Galaxy A73 (CPU): Oppo → A73 median 2992 ms, max 3494 ms over 16 goals; AI phone killed mid-request → rules 1.1 s later. But only 8 of 16 goals were read right (the model picks Seek for most), so the built-in rules plan every goal by default. The MediaPipe GPU back end crashed the app on the A73 with this model, so only CPU is used.

## Roadmap

Native iOS app (needs a Mac to build) · per-device keys · encrypted links · SOS scan-and-post fallback for phones that cannot advertise · HTTP uplink for SOS · multi-hop hordes across Wi-Fi networks (Wi-Fi Direct / Nearby) · Watch mission out of experimental once the ESP32 is tested · more calibrated Seek thresholds.

## Built with

Built with AI-assisted development (Claude Code). Architecture, decisions, testing and hardware validation by Manuel Siju.

## License

MIT © 2026 Manuel Siju. See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
