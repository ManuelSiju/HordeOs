// The HordeOS mark: three nodes joined in a triangle, black on a white tile
// (docs/OWNER_GUIDE.md "UI and design"). Drawn in code so no SVG asset is needed.

import 'package:flutter/material.dart';

import '../theme.dart';

class HordeMark extends StatelessWidget {
  const HordeMark({super.key, this.size = 32});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: HordeColors.text, borderRadius: BorderRadius.circular(size * 0.25)),
      padding: EdgeInsets.all(size * 0.2),
      child: CustomPaint(painter: _MarkPainter()),
    );
  }
}

class _MarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    // Same geometry as the 24x24 SVG in the prototype.
    final k = s.width / 24;
    final p = Paint()
      ..color = HordeColors.background
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2 * k
      ..strokeCap = StrokeCap.round;
    Offset o(double x, double y) => Offset(x * k, y * k);
    canvas.drawCircle(o(12, 5), 2.5 * k, p);
    canvas.drawCircle(o(5, 18), 2.5 * k, p);
    canvas.drawCircle(o(19, 18), 2.5 * k, p);
    canvas.drawLine(o(10.5, 7.2), o(6.5, 15.8), p);
    canvas.drawLine(o(13.5, 7.2), o(17.5, 15.8), p);
    canvas.drawLine(o(7.5, 18), o(16.5, 18), p);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
