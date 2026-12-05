# HordeOS — Owner guide

For Manuel: how HordeOS works, where each part lives, how to run, demo, calibrate and release it, what to do when something breaks, and how to answer judges. The design brief and every decision (D1–D24) are in [DEVELOPMENT_NOTES.md](DEVELOPMENT_NOTES.md); the wire format is in [protocol.md](protocol.md).

## 1. How it works, in plain language

Each phone runs the same app, called a **drone**. Once a second every drone shouts "I'm here, this is what I can do" on the Wi-Fi (a signed UDP beacon). The drones pick the best-placed phone as **leader** (charging, strong, cool, lying still). The leader reads a mission file, makes tasks ("stream the camera", "run person detection", "scan for SOS") and gives each one to the best phone that lends what it needs. Every task has a lease: if a phone goes quiet, the lease runs out and the task goes to another phone with a new attempt number, and late answers from the old one are ignored. Results come back to the leader, whose rules turn them into **Findings** that people act on.

## 2. Subsystems and where they live

| Subsystem | What it does | Files |
|---|---|---|
| Signed messages | canonical JSON + HMAC, replay window, join codes, key rotation | `drone_app/lib/core/{canonical,crypto,envelope,replay,rekey}.dart`, Python twins in `drone_py/hordeos_drone/` |
| Discovery + links | UDP beacons (broadcast + unicast), WebSocket control and data channels, HTTP (dashboard, `/app/`, `/report.txt`, `/privacy`) | `drone_app/lib/net/transport_io.dart` (phones), `transport_web.dart` (browser) |
| Election | scores from `config/scoring.yaml`, expected winner, terms, failover, no flapping | `lib/core/{scores,election,peers}.dart` |
| The drone itself | ties it all together: peers, state, tasks, Findings, events, reports | `lib/core/drone.dart` (biggest file), `lib/app_state.dart` (app glue) |
| Missions | YAML loader, rules → Findings, task planning, roles | `missions/*.yaml`, `lib/core/{missions,tasks,scheduler,findings}.dart` |
| Predictive handoff | time-to-empty / time-to-hot, hand work over before failing | `lib/core/drain.dart` |
| Tools (what a phone can do) | camera, detection, faces, ears, Bluetooth scan, SMS, presence/radar | `lib/tools/*.dart` + Kotlin in `drone_app/android/app/src/main/kotlin/dev/hordeos/hordeos/` |
| SOS | Bluetooth advert + GATT contact, foreground service, fall check, barometer floor | `SosService.kt`, `BleChannel.kt`, `Baro.kt`, `lib/core/{sos,fall_rule}.dart`, `lib/ui/screens/drone_sos.dart` |
| Seek privacy | photo → face code, private inputs never in `state`, 2 h wipe | `lib/core/{secrets,facecode}.dart`, `FaceChannel.kt` |
| Radar + compass | GPS placement outdoors, one-turn Bluetooth direction indoors, sightings | `lib/ui/widgets/horde_radar.dart`, `lib/tools/presence.dart`, `lib/core/{direction,geo}.dart`, `CompassChannel.kt` |
| Goal chat | typed goal → mission (rules, optional on-device LLM) | `lib/core/goal_planner.dart`, `lib/platform/intent_llm*.dart`, `lib/ui/widgets/goal_chat.dart` |
| Preflight + report | "is the horde ready?" checklist; end-of-mission report | `lib/core/{preflight,report}.dart`, `lib/ui/widgets/{preflight_panel,report_panel}.dart` |
| UI | 3 screens (Join, Drone, Console), 3 overlays (Consent, Mission launcher, Finding) + small confirm/QR sheets | `lib/ui/screens/`, `lib/ui/overlays/`, `lib/ui/widgets/`, `lib/ui/theme.dart` |
| Dashboard | one HTML file served by every phone | `drone_app/assets/dashboard/index.html` |
| Python drone | laptop/Pi drone, `--virtual N` clusters, camera + water tools | `drone_py/hordeos_drone/` |
| ESP32 lite drone | beacon, heartbeat, water level, siren | `drone_esp32/hordeos_lite/` |
| Test and fleet tools | phone control, failover/torture/soak, calibration, rogue sender, release | `tools/*.py`, `Makefile` (`make help` lists everything) |

## 3. Everyday commands

