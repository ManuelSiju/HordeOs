// ReasonToast: one-line "why" after a role or leader change, plus a haptic pulse.
// Example: "You are now Leader: best leader score 628".

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../theme.dart';

// One toast at a time (the toaster replaces the visible one). To stop bursts from
// flickering (leader change + handoff + finding in the same second):
// - the same title again within 5 s is dropped (no duplicates);
// - an alert-red toast stays at least 2.5 s; calmer toasts arriving meanwhile are dropped.
String _lastTitle = '';
bool _lastAlert = false;
final Stopwatch _shownFor = Stopwatch();

void showReasonToast(BuildContext context, String title, String reason, {Color color = HordeColors.text}) {
  final alert = color == HordeColors.alert;
  final age = _shownFor.isRunning ? _shownFor.elapsedMilliseconds : 1 << 30;
  if (title == _lastTitle && age < 5000) return;
  if (_lastAlert && !alert && age < 2500) return;
  _lastTitle = title;
  _lastAlert = alert;
  _shownFor
    ..reset()
    ..start();
  HapticFeedback.mediumImpact();
  ShadToaster.maybeOf(context)?.show(
    ShadToast(
      alignment: Alignment.topCenter,
      duration: const Duration(milliseconds: 3400),
      title: Row(children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Expanded(child: Text(title, style: HordeType.heading.copyWith(fontSize: 16))),
      ]),
      description: Text(reason, style: HordeType.bodyMuted),
    ),
  );
}

/// Toast a predictive handoff once ("A73 predicted empty in ~2 min" /
/// "Brain moved to J7 Max · 0 s downtime"). [seen] is the screen's last
/// handoff number; returns the new one. The first call only remembers it.
int toastHandoff(BuildContext context, int seen, int n, String text) {
  if (n == seen) return seen;
  if (seen >= 0 && text.isNotEmpty) {
    final i = text.indexOf(' → ');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!context.mounted) return;
      showReasonToast(context, i < 0 ? text : text.substring(0, i), i < 0 ? '' : text.substring(i + 3),
          color: HordeColors.warn);
    });
  }
  return n;
}
