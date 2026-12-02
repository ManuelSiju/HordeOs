// ReasonToast: one-line "why" after a role or leader change, plus a haptic pulse.
// Example: "You are now Leader: best leader score 628".

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../theme.dart';

void showReasonToast(BuildContext context, String title, String reason, {Color color = HordeColors.text}) {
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
