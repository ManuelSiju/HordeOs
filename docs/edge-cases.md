# Edge cases

Every row must be tested **on phones only** (DEVELOPMENT_NOTES.md M3) and marked here.
Status: ✅ pass · ❌ fail · ⏳ not tested yet · 🚧 not built yet.
"How to test" is what to do on real phones; `make …` targets are in the root Makefile.

## Mesh (M1)

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| M-1 | Leader app crashes / is force-stopped | Survivors elect a new leader within ~3 s of last contact, reason logged; old leader rejoins as follower on relaunch | `make failover-test RUNS=5` (A73 + Oppo) | ✅ 5/5, median 2738 ms (2 Dec) |
| M-2 | Phone drops incoming UDP broadcast (Oppo A11k / ColorOS) | Still discovered: beacons are also unicast to seeds and known peers (D10) | Join the Oppo to a horde created on the A73; both list each other within ~2 s | ✅ (2 Dec) |
| M-3 | Two phones start at once and both claim term 1 | Same-term conflict: lower-ranked leader steps down when it hears the better one | Seen before D10 fix; recheck by launching both within 1 s | ⏳ |
| M-4 | Forged or replayed message from someone on the Wi-Fi without the key | Dropped, counted as a security event, shown on the dashboard ("Blocked msgs") and in the event log | `drone_py/.venv/bin/python tools/rogue_sender.py` (sniffs beacons, sends forged alert, captured beacon turned into an alert, exact replay; UDP + WebSocket) | ✅ A73 + Oppo: each +2 sig, +1 replay (3 Dec). Since D14 the tool attacks each drone with its own horde's mesh id: laptop drone +2 sig +1 replay, lone Oppo +1 sig, other hordes not counted (3 Dec) |
| M-5 | Two hordes on the same Wi-Fi | Each ignores the other silently (mesh id checked before the HMAC), "N other hordes nearby" on the Console and dashboard, nothing counted as blocked | Laptop horde (`--virtual 2`) + Oppo in its own horde + A73 in a third | ✅ laptop: other_hordes 2, rejected 0; Oppo: "1 other horde nearby", rejected 0 (3 Dec) |

## Security (M3)

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| S-1 | Member removed from the Console | New key for every other drone (sealed per drone, X25519 + ChaCha20-Poly1305), removed phone shows "removed by …" and leaves, its tasks move away | Console → tap phone → Remove | ✅ A73 removed Oppo; HORDE-9043 → HORDE-09A5 (3 Dec) |
| S-2 | Removed drone keeps sending (ignores the notice) | Rejected: `revoked` during the 2 s grace, then `oldkey` (its mesh id is the retired one, D14) | Remove the Python drone (it ignores `revoke`) | ✅ (3 Dec) |
| S-3 | Remaining phones get the new key | Followers switch without leaving; horde keeps running | A73 + Oppo + laptop, remove laptop | ✅ Oppo re-keyed, 2 online (3 Dec) |
| S-4 | Someone joins with an old invite | Every message rejected (`oldkey` since D14, was `sig`), never joins | Join the Oppo with the pre-rotation code | ✅ 12 sig drops, not listed (3 Dec) |

## Tasks and migration (M2/M3)

