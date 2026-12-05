# HordeOS — Owner guide

(The full guide is written in item 26. This file collects the hardware checks as items are built.)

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
