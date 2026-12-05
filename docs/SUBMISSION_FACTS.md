# HordeOS — submission facts (5 Dec 2026)

Source of truth for the deck and the video script. Every number below was measured on the
devices named; anything else says "not measured".

## 1. Changes since the last report

**Changed on 5 Dec, all committed (owner feedback, then my test pass):**

- **Radar, one head-up disc on every phone:**
  - You are the centre dot; other phones are phone icons in their role colour.
  - Close phones sit in the inner circle: GPS ≤ 30 m, or heard over Bluetooth, or not measured yet.
  - Far phones are arrows on the outer rim (GPS > 30 m).
  - Indoors the icon slides in and out with the live Bluetooth signal. Indoor *direction* is only known after one slow turn of the phone.
  - The disc fits small screens (Oppo).
  - A phone whose camera or mic raised an open Finding gets a red ring on every radar.
- **Horde message:** the Console's message icon opens "Message the horde". Every other phone gets a pop-up "Message from …", it is logged in Events, and each phone may send at most one message every 3 s.
- **High-priority Findings** (call for help, SOS, a match) now open full screen on every phone and every screen. Before, they only did so on the Console.
- **Finding place text** is short ("E of Oppo A11k", "next to A73 · North gate"). Microphone Findings say "Heard by …".
- **GPS rate:** every 2 s while the phone moves, every 15 s while it lies still (was every 1 s nonstop). Network location every 30 s.
- **Fixed edge cases:**
  - A stale GPS fix or a short Bluetooth gap no longer throws a nearby phone onto the far rim.
  - A message that couldn't reach the leader now says "Not sent".
- **Docs and repo:**
  - Licence, third-party notices, store kit and privacy policy (in the app and at `/privacy`).
  - README for judges, owner guide.
  - Brief moved to `docs/DEVELOPMENT_NOTES.md`.
  - History rewritten: 0 attribution lines; backup branch `backup-before-rewrite`; not pushed.

**Changed today by you (Manuel):** the field tests on the A73 and the Oppo (Sweep person test, horde messages, radar walk-arounds).

## 2. Feature status

| Feature | Status | Evidence |
|---|---|---|
| Self-healing leader | Verified on phones | 20/20 kills, 4 Dec |
| Leader scoring + reasons | Verified on phones | reasons listed in Events ("leader score 845: energy …") |
| Predictive handoff | Verified on phones | torture handoffs 4 Dec; Oppo → laptop 3 Dec |
| Task migration | Verified on phones | Brain crash → first result 4233 ms, 3 Dec |
| Graceful leave | Verified on phones | 16/16 + torture, 4 Dec |
| Multi-horde ignore | Verified on phones | "1 other horde nearby", 0 rejected, 3 Dec |
| QR join | Verified on phones | |
| Self-hosted Wi-Fi (LocalOnlyHotspot) | Built, not hardware-verified | Oppo hosted it; no phone joined yet |
| Consent sheet | Verified on phones | all switches OFF on a new phone |
| Sweep | Verified on phones | 5 Dec: "Person found" 93 %, "E of Oppo A11k", Acknowledge on both phones |
| Seek | Verified on phones (1 camera) | owner's face 79–80 % live on the Oppo; two-phone Seek not re-run after today's changes |
| Beacon: SOS + Finder | Verified on phones | Oppo SOS → A73 rescuer, 3 Dec |
| Beacon: store-and-forward | Verified on phones | SOS held until a Gateway appeared (B-5) |
| Beacon: SMS via Gateway | Built, not hardware-verified | no-SIM path verified; real SMS from the J7 Prime not yet |
| Fall → auto-SOS | Verified on phones (stillness only) | prompt at 300 s on the Oppo; drop test not done |
| Compass Finder arrow | Built, not hardware-verified | compass verified; full turn test not done |
| Compass dial indoor | Cut | merged into the radar (the disc is the compass) |
| Horde radar outdoor (GPS) | Built, not hardware-verified | not yet walked outdoors with two phones |
| Horde radar indoor | Verified on phones | A73 ↔ Oppo, 5 Dec |
| Sighting location: one-camera bearing | Verified on phones | "E of Oppo A11k", 5 Dec |
| Sighting location: two-camera intersection | Built, not hardware-verified | unit tests only |
| Ears: whistle / knock | Verified on phones | Oppo: whistle 96–99 %, knock 85 % |
| Ears: "help" | Built, not hardware-verified | needs an offline speech pack, which the Oppo lacks |
| Barometer floor | Experimental | needs two phones with barometers; the Oppo has none |
| Goal chat | Rules planner shipped and the default; on-device LLM (Qwen2.5-0.5B via flutter_gemma) is an optional switch, off | on the Oppo the model took > 3 s, so it fell back to rules; A73 timing not measured |
| Mission report + Preflight | Verified on phones | Oppo + A73 |
| Rogue-message rejection | Verified on phones | every forged / replayed message counted, 3 Dec |
| Revoke (remove + new key) | Verified on phones | 3 Dec |
| Horde message (new) | Verified on phones | both directions, 5 Dec |
| iPhone Safari Console | Built, not hardware-verified | headless Chrome passes; iPhone 8 not tested yet |
| Dashboard | Verified on phones | Oppo's own browser, 5 Dec |
| ESP32 | Built, not hardware-verified | host test 28/28; never flashed (arduino-cli not installed) |
| Pi camera drone | Built, not hardware-verified | same code with a laptop webcam: 75 frames, 0 dropped |
| Watch | Experimental | hidden from the launcher |