| Job | Command |
|---|---|
| See what's plugged in | `make doctor` (phones), `make devices` (phones, ESP32, Pi) |
| Build + install on every USB phone | `make onboard` (first time: build, install, grant, prep, launch) or `make build install` |
| Fresh demo setup (DEMO profile, D20) | `make demo-reset` → A73 Leader+Brain, J7 Max Eyes, J7 Prime Gateway, Oppo stays on the Join screen as the SOS phone; prints a checklist |
| Watch a phone | `make mirror DEV=<serial>`, `make logs DEV=<serial>`, `make record DEV=<serial>` |
| Dashboard URLs | `make dashboard` |
| Tests | `make test` (Python + Dart + analyzer + ESP32 host test) |
| Phone tests | `make failover-test RUNS=20`, `make torture`, `make soak MINUTES=30`, `make web-check` |
| Laptop drones | `make try` (throwaway horde of 3 + dashboard, no phones), `make virtual N=5` (saved horde, or `JOIN='…'` to join the phones) |
| First time on a new computer | `make setup` (venv, Flutter packages, models; lists what is missing) |
| Phones without Flutter | `make phones` (APK from `release/` or `APK=<file>` → install, grant, prep, launch) |
| Calibrate Sweep | `make sweep-calibrate SECONDS=30` (empty scene, then a person) → `APPLY=1` writes `missions/sweep.yaml` |
| Calibrate Seek | `make seek-calibrate PHOTO=face.jpg` → `APPLY=1` writes `missions/seek.yaml` |
| Release (sideload) | `make keystore` once (back up `~/.config/hordeos/release/` and `drone_app/android/key.properties`), then `make release` → `release/` + SHA256SUMS |
| Play Store kit | `make store` → `store/build/` (AAB + split APKs + SHA256SUMS); text and images in `store/` |

Never commit `key.properties`, the keystore, `drone_esp32/hordeos_lite/config.h`, or a join code. Never use the Galaxy M52 (personal phone); the tools skip it.

## 4. Demo run sheet

The full minute-by-minute sheet is [demo-run-sheet.md](demo-run-sheet.md). In short:

1. 30 min before: all phones charged, on the demo Wi-Fi (internet off), `make demo-reset`, check the printed checklist and the Console **Preflight** (all green or the reason shown).
2. Show the horde forming (dashboard on the iPhone), then lending switches.
3. Sweep: person in front of the J7 Max → Finding on the iPhone → **Acknowledge**.
4. Pull the plug on the leader (force-stop) → new leader in under 2 s, the work moves, the screen says why.
5. Beacon: Oppo taps **SOS** → rescuers' Finder gets hotter → contact → SOS card with location age → Gateway sends the SMS.
6. Rogue sender: `drone_py/.venv/bin/python tools/rogue_sender.py` → "Blocked messages" counts up.
7. End the mission (**End**) → mission report in the Console.

## 5. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| A phone sees the others but shows a red "can't reach the leader" banner | the Oppo (ColorOS) ignores broadcast ARP, so the other phone forgets its address | Android ≤ 9 resets its own Wi-Fi after 3 failures; otherwise turn Wi-Fi off/on on that phone, or use a phone hotspot |
| Phones never see each other | router client isolation ("AP isolation", guest network) | use a phone hotspot: Join → **Host the Wi-Fi on this phone** |
| "1 other horde nearby" | another HordeOS horde (or an old key) on the same Wi-Fi | harmless; it is ignored, not counted as an attack |
| Oppo dialog "GoogleRecording, therefore HordeOS temporarily unable to record" | the Google app holds the mic | tap OK; turn off "Hey Google"/Voice Match on the Oppo, or don't lend its mic |
| Sweep runs but no Finding | camera not lent, scene too dark ("Too dark · point the back camera at the area"), or the threshold too high | check the Eyes screen; run `make sweep-calibrate` |
| Seek matches nothing / too much | threshold not tuned for these phones | `make seek-calibrate PHOTO=face.jpg`, then `APPLY=1` |
| A task says "waiting for …" | nobody lends what it needs (e.g. no SIM phone lends SMS) | Console **Preflight** names what's missing; lend it on a phone |
| Leader keeps a phone you'd rather not lead | scores favour charging, still, screen-off phones | put the intended leader on a charger, lying still; or `make demo-reset` (pins the A73) |
| SOS phone not heard | Bluetooth not lent on rescuers, or Location off (Android ≤ 11 needs it to scan) | lend Bluetooth + Location on rescuers; check "N rescuers hear you" on the SOS phone |
| Radar shows "no position" indoors | GPS can't see the sky | turn the phone slowly in a full circle: nearby phones get a direction from the Bluetooth signal |
| App killed in the background | battery optimisation | `make prep` (exempts the app and keeps the screen on while on USB) |
| `make release` refuses | APK signed with the debug key | `make keystore` once, then `make release` again |
| iPhone page blank | Safari opened the dashboard, not the Console | scan the **invite** QR (it opens `/app/`), not the dashboard address |

