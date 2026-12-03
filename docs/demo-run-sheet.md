# Demo video run sheet (3–4 min, 5 devices, no internet)

Only features that already run on phones are shown. Beats marked **REHEARSE** depend on a
check that has not passed on that device yet; run it once before filming, and cut the beat if
it fails (fallback given).

## Cast

| Device | Starts as | Why |
|---|---|---|
| Galaxy A73 (on a charger, lying flat) | Leader 👑 + Brain | fastest model (45 ms benchmark), charging + still → best leader score (D11) |
| Galaxy J7 Max | Eyes, then takes over as Brain | lends camera + processing: the second Brain |
| Galaxy J7 Prime (SIM) | Gateway | lends SMS; sends the SOS out of the horde |
| Oppo A11k | Eyes (Sweep), then the person in trouble (SOS) | weakest phone: shows that a 2 GB phone still helps |
| iPhone 8 (Safari) | Commander | opens the Console from the invite QR; no app install |
| Laptop (off camera) | attacker (`tools/rogue_sender.py`), screen recording (`make mirror`) | **not** a drone; not needed by the horde |

## Pre-flight (30 min before)

1. Wi-Fi: router with the WAN cable **unplugged** (film the unplugged cable once), or one
   phone's hotspot with mobile data off. All 5 devices on it.
2. `make build`, then with the 4 Android phones on USB: `make demo-reset BROWSER="J7 Prime"`.
   It installs the build, wipes app state, makes a fresh horde on the A73 (new key, never
   printed), joins the others via their IPs, presets consent (A73: processing; J7 Max:
   processing + camera; Oppo: camera; J7 Prime: internet + SMS; all else OFF), opens the
   dashboard on the browser phone and prints a ready checklist (exit 1 if anything is off).
   Then `make wifi-adb` and unplug (so `dumpsys` and logs still work while filming).
3. The horde is fresh for the video. The invite QR carries the key; don't reuse this horde
   afterwards (or remove a drone to rotate the key).
4. Bluetooth ON on all four Androids; check each phone's log says `BLE advertising: yes`
   (`make logs DEV=…`).
5. J7 Prime (SMS already lent by demo-reset): set the number to the **second phone you hold for filming
   the received SMS** (not a stranger). For Beacon, lend Bluetooth (and location) on the
   rescuer phones in the Consent sheet; demo-reset does not preset them.
6. iPhone: Safari open, Wi-Fi joined, Low Power Mode off, auto-lock "Never".
7. Batteries > 60 % except where the beat sets them. A73 on its charger.
8. Do not show: the M52 (personal phone, not used at all), the join code as text.
9. `make record DEV=<A73>` and `make record DEV=<J7 Max>` running on the laptop as backup
   footage. Film the hands and screens with a second camera.

## Script (≈ 3 min 40 s)

