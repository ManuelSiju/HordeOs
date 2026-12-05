# HordeOS design system

Source: the UI/UX prototype **v1.2** (`hordeos_ui_prototype_v1.2.html`, kept outside the repo;
drop it into `docs/design/` to version it). v1.2 replaced v1.1's invented demo data with the
real device fleet and realistic numbers, and added drone states, the goal bar, the Gateway
outbox, the SOS and Finder surfaces and plain-language overlay copy. This file is the binding summary. Where the
prototype and this file differ, this file wins, and every difference is listed under
"Deviations from the prototype" with its reason.

Structure (screens, overlays, missions as data) is in DEVELOPMENT_NOTES.md section 9.

## Stack

| Where | What |
|---|---|
| Flutter app | `shadcn_ui` 0.59 (shadcn/ui port: ShadButton, ShadInput, ShadBadge, ShadSheet, ShadToast, ShadSwitch, ShadProgress), `flutter_animate` 4.5 (motion), Lucide icons (re-exported by shadcn_ui), Geist + Geist Mono fonts (bundled inside shadcn_ui, so they work offline) |
| HTML dashboard | single file, vanilla JS, hand-written CSS using the same tokens; no Tailwind, no build step, no web fonts (system-ui / ui-monospace) |

## Tokens

Base (shadcn zinc dark, OLED-friendly, high contrast on video):

| Token | Hex | Use |
|---|---|---|
| bg | `#09090B` | page background |
| surface | `#111114` | cards |
| elevated | `#18181B` | sheets, popovers, pills |
| border | `#27272A` | 1 px hairlines |
| border-strong | `#3F3F46` | hover / focus |
| fg | `#FAFAFA` | primary text, primary buttons |
| muted | `#A1A1AA` | secondary text |
| subtle | `#71717A` | timestamps, hints |

Roles (9 hues + alert). **Colour is never the only cue:** every role always shows its icon and
its name, so colour-blind viewers and a grainy demo video can still tell roles apart.

| Role | Hex | Lucide icon |
|---|---|---|
| Leader (badge on top of a role) | `#FACC15` | crown |
| Brain | `#A78BFA` | cpu |
| Eyes | `#22D3EE` | eye |
| Ears | `#F472B6` | mic |
| Gateway | `#34D399` | globe |
| Relay | `#94A3B8` | repeat-2 |
| Sentinel | `#60A5FA` | shield |
| Commander | `#FAFAFA` | terminal |
| Beacon | `#FB923C` | radio |
| Standby (in a horde, no mission yet) | `#A1A1AA` (muted) | circle-dot |
| **Alert red** | `#EF4444` | triangle-alert. **Reserved** for alerts, high-priority findings and destructive actions. |

Status: ok `#34D399`, warn `#F59E0B`, dead `#52525B`.

Code: `drone_app/lib/ui/theme.dart` (`HordeColors`, `HordeRole`, `HordeType`), dashboard `:root` variables.

## Type (Flutter logical px = CSS px)

| Style | Size | Weight / font |
|---|---|---|
| Role name | **42** | 800, Geist |
| Key numbers | **32** (24 in metric tiles) | 700, Geist Mono, tabular figures |
| Screen title | 28 | 700 |
| Body / controls | **16 floor** | Geist |
| Metadata (timestamps, labels, badges) | **14 floor** | Geist Mono |

Nothing on a phone is smaller than 14; body copy is 16+.

## Motion

- Role change: **420 ms** card flood (scale 0.985 → 1 + glow in the role colour), haptic pulse,
  one-line ReasonToast ("You are now Relay: battery 14 %"). Never longer than 600 ms.
- Node join: 420 ms pop. Toasts: max 3 on screen, 3.4 s each.
- **Relay never animates** (dimmed to 72 %, zero continuous motion) to save battery.
- Continuous flow lines only on the wide Console mesh map, never on phones, never on links
  to Relay nodes.
- `prefers-reduced-motion` / Android "remove animations" → all motion off.

## Screens (prototype layouts, portrait 360 × 780 dp; also 375 × 667 iPhone 8, 360 × 760 Oppo)

