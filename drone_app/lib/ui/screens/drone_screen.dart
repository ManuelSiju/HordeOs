// Drone screen (docs/OWNER_GUIDE.md "UI and design"): what every device shows while in a horde.
// StatusBar, RoleCard, LiveSurface, LendingPill, Leave. Layout from the UI/UX
// prototype v1.1. In M1 there are no missions yet, so the role is Standby and the
// live surface (`none`) shows the horde and the event log.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app_state.dart';
import '../../tools/ble_view.dart';
import '../../core/drone.dart';
import '../overlays/confirm_sheet.dart';
import '../plain_event.dart';
import '../../platform/hotspot.dart' show wifiQr;
import '../theme.dart';
import '../overlays/consent_sheet.dart';
import '../overlays/finding_takeover.dart';
import '../widgets/event_row.dart';
import '../widgets/horde_radar.dart';
import '../../tools/presence.dart';
import '../widgets/lending_pill.dart';
import '../widgets/live_surface.dart';
import '../widgets/metric_tile.dart';
import '../widgets/phone_node.dart';
import '../widgets/reason_toast.dart';
import '../widgets/role_card.dart';
import '../widgets/status_bar.dart';

class DroneScreen extends StatefulWidget {
  const DroneScreen({super.key, required this.app});
  final AppState app;

  @override
  State<DroneScreen> createState() => _DroneScreenState();
}

class _DroneScreenState extends State<DroneScreen> {
  String? _lastLeader;
  int _handoffSeen = -1;
  bool _showEvents = false;

  @override
  void initState() {
    super.initState();
    widget.app.newFinding.addListener(_onFinding);
    widget.app.takeover.addListener(_onTakeover);
  }

  @override
  void dispose() {
    widget.app.newFinding.removeListener(_onFinding);
    widget.app.takeover.removeListener(_onTakeover);
    super.dispose();
  }

  /// High-priority Finding (call for help, SOS, a match): full screen on every
  /// phone, not only on the Console, with who saw/heard it and where.
  void _onTakeover() {
    final id = widget.app.takeover.value;
    if (id == null || !mounted) return;
    widget.app.takeover.value = null;
    showFindingTakeover(context, widget.app, id);
  }

  void _onFinding() {
    final d = widget.app.drone;
    final f = d?.findings[widget.app.newFinding.value ?? ''];
    if (!mounted || f == null) return;
    if (f.high) return; // shown full screen (_onTakeover)
    final what = f.fields.length > 1 ? f.label : '${f.label} (${f.confidence} %)';
    final where = '${f.fields['place'] ?? ''}';
    showReasonToast(context, 'New finding: $what', where.isEmpty ? 'Open the Console to act on it.' : where,
        color: HordeColors.alert);
  }

