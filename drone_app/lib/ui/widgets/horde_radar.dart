// Horde radar (D23) on the Drone screen: one disc that is radar and compass.
//  - Head-up: the top of the disc is where this phone points; N on the rim turns
//    with the phone. You are the middle.
//  - A member with a good GPS fix (both <= 30 m, fresh) is a role-coloured dot at
//    its real direction and distance; rings are labelled in metres.
//  - Members without a usable direction (indoors) are listed under the disc with
//    a Bluetooth signal bar (very close / nearby / farther away, never metres).
// Repaints on compass events and the 1 Hz state update. Tap a member for details.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/drone.dart';
import '../../core/direction.dart';
import '../../core/geo.dart';
import '../../tools/presence.dart';
import '../theme.dart';
import '../../platform/compass.dart';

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
    this.dir,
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
  final DirectionGuess? dir; // indoor: direction from one slow turn (Bluetooth + compass)
  /// Indoor direction found: drawn on the disc at its signal ring.
  bool get approx => distanceM == null && band != null && dir?.bearing != null;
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
      dir: outdoor ? null : Presence.instance.direction(id),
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
        ? '${formatDistance(m.distanceM!)} ${compassPoint(m.bearing!)} (GPS ±${m.fix!.accM} m)'
        : m.band ?? (m.fix == null ? 'location not lent' : 'no direction indoors');
    showShadDialog<void>(
      context: context,
      builder: (ctx) => ShadDialog(
        title: Text(m.name),
        actions: [ShadButton.outline(child: const Text('Close'), onPressed: () => Navigator.of(ctx).pop())],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(m.role.name, style: HordeType.body.copyWith(color: m.role.color)),
            Text('Battery ${m.battery == null ? '—' : '${m.battery} %'}', style: HordeType.body),
            Text(where, style: HordeType.body),
            if (m.heading != null) Text('Facing ${compassPoint(m.heading!.toDouble())} ${m.heading}°', style: HordeType.body),
            Text(m.ageS <= 1 ? 'Updated just now' : 'Updated ${m.ageS} s ago', style: HordeType.meta),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final placed = members.where((m) => m.distanceM != null).toList();
    final rest = members.where((m) => m.distanceM == null).toList()
      ..sort((a, b) => (Presence.instance.rssi[b.id] ?? -200).compareTo(Presence.instance.rssi[a.id] ?? -200)); // closest first
    final lending = drone.profile.consent['location'] == true;
    final myFix = Fix.fromLive(drone.profile.live['geo']);
    final status = !lending
        ? 'Location off'
        : myFix == null
        ? 'No GPS'
        : myFix.good
        ? 'GPS ±${myFix.accM} m'
        : 'Indoors';
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: HordeColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HordeColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('RADAR', style: HordeType.label),
          const Spacer(),
          Text(status, style: HordeType.meta.copyWith(color: myFix?.good == true ? HordeColors.ok : HordeColors.muted)),
        ]),
        const SizedBox(height: 8),
        _disc(context, placed, members.where((m) => m.approx).toList()),
        if (members.any((m) => m.distanceM == null && m.band != null && !m.approx))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Turn slowly in a full circle to place nearby phones',
              textAlign: TextAlign.center,
              style: HordeType.meta.copyWith(color: HordeColors.warn),
            ),
          ),
        for (final m in rest) _row(context, m),
        if (members.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('No other phones yet', style: HordeType.bodyMuted, textAlign: TextAlign.center),
          ),
      ]),
    );
  }

  Widget _row(BuildContext context, RadarMember m) {
    final s = Presence.instance.rssi[m.id];
    final note = m.approx
        ? '${m.band} · ${compassPoint(m.dir!.bearing!.toDouble())}'
        : m.band ?? (m.fix == null ? 'location off' : 'no signal');
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _detail(context, m),
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Row(children: [
          Icon(m.role.icon, size: 18, color: m.role.color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(m.name, style: HordeType.body, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 8),
          if (m.band != null && s != null) ...[
            SizedBox(
              width: 64,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(value: rssiBar(s), minHeight: 8, backgroundColor: HordeColors.border, color: m.role.color),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Text(note, style: HordeType.meta),
        ]),
      ),
    );
  }

  /// Open Findings that carry a sighting (item 12): where on the map, from me.
  List<_Sight> _sights() {
    final me = Fix.fromLive(drone.profile.live['geo']);
    final out = <_Sight>[];
    for (final f in drone.findings.items) {
      final x = f.fields;
      if (f.status != 'new' || x['sight_kind'] == null || x['sight_lat_e7'] is! int || x['sight_lon_e7'] is! int) continue;
      final at = Fix(x['sight_lat_e7'] as int, x['sight_lon_e7'] as int);
      final mine = f.source == drone.id; // my own camera: drawn from the middle, no GPS needed
      if (!mine && (me == null || !me.good)) continue;
      out.add(_Sight(
        label: f.label,
        cross: x['sight_kind'] == 'cross',
        distanceM: mine && x['sight_kind'] != 'cross' ? 0 : distanceM(me!, at),
        bearing: mine && x['sight_kind'] != 'cross' ? 0 : bearingDeg(me!, at),
        radiusM: (x['sight_r_m'] as num?)?.toDouble() ?? 0,
        brg: (x['sight_brg'] as num?)?.toDouble(),
        spread: (x['sight_spread'] as num?)?.toDouble() ?? 12,
      ));
    }
    return out;
  }

  Widget _disc(BuildContext context, List<RadarMember> placed, List<RadarMember> approx) {
    final sights = _sights();
    final far = math.max(placed.fold<double>(0, (a, m) => math.max(a, m.distanceM!)),
        sights.fold<double>(0, (a, x) => math.max(a, x.distanceM + x.radiusM)));
    final range = radarRangeM(far == 0 ? 10 : far);
    final last = drone.profile.live['hdg'] as int?;
    return StreamBuilder<Heading>(
      stream: Compass.headings(),
      initialData: last == null ? null : Heading(last),
      builder: (context, snap) {
        final h = snap.data;
        final hdg = (h == null || h.none) ? null : h.deg; // null: no compass -> north-up
        return LayoutBuilder(builder: (context, box) {
          final side = math.min(box.maxWidth, placed.isEmpty && approx.isEmpty && sights.isEmpty ? 190.0 : 260.0);
          final spots = <(Offset, RadarMember)>[];
          // Indoors: direction from one slow turn, distance only as a signal ring.
          for (final m in approx) {
            final ring = switch (m.band) { 'very close' => 1 / 3, 'nearby' => 2 / 3, _ => 0.95 };
            final a = (m.dir!.bearing! - (hdg ?? 0)) * math.pi / 180;
            final rr = (side / 2 - 22) * ring;
            spots.add((Offset(side / 2 + math.sin(a) * rr, side / 2 - math.cos(a) * rr), m));
          }
          for (final m in placed) {
            // Head-up: turn every bearing by our own heading.
            final (x, y) = radarXY((m.bearing! - (hdg ?? 0)) % 360, m.distanceM!, range);
            spots.add((Offset(side / 2 + x * (side / 2 - 22), side / 2 + y * (side / 2 - 22)), m));
          }
          final scale = (side / 2 - 22) / range;
          final marks = [
            for (final x in sights)
              (() {
                final (sx, sy) = radarXY((x.bearing - (hdg ?? 0)) % 360, x.distanceM, range);
                return (Offset(side / 2 + sx * (side / 2 - 22), side / 2 + sy * (side / 2 - 22)), x);
              })(),
          ];
          return Column(children: [
            GestureDetector(
              onTapUp: (t) {
                for (final (p, m) in spots) {
                  if ((p - t.localPosition).distance < 26) return _detail(context, m);
                }
              },
              child: CustomPaint(
                size: Size(side, side),
                painter: _RadarPainter(
                  spots: spots,
                  rangeM: placed.isEmpty && sights.isEmpty ? null : range,
                  bandRings: placed.isEmpty && sights.isEmpty && approx.isNotEmpty,
                  sights: marks,
                  scale: scale,
                  heading: hdg,
                  myColor: myRole.color,
                ),
              ),
            ),
            if (hdg != null)
              Text(
                h!.calibrate ? 'Wave phone in a figure 8' : 'Facing ${compassPoint(hdg.toDouble())} $hdg°',
                style: HordeType.meta.copyWith(color: h.calibrate ? HordeColors.warn : HordeColors.text),
              ),
          ]);
        });
      },
    );
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter({
    required this.spots,
    required this.rangeM,
    required this.heading,
    required this.myColor,
    this.sights = const [],
    this.scale = 1,
    this.bandRings = false,
  });
  final bool bandRings; // indoors: rings mean Bluetooth signal, not metres
  final List<(Offset, RadarMember)> spots;
  final List<(Offset, _Sight)> sights;
  final double scale; // pixels per metre
  final int? rangeM; // null: nobody placed, unlabelled rings
  final int? heading;
  final Color myColor;

  void _wedge(Canvas c, Offset at, double deg, double len, double half, Color color) {
    final a = deg * math.pi / 180;
    final tip = at + Offset(math.sin(a) * len, -math.cos(a) * len);
    final left = at + Offset(math.sin(a - half) * 7, -math.cos(a - half) * 7);
    final right = at + Offset(math.sin(a + half) * 7, -math.cos(a + half) * 7);
    c.drawPath(Path()..moveTo(tip.dx, tip.dy)..lineTo(left.dx, left.dy)..lineTo(right.dx, right.dy)..close(),
        Paint()..color = color);
  }

  void _text(Canvas c, String s, Offset at, Color color, {double size = 14, bool bold = false, bool center = true}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(color: color, fontSize: size, fontWeight: bold ? FontWeight.w700 : FontWeight.w400)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, at - Offset(center ? tp.width / 2 : 0, tp.height / 2));
  }

  @override
  void paint(Canvas c, Size size) {
    final o = size.center(Offset.zero);
    final r = size.width / 2 - 22;
    c.drawCircle(o, r, Paint()..color = HordeColors.surface);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = HordeColors.border
      ..strokeWidth = 1;
    for (final f in const [1 / 3, 2 / 3, 1.0]) {
      c.drawCircle(o, r * f, ring);
      if (bandRings) {
        _text(c, f < 0.5 ? 'very close' : f < 0.9 ? 'nearby' : 'farther', o + Offset(r * f * 0.71 + 2, r * f * 0.71 + 2),
            HordeColors.subtle, size: 12, center: false);
      } else if (rangeM != null) {
        _text(c, formatDistance(rangeM! * f), o + Offset(r * f * 0.71 + 2, r * f * 0.71 + 2), HordeColors.subtle,
            size: 12, center: false);
      }
    }
    // Compass letters on the rim, turned by our heading (head-up).
    final turn = (heading ?? 0).toDouble();
    for (final (label, at) in const [('N', 0.0), ('E', 90.0), ('S', 180.0), ('W', 270.0)]) {
      final a = (at - turn) * math.pi / 180;
      _text(c, label, o + Offset(math.sin(a), -math.cos(a)) * (r + 12),
          label == 'N' ? HordeColors.alert : HordeColors.muted, size: 13, bold: true);
    }
    // You: the middle; your wedge points up (where the phone points) when a compass exists.
    if (heading != null) _wedge(c, o, 0, r * 0.35, 0.35, myColor.withValues(alpha: 0.35));
    c.drawCircle(o, 7, Paint()..color = myColor);
    // Sightings: red spot (two cameras crossed) or red wedge (one camera's direction).
    final red = Paint()..color = HordeColors.alert.withValues(alpha: 0.25);
    final redLine = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = HordeColors.alert;
    for (final (p, x) in sights) {
      if (x.cross) {
        final rr = math.max(8.0, x.radiusM * scale);
        c.drawCircle(p, rr, red);
        c.drawCircle(p, rr, redLine);
        _text(c, x.label, p + Offset(0, -rr - 10), HordeColors.alert, size: 13, bold: true);
      } else if (x.brg != null) {
        final len = r * 0.9;
        final a1 = (x.brg! - x.spread - turn) * math.pi / 180, a2 = (x.brg! + x.spread - turn) * math.pi / 180;
        final path = Path()
          ..moveTo(p.dx, p.dy)
          ..lineTo(p.dx + math.sin(a1) * len, p.dy - math.cos(a1) * len)
          ..lineTo(p.dx + math.sin(a2) * len, p.dy - math.cos(a2) * len)
          ..close();
        c.drawPath(path, red);
        c.drawPath(path, redLine);
        final mid = (x.brg! - turn) * math.pi / 180;
        _text(c, x.label, p + Offset(math.sin(mid), -math.cos(mid)) * len * 0.6, HordeColors.alert, size: 13, bold: true);
      }
    }
    for (final (p, m) in spots) {
      if (m.heading != null) _wedge(c, p, m.heading! - turn, 20, 1.3, m.role.color.withValues(alpha: 0.8));
      if (m.distanceM == null) {
        // Indoor direction: an open dot (measured by turning, rougher than GPS).
        c.drawCircle(p, 8, Paint()..color = m.role.color.withValues(alpha: 0.35));
        c.drawCircle(p, 8, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = m.role.color);
        _text(c, m.name, p + const Offset(0, 18), HordeColors.text, size: 13);
      } else {
        c.drawCircle(p, 8, Paint()..color = m.role.color);
        _text(c, '${m.name} · ${formatDistance(m.distanceM!)}', p + const Offset(0, 18), HordeColors.text, size: 13);
      }
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) => true;
}

/// One sighting on the radar, relative to this phone.
class _Sight {
  const _Sight({
    required this.label,
    required this.cross,
    required this.distanceM,
    required this.bearing,
    required this.radiusM,
    required this.brg,
    required this.spread,
  });
  final String label;
  final bool cross; // true: a spot (two cameras); false: a direction from one camera
  final double distanceM; // from me to the spot / to the camera
  final double bearing;
  final double radiusM;
  final double? brg; // sector: camera's direction (degrees from north)
  final double spread;
}

