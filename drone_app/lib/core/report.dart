// Mission report (item 15): what happened during one mission, built when it ends.
//
// Every drone records its own copy from what it saw (its event log, the roles and
// Findings in the leader's state), so a report survives a leader failover and the
// web Console gets one too. Times are "+mm:ss" since the mission started on this
// drone's own monotonic clock (no wall clock); start/end also show the local
// clock as display text. Exported as text and CSV (GET /report.txt, /report.csv).

import 'events.dart';
import 'findings.dart';

class MissionRecorder {
  String? _id; // mission id being recorded, null = idle
  String _title = '';
  String _by = '';
  String _startClock = '';
  int _startMs = 0; // event-log clock
  int _startN = 0; // first event number of this mission
  final Map<String, Set<String>> _roles = {}; // device name -> roles held

  /// Last finished report (null until a mission ends).
  Map<String, Object?>? last;

  bool get recording => _id != null;
  String? get missionId => _id;

  void start(String id, String title, String by, String clock, EventLog events) {
    _id = id;
    _title = title;
    _by = by;
    _startClock = clock;
    _startMs = events.nowMs;
    _startN = events.lastN; // events logged from here on belong to this mission
    _roles.clear();
  }

  /// Every second while recording: who did what (device name -> role).
  void sample(Map<String, String> roleByName) {
    if (_id == null) return;
    for (final e in roleByName.entries) {
      if (e.value.isEmpty || e.value == 'standby') continue;
      (_roles[e.key] ??= <String>{}).add(e.value);
    }
  }