## 6. Design decisions worth knowing

- **Integers only in signed JSON** (D2), canonical form = Python `json.dumps(sort_keys, compact)` (D3): Dart-web, Python and C++ sign byte-identical messages.
- **No wall clock anywhere** (brief §2): per-sender counters `boot × 2³² + n` (D6), leader-local timers for leases.
- **Unicast as well as broadcast** (D10): some phones are deaf to broadcast.
- **One scoring file** (D22) read by every runtime; reasons list every part of the score.
- **Predictive handoff** (D15): work leaves a phone before it dies, with measured downtime.
- **Private inputs never in `state`** (D13): the Seek photo exists only in the leader's memory until the face code is made.
- **Missions are data**: a new mission is a YAML file; no new screen.
- **Phones only**: laptop, Pi and ESP32 are optional extras; nothing core needs them.

## 7. Judge Q&A

- **What happens when the leader dies?** Followers notice 3 missed heartbeats (or a closed link, after 1.5 s), raise the term, and the phone every drone agrees is best claims it. Measured on phones: median 1.66 s, 20/20.
- **Can two leaders exist?** Briefly, during a network split. When it heals, the higher term wins, and same-term conflicts go to the better score; task tables merge by task id.
- **How is it secure?** Every message is HMAC-signed with the horde key and has a replay counter; forged, replayed and old-term messages are dropped and counted. Removing a phone rotates the key. Limit: a shared key, so a compromised member can sign until it is removed.
- **Why not Wi-Fi Direct / Nearby Connections?** Plain Wi-Fi works on every phone, the iPhone and a laptop alike; a phone can host its own hotspot when there is no router. Wi-Fi Direct is roadmap.
- **Does it need internet or a cloud AI?** No. Detection, face matching, speech and the optional planner LLM all run on the phones. The mesh never depends on the LLM.
- **What about bystanders in Seek?** Each phone compares faces on the phone itself; nothing is stored, sent or logged unless it's a possible match, which a person then confirms. The photo is deleted once the face code exists, and everything is wiped after 2 h.
- **How accurate is detection / face matching?** We quote only what we measured: live match 79–80 % similarity for the enrolled person (threshold 60 %), whistle 96–99 %, knock 85 %. No accuracy percentages beyond that.
- **How far does SOS reach?** Bluetooth range: tens of metres in the open, less through walls. We show signal bands, never metres. The SOS is relayed through the horde and out by SMS from any phone with a SIM.
- **Does it scale?** 12 virtual drones agree on one leader and fail over cleanly; the star topology around the leader is the limit for very large hordes (multi-leader is roadmap).
- **iPhone?** Joins through the web build that every phone serves; a native app needs a Mac to build (roadmap).
- **What did AI do in development?** Built with AI-assisted development (Claude Code). Architecture, decisions, testing and hardware validation by Manuel Siju.

## Hardware checks for Manuel

### Goal chat on-device model (item 9) — A73
1. Copy the model to the A73 once. Qwen2.5-0.5B is Apache-2.0 and already downloaded to `~/hordeos-models/`:
   `adb -s RZCW11V6TLT shell mkdir -p /sdcard/Android/data/dev.hordeos.hordeos/files/models`
   `adb -s RZCW11V6TLT push ~/hordeos-models/qwen25-05b-q8.task /sdcard/Android/data/dev.hordeos.hordeos/files/models/`
   - Optional: Gemma 3 1B instead. Accept the licence at huggingface.co/litert-community/Gemma3-1B-IT and download `Gemma3-1B-IT_multi-prefill-seq_q4_ekv1280.task`.
2. Console → type any goal → turn on the switch "Read goals with on-device AI" under the chat. The status should read `ready: … (gpu)`.
3. Type "find the SOS phone and text the police". The plan card shows "AI read" when the model answered within 3 s.
4. Measure from the laptop:
   `adb -s RZCW11V6TLT forward tcp:27800 tcp:7700 && curl -X POST "http://127.0.0.1:27800/api/dev/goal?text=find%20my%20lost%20son"`
   Record `ms` and `source` (llm or rules).
   - Measured on the Oppo A11k (CPU, the GPU is rejected): over 3 s, so the rules were used. That is the expected fallback.

