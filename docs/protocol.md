# HordeOS protocol v1

Source of truth for the wire format. Every runtime (Dart, Python, C++) must pass
`tests/protocol_vectors.json`.

## Envelope

```json
{"body":{},"from":"<uuid>","mesh":"<8 hex>","seq":1,"term":0,"type":"beacon","v":1}
```

| field | meaning |
|---|---|
| `v` | protocol version, `1` |
| `mesh` | first 8 hex chars of SHA-256(mesh key) |
| `from` | sender drone UUID (persisted) |
| `seq` | `boot_count * 2^32 + n`, strictly increasing per process |
| `type` | message type (see below) |
| `term` | sender's current election term |
| `body` | type-specific object |

## Canonical JSON (what gets signed)

Equivalent to Python `json.dumps(obj, sort_keys=True, separators=(',',':'), ensure_ascii=True)`:

- Object keys sorted, ASCII only. No whitespace.
- **Integers only.** Floats/NaN are rejected by every encoder. |n| ≤ 2^53−1.
- Strings: `\"` `\\` `\b` `\f` `\n` `\r` `\t`; other chars < 0x20 and every char > 0x7e as `\uXXXX`
  (lowercase hex, UTF-16 code units, so emoji become surrogate pairs).
- `true`, `false`, `null` as usual.

## Signature and wire form

```
canon = canonical(envelope without "sig")
sig   = hex(HMAC-SHA256(mesh_key, canon))          # 64 lowercase hex chars
wire  = canon[:-1] + ',"sig":"' + sig + '"}'
```

Receiver, in this order (first failure = drop + security event with that reason):

1. `size` — wire ≤ 65 536 bytes
2. `format` — ends with `,"sig":"<64 hex>"}`
3. `mesh` — the wire's last `"mesh":"…"` matches our mesh id. Keys are sorted, so only
   `body` and `from` come before the top-level `mesh`, and nothing after it (`seq`, `sig`,
   `term`, `type`, `v`) can contain that text: a plain text search, no JSON parse. **Not a security event:** another horde on the same Wi-Fi is
   ignored silently and counted only as "N other hordes nearby" (heard in the last
   30 s, D14). Exception: a mesh id our horde used before a key rotation is a
   security drop `oldkey` (a removed drone or an old invite).
4. `sig` — HMAC over `wire[:-74] + "}"` matches (constant-time compare)
5. `json` — parses to an object with the 7 envelope fields of the right types
6. `version` — `v == 1`
7. `mesh` (again, on the parsed envelope) — matches our mesh id
8. `replay` — `seq` inside the sender's 64-wide window and not seen before
9. `term` — `term >= our term` (skipped for `beacon` and `hello`)

Messages from our own UUID are ignored silently (we hear our own broadcasts).

## Message types (M1)

| type | channel | body |
|---|---|---|
| `beacon` | UDP 7701 broadcast, 1 Hz | `{"manifest":{...},"port":7700,"leader":"<uuid or empty>","uptime_s":N}` |
| `election` | UDP + WS | `{"candidate":"<uuid>","score":N}` (term in envelope = claimed term) |
| `hello` | WS drone→leader | `{"manifest":{...}}` |
| `welcome` | WS leader→drone | `{"leader":"<uuid>","ok":true}` or `{"leader":"<uuid>","ok":false,"redirect":"ip:port"}` |
| `heartbeat` | WS drone→leader, 1 Hz | `{"live":{...},"uptime_s":N,"tasks":[["t-3",2],...]}` (running (id, attempt) pairs renew their leases) |
| `state` | WS leader→all, 1 Hz | `{"version":N,"leader":"<uuid>","drones":[...],"mission":{"id","inputs","by"} or null,"tasks":[task,...]}` |
| `leave` | UDP + WS | `{"reason":"..."}` |

## Missions and tasks (M2)

