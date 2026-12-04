// MissionTile: one mission in the launcher grid (title + subtitle from YAML).
// "Coming" when the horde offers no phone with the tools it needs.

import 'package:flutter/material.dart';

import '../../core/missions.dart';
import '../theme.dart';

class MissionTile extends StatelessWidget {
  const MissionTile({super.key, required this.mission, required this.selected, required this.coming, required this.onTap});

  final Mission mission;
  final bool selected;
  final bool coming;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? HordeColors.elevated : HordeColors.background,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? HordeColors.text : HordeColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            Row(children: [
              Flexible(child: Text(mission.title, style: HordeType.body.copyWith(fontWeight: FontWeight.w700))),
              if (coming) ...[
                const SizedBox(width: 6),
                Text('COMING', style: HordeType.label.copyWith(color: HordeColors.warn)),
              ],
            ]),
            Text(mission.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: HordeType.meta),
          ]),
        ),
      ),
    );
  }
}
