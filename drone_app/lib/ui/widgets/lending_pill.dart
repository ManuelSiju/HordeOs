// LendingPill: what this phone currently lends ("Lending: camera to Brain (A73)").
// Tap opens the Consent sheet (M2). With nothing lent it is a plain status line.

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../theme.dart';

class LendingPill extends StatelessWidget {
  const LendingPill({super.key, required this.text, this.onTap});

  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: HordeColors.elevated,
      shape: const StadiumBorder(side: BorderSide(color: HordeColors.border)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              const Icon(LucideIcons.shield, size: 18, color: HordeColors.muted),
              const SizedBox(width: 8),
              Expanded(child: Text(text, style: HordeType.body, overflow: TextOverflow.ellipsis)),
              if (onTap != null) const Icon(LucideIcons.chevronDown, size: 18, color: HordeColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}
