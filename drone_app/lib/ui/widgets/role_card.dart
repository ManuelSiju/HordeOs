// RoleCard: the big role name (42), why this phone has it, and two key numbers (32).
// Role change = 420 ms colour flood on the card (docs/OWNER_GUIDE.md "UI and design").
// Relay never animates and is dimmed; reduced-motion settings are respected.

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../theme.dart';

class RoleMetric {
  const RoleMetric(this.value, this.label);
  final String value;
  final String label;
}

class RoleCard extends StatelessWidget {
  const RoleCard({super.key, required this.role, required this.reason, required this.metrics});

  final HordeRole role;
  final String reason;
  final List<RoleMetric> metrics;

  @override
  Widget build(BuildContext context) {
    final relay = role.key == 'relay';
    final card = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: HordeColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: role.color, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('ACTIVE ROLE', style: HordeType.label),
              const Spacer(),
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: role.color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(role.icon, color: role.color, size: 22),
              ),
            ],
          ),
          // Tap the role name: one line on what this role means.
          GestureDetector(
            onTap: () => ShadToaster.maybeOf(context)?.show(ShadToast(
              alignment: Alignment.topCenter,
              title: Text(role.name, style: HordeType.heading.copyWith(fontSize: 16, color: role.color)),
              description: Text(role.desc, style: HordeType.bodyMuted),
            )),
            child: Text(role.name, style: HordeType.roleName.copyWith(color: role.color)),
          ),
          const SizedBox(height: 6),
          Text(reason, style: HordeType.bodyMuted),
          if (metrics.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: HordeColors.border),
            const SizedBox(height: 12),
            Row(
              children: [
                for (final m in metrics)
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(m.value, style: HordeType.keyNumber),
                        ),
                        const SizedBox(height: 4),
                        Text(m.label, style: HordeType.label),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );

    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (relay) return Opacity(opacity: 0.72, child: card);
    if (reduced) return card;
    // Keyed by role: the flood plays once per role change, never continuously.
    return card
        .animate(key: ValueKey(role.key))
        .scaleXY(begin: 0.985, end: 1, duration: 420.ms, curve: const Cubic(0.22, 1, 0.36, 1))
        .boxShadow(
          begin: BoxShadow(color: role.color.withValues(alpha: 0.35), blurRadius: 0, spreadRadius: 0),
          end: BoxShadow(color: role.color.withValues(alpha: 0), blurRadius: 16, spreadRadius: 8),
          borderRadius: BorderRadius.circular(18),
          duration: 420.ms,
        );
  }
}