### Self-hosted horde Wi-Fi (item 10)
Verified on the Oppo A11k (Android 9) as the host: the LocalOnlyHotspot opened (`AndroidShare_8312`, 192.168.43.1), and the invite sheet showed the Wi-Fi QR, the password and the horde QR. Joiners have not been tested yet, because the laptop's Wi-Fi is its internet link.
1. On the A73 (charging): Leave → Join screen → keep "Host the Wi-Fi on this phone" on → Start a new horde. A green banner should show "Hosting horde Wi-Fi …".
2. J7 Max (Android ≤ 9 path): Join → Scan QR → scan the horde QR. It should switch Wi-Fi by itself and join within about 20 s.
3. A phone on Android 10+, if one is available: same as step 2. Android asks once to connect to the network, and the phone then joins.
4. iPhone: in the Camera app, scan the Wi-Fi QR and tap Join. Then scan the horde QR, which opens the Console in Safari.
5. If any step fails, use the documented fallback: the laptop hotspot (`make demo-reset`, unchanged). Write down which phone failed and the message it showed.
- Known limit: when the host app restarts, it opens a new hotspot with a new name and password, so members need the new invite.

### Ears (item 11)
Measured on the Oppo A11k, with the laptop speaker about 50 cm away:
- Whistle (2.2 kHz tone): detected at 96–99 %, 35–50 dB above the background.
- Knocks (5 taps, 400 ms apart): detected at 85 % ("3 knocks in 800 ms").
- Spoken "help" (laptop text-to-speech) no longer counts as a whistle (fixed: a whistle must hold half of all energy in one tone).
- "help": the Oppo's recogniser has no offline language pack (error 13), so Ears says "whistle and knock only".

Check on the A73 and J7 Prime:
1. Sweep with the phone lending Mic. On its Drone screen the Ears view should say "Listening…".
2. Say "help, help me" loudly from 1–2 m. Expected: a "Call for help heard" Finding. If the status says "needs an offline language pack", install the offline English pack under Settings → Google → Voice → Offline speech recognition, then try again.
3. Knock 4 times on a table or door, and whistle once. Expected: "Knocking heard" and "Whistle heard" Findings, each naming the phone as the source.
4. Keep the room quiet for 2 minutes. Expected: no Findings. If one appears, write down which kind it was.

### Sighting location (item 12): outdoors, J7 Max + A73 (or any two camera phones)
Indoors the GPS error is about 100 m, so sightings only show "<camera> at <place name>". The direction needs GPS accurate to 30 m or better, which means going outside.
1. On each camera phone, open the Consent sheet: lend Camera and Location, and type a place name (e.g. "North gate").
2. Stand both phones upright about 10–20 m apart, both looking at the same spot, then start Sweep.
3. A person walks into that spot. Expected Finding "Where" text: `≈ 12 m NE of J7 Max at North gate (±6 m, cameras J7 Max + A73; approximate)`. On the dashboard map it shows as a red dashed circle.
4. With only one camera: `towards NE (47° ±12°) from J7 Max …; distance unknown with one camera`, shown on the map as a red wedge.
5. Write down how far the real spot was from the circle. That measurement is the honest accuracy figure for the README.

### Barometer floor (item 13)
Needs two phones that both have a barometer (`adb shell dumpsys sensorservice | grep -i pressure`; the Oppo has none, the A73 / J7s most likely none either). If you can borrow two:
1. Phone A on the Join screen → SOS. Phone B in the horde, Beacon mission running, Bluetooth lent.
2. Carry A one floor up (stairs). Wait for B to reach it (Finder contact).
3. Expect on the SOS Finding: **Floor: about 1 floor above B (barometer)**. Same floor → "same floor as B". If either phone lacks a barometer the Floor row is not shown at all.


### Fall check and compass Finder (item 14)
Measured on the Oppo (5 Dec): sensor list in the manifest = accelerometer, gyroscope, compass, light, proximity, steps (no barometer); `still` turns true after 60 s on the table; `screen_off` true after the power key; heading reported. Fall rule unit-tested (never asks on a charger). Your checks:
1. Fall, off charger: Consent sheet → FOR YOU → Fall check on. Unplug. Drop the phone onto a bed from ~50 cm. Expect "Are you OK?" with a 30 s countdown; press **I'm OK**. Let it run out once: SOS starts by itself (Stop SOS after).
2. Fall, on charger: plug in, set the phone down hard on the charger. Expect nothing; the event log says "Drop-like movement, but charging: not asking".
3. Compass Finder: Beacon mission, Oppo as SOS in another room, A73 as rescuer. Open **Guide me**, turn slowly in place a full circle: the arrow should settle toward the strongest-signal direction; walk that way and the meter warms up. Note if the arrow points wrong.

