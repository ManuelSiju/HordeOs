// Horde radar (D23) on the Drone screen: one disc that is radar and compass.
//  - Head-up: the top of the disc is where this phone points; N on the rim turns
//    with the phone. You are the dot in the middle.
//  - Inner circle = close (GPS <= 30 m, or a strong Bluetooth signal): a dot per
//    phone. Outer rim = farther away: an arrow pointing that phone's way.
//  - Direction: GPS when both fixes are good, else the slow-turn Bluetooth
//    direction, else a rough GPS bearing; a close phone with no direction yet is
//    still a dot (spread around the circle) so it is never missing.
// Repaints on compass events and the 1 Hz state update. Tap a dot for details.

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
    this.roughM,
    this.roughBearing,
    this.rssi,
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
  final double? roughM; // from poor GPS fixes, only when larger than both accuracies
  final double? roughBearing;
  final int? rssi; // smoothed Bluetooth signal, dBm

  /// Direction to draw it at (degrees from north), best source first; null = unknown.
  double? get direction => bearing ?? dir?.bearing?.toDouble() ?? roughBearing;

  /// Inner circle (dot) or outer rim (arrow), and how far from the middle.
  ({double f, bool far}) get place => radarPlace(gpsM: distanceM, band: band, roughM: roughM, rssi: rssi);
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
    final role = HordeRole.display(
      '${r['task_role'] ?? 'standby'}',
      label: r['role_label'] as String?,
      hue: r['role_hue'] as String?,
    );
    final s = rssi[id];
    // Poor fixes still give a usable bearing once the phones are clearly apart.
    // Only fresh fixes: a last-known location from hours ago would put a phone that
    // is right here on the far rim.
    final fresh = meFix != null && fix != null && meFix.ageS <= maxFixAgeS && fix.ageS <= maxFixAgeS;
    final rough = !outdoor && fresh ? distanceM(meFix, fix) : null;
    final roughOk = rough != null && rough > meFix!.accM + fix!.accM;
    out.add(
      RadarMember(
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
        roughM: roughOk ? rough : null,
        roughBearing: roughOk ? bearingDeg(meFix, fix) : null,
      rssi: s,
      ),
    );
  }
  return out;
}

class HordeRadar extends StatelessWidget {
  const HordeRadar({super.key, required this.drone, required this.members, required this.myRole});
  final Drone drone;
  final List<RadarMember> members;
  final HordeRole myRole;

  void _detail(BuildContext context, RadarMember m) {
    final d = m.direction;
    final where = m.distanceM != null
        ? '${formatDistance(m.distanceM!)} ${compassPoint(m.bearing!)} (GPS ±${m.fix!.accM} m)'
        : [
            m.band ??
                (m.roughM != null
                    ? 'about ${formatDistance(m.roughM!)}'
                    : m.place.far
                    ? 'far'
                    : 'close'),
            d == null ? 'direction unknown: turn slowly in a circle' : 'towards ${compassPoint(d)}',
          ].join(' · ');
    showShadDialog<void>(
      context: context,
      builder: (ctx) => ShadDialog(
        title: Text(m.name),
        actions: [ShadButton.outline(child: const Text('Close'), onPressed: () => Navigator.of(ctx).pop())],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(m.role.name, style: HordeType.body.copyWith(color: m.role.color)),
              Text('Battery ${m.battery == null ? '—' : '${m.battery} %'}', style: HordeType.body),
              Text(where, style: HordeType.body),
              if (m.heading != null) Text('Facing ${compassPoint(m.heading!.toDouble())} ${m.heading}°', style: HordeType.body),
              Text(m.ageS <= 1 ? 'Updated just now' : 'Updated ${m.ageS} s ago', style: HordeType.meta),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: HordeColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HordeColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _disc(context),
          if (members.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('No other phones yet', style: HordeType.bodyMuted, textAlign: TextAlign.center),
            ),
        ],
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
      out.add(
        _Sight(
          label: f.label,
          cross: x['sight_kind'] == 'cross',
          distanceM: mine && x['sight_kind'] != 'cross' ? 0 : distanceM(me!, at),
          bearing: mine && x['sight_kind'] != 'cross' ? 0 : bearingDeg(me!, at),
          radiusM: (x['sight_r_m'] as num?)?.toDouble() ?? 0,
          brg: (x['sight_brg'] as num?)?.toDouble(),
          spread: (x['sight_spread'] as num?)?.toDouble() ?? 12,
        ),
      );
    }
    return out;
  }