  void _maybeToast(Drone d) {
    final leader = d.leader;
    if (_lastLeader == null) {
      _lastLeader = leader;
      return;
    }
    if (leader == _lastLeader || leader.isEmpty) return;
    _lastLeader = leader;
    final mine = leader == d.id;
    final last = d.events.all.reversed.where((e) => e.kind == 'election').firstOrNull;
    final p = last == null ? null : plainEvent(last);
    final reason = p == null ? '' : [p.why, p.effect].where((x) => x.isNotEmpty).join(' · ');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showReasonToast(
        context,
        mine ? 'You are now Leader' : 'Leader is now ${d.display(leader)}',
        reason,
        color: HordeColors.leader,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final d = app.drone!;
    _maybeToast(d);
    _handoffSeen = toastHandoff(context, _handoffSeen, d.handoffN, d.lastHandoff);
    final live = d.profile.live;
    final rows = d.droneViews();
    final online = rows.where((r) => r['status'] == 'alive').length;
    final electing = d.leader.isEmpty || d.electionSince != null;
    final (roleKey, roleReason) = d.roleOf(d.id);
    final mission = d.activeMission;
    // A mission may rename a task role (Beacon: `default` -> "Finder", orange).
    // (Relay/Standby/Commander are not mission roles: never take `default`'s look.)
    final mRole = const {'standby', 'commander', 'relay'}.contains(roleKey) ? null : mission?.role(roleKey);
    final role = HordeRole.display(roleKey, label: mRole?.label, hue: mRole?.hue);
    final reason = d.leader.isEmpty
        ? 'Electing a leader…'
        : roleKey == 'relay'
        ? '${roleReason[0].toUpperCase()}${roleReason.substring(1)}'
        : mission == null
        ? (d.isLeader
              ? 'Leading the horde. Waiting for a mission.'
              : 'Waiting for a mission. Leader: ${d.display(d.leader)}')
        : '${mission.title}: $roleReason';
    final battery = live['battery'] as int? ?? 100;
    final charging = live['charging'] == true;
    final lowBattery = !kIsWeb && live['charging'] != true && battery < Drone.relayIn;
    final metrics = _roleMetrics(d, roleKey, online);
    // Mission running but no task here: say so (banner + Ready surface).
    final waiting = mission != null && !electing && roleKey == 'standby';
    final surface = mRole?.liveSurface ?? 'none';

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            StatusBar(
              hordeName: app.hordeName,
              online: online,
              isLeader: d.isLeader,
              battery: live['battery'] as int? ?? 0,
              charging: live['charging'] == true,
              hasLeader: !electing,
              onInvite: d.transport.canServe ? () => _showInvite(context) : null,
              tteS: live['tte_s'] as int?,
              onBatteryLongPress: () {
                final on = d.toggleSimulatedDrain();
                showReasonToast(
                  context,
                  on ? 'Simulated drain started (debug)' : 'Simulated drain stopped',
                  on
                      ? 'Predicted empty in ${d.handoffBeforeS + 10} s; work is handed over below ${d.handoffBeforeS} s.'
                      : 'Back to the real battery prediction.',
                );
              },
            ),
            // Drone state banner (prototype v1.2): only states that are real today.
            if (electing)
              _StateBanner(
                text: d.lostLeader != null
                    ? '${d.display(d.lostLeader!.$1)} lost · electing a new leader…'
                    : 'Looking for the horde…',
              )
            else if (d.linkTrouble.isNotEmpty)
              _StateBanner(text: d.linkTrouble, color: HordeColors.alert)
            else if (lowBattery)
              _StateBanner(
                text: battery < Drone.heartbeatOnly
                    ? 'Battery $battery % · plug in now'
                    : 'Battery $battery % · relay only · plug in',
                color: HordeColors.warn,
              )
            else if (waiting)
              _StateBanner(
                text: d.isLeader ? 'No task for this phone yet' : 'Waiting for a task from the leader',
                color: HordeColors.muted,
              ),
            // This phone is the horde's Wi-Fi: say so, and warn while it is not charging
            // (hosting drains the battery; a charging phone should host).
            if (app.hosting?.ssid != null)
              _StateBanner(
                text: 'Hosting horde Wi-Fi “${app.hosting!.ssid}”'
                    '${charging ? '' : battery < 40 ? ' · battery $battery % · plug in' : ' · plug in'}',
                color: !charging && battery < 40 ? HordeColors.warn : HordeColors.gateway,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: RoleCard(role: role, reason: reason, metrics: metrics),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LiveSurface(
                  kind: surface,
                  role: role,
                  missionTitle: mission?.title,
                  waiting: waiting,
                  idle: _HordeSurface(
                    drone: d,
                    rows: rows,
                    showEvents: _showEvents,
                    onToggle: (v) => setState(() => _showEvents = v),
                    multicastOk: app.multicastOk,
                    onConsole: () => app.showConsole(true),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: LendingPill(text: _lendingText(d, roleKey), onTap: () => showConsentSheet(context, app)),
                  ),
                  const SizedBox(width: 10),
                  // A role surface (camera, signal finder...) hides the horde panel and
                  // its Console button: keep a way to the Findings and their actions.
                  if (surface != 'none') ...[
                    ShadButton.outline(
                      height: 48,
                      width: 52,
                      onPressed: () => app.showConsole(true),
                      child: const Icon(LucideIcons.layoutDashboard, size: 20, semanticLabel: 'Console'),
                    ),
                    const SizedBox(width: 10),
                  ],
                  ShadButton.outline(
                    height: 48,
                    leading: const Icon(LucideIcons.logOut, size: 18),
                    onPressed: () async {
                      final go = await confirmSheet(
                        context,
                        title: 'Leave ${app.hordeName}?',
                        effects: leaveEffects(d),
                        action: 'Leave',
                      );
                      if (go) await app.leave();
                    },
                    child: const Text('Leave', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Two real numbers for the RoleCard, per role. "—" until measured.
  List<RoleMetric> _roleMetrics(Drone d, String role, int online) {
    final live = d.profile.live;
    String fps(Object? x10) => x10 is int ? (x10 / 10).toStringAsFixed(1) : '—';
    switch (role) {
      case 'brain':
        return [
          RoleMetric(fps(live['det_fps10']), 'FRAMES/S'),
          RoleMetric(live['bench'] == 'efficientdet_lite0' ? '${live['infer_ms']}' : '—', 'MS/FRAME'),
        ];
      case 'eyes' when live.containsKey('face_fps10'): // Seek: checked here, nothing sent unless it matches
        return [
          RoleMetric(fps(live['face_fps10']), 'CHECKS/S'),
          RoleMetric('${live['matches_sent'] ?? 0}', 'MATCHES SENT'),
        ];
      case 'eyes':
        return [
          RoleMetric(fps(live['cam_fps10']), 'FPS SENT'),
          RoleMetric('${live['cam_skipped'] ?? 0}', 'NO MOTION, SKIPPED'),
        ];
      case 'default' when d.activeMission?.id == 'beacon':
        final heard = BleView.beacons.value;
        return [
          RoleMetric('${heard.length}', 'SOS HEARD'),
          RoleMetric(heard.isEmpty ? '—' : '${heard.first.rssi.round()} dBm', 'STRONGEST'),
        ];
      default:
        return [
          RoleMetric('$online', 'PHONES'),
          RoleMetric('${d.findings.items.where((f) => f.status == 'new').length}', 'NEW FINDINGS'),
        ];
    }
  }

  /// What is lent right now, in words (docs/OWNER_GUIDE.md "UI and design": persistent LendingPill).
  String _lendingText(Drone d, String role) {
    final m = d.activeMission;
    if (role == 'eyes') {
      final to = d.table.all.where((t) => t.active && t.assigned == d.id && t.role == 'eyes').firstOrNull;
      final brain = to == null ? null : d.table['${to.input['to']}'];
      final who = brain == null || !brain.active
          ? 'the Brain'
          : 'Brain (${d.display(brain.assigned).replaceAll(' (me)', '')})';
      return 'Camera lent to $who';
    }
    if (role == 'brain') {
      final cams = d.table.all.where((t) => t.active && t.role == 'eyes').length;
      return 'Compute lent to ${m?.title ?? 'the horde'} · $cams camera${cams == 1 ? '' : 's'}';
    }
    final lent = [
      for (final r in consentRows)
        if (d.profile.consent[r.$1] == true) r.$2.toLowerCase(),
    ];
    return lent.isEmpty ? 'Lending nothing' : 'Lending ${lent.join(', ')}';
  }

  void _showInvite(BuildContext context) {
    final app = widget.app;
    final join = app.joinString();
    final link = app.inviteLink();
    final url = app.dashboardUrl();
    showShadSheet<void>(
      context: context,
      side: ShadSheetSide.bottom,
      builder: (ctx) => ShadSheet(
        title: Text('Invite to ${app.hordeName}', style: HordeType.heading),
        description: Text(
          'The join code is a password: it contains the mesh key. Share it only with people you trust.',
          style: HordeType.bodyMuted,
        ),
        actions: [
          ShadButton(
            leading: const Icon(LucideIcons.copy, size: 18),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: join));
              Navigator.pop(ctx);
            },
            child: const Text('Copy join code'),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (app.hosting?.ssid != null) ...[
                // Step 1 for phones without HordeOS (iPhone): join the horde Wi-Fi with
                // the Camera app. HordeOS phones skip it: the join QR carries the Wi-Fi.
                Text('1. Join the horde Wi-Fi “${app.hosting!.ssid}”', style: HordeType.body),
                const SizedBox(height: 6),
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                    child: QrImageView(
                        data: wifiQr(app.hosting!.ssid!, app.hosting!.pass ?? ''), size: 180, backgroundColor: Colors.white),
                  ),
                ),
                Center(child: Text('Password: ${app.hosting!.pass}', style: HordeType.meta)),
                const SizedBox(height: 12),
                Text('2. Join the horde', style: HordeType.body),
                const SizedBox(height: 6),
              ],
              // QR of the join code: scan it with HordeOS on another phone
              // (Join → Scan QR). Shown only in the app, never on the dashboard.
              Center(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                  child: QrImageView(data: link, size: 240, backgroundColor: Colors.white),
                ),
              ),
              const SizedBox(height: 8),
              Center(
                child: Text(
                  'Phones: Join → Scan QR\niPhone: Camera app → Console',
                  textAlign: TextAlign.center,
                  style: HordeType.meta,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: HordeColors.background,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: HordeColors.border),
                ),
                child: SelectableText(join, style: HordeType.meta.copyWith(color: HordeColors.text)),
              ),
              if (url != null) ...[
                const SizedBox(height: 14),
                Text('DASHBOARD (ANY PHONE BROWSER ON THIS WI-FI)', style: HordeType.label),
                const SizedBox(height: 4),
                SelectableText(url, style: HordeType.heading),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Amber banner under the StatusBar for transient drone states (reconnecting).
class _StateBanner extends StatelessWidget {
  const _StateBanner({required this.text, this.color = HordeColors.warn});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        border: Border.all(color: color.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: HordeType.body.copyWith(color: color, fontWeight: FontWeight.w500),
      ),
    );
  }
}

/// Idle live surface: Horde (metrics + node grid) or Events.
class _HordeSurface extends StatelessWidget {
  const _HordeSurface({
    required this.drone,
    required this.rows,
    required this.showEvents,
    required this.onToggle,
    required this.multicastOk,
    required this.onConsole,
  });

  final VoidCallback onConsole;
  final Drone drone;
  final List<Map<String, Object?>> rows;
  final bool showEvents;
  final ValueChanged<bool> onToggle;
  final bool multicastOk;

  @override
  Widget build(BuildContext context) {
    final rejected = drone.rejected.values.fold<int>(0, (a, b) => a + b);
    rows.sort((a, b) {
      final la = a['role'] == 'leader' ? 0 : 1;
      final lb = b['role'] == 'leader' ? 0 : 1;
      if (la != lb) return la - lb;
      return '${a['name']}'.compareTo('${b['name']}');
    });
    final events = drone.events.all.reversed.toList();
    final nowMs = (drone.now() * 1000).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          child: Row(
            children: [
              _Tab(label: 'HORDE', active: !showEvents, onTap: () => onToggle(false)),
              const SizedBox(width: 8),
              _Tab(label: 'EVENTS', active: showEvents, onTap: () => onToggle(true)),
              const Spacer(),
              ShadButton.outline(
                size: ShadButtonSize.sm,
                height: 36,
                leading: const Icon(LucideIcons.layoutDashboard, size: 16),
                onPressed: onConsole,
                child: const Text('Console'),
              ),
            ],
          ),
        ),
        Expanded(
          child: showEvents
              ? EventList(events: events, nowMs: nowMs)
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  children: [
                    HordeRadar(
                      drone: drone,
                      members: radarMembers(drone, rows, rssi: Presence.instance.rssi),
                      myRole: HordeRole.of(
                        drone.isLeader && drone.roleOf(drone.id).$1 == 'standby' ? 'leader' : drone.roleOf(drone.id).$1,
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Findings: tap to act on them in the Console. Blocked (forged / replayed)
                    // messages only show up when there are any.
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: onConsole,
                              child: MetricTile(
                                label: 'Findings',
                                value: '${drone.findings.items.length}',
                                color: drone.findings.items.isNotEmpty ? HordeColors.alert : HordeColors.text,
                              ),
                            ),
                          ),
                          if (rejected > 0) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: GestureDetector(
                                onTap: () => showRejected(context, drone),
                                child: MetricTile(label: 'Blocked messages', value: '$rejected', color: HordeColors.warn),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    GridView.count(
                      crossAxisCount: 2,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: 1.45, // room for "~2 min left" under the battery
                      children: [for (final r in rows) PhoneNode(row: r)],
                    ),
                    if (rows.length == 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          'Looking for other phones on this Wi-Fi… Tap the QR icon to invite.',
                          style: HordeType.bodyMuted,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    if (!multicastOk)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          'Multicast lock unavailable: broadcasts may be dropped.',
                          style: HordeType.body.copyWith(color: HordeColors.warn),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return active
        ? ShadButton(size: ShadButtonSize.sm, height: 36, onPressed: onTap, child: Text(label))
        : ShadButton.ghost(size: ShadButtonSize.sm, height: 36, onPressed: onTap, child: Text(label));
  }
}