### Calibration: Sweep and Seek thresholds (item 16)
Thresholds are 60 % now (not calibrated on your data). Each run prints both score histograms and a suggested threshold, and saves the raw numbers (no images, no face codes) to `metrics/<kind>_calibration_<time>.json`.
1. **Sweep** (A73 Brain + J7 Max Eyes, demo-reset first): `make sweep-calibrate APPLY=1`. Phase 1: nobody in view of the J7 Max camera, filming light. Phase 2: you in view: stand, walk across, sit, near and far, half hidden. Press Enter at each prompt.
2. **Seek** (needs a consenting person's photo; use your own): `make seek-calibrate PHOTO=~/me.jpg APPLY=1`. Phase 1: that same person in front of the Eyes camera. Phase 2: other people (or printed photos of other people).
3. `APPLY=1` writes the threshold into missions/sweep.yaml or missions/seek.yaml (only that rule's number changes). Without it nothing is written; you can apply later with `make sweep-calibrate FROM=metrics/sweep_calibration_….json APPLY=1`.
4. Rebuild and redeploy: `make build` (includes the web app), `make install`. Commit the yaml change and the metrics json (numbers only), and quote the numbers in the README "Measured results".

### Devices, ESP32 and Pi (item 17)
Verified on the laptop (5 Dec): `make devices` lists phones / ESP32 / Pi; the Python drone with `--camera <video>` took an Eyes task and streamed to the A73 Brain (75 frames in, 0 dropped); ESP32 protocol code passes 28/28 shared vectors (`make esp32-test`); Watch leader logic unit-tested with an ESP32-like drone. Your checks:
1. **ESP32** (water sensor on GPIO 34, siren/buzzer via transistor on GPIO 26): install arduino-cli (`arduino-cli core install esp32:esp32`, `arduino-cli lib install WebSockets`). `make esp32-config JOIN='<join string>' SSID=<horde wifi> PASS=<password>`, then `make deploy ONLY=esp32`. Serial monitor (115200) should show "Wi-Fi up", "leader is …", "connected to the leader". Calibrate WATER_DRY / WATER_WET in config.h with the sensor dry and in water.
2. **Pi Zero 2 W + camera**: on the Pi `sudo apt install -y python3-aiohttp python3-psutil python3-opencv python3-picamera2`; on the laptop `ssh-copy-id <pi>`, then `make deploy ONLY=pi PI=<pi host> JOIN='<join string>'`. The Pi appears in the horde as "Pi camera" and gets an Eyes task in Sweep/Watch.
3. **Watch end to end**: dev hook `adb forward tcp:27800 tcp:7700; curl -X POST "localhost:27800/api/dev/mission?id=watch"` on the leader. Wet the sensor (≥ 70 %) → "Water rising" full-screen Finding → press **Sound siren** → siren 10 s. If it passes, set `hidden: false` in missions/watch.yaml. Without the ESP32: `python3 -m hordeos_drone --join '<join>' --water sim` on the laptop stands in for it.

### From the final test run (item 18): needs the A73 on USB

The A73 was not on USB during the final run, so it still had the 4 Dec build. Plug it in (USB debugging on, accept the prompt), then:

1. `make install` → the A73 gets the new build (radar, plainer screens, Seek face filter, privacy policy).
2. `make failover-test RUNS=20` → expect 20/20, median under 2 s; append the numbers to the README table.
3. `make torture` → expect 40/40 (the 4 Dec failure was fixed after that run).
4. `make soak MINUTES=30` with Sweep running → 0 crashes, memory flat.
5. SOS end to end: Oppo **SOS** (Join screen) → A73 with Bluetooth lent, Beacon mission → "1 rescuer hears you" on the Oppo, SOS card on the A73, **Guide me** opens the Finder.
6. Seek on two phones: A73 Brain + Oppo Eyes, your own photo → Finding with the place and the sighting on both radars.
7. iPhone 8: scan the invite QR → Safari Console → press **Acknowledge** on a Finding → the A73 logs it.
