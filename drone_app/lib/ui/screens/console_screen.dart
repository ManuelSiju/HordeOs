// Console (DEVELOPMENT_NOTES.md section 9 screen 3): the coordinator's view. One responsive
// screen. Phone width: command bar, goal bar, horde nodes, Findings feed.
// Wide (>= 900 px): nodes + metrics left, Findings + events right (the full v1.2
// dashboard layout comes later). Every number is measured; unknown = "—".

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../app_state.dart';
import '../../core/drone.dart';
import '../../core/goal_planner.dart';
import '../overlays/confirm_sheet.dart';
import '../overlays/finding_takeover.dart';
import '../overlays/mission_launcher.dart';
import '../overlays/note_sheet.dart';
import '../theme.dart';
import '../widgets/event_row.dart';
import '../widgets/finding_card.dart';
import '../widgets/goal_chat.dart';
import '../widgets/metric_tile.dart';
import '../widgets/phone_node.dart';
import '../widgets/preflight_panel.dart';
import '../widgets/report_panel.dart';
import '../widgets/reason_toast.dart';

class ConsoleScreen extends StatefulWidget {
  const ConsoleScreen({super.key, required this.app});
  final AppState app;

  @override
  State<ConsoleScreen> createState() => _ConsoleScreenState();
}

class _ConsoleScreenState extends State<ConsoleScreen> {
  int _handoffSeen = -1;

  final _goal = TextEditingController();
  final List<ChatMessage> _chat = [];

  @override
  void initState() {
    super.initState();
    widget.app.takeover.addListener(_onTakeover);
  }

  @override
  void dispose() {
    widget.app.takeover.removeListener(_onTakeover);
    _goal.dispose();
    super.dispose();
  }

  void _onTakeover() {
    final id = widget.app.takeover.value;
    if (id == null || !mounted) return;
    widget.app.takeover.value = null;
    showFindingTakeover(context, widget.app, id);
  }

