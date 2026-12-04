// EventRow: one event in plain language (what happened · why · effect, with an
// icon); tap for the exact log line. EventList: filters All / Findings / Devices /
// Security and a "Show technical details" switch for protocol chatter (terms,
// leases, attempts). Time is local clock time for humans only (never logic).

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/drone.dart';
import '../../core/events.dart';
import '../plain_event.dart';
import '../theme.dart';

String _clock(int nowMs, int tMs) {
  final when = DateTime.now().subtract(Duration(milliseconds: nowMs - tMs));
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(when.hour)}:${two(when.minute)}:${two(when.second)}';
}

class EventRow extends StatelessWidget {
  const EventRow({super.key, required this.event, required this.nowMs});

  final HordeEvent event;

  /// The drone clock "now" in ms, to turn event.tMs into a wall-clock label.
  final int nowMs;

  void _detail(BuildContext context, PlainEvent p) {
    showShadDialog<void>(
      context: context,
      builder: (ctx) => ShadDialog(
        title: Text(p.title),
        description: Text('${_clock(nowMs, event.tMs)} · ${event.kind} · ${event.level}', style: HordeType.meta),
        actions: [ShadButton.outline(child: const Text('Close'), onPressed: () => Navigator.of(ctx).pop())],
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (p.why.isNotEmpty) Text('Why: ${p.why}', style: HordeType.body),
            if (p.effect.isNotEmpty) Text('Effect: ${p.effect}', style: HordeType.body),
            const SizedBox(height: 10),
            Text('Log line', style: HordeType.label),
            const SizedBox(height: 4),
            SelectableText(event.text, style: HordeType.meta.copyWith(color: HordeColors.text)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = plainEvent(event);
    final sub = [if (p.why.isNotEmpty) p.why, if (p.effect.isNotEmpty) p.effect].join(' · ');
    return GestureDetector(
      onTap: () => _detail(context, p),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
        decoration: BoxDecoration(
          color: HordeColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: HordeColors.border),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(p.icon, size: 18, color: p.color)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p.title, style: HordeType.body.copyWith(fontWeight: FontWeight.w600)),
              if (sub.isNotEmpty) Text(sub, style: HordeType.bodyMuted.copyWith(fontSize: 14)),
            ]),
          ),
          const SizedBox(width: 8),
          Text(_clock(nowMs, event.tMs), style: HordeType.meta),
        ]),
      ),
    );
  }
}

/// Filterable event list. [shrink]: inside another scroll view (Console panel).
class EventList extends StatefulWidget {
  const EventList({super.key, required this.events, required this.nowMs, this.shrink = false, this.limit = 200});
  final List<HordeEvent> events; // newest first
  final int nowMs;
  final bool shrink;
  final int limit;

  @override
  State<EventList> createState() => _EventListState();
}

class _EventListState extends State<EventList> {
  String _filter = 'all';
  bool _technical = false;

  @override
  Widget build(BuildContext context) {
    final rows = <HordeEvent>[];
    for (final e in widget.events) {
      final p = plainEvent(e);
      if (p.technical && !_technical) continue;
      if (_filter != 'all' && p.group != _filter) continue;
      rows.add(e);
      if (rows.length >= widget.limit) break;
    }
    final header = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      // One scrollable row of filters (four chips don't fit a narrow phone).
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final (id, label) in const [
            ('all', 'All'),
            ('findings', 'Findings'),
            ('devices', 'Devices'),
            ('security', 'Security'),
          ]) ...[
            _Chip(label: label, active: _filter == id, onTap: () => setState(() => _filter = id)),
            const SizedBox(width: 6),
          ],
        ]),
      ),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(child: Text('Show technical details', style: HordeType.meta)),
        ShadSwitch(value: _technical, onChanged: (v) => setState(() => _technical = v)),
      ]),
      const SizedBox(height: 6),
      if (rows.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('Nothing yet.', style: HordeType.bodyMuted)),
    ]);
    if (widget.shrink) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        header,
        for (final e in rows) EventRow(event: e, nowMs: widget.nowMs),
      ]);
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      itemCount: rows.length + 1,
      itemBuilder: (_, i) => i == 0 ? header : EventRow(event: rows[i - 1], nowMs: widget.nowMs),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: active ? HordeColors.text : HordeColors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: active ? HordeColors.text : HordeColors.border),
          ),
          child: Text(label,
              style: HordeType.body.copyWith(fontSize: 14, color: active ? HordeColors.background : HordeColors.text)),
        ),
      );
}

/// Tap on "Rejected messages": how many, and why, in words.
void showRejected(BuildContext context, Drone d) {
  final rows = d.rejected.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  showShadDialog<void>(
    context: context,
    builder: (ctx) => ShadDialog(
      title: const Text('Rejected messages'),
      description: Text('Every message in the horde is signed. These were refused and changed nothing.',
          style: HordeType.bodyMuted),
      actions: [ShadButton.outline(child: const Text('Close'), onPressed: () => Navigator.of(ctx).pop())],
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (rows.isEmpty) Text('None so far.', style: HordeType.body),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                Expanded(child: Text(rejectReason(r.key), style: HordeType.body)),
                Text('${r.value}', style: HordeType.body.copyWith(fontWeight: FontWeight.w700)),
              ]),
            ),
        ]),
      ),
    ),
  );
}
