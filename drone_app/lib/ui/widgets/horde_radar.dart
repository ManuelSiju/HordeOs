// Horde radar (D23) on the Drone screen: this phone at the centre with its
// compass arrow, every member that lends location as a role-coloured dot with
// name, distance and its own facing arrow. North is up. Updates once a second
// (no continuous animation). Outdoors (both fixes <= 30 m, fresh) a member is
// placed by GPS bearing + distance. Otherwise it goes in the "approximate ·
// indoor" list: by Bluetooth signal band when this phone hears it, else
// "no position". Tap a dot or a row for name, role, battery, distance, last update.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/drone.dart';
import '../../core/geo.dart';
import '../theme.dart';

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
            ? '${m.band} (Bluetooth signal, approximate · indoor)'
            : (m.fix == null ? 'no position: location not lent' : 'no position: GPS too rough indoors');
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
            if (m.heading != null) Text('Facing: ${m.heading}°', style: HordeType.body),
            Text('Last update: ${m.ageS <= 1 ? 'just now' : '${m.ageS} s ago'}', style: HordeType.body),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final placed = members.where((m) => m.distanceM != null).toList();
    // Indoors: on the near / medium / far ring by Bluetooth signal, spread around
    // (no bearing is known, so the angle means nothing; the dot is hollow).
    final ringed = members.where((m) => m.distanceM == null && m.band != null).toList();
    final others = members.where((m) => m.distanceM == null).toList();
    final far = placed.fold<double>(0, (a, m) => math.max(a, m.distanceM!));
    final range = radarRangeM(far == 0 ? 10 : far);
    final myFix = Fix.fromLive(drone.profile.live['geo']);
    final myHdg = drone.profile.live['hdg'] as int?;
    final lending = drone.profile.consent['location'] == true;
    final status = !lending
        ? 'Lend location to see the horde around you'
        : myFix == null
            ? 'Waiting for a GPS fix…'
            : myFix.good
                ? 'GPS ±${myFix.accM} m · ring = ${formatDistance(range.toDouble())}'
                : 'GPS ±${myFix.accM} m · indoor';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: HordeColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HordeColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // Title and status on separate lines: side by side, a 360 dp phone broke
        // the status mid-phrase.
        Text('HORDE RADAR', style: HordeType.label),
        Text(status, style: HordeType.meta, maxLines: 2),
        const SizedBox(height: 6),
        LayoutBuilder(builder: (context, box) {
          final side = math.min(box.maxWidth, 230.0);
          final spots = <(Offset, RadarMember)>[];
          for (final m in placed) {
            final (x, y) = radarXY(m.bearing!, m.distanceM!, range);
            spots.add((Offset(side / 2 + x * (side / 2 - 18), side / 2 + y * (side / 2 - 18)), m));
          }
          for (var i = 0; i < ringed.length; i++) {
            final m = ringed[i];
            final f = m.band == 'near' ? 1 / 3 : (m.band == 'medium' ? 2 / 3 : 1.0);
            final (x, y) = radarXY(45 + i * 137.5, f, 1);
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
                painter: _RadarPainter(spots: spots, myHeading: myHdg, myColor: myRole.color),
              ),
            ),
          );
        }),
        for (final m in others)
          GestureDetector(
            onTap: () => _detail(context, m),
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [
                Icon(m.role.icon, size: 16, color: m.role.color),
                const SizedBox(width: 8),
                // Name and position on two lines: on a 360 dp phone one row
                // squeezed the name to a letter per line.
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(m.name, style: HordeType.body.copyWith(fontSize: 15), maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(
                      m.band != null ? '${m.band} · approximate · indoor' : (m.fix == null ? 'location not lent' : 'no GPS bearing'),
                      style: HordeType.meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ]),
                ),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter({required this.spots, required this.myHeading, required this.myColor});
  final List<(Offset, RadarMember)> spots;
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
    }
    _text(c, 'N', o + Offset(0, -r - 16), HordeColors.muted, size: 13, bold: true);
    // Me: centre dot + compass arrow.
    if (myHeading != null) _arrow(c, o, myHeading!.toDouble(), 30, myColor.withValues(alpha: 0.9));
    c.drawCircle(o, 7, Paint()..color = myColor);
    for (final (p, m) in spots) {
      final indoor = m.distanceM == null;
      if (m.heading != null) _arrow(c, p, m.heading!.toDouble(), 20, m.role.color.withValues(alpha: 0.8));
      c.drawCircle(
          p,
          8,
          Paint()
            ..color = m.role.color
            ..style = indoor ? PaintingStyle.stroke : PaintingStyle.fill
            ..strokeWidth = 2.5);
      _text(c, '${m.name} · ${indoor ? m.band : formatDistance(m.distanceM!)}', p + const Offset(0, 10), HordeColors.text,
          size: 13);
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) => true; // redrawn on the 1 Hz state update only
}