  /// Goal chat: the planner answers with what the phones here can do right now.
  Future<void> _plan(Drone d) async {
    final text = _goal.text.trim();
    if (text.isEmpty) return;
    FocusScope.of(context).unfocus();
    _goal.clear();
    // Goal AI (D25): this phone's model, another horde phone's, or the rules.
    var waiting = ChatMessage.waiting('Understanding your goal…');
    setState(() {
      _chat
        ..add(ChatMessage.user(text))
        ..add(waiting);
      if (_chat.length > 12) _chat.removeRange(0, _chat.length - 12);
    });
    final (intent, note) = await widget.app.goalIntent(text, status: (st) {
      if (!mounted) return;
      setState(() {
        final i = _chat.indexOf(waiting);
        waiting = ChatMessage.waiting(st);
        if (i >= 0) _chat[i] = waiting;
      });
    });
    if (!mounted) return;
    final plan = planGoal(text, d.missions, d.planDevices(), intent: intent);
    setState(() {
      final i = _chat.indexOf(waiting);
      final card = ChatMessage.horde(plan, note: note);
      if (i >= 0) {
        _chat[i] = card;
      } else {
        _chat.add(card);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final d = app.drone!;
    _handoffSeen = toastHandoff(context, _handoffSeen, d.handoffN, d.lastHandoff);
    final rows = d.droneViews()
      ..sort((a, b) {
        final la = a['role'] == 'leader' ? 0 : 1, lb = b['role'] == 'leader' ? 0 : 1;
        return la != lb ? la - lb : '${a['name']}'.compareTo('${b['name']}');
      });
    final online = rows.where((r) => r['status'] == 'alive').length;
    final m = d.activeMission;
    final wide = MediaQuery.sizeOf(context).width >= 900;

    final nodes = _Panel(
      title: 'Phones in the horde',
      // Only once something has actually recovered (a leader or a task moved).
      trailing: d.lastFailoverMs == null
          ? null
          : Text('Recovered in ${(d.lastFailoverMs! / 1000).toStringAsFixed(1)} s',
              style: HordeType.meta.copyWith(color: HordeColors.ok)),
      child: GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        childAspectRatio: 0.95, // room for "~2 min left" under the battery
        children: [
          for (final r in rows)
            GestureDetector(
              onTap: r['self'] == true ? null : () => _confirmRemove(context, d, r),
              child: PhoneNode(row: r, compact: true),
            ),
        ],
      ),
    );
    final metrics = _metrics(d);
    final feed = _Findings(app: app, drone: d);
    // Before a mission: preflight checks. After one: its report (item 15).
    final report = d.report.last;
    final before = <Widget>[
      if (m == null && report != null) ReportPanel(report: report, downloadBase: _downloadBase(app)),
      if (m == null) PreflightPanel(rows: d.preflightRows()),
    ];

    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          _CommandBar(app: app, drone: d, online: online, missionTitle: m?.title),
          _GoalBar(controller: _goal, onPlan: () => _plan(d)),
          if (_chat.isNotEmpty)
            GoalChatPanel(
              messages: _chat,
              onStart: (id) => showMissionLauncher(context, app, preselect: id),
              onClose: () => setState(_chat.clear),
              // Only phones that hold a model file see the switch (D25); others ask the horde.
            ),
          Expanded(
            child: wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: ListView(padding: const EdgeInsets.all(16), children: [...before, metrics, nodes])),
                    Expanded(child: ListView(padding: const EdgeInsets.all(16), children: [feed, _events(d)])),
                  ])
                // Phone width: what needs a person first (Findings), then the phones, then numbers.
                : ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 24), children: [...before, feed, nodes, metrics]),
          ),
        ]),
      ),
    );
  }

  /// Where a browser can download /report.txt: this phone's server, or in the web
  /// app the drone that served it.
  String? _downloadBase(AppState app) {
    if (kIsWeb) return '${Uri.base.origin}/';
    return app.dashboardUrl();
  }

  /// Tap a phone -> confirm -> the leader removes it and rotates the horde key.
  Future<void> _confirmRemove(BuildContext context, Drone d, Map<String, Object?> r) async {
    final name = '${r['name']}';
    final isLeader = r['role'] == 'leader';
    final ok = await showShadDialog<bool>(
      context: context,
      builder: (ctx) => ShadDialog.alert(
        title: Text('Remove $name?'),
        description: Text(isLeader
            ? "$name is leading the horde and can't be removed. Leave on that phone instead."
            : 'The horde key changes; $name is locked out. Old invites stop working.'),
        actions: [
          ShadButton.outline(child: const Text('Cancel'), onPressed: () => Navigator.of(ctx).pop(false)),
          if (!isLeader)
            ShadButton.destructive(child: const Text('Remove'), onPressed: () => Navigator.of(ctx).pop(true)),
        ],
      ),
    );
    if (ok == true) d.requestRemove('${r['id']}');
  }

  Widget _metrics(Drone d) {
    final mm = d.missionMetrics();
    String fps(Object? x10) => x10 is int && x10 > 0 ? (x10 / 10).toStringAsFixed(1) : '—';
    final rejected = d.rejected.values.fold<int>(0, (a, b) => a + b);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: GridView.count(
        crossAxisCount: 3,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        childAspectRatio: 1.15, // room for a two-line label ("Rejected messages")
        children: [
          MetricTile(label: 'AI checks/s', value: fps(mm['det_fps10'])),
          MetricTile(label: 'Findings', value: '${mm['findings']}', color: (mm['findings'] as int) > 0 ? HordeColors.alert : HordeColors.text),
          GestureDetector(
            onTap: () => showRejected(context, d),
            child: MetricTile(label: 'Blocked messages', value: '$rejected', color: rejected > 0 ? HordeColors.warn : HordeColors.text),
          ),
        ],
      ),
    );
  }

  Widget _events(Drone d) {
    final events = d.events.all.reversed.toList();
    final nowMs = (d.now() * 1000).round();
    return _Panel(
      title: 'Events',
      child: EventList(events: events, nowMs: nowMs, shrink: true, limit: 40),
    );
  }
}

