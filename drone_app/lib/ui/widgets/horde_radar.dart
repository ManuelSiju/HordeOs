// Horde radar (D23) on the Drone screen, in two plain forms:
//  - Outdoors (this phone and a member both have GPS within 30 m, fresh): a
//    north-up radar. You are the middle, your arrow is where this phone points;
//    each member is a role-coloured dot at its GPS direction + distance, with its
//    own facing arrow; rings are labelled in metres.
//  - Indoors (GPS too rough): no map, because there is no direction to draw. A
//    list "Nearby phones" with a Bluetooth signal bar and very close / nearby /
//    farther away (never metres), and members not heard at all.
// Updates once a second (no continuous animation). Tap a member for name, role,
// battery, where, last update.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/drone.dart';
import '../../core/geo.dart';
import '../../tools/presence.dart';
import '../theme.dart';
import 'compass_dial.dart';

class RadarMember {
  RadarMember({
    required this.id,
    required this.name,
    required this.role,
    required this.fix,
    required this.heading,
    required this.battery,
    required this.ageS,
    this.distanceM,
    this.bearing,
    this.band,
  });
  final String id;
  final String name;
  final HordeRole role;
  final Fix? fix;
  final int? heading;
  final int? battery;
  final int ageS; // since this phone last heard it
  final double? distanceM;
  final double? bearing;
  final String? band; // indoor: near / medium / far by Bluetooth signal
}

/// Members as the radar sees them, from the Drone screen's rows (droneViews).
List<RadarMember> radarMembers(Drone d, List<Map<String, Object?>> rows, {Map<String, int> rssi = const {}}) {
  final meFix = Fix.fromLive(d.profile.live['geo']);
  final out = <RadarMember>[];
  for (final r in rows) {
    if (r['self'] == true || r['status'] != 'alive') continue;
    final live = (r['live'] as Map?)?.cast<String, Object?>() ?? const {};
    if (r['platform'] == 'web') continue; // browsers have no GPS here
    final id = '${r['id']}';
    final fix = Fix.fromLive(live['geo']);
    final outdoor = meFix != null && meFix.good && fix != null && fix.good;
    final peer = d.peers[id];
    final role = HordeRole.display('${r['task_role'] ?? 'standby'}',
        label: r['role_label'] as String?, hue: r['role_hue'] as String?);
    final s = rssi[id];
    out.add(RadarMember(
      id: id,
      name: '${r['name']}',
      role: r['role'] == 'leader' && role.key == 'standby' ? HordeRole.of('leader') : role,
      fix: fix,
      heading: live['hdg'] as int?,
      battery: live['battery'] as int?,
      ageS: peer == null ? 0 : (d.now() - peer.heard()).round(),
      distanceM: outdoor ? distanceM(meFix, fix) : null,
      bearing: outdoor ? bearingDeg(meFix, fix) : null,
      band: s == null ? null : rssiBand(s),
    ));
  }
  return out;
}

class HordeRadar extends StatelessWidget {
  const HordeRadar({super.key, required this.drone, required this.members, required this.myRole});
  final Drone drone;
  final List<RadarMember> members;
  final HordeRole myRole;

