// FindingCard (docs/OWNER_GUIDE.md "UI and design"): renders any mission's Finding generically:
// label + confidence tag, evidence snapshot with the detection box, the mission's
// finding note, who saw it / who checked it / how fast, and the mission's
// action buttons. Used in the Console feed and (big) in the full-screen takeover.

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/findings.dart';
import '../../core/missions.dart';
import '../local_reference.dart';
import '../theme.dart';

class FindingCard extends StatelessWidget {
  const FindingCard({
    super.key,
    required this.finding,
    required this.mission,
    required this.snapshot,
    required this.nameOf,
    required this.onAction,
    this.onOpen,
    this.big = false,
  });

  final Finding finding;
  final Mission? mission;
  final String? snapshot; // base64 JPEG (memory only)
  final String Function(String droneId) nameOf;
  final void Function(String actionId) onAction;
  final VoidCallback? onOpen;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final f = finding;
    final fresh = f.status == 'new';
    final accent = f.mission == 'beacon' ? HordeRole.of('beacon').color : HordeColors.alert;
    final actions = mission?.actions ?? const <MissionAction>[];
    final acted = actions.where((a) => a.id == f.status).firstOrNull;
    // Missions without a camera (Beacon) fill `fields` instead of a snapshot.
    final hasFields = f.fields.length > 1;
    final tag = hasFields
        ? '${f.label.toUpperCase()} · ${f.fields['contact'] == true ? 'CONTACT MADE' : 'UNVERIFIED'}'
        : '${f.label.toUpperCase()} · ${f.confidence}%';
    // Plain words for the person acting on it (timings live in the report / dashboard).
    final where = '${f.fields['place'] ?? ''}';
    final detail = [
      '${f.fields['heard'] == true ? 'Heard' : 'Seen'} by ${nameOf(f.source)}',
      if (where.isNotEmpty) where,
      if (f.hits > 1) '${f.hits} times',
    ].join(' · ');
    return GestureDetector(
      onTap: onOpen,
      child: Container(
        padding: EdgeInsets.all(big ? 16 : 14),
        decoration: BoxDecoration(
          color: HordeColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: fresh ? accent.withValues(alpha: 0.6) : HordeColors.border, width: fresh ? 1.5 : 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: fresh ? 0.2 : 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(tag,
                    style: HordeType.label.copyWith(color: accent, fontWeight: FontWeight.w700)),
              ),
              const Spacer(),
              Text(f.clock, style: HordeType.meta),
            ]),
            const SizedBox(height: 10),
            if (snapshot != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: big ? 420 : 220),
                  child: _Snapshot(b64: snapshot!, box: f.box),
                ),
              )
            else if (!hasFields)
              Container(
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: HordeColors.elevated, borderRadius: BorderRadius.circular(10)),
                child: Text('Snapshot not received on this device', style: HordeType.meta),
              ),
            if (mission?.referenceImage == true && LocalReference.forMission(f.mission) != null) ...[
              const SizedBox(height: 8),
              Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(LocalReference.forMission(f.mission)!, width: 64, height: 64, fit: BoxFit.cover),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text('Enrolled photo (kept only on this device)', style: HordeType.meta)),
              ]),
            ],
            const SizedBox(height: 10),
            if (hasFields)
              _Fields(finding: f, mission: mission, nameOf: nameOf, big: big)
            else
              Text(detail, style: HordeType.bodyMuted.copyWith(fontSize: big ? 16 : 15)),
            if (mission?.findingNote != null) ...[
              const SizedBox(height: 6),
              Text(mission!.findingNote!, style: HordeType.meta),
            ],
            const SizedBox(height: 12),
            if (acted != null)
              Text('✓ ${doneWord(acted.label)} by ${nameOf(f.actionBy)}', style: HordeType.body.copyWith(color: HordeColors.ok))
            else if (actions.isNotEmpty)
              Row(children: [
                for (final (i, a) in actions.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: a.style == 'primary'
                        ? ShadButton(height: big ? 52 : 44, onPressed: () => onAction(a.id), child: Text(a.label))
                        : ShadButton.outline(height: big ? 52 : 44, onPressed: () => onAction(a.id), child: Text(a.label)),
                  ),
                ],
              ]),
          ],
        ),
      ),
    );
  }
}

