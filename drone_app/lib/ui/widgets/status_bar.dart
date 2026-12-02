// StatusBar: top strip of the Drone screen. Horde name, drones online,
// LEADER badge (leadership is a badge on top of the role), battery, invite.

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../theme.dart';
import 'horde_mark.dart';

class StatusBar extends StatelessWidget {
  const StatusBar({
    super.key,
    required this.hordeName,
    required this.online,
    required this.isLeader,
    required this.battery,
    required this.charging,
    required this.hasLeader,
    this.onInvite,
  });

  final String hordeName;
  final int online;
  final bool isLeader;
  final int battery;
  final bool charging;
  final bool hasLeader; // false while an election is running
  final VoidCallback? onInvite;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
      decoration: const BoxDecoration(
        color: HordeColors.surface,
        border: Border(bottom: BorderSide(color: HordeColors.border)),
      ),
      child: Row(
        children: [
          const HordeMark(size: 24),
          const SizedBox(width: 10),
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: hasLeader ? HordeColors.ok : HordeColors.warn,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          // Left group takes all spare width; inside it only the name may shorten
          // (narrow screens / big system fonts), the online count never does.
          Expanded(
            child: Row(children: [
              Flexible(
                child: Text(
                  hordeName,
                  style: HordeType.meta.copyWith(fontSize: 16, color: HordeColors.text, fontWeight: FontWeight.w700),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              const Icon(LucideIcons.users, size: 16, color: HordeColors.muted),
              const SizedBox(width: 4),
              Text('$online', style: HordeType.meta.copyWith(fontSize: 16, color: HordeColors.text)),
            ]),
          ),
          const SizedBox(width: 8),
          if (isLeader)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: HordeColors.leader.withValues(alpha: 0.18),
                border: Border.all(color: HordeColors.leader.withValues(alpha: 0.45)),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(LucideIcons.crown, size: 14, color: HordeColors.leader),
                const SizedBox(width: 4),
                Text('LEADER', style: HordeType.label.copyWith(color: HordeColors.leader, fontWeight: FontWeight.w700)),
              ]),
            ),
          const SizedBox(width: 8),
          if (charging) const Icon(LucideIcons.zap, size: 14, color: HordeColors.muted),
          Text('$battery%', style: HordeType.meta.copyWith(fontSize: 16, color: HordeColors.text)),
          if (onInvite != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Invite: join code and dashboard',
              onPressed: onInvite,
              icon: const Icon(LucideIcons.qrCode, color: HordeColors.text),
            ),
        ],
      ),
    );
  }
}