Times are leader-measured: from when the lost drone was last heard (or said goodbye) to the first detection result from the new Brain (`last_migration_ms`, "Task moved" tile). Sweep with the Oppo A11k as Eyes.

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| T-1 | Brain phone crashes (not the leader) | Leader moves the Brain task as soon as the phone is silent > 3 s (no wait for the lease), to the next best drone lending compute; Eyes relinks; reason "moved from X: silent 3.1 s" | Force-stop the Brain phone mid-stream | ✅ A73 → Oppo: moved 3.1 s, first result 4233 ms (3 Dec) |
| T-2 | Leader that is also the Brain crashes | New leader resumes from the last state, moves the Brain at once (old leases are not given a fresh period) | Force-stop the leader + Brain phone | ✅ new leader 3166 ms, first result 4497 ms (3 Dec) |
| T-3 | Brain phone leaves gracefully ("Leave horde") | `leave` → leader reassigns immediately, < 1 s | Tap Leave on the Brain phone | ✅ restarted 7 ms, first result 661 ms (3 Dec) |
| T-4 | Leader + Brain leaves gracefully | Followers elect at once (no 3 s wait), new leader moves the Brain | Tap Leave on the leader + Brain phone | ✅ new leader 48 ms, restarted 64 ms (3 Dec) |
| T-5 | No other drone can take the task | Task stays pending with both reasons ("moved off X: left the horde; 1 drone offers camera.stream, none lends camera") | Leave with no other lender | ✅ (3 Dec) |
| T-6 | Owner withdraws consent mid-task | Cancelled at once, handed back without using up an attempt, reassigned elsewhere | Turn Processing off on the Brain phone | ✅ (3 Dec) |
| T-7 | Drone keeps failing a task | Fails after 3 real failures (alert, no loop); 20 s of healthy running restores the retry budget | Unit test `tasks_test.dart` | ✅ unit test; ⏳ on phones |
| T-8 | Late result from an old attempt | Discarded as stale, counted | Unit test; `stale_results` metric | ✅ unit test |
| T-9 | Brain moves to a different phone (J7 Max) over Wi-Fi | Same as T-1 with a separate Brain phone | Needs J7 Max in the horde | ⏳ |

