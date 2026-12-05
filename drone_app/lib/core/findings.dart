// Findings: the leader aggregates task results into Findings using the active
// mission's `rules` (docs/OWNER_GUIDE.md "Missions"). Pure Dart; the drone broadcasts them.
//
// - A rule matches a result when `on` equals the task's tool, the detection label
//   matches `match.label` (string or list) and confidence >= min_confidence.
// - Same rule + same camera within [mergeWindowS]: the open Finding is updated
//   (best confidence, newest snapshot) instead of creating a new one.
// - Times: `seen` is the leader's monotonic clock (logic); `clock` is a display
//   string only (docs/OWNER_GUIDE.md "Project rules": no wall-clock dependence).

import 'dart:math' as math;

import 'missions.dart';

const double mergeWindowS = 30; // a person standing in view stays one Finding (was 10 s: duplicates on phones)

/// Once a Finding is open, sightings this much below the rule's threshold still
/// keep it alive (hysteresis): confidence of a still person wobbles around the line.
const int keepAliveMargin = 15;
const int maxFindings = 30;

class Finding {
  Finding({
    required this.id,
    required this.mission,
    required this.label,
    required this.high,
    required this.confidence,
    required this.source,
    required this.checkedBy,
    required this.clock,
    required this.seen,
    this.brainMs,
    this.status = 'new',
    this.actionBy = '',
    this.box,
  });

  final String id;
  final String mission;
  final String label;
  final bool high; // priority high = full-screen takeover
  int confidence; // 0-100
  final String source; // camera drone id
  final String checkedBy; // brain drone id
  String clock; // HH:MM:SS on the leader, display only
  double seen; // leader monotonic seconds, last time the rule matched
  int? brainMs; // frame arrival -> result on the Brain (measured)
  String status; // new | <action id> (ack, dismiss, confirm...)
  String actionBy; // drone id of the human who acted
  List<Object?>? box; // best box [label, conf, x, y, w, h] in permille
  int hits = 1;

  /// Mission-specific display fields (section 9 vocabulary: who, battery, signal,
  /// heard_by, place, location_age...). Strings, ints and bools only (signed JSON).
  Map<String, Object?> fields = {};

  Map<String, Object?> toJson() => {
        'id': id,
        'mission': mission,
        'label': label,
        'priority': high ? 'high' : 'normal',
        'confidence': confidence,
        'source': source,
        'checked_by': checkedBy,
        'clock': clock,
        'brain_ms': brainMs,
        'status': status,
        'action_by': actionBy,
        'box': box,
        'hits': hits,
        if (fields.isNotEmpty) 'fields': fields,
      };

  static Finding fromJson(Map<String, Object?> j) => Finding(
        id: '${j['id']}',
        mission: '${j['mission'] ?? ''}',
        label: '${j['label'] ?? ''}',
        high: j['priority'] == 'high',
        confidence: (j['confidence'] as num?)?.toInt() ?? 0,
        source: '${j['source'] ?? ''}',
        checkedBy: '${j['checked_by'] ?? ''}',
        clock: '${j['clock'] ?? ''}',
        seen: 0,
        brainMs: (j['brain_ms'] as num?)?.toInt(),
        status: '${j['status'] ?? 'new'}',
        actionBy: '${j['action_by'] ?? ''}',
        box: (j['box'] as List?)?.cast<Object?>(),
      )
        ..hits = (j['hits'] as num?)?.toInt() ?? 1
        ..fields = (j['fields'] as Map?)?.cast<String, Object?>() ?? {};
}

class FindingBook {
  final List<Finding> items = []; // newest first
  final Map<String, String> snaps = {}; // finding id -> base64 JPEG (memory only)
  int _next = 1;