  Widget _disc(BuildContext context) {
    final sights = _sights();
    final last = drone.profile.live['hdg'] as int?;
    return StreamBuilder<Heading>(
      stream: Compass.headings(),
      initialData: last == null ? null : Heading(last),
      builder: (context, snap) {
        final h = snap.data;
        final hdg = (h == null || h.none) ? null : h.deg; // null: no compass -> north-up
        return LayoutBuilder(
          builder: (context, box) {
            // Small phones (Oppo A11k: 760 dp tall) must see the whole disc with the
          // role card above it: at most 30 % of the screen height.
          final side = math.min(math.min(box.maxWidth, 280.0), math.max(200.0, MediaQuery.sizeOf(context).height * 0.28));
            final r = side / 2 - 22;
            final o = Offset(side / 2, side / 2);
            Offset at(double bearing, double f) {
              final a = (bearing - (hdg ?? 0)) * math.pi / 180; // head-up
              return o + Offset(math.sin(a), -math.cos(a)) * (r * f);
            }

            final spots = <(Offset, RadarMember)>[];
          // Phones with no direction yet: spread evenly, in id order (stable while
          // the horde is the same), so two never sit on the same spot.
          final undirected = [for (final m in members) if (m.direction == null) m.id]..sort();
            for (final m in members) {
              final p = m.place;
              final d = m.direction;
              if (d != null) {
                spots.add((at(d, p.f), m));
              } else {
                final a = (30 + 360 * undirected.indexOf(m.id) / undirected.length) * math.pi / 180;
                spots.add((o + Offset(math.sin(a), -math.cos(a)) * (r * p.f), m));
              }
            }
            // Open Findings by camera phone: that phone (or You) gets a red ring on every
            // radar, indoors too: "the person was seen here".
            final seen = <String, String>{
              for (final f in drone.findings.items)
                if (f.status == 'new') f.source: f.label,
            };
            final marks = [for (final x in sights) (at(x.bearing, _sightF(x.distanceM)), x)];
            return Column(
              children: [
                GestureDetector(
                  onTapUp: (t) {
                    for (final (p, m) in spots) {
                      if ((p - t.localPosition).distance < 28) return _detail(context, m);
                    }
                  },
                  child: CustomPaint(
                    size: Size(side, side),
                    painter: _RadarPainter(
                      spots: spots,
                      seen: seen,
                      myId: drone.id,
                      sights: marks,
                      scale: r * radarInner / radarCloseM,
                      heading: hdg,
                      myColor: myRole.color,
                    ),
                  ),
                ),
                if (h != null && h.calibrate)
                  Text('Wave phone in a figure 8', style: HordeType.meta.copyWith(color: HordeColors.warn)),
              ],
            );
          },
        );
      },
    );
  }

  /// Sightings: inside the inner circle up to 30 m, beyond that between it and the rim.
  static double _sightF(double m) => m <= radarCloseM
      ? radarInner * m / radarCloseM
      : radarInner + (1 - radarInner) * 0.9 * (math.log(m / radarCloseM) / math.log(1000 / radarCloseM)).clamp(0.0, 1.0);
}

class _RadarPainter extends CustomPainter {
  _RadarPainter({
    required this.spots,
    required this.heading,
    required this.myColor,
    this.seen = const {},
    this.myId = '',
    this.sights = const [],
    this.scale = 1,
  });
  final List<(Offset, RadarMember)> spots;
  final Map<String, String> seen; // camera drone id -> label of its open Finding
  final String myId;
  final List<(Offset, _Sight)> sights;
  final double scale; // pixels per metre inside the inner circle
  final int? heading;
  final Color myColor;