| type | channel | body |
|---|---|---|
| `mission` | WS any→leader | `{"action":"start"\|"stop","id":"sweep","inputs":{...}}` (sender becomes the Commander) |
| `task.assign` | WS leader→assignee | the task (same shape as in `state`); `state` carries it too, this is just faster |
| `task.ack` | WS assignee→leader | `{"id":"t-3","attempt":2}` tool started; lease renewed |
| `task.result` | WS assignee→leader | `{"id","attempt","result":{...}}`; a result whose (id, attempt, sender) is not current is **stale** and discarded (counted) |
| `task.fail` | WS assignee→leader | `{"id","attempt","reason"}`; back to pending, or failed after 3 attempts |
| `note` | WS any→leader | `{"id":"<sender8>-<boot>-<n>","text":"…"}` (≤ 200 chars): a horde message from the Console. The leader keeps the last 5 and shares them in `state.notes` as `{id, from, name, text, age_s}` (leader-local age, no wall clock); each phone shows each id once, as a pop-up only when ≤ 30 s old and not its own |
| `ask` | WS any→leader, leader→AI phone | `{"id":"<sender8>-<boot>-<n>","text":"…"}` (≤ 300 chars; leader→AI phone adds `"to":"<asker id>"`): a goal to be read by an on-device model (D25, experimental, off by default). The leader picks the linked phone offering tool `ai.goal` with the best brain score, gives it 10 s, then the next one |
| `ask.reply` | WS AI phone→leader, leader→asker | `{"id","to","by","intent":{"mission":"<id>\|none","outside":bool}}`, or `"error":"failed"\|"none"`; leader→asker also sends `{"id","to","stage":"routed","by","why"}` first ("Understanding your goal on …"). A reply from a phone the leader already replaced is ignored |

Task: `{"id","mission","role","tool","needs":[consent keys],"input":{...},"assigned":"<uuid or empty>","attempt":N,"lease_ms":3000,"status":"pending|assigned|running|done|failed","retries":N,"reason":"<why>"}`.
Lease deadlines are leader-local monotonic times and never sent; a new leader gives every
adopted lease one fresh period. The Python drone ignores these types in M2 (it offers no tools,
so it is never assigned work; don't let it lead a mission horde).

Later milestones add `frame`, `alert`, `consent`. `revoke`: see below.

## Beacon mission: BLE and SOS (M3)

Radio side (unauthenticated by design: anyone in trouble must be able to call for help):

- **SOS advert** (SOS phone, foreground service): service UUID `6f8b0001-4a1c-4d6e-9c2a-7b3e5d1f0a11`;
  scan response = manufacturer data `0xFFFF` with 8 bytes `[0x11, id×4, battery %, seq hi, seq lo]`.
  `id` is random per SOS (not the drone id); `seq` bumps on every payload change. Advert mode by
  battery: > 50 % low latency, 20–50 % balanced, < 20 % low power with 10 s on / 20 s off.
- **GATT contact** (rescuer → SOS phone, when smoothed RSSI ≥ −80 dBm): read characteristic
  `6f8b0002-…` = JSON `{"id","seq","message","name","battery","fix":{"lat_e6","lon_e6","accuracy_m","age_s"}}`
  (ints only; `age_s` from elapsed-realtime, no wall clock); write characteristic `6f8b0003-…` =
  the rescuer's name (the SOS phone shows "N rescuers reached you").

Inside the horde everything is a normal signed `task.result`:

| tool (role) | `result` |
|---|---|
| `ble.scan` (every drone lending `bluetooth`) | `{"beacons":[{"id","rssi","battery","seq","age_ms"}],"contacts":[{...GATT record,"by","rssi","held_s"}]}` ≤ 1 Hz; contact records are resent until the current leader's state shows `record_seq` ≥ theirs (store-and-forward; `held_s` = how long it waited) |
| `sms.send` (Gateway: SIM + `sms` lent + a number in its Consent sheet) | `{"sms":[{"id","seq","state":"sent"\|"opened","to":"…210"}]}` resent until the leader's Finding shows `sms_seq` ≥ seq; `{"sms_wait":[{"id","reason"}]}` when it could not send yet (retries every 30 s) |

The leader fuses them into one Finding per SOS (`fields.key = "sos:<id>"`, deduped by `(id, seq)`),
with `who, battery, signal, heard_by, place, location_age, delivered, sms_seq, record_seq`.
The phone number never leaves the Gateway phone; only its last 3 digits are shown.
Build flavors: `demo` sends with SmsManager (SEND_SMS declared only there); `store` opens the SMS
app pre-filled and reports `opened`.

## Seek mission: private inputs (M3)

`state` reaches every drone and the unsigned `/view` feed, so the Seek photo and face code never
go there (DEVELOPMENT_NOTES.md D13).

- **Launch.** The Commander's `mission` start carries the photo (base64 JPEG, ≤ 400 px, ≤ 48 000
  chars, so the envelope stays under 64 KB). The leader keeps every `type: photo` input in memory
  and puts only `{"photo": true}` into `state.mission.inputs`.