## Beacon mission (BLE SOS)

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| B-1 | SOS phone cannot BLE-advertise (`isMultipleAdvertisementSupported` = false) | Logged at startup. SOS phone switches to scanning for rescuer drones; when one is in range and the horde Wi-Fi is known, joins it and posts the SOS to the rescuer's `/sos` intake | `make logs` on each phone shows the capability line | 🚧 capability line built and logged (A73: yes, Oppo A11k: yes); the scan-and-post fallback is **not built** (roadmap) |
| B-2 | App killed or swiped away during SOS | Foreground service keeps advertising; notification stays; reopening the app shows SOS still active | Start SOS, swipe app from recents, check a rescuer still hears it for 2 min | ⏳ built (foreground service, type connectedDevice; app resumes a running SOS on start); swipe test not run yet |
| B-3 | Android scan throttling (> 5 scan starts / 30 s) and screen-off scans | Rescuers run one continuous filtered scan (SOS service UUID), never restart in a loop; readings keep flowing with the screen off | Rescuer screen off for 2 min; logcat shows no "app scanning too frequently" | ⏳ built: one scan shared by every task attempt on the phone (found: a handed-over attempt used to stop the new attempt's scan after 41 ms); screen-off run not done yet |
| B-4 | Stale GPS fix on the SOS phone | Finding shows the fix with its age ("50 s old"), never as current; age = age at contact (SOS phone's elapsed-realtime) + time the record waited at the rescuer + time since; no fix → "no fix" | Indoors / location off; compare shown age with time since the last fix | ✅ A73 ← Oppo: "location 23 s old", grows every second on the card; unit test covers the store-and-forward part; no-fix path ⏳ |
| B-5 | No Gateway in the horde (no SIM / no consent), or the Gateway cannot send | SOS stays stored (rescuers resend until the leader shows it); Finding "Sent out" says *waiting for a Gateway* or *not sent yet on X: reason; retrying* (every 30 s); delivered once a Gateway can send | No `sms` consent anywhere, then lend it on a phone; then a phone without SIM | ✅ A73 (no SIM): "waiting for a Gateway" → lend SMS → "not sent yet on A73: no SIM ready; retrying"; store build: SMS app opens pre-filled. ⏳ real SMS from the J7 Prime (SIM) |
| B-6 | Same SOS reaches the leader via several rescuers / paths | One Finding per SOS id; contact records deduped by `(id, seq)`; `heard_by` lists every rescuer; a higher `seq` updates the same card | 3 rescuers near one SOS phone; Console shows one card with 3 entries in `heard_by` | ⏳ unit tests pass (test/sos_test.dart); needs the J7s as extra rescuers |
| B-7 | A rescuer / Gateway tool cannot start (permission dialog open, no SMS number) | Task goes back with the reason; that phone is skipped for that role for 15 s (no fail → new task loop); permissions are asked when the owner flips the toggle in the Consent sheet, one request at a time | Lend Bluetooth / SMS on a fresh install | ✅ A73: before the fix one open permission dialog made about 6 300 tasks; now "sms.send failed on A73; retrying in 15 s" |
| B-8 | Which way to walk (compass arrow) | RSSI gives no direction, the rescuer's body does: phone flat in front of the chest, turn slowly in a full circle; each reading is filed by compass heading (12 × 30°, last 20 s). Arrow only when ≥ 9 sectors are covered and the best is ≥ 4 dB above the median (neighbour-smoothed); otherwise "Turn slowly…" / "No side is clearly stronger". No magnetometer → no arrow, meter only; low magnetometer accuracy → "Compass unsure" | Rescuer 10 m from the SOS phone, turn a full circle, walk where the arrow points | 🟡 unit tests (direction_test.dart); Oppo: compass events reach the Finder ("1/12 directions", "Compass unsure" while lying by the laptop), test beacon heard at −57…−77 dBm. ⏳ a person turning with the phone |

## Safety: Fall check (M3, owner's choice, default off)

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| F-1 | No movement for 5 min with Fall check on | "Are you OK?" full screen, screen woken, vibrates; no answer in 30 s → SOS starts by itself with message "Auto SOS: no movement for 5 min, no answer for 30 s" | Leave the phone untouched | ✅ Oppo A11k on a desk: prompt at exactly 300 s, SOS at +30 s; the A73 rescuer read the auto message and "Last moved: no movement for 4 min" (before the fix that passes the known stillness into the SOS service; now it counts from the first still moment) |
| F-2 | Fall (free fall → impact → lies quiet) | Same prompt at once; "I'm OK" cancels, nothing is sent | Drop the phone onto a cushion from ~1 m | ⏳ needs a person to drop the phone (heuristic: < 3 m/s² for ≥ 80 ms, then > 24 m/s² within 1 s, quiet 2 s later). Dropping the phone also counts: that is why the 30 s question exists |
| F-3 | Fall check while in a horde | Auto-SOS stops the drone gracefully (its tasks move away) and remembers the horde; Stop SOS rejoins it | Fall check on in a horde, wait for the prompt, let it run out, then Stop SOS | ⏳ built; not run yet |
| F-4 | App in the background | Android stops accelerometer events for background apps: Fall check works only while the app is open (said under the switch). During SOS the foreground service keeps its own low-rate motion for `last_moved_s` | — | stated limit |

## Battery and roles (M3)

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| R-1 | Battery below 25 % and not charging | Leader makes the drone Relay (event with reason), its tasks are cancelled and move at once, Drone screen shows Relay + low-battery banner; at 30 % or charging it leaves Relay | `adb shell dumpsys battery unplug; adb shell dumpsys battery set level 18`, then `dumpsys battery reset` | ✅ A73: "is now Relay: battery 18 % (below 25 %)", banner + Relay surface; reset → "leaves Relay: charging" 22 s later (battery read every 5 s). The app reads the sticky battery broadcast, so the dumpsys override works |
| R-2 | Every phone ≤ 20 % (no one leader-eligible by battery) | Fallback (D12): the best platform-ok drone still leads | Same override on a lone phone | ✅ A73 alone at 18 %: "Leader is now … best leader score 239, battery 18 %" (before D12 the horde hung on "Looking for the horde…"); shared vectors include 7 all-low-battery pools |
| R-3 | Phone lying still and charging vs. moving | Stability adds up to 100 points to the leader score (D11); event "Lying still for 60 s" | Leave a phone on a charger for 60 s, compare scores on the dashboard | ⏳ built; score parity tested (Python 52, Dart vectors 40/40) |
| R-4 | Battery below 10 % | Relay plus banner "heartbeat only. Plug in now" | `dumpsys battery set level 8` | ⏳ |

## Predictive handoff (stability pass)

Every drone predicts its own time to empty (battery-drop intervals, smoothed) and time to
throttle (battery temperature trend; Android thermal status ≥ severe = now), `drone_app/lib/core/drain.dart`.
Below 120 s (`--dart-define=HANDOFF_S=…`) it marks itself `draining`: the leader makes it Relay
and moves its work while it still runs; a draining leader keeps leading until its own tasks run
elsewhere (≤ 8 s), then says `leave` so the others elect at once. Debug trigger for filming:
long-press the battery on the Drone screen's status bar (simulated drain, starts at threshold + 10 s,
logged as simulated; works on a charger). Python virtual drones: `drain i` / `drain i off`.

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| P-1 | Follower (Brain) predicted empty | Leader: "X is now Relay: predicted empty in ~2 min; its work moves before it fails"; Brain reassigned; when the new Brain first acks/answers: event + toast on every screen "X predicted empty in ~2 min → Brain moved to Y · N s downtime" (N = new holder's first sign of work − old holder's last, ≥ 0, leader-measured) | Sweep on A73 + J7 Max + Oppo; long-press battery on the Brain phone | ⏳ needs two phones with compute (unit tests pass) |
| P-2 | Leader predicted empty | Leader moves its own tasks first, then steps down with `leave`; new leader elected without the 3 s timeout ("lost: said goodbye", failover ≈ 0 ms); old leader stays as Relay | Long-press battery on the leader phone | ✅ Oppo leading 2 laptop drones (3 Dec): "left: predicted empty in ~2 min: handing leadership over" → laptop drone leads, "lost: said goodbye", failover 32 ms (157 ms in the first run). Found + fixed: a follower's stale beacon ("leader = Oppo, term 1") made the stepped-down Oppo crown itself again for 240 ms; reports naming yourself are now ignored. Python `--virtual 5`: 3 leaders drained in a row, each failover 0 ms |
| P-3 | Prediction shown | Drone screen battery: "· ~2 min"; Console node and dashboard node: "~2 min left" once under 1 h | Debug trigger, or a phone discharging fast | ✅ Oppo: status bar "97% · ~2 min", own node "~2 min left" (grid made taller: it clipped), `tte_s` + `draining` reach the dashboard feed; toast "Simulated drain started (debug)" |
| P-4 | Charger plugged in / simulation stopped | Prediction cleared, "no longer predicted to fail", leaves Relay, can take work again | Plug in a draining phone (real prediction); long-press again (simulation) | 🟡 simulation stop on the Oppo: "no longer predicted to fail: can take work again"; ⏳ real prediction + charger |
| P-5 | Drain on the debug trigger is not real | Event log says "simulated fast drain started (debug)"; Python REPL says "(simulated)" in the reason | — | ✅ by construction |

## Browser and iPhone (Flutter web served by a phone, M3)

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| W-1 | No internet; iPhone opens the invite QR | Safari loads `/app/` from the phone (fonts and icons bundled), joins from the link, opens the Console | iPhone 8 Camera app on the Drone screen's invite QR, Wi-Fi without internet | ✅ headless Chrome with every host name blocked (only the A73's IP reachable): Console, "2 online", SOS Finding shown (3 Dec). iPhone 8 Safari ⏳ |
| W-2 | Commander taps a Finding action in the browser | Leader logs it with the browser's name; the Finding shows who acted on every viewer | Tap Mark found / Acknowledge on the browser Console | ✅ headless Chrome → A73 log "Mark found by Browser: SOS (f-1, …)", card shows "Mark found by Browser" (3 Dec). iPhone ⏳ |
| W-3 | Browser shown as a drone | Never leader, never Relay (no battery reading), no low-battery banner, no tools; Standby in the mesh | Open the Console from a browser | ✅ "Browser · Standby" (before the fix it showed "Relay, battery 0 %") |
| W-4 | Phone serving the web app dies | Web client reconnects to another known drone (it learned their IPs from `state`); the page itself stays loaded | Kill the serving phone's app with the browser open, 2+ phones in the horde | ⏳ |
| W-5 | Text glyph missing from the bundled fonts | Offline web has no fallback font: every UI string uses only characters in Geist / Geist Mono, icons come from the bundled Lucide font | fontTools check of all UI strings against the bundled fonts | ✅ one glyph ("▾") replaced by a Lucide chevron (3 Dec) |

