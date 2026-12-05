# HordeOS — development notes (design brief and decisions)

> *Many devices. One mind.*
> Solo entry for SpectoV National Hackathon 2026, App Development track, challenge **SNH-AD-04 DeviceMesh: Phones That Cooperatively Become One Computer**.
> Deadline: **6 Dec 2026**. Deliverables: GitHub repo, PPT, demo video. Every feature shown must actually run.

## 1. What we are building

HordeOS lets nearby devices (Android phones, a laptop, a Raspberry Pi, an ESP32, a browser) form a temporary, self-organizing computer over local Wi-Fi with **no internet**. Every device runs a **drone**. Drones discover each other, publish what they can do (camera, mic, compute, battery, internet), elect a **leader**, and the leader splits a mission into tasks and leases each task to the best drone. When a drone dies, leaves, overheats or runs low on battery, its work moves elsewhere automatically. Every message is signed; every owner chooses what their device lends.

The challenge requires, and the demo must show: multi-device discovery, capability exchange, workload distribution, distributed execution, device failure handling, workload migration, result aggregation, security controls, latency handling, intermittent connectivity, privacy.

### Missions (scenarios running on the same engine)

Mission names in code and UI are **Sweep, Beacon, Seek, Watch** (priority order). No event or place names (festivals, disasters) appear anywhere in the UI; they may appear only in pitch material.

1. **Sweep (main) — find people:** offline search team. Volunteers' phones (each owner consents) act as Eyes/Ears/Relay/Gateway; the Brain runs person detection; findings with snapshots reach the Commander.
2. **Beacon (second) — SOS without a horde:** a person in trouble taps **SOS** on the Join screen, without joining anything. The phone becomes a BLE beacon. Rescuer drones scan for it, the leader fuses signal readings into "closest rescuer + rough zone", a signal finder guides the rescuer in, and on contact the full SOS (message, last GPS fix with its age, name) is exchanged and relayed store-and-forward through the horde to a Gateway (SMS / optional HTTP). Details in §7a.
3. **Seek (third) — find a face:** lost-person search in a crowd. Commander enrols a photo → Brain converts to a face embedding and deletes the photo → only the embedding goes to Eyes phones → each phone matches faces from its own camera locally → only a possible match (crop, confidence, location, time) leaves the phone → a human confirms. Bystander faces are never stored, sent or logged. Mission auto-expires after 2 h and wipes embeddings.
4. **Watch (stretch):** guard with old phones left unattended + ESP32 water sensor/siren.

## 2. Hard rules

- **PHONE-FIRST.** The challenge is "multiple nearby smartphones" in a mobile app track. Every core capability (discovery, election, roles, failover, detection, Beacon SOS, Seek search, findings, dashboard) must run on phones alone. Laptop, Pi and ESP32 are optional extras and must never be required for any core feature. Every milestone's acceptance test must pass with phones only.
- **Dashboard lives on a phone.** It is always served by a phone drone and viewed in a phone browser (leader phone or iPhone Safari), so it must be readable on a portrait phone screen. Never build a laptop-only dashboard.
- **Extras last.** Pi drone, ESP32 lite drone and the MCP bridge are bonus features under "Open protocol: any device can join". Build them only after M3's phone features pass. If time runs short, cut them first, in this order: MCP bridge, ESP32, Pi.
- **iOS = Flutter web.** The iPhone joins via the Flutter web build of the same codebase. Never claim a native iOS app; the README lists native iOS on the roadmap (needs a Mac to build).
- **Working software over features.** End every milestone with something that runs on real phones. Never stub a feature and present it as done. If something is not built, say so in the README "Roadmap" section.
- **Never block on the laptop.** Phones must run HordeOS alone. The laptop is only an optional drone (LLM planner, MCP bridge) and a dev/test tool.
- **The mesh must never depend on the LLM.** LLM plans are validated against a JSON schema and the tools actually present; invalid → fall back to mission-pack rules.
- **No wall-clock dependence** for security or leases (phone clocks differ). Use per-sender counters and leader-local timers.
- **Privacy defaults:** consent toggles default OFF for a new device; frames live in memory only; audio never leaves the Ears drone.
- Keep code readable for a solo developer who is strong in Python/Java, OK in Dart, weak in JavaScript. Comment the non-obvious parts. Prefer small files.
- Commit after each working step with clear messages. Do not commit secrets or the mesh key.
- Before writing large amounts of code for a step, state a short plan; after writing, run analyzers/tests and fix errors before moving on.

## 3. Devices available

| Device | Notes | Typical role |
|---|---|---|
| Galaxy A73 (8 GB, Snapdragon) | strongest phone | Leader + Brain |
| Galaxy J7 Max | mid/old | Eyes |
| Galaxy J7 Prime (3 GB) | old Android | Ears / Relay |
| Oppo A11k (2 GB) | very weak, old Android | Eyes / Relay, light tools only |
| iPhone 8 | no Mac available → **Flutter web build in Safari** only | Commander |
| Raspberry Pi Zero 2 W + camera | Python drone | Sentinel camera |
| ESP32 | Arduino "lite" drone | water sensor + siren |
| Linux laptop | optional drone + dev machine | LLM planner, MCP bridge |
| Galaxy M52 | **personal phone — do not use** | — |