**Join:** mark + "HordeOS" + OFFLINE MESH badge → title "Join nearby compute" → Device check card
(real values only: Wi-Fi IP, BLE advertising support, battery; later camera / mic / RAM / measured
ms per frame) → primary action → **Create new horde** (outline) → privacy line → orange
**SOS BEACON (NO JOIN)** button pinned at the bottom with "Broadcasts low-power rescue ping
immediately" (M3, Beacon). Primary action: today name + join code + **Join horde**; from M2
**Scan QR to join** becomes primary and the code field moves behind "Enter code instead".

**Drone:** StatusBar (connection dot, HORDE-xxxx · online count, LEADER badge, battery, invite)
→ optional state banner → RoleCard (ACTIVE ROLE, role icon, role name 42 in role colour, reason,
two key numbers 32) → LiveSurface (fills the rest; per mission `live_surface`) → LendingPill
(tap = Consent sheet) + **Leave**.

Drone state banners (generic, every role):

| State | Banner | Dot |
|---|---|---|
| Normal | none | green |
| Waiting for task | "Waiting for a task from the leader"; surface shows role icon + "Ready: this phone joins the next task that needs a <role>" | green |
| Reconnecting | amber "Reconnecting to the horde…" (leader lost, election running) | amber |
| Low battery | amber "Battery N %: you will switch to Relay below 25 %" (with the role engine, M3) | green |

Live surfaces (`live_surface` in the mission YAML):

| Value | Shows |
|---|---|
| `camera_boxes` / `face_boxes` | "LIVE CAMERA · <MISSION>" + where frames go ("TO BRAIN A73" / "MATCHED ON PHONE"), boxes with label + confidence |
| `sound_level` | "SOUND LEVEL · LIVE" bars + "Listening for "help". Only keyword hits leave this phone." |
| `signal_finder` | "SIGNAL FINDER" COLD / WARM / HOT meter from the rescuer's own smoothed RSSI, who sent the SOS, battery, last fix age. RoleCard shows **Finder** in Beacon orange (YAML `label` / `hue`) |
| `sos` | the SOS phone: big orange "SOS ON" block, sending since, heard by N rescuers, sent outside (SMS status), last location age, optional message field, **Hold to cancel SOS** (3 s hold). StatusBar reads "SOS · no horde needed"; no Leave, no LEADER badge |
| `outbox` | Gateway: "OUTBOX · TO THE OUTSIDE WORLD" rows (SMS, web relay, waiting) + "Messages are kept until they get out." |
| `none` | role idle: Standby shows the horde (nodes, term, rejected) and events; Relay shows "Saving power: passing messages only" at 72 % opacity, no motion |

LendingPill copy: "Compute lent to Sweep · 2 cameras", "Camera lent to Brain (A73)", "Mic: keywords
only, no audio leaves", "Signal shared: SMS + web relay", "Relaying messages only", "Bluetooth scan
lent to Beacon", "SOS on · everything else stopped", "Lending nothing".

**Console (phone):** command bar (Console + mission badge, "N online · no internet", QR button =
Invite, **Mission** button) → goal bar ("Describe a goal…" + **Plan**: the mission-pack planner
matches YAML `keywords`, then opens the Mission launcher to confirm) → Horde nodes (PhoneNodes,
3 columns, "Failover: <last measured>") → Findings feed ("N new", FindingCards, urgent first).