- **Secrets travel only in `task.assign`.** The direct, signed `task.assign` to the assignee gets an
  extra `secret` object with exactly what its tool needs: `face.embed` → `{photo}`,
  `face.match` → `{code, min}`. The task table in `state` has no secret. Drones keep a secret only
  while they run that task.
- **Enrolment.** `face.embed` (Brain) reports `{code: [128 ints −127…127], faces, ms}` (an
  L2-normalised MobileFaceNet embedding as ints, D2) or `{faces: 0}`. The Brain drops the photo;
  the leader deletes its copy when the code arrives, then hands out `face.match` tasks. Until then
  they stay pending: "waiting for the face code from the Brain".
- **Matching.** `face.match` (Eyes) uses the phone's own camera; frames never leave it. It reports
  only a possible match: `{camera, dets: [["match", similarity %, x, y, w, h]], snap, brain_ms}`,
  where `snap` is a ≤ 320 px crop around that face and the box is in permille of the crop. At most
  one report per second. Similarity = cosine × 100; the mission rule's `min_confidence` (60) is
  sent as `min`.
- **Expiry.** `expires_after_min` runs on a leader-local monotonic timer. `state.mission.expires_in_s`
  carries the time left so a new leader keeps the deadline (no wall clock). On expiry, the mission
  stops and every secret is wiped.
- **Roles.** `exclusive: false` on a singular role (the Seek Brain) lets that drone take multi roles
  too (its camera matches as well), and the RoleCard shows the camera role.
- **Limit.** A new leader after a failover has no photo or code. Running Eyes keep matching; new
  Eyes wait with "no face code here (lost with the old leader): start Seek again".

## Manifest

```json
{"id":"...","name":"Galaxy A73","platform":"android","tools":[],
 "hw":{"ram_gb":8,"cores":8,"camera":true,"mic":true,"gps":true,"ble":true,"telephony":true,
       "sensors":["accelerometer","gyroscope","compass","light","proximity","steps"]},
 "live":{"battery":82,"charging":true,"thermal":"none","load_pct":20,"infer_ms":180,"link":80,"bench":"efficientdet_lite0","still":false},
 "consent":{"camera":false,"mic":false,"location":false,"compute":false,"internet":false,"share_frames":false,"bluetooth":false,"sms":false},
 "leader_eligible":true}
```

`platform` ∈ `android`, `linux`, `web`, `python`, `esp32`. `thermal` ∈ `none`, `light`, `moderate`,
`severe`, `critical`, `emergency`, `shutdown`. `link` is a self-reported 0–100 link quality.
`bench` says how `infer_ms` was measured (`synthetic` until a real model runs).
Predictive handoff (`drone_app/lib/core/drain.dart`), all optional: `tte_s` predicted seconds to
an empty battery, `ttt_s` predicted seconds to thermal throttling (0 = now), `temp_dc` battery
temperature in tenths of °C, `draining` (true = predicted to fail within the handoff threshold:
never leader-eligible, the leader makes it Relay and moves its work) and `drain_why` (the reason
text). The leader's `state` carries `handoff: {n, text}` for the last measured handoff
("A73 predicted empty in ~2 min → Brain moved to J7 Max · 0 s downtime"), so every screen can toast it.
`still`: no movement for 60 s (low-rate accelerometer; stability score). `hw.sensors`: what the
phone has (SensorManager), so a mission can ask for it.
`kx` (Flutter drones): the drone's X25519 public key, base64url without padding, for revoke
key rotation. Made fresh at every start; signed like the rest of the manifest.

