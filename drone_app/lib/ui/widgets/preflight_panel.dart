// Preflight panel (item 15): green / red rows before a mission, in the Console.
// Collapsed it shows "7 of 9 ready"; tap to see every check with its fix.

import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/preflight.dart';
import '../theme.dart';

class PreflightPanel extends StatefulWidget {
  const PreflightPanel({super.key, required this.rows});
  final List<CheckRow> rows;

  @override
  State<PreflightPanel> createState() => _PreflightPanelState();
}

class _PreflightPanelState extends State<PreflightPanel> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final ok = rows.where((r) => r.ok).length;
    final all = ok == rows.length;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        color: HordeColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: all ? HordeColors.ok.withValues(alpha: 0.5) : HordeColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: Row(children: [
              Icon(all ? LucideIcons.circleCheck : LucideIcons.clipboardList,
                  size: 20, color: all ? HordeColors.ok : HordeColors.warn),
              const SizedBox(width: 10),
              Expanded(child: Text('PREFLIGHT', style: HordeType.label)),
              Text(all ? 'all ready' : '$ok of ${rows.length} ready',
                  style: HordeType.meta.copyWith(color: all ? HordeColors.ok : HordeColors.warn)),
              Icon(_open ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 18, color: HordeColors.muted),
            ]),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Column(children: [
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      // Icon + word, never colour alone.
                      child: Icon(r.ok ? LucideIcons.check : LucideIcons.x,
                          size: 18, color: r.ok ? HordeColors.ok : HordeColors.alert),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(r.title, style: HordeType.body.copyWith(fontWeight: FontWeight.w600)),
                        Text(r.detail, style: HordeType.bodyMuted.copyWith(fontSize: 14)),
                      ]),
                    ),
                  ]),
                ),
            ]),
          ),
      ]),
    );
  }
}
