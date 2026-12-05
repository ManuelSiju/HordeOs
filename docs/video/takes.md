# Demo video takes (docs/video/script.md)

Recorded 5 Dec 2026 on the Galaxy A73 and Oppo A11k, scrcpy 5.0.1 over Wi-Fi adb, files in docs/video/raw/ (not in git).
Setup: release build of 5 Dec (497117a), `make demo-reset`, portrait locked. Router internet was still connected during filming (owner's decision); HordeOS uses none of it.
Person on camera: a portrait photo shown full screen on the laptop (B09, B20).

| Beat | Take | Result | Notes |
|---|---|---|---|
| B04 | 1 | ok | both phones on the Join screen |
| B05 | 1 | ok | A73 Start a new horde → Invite QR shown full screen on the laptop → Oppo scans (first scan attempt returned to the Join screen, second joined in ~5 s). QR visible: blur |
| B06 | 1 | ok | Oppo consent sheet, all six OFF, Camera on → "Lending camera" |
| B07 | 1 | ok | Standby on both, LEADER crown on the A73 (owner's choice) |
| B08+B09 | 1 | ok | A73 types "search this area for people" → Plan → "Can do · Sweep" → Start Sweep. Oppo was propped sideways: person 37 % for ~3 min (no finding). Photo then shown rotated 90° on the laptop so the camera saw it upright → PERSON FOUND · 82 % on both phones 3 s later → Acknowledge on the A73, Oppo shows "Acknowledged by A73". Use from the rotated-photo mark |
| B10 | 1 | ok, with a bug after | force-stop A73 → Oppo "You are now Leader … Recovery time 2568 ms" (2.3 s by API), Oppo Console "Recovered in 2.6 s", A73 OFFLINE → relaunch → back in 0.6 s. BUG seen after: the restarted A73 won the election (term 8) before it had the horde's state, so it led with no mission and the Sweep ended; the Oppo's step-down reason says "battery 99 %" but the cause is the D20 RAM floor (2 GB). Trim before "NO MISSION" |
| B11 | — | skipped (optional) | no mission running after B10, so no work to hand over |
| B12 | 1 | ok | laptop terminal (x11grab) runs rogue_sender.py: forged / re-signed / replayed messages; Blocked messages Oppo 2 → 5, A73 0 → 3; A73 Events "Rejected a message". IPs + mesh id visible in the terminal and Events: blur |
| B13 | 1 | ok | A73 Console → Message the horde → "Team 2, check the north gate" → Oppo pop-up "Message from A73" |
| B14 | 1 | ok | HORDE tab both; Oppo shows "Wave phone in a figure 8" under its disc |
| B15 | 1 | ok | A73 types the landslide goal → "Can do · Beacon", Finder: A73 → Start Beacon. Keyboard pops up after the launcher closes: cut |
| B16 | 1 | ok | Oppo Leave → confirm → Join screen → SOS · I need help → Start SOS. Oppo: SOS screen + system notification 'SOS is on'. A73 at once: full-screen 'Beacon · new finding · SOS · UNVERIFIED', near −32 dBm |
| B17 | 1 | ok (A73 only) | Oppo (SOS) left across the room; A73 Guide me → Finder screen. Owner walked toward the Oppo: COLD −80 dBm far → WARM −75 close → HOT −59 near (≈2:30 in), real RSSI with dips back to −75/−81 on the way. Oppo Wi-Fi adb dropped at 0:04 (its SOS screen is black anyway). Real speed only, no 2× |
| B17 | 2 | ok | next to the Oppo: HOT −29 dBm near → Console → SOS card → Mark found → "✓ Marked found by A73". SOS card shows real GPS coordinates (Where row): blur |
| B18 | (B17 t2) | ok | same take, after Mark found: SOS card "Sent out: waiting for a Gateway" (no J7 Prime Gateway in this run). VO-18B over it |
| B19 | 1 | ok | Oppo: Stop SOS → rejoined by join code (typed over adb, off camera) → on camera: consent sheet, Microphone on, Camera off → "Ears · Beacon: mic lent". Laptop speaker (paplay work/whistle.wav, synthesized ~2.2 kHz warble) → "WHISTLE HEARD · UNVERIFIED" on the 1st try; close; work/knock.wav → "KNOCKING HEARD · UNVERIFIED" on the 1st try. First mic tap didn't stick (pill "Lending nothing"), sheet reopened: trim that part |
| B20 | 1 | FAIL (real app bug) | A73 Mission → Seek → Choose photo (gallery 20261205_214831.jpg) → name "Boy, 12" → Start Seek. Brain: "no face found in the photo". Cause: the camera JPEG is stored sideways with EXIF orientation 6 and FaceChannel.kt inJpeg decodes with BitmapFactory, which ignores EXIF, so ML Kit sees a sideways face. Not used. Bug for after the freeze: apply ExifInterface rotation in inJpeg |
| B20 | 2 | ok | same launcher steps with an upright copy of the same gallery photo (EXIF rotation baked in on the laptop, pushed to the A73 as Pictures/seek_ref_upright.jpg; 15 KB after the picker) → Start Seek → Brain face.embed done, Oppo Eyes face.match running → photo shown on the laptop (rotated 90°, Oppo propped sideways) → "POSSIBLE MATCH · 80%" on both phones ~10 s later, Oppo shows the crop with its box → A73 Confirm → "✓ Confirmed by A73" on both. Caption: "Person shown on a laptop screen for this demo" |
