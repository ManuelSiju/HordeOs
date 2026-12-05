// Mission launcher (DEVELOPMENT_NOTES.md section 9 overlay 2): MissionTiles from
// missions/*.yaml, the chosen mission's `inputs` as generic form fields, Start.
// A mission is startable only when the horde offers every tool its required
// roles need; otherwise its tile says "Coming" and Start is disabled (never a
// stub presented as a feature).

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app_state.dart';
import '../../core/drone.dart';
import '../../core/missions.dart';
import '../local_reference.dart';
import 'confirm_sheet.dart';
import '../theme.dart';
import '../widgets/form_fields.dart';
import '../widgets/mission_tile.dart';
import '../widgets/reason_toast.dart';

/// Tools some live drone in the horde offers (from manifests).
Set<String> hordeTools(Drone d) => {
      for (final r in d.droneViews())
        if (r['status'] == 'alive') ...d.toolsOf('${r['id']}'),
    };

/// Required roles whose tool nobody offers; empty = startable.
List<String> missingTools(Mission m, Set<String> tools) => [
      for (final e in m.roles.entries)
        if (!e.value.optional && e.value.tools.isNotEmpty && !tools.contains(e.value.tools.first))
          e.value.tools.first,
    ];

Future<void> showMissionLauncher(BuildContext context, AppState app, {String? preselect}) {
  final d = app.drone!;
  // Sweep (the main mission) is preselected when nothing else is asked for.
  var chosen = preselect ??
      d.activeMission?.id ??
      (d.missions['sweep'] != null ? 'sweep' : d.missions.missions.firstOrNull?.id);
  final values = <String, Object?>{};
  return showShadSheet<void>(
    context: context,
    side: ShadSheetSide.bottom,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setState) {
      final tools = hordeTools(d);
      final m = chosen == null ? null : d.missions[chosen!];
      final missing = m == null ? const <String>[] : missingTools(m, tools);
      final running = d.activeMission;
      return ShadSheet(
        title: Text('Start a mission', style: HordeType.heading),
        description: Text('Pick what the horde should do. Phones are assigned automatically.', style: HordeType.bodyMuted),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (running != null) ...[
              ShadButton.destructive(
                height: 48,
                onPressed: () async {
                  final go = await confirmSheet(ctx,
                      title: 'End ${running.title}?', effects: endMissionEffects(d), action: 'End mission');
                  if (!go) return;
                  d.stopMission();
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: Text('End ${running.title}'),
              ),
              const SizedBox(height: 12),
            ],
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.6, // room for a two-line subtitle
              children: [
                for (final x in d.missions.missions)
                  MissionTile(
                    mission: x,
                    selected: x.id == chosen,
                    coming: missingTools(x, tools).isNotEmpty,
                    onTap: () => setState(() {
                      chosen = x.id;
                      values.clear();
                    }),
                  ),
              ],
            ),
            if (m != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: HordeColors.background,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: HordeColors.border),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (m.inputs.isEmpty)
                    Text('${m.title} needs no setup. The horde assigns phones automatically.', style: HordeType.bodyMuted),
                  for (final input in m.inputs)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: MissionInputField(
                        input: input,
                        value: values[input.key],
                        onChanged: (v) => values[input.key] = v,
                      ),
                    ),
                  if (m.privacy != null) ...[
                    const Divider(color: HordeColors.border),
                    Text(m.privacy!, style: HordeType.meta),
                  ],
                  if (missing.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('Coming: no phone in this horde offers ${missing.join(', ')} yet.',
                        style: HordeType.body.copyWith(color: HordeColors.warn)),
                  ],
                ]),
              ),
              const SizedBox(height: 12),
              ShadButton(
                height: 52,
                enabled: missing.isEmpty,
                onPressed: () {
                  for (final i in m.inputs) {
                    values.putIfAbsent(i.key, () => i.defaultValue);
                    if (i.required && values[i.key] == null) {
                      showReasonToast(ctx, '${i.label} is required', 'Fill it in to start ${m.title}.',
                          color: HordeColors.warn);
                      return;
                    }
                  }
                  d.startMission(m.id, {for (final e in values.entries) if (e.value != null) e.key: e.value});
                  // The picked photo stays on this device only (shown next to a possible match).
                  for (final i in m.inputs.where((i) => i.type == 'photo')) {
                    final v = values[i.key];
                    if (v is String) LocalReference.set(m.id, base64.decode(v));
                  }
                  Navigator.of(ctx).pop();
                  showReasonToast(context, 'Mission started: ${m.title}', m.goal);
                },
                child: Text('Start ${m.title}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
            ],
          ]),
        ),
      );
    }),
  );
}
