// EventRow: one event-log line with a colour bar for its kind.
// Time is shown as local clock time for humans only (never used for logic).

import 'package:flutter/material.dart';

import '../../core/events.dart';
import '../theme.dart';

class EventRow extends StatelessWidget {
  const EventRow({super.key, required this.event, required this.nowMs});

  final HordeEvent event;

  /// The drone clock "now" in ms, to turn event.tMs into a wall-clock label.
  final int nowMs;

  static Color colorFor(HordeEvent e) {
    if (e.level == 'alert') return HordeColors.alert;
    if (e.kind == 'security' || e.level == 'warn') return HordeColors.warn;
    return switch (e.kind) {
      'election' => HordeColors.leader,
      'peer' => HordeColors.ok,
      _ => HordeColors.subtle,
    };
  }

  @override
  Widget build(BuildContext context) {
    final when = DateTime.now().subtract(Duration(milliseconds: nowMs - event.tMs));
    final hh = when.hour.toString().padLeft(2, '0');
    final mm = when.minute.toString().padLeft(2, '0');
    final ss = when.second.toString().padLeft(2, '0');
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: HordeColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border(
          left: BorderSide(color: colorFor(event), width: 3),
          top: const BorderSide(color: HordeColors.border),
          right: const BorderSide(color: HordeColors.border),
          bottom: const BorderSide(color: HordeColors.border),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(event.text, style: HordeType.body)),
          const SizedBox(width: 8),
          Text('$hh:$mm:$ss', style: HordeType.meta),
        ],
      ),
    );
  }
}
