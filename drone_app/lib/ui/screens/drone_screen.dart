// Drone home: status bar (role, term, leader, battery), peers, event log.
// M1 shows Leader vs Drone only; task roles (Brain, Eyes, ...) arrive in M2.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_state.dart';
import '../../core/drone.dart';
import '../../core/events.dart';
import '../theme.dart';
import '../widgets/peer_card.dart';

class DroneScreen extends StatelessWidget {
  const DroneScreen({super.key, required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final d = app.drone!;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              _StatusBar(app: app, drone: d),
              const TabBar(
                labelStyle: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                unselectedLabelStyle: TextStyle(fontSize: 16),
                tabs: [Tab(text: 'Horde'), Tab(text: 'Events')],
              ),
              Expanded(
                child: TabBarView(children: [_PeerList(drone: d), _EventList(events: d.events.all)]),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.app, required this.drone});
  final AppState app;
  final Drone drone;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final leading = drone.isLeader;
    final color = leading ? HordeColors.leader : HordeColors.drone;
    final live = drone.profile.live;
    final online = drone.peers.alive(drone.now()).length + 1;
    final leaderName = drone.leader.isEmpty ? 'electing…' : drone.display(drone.leader);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [color.withValues(alpha: 0.25), HordeColors.background],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (leading) const Padding(padding: EdgeInsets.only(right: 8), child: Text('👑', style: TextStyle(fontSize: 32))),
              Expanded(child: Text(leading ? 'LEADER' : 'DRONE', style: t.displaySmall?.copyWith(color: color))),
              IconButton(
                tooltip: 'Join code & dashboard',
                iconSize: 32,
                icon: const Icon(Icons.qr_code_2),
                onPressed: () => _showJoin(context),
              ),
            ],
          ),
          Text(drone.name, style: t.titleMedium),
          const SizedBox(height: 12),
          Row(
            children: [
              _Stat(label: 'term', value: '${drone.term}'),
              _Stat(label: 'online', value: '$online'),
              _Stat(label: 'battery', value: '${live['battery']}%${live['charging'] == true ? '⚡' : ''}'),
              _Stat(label: 'rejected', value: '${drone.rejected.values.fold<int>(0, (a, b) => a + b)}'),
            ],
          ),
          const SizedBox(height: 8),
          Text('Leader: $leaderName', style: t.bodyLarge),
          if (drone.lastFailoverMs != null) Text('Last failover: ${drone.lastFailoverMs} ms', style: t.bodySmall),
          if (!app.multicastOk) Text('Multicast lock unavailable: broadcasts may be dropped', style: t.bodySmall?.copyWith(color: HordeColors.warn)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: app.leave,
            icon: const Icon(Icons.logout),
            label: const Text('Leave horde'),
          ),
        ],
      ),
    );
  }

  void _showJoin(BuildContext context) {
    final join = app.joinString();
    final url = app.dashboardUrl();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Join this horde'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Treat the join code like a password: it contains the mesh key.'),
            const SizedBox(height: 12),
            SelectableText(join, style: const TextStyle(fontSize: 16, fontFamily: 'monospace')),
            if (url != null) ...[
              const SizedBox(height: 16),
              const Text('Dashboard (open in any phone browser on this Wi-Fi):'),
              SelectableText(url, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: join));
              Navigator.pop(ctx);
            },
            child: const Text('Copy code'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: t.headlineSmall),
          Text(label, style: t.labelMedium),
        ],
      ),
    );
  }
}

class _PeerList extends StatelessWidget {
  const _PeerList({required this.drone});
  final Drone drone;

  @override
  Widget build(BuildContext context) {
    final rows = drone.droneViews();
    rows.sort((a, b) {
      final la = a['role'] == 'leader' ? 0 : 1;
      final lb = b['role'] == 'leader' ? 0 : 1;
      if (la != lb) return la - lb;
      return (b['leader_score'] as int).compareTo(a['leader_score'] as int);
    });
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      children: [
        for (final r in rows) PeerCard(row: r),
        if (rows.length == 1)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Looking for other drones on this Wi-Fi…\nShare the join code (top right).',
                textAlign: TextAlign.center),
          ),
      ],
    );
  }
}

class _EventList extends StatelessWidget {
  const _EventList({required this.events});
  final List<HordeEvent> events;

  @override
  Widget build(BuildContext context) {
    final list = events.reversed.toList();
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      itemCount: list.length,
      itemBuilder: (context, i) {
        final e = list[i];
        final color = switch (e.level) {
          'alert' => HordeColors.alert,
          'warn' => HordeColors.warn,
          _ => e.kind == 'election' ? HordeColors.leader : HordeColors.text,
        };
        final secs = (e.tMs / 1000).toStringAsFixed(1);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text.rich(TextSpan(children: [
            TextSpan(text: '${secs}s  ', style: const TextStyle(color: HordeColors.muted, fontSize: 16)),
            TextSpan(text: e.text, style: TextStyle(color: color, fontSize: 16)),
          ])),
        );
      },
    );
  }
}
