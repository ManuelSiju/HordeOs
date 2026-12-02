# HordeOS design system

Source: the UI/UX prototype **v1.1** (`hordeos_ui_prototype_v1.1.html`, kept outside the repo;
drop it into `docs/design/` to version it). This file is the binding summary. Where the
prototype and this file differ, this file wins, and every difference is listed under
"Deviations from the prototype" with its reason.

Structure (screens, overlays, missions as data) is in CLAUDE.md section 9.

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
| Standby (in a horde, no mission yet) | `#FAFAFA` | circle-dot |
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
(real values: Wi-Fi IP, BLE advertising support, battery) → name → join code + **Join horde**
(primary, white) → **Create new horde** (outline) → privacy line. Later: **Scan QR to join**
(M2, becomes primary) and the orange **SOS beacon (no join)** button at the bottom (M3, Beacon).

**Drone:** StatusBar (connection dot, HORDE-xxxx, online count, LEADER badge, battery, invite)
→ RoleCard (ACTIVE ROLE, role icon, role name 42 in role colour, reason, two key numbers 32)
→ LiveSurface (fills the rest; per mission `live_surface`) → LendingPill + **Leave**.

**Console (phone):** command bar (Console + mission badge, online / internet, **Mission** button)
→ node grid (PhoneNodes, 3 columns, last failover) → Findings feed (FindingCards, urgent first).
**Console (wide ≥ 900 px):** metric tiles row → live mesh map → 2-minute timeline (left 8/12);
mission plan with reasons + event log (right 4/12); critical finding banner on top.

**Overlays:** Consent sheet (toggles, all OFF, "Lending nothing: SOS still works"), Mission
launcher (MissionTiles 2 × 2, generic form for the chosen mission's inputs, Deploy), Finding
takeover (label + confidence badge, reference vs evidence image side by side, place, source,
actions).

**Utility sheet (not a mission overlay):** Invite: join code + dashboard URL (+ QR in M2),
opened from the StatusBar. Shown only on the device itself.

## App icon

Three nodes in a triangle (geometric mesh mark), `#FAFAFA` on `#09090B` or inverted. No gradients,
no emoji. Code: `HordeMark` widget; launcher icon in M4.

## Deviations from the prototype (and why)

| Prototype | HordeOS | Why |
|---|---|---|
| Failover "142 ms" / "118 ms", "18.4 FPS", "NPU 4 TOPS" | Only measured numbers (failover ≈ 2.7–3.1 s on our phones); unknown = "—" | CLAUDE.md: never claim what we haven't measured |
| "peer-to-peer Wi-Fi Direct" | "local Wi-Fi" | We use a router or hotspot; Wi-Fi Direct is a non-goal |
| "Sector B rubble", "thermal & visual match" | Place = drone/zone names only, no thermal | No event or place names in the UI; we have no thermal sensor |
| Join QR in the dashboard empty state | Dashboard says "Open Invite on a horde phone to get the join code" | The dashboard feed is unauthenticated; a QR there would hand the mesh key to anyone who opens the URL |
| Google Fonts (Inter, JetBrains Mono) | Geist / Geist Mono bundled in the app; system fonts in the dashboard | Zero internet at runtime |
| Tailwind compiled into the page | Hand-written CSS with the same tokens | Dashboard rule: small vanilla file, readable without a toolchain |
| Consent sheet: 5 toggles | 8 toggles (adds share frames, Bluetooth, SMS) | Protocol consent keys (CLAUDE.md section 5) |
| Mission inputs in the prototype's missions.json | `missions/*.yaml` are the source of truth | Missions are data |
| SOS button and Scan QR on Join | Shown only once they work (M3 / M2) | Never present a stub as a feature |
| Event times as clock time | Clock time for display only; logic uses monotonic timers | No wall-clock dependence |
