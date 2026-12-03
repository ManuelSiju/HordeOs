// "Are you OK?" (Fall check, part of the Beacon SOS flow): full screen over
// everything after a fall or a long stillness. One big "I'm OK"; otherwise SOS
// starts by itself when the countdown ends (AppState._askOk).

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app_state.dart';
import '../theme.dart';

class OkPrompt extends StatelessWidget {
  const OkPrompt({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final orange = HordeRole.of('beacon').color;
    return Material(
      color: HordeColors.background,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Spacer(),
            Icon(LucideIcons.triangleAlert, color: orange, size: 48),
            const SizedBox(height: 16),
            Text('Are you OK?', textAlign: TextAlign.center, style: HordeType.roleName.copyWith(color: orange)),
            const SizedBox(height: 8),
            Text(app.okReason, textAlign: TextAlign.center, style: HordeType.bodyMuted),
            const SizedBox(height: 28),
            Text('${app.okLeft}', textAlign: TextAlign.center, style: HordeType.keyNumber.copyWith(fontSize: 72)),
            Text('seconds until SOS starts by itself', textAlign: TextAlign.center, style: HordeType.meta),
            const Spacer(),
            ShadButton(height: 72, onPressed: app.imOk, child: const Text("I'm OK", style: TextStyle(fontSize: 24))),
            const SizedBox(height: 12),
            ShadButton.outline(
              height: 56,
              onPressed: app.sosNow,
              child: Text('Send SOS now', style: TextStyle(fontSize: 18, color: orange)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The Fall check switch (Join screen and Consent sheet). Off by default.
class FallCheckRow extends StatelessWidget {
  const FallCheckRow({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(
        color: HordeColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HordeColors.border),
      ),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Fall check', style: HordeType.body.copyWith(fontWeight: FontWeight.w600)),
            Text(
              'After a fall or ${AppState.stillAfterS ~/ 60} min without moving, asks "Are you OK?"; '
              'no answer in ${AppState.okSeconds} s starts SOS. Only while the app is open.',
              style: HordeType.bodyMuted.copyWith(fontSize: 14),
            ),
          ]),
        ),
        const SizedBox(width: 8),
        ShadSwitch(value: app.fallCheck, onChanged: app.setFallCheck),
      ]),
    );
  }
}