## Revoke and key rotation (M3)

1. Any member's Console asks the leader: `revoke` `{"drone": "<id>"}`.
2. The leader makes a new 256-bit mesh key. For every non-dead peer with a `kx` it computes
   `wrap = HKDF-SHA256(X25519(leader, peer), info="hordeos-rekey-v1|<old mesh id>|<peer id>")`
   and seals the new key: `box = ChaCha20-Poly1305(wrap, new key)` →
   `{"n": nonce, "c": ciphertext, "m": mac}` (base64url).
3. The leader sends the removed drone `revoke` `{"drone", "by"}` (a well-behaved app leaves and
   shows "removed by …"), then everyone else, signed with the OLD key:
   `revoke` `{"drone", "by", "kx": "<leader X25519 public>", "keys": {"<peer id>": box, ...}}`.
4. Each follower opens its own box and switches; the leader switches 300 ms later. For 2 s
   after a switch, messages under the old key are still accepted (in flight), except from the
   removed drone (`Drop(revoked)`); the leader also accepts the new key during its 300 ms wait.
5. The mesh id changes with the key (HORDE-9043 → HORDE-09A5), old invites stop working, the
   removed drone's messages fail the HMAC (`Drop(sig)`), its tasks move away ("removed from the
   horde").

Drones without `kx` (Python, ESP32) get no box and drop out on rotation (logged as "not
re-keyed"). A member that could rewrite `kx` values in flight before the revoke (it knew the
old key) could learn the new key: per-device keys from the start are roadmap.

## Election (M1)

Scores are integers 0–1000 (`scores.py` / `scores.dart`, checked by `tests/election_vectors.json`):

```
leader = (35*S_energy + 25*S_uptime + 20*S_link + 10*S_idle + 10*S_stable) / 100   (D11)
brain  = (40*S_speed + 25*S_energy + 15*S_thermal + 10*S_link + 10*S_idle) / 100
S_energy = 1000 if charging, else battery*10, 0 below 15 %
S_uptime = 100 per full minute of uptime, max 1000
S_link   = link*10 (link 0-100: Wi-Fi RSSI -90..-40 dBm on Android)
S_idle   = (100 - load_pct)*10
S_speed  = min(1000, 100000 / max(infer_ms, 100))
S_thermal: none 1000, light 800, moderate 500, severe 200, critical+ 0
S_stable = 500 if live.still (no movement for 60 s; laptop/Pi say still) + 500 if charging
```

Eligible to lead: `leader_eligible`, not `esp32`/`web`, battery > 20 % or charging, `v == 1`.
Fallback (D12): if no known drone is eligible only because of battery, every platform-ok drone
may lead (`can_lead`), so a horde of low-battery phones still elects one.
Expected winner = candidate that can lead with the highest leader score, ties to the lower UUID.

Relay (leader decision, shared as `state.relays`): a drone below 25 % and not charging becomes
Relay (no tool work, its tasks move at once), and leaves Relay at 30 % or when charging.
Below 10 % the Drone screen says "heartbeat only".