## Seek (find a face, M3)

Phone-only, Oppo A11k as leader + Brain + Eyes, 3 Dec, enrolment from a public-domain portrait.

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| K-1 | Photo or face code reaching `state` / `/view` | Never: `inputs` shows `photo: true`, task inputs are empty, secrets only in `task.assign` to the assignee (D13) | Read `/view` while Seek runs | ✅ Oppo `/view`: `{"photo": true}`, no `code`/`secret` key, longest string 90 chars |
| K-2 | Eyes before the face code exists | `face.match` pending: "waiting for the face code from the Brain"; assigned the moment the code arrives | Start Seek, read the event log | ✅ code ready 0.9 s after start (887 ms on the Oppo), Eyes assigned the same second |
| K-3 | Photo after enrolment | Brain drops it; leader deletes its copy when the code arrives; only the Commander's own device keeps it (shown next to a match) | Event log: "photo deleted" on Brain and leader | ✅ one phone; ⏳ separate Brain/leader/Commander phones |
| K-4 | No face in the photo | Leader alert "No face found in the photo"; Eyes pending "start Seek again with a clearer, front-facing photo" | Enrol a photo without a face | ✅ unit test; ⏳ on a phone |
| K-5 | Bystanders in front of an Eyes camera | Boxes with similarity on that phone's own preview only; nothing sent, stored or logged; only ≥ threshold sends a crop (≤ 1/s) | Walk past an Eyes phone with and without the enrolled person | ⏳ needs a person (the camera pipeline runs: "Matching on this phone") |
| K-6 | Threshold | Similarity = cosine × 100, rule `min_confidence: 60`. Laptop check of the same model + alignment on public-domain portraits: same person 91–94 % (possibly one sitting), different people −11…39 %. Not an accuracy claim | Read the % on the Eyes preview with real faces and tune `missions/seek.yaml` | 🟡 Oppo, owner's own face enrolled: live match 79–80 % (5 Dec). A keyboard once scored 73 %: fixed by requiring two plausible eyes before comparing. Bystander range on phones not measured yet (`make seek-calibrate`) |
| K-7 | Mission expires (120 min) | Leader stops Seek, wipes photo/code everywhere; deadline survives a leader change (`expires_in_s`) | `expires_after_min: 1` in a test copy of seek.yaml | ⏳ built, `expires_in_s` seen counting down in `/view` |
| K-8 | Leader fails during Seek | Running Eyes keep matching with their code; new Eyes wait "no face code here (lost with the old leader): start Seek again" | Kill the leader mid-Seek with 3 phones | stated limit; unit test |

## Long run (stability pass)

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| L-1 | 30 min Sweep on all phones | No restarts, no crash.log entries, memory flat (< +30 %), no phone above 42 °C, one leader throughout | `make soak MINUTES=30` during a running mission | ⏳ tool verified on the Oppo (1.5 min, injected `am crash`: restart + new crash entry reported) |
| L-2 | Crash logging | Native uncaught exceptions and Dart/Flutter errors land in the phone's crash.log | `adb shell am crash dev.hordeos.hordeos` | ✅ Oppo: "native crash (thread main) … shell-induced crash" with stack |