class _CommandBar extends StatelessWidget {
  const _CommandBar({required this.app, required this.drone, required this.online, required this.missionTitle});
  final AppState app;
  final Drone drone;
  final int online;
  final String? missionTitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 8, 12, 8),
      decoration: const BoxDecoration(
        color: HordeColors.surface,
        border: Border(bottom: BorderSide(color: HordeColors.border)),
      ),
      child: Row(children: [
        IconButton(
          tooltip: 'Back to this phone',
          onPressed: () => app.showConsole(false),
          icon: const Icon(LucideIcons.arrowLeft, color: HordeColors.text),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Text('Console', style: HordeType.heading.copyWith(fontSize: 18)),
              const SizedBox(width: 8),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: missionTitle == null ? HordeColors.elevated : HordeColors.text,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    (missionTitle ?? 'No mission').toUpperCase(),
                    overflow: TextOverflow.ellipsis,
                    style: HordeType.label.copyWith(
                      color: missionTitle == null ? HordeColors.muted : HordeColors.background,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ]),
            Text(
                '$online online · ${_happening(drone)}'
                '${drone.otherHordes > 0 ? ' · ${drone.otherHordes} other horde${drone.otherHordes == 1 ? '' : 's'} nearby' : ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: HordeType.meta),
          ]),
        ),
        // Message every phone in the horde (works with or without a mission).
        IconButton(
          tooltip: 'Message the horde',
          onPressed: () => showNoteSheet(context, app),
          icon: const Icon(LucideIcons.messageSquare, color: HordeColors.text),
        ),
        const SizedBox(width: 4),
        // While a mission runs, End is one tap away (same confirmation as before);
        // otherwise Mission opens the launcher.
        if (missionTitle != null)
          ShadButton.destructive(
            height: 40,
            leading: const Icon(LucideIcons.square, size: 14),
            onPressed: () async {
              final go = await confirmSheet(context,
                  title: 'End $missionTitle?', effects: endMissionEffects(drone), action: 'End mission');
              if (go) drone.stopMission();
            },
            child: const Text('End'),
          )
        else
          ShadButton(
            height: 40,
            onPressed: () => showMissionLauncher(context, app),
            child: const Text('Mission'),
          ),
      ]),
    );
  }
}

/// One line: what the horde is doing right now (bug bash: every screen says it).
String _happening(Drone d) {
  if (d.leader.isEmpty || d.electionSince != null) return 'electing a leader…';
  final m = d.activeMission;
  if (m == null) return 'ready';
  final tasks = d.table.all.toList();
  final running = tasks.where((t) => t.status == 'running' || t.status == 'assigned').toList();
  final phones = running.map((t) => t.assigned).toSet().length;
  final waiting = tasks.where((t) => t.status == 'pending').toList();
  if (running.isEmpty && waiting.isNotEmpty) {
    return '${m.title}: waiting, ${waiting.first.reason.isEmpty ? 'no phone can run it yet' : waiting.first.reason}';
  }
  return '${m.title} on $phones phone${phones == 1 ? '' : 's'}'
      '${waiting.isEmpty ? '' : ' · ${waiting.length} task${waiting.length == 1 ? '' : 's'} waiting'}';
}

class _GoalBar extends StatelessWidget {
  const _GoalBar({required this.controller, required this.onPlan});
  final TextEditingController controller;
  final VoidCallback onPlan;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: HordeColors.border))),
      child: Row(children: [
        Expanded(
          child: ShadInput(
            controller: controller,
            placeholder: const Text('Describe a goal…'),
            onSubmitted: (_) => onPlan(),
          ),
        ),
        const SizedBox(width: 8),
        ShadButton.outline(height: 40, onPressed: onPlan, child: const Text('Plan')),
      ]),
    );
  }
}

class _Findings extends StatelessWidget {
  const _Findings({required this.app, required this.drone});
  final AppState app;
  final Drone drone;

  @override
  Widget build(BuildContext context) {
    final items = drone.findings.items.toList()
      ..sort((a, b) {
        // Urgent first: new + high, then new, then the rest (newest first within each).
        int rank(f) => f.status == 'new' ? (f.high ? 0 : 1) : 2;
        return rank(a) - rank(b);
      });
    final fresh = items.where((f) => f.status == 'new').length;
    return _Panel(
      title: 'Findings',
      trailing: Text(fresh == 0 ? (items.isEmpty ? 'none yet' : 'all reviewed') : '$fresh new',
          style: HordeType.meta.copyWith(color: fresh == 0 ? HordeColors.muted : HordeColors.alert)),
      child: items.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                drone.activeMission == null
                    ? 'No mission running. Tap Mission or describe a goal.'
                    : 'Nothing found yet. Findings appear here within seconds.',
                style: HordeType.bodyMuted,
              ),
            )
          : Column(children: [
              for (final f in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: FindingCard(
                    finding: f,
                    mission: drone.missions[f.mission],
                    snapshot: drone.findings.snaps[f.id],
                    nameOf: (id) => drone.display(id).replaceAll(' (me)', ''),
                    onAction: (a) => app.actOnFinding(f.id, a),
                    onOpen: () => showFindingTakeover(context, app, f.id),
                  ),
                ),
            ]),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text(title.toUpperCase(), style: HordeType.label),
          const Spacer(),
          ?trailing,
        ]),
        const SizedBox(height: 8),
        child,
      ]),
    );
  }
}