  void _detail(BuildContext context, RadarMember m) {
    final where = m.distanceM != null
        ? '${formatDistance(m.distanceM!)} away (GPS ±${m.fix!.accM} m)'
        : m.band != null
            ? '${m.band} (Bluetooth signal; no direction indoors)'
            : (m.fix == null ? 'unknown: location not lent' : 'unknown: not heard over Bluetooth, GPS too rough');
    showShadDialog<void>(
      context: context,
      builder: (ctx) => ShadDialog(
        title: Text(m.name),
        actions: [ShadButton.outline(child: const Text('Close'), onPressed: () => Navigator.of(ctx).pop())],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('Role: ${m.role.name}', style: HordeType.body.copyWith(color: m.role.color)),
            Text('Battery: ${m.battery == null ? '—' : '${m.battery} %'}', style: HordeType.body),
            Text('Where: $where', style: HordeType.body),
            if (m.heading != null) Text('Facing: ${m.heading}° from north', style: HordeType.body),
            Text('Last update: ${m.ageS <= 1 ? 'just now' : '${m.ageS} s ago'}', style: HordeType.body),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final placed = members.where((m) => m.distanceM != null).toList();
    final heard = members.where((m) => m.distanceM == null && m.band != null).toList()
      ..sort((a, b) => (Presence.instance.rssi[b.id] ?? -200).compareTo(Presence.instance.rssi[a.id] ?? -200)); // closest first
    final unknown = members.where((m) => m.distanceM == null && m.band == null).toList();
    final lending = drone.profile.consent['location'] == true;
    final myFix = Fix.fromLive(drone.profile.live['geo']);
    final outdoor = placed.isNotEmpty;

    final String title;
    final String explain;
    if (!lending) {
      title = 'NEARBY PHONES';
      explain = 'Lend Location (and Bluetooth) to see where the other phones are.';
    } else if (outdoor) {
      title = 'HORDE RADAR · OUTDOORS';
      explain = 'You are the middle. Your arrow is where this phone points; north is up. '
          'Dots are phones placed by GPS (±${myFix?.accM ?? '?'} m).';
    } else {
      title = 'NEARBY PHONES · INDOORS';
      explain = myFix == null
          ? 'No GPS fix yet. Bluetooth shows how close phones are, not which way.'
          : 'GPS is too rough here (±${myFix.accM} m) to show direction. Bluetooth shows how close phones are, not which way.';
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: HordeColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HordeColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: HordeType.label),
        const SizedBox(height: 2),
        Text(explain, style: HordeType.bodyMuted.copyWith(fontSize: 15)),
        // Indoors the list has no directions, but this phone's own compass still works.
        if (!outdoor) CompassDial(lastDeg: drone.profile.live['hdg'] as int?, color: myRole.color),
        if (outdoor) ...[
          const SizedBox(height: 8),
          _radar(context, placed),
        ],
        for (final m in heard) _row(context, m, bar: true),
        for (final m in unknown) _row(context, m, bar: false),
        if (members.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('No other phones in the horde yet.', style: HordeType.bodyMuted),
          ),
      ]),
    );
  }

  Widget _row(BuildContext context, RadarMember m, {required bool bar}) {
    final s = Presence.instance.rssi[m.id];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _detail(context, m),
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(children: [
          Icon(m.role.icon, size: 18, color: m.role.color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.name, style: HordeType.body, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                bar ? m.band! : (m.fix == null ? 'location not lent' : 'not heard over Bluetooth'),
                style: HordeType.meta,
              ),
            ]),
          ),
          if (bar && s != null)
            SizedBox(
              width: 90,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: rssiBar(s),
                  minHeight: 10,
                  backgroundColor: HordeColors.border,
                  color: m.role.color,
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _radar(BuildContext context, List<RadarMember> placed) {
    final far = placed.fold<double>(0, (a, m) => math.max(a, m.distanceM!));
    final range = radarRangeM(far == 0 ? 10 : far);
    final myHdg = drone.profile.live['hdg'] as int?;
    return LayoutBuilder(builder: (context, box) {
      final side = math.min(box.maxWidth, 240.0);
      final spots = <(Offset, RadarMember)>[];
      for (final m in placed) {
        final (x, y) = radarXY(m.bearing!, m.distanceM!, range);
        spots.add((Offset(side / 2 + x * (side / 2 - 18), side / 2 + y * (side / 2 - 18)), m));
      }
      return Center(
        child: GestureDetector(
          onTapUp: (t) {
            for (final (p, m) in spots) {
              if ((p - t.localPosition).distance < 26) return _detail(context, m);
            }
          },
          child: CustomPaint(
            size: Size(side, side),
            painter: _RadarPainter(spots: spots, rangeM: range, myHeading: myHdg, myColor: myRole.color),
          ),
        ),
      );
    });
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter({required this.spots, required this.rangeM, required this.myHeading, required this.myColor});
  final List<(Offset, RadarMember)> spots;
  final int rangeM;
  final int? myHeading;
  final Color myColor;

  void _arrow(Canvas c, Offset at, double deg, double len, Color color) {
    final a = deg * math.pi / 180;
    final tip = at + Offset(math.sin(a) * len, -math.cos(a) * len);
    // A wide wedge from the dot to the tip: reads as "facing this way".
    final left = at + Offset(math.sin(a - 1.3) * 7, -math.cos(a - 1.3) * 7);
    final right = at + Offset(math.sin(a + 1.3) * 7, -math.cos(a + 1.3) * 7);
    c.drawPath(Path()..moveTo(tip.dx, tip.dy)..lineTo(left.dx, left.dy)..lineTo(right.dx, right.dy)..close(),
        Paint()..color = color);
  }

  void _text(Canvas c, String s, Offset at, Color color, {double size = 14, bool bold = false}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(color: color, fontSize: size, fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, at - Offset(tp.width / 2, 0));
  }

  @override
  void paint(Canvas c, Size size) {
    final o = size.center(Offset.zero);
    final r = size.width / 2 - 18;
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = HordeColors.border
      ..strokeWidth = 1;
    for (final f in const [1 / 3, 2 / 3, 1.0]) {
      c.drawCircle(o, r * f, ring);
      // Distance of each ring, at its right edge.
      _text(c, formatDistance(rangeM * f), o + Offset(r * f * 0.71 + 4, -r * f * 0.71 - 8), HordeColors.subtle, size: 12);
    }
    _text(c, 'N', o + Offset(0, -r - 16), HordeColors.muted, size: 13, bold: true);
    if (myHeading != null) _arrow(c, o, myHeading!.toDouble(), 30, myColor.withValues(alpha: 0.9));
    c.drawCircle(o, 7, Paint()..color = myColor);
    _text(c, 'You', o + const Offset(0, 9), HordeColors.text, size: 12);
    for (final (p, m) in spots) {
      if (m.heading != null) _arrow(c, p, m.heading!.toDouble(), 20, m.role.color.withValues(alpha: 0.8));
      c.drawCircle(p, 8, Paint()..color = m.role.color);
      _text(c, '${m.name} · ${formatDistance(m.distanceM!)}', p + const Offset(0, 10), HordeColors.text, size: 13);
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) => true; // redrawn on the 1 Hz state update only
}
