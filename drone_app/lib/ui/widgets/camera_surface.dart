// camera_boxes LiveSurface (Eyes): this phone's own camera preview with the
// boxes the Brain found in its frames (label + confidence), plus where frames
// go. The preview is local only; what leaves the phone is the motion-gated
// 480 px JPEG stream the camera.stream tool sends to the Brain.

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../tools/eyes_view.dart';
import '../theme.dart';

class CameraBoxesSurface extends StatelessWidget {
  const CameraBoxesSurface({super.key, required this.missionTitle});
  final String missionTitle;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CameraController?>(
      valueListenable: EyesView.controller,
      builder: (context, cam, _) {
        final ready = cam != null && cam.value.isInitialized;
        return Stack(fit: StackFit.expand, children: [
          const ColoredBox(color: Colors.black),
          if (ready)
            Center(
              // Sensor aspect is landscape (w/h); the phone is portrait.
              child: AspectRatio(
                aspectRatio: 1 / cam.value.aspectRatio,
                child: Stack(fit: StackFit.expand, children: [
                  CameraPreview(cam),
                  ValueListenableBuilder<List<List<Object?>>>(
                    valueListenable: EyesView.boxes,
                    builder: (context, boxes, _) => CustomPaint(painter: _BoxPainter(boxes)),
                  ),
                ]),
              ),
            )
          else
            Center(child: Text('Starting camera…', style: HordeType.bodyMuted)),
          Positioned(
            left: 10,
            top: 10,
            right: 10,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Chip(text: 'LIVE CAMERA · ${missionTitle.toUpperCase()}', color: HordeColors.eyes),
              const SizedBox(height: 6),
              ValueListenableBuilder<String>(
                valueListenable: EyesView.status,
                builder: (context, s, _) {
                  if (s.isEmpty) return const SizedBox.shrink();
                  // "Sending to Brain (Samsung SM-A736B)" -> "TO BRAIN SAMSUNG SM-A736B"
                  final m = RegExp(r'^Sending to Brain \((.*)\)$').firstMatch(s);
                  if (s.startsWith('Matching on this phone')) return _Chip(text: s.toUpperCase(), color: HordeColors.text);
                  return m == null
                      ? _Chip(text: s, color: HordeColors.warn)
                      : _Chip(text: 'TO BRAIN ${m.group(1)!.toUpperCase()}', color: HordeColors.text);
                },
              ),
            ]),
          ),
        ]);
      },
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(6)),
      child: Text(text,
          maxLines: 3, // warnings (dark camera, no Brain) must be readable in full
          overflow: TextOverflow.ellipsis,
          style: HordeType.label.copyWith(color: color, fontWeight: FontWeight.w700)),
    );
  }
}

/// Boxes are permille of the upright frame, which matches the portrait preview.
class _BoxPainter extends CustomPainter {
  _BoxPainter(this.boxes);
  final List<List<Object?>> boxes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final b in boxes) {
      if (b.length < 6) continue;
      double v(int i) => (b[i] as num).toDouble() / 1000;
      final label = '${b[0]}';
      final color = label == 'person' || label == 'match' ? HordeColors.alert : HordeColors.eyes;
      final r = Rect.fromLTWH(v(2) * size.width, v(3) * size.height, v(4) * size.width, v(5) * size.height);
      canvas.drawRect(
        r,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: ' $label ${b[1]}% ',
          style: TextStyle(color: Colors.black, backgroundColor: color, fontSize: 14, fontWeight: FontWeight.w700),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final y = r.top - tp.height < 0 ? r.top : r.top - tp.height;
      tp.paint(canvas, Offset(r.left, y));
    }
  }

  @override
  bool shouldRepaint(covariant _BoxPainter old) => old.boxes != boxes;
}