Android `minSdk 21`. Test on the oldest phones early; features needing newer APIs must degrade gracefully. *(Superseded: see Decision D1 — minSdk 24.)*

## 4. Architecture

- **One protocol, three runtimes:**
  - `drone_app/` — Flutter (Android, Linux desktop, web). Web build = browser client: **cannot use `dart:io`, UDP or host a server**; it connects as a WebSocket client to any drone from the join QR and fails over to other known peers. Use conditional imports so `lib/core/` protocol logic is pure Dart and transport is platform-specific.
  - `drone_py/` — Python 3.11 asyncio drone (Pi, laptop). Also hosts the optional LLM planner (Ollama) and MCP bridge. Must also support `--virtual N` to spawn N simulated drones on one machine for testing election/migration without phones.
  - `drone_esp32/` — Arduino C++ lite drone: beacon, heartbeat, tools only; never leader-eligible.
- **Network:** local Wi-Fi (router or a plugged-in gateway phone's hotspot), internet off.
- **Discovery:** signed UDP broadcast beacon on **port 7701** every 1 s. Android must hold a `WifiManager.MulticastLock` (Kotlin platform channel) or broadcasts are dropped. If no beacons after 5 s, fall back to unicast to peer IPs embedded in the join QR.
- **Control channel:** WebSocket + JSON on **port 7700**, star topology around the elected leader. HTTP on the same port serves the dashboard.
- **Data channel:** direct drone-to-drone WebSocket with binary frames (16-byte header: task id hash, frame number; then JPEG). Heavy data never goes through the leader.
- **State:** in memory only. Leader broadcasts full state (term, roles, task table, version) every 1 s; every drone keeps the latest copy so a new leader resumes without loss. Event log = ring buffer, exportable to CSV.

## 5. Protocol (v1)

Envelope for every message (JSON; frames use the binary header but the session is authenticated the same way):

```json
{"v":1,"mesh":"<8-char hash of mesh key>","from":"<drone uuid>","seq":1842,"type":"heartbeat","term":4,"body":{},"sig":"<hex HMAC-SHA256>"}
```

- `sig` = HMAC-SHA256(mesh key, canonical JSON of the envelope without `sig`). Canonical = sorted keys, no whitespace — identical in Dart, Python and C++.
- Drop messages with wrong `mesh`, bad `sig`, `seq` ≤ last seen from that sender, `term` < current term, or incompatible `v`. Count and log every drop as a security event.
- Drone UUID generated on first launch and persisted. Duplicate UUID seen from two IPs → the newer process regenerates its ID.
- Limits: JSON ≤ 64 KB, frame ≤ 200 KB. Oversize → reject, never queue.

Message types: `beacon`, `hello`, `welcome`, `heartbeat`, `state`, `mission` (start/stop, from the Commander), `task.assign`, `task.ack`, `task.result`, `task.fail`, `frame`, `alert`, `consent`, `leave`, `election`, `revoke`, `ble.reading` (rescuer → leader: smoothed RSSI per SOS beacon), `sos` (full SOS record, store-and-forward), `finding.action` (a human pressed an action button on a Finding).

Note: the UDP `beacon` message (drone discovery) is unrelated to the **Beacon** mission/role (BLE SOS).

Capability manifest (in `hello` and refreshed in heartbeats):

```json
{"id":"...","name":"Galaxy A73","platform":"android","tools":["camera.stream","vision.detect","face.embed","face.match","mic.keywords","gps.locate","msg.relay"],
 "hw":{"ram_gb":8,"cores":8,"camera":true,"mic":true,"gps":true},
 "live":{"battery":82,"charging":true,"thermal":"none","load":0.2,"infer_ms":180,"rtt_ms":12},
 "consent":{"camera":true,"mic":false,"location":true,"compute":true,"internet":false,"share_frames":false,"bluetooth":true,"sms":false},
 "leader_eligible":true}
```

## 6. Scores, election, roles

```
brain  = 0.40*S_speed + 0.25*S_energy + 0.15*S_thermal + 0.10*S_link + 0.10*(1-load)
leader = 0.40*S_energy + 0.30*S_uptime + 0.20*S_link + 0.10*(1-load)
```

- `S_speed` from **measured** inference latency (2 s benchmark at startup, then moving average of real tasks).
- `S_energy` = 1.0 if charging, else battery/100, and 0 below 15 %.
- `S_thermal` from Android `PowerManager.getCurrentThermalStatus` on API 29+, else inferred from rising latency.
- Leader-eligible: not ESP32, not browser, battery > 20 % or charging, protocol current.

Election:
1. 3 missed leader heartbeats (3 s) → raise term, claim if you have the best leader score among known peers.
2. Every drone computes the same expected winner; claims that don't match are ignored. Ties → lower UUID wins.
3. Higher term always wins; a leader seeing a higher term steps down immediately.
4. A healthy leader is replaced only on failure or when beaten by > 0.2 for > 10 s (no flapping).
5. Network partition heal: higher term wins; merge task tables by task id.

Roles (rechecked every 5 s; change only if clearly better for 5 s; every change emits an event with a human-readable reason):
Leader (crown badge, on top of another role), Brain, Eyes, Ears, Gateway, Relay (battery < 25 % or weak), Sentinel (ESP32/Pi/fixed device; a role, not the Watch mission), Commander (the human's device), **Beacon** (a phone in SOS mode; never leader-eligible, usually not in the horde at all). Battery < 10 % → send `leave`, hand off tasks, heartbeat only.

## 7. Tasks

```json
{"id":"t-91","mission":"field-01","tool":"vision.detect","needs":["compute"],"prefers":["charging"],
 "input":{"from":"task:t-90"},"assigned":"<uuid>","attempt":2,"lease_ms":3000,"status":"running","retries":1}
```

- Status: pending → assigned → running → done | failed. Fail after 3 attempts → alert, no infinite loop.
- Leases renewed by heartbeat; expiry → reassign with a **new attempt id**; late results with stale attempt ids are discarded.
- Consent revoked mid-task → cancel immediately, reassign.
- No drone has the needed tool → stays pending with a visible reason.
- Frame pipeline: Eyes captures ≤ 5 fps, resizes to 480 px JPEG q70, skips frames with no motion, sends directly to its assigned Brain. Brain keeps **only the newest frame per camera** (drop, never queue). Multiple Brains → cameras spread across them.
- Models: EfficientDet-Lite0 TFLite (COCO: person, elephant…) via `tflite_flutter`; ML Kit Pose Detection for "person lying still"; ML Kit Face Detection + MobileFaceNet TFLite embeddings (cosine similarity) for the Seek mission; `speech_to_text` + keyword spotting ("help", "save", "rakshikkane") for Ears. Note: ML Kit object detection has **no person class** — do not use it for people.
- Mission packs live in `missions/*.yaml`: tools per role + alert rules, plus the UI contract in §9 (inputs, live surface per role, finding schema, actions). **Planner: mission packs on phones are the default planner.** An LLM planner is optional and turns a goal into the same JSON plan; validate against schema and available tools; fallback to picking a pack. Optional LLMs: Ollama on the laptop (extra), or on-device Gemma on the A73 via `flutter_gemma` (phone-only stretch goal).

## 7a. Beacon mission (BLE SOS)

**SOS device (role Beacon).**
- **SOS** button on the Join screen; works without joining a horde. Shows the Drone screen with role Beacon (LiveSurface `sos`: black, low brightness, battery + "N rescuers hear you").
- Starts an Android **foreground service** (survives the app being swiped away) that stops all other HordeOS work and BLE-advertises (`flutter_ble_peripheral`) a compact payload in service data: `{v+sos flag 1 B, short id 4 B (random per SOS, not the drone UUID), battery 1 B, seq 2 B}` = 8 B, fits legacy 31 B advertising.
- Advertising slows as battery drops: > 50 % `LOW_LATENCY`, 20–50 % `BALANCED`, < 20 % `LOW_POWER` with a duty cycle (10 s on / 20 s off). `seq` bumps on every payload change.
- On startup every drone logs whether it can advertise (`BluetoothAdapter.isMultipleAdvertisementSupported`). If not: the SOS device instead **scans** for rescuer drones (which advertise a HordeOS rescuer service UUID) and, when one is in range and the horde Wi-Fi is known to the phone, joins that Wi-Fi and posts its SOS to the rescuer's `/sos` intake.
- Contact exchange (full SOS): `{id, seq, message, name, battery, fix: {lat, lon, accuracy_m, age_s}}`. `age_s` is computed on the SOS device from the fix's elapsed-realtime timestamp (no wall clock). Transport: a GATT characteristic on the SOS device that the rescuer reads (and writes an ack to); if the plugin lacks a GATT server, a small native `BluetoothGattServer` on the system channel.

**Rescuer drones (Beacon mission active).**
- One **continuous** BLE scan (`flutter_blue_plus`) with a service-UUID filter (Android throttles > 5 scan starts per 30 s and returns nothing for unfiltered scans with the screen off). RSSI smoothed (EMA) per beacon id; `ble.reading` to the leader at ≤ 1 Hz.
- Leader fuses readings: closest rescuer = highest smoothed RSSI; rough zone = RSSI band (near / close / far) per rescuer, and a weighted centroid of rescuer GPS fixes when available. Never claim metres we haven't measured.
- LiveSurface `signal_finder`: cold → hot meter from the rescuer's own smoothed RSSI.

**SOS relay.**
- Every drone keeps SOS records in memory, includes them in `state`, and forwards them on reconnect (store-and-forward); merge by `id`, keep the highest `seq`; duplicates via several paths are dropped by `(id, seq)`.
- Gateway role delivers: SMS to a configured number (`SmsManager` in the **demo** build flavor; pre-filled SMS intent in the **store** flavor, because Play policy restricts SEND_SMS), and POSTs to an optional HTTP endpoint when internet is available. Needs consent `sms` / `internet` (default OFF). Never required for the mission to work inside the horde.
- Finding for SOS: who, battery, signal strength, which phones hear it, last location + its age; actions **Guide me** (opens the signal finder on that rescuer) / **Mark found**. The SOS goes out via the Gateway automatically; no button needed.
- Security: BLE adverts and the `/sos` intake are unauthenticated by design (anyone in trouble must be able to call for help). They are size- and rate-limited, shown as "unverified" until a rescuer makes contact, and everything inside the horde is re-signed as a normal `sos` message. Spoofed SOS adverts are a stated limit.

## 8. Security

- Pairing: first drone creates a horde and a random 256-bit key; any member shows a join QR (mesh id, key, peer IPs). ESP32/Pi get the key via serial/config file.
- HMAC on every message, per-sender `seq`, expected-winner check for leader claims, `revoke` = remove drone + rotate key.
- `tools/rogue_sender.py` sends forged/replayed alerts for the demo; the dashboard must show them rejected.
- Stated limit (put in README): shared key means a compromised member can sign until revoked; per-device keys are roadmap.

## 9. UI/UX (designed for a filmed demo)

**Architecture (revised 2 Dec): 3 screens, 3 overlays, missions are data.** No mission-specific screens anywhere. Adding a mission must need only a `missions/*.yaml` file (plus a tool implementation if it needs new AI).

### Screens (exactly three)

| Screen | What it is |
|---|---|
| **Join** | Create a horde or join one (QR scan / paste code), device name, and the **SOS** button (Beacon mission, no horde needed). |
| **Drone** | What every device shows: StatusBar, RoleCard (role name, reason, crown if leader), LiveSurface for its role in the active mission, LendingPills, one-tap "Leave horde". |
| **Console** | One responsive screen. Phone width: coordinator view (MissionTiles → Mission launcher, Findings feed, compact mesh of PhoneNodes, MetricTiles). Wide (≥ 900 px): dashboard layout (force graph 60 % left; plan, EventRows, MetricTiles right; 2-minute timeline bottom). |

### Overlays (exactly three)

| Overlay | What it is |
|---|---|
| **Consent sheet** | Bottom sheet: one toggle per capability (camera, mic, location, compute, internet, share frames), all OFF by default. |
| **Mission launcher sheet** | Pick a MissionTile, fill the mission's `inputs` with the generic form fields, launch. |
| **Finding** | A FindingCard in the Console feed; a high-priority finding takes over the full screen. Renders the mission's `finding` schema and `actions` buttons. |

### Missions are data

Each `missions/*.yaml` declares, and the UI renders generically:

```yaml
id: seek
title: Seek
subtitle: Find one person by face
expires_after_min: 120      # fixed; embeddings wiped on expiry
inputs:                      # generic form fields in the Mission launcher
  - {key: photo, type: photo, label: "Photo of the missing person", required: true}
  - {key: name, type: text, label: "Name"}
roles:                       # tools per role + what that role's Drone screen shows
  brain: {tools: [face.embed], live_surface: none}
  eyes:  {tools: [camera.stream, face.match], live_surface: face_boxes}
  ears:  {tools: [], live_surface: none}
finding:                     # what a Finding shows
  label: "Possible match"
  evidence_image: true       # crop from the source camera
  reference_image: true      # optional: the enrolled photo (or omitted)
  fields: [confidence, source, place, time]
actions:                     # buttons on the Finding, sent back as events
  - {id: confirm, label: "Confirm", style: primary}
  - {id: reject, label: "Not them", style: secondary}
```

- `live_surface` values: `camera_boxes`, `face_boxes`, `sound_level`, `signal_finder`, `sos`, `outbox` (Gateway: messages sent / waiting to get out), `none`. Unknown values fall back to `none`.
- A role entry may set `label` and `hue` to rename it on the RoleCard for this mission (Beacon rescuers show **Finder** in Beacon orange); the role itself is unchanged.
- Input `type` values: `photo`, `text`, `number`.
- `roles.default` applies to every role the file doesn't list (e.g. "every other drone is a rescuer").
- `rules` turn tool results into Findings: `{on: <tool>, match: {...}, min_confidence, min_seconds, min_value, label, priority}`; `$key` refers to a launcher input. `priority: high` → full-screen Finding takeover, otherwise a card in the feed.
- Mission names in the UI come from `title` / `subtitle` only. `goal` is the one-line plan summary; `keywords` feed the Console goal bar ("Describe a goal…" → the mission-pack planner picks the mission whose keywords match, then the launcher opens for confirmation; an optional LLM planner may do the same, never required). Optional: `privacy` (text under the launcher inputs), `expires_after_min`, `finding.note` (shown on the Finding, e.g. Seek: "A match is a lead for a person to check, not an identification.").
- Finding fields come from one vocabulary the FindingCard knows how to render: `confidence`, `source` (drone), `place`, `time` (leader-local), `who`, `battery`, `signal`, `heard_by`, `location_age`; plus `label`, evidence image and optional reference image.
- Common action sets: Acknowledge / Dismiss (Sweep), Confirm / Not them (Seek), Guide me / Mark found (Beacon), Sound siren / Dismiss (Watch).

### Reusable widgets (`lib/ui/widgets/`)

StatusBar, RoleCard, LiveSurface, LendingPill, PhoneNode, FindingCard, EventRow, MetricTile, MissionTile, generic form fields (PhotoField, TextField, NumberField), ReasonToast. Screens only compose these.

### Look and feel (binding spec: `docs/DESIGN.md`, from the UI/UX prototype v1.2)

- Flutter UI uses **shadcn_ui** (+ Lucide icons, bundled Geist fonts) and **flutter_animate**; no runtime font or icon downloads.

- Monochrome zinc dark base (shadcn) + one hue per role — Leader yellow `#FACC15` (crown badge), Brain violet `#A78BFA`, Eyes cyan `#22D3EE`, Ears pink `#F472B6`, Gateway green `#34D399`, Relay slate `#94A3B8`, Sentinel blue `#60A5FA`, Commander white, Beacon orange `#FB923C`. Alert red `#EF4444` is reserved for alerts. Every role always shows icon + name, never colour alone.
- Role name 42, key numbers 32 (tabular mono), body ≥ 16, metadata ≥ 14; nothing under 14 on phones.
- Role change: 420 ms colour flood on the RoleCard (≤ 600 ms) + haptic + ReasonToast with the reason ("You are now Relay: battery 14 %"). Relay is dimmed and never animates. Continuous motion only on the wide Console map. Reduced-motion setting → no motion.
- Persistent LendingPill while a capability is lent ("Camera lent to Brain (A73)"); tap to stop. "Leave horde" always one tap away.
- **HTML dashboard** (`drone_app/assets/dashboard/index.html`, single file, vanilla JS, no build step) is still served by every drone at `http://<any drone>:7700` for any browser without the app. It mirrors the Console's wide layout and the same vocabulary (PhoneNode, EventRow, MetricTile, FindingCard). Primary host = a phone drone, primary viewer = a phone browser, so portrait-first: graph on top, panels stacked below. Metric tiles: drones online, detection fps, last failover ms, findings, rejected messages. Auto-reconnects to another drone within 2 s if its server dies. Never shows the join code or QR (the feed is unauthenticated, D8).
- Wake lock on during missions. Onboarding to working role < 15 s.

## 10. Repo layout

```
hordeos/
  DEVELOPMENT_NOTES.md
  README.md              problem, demo GIF, architecture diagram, quick start, metrics, roadmap, limits
  docs/                  protocol.md, architecture.md, security.md, edge-cases.md, DESIGN.md, privacy-policy.md
  drone_app/
    lib/core/            envelope.dart, crypto.dart, discovery/, election.dart, state.dart, scheduler.dart, roles.dart
    lib/tools/           camera, vision, pose, face, mic, gps, relay, uplink, ble (advertise/scan/gatt), sms
    lib/ui/              theme.dart, screens/ (join, drone, console only), overlays/ (consent, mission_launcher, finding), widgets/
    android/.../MulticastLockPlugin.kt
    assets/dashboard/index.html
    assets/models/       *.tflite (document download in README; don't commit if > 20 MB)
  drone_py/              hordeos_drone/ (protocol, election, scheduler), planner_llm.py, mcp_bridge.py, cli --virtual N
  drone_esp32/           hordeos_lite.ino
  missions/              sweep.yaml, beacon.yaml, seek.yaml, watch.yaml (the only place a mission is defined; schema in §9)
  tools/                 rogue_sender.py, metrics_export.py
  tests/                 shared protocol test vectors (same envelope → same signature in Dart, Python, C++)
  store/                 Play Store kit (M4): AAB/APK, icon, screenshots, descriptions, permissions table
```

Android manifest needs: INTERNET, ACCESS_NETWORK_STATE, ACCESS_WIFI_STATE, CHANGE_WIFI_MULTICAST_STATE, WAKE_LOCK, CAMERA, RECORD_AUDIO, ACCESS_FINE_LOCATION, VIBRATE; `android:usesCleartextTraffic="true"` (plain ws:// on LAN).
Beacon mission adds: BLUETOOTH + BLUETOOTH_ADMIN (`maxSdkVersion 30`), BLUETOOTH_SCAN, BLUETOOTH_ADVERTISE, BLUETOOTH_CONNECT (API 31+), FOREGROUND_SERVICE + FOREGROUND_SERVICE_CONNECTED_DEVICE (API 34+), POST_NOTIFICATIONS (API 33+, for the foreground-service notification); SEND_SMS **only in the `demo` flavor**.

Build flavors: `demo` (sideloaded for the hackathon; Gateway sends SMS directly) and `store` (Play Store; no SEND_SMS, Gateway opens a pre-filled SMS for the owner to send).

## 11. Milestones and acceptance tests

**M1 — Drones find each other (Dec 2 night)**
- Envelope + canonical JSON + HMAC in Dart and Python with shared test vectors passing in both.
- Beacon, multicast lock, peer table, heartbeat, self-profile + benchmark stub, election with terms.
- Minimal Flutter UI: create/join (key typed or QR later), status bar, peer list with scores and roles.
- Dashboard served from a phone showing drones + leader + event log.
- Python drone with `--virtual 3`.
- ✅ A73 + Oppo (phones only, no laptop) see each other; dashboard served by a phone opens in a phone browser; kill the leader app → new leader within ~3 s, logged with reason. Laptop Python drone also joins (extra); `--virtual 5` election converges to one leader (dev test tool).

**M2 — First mission end to end (Dec 3)**
- Task table, leases, attempt ids, roles; Drone screen (RoleCard + LiveSurface), Consent sheet, Console + Mission launcher + Finding, join QR; mission YAML loader + generic renderer.
- **Sweep** mission (`missions/sweep.yaml`): Eyes camera → Brain EfficientDet person detection → Finding with snapshot on the Commander's Console (Flutter web build in iPhone Safari).
- Mission-pack planner on phones (default planner).
- ✅ Person in front of the Oppo camera → Finding on iPhone in < 2 s, with no laptop on the network.

**M3 — Resilience, security, Beacon, Seek (Dec 4)**
- Migration on crash and on graceful leave; battery/thermal-driven role changes; rogue sender rejected; revoke.
- **Beacon** mission (§7a, `missions/beacon.yaml`): SOS button + foreground service + BLE advertising (or scan fallback), rescuer scan + leader fusion + signal finder, contact exchange, store-and-forward relay, Gateway SMS/HTTP, SOS Finding.
- **Seek** mission (`missions/seek.yaml` only, no new screens): enrol photo input, embed, distributed match, human confirm via Finding actions, expiry wipe.
- ✅ Every row of docs/edge-cases.md tested on phones only and marked pass/fail.
- **Then bonus, "Open protocol: any device can join"** (only after the phone features above pass; cut in this order if short of time: MCP bridge first, then ESP32, then Pi): Pi Python drone; ESP32 lite drone; optional LLM planner (Ollama on laptop, or on-device Gemma on the A73 via `flutter_gemma`) with schema validation; MCP bridge exposing mesh tools.

**M4 — Polish, metrics, store-ready kit (Dec 5)**
- Animations, metric tiles, timeline; CSV export: fps vs number of Brains, failover ms, join time, battery per role, rejected messages.
- README with architecture diagram, GIF, quick start, honest roadmap and limits (native iOS on roadmap: needs a Mac). Signed release APK.
- **Store-ready kit in `/store`:** signed release AAB + APK; adaptive app icon; 4–6 phone screenshots; short and full Play Store description; privacy policy page (`docs/privacy-policy.md`, also served by the app); permissions table explaining each permission and why it is needed.

## 12. Things to avoid

- Wi-Fi Direct / Nearby Connections before M4 (stretch only).
- Any cloud service or internet dependency at runtime.
- Queuing frames; storing frames or bystander faces; logging raw audio.
- Big frameworks for the dashboard (no React build step).
- Claiming accuracy or scale in docs that we haven't measured.

---

## 13. Decisions (made during implementation; these refine the brief above)

- **D1 — minSdk 24.** Flutter 3.41 cannot target API < 24. All test phones run Android ≥ 7.0.
- **D2 — Integers only in signed JSON.** No floats anywhere in envelopes (`load` → `load_pct` 0–100, scores are 0–1000 ints). Dart-web prints `1.0` as `1`, Python as `1.0`, so floats would break cross-language canonical JSON. Ints must fit ±(2^53−1).
- **D3 — Canonical form** = Python `json.dumps(obj, sort_keys=True, separators=(',',':'), ensure_ascii=True)`. Dart/C++ have small hand-written encoders matching it byte for byte (`\uXXXX` lowercase escapes for non-ASCII and control chars). Object keys must be ASCII.
- **D4 — Wire form** = canonical bytes of the envelope without `sig`, with `,"sig":"<64 lowercase hex>"` inserted before the final `}`. Receivers verify the HMAC over the raw bytes with that suffix stripped (no re-canonicalization on receive). The signed content is still exactly "canonical JSON of the envelope without sig".
- **D5 — Replay window.** Per-sender 64-wide sliding window (IPsec style) instead of strict `seq > last`, because one counter covers UDP beacons and WebSocket messages, which can reorder across channels.
- **D6 — `seq = boot_count × 2^32 + n`.** `boot_count` is persisted and bumped every start so a restarted drone is not mistaken for a replay. Use multiplication, never `<<` (dart2js shifts truncate to 32 bits).
- **D7 — Term check exemptions.** `beacon` and `hello` skip the `term < current` drop; they are how new or stale drones learn the current term.
- **D8 — Dashboard `/view` feed** is unsigned and read-only. Browsers lack `crypto.subtle` on plain-http LAN origins. It shows mesh state only; snapshots (M2+) will require the key. Listed as a limit in the README.
- **D9 — Python stack:** aiohttp (HTTP + WebSocket server/client on one port) + psutil, in `drone_py/.venv`. Code stays Python 3.11-compatible for the Pi.
- **D10 — Beacons are broadcast *and* unicast.** Every beacon also goes by unicast to the join-string seeds and to every peer in the table (not only after 5 s of silence). Measured: the Oppo A11k (ColorOS, Android 9) drops all incoming UDP broadcast even with a MulticastLock, but receives unicast. A drone that hears a broadcast-deaf phone therefore answers it directly. Receivers drop the byte-identical copies (2 s dedupe).
- **D11 — Stability in the leader score.** `leader = 0.35*S_energy + 0.25*S_uptime + 0.20*S_link + 0.10*(1-load) + 0.10*S_stable`, `S_stable` = 500 if `live.still` (no movement for 60 s, low-rate accelerometer; laptop/Pi report still) + 500 if charging. A phone in a pocket makes a worse leader than one lying on a table on a charger. Python, Dart and the shared election vectors agree.
- **D12 — Low-battery leader fallback.** If no known drone is leader-eligible *only because of battery* (all ≤ 20 % and not charging), the best platform-ok drone leads anyway (`can_lead`). Otherwise a horde of tired phones would have no leader at all. Relay (< 25 %, out at 30 % or charging) is a leader decision shared in `state.relays`.
- **D13 — Private mission inputs never enter `state`.** `state` and the unsigned `/view` feed reach everyone, so a `photo` input (Seek) stays in the leader's memory and is handed out only in the direct, signed `task.assign` (`secret`) to the drone whose tool needs it (`face.embed` gets the photo, `face.match` the face code + threshold). The photo is deleted once the code exists; all secrets are wiped on stop/expiry. Expiry deadline travels as `expires_in_s`. Limit: a new leader after failover has no secrets (re-launch Seek).
- **D14 — Mesh id before HMAC; other hordes are not attacks.** Receivers read `"mesh":"…"` from the raw wire (last occurrence; sorted keys) right after the format check. Another horde's mesh → dropped silently, counted only as "N other hordes nearby" (30 s window), one log line per new horde. A mesh id our own horde used before a key rotation → security drop `oldkey`. Limit: forgeries with a made-up mesh id are ignored instead of counted (never accepted). `rogue_sender.py` uses each target's own mesh id.
- **D15 — Predictive handoff.** Each drone predicts its own `tte_s` (whole-percent drop intervals, EMA; capped by time since the last drop) and `ttt_s` (battery-temperature trend to 45 °C; thermal status ≥ severe = 0). Below `HANDOFF_S` (default 120) it sets `live.draining` (+ `drain_why`): not leader-eligible (Python + Dart + election vectors), leader makes it Relay and moves its tasks at once; downtime = new holder's first ack/result − old holder's last heartbeat/result for that task (≥ 0). A draining leader moves its own tasks, waits ≤ 8 s for them to run elsewhere, then sends `leave`. Debug trigger: long-press the battery on the Drone screen (simulated, ignores the charger, logged as simulated).
- **D16 — A person behind the leader.** `live.attended` = screen touched within 600 s and the app on screen. It adds 300 to the leader score (more than the 200 preempt margin), so a phone someone is holding wins over an idle one; it is a preference, never a requirement (an unattended horde still elects). Python, Dart and the election vectors agree. The fall check's "no movement" question is skipped while the phone charges or runs tasks for the horde (it used to fire on phones lying on a charger and pull them out of the horde).
- **D17 — Test hooks.** `POST /api/dev/{status,leave,drain,mission,touch}` exist only in the `demo` build and answer only requests from 127.0.0.1 (i.e. `adb forward` from the laptop, never the Wi-Fi). `make torture` uses them for the phone leader-switching test. The store build has no hooks.
- **D18 — Link health (bug bash, 4 Dec).** (a) The leader gives tasks only to drones with a live control connection; a follower that hears the leader's beacons but fails 3 connects shows a red banner with the fix (Wi-Fi off/on, or a phone hotspot); `/api/state.linked`. Cause seen: the Oppo ignores broadcast ARP requests, so once a peer's ARP entry for it expires TCP dies while UDP broadcast still works. (b) The UDP socket is re-bound after a Wi-Fi drop (it used to close for good). (c) A closed control link to the leader starts the election after 1.5 s unless the leader is heard again (crash failover); failover is still measured from the last real contact. (d) `stop()` cancels timers before the goodbye, and receivers drop anything a drone sent before its `leave` (seq lower than the leave's), so a reordered beacon can't revive a leader that left.
- **D19 — Hidden missions.** `hidden: true` in a mission file keeps it out of the launcher and the goal bar (Watch: needs the ESP32 sensor, not tested end to end). Per-phone roles (`default`, Eyes) close a departed phone's spare pending task; one stays, with its reason, only when nobody holds the role.
- **D20 — Leader floor + filming profile.** Leader-eligible also needs `live.ram_gb` ≥ 3 (unknown RAM not held against it) and `live.thermal` below `moderate`; the `can_lead` fallback still crowns the best platform-ok drone when nobody qualifies (Python, Dart, election vectors agree). `make demo-reset` applies the DEMO profile: A73 lends compute (Brain) and has `live.pinned` (+2000 leader score), J7 Max lends camera (Eyes, back camera), J7 Prime SMS/internet (Gateway), Oppo stays out of the horde on the Join screen as the SOS phone, iPhone opens the web Console. Every demo phone has `noPreempt`: no take-over from a healthy leader; leadership still moves on kill, leave or predictive handoff. Provision keys `profile`, `pin_leader`; stored until the phone leaves the horde.
- **D21 — Self-healing link, cool cameras.** (a) After 3 failed connects to a leader whose beacons arrive, Android ≤ 9 phones (Oppo) turn Wi-Fi off/on themselves (`CHANGE_WIFI_STATE`; retried every 30 failures); Android 10+ can't, so the D18 banner stays. (b) Camera work (`camera.stream`, `face.match`) leaves a phone whose battery is > 40 °C while a cooler phone lends its camera; it may come back below 38 °C (hysteresis). A lone hot camera keeps working. (c) `tools/web_check.py` (`make web-check`) drives the web Console build in headless Chrome via the leader's invite link (demo hook `invite`, localhost only) and checks that a Finding action pressed there is recorded by the leader.
- **D22 — Scoring from `config/scoring.yaml`** (supersedes the D11 formula and D16's bonus). `leader = 0.35·energy + 0.25·spec + 0.15·thermal + 0.15·link + 0.10·idle`; spec = mean of RAM (8 GB full), cores (8 full) and measured speed; thermal = worse of Android thermal status and battery temperature (35 °C full → 45 °C zero); idle = not in someone's hand: 500 if still + 500 if screen off. Brain = 0.40·speed + 0.25·energy + 0.15·thermal + 0.10·link + 0.10·(1−load). Hysteresis 10 s, preempt margin 200, pin bonus 2000 also in the file. Weights in whole percent, integer maths; Dart defaults equal the file (test), Python reads it with a tiny parser (no pyyaml). `live.attended` is still reported but no longer scored. Election reasons list every part ("leader score 812: energy 1000 (charging), spec 875, …").
- **D23 — Horde radar.** While a phone lends `location`, it puts `live.geo` = `{lat_e7, lon_e7, acc_m, age_s}` (ints; age from elapsed-realtime) and `live.hdg` (compass, circular low-pass) in its beacons/heartbeats at 1 Hz. Every phone shows one head-up disc that is both compass and radar (owner design, 5 Dec): you are the middle dot; the inner circle holds close phones (GPS ≤ 30 m when both fixes are good, else a "very close"/"nearby" Bluetooth signal, else poor GPS fixes that are still clearly apart) as dots; farther phones sit on the outer rim as arrows pointing their way. Direction: good GPS, else the slow-turn Bluetooth direction (`DirectionSweep`), else a rough GPS bearing; a close phone with no direction yet still gets a dot (spread around the circle, tap says "direction unknown") so it is never missing. No metres without good GPS. Open Findings with a sighting are drawn on every phone. The dashboard Horde map uses the same fields.
- **D24 — Fewer message types than §5.** Beacon readings and SOS records travel as normal signed `task.result`s of the `ble.scan` and `sms.send` tools (the leader fuses them into one Finding per SOS, deduped by `(id, seq)`); consent travels in the manifest (`hello`, heartbeats), not a `consent` message; data-channel frames use the binary header, with a signed `frame` envelope only to open the session. So `ble.reading`, `sos` and `consent` are not separate types. Fixes are ints (`lat_e6`/`lon_e6` in the GATT record, D2). docs/protocol.md is the wire reference.
- **D25 — Remote AI goal reading (experimental, off).** A phone holding a model file loads it at start (CPU only: the GPU back end crashed the A73 natively with Qwen2.5-0.5B) and runs one test goal; under 8 s it offers tool `ai.goal`. The goal bar uses its own model if it offers `ai.goal`, else sends signed `ask` messages through the leader to the linked `ai.goal` phone with the best brain score (reason shown: "Understanding your goal on Galaxy A73…"); 10 s per AI phone, then the next, a departed AI phone's goals move at once, a lost leader link → rules at once. The model returns only `{mission, outside}`; the feasibility planner is unchanged. No AI phone → one line "No phone in this horde can run the AI model yet. Planned with built-in rules."; phones without the model show nothing about it. Off by default (`AI_GOAL`): measured 5 Dec the routing works (Oppo → A73 median 2992 ms, max 3494 ms; kill mid-request → rules in 1.1 s) but Qwen2.5-0.5B read only 8/16 goals right, worse than the rules.