## 3. Final numbers

| Metric | Value | Devices | Date | Command |
|---|---|---|---|---|
| Leader failover (force-stop → new leader) | 20/20 · median 1663 ms · max 2367 ms | A73 + Oppo | 4 Dec | `make failover-test RUNS=20` |
| Leader kill under load | median 1829 ms · max 2352 ms | A73 + Oppo | 4 Dec | `make torture` |
| Graceful leave | median 334 ms · max 660 ms (torture); 16/16, max 810 ms | A73 + Oppo | 4 Dec | `make torture` |
| Predictive handoff | median 17 ms · max 39 ms | A73 + Oppo | 4 Dec | `make torture` |
| Torture total | 39/40; the one failure was fixed afterwards, not re-run | A73 + Oppo | 4 Dec | `make torture` |
| Soak with Sweep | 20 min · 0 crashes · 0 errors · memory 171–196 MB (A73), 134–156 MB (Oppo) · Oppo up to 41 °C | A73 + Oppo | 4 Dec | `make soak` |
| Soak, standby | 30 min · 1 restart (my reinstall) · 37 logged errors, not yet reviewed | Oppo only | 5 Dec | `make soak MINUTES=30` |
| Virtual failover | 3017 ms; 12 drones agree on one leader after a kill | laptop | 5 Dec | `--virtual 5` / 12 |
| Unit tests | Flutter 203 · Python 63 · ESP32 host 28, all pass | laptop | 5 Dec | `make test`, `make esp32-test` |
| Sweep threshold | 60 % (set by hand). Phone calibration not measured. Live: 84–93 % on a person | A73 Brain | 5 Dec | `make sweep-calibrate` (not run) |
| Seek threshold | 60 %. Laptop, public-domain portraits: same person 91–94 %, others −11…39 %. Phones: owner 79–80 %. Bystander range on phones not measured | Oppo | 4–5 Dec | `make seek-calibrate` (not run) |
| Face code time | 887 ms | Oppo | 4 Dec | |
| Detection | 218–325 ms per frame live on the A73 (45 ms startup benchmark); 0.9 checks/s with motion skip; Eyes sent 3.9 fps | A73 + Oppo | 5 Dec | `/api/view` metrics |
| Sweep Finding latency on the iPhone | not measured | | | |
| APK sizes (demo) | arm64 111.8 MB · armeabi-v7a 77.5 MB · x86_64 103.2 MB | | 5 Dec | `make release` |
| AAB (store) | 185.6 MB, all ABIs | | 5 Dec | `make store` |

## 4. Exact on-screen wording

- **Join screen:**
  - "Start a new horde" · "Scan QR to join" · "Have a join code? Paste it" · "Join with this code" · "Host the Wi-Fi on this phone".
  - SOS button → dialog "Send SOS?" · "Cancel" / "Start SOS". On the SOS screen: "Stop SOS".
- **Roles:** Leader (crown), Brain, Eyes, Ears, Gateway, Relay, Sentinel, Commander, Beacon, Standby. In Beacon, rescuers show "Finder".
- **Role card** ("ACTIVE ROLE" + role + reason, e.g. "Waiting for a mission. Leader: A73"). The numbers per role:
  - Brain: "FRAMES/S", "MS/FRAME".
  - Eyes: "FPS SENT", "NO MOTION, SKIPPED". In Seek: "CHECKS/S", "MATCHES SENT".
  - Finder: "SOS HEARD", "STRONGEST" (dBm).
  - Others: "PHONES", "NEW FINDINGS".
  - Tabs "HORDE" / "EVENTS"; buttons "Console", "Leave".
- **Console header:**
  - "Console" + a mission tag ("NO MISSION" / "SWEEP").
  - Status line, e.g. "2 online · ready" / "2 online · Sweep on 2 phones".
  - Buttons: message icon, "Mission" (or red "End" while a mission runs).
  - Goal bar "Describe a goal…" + "Plan". Panels "PREFLIGHT 8 of 9 ready", "FINDINGS", "PHONES IN THE HORDE".
  - Tiles "AI CHECKS/S", "FINDINGS", "BLOCKED MESSAGES".
