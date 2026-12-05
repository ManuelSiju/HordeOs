// Finding takeover (DEVELOPMENT_NOTES.md section 9 overlay 3, full-screen form): a
// high-priority Finding fills the Commander's screen with the big snapshot and
// the mission's action buttons. Pressing an action sends finding.action to the
// leader (logged there) and closes the takeover.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app_state.dart';
import '../theme.dart';
import '../widgets/finding_card.dart';

Future<void> showFindingTakeover(BuildContext context, AppState app, String findingId) {
  HapticFeedback.heavyImpact();
  return Navigator.of(context).push(MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (ctx) => ListenableBuilder(
      listenable: app,
      builder: (ctx, _) {
        final d = app.drone;
        final f = d?.findings[findingId];
        if (d == null || f == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
          });
          return const Scaffold(backgroundColor: HordeColors.background);
        }
        final m = d.missions[f.mission];
        return Scaffold(
          backgroundColor: HordeColors.background,
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Row(children: [
                  const Icon(LucideIcons.triangleAlert, color: HordeColors.alert),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('${m?.title ?? f.mission} · new finding',
                        style: HordeType.heading.copyWith(color: HordeColors.alert)),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(LucideIcons.x, color: HordeColors.text),
                  ),
                ]),
                const SizedBox(height: 12),
                FindingCard(
                  big: true,
                  finding: f,
                  mission: m,
                  snapshot: d.findings.snaps[f.id],
                  nameOf: (id) => d.display(id).replaceAll(' (me)', ''),
                  onAction: (a) {
                    app.actOnFinding(f.id, a);
                    Navigator.of(ctx).pop();
                  },
                ),
              ],
            ),
          ),
        );
      },
    ),
  ));
}
