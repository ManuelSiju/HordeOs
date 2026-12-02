// One drone in the peer list: name, status, battery, leader and brain scores.

import 'package:flutter/material.dart';

import '../theme.dart';

class PeerCard extends StatelessWidget {
  const PeerCard({super.key, required this.row});
  final Map<String, Object?> row;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final live = (row['live'] as Map?) ?? const {};
    final status = row['status'] as String? ?? 'dead';
    final isLeader = row['role'] == 'leader';
    final dim = status != 'alive';
    final bench = live['bench'] == 'synthetic' ? ' (synthetic)' : '';
    return Opacity(
      opacity: dim ? 0.5 : 1,
      child: Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: isLeader ? HordeColors.leader : Colors.transparent, width: 2),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(color: HordeColors.status(status), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 10),
                  if (isLeader) const Text('👑 ', style: TextStyle(fontSize: 20)),
                  Expanded(
                    child: Text(
                      '${row['name']}${row['self'] == true ? '  (this device)' : ''}',
                      style: t.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text('${live['battery'] ?? '?'}%${live['charging'] == true ? '⚡' : ''}', style: t.titleMedium),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '${row['platform']} · $status · leader ${row['leader_score']} · brain ${row['brain_score']}'
                '${row['eligible'] == true ? '' : ' · not leader-eligible'}',
                style: t.bodySmall,
              ),
              Text('infer ${live['infer_ms']} ms$bench · link ${live['link']} · load ${live['load_pct']}%',
                  style: t.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}
