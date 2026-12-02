// LiveSurface: the role's live view on the Drone screen, picked by the mission's
// `live_surface` value (CLAUDE.md section 9). Unknown values fall back to `none`.
// M1 implements `none` (shows [idle], e.g. the horde grid); camera_boxes,
// face_boxes, sound_level, signal_finder and sos arrive with their missions.

import 'package:flutter/material.dart';

import '../theme.dart';

class LiveSurface extends StatelessWidget {
  const LiveSurface({super.key, required this.kind, required this.role, this.idle});

  final String kind;
  final HordeRole role;

  /// What `none` shows: the horde, events... (role-independent content).
  final Widget? idle;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: HordeColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: HordeColors.border),
      ),
      child: switch (kind) {
        // Mission surfaces are added here as they are built (M2+).
        _ => idle ?? _RoleIdle(role: role),
      },
    );
  }
}

class _RoleIdle extends StatelessWidget {
  const _RoleIdle({required this.role});
  final HordeRole role;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(role.icon, color: role.color, size: 34),
          const SizedBox(height: 8),
          Text(role.name, style: HordeType.heading),
          Text(role.desc, style: HordeType.bodyMuted),
        ],
      ),
    );
  }
}