  void _wedge(Canvas c, Offset at, double deg, double len, double half, Color color) {
    final a = deg * math.pi / 180;
    final tip = at + Offset(math.sin(a) * len, -math.cos(a) * len);
    final left = at + Offset(math.sin(a - half) * 7, -math.cos(a - half) * 7);
    final right = at + Offset(math.sin(a + half) * 7, -math.cos(a + half) * 7);
    c.drawPath(
      Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(left.dx, left.dy)
        ..lineTo(right.dx, right.dy)
        ..close(),
      Paint()..color = color,
    );
  }

  void _phone(Canvas c, Offset at, Color color) {
    final body = RRect.fromRectAndRadius(Rect.fromCenter(center: at, width: 16, height: 26), const Radius.circular(4));
    c.drawRRect(body, Paint()..color = color);
    // Screen and home dot in the background colour, so it reads as a phone.
    c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: at - const Offset(0, 2), width: 11, height: 16), const Radius.circular(2)),
      Paint()..color = HordeColors.background,
    );
    c.drawCircle(at + const Offset(0, 9), 1.6, Paint()..color = HordeColors.background);
  }

  void _text(Canvas c, String s, Offset at, Color color, {double size = 14, bool bold = false, bool center = true}) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(color: color, fontSize: size, fontWeight: bold ? FontWeight.w700 : FontWeight.w400),
      ),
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
    c.drawCircle(o, r, ring);
    c.drawCircle(o, r * radarInner, Paint()..color = HordeColors.background.withValues(alpha: 0.6));
    c.drawCircle(o, r * radarInner, ring);
    // Compass letters on the rim, turned by our heading (head-up).
    final turn = (heading ?? 0).toDouble();
    for (final (label, at) in const [('N', 0.0), ('E', 90.0), ('S', 180.0), ('W', 270.0)]) {
      final a = (at - turn) * math.pi / 180;
      _text(
        c,
        label,
        o + Offset(math.sin(a), -math.cos(a)) * (r + 12),
        label == 'N' ? HordeColors.alert : HordeColors.muted,
        size: 13,
        bold: true,
      );
    }
    // You: the middle; your wedge points up (where the phone points) when a compass exists.
    if (heading != null) _wedge(c, o, 0, r * 0.35, 0.35, myColor.withValues(alpha: 0.35));
    // You: the phone showing this radar, always the middle.
    c.drawCircle(o, 11, Paint()..color = myColor.withValues(alpha: 0.25));
    c.drawCircle(o, 7, Paint()..color = myColor);
    _text(c, 'You', o + const Offset(0, 20), HordeColors.text, size: 13, bold: true);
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
    // "Seen here": red ring + the Finding's label at the phone whose camera saw it.
    void seenAt(Offset p, String label, double rr) {
      c.drawCircle(p, rr, Paint()..color = HordeColors.alert.withValues(alpha: 0.18));
      c.drawCircle(
        p,
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..color = HordeColors.alert,
      );
      _text(c, label, p - Offset(0, rr + 10), HordeColors.alert, size: 13, bold: true);
    }

    if (seen[myId] != null) seenAt(o, seen[myId]!, 20);
    for (final (p, m) in spots) {
      if (seen[m.id] != null) seenAt(m.place.far ? o + (p - o) * 0.93 : p, seen[m.id]!, 20);
    }
    for (final (p, m) in spots) {
      if (m.place.far) {
        // Far: an arrow on the rim pointing out towards the phone, name inside.
        final v = p - o;
        final deg = math.atan2(v.dx, -v.dy) * 180 / math.pi;
        _wedge(c, o + v * 0.93, deg, 16, 0.6, m.role.color);
        final label = m.distanceM != null ? '${m.name} · ${formatDistance(m.distanceM!)}' : m.name;
        _text(c, label, o + v * 0.78, HordeColors.text, size: 13);
      } else {
        // Another phone: a small phone shape in its role colour (You are the round dot).
        _phone(c, p, m.role.color);
        _text(
          c,
          m.distanceM != null ? '${m.name} · ${formatDistance(m.distanceM!)}' : m.name,
          p + const Offset(0, 23),
          HordeColors.text,
          size: 13,
        );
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