- **Finding cards:**
  - Sweep: "PERSON FOUND · 93%" · "Seen by Oppo A11k · E of Oppo A11k" · Acknowledge / Dismiss.
  - Seek: "POSSIBLE MATCH · 80%" · "A match is a lead for a person to check, not an identification." · Confirm / Not them.
  - Beacon: "SOS · UNVERIFIED" (or "CONTACT MADE"); fields who, battery, signal, heard by, place, location age, delivered · Guide me / Mark found.
  - Microphone: "Call for help heard" / "Knocking heard" / "Whistle heard" · "Heard by …".
- **Event rows:**
  - "Leader changed: A73" (reason; "Recovery time … ms").
  - "A73 stopped answering" → "Another phone takes over".
  - "<work> moved to <phone>".
  - "Rejected a message" ("Ignored: nothing changed").
  - "SOS … heard by …".
  - "Message from Oppo A11k".
- **Toasts and pop-ups:**
  - "You are now Leader" / "Leader is now A73".
  - "Mission started: Sweep" + goal.
  - "New finding: …" + place.
  - "Message from A73 · <text> · OK".
- **Goal chat replies** (A73, rules planner, 5 Dec):
  - *"someone is trapped after the landslide, tell the control room"* → **"Can do · Beacon"**: "Beacon can do this now (from "trapped", "landslide"): Find phones sending SOS and relay it out." "Finder: A73, Oppo A11k — Bluetooth lent" · "Ears: A73 — Mic lent" · button "Start Beacon". (No Gateway was listed: no SIM phone was lending SMS.)
  - *"find my missing daughter, here is her photo"* → **"Can do · Seek"**: "Seek can do this now (from "missing", "daughter", "photo"): Find one missing person across every camera." "Brain: A73 — fastest at detection (score 898), charging" · "Eyes: Oppo A11k — Camera lent" · "At Start: Photo of the person" · "Start Seek".
  - *"measure the air quality"* → **"Not something HordeOS does"**: "That isn't something this horde can do. HordeOS can find people with cameras (Sweep), locate phones sending SOS (Beacon) or find one person by face (Seek)."

## 5. Demo run sheet (`docs/demo-run-sheet.md`, ≈ 3 min 45 s)

| Beat | Devices | Action | What appears | Fallback |
|---|---|---|---|---|
| 0:00 Intro | all 5, router WAN unplugged | — | "no internet needed" | — |
| 0:15 Join | A73, iPhone | iPhone scans the invite QR | Console, "5 online", crown on A73 | dashboard on any phone |
| 0:40 Consent | Oppo | open Consent sheet | all OFF; camera lent pill | — |
| 0:55 Sweep | iPhone, Oppo, A73 | Start Sweep, person walks in | full-screen "Person found" → Acknowledge | Console on the A73 |
| 1:20 Failover | A73, J7 Max | swipe the leader away | "Leader is now …" (~1.7 s); work moved | `make failover-test` footage |
| 1:50 Attack | laptop, iPhone | `rogue_sender.py` | "Blocked messages" rises | Events row "Rejected a message" |
| 2:05 Rejoin | A73 | relaunch | 5 online again | — |
| 2:20 Beacon | iPhone, J7 Max | Start Beacon | "Finder" roles (orange) | — |
| 2:35 SOS | Oppo, J7 Max | Oppo Leave → SOS; walk the rescuer | "1 rescuer hears you"; Finder cold → hot | the SOS card alone |
| 3:00 SMS | iPhone, J7 Prime | — | SOS card, "Sent out: SMS…"; the SMS arrives | no-SIM card "waiting for a Gateway" |
| 3:20 Close | iPhone | Mark found | "Mark found by iPhone" | — |
| 3:30 Relay (optional) | A73 | battery set to 18 % | "Relay: battery 18 %" | skip |

**Optional beats:** drop test (F-2), compass turn (B-8), Seek (K-5).

**Stale in the run sheet:** it says failover is "~3 s" (it is now ~1.7 s), and it lists "LLM planner" as not built (the goal chat ships, with the rules planner by default). New beats it does not have yet: a horde message, and the radar.

## 6. Tech stack

