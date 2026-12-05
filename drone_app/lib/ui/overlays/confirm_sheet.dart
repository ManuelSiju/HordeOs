// Confirmation sheet for actions that change the horde (Leave, End mission): a
// title, what will happen (plain lines, worked out from the live state), and
// Cancel + the action. Counts as part of the existing overlays (a bottom sheet).

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/drone.dart';
import '../../core/election.dart';
import '../theme.dart';

Future<bool> confirmSheet(
  BuildContext context, {
  required String title,
  required List<String> effects,
  required String action,
}) async {
  final ok = await showShadSheet<bool>(
    context: context,
    side: ShadSheetSide.bottom,
    builder: (ctx) => ShadSheet(
      title: Text(title, style: HordeType.heading),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final e in effects)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Padding(
                  padding: EdgeInsets.only(top: 3, right: 10),
                  child: Icon(LucideIcons.arrowRight, size: 16, color: HordeColors.muted),
                ),
                Expanded(child: Text(e, style: HordeType.body)),
              ]),
            ),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: ShadButton.outline(
                height: 52,
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel', style: TextStyle(fontSize: 16)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ShadButton.destructive(
                height: 52,
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(action, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ]),
      ),
    ),
  );
  return ok == true;
}

String _plain(Drone d, String id) => d.display(id).replaceAll(' (me)', '');

/// What leaving does, from the live state: who leads next, where this phone's
/// work goes (another phone lending the same thing), or that it stops.
List<String> leaveEffects(Drone d) {
  final now = d.now();
  final others = [
    for (final p in d.peers.alive(now))
      if (p.manifest['platform'] != 'web') p,
  ];
  final out = <String>[];
  if (d.isLeader) {
    final pool = [for (final p in others) p.candidate()];
    final next = expectedWinner(pool);
    out.add(next == null
        ? 'No other phone can lead: the horde pauses until one joins.'
        : '${next.name} becomes the leader.');
  }
  final mine = d.table.all.where((t) => t.active && t.assigned == d.id).toList();
  final seen = <String>{};
  for (final t in mine) {
    final role = d.activeMission?.role(t.role)?.label ?? (t.role.isEmpty ? t.tool : '${t.role[0].toUpperCase()}${t.role.substring(1)}');
    if (!seen.add(role)) continue;
    final takers = [
      for (final p in others)
        if (t.needs.every((k) => (p.manifest['consent'] as Map?)?[k] == true)) _plain(d, p.id),
    ];
    final lend = t.needs.isEmpty ? 'this' : t.needs.join(' and ');
    out.add(takers.isEmpty
        ? 'Your $role work stops: no other phone lends its $lend.'
        : 'Your $role work moves to ${takers.first}.');
  }
  if (out.isEmpty) out.add('This phone stops lending anything to the horde.');
  out.add('You can join again from the invite QR.');
  return out;
}

/// What ending the mission does.
List<String> endMissionEffects(Drone d) {
  final m = d.activeMission;
  final n = d.findings.items.length;
  return [
    'Every phone goes back to standby.',
    'A mission report appears in the Console.',
    if (n > 0) '$n finding${n == 1 ? '' : 's'} stay in the feed.',
    if (m?.inputs.any((i) => i.type == 'photo') ?? false) 'The enrolled photo and its face code are wiped.',
  ];
}