  /// Mission ended: build [last]. [actionLabel] maps a Finding status to the
  /// button's label; [name] turns a drone id into its name.
  Map<String, Object?> finish({
    required String clock,
    required EventLog events,
    required List<Finding> findings,
    required String Function(String id) name,
    required String Function(String status) actionLabel,
    required Map<String, int> numbers,
  }) {
    final endMs = events.nowMs;
    String rel(int tMs) {
      final s = ((tMs - _startMs) / 1000).round().clamp(0, 359999);
      return '+${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
    }

    final mine = [for (final e in events.all) if (e.n > _startN) e];
    final kept = [for (final e in mine) if (_keep(e)) '${rel(e.tMs)} ${e.text}'];
    // Only the leader logs "started by" / "stopped by"; followers get plain lines.
    final timeline = [
      if (!kept.any((l) => l.contains('started by'))) '+00:00 $_title started by $_by',
      ...kept,
      if (!kept.any((l) => l.contains('stopped by') || l.contains('expired'))) '${rel(endMs)} $_title ended',
    ];
    const maxLines = 80;
    final omitted = timeline.length > maxLines ? timeline.length - maxLines : 0;
    final report = <String, Object?>{
      'mission': _id,
      'title': _title,
      'started': _startClock,
      'ended': clock,
      'duration_s': ((endMs - _startMs) / 1000).round(),
      'started_by': _by,
      'devices': [
        for (final e in (_roles.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
          {'name': e.key, 'roles': (e.value.toList()..sort()).join(', ')},
      ],
      'leaders': [for (final e in mine) if (e.kind == 'election') '${rel(e.tMs)} ${e.text}'],
      'findings': [
        for (final f in findings)
          if (f.mission == _id)
            {
              'clock': f.clock,
              'label': f.label,
              'where': '${f.fields['place'] ?? f.fields['heard_by'] ?? ''}',
              'source': name(f.source),
              'status': f.status == 'new' ? 'open' : actionLabel(f.status),
              'by': f.actionBy.isEmpty ? '' : name(f.actionBy),
              'seen': f.hits,
            },
      ],
      'sent': [
        for (final f in findings)
          if (f.mission == _id && ((f.fields['sms_seq'] as num?)?.toInt() ?? -1) >= 0) '${f.fields['who']}: ${f.fields['delivered']}',
      ],
      'numbers': numbers,
      'timeline': omitted > 0 ? timeline.sublist(omitted) : timeline,
      'omitted': omitted,
    };
    last = report;
    _id = null;
    _roles.clear();
    return report;
  }

  /// Timeline lines: what a person reading the report cares about, not every lease renewal.
  static bool _keep(HordeEvent e) {
    if (const {'mission', 'election', 'role', 'finding', 'security', 'peer', 'consent', 'device'}.contains(e.kind)) {
      return true;
    }
    return e.level != 'info'; // task / tool / info: only warnings and alerts
  }
}

String _dur(int s) => s < 60 ? '$s s' : s < 3600 ? '${s ~/ 60} min ${s % 60} s' : '${s ~/ 3600} h ${(s % 3600) ~/ 60} min';

/// Plain-text report (shown in the app, GET /report.txt, SMS-free).
String reportText(Map<String, Object?> r) {
  final b = StringBuffer()
    ..writeln('HordeOS mission report: ${r['title']}')
    ..writeln('Started ${r['started']} by ${r['started_by']}, ended ${r['ended']} (${_dur((r['duration_s'] as num?)?.toInt() ?? 0)})')
    ..writeln();
  final numbers = (r['numbers'] as Map?) ?? const {};
  if (numbers.isNotEmpty) {
    b.writeln('NUMBERS');
    for (final e in numbers.entries) {
      b.writeln('  ${e.key.toString().replaceAll('_', ' ')}: ${e.value}');
    }
    b.writeln();
  }
  void list(String title, Object? rows, String Function(Object? row) line) {
    final l = rows is List ? rows : const [];
    b.writeln('$title (${l.length})');
    if (l.isEmpty) b.writeln('  none');
    for (final x in l) {
      b.writeln('  ${line(x)}');
    }
    b.writeln();
  }

  list('FINDINGS', r['findings'], (x) {
    final f = (x as Map?) ?? const {};
    final where = '${f['where'] ?? ''}';
    final by = '${f['by'] ?? ''}';
    return '${f['clock']} ${f['label']} · from ${f['source']}${where.isEmpty ? '' : ' · $where'} · ${f['status']}${by.isEmpty ? '' : ' by $by'}';
  });
  list('DEVICES', r['devices'], (x) => '${(x as Map?)?['name']}: ${x?['roles']}');
  list('LEADER CHANGES', r['leaders'], (x) => '$x');
  list('MESSAGES SENT OUT', r['sent'], (x) => '$x');
  final omitted = (r['omitted'] as num?)?.toInt() ?? 0;
  list('TIMELINE${omitted > 0 ? ' (first $omitted lines left out)' : ''}', r['timeline'], (x) => '$x');
  return b.toString().trimRight();
}

String _csv(Object? v) {
  final s = '${v ?? ''}';
  return s.contains(RegExp('[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
}

/// CSV: one row per timeline line, Finding, device and message (section, time, text, ...).
String reportCsv(Map<String, Object?> r) {
  final rows = <List<Object?>>[
    ['section', 'time', 'what', 'from', 'where', 'status', 'by'],
    ['mission', r['started'], r['title'], r['started_by'], '', 'ended ${r['ended']}', '${r['duration_s']} s'],
  ];
  for (final x in (r['findings'] as List?) ?? const []) {
    final f = (x as Map?) ?? const {};
    rows.add(['finding', f['clock'], f['label'], f['source'], f['where'], f['status'], f['by']]);
  }
  for (final x in (r['devices'] as List?) ?? const []) {
    rows.add(['device', '', (x as Map?)?['roles'], x?['name'], '', '', '']);
  }
  for (final x in (r['sent'] as List?) ?? const []) {
    rows.add(['sent', '', x, '', '', '', '']);
  }
  for (final x in (r['timeline'] as List?) ?? const []) {
    final s = '$x';
    final sp = s.indexOf(' ');
    rows.add(['event', sp < 0 ? '' : s.substring(0, sp), sp < 0 ? s : s.substring(sp + 1), '', '', '', '']);
  }
  return rows.map((r) => r.map(_csv).join(',')).join('\n');
}
