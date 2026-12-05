<p align="center"><img src="docs/assets/logo.svg" width="112" alt="HordeOS logo: three linked devices, the leader in yellow"></p>

<h1 align="center">HordeOS</h1>

<p align="center"><b>Many devices. One mind.</b><br>
Nearby phones form one offline computer over local Wi-Fi: they discover each other, elect a leader, share out a mission and move the work when a device fails.</p>

<p align="center">
<img src="store/screenshots/1-drone-screen-radar.png" width="19%" alt="Drone screen: role card and horde radar">
<img src="store/screenshots/2-mission-launcher.png" width="19%" alt="Mission launcher: Sweep, Beacon, Seek">
<img src="store/screenshots/3-console-preflight.png" width="19%" alt="Console preflight checklist">
<img src="store/screenshots/4-consent-sheet.png" width="19%" alt="Consent sheet: what this phone lends">
<img src="store/screenshots/5-dashboard-in-phone-browser.png" width="19%" alt="Live dashboard in a phone browser">
</p>
<p align="center"><sub>Screenshots from an Oppo A11k (Android 9, 2 GB RAM) in a two-phone horde.</sub></p>

<!-- Demo video: add the link here once it is published. -->

## Contents

- [Overview](#overview)
- [Features](#features)
- [Missions](#missions)
- [Architecture](#architecture)
- [Getting started](#getting-started)
- [Testing](#testing)
- [Measured results](#measured-results)
- [Security and privacy](#security-and-privacy)
- [Project structure](#project-structure)
- [Limitations and known issues](#limitations-and-known-issues)
- [Roadmap](#roadmap)
- [Acknowledgements](#acknowledgements)
- [License](#license)

## Overview

In a disaster the mobile network is often the first thing to fail, while the people on the scene still carry capable phones. HordeOS turns those phones into one cooperative system that needs no internet, no server and no cloud AI.

Every device runs a **drone**. Drones on the same Wi-Fi (a router, or a hotspot hosted by one of the phones) publish what they can do and what their owner has agreed to lend. They elect a **leader**, which splits a **mission** into tasks and leases each task to the best-suited device. When a device dies, leaves, overheats or runs low on battery, its work moves to another device automatically, and every screen states the reason. Every message is signed, and every lending permission starts switched off.

A mission is a YAML file. The app has three screens and three overlays and renders any mission from its file; no screen is mission-specific.

HordeOS was built for the SpectoV National Hackathon 2026, App Development track, challenge SNH-AD-04 *DeviceMesh: Phones That Cooperatively Become One Computer*.

## Features

| Capability | Implementation |
|---|---|
| Discovery | Signed UDP beacon every second, broadcast and unicast to known peers (some phones drop all broadcast traffic) |
| Capability exchange | Manifest in every heartbeat: tools, RAM, cores, sensors, battery, temperature, measured inference speed, consent |
| Workload distribution | The leader splits a mission into tasks and assigns each to the best device that lends what the task needs |
| Distributed execution | Camera phones stream frames directly to the inference phone, never through the leader |
| Failure handling | Term-based elections in which every device computes the same expected winner; median failover 1.66 s on phones |
| Workload migration | Crash, leave, withdrawn consent, low battery or *predicted* failure moves a task with a new attempt id |
| Result aggregation | Mission rules turn tool results into Findings; one SOS record is fused from every rescuer that hears it |
| Security | HMAC-SHA256 on every message, replay window, verified leader claims, key rotation on removal |
| Latency handling | Newest frame only (drop, never queue), motion skip, measured inference time in the scheduling score |
| Intermittent connectivity | Full state replicated every second; SOS records stored and forwarded until delivered |
| Privacy | Consent off by default, frames in memory only, audio never leaves the device, enrolled photos deleted after use |

## Missions

| Mission | Description | Status |
|---|---|---|
| **Sweep** | Volunteer phones lend their cameras; one phone runs person detection (EfficientDet-Lite0); a Finding with snapshot, place and time reaches the coordinator. | Verified on phones |
| **Beacon** | A person in trouble taps **SOS** without joining a horde. The phone advertises over Bluetooth from a foreground service. Rescuer phones hear it, a signal-strength Finder guides a rescuer in, the full SOS (message, last location and its age) is read on contact and relayed until a phone with a SIM sends it by SMS. | Verified on phones (SMS delivery from a SIM phone pending hardware check) |
| **Seek** | Finds one person by face. The enrolled photo is converted to a face code and deleted; each camera phone matches faces on the device; only a possible match leaves the phone, and a person confirms it. Expires after two hours and wipes the face code. | Verified on phones (single camera) |
| **Watch** | Old phones and an ESP32 water sensor guard a perimeter or a water level. | Experimental, hidden |

Supporting features: on-device sound detection (whistle, knocking, spoken "help"), a fall and stillness check that can raise an SOS, a horde radar, horde-wide text messages, a goal chat that maps a typed goal to a mission, a preflight checklist and a per-mission report.

## Architecture

```mermaid
flowchart LR
  subgraph Horde["Local Wi-Fi (router or phone hotspot), no internet"]
    L["Leader phone<br/>election · task table · rules → Findings<br/>serves dashboard + web Console :7700"]
    B["Brain phone<br/>person detection / face code"]
    E1["Eyes phone<br/>camera, on-device face match"]
    E2["Eyes phone"]
    G["Gateway phone<br/>SIM: SOS out by SMS"]
    C["Commander<br/>iPhone Safari → web Console"]
  end
  S(("SOS phone<br/>not in the horde"))
  E1 -- "binary frames, direct" --> B
  E2 -- frames --> B
  B -- "task.result (signed)" --> L
  E1 -. "heartbeat + manifest 1 Hz" .-> L
  L -. "state 1 Hz" .-> E2
  L -- "task.assign" --> G
  C <-- "WebSocket (signed)" --> L
  S -- "Bluetooth advert + GATT" --> E2
```

- **One protocol, three runtimes:** a Flutter app (Android, plus a web build that iPhones open in Safari), a Python drone (laptop, Raspberry Pi) and an ESP32 lite drone. Shared test vectors guarantee that the same message produces the same signature in Dart, Python and C++.
- **Transport:** discovery over UDP port 7701; control over WebSocket + JSON on port 7700 in a star around the leader; heavy data over direct device-to-device WebSockets.
- **State:** in memory only. The leader broadcasts the full state every second, so a new leader resumes without loss.
- **Leader selection:** integer scores from [config/scoring.yaml](config/scoring.yaml), shared by every runtime:

  ```
  leader = 0.35·energy + 0.25·spec + 0.15·thermal + 0.15·link + 0.10·idle
  brain  = 0.40·speed + 0.20·energy + 0.15·thermal + 0.10·link + 0.05·load + 0.10·stable
  ```

  A healthy leader is replaced only on failure or when beaten by a clear margin for ten seconds. Devices that predict they will run empty or overheat within two minutes hand their work over before failing.

The wire format is defined by the shared test vectors in `tests/` (`protocol_vectors.json`, `election_vectors.json`), which every runtime must pass.

## Getting started

### Requirements

| To | You need |
|---|---|
| Run the laptop demo | Linux, `make`, `git`, Python 3.11+ |
| Install on phones | the above, `adb`, Android 7.0+ phones with USB debugging enabled |
| Build from source | the above, Flutter 3.41+, Android SDK, JDK 17 |

### Laptop only (no phones)

```sh
make try
```

Starts three virtual drones in a throwaway horde and serves the live dashboard at <http://127.0.0.1:7700/>. Type `kill 0` to stop the leader and watch another drone take over; `list` shows terms and scores.

### Phones with prebuilt APKs

Place the release APKs in `release/` (or pass `APK=<file>`), connect the phones over USB and run:

```sh
make phones
```

This installs the correct APK for each phone's ABI, grants permissions and launches the app.

| File | For |
|---|---|
| `hordeos-1.0.0-demo-arm64-v8a.apk` | most Android phones from the last six years (64-bit) |
| `hordeos-1.0.0-demo-armeabi-v7a.apk` | older 32-bit Android phones |
| `hordeos-1.0.0-store.aab` | Google Play upload (store build) |

`adb shell getprop ro.product.cpu.abi` reports a phone's ABI. The `demo` build sends SOS messages by SMS directly; the `store` build opens a pre-filled SMS instead, as required by Play policy.

### Build from source

```sh
make setup     # Python venv, Flutter packages, AI models
make test      # all unit tests
make onboard   # build, install, grant permissions and launch on every connected phone
```

`make` lists every command.

### First horde

1. On phone 1, tap **Start a new horde**. Without a router, first enable **Host the Wi-Fi on this phone**.
2. On phone 2, tap **Scan QR to join** and scan the QR shown by phone 1.
3. On each phone, open the lending pill at the bottom and enable what the phone lends (camera, processing, and so on).
4. Open **Console → Mission → Sweep → Start Sweep**, then stand in front of a lending camera.
5. On an iPhone, scan the same QR with the Camera app; Safari opens the web Console.
6. Any browser on the network can open the read-only dashboard at `http://<phone IP>:7700`.

## Testing

```sh
make test
```

| Suite | Tests |
|---|---|
| Flutter unit tests and `flutter analyze` | 209 |
| Python drone (pytest, including multi-drone cluster tests) | 63 |
| ESP32 protocol host test | 28 |

All 300 tests pass as of 6 December 2026. On-device tests (`make failover-test`, `make torture`, `make soak`, `make web-check`) need connected phones; `make help` describes each one.

## Measured results

Measured on a Galaxy A73 (Android 16, 8 GB) and an Oppo A11k (Android 9, 2 GB) on home Wi-Fi, December 2026.

| Test | Result |
|---|---|
| Leader failover, 20 forced stops | 20/20; median 1663 ms, max 2367 ms |
| Leader kill under load (20 kills with Sweep running) | median 1829 ms, max 2352 ms |
| Graceful leave / predictive handoff | median 334 ms / 17 ms |
| Inference task migration after the Brain phone crashed | first result from the new Brain 4233 ms after the crash |
| Soak, 20 minutes with Sweep running | 0 crashes, 0 errors, memory flat |
| Seek face code from the enrolled photo | 887 ms on the Oppo A11k |
| Seek live match of the enrolled person | 79–80 % similarity (threshold 60 %) |
| Sound detection on the Oppo A11k | whistle 96–99 %, knocking 85 % |
| Forged and replayed messages | all rejected and counted |
| 12 virtual drones | single leader; after a leader kill the remaining 11 agree on a new one |

No accuracy figures beyond these are claimed.

## Security and privacy

- A random 256-bit horde key is created by the first device and shared through the invite QR.
- Every message carries an HMAC-SHA256 over canonical JSON, a per-sender sequence number checked against a 64-message replay window, and the election term. Invalid messages are dropped and counted.
- Removing a device rotates the key; each remaining device receives the new key sealed with X25519 and ChaCha20-Poly1305.
- No wall-clock time is used for security or leases.
- Each capability (camera, microphone, location, compute, Bluetooth, SMS, internet, frame sharing) has a consent switch that is off by default; withdrawing consent cancels the affected task immediately.
- Camera frames stay in memory, audio never leaves the device, bystander faces are never stored or sent, and private mission inputs never enter the shared state.
- `tools/rogue_sender.py` demonstrates forged and replayed messages being rejected.

Privacy policy: [docs/privacy-policy.md](docs/privacy-policy.md).

## Project structure

```
drone_app/       Flutter app (Android, web); protocol core in lib/core/, Kotlin platform channels
drone_py/        Python drone for laptops and Raspberry Pi; virtual clusters for testing
drone_esp32/     Arduino lite drone for ESP32
missions/        mission definitions (YAML)
config/          shared scoring weights
tests/           cross-language protocol and election test vectors
tools/           fleet control, failover and soak tests, calibration, release packaging
store/           Google Play listing, permissions, graphics and screenshots
docs/            privacy policy, logo
```

## Limitations and known issues

- **Shared horde key:** a compromised member can sign messages until it is removed. Per-device keys are on the roadmap.
- **Signed, not encrypted:** traffic on the local network is authenticated but not encrypted. The dashboard feed is read-only and unsigned (browsers lack WebCrypto on plain-HTTP LAN pages); it exposes horde state but never images or keys.
- **Invite QR:** anyone who sees it can join the horde.
- **Bluetooth SOS** adverts are unauthenticated by design and are shown as unverified until a rescuer makes contact. Distances are reported as signal bands, never metres.
- **Seek:** a match is a lead for a person to check, not an identification. The threshold has not been calibrated on a large set of faces. A leader failover loses the face code.
- **Fall check** is a heuristic, not a medical device, and runs only while the app is open.
- **Platform:** Android 7.0+; iPhone only through the web build in Safari; one Wi-Fi network per horde.
- **Known issue:** a pinned leader that is relaunched can win the election before it has received the current state, which ends the running mission. Workaround: start the mission again.
- **Experimental and off by default:** reading goals with an on-device language model (it understood 8 of 16 test goals, worse than the built-in rules), the Watch mission, and the barometer floor estimate.
- **Not yet verified on hardware:** the iPhone Safari Console end to end, SMS delivery from a SIM phone, several rescuers fused on one SOS, the fall drop test, ESP32 and Raspberry Pi boards, outdoor GPS placement.

## Roadmap

- Native iOS app
- Per-device keys and encrypted links
- SOS fallback for phones that cannot advertise over Bluetooth, and an HTTP uplink for SOS
- Multi-hop hordes across networks (Wi-Fi Direct, Nearby Connections)
- Watch mission on real ESP32 hardware
- Calibrated detection and face-match thresholds

## Acknowledgements

| Component | Licence |
|---|---|
| EfficientDet-Lite0 (TensorFlow Lite) | Apache-2.0 |
| MobileFaceNet (Qualcomm AI Hub export) | Apache-2.0 |
| ML Kit Face Detection | ML Kit terms |
| Flutter packages, shadcn_ui, Lucide icons, Geist fonts | see notices |

Models are downloaded at build time and are not stored in this repository. Full third-party licences: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Developed with AI-assisted tooling (Claude Code). Architecture, design decisions, testing and hardware validation by Manuel Siju.

## License

Copyright © 2026 Manuel Siju. Released under the [MIT License](LICENSE).
