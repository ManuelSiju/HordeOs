// Live compass on the HORDE tab (indoors and without location): which way this
// phone points. The dial turns so its N always points north; the yellow mark at
// the top is where the phone's top edge points. Same sensor stream as the radar
// and the Beacon Finder (platform/compass.dart). Hidden where there is no compass
// (browsers, phones without a magnetometer).

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/geo.dart' show compassPoint;
import '../../platform/compass.dart';
import '../theme.dart';

class CompassDial extends StatelessWidget {
  const CompassDial({super.key, this.lastDeg, required this.color});

  /// Last known heading (live['hdg']) shown until the first sensor event.
  final int? lastDeg;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Heading>(
      stream: Compass.headings(),
      initialData: lastDeg == null ? null : Heading(lastDeg!),
      builder: (context, snap) {
        final h = snap.data;
        if (h == null || h.none) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: Row(children: [
            SizedBox.square(dimension: 64, child: CustomPaint(painter: _Dial(h.deg.toDouble(), color))),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Facing ${compassPoint(h.deg.toDouble())} · ${h.deg}°',
                    style: HordeType.heading.copyWith(fontSize: 20)),
                Text(
                  h.calibrate
                      ? 'Compass unsure: wave the phone in a figure 8'
                      : 'Where the top of this phone points',
                  style: HordeType.bodyMuted.copyWith(fontSize: 14, color: h.calibrate ? HordeColors.warn : null),
                ),
              ]),
            ),
          ]),
        );
      },
    );
  }
}

class _Dial extends CustomPainter {
  _Dial(this.deg, this.color);
  final double deg;
  final Color color;

  @override
  void paint(Canvas c, Size s) {
    final o = s.center(Offset.zero);
    final r = s.shortestSide / 2 - 1;
    c.drawCircle(o, r, Paint()..color = HordeColors.surface);
    c.drawCircle(o, r, Paint()
      ..style = PaintingStyle.stroke
      ..color = HordeColors.borderStrong);
    // Cardinal letters, turned so N points to real north.
    for (final (label, at) in const [('N', 0.0), ('E', 90.0), ('S', 180.0), ('W', 270.0)]) {
      final a = (at - deg) * math.pi / 180;
      final p = o + Offset(math.sin(a), -math.cos(a)) * (r - 10);
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: label == 'N' ? HordeColors.alert : HordeColors.muted,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(c, p - Offset(tp.width / 2, tp.height / 2));
    }
    // Fixed mark: the phone's top edge.
    final path = Path()
      ..moveTo(o.dx, o.dy - r + 18)
      ..lineTo(o.dx - 6, o.dy + 4)
      ..lineTo(o.dx + 6, o.dy + 4)
      ..close();
    c.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Dial old) => old.deg != deg || old.color != color;
}