/// The mission's `finding.fields`, from the shared vocabulary (docs/OWNER_GUIDE.md "Missions").
class _Fields extends StatelessWidget {
  const _Fields({required this.finding, required this.mission, required this.nameOf, required this.big});
  final Finding finding;
  final Mission? mission;
  final String Function(String droneId) nameOf;
  final bool big;

  static const _labels = {
    'who': 'Who',
    'battery': 'Battery',
    'signal': 'Signal',
    'heard_by': 'Heard by',
    'place': 'Where',
    'location_age': 'Location age',
    'delivered': 'Sent out',
    'last_moved': 'Last moved',
    'height': 'Floor',
    'time': 'First heard',
    'confidence': 'Confidence',
    'source': 'Source',
  };

  @override
  Widget build(BuildContext context) {
    final f = finding;
    final keys = mission?.findingFields ?? const ['who', 'battery', 'signal', 'heard_by', 'place', 'location_age', 'time'];
    final msg = '${f.fields['message'] ?? ''}';
    final reached = '${f.fields['reached_by'] ?? ''}';
    final style = HordeType.body.copyWith(fontSize: big ? 17 : 16);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (msg.isNotEmpty) ...[
        Text('"$msg"', style: HordeType.heading.copyWith(fontSize: big ? 22 : 18)),
        const SizedBox(height: 8),
      ],
      for (final k in keys)
        // 'height' exists only when both phones have a barometer: hidden otherwise.
        if (k != 'height' || f.fields.containsKey('height'))
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: big ? 130 : 112, child: Text(_labels[k] ?? k, style: HordeType.meta)),
            Expanded(
              child: Text(
                switch (k) {
                  'time' => f.clock,
                  'confidence' => '${f.confidence} %',
                  'source' => nameOf(f.source),
                  _ => '${f.fields[k] ?? '—'}',
                },
                style: style,
              ),
            ),
          ]),
        ),
      if (reached.isNotEmpty) Text('Reached by $reached', style: HordeType.meta.copyWith(color: HordeColors.ok)),
    ]);
  }
}

/// Decodes the snapshot once and paints it with the detection box on top.
class _Snapshot extends StatefulWidget {
  const _Snapshot({required this.b64, required this.box});
  final String b64;
  final List<Object?>? box; // [label, conf, x, y, w, h] permille

  @override
  State<_Snapshot> createState() => _SnapshotState();
}

class _SnapshotState extends State<_Snapshot> {
  ui.Image? _img;
  String? _decoded;

  @override
  void didUpdateWidget(covariant _Snapshot old) {
    super.didUpdateWidget(old);
    _decode();
  }

  @override
  void initState() {
    super.initState();
    _decode();
  }

  Future<void> _decode() async {
    if (_decoded == widget.b64) return;
    _decoded = widget.b64;
    try {
      final codec = await ui.instantiateImageCodec(Uint8List.fromList(base64.decode(widget.b64)));
      final frame = await codec.getNextFrame();
      if (mounted) setState(() => _img = frame.image);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final img = _img;
    if (img == null) return const SizedBox(height: 120);
    return AspectRatio(
      aspectRatio: img.width / img.height,
      child: CustomPaint(painter: _SnapPainter(img, widget.box)),
    );
  }
}

class _SnapPainter extends CustomPainter {
  _SnapPainter(this.img, this.box);
  final ui.Image img;
  final List<Object?>? box;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final b = box;
    if (b == null || b.length < 6) return;
    double v(int i) => (b[i] as num).toDouble() / 1000;
    final r = Rect.fromLTWH(v(2) * size.width, v(3) * size.height, v(4) * size.width, v(5) * size.height);
    canvas.drawRect(
      r,
      Paint()
        ..color = HordeColors.alert
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(covariant _SnapPainter old) => old.img != img || old.box != box;
}

/// "Confirm" -> "Confirmed": the action as something already done.
String doneWord(String label) => switch (label) {
      'Acknowledge' => 'Acknowledged',
      'Confirm' => 'Confirmed',
      'Dismiss' => 'Dismissed',
      'Not them' => 'Marked "not them"',
      'Mark found' => 'Marked found',
      'Sound siren' => 'Siren sounded',
      _ => label,
    };

