// PhoneNode: one drone as a compact tile (Console node grid, Drone idle surface).
// Shows role dot + name + role label + battery; crown if leader; greyed when dead.
// Long-press shows the raw scores (useful when filming the election).

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/drain.dart' show approxTime;
import '../theme.dart';

class PhoneNode extends StatelessWidget {
  const PhoneNode({super.key, required this.row, this.compact = false});

  /// Console grid (3 columns): smaller name, no "(you)".
  final bool compact;

  /// One entry of Drone.droneViews().
  final Map<String, Object?> row;

  @override
  Widget build(BuildContext context) {
    final live = (row['live'] as Map?) ?? const {};
    final tte = live['tte_s'] is int ? live['tte_s'] as int : null;
    final alive = row['status'] == 'alive';
    final isLeader = row['role'] == 'leader';
    // M1 has no task roles yet: everyone is on standby, leader is a badge.
    final role = HordeRole.display((row['task_role'] as String?) ?? 'standby',
        label: row['role_label'] as String?, hue: row['role_hue'] as String?);
    final color = alive ? role.color : HordeColors.dead;
    final name = '${row['name'] ?? '?'}'.replaceFirst(RegExp(r'^(Samsung|OPPO|Galaxy) '), '');
    final self = row['self'] == true;
    return Tooltip(
      triggerMode: TooltipTriggerMode.longPress,
      message: '${row['name']}\n${row['platform']} · ${row['status']}\n'
          'leader score ${row['leader_score']} · brain score ${row['brain_score']}'
          '${row['eligible'] == true ? '' : '\nnot leader-eligible'}',
      textStyle: HordeType.meta.copyWith(color: HordeColors.text),
      child: Opacity(
        opacity: alive ? 1 : 0.4,
        child: Container(
          padding: EdgeInsets.all(compact ? 8 : 10),
          decoration: BoxDecoration(
            color: HordeColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isLeader && alive ? HordeColors.leader.withValues(alpha: 0.6) : HordeColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                  if (isLeader) ...[
                    const SizedBox(width: 6),
                    const Icon(LucideIcons.crown, size: 14, color: HordeColors.leader),
                  ],
                  const Spacer(),
                  Text(alive ? '${live['battery'] ?? '?'}%' : 'OFFLINE', style: HordeType.meta),
                ],
              ),
              // Predicted time to empty (core/drain.dart), once it is under an hour.
              if (alive && tte != null && tte < 3600)
                Text('${approxTime(tte)} left',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: HordeType.meta.copyWith(color: tte < 600 ? HordeColors.warn : HordeColors.muted)),
              const SizedBox(height: 6),
              Text(self && !compact ? '$name (you)' : name,
                  maxLines: 1,
                  style: HordeType.body.copyWith(fontWeight: FontWeight.w600, fontSize: compact ? 15 : 16),
                  overflow: TextOverflow.ellipsis),
              Text(role.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: HordeType.meta.copyWith(color: color)),
            ],
          ),
        ),
      ),
    );
  }
}