- **App (`drone_app/pubspec.yaml`):** Flutter (Dart SDK ^3.11.5) with:
  - crypto ^3.0.8, cryptography ^2.9.0
  - web_socket_channel ^3.0.3, shared_preferences ^2.5.6, path_provider ^2.1.6
  - battery_plus ^7.1.2, device_info_plus ^13.3.0, permission_handler ^11.4.0
  - shadcn_ui ^0.59.0 (Lucide icons, Geist fonts), flutter_animate ^4.5.2, cupertino_icons ^1.0.8
  - yaml ^3.1.4
  - camera ^0.12.0+2, image_picker ^1.2.4
  - tflite_flutter ^0.12.1, flutter_gemma 0.16.5
  - qr_flutter ^4.1.0, mobile_scanner ^7.5.0
  - Android native: Kotlin + ML Kit face-detection 16.1.7. minSdk 24.
- **Python drone:** Python 3.11+, aiohttp, psutil. Optional: opencv-python-headless, picamera2. Tests: pytest, pytest-asyncio.
- **ESP32:** Arduino C++ with its own SHA-256 / HMAC / JSON. Needs the Arduino ESP32 core and the Links2004 WebSockets library.
- **Models:**

| Model | Licence | Note |
|---|---|---|
| EfficientDet-Lite0 | Apache-2.0 | |
| MobileFaceNet (Qualcomm AI Hub export) | Apache-2.0 | trained on MS-Celeb-1M, a withdrawn dataset; weights only |
| ML Kit Face Detection | ML Kit terms | |
| COCO labels | CC BY 4.0 | |
| Qwen2.5-0.5B (optional, not bundled) | Apache-2.0 | |
| Gemma 3 1B (optional, not bundled) | Gemma terms | |

## 7. Repo and release

- **Repo URL:** no git remote is set in this clone. Add yours (GitHub user ManuelSiju), then push. History was rewritten, so the first push needs `git push --force-with-lease origin main`; the backup is in branch `backup-before-rewrite`.
- **Release files:** `release/` (demo APKs + SHA256SUMS) and `store/build/` (AAB + store APKs).
  - **Both were built before today's radar and message changes.** Run `make release` and `make store` again before submitting.
- **Evaluator start (README "For evaluators"):** `make try` = laptop only, 3 virtual drones + dashboard + leader kill, verified from a fresh clone (venv 9 s, failover 3010 ms). `make phones` = prebuilt APK → install, grant, launch, no Flutter. `make setup` + `make test` = full toolchain, all tests pass.
- **Which APK:**
  - `hordeos-1.0.0-demo-arm64-v8a.apk`: A73, Oppo, any 64-bit phone.
  - `…-armeabi-v7a.apk`: older 32-bit phones (check the J7s with `make doctor`).
  - `…-store.aab`: Google Play only.
  - iPhone: no install; it opens the Console in Safari.

## 8. Known limits and filming risks

**Limits:**
- Shared horde key until revoke.
- Links are signed, not encrypted.
- Anyone who sees the invite QR can join: never film it as readable.
- Beacon adverts are unauthenticated by design.
- Indoor radar has no direction without a slow turn; it shows signal, never metres.
- A Seek match is a lead, not an identification.
- Fall check is a heuristic and needs the app open.
- The store build cannot send SMS itself.
- The iPhone joins only through Safari.

**Filming risks:**

| Risk | What to do |
|---|---|
| Heat: the Oppo reached 41 °C with its camera on; camera work moves to a cooler phone above 40 °C, if one lends its camera | keep phones out of the sun, chargers off where you can |
| Oppo Wi-Fi: it ignores broadcast and ARP; may show the red "can't reach the leader" banner | Android 9 resets its own Wi-Fi; else Wi-Fi off/on or use a hotspot |
| A dark scene: "camera sees only darkness" | light the person, point the back camera |
| Motion skip: a person standing still is checked about once a second | walk into the frame |
| A73 adb kept dropping to "unauthorized" | allow "Always" before filming |
| The Oppo may ask "Wave phone in a figure 8" (compass calibration) | do it before filming |
| Google app holding the Oppo's mic | turn off "Hey Google" |
| Not rehearsed yet | iPhone 8 Safari, the J7 phones, the real SMS |

## 9. Video tooling on this laptop

- **ffmpeg 6.1.1:** has libx264, AAC, drawtext, subtitles/ASS, hstack, xfade and amix. It can compose a 1920×1080 video:
  - Side by side: each phone scaled and padded to 960×1080, then `hstack`.
  - Captions with drawtext or an .ass file; title cards from a `color` source + drawtext, joined with `xfade`.
  - Audio: voice-over + music bed with `amix`, music lowered under the voice (`sidechaincompress` or a fixed volume).
- **scrcpy:** not installed (`sudo apt install scrcpy`). Once installed, two `scrcpy --record` processes can record both phones at once. They start a few hundred ms apart, so align them in ffmpeg on one event both phones show at the same moment, such as a horde-message pop-up.
- **OBS:** not installed.
- **Works today without installing anything:** `adb shell screenrecord` on both phones in parallel (no audio, 3 min per file), then `adb pull` and compose in ffmpeg.
