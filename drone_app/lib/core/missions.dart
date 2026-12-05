// Missions are data (DEVELOPMENT_NOTES.md section 9). This file turns one missions/*.yaml
// document into a Mission object the scheduler and the generic UI read.
// Pure Dart (package:yaml works on Android, desktop and web).

import 'package:yaml/yaml.dart';

/// Turn YAML nodes into plain Dart maps/lists so the rest of the code never
/// sees YamlMap/YamlList.
Object? plain(Object? node) {
  if (node is YamlMap) return {for (final e in node.entries) '${e.key}': plain(e.value)};
  if (node is YamlList) return [for (final v in node) plain(v)];
  if (node is Map) return {for (final e in node.entries) '${e.key}': plain(e.value)};
  if (node is List) return [for (final v in node) plain(v)];
  return node;
}

class MissionInput {
  MissionInput(this.key, this.type, this.label, {this.required = false, this.defaultValue, this.min, this.max});
  final String key;
  final String type; // photo | text | number
  final String label;
  final bool required;
  final Object? defaultValue;
  final num? min;
  final num? max;
}

class MissionRole {
  MissionRole(this.tools, this.liveSurface, {this.label, this.hue, this.optional = false, this.exclusive = true});
  final List<String> tools;
  /// `exclusive: false`: holding this singular role does not keep a drone out of
  /// the multi roles (Seek: the Brain only embeds one photo, then its camera helps).
  final bool exclusive;
  final bool optional; // the mission runs without this role (no pending task shown)
  final String liveSurface; // camera_boxes | face_boxes | sound_level | signal_finder | sos | outbox | none
  final String? label; // RoleCard name override for this mission (e.g. Finder)
  final String? hue; // role key whose colour to use (e.g. beacon)
}

class MissionAction {
  MissionAction(this.id, this.label, this.style, {this.isFinal = true});
  final String id;
  final String label;
  final String style; // primary | secondary

  /// `final: false` in YAML: logged, but the Finding stays open (Beacon "Guide me").
  final bool isFinal;
}

class MissionRule {
  MissionRule(this.raw);
  final Map<String, Object?> raw;
  String get on => '${raw['on']}';
  String get label => '${raw['label'] ?? ''}';
  bool get high => raw['priority'] == 'high';
  Map<String, Object?> get match => (raw['match'] as Map?)?.cast<String, Object?>() ?? const {};

  /// min_confidence may be a number or "$key" (a launcher input).
  int minConfidence(Map<String, Object?> inputs) {
    final v = raw['min_confidence'];
    if (v is num) return v.round();
    if (v is String && v.startsWith(r'$')) {
      final x = inputs[v.substring(1)];
      if (x is num) return x.round();
      if (x is String) return int.tryParse(x) ?? 0;
    }
    return 0;
  }
}

class Mission {
  Mission(this.raw);

  /// The YAML document as plain maps/lists.
  final Map<String, Object?> raw;

  String get id => '${raw['id']}';
  String get title => '${raw['title'] ?? id}';
  String get subtitle => '${raw['subtitle'] ?? ''}';
  String get goal => '${raw['goal'] ?? subtitle}';
  int get priority => (raw['priority'] as num?)?.toInt() ?? 99;

  /// `hidden: true`: not offered in the launcher or the goal bar (not reliable
  /// enough to show yet; listed on the README roadmap).
  bool get hidden => raw['hidden'] == true;
  String? get privacy => raw['privacy'] as String?;
  int? get expiresAfterMin => (raw['expires_after_min'] as num?)?.toInt();
  List<String> get keywords => [for (final k in (raw['keywords'] as List? ?? const [])) '$k'.toLowerCase()];

  List<MissionInput> get inputs => [
        for (final i in (raw['inputs'] as List? ?? const []))
          if (i is Map)
            MissionInput('${i['key']}', '${i['type'] ?? 'text'}', '${i['label'] ?? i['key']}',
                required: i['required'] == true,
                defaultValue: i['default'],
                min: i['min'] as num?,
                max: i['max'] as num?),
      ];

  Map<String, MissionRole> get roles {
    final out = <String, MissionRole>{};
    final r = raw['roles'];
    if (r is Map) {
      for (final e in r.entries) {
        final v = e.value;
        if (v is! Map) continue;
        out['${e.key}'] = MissionRole(
          [for (final t in (v['tools'] as List? ?? const [])) '$t'],
          '${v['live_surface'] ?? 'none'}',
          label: v['label'] as String?,
          hue: v['hue'] as String?,
          optional: v['optional'] == true,
          exclusive: v['exclusive'] != false,
        );
      }
    }
    return out;
  }

  /// The role entry for [role], falling back to `roles.default`.
  MissionRole? role(String role) => roles[role] ?? roles['default'];

  List<MissionRule> get rules => [
        for (final r in (raw['rules'] as List? ?? const []))
          if (r is Map) MissionRule(r.cast<String, Object?>()),
      ];

  Map<String, Object?> get finding => (raw['finding'] as Map?)?.cast<String, Object?>() ?? const {};
  String get findingLabel => '${finding['label'] ?? 'Finding'}';
  String? get findingNote => finding['note'] as String?;

  /// Show the enrolled photo next to the evidence (only where it was picked; it never travels back).
  bool get referenceImage => finding['reference_image'] == true;
  List<String> get findingFields => [for (final f in (finding['fields'] as List? ?? const [])) '$f'];

  List<MissionAction> get actions => [
        for (final a in (raw['actions'] as List? ?? const []))
          if (a is Map)
            MissionAction('${a['id']}', '${a['label'] ?? a['id']}', '${a['style'] ?? 'secondary'}',
                isFinal: a['final'] != false),
      ];

  static Mission parse(String yamlText) {
    final doc = plain(loadYaml(yamlText));
    if (doc is! Map) throw const FormatException('mission file is not a map');
    final m = Mission(doc.cast<String, Object?>());
    if (m.id.isEmpty || m.id == 'null') throw const FormatException('mission has no id');
    return m;
  }
}

class MissionLibrary {
  MissionLibrary(List<Mission> missions) : missions = [...missions]..sort((a, b) => a.priority.compareTo(b.priority));
  final List<Mission> missions;

  Mission? operator [](String id) {
    for (final m in missions) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// Mission-pack planner (the default planner, no LLM): the mission whose
  /// keywords match the most words of the goal; ties go to the higher priority.
  /// Null when nothing matches.
  Mission? plan(String goal) {
    final words = goal.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).toSet();
    Mission? best;
    var bestHits = 0;
    for (final m in missions) {
      final hits = m.keywords.where((k) => words.any((w) => w == k || (k.length > 3 && w.startsWith(k)))).length;
      if (hits > bestHits) {
        best = m;
        bestHits = hits;
      }
    }
    return best;
  }
}