**Console (wide ≥ 900 px) / HTML dashboard:** header (HORDE-xxxx, mission badge, "Mesh active · N
devices · self-healing", INTERNET: OFF pill, clock, **Launch mission**) → critical finding banner
→ metric tiles (Devices online, AI frames/s, Last failover, Findings, Blocked msgs) → live mesh
map → 2-minute timeline ("Dip at node loss · recovered in X s") on the left 8/12; Active mission
plan (YAML `goal` + one row per task: task, phone, reason) and Live event log (newest first) on
the right 4/12. Dashboard states: normal, empty (one drone: "Waiting for others to join"),
reconnecting (amber "Switching to another phone…"), phone browser (stacked, no flow animation).

Event text is plain language with the reason: "Galaxy A73 elected Leader: charging, best score",
"Galaxy A73 → Relay: unplugged, battery 23 %", "Blocked: fake alert with no valid signature
(from 192.168.43.88)".

**Overlays**

- **Consent sheet** "What this phone lends": "Nothing is shared until you turn it on. Turn
  anything off at any time to stop lending it. SOS always works." Rows (all OFF): Camera ("Lets
  the horde use this camera"), Microphone ("Listens for words like "help"; audio never leaves the
  phone"), Processing ("Runs AI work for other phones"), Location ("Adds your location to findings
  during a mission"), Internet sharing ("Sends messages out if this phone has signal"), Send
  camera frames ("If this phone is too slow, a stronger phone may process its frames"), plus
  Bluetooth and SMS. Save toast: "Lending N of M" or "Lending nothing: SOS still works".
- **Mission launcher** "Start a mission": MissionTiles 2 × 2 (`title` + `subtitle`), the chosen
  mission's inputs as generic fields (photo field: "Take photo or choose from gallery" + "Photo
  check: one clear face ✓"), "<Mission> needs no setup" when `inputs` is empty, the YAML `privacy`
  text, **Start <Mission>**.
- **Finding** (card in the feed; takeover titled "<Mission> · new finding"): tag + confidence,
  evidence (snapshot / reference vs crop side by side / signal meter), label, detail (source,
  checked by, place, time), YAML `finding.note`, the YAML actions as buttons. Beacon cards use
  the Beacon orange border instead of alert red.

**Utility sheet (not a mission overlay):** Invite: QR (M2) + join code + dashboard URL + "N
devices joined" + "The code carries the horde key, so share it only with people you trust."
Opened from the StatusBar / Console QR button. Shown only on the device itself.

## App icon

Three nodes in a triangle (geometric mesh mark), `#FAFAFA` on `#09090B` or inverted. No gradients,
no emoji. Code: `HordeMark` widget; launcher icon in M4.

## Deviations from the prototype (and why)

| Prototype | HordeOS | Why |
|---|---|---|
| Example numbers ("3.2 s" failover, "4.8 fps", "180 ms/frame", "-58 dBm") | Only measured numbers (failover ≈ 2.5–3.2 s on our phones); unknown = "—" | DEVELOPMENT_NOTES.md: never claim what we haven't measured |
| "Person found near the river bank", "north fence" | Place = drone / zone names only | No event or place names in the UI |
| Join QR in the dashboard empty state | Dashboard says "Open Invite on a horde phone to get the join code" | The dashboard feed is unauthenticated; a QR there hands the mesh key to anyone who opens the URL |
| Short invite code "HX7K-2931" | QR + full join string; short text = horde name only | A short code cannot carry a 256-bit key |
| Control Room (remote, read-only, "via Gateway, synced 40 s ago") | Not built; roadmap | Needs internet and an outside server; the horde must work with zero internet |
| "Walk closer (simulate)", demo-moment buttons | Not in the app | Prototype controls only; every feature shown must actually run |
| Google Fonts (Inter, JetBrains Mono) | Geist / Geist Mono bundled in the app; system fonts in the dashboard | Zero internet at runtime |
| Tailwind compiled into the page | Hand-written CSS with the same tokens | Dashboard rule: small vanilla file, readable without a toolchain |
| Consent sheet: 6 toggles | 8 toggles (adds Bluetooth, SMS) | Protocol consent keys (DEVELOPMENT_NOTES.md section 5) |
| Mission data in the prototype's missions.json | `missions/*.yaml` are the source of truth (aligned to v1.2: inputs, taglines, actions, keywords) | Missions are data |
| Beacon launcher with no inputs | Two optional inputs (SMS number, HTTP endpoint) | The Gateway needs to know where to send; the mission works with both empty |
| SOS button, Scan QR, goal bar, state banners for roles | Shown only once they work (QR + goal bar M2, SOS M3, low-battery banner with the role engine) | Never present a stub as a feature |
| Event times as clock time | Clock time for display only; logic uses monotonic timers | No wall-clock dependence |