  /// Apply [mission] rules to one task result. Returns (finding, isNew) or null.
  (Finding, bool)? apply({
    required Mission mission,
    required Map<String, Object?> inputs,
    required String tool,
    required Map<String, Object?> result,
    required String brain,
    required double now,
    required String clock,
  }) {
    final dets = [for (final d in (result['dets'] as List? ?? const [])) if (d is List && d.length >= 6) d];
    final camera = '${result['camera'] ?? brain}';
    for (final rule in mission.rules.where((r) => r.on == tool)) {
      final want = rule.match['label'];
      final labels = want is List ? want.map((e) => '$e').toSet() : (want == null ? null : {'$want'});
      final min = rule.minConfidence(inputs);
      final label = rule.label.isEmpty ? mission.findingLabel : rule.label;
      final open = items.any(
          (f) => f.mission == mission.id && f.label == label && f.source == camera && now - f.seen < mergeWindowS);
      final floor = open ? min - keepAliveMargin : min;
      List<Object?>? best;
      for (final d in dets) {
        if (labels != null && !labels.contains('${d[0]}')) continue;
        final conf = (d[1] as num).toInt();
        if (conf < floor) continue;
        if (best == null || conf > (best[1] as num)) best = d.cast<Object?>();
      }
      if (best == null) continue;
      final conf = (best[1] as num).toInt();
      final snap = result['snap'];
      final brainMs = (result['brain_ms'] as num?)?.toInt();
      for (final f in items) {
        if (f.mission == mission.id && f.label == label && f.source == camera && now - f.seen < mergeWindowS) {
          f
            ..seen = now
            ..hits += 1
            ..clock = clock;
          if (conf > f.confidence) {
            f
              ..confidence = conf
              ..box = best;
          }
          if (snap is String && (conf >= f.confidence || !snaps.containsKey(f.id))) snaps[f.id] = snap;
          return (f, false);
        }
      }
      final f = Finding(
        id: 'f-${_next++}',
        mission: mission.id,
        label: label,
        high: rule.high,
        confidence: conf,
        source: camera,
        checkedBy: brain,
        clock: clock,
        seen: now,
        brainMs: brainMs,
        box: best,
      );
      items.insert(0, f);
      if (snap is String) snaps[f.id] = snap;
      while (items.length > maxFindings) {
        snaps.remove(items.removeLast().id);
      }
      return (f, true);
    }
    return null;
  }

  Finding? operator [](String id) => items.where((f) => f.id == id).firstOrNull;

  /// One Finding per [key] (e.g. `sos:89033d59`): returns (finding, isNew).
  (Finding, bool) upsertByKey(String key, Finding Function(String id) create) {
    final f = items.where((x) => x.fields['key'] == key).firstOrNull;
    if (f != null) return (f, false);
    final n = create('f-${_next++}')..fields = {'key': key};
    items.insert(0, n);
    while (items.length > maxFindings) {
      snaps.remove(items.removeLast().id);
    }
    return (n, true);
  }

  /// With [now] (the leader's state): each row also carries `age_s`, seconds since the
  /// rule last matched, so a new leader after failover keeps merging into the open
  /// Finding instead of raising a duplicate (relative time: no wall clock).
  List<Map<String, Object?>> toJson({double? now}) => [
        for (final f in items)
          {...f.toJson(), if (now != null) 'age_s': (now - f.seen).clamp(0, 86400).round()},
      ];

  /// Followers / new leader: take the list from `state` (snapshots arrive via `alert`).
  void adopt(List<Object?> rows, {double? now}) {
    final byId = {for (final f in items) f.id: f};
    double seenOf(Map r) {
      final age = r['age_s'];
      final mine = byId['${r['id']}']?.seen ?? 0;
      return now != null && age is num ? math.max(mine, now - age) : mine;
    }

    items
      ..clear()
      ..addAll([
        for (final r in rows)
          if (r is Map) Finding.fromJson(r.cast<String, Object?>())..seen = seenOf(r),
      ]);
    for (final f in items) {
      final n = int.tryParse(f.id.replaceFirst('f-', '')) ?? 0;
      if (n >= _next) _next = n + 1;
    }
    snaps.removeWhere((id, _) => !items.any((f) => f.id == id));
  }

  void clear() {
    items.clear();
    snaps.clear();
  }
}