| Time | Shot | Action | What must be on screen | Voice-over (only measured claims) |
|---|---|---|---|---|
| 0:00–0:15 | All 5 devices on a table, router with unplugged WAN cable | — | Status bars: "no internet needed" | "Five devices. No internet. HordeOS turns them into one computer." |
| 0:15–0:40 | A73 close-up, then iPhone | A73 shows the invite QR. J7s and Oppo already in. iPhone: Camera app on the QR → tap the Safari banner | iPhone: Console opens, "5 online", crown on the A73 | "Each phone runs a drone. They find each other, publish what they can do, and elect a leader: the phone on the charger, lying still. The iPhone needs no app: a phone serves the Console to Safari." **REHEARSE** (W-1 on the real iPhone) |
| 0:40–0:55 | Oppo screen | Open Consent sheet on the Oppo | All toggles OFF until the owner lends camera; LendingPill "Camera lent to Brain (A73)" | "Nothing is shared until the owner says so. Every message is signed." |
| 0:55–1:20 | iPhone Console → Mission → Sweep → Start; then a person walks in front of the Oppo | Commander starts **Sweep** | Oppo: camera boxes; A73: Brain; iPhone: full-screen Finding "Person" with snapshot → tap **Acknowledge** | "The leader splits the mission: the Oppo's camera streams to the A73's model. A person is found and the Commander gets a snapshot." **REHEARSE** (time the Finding on the iPhone; say a number only if measured) |
| 1:20–1:50 | A73 in hand, then J7 Max | Swipe the HordeOS app away on the A73 (or force-stop) | Toast on the others: "Leader is now … failover ~3 s"; J7 Max RoleCard turns Brain; "Task moved" tile; Oppo boxes come back | "Kill the leader and the Brain at once. The others elect a new leader in about three seconds and move the model to the J7 Max." (measured: failover median 2.7 s; Brain crash → first result 4.2–4.5 s) **REHEARSE** (T-9: J7 Max as Brain) |
| 1:50–2:05 | Laptop terminal, then iPhone tile | `drone_py/.venv/bin/python tools/rogue_sender.py` | "Blocked" tile goes up; event "rejected: bad signature / replay" | "An attacker on the same Wi-Fi without the key forges and replays messages. Every one is rejected and counted." |
| 2:05–2:20 | Relaunch A73 | A73 rejoins as a follower | iPhone: 5 online again | "The old leader comes back as an ordinary member." |
| 2:20–2:35 | iPhone | Mission → **Beacon** → Start | J7 Max / A73 RoleCards turn orange "Finder" | "Second mission, same engine: find someone who needs help." |
| 2:35–3:00 | Oppo, then the J7 Max being walked across the room | On the Oppo: Leave horde → **SOS** on the Join screen (type a message). Walk the J7 Max away and back | Oppo: black SOS screen, "1 rescuer hears you"; J7 Max: Finder meter cold → hot; contact | "The phone in trouble doesn't need the horde: it becomes a Bluetooth beacon. Rescuers follow the signal, hot or cold. On contact they read the message and the last location, with its age." |
| 3:00–3:20 | iPhone, then the SMS phone | — | iPhone: SOS Finding: who, message, battery, signal, heard by, last location + "N s old", "Sent out: SMS sent to …N by J7 Prime"; the SMS arrives on the held phone | "The J7 Prime has a SIM. As Gateway it sends the SOS out of the horde by SMS, with a map link." **REHEARSE** (real SMS, B-5). Fallback: show "Sent out: waiting for a Gateway / retrying" and say the SOS is held until a Gateway can send |
| 3:20–3:30 | iPhone | Tap **Mark found** | Card: "Mark found by iPhone" | "The Commander closes the case." |
| 3:30–3:45 | Wide shot | Optional: A73 battery set to 18 % over wifi-adb (`adb shell dumpsys battery unplug; dumpsys battery set level 18`) | A73 RoleCard turns Relay: "battery 18 % (below 25 %)" | "Phones low on battery are moved out of heavy work automatically." (reset afterwards: `dumpsys battery reset`) |
| 3:45 | Logo | — | "Many devices. One mind." | — |

## Optional beat (only if the drop test passes)

Fall check on the Oppo, drop it onto a cushion from ~1 m → "Are you OK?" with a 30 s countdown →
tap **Send SOS now** (don't wait 30 s on camera). Replaces the manual SOS tap at 2:35. **REHEARSE** (F-2).

## Optional beat: compass arrow (only if the turn test passes)

At 2:35, before walking: the rescuer holds the J7 Max flat at the chest and turns once, slowly
(~10 s). Finder shows "n/12 directions", then an arrow "Strongest this way". Voice-over: "Your own
body blocks the signal behind you, so one slow turn shows which way to walk." **REHEARSE** (B-8).
If the J7 has no compass, the Finder shows only the meter: skip the beat.

## Optional beat: Seek (only if K-5 passes with a real face)

After Beacon (~20 s): iPhone Console → Mission → **Seek** → photo of the helper (taken on the iPhone)
→ Start. Within a second "Face code ready; photo deleted". The helper walks past the J7 Max:
full-screen "Possible match NN %" with the crop on the iPhone, next to the enrolled photo → **Confirm**.
Voice-over: "The photo never leaves the Brain; each phone matches faces on its own camera, and
only a possible match is sent, for a person to check." Don't say a percentage you have not seen.

## Not in the video (not built)

Watch, Pi / ESP32 drones, LLM planner,
MCP bridge, SOS fallback for phones that cannot advertise (B-1). Say nothing about them except
"roadmap" in the slides.