| Rule | Behaviour |
|---|---|
| Boot | listen 3 s for an existing leader before claiming |
| Leader lost | nothing from the leader for 3 s (or it said `leave`, or became ineligible) |
| Claim | only the expected winner (in its own view) claims `term + 1` via `election` (UDP + WS) |
| Silent winner | if the expected winner hasn't claimed within 2 s, skip it and recompute |
| Judging a claim | accept if the claimant is eligible and within 50 of our expected winner; while a healthy leader exists, it must beat it by 200 − 50 |
| Announcements | a beacon/state reporting a higher term with a live, eligible leader is always followed (rules 3 and 5; guarantees convergence) |
| Same term, two leaders | the better (score, UUID) stays; the other steps down |
| Preemption | a drone beating the healthy leader by > 200 for 10 s claims `term + 1` |
| Step down | a leader that becomes ineligible (battery ≤ 20 %, not charging) steps down |

Failover time is measured on each drone as (new leader accepted) − (last message from the old
leader), on its own monotonic clock.

## Dashboard feed (`GET /view`, WebSocket)

Read-only, **unsigned** JSON snapshot once per second (Decision D8: browsers on plain-http LAN
origins have no `crypto.subtle`). It never carries the mesh key, the join code or snapshots.

| Field | Content |
|---|---|
| `me`, `name`, `mesh`, `term`, `leader` | the serving drone and the horde it sees |
| `drones` | one row per drone: id, name, ip, port, status, `role` (leader/drone), `task_role` (brain, eyes, standby, commander…), `live`, scores, tools |
| `mission` | `{id, inputs, by}` or null |
| `mission_info` | display text from the mission file: `{title, goal, actions: [{id, label}]}` (absent when no mission) |
| `tasks` | the task table (id, role, tool, assigned, attempt, retries, status, reason, input) |
| `findings` | Findings without snapshots (label, confidence, source, checked_by, clock, status, action_by) |
| `metrics` | online, rejected, last_failover_ms, last_migration_ms (leader-measured: lost drone last heard → first result from the new holder; followers get it in `state.migration`), last_migration (text), term, stale_results, det_fps10, cam_fps10, frames_in, cam_images, frames_dropped, brain_infer_ms, findings |
| `events` | last 60 events of the serving drone |

The Python drone sends the same shape without the mission fields; the dashboard shows "–" for them.

## Web app (`GET /app/…`, M3)

Every Android drone also serves the **Flutter web build of the same app** (no internet needed):
`make webapp` builds it with `--no-web-resources-cdn --base-href /app/` and `tools/pack_webapp.py`
copies it into the APK assets (`assets/webapp/`, not committed; ~21 MB, 39 files). The drone reads
the files through the `hordeos/system` channel (`webFile`) and serves them on port 7700:
`/app` → 301 to `/app/`, `/app/` → `index.html`; paths are URL-decoded once, `..` is refused,
`index.html` / `flutter*.js` / `version.json` are `no-store`, everything else `max-age=3600`.

**Invite link.** The invite QR on the Drone screen is
`http://<this phone's ip>:7700/app/#hordeos://join?…`. A HordeOS phone scans it with Join → Scan QR
(`parseJoinString` accepts the plain, link and percent-encoded forms). An iPhone points its Camera app
at it: Safari opens the web app from the phone, which joins from the address fragment and opens the
Console first. The join string sits in the **fragment**, which browsers never send to the server, so
the key is not in any HTTP request line; it is in the QR itself, as before (anyone who sees the QR
can join, see the security limits in the README).

The browser drone is a normal signed member (`platform: web`): WebSocket client only, never leader,
never Relay, no tools; it can launch missions and press Finding actions (`finding.action`).

## Several hordes on one Wi-Fi (D14)

Two hordes on the same network hear each other's UDP beacons. The mesh id is checked
before the HMAC (step 3 above), so the other horde's messages cost no HMAC and do not
show up as "Blocked msgs". The dashboard and Console instead say "N other hordes nearby";
the event log has one line per new horde ("Another horde nearby (HORDE-1A8D, ip): ignoring
its messages"). Limit: an outsider who writes a made-up mesh id into a forged message is
therefore ignored silently instead of counted; it is still never accepted. Forgeries that
use our mesh id (`tools/rogue_sender.py` learns it from our beacons) are counted as before.
