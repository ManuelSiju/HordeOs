# Edge cases

Every row must be tested **on phones only** (CLAUDE.md M3) and marked here.
Status: ✅ pass · ❌ fail · ⏳ not tested yet · 🚧 not built yet.
"How to test" is what to do on real phones; `make …` targets are in the root Makefile.

## Mesh (M1)

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| M-1 | Leader app crashes / is force-stopped | Survivors elect a new leader within ~3 s of last contact, reason logged; old leader rejoins as follower on relaunch | `make failover-test RUNS=5` (A73 + Oppo) | ✅ 5/5, median 2738 ms (2 Dec) |
| M-2 | Phone drops incoming UDP broadcast (Oppo A11k / ColorOS) | Still discovered: beacons are also unicast to seeds and known peers (D10) | Join the Oppo to a horde created on the A73; both list each other within ~2 s | ✅ (2 Dec) |
| M-3 | Two phones start at once and both claim term 1 | Same-term conflict: lower-ranked leader steps down when it hears the better one | Seen before D10 fix; recheck by launching both within 1 s | ⏳ |
| M-4 | Forged or replayed message | Dropped, counted as a security event, shown on the dashboard | `tools/rogue_sender.py` (M3) | ⏳ (Python cluster test passes) |

## Beacon mission (BLE SOS)

| # | Case | Expected behaviour | How to test | Status |
|---|---|---|---|---|
| B-1 | SOS phone cannot BLE-advertise (`isMultipleAdvertisementSupported` = false) | Logged at startup. SOS phone switches to scanning for rescuer drones; when one is in range and the horde Wi-Fi is known, joins it and posts the SOS to the rescuer's `/sos` intake. Its screen says "Can't broadcast SOS on this phone; looking for rescuers" | `make logs` on each phone shows the capability line; force the fallback with a debug flag on a phone that can advertise | 🚧 |
| B-2 | App killed or swiped away during SOS | Foreground service keeps advertising; notification stays; reopening the app shows SOS still active | Start SOS, swipe app from recents, check a rescuer still hears it for 2 min; `adb shell am kill` (not force-stop) | 🚧 |
| B-3 | Android scan throttling (> 5 scan starts / 30 s) and screen-off scans | Rescuers run one continuous filtered scan, never restart in a loop; readings keep flowing with the screen off | Rescuer screen off for 2 min; count `ble.reading` messages at the leader; logcat shows no "app scanning too frequently" | 🚧 |
| B-4 | Stale GPS fix on the SOS phone | Finding shows the fix with its age ("12 min ago"), never as current; no fix → "no location" | Indoors / location off; compare shown age with time since the last outdoor fix | 🚧 |
| B-5 | No Gateway in the horde (no SIM / no internet / no consent) | SOS stays stored on every drone (store-and-forward), Finding says "not delivered outside: no gateway"; delivered once a Gateway joins | Run with no `sms`/`internet` consent anywhere, then grant it on one phone | 🚧 |
| B-6 | Same SOS reaches the leader via several rescuers / paths | One Finding per SOS id; deduped by `(id, seq)`; `heard_by` lists every rescuer; a higher `seq` updates the same card | 3 rescuers near one SOS phone; Console shows one card with 3 entries in `heard_by` | 🚧 |
