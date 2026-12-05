// Goal chat (item 9) under the Console goal bar: the person's goals as bubbles on
// the right, the horde's answer on the left as a plan card. The answer comes from
// goal_planner.dart (deterministic); Start opens the Mission launcher with that
// mission picked, so inputs (Seek's photo) are still asked for and confirmed.

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/goal_planner.dart';
import '../theme.dart';

class ChatMessage {
  ChatMessage.user(this.text)
      : plan = null,
        note = '',
        waiting = false;
  ChatMessage.horde(GoalPlan this.plan, {this.note = ''})
      : text = plan.summary,
        waiting = false;

  /// "Understanding your goal on Galaxy A73…" while an AI model reads it (D25).
  ChatMessage.waiting(this.text)
      : plan = null,
        note = '',
        waiting = true;
  final String text;
  final GoalPlan? plan;
  final String note; // the rules planned it, and why (one line)
  final bool waiting;
}

class GoalChatPanel extends StatefulWidget {
  const GoalChatPanel({super.key, required this.messages, required this.onStart, required this.onClose});
  final List<ChatMessage> messages;
  final void Function(String missionId) onStart;
  final VoidCallback onClose;

  @override
  State<GoalChatPanel> createState() => _GoalChatPanelState();
}

class _GoalChatPanelState extends State<GoalChatPanel> {
  final _scroll = ScrollController();

  @override
  void didUpdateWidget(GoalChatPanel old) {
    super.didUpdateWidget(old);
    // Keep the newest answer in view.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.5;
    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: HordeColors.border))),
      child: Stack(children: [
        ListView(
          controller: _scroll,
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          children: [
            for (final m in widget.messages)
              m.waiting ? _waiting(m.text) : (m.plan == null ? _userBubble(m.text) : _planCard(m.plan!, m.note)),
          ],
        ),
        Positioned(
          right: 4,
          top: 0,
          child: IconButton(
            tooltip: 'Close chat',
            icon: const Icon(LucideIcons.x, size: 18, color: HordeColors.muted),
            onPressed: widget.onClose,
          ),
        ),
      ]),
    );
  }

  Widget _userBubble(String text) => Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(top: 8, left: 48, right: 28),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(color: HordeColors.border, borderRadius: BorderRadius.circular(14)),
          child: Text(text, style: HordeType.body),
        ),
      );

  Widget _waiting(String text) => Container(
        margin: const EdgeInsets.only(top: 8, right: 32),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: HordeColors.background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: HordeColors.brain.withValues(alpha: 0.6)),
        ),
        child: Row(children: [
          const Icon(LucideIcons.sparkles, size: 18, color: HordeColors.brain),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: HordeType.body.copyWith(color: HordeColors.brain))),
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
      );

  Widget _planCard(GoalPlan p, String note) {
    final (color, word) = switch (p.status) {
      Feasibility.possible => (HordeColors.ok, 'Can do'),
      Feasibility.partial => (HordeColors.warn, 'Partly'),
      Feasibility.outOfScope => (HordeColors.muted, 'Not something HordeOS does'),
    };
    final m = p.mission;
    return Container(
      margin: const EdgeInsets.only(top: 8, right: 32),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: HordeColors.background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(p.status == Feasibility.possible ? LucideIcons.circleCheck : p.status == Feasibility.partial ? LucideIcons.circleAlert : LucideIcons.circleSlash,
              size: 18, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(m == null || p.status == Feasibility.outOfScope ? word : '$word · ${m.title}',
                style: HordeType.body.copyWith(color: color, fontWeight: FontWeight.w600)),
          ),

        ]),
        if (p.intent?.source == 'llm')
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(children: [
              const Icon(LucideIcons.sparkles, size: 14, color: HordeColors.brain),
              const SizedBox(width: 4),
              Expanded(
                child: Text('Goal understood by the AI model on ${p.intent!.by}',
                    style: HordeType.meta.copyWith(color: HordeColors.brain)),
              ),
            ]),
          ),
        const SizedBox(height: 4),
        Text(p.summary, style: HordeType.body),
        for (final s in p.steps) _step(p, s),
        for (final x in p.missing)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(LucideIcons.circleX, size: 16, color: HordeColors.warn),
              const SizedBox(width: 6),
              Expanded(child: Text(x, style: HordeType.body.copyWith(fontSize: 15, color: HordeColors.warn))),
            ]),
          ),
        if (note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(note, style: HordeType.meta)),
        for (final n in p.notes)
          Padding(padding: const EdgeInsets.only(top: 4), child: Text(n, style: HordeType.meta)),
        if (m != null && p.status != Feasibility.outOfScope) ...[
          const SizedBox(height: 10),
          p.status == Feasibility.possible
              ? ShadButton(onPressed: () => widget.onStart(m.id), child: Text('Start ${m.title}'))
              : ShadButton.outline(
                  onPressed: () => widget.onStart(m.id), child: Text('Start anyway')),
        ],
      ]),
    );
  }

  Widget _step(GoalPlan p, PlanStep s) {
    final r = p.mission?.role(s.role);
    final look = HordeRole.display(s.role == 'default' ? 'standby' : s.role, label: r?.label, hue: r?.hue);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(look.icon, size: 16, color: look.color),
        const SizedBox(width: 6),
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(text: '${look.name}: ', style: TextStyle(color: look.color, fontWeight: FontWeight.w600)),
            TextSpan(text: s.devices.join(', ')),
            TextSpan(text: ' — ${s.reason}', style: const TextStyle(color: HordeColors.muted)),
          ]), style: HordeType.body.copyWith(fontSize: 15)),
        ),
      ]),
    );
  }
}
