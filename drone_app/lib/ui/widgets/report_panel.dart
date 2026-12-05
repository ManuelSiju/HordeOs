// Mission report panel (item 15): after End Mission (or expiry) the Console shows
// what happened: timeline, Findings with time and place, devices and their roles,
// leader changes, messages sent out. Export: Copy, Save (Android), or download
// /report.txt and /report.csv from this phone in any browser.

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../core/report.dart';
import '../../platform/save_file.dart';
import '../theme.dart';

class ReportPanel extends StatefulWidget {
  const ReportPanel({super.key, required this.report, this.downloadBase});
  final Map<String, Object?> report;

  /// e.g. "http://192.168.43.1:7700/" of a drone serving /report.txt, if known.
  final String? downloadBase;

  @override
  State<ReportPanel> createState() => _ReportPanelState();
}

class _ReportPanelState extends State<ReportPanel> {
  bool _open = false;
  String _note = '';

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      setState(() => _note = 'Copied');
    } catch (_) {
      setState(() => _note = 'Copy not allowed here: select the text instead');
    }
  }

  Future<void> _save() async {
    final r = widget.report;
    final stamp = '${r['mission']}-${'${r['ended']}'.replaceAll(':', '')}';
    final a = await saveTextFile('hordeos-report-$stamp.txt', reportText(r));
    final b = await saveTextFile('hordeos-report-$stamp.csv', reportCsv(r));
    setState(() => _note = a == null || b == null ? 'Could not save' : 'Saved: $a (+ .csv)');
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.report;
    final text = reportText(r);
    final findings = (r['findings'] as List?)?.length ?? 0;
    final dur = (r['duration_s'] as num?)?.toInt() ?? 0;
    final base = widget.downloadBase;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(
        color: HordeColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HordeColors.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
            child: Row(children: [
              const Icon(LucideIcons.fileText, size: 20, color: HordeColors.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('MISSION REPORT', style: HordeType.label),
                  Text('${r['title']} · ${dur < 60 ? '$dur s' : '${dur ~/ 60} min'} · $findings finding${findings == 1 ? '' : 's'}',
                      style: HordeType.body),
                ]),
              ),
              Icon(_open ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 18, color: HordeColors.muted),
            ]),
          ),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                ShadButton.outline(
                  size: ShadButtonSize.sm,
                  leading: const Icon(LucideIcons.copy, size: 16),
                  onPressed: () => _copy(text),
                  child: const Text('Copy'),
                ),
                if (!kIsWeb)
                  ShadButton.outline(
                    size: ShadButtonSize.sm,
                    leading: const Icon(LucideIcons.download, size: 16),
                    onPressed: _save,
                    child: const Text('Save'),
                  ),
              ]),
              if (_note.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(_note, style: HordeType.meta.copyWith(color: HordeColors.ok)),
              ],
              if (base != null) ...[
                const SizedBox(height: 6),
                SelectableText('In any browser on the horde Wi-Fi: ${base}report.txt  ·  ${base}report.csv',
                    style: HordeType.meta),
              ],
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: HordeColors.background, borderRadius: BorderRadius.circular(8)),
                child: SelectableText(text, style: HordeType.meta.copyWith(height: 1.4)),
              ),
            ]),
          ),
      ]),
    );
  }
}
