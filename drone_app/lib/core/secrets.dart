// Private mission values (Seek: the enrolled photo and the face code).
//
// Everything in `state` is copied to every drone and to the unsigned dashboard
// feed (/view), so private values never go there. Instead:
// - the leader keeps them here, in memory only;
// - an assignee gets exactly what its tool needs inside the direct, signed
//   `task.assign` (body `secret`), and keeps it in [MissionSecrets.mine] only
//   while it runs that task;
// - the photo is dropped as soon as the Brain has turned it into a face code
//   (DEVELOPMENT_NOTES.md section 1); everything is wiped when the mission stops or expires.
// Limit: a new leader after a failover has no photo or code. Tools that already
// run keep theirs; new Eyes wait with a reason ("start Seek again").
// Pure Dart (unit-tested in test/secrets_test.dart).

import 'facecode.dart';
import 'missions.dart';

/// Tools that need private values, and which keys.
const Map<String, List<String>> toolSecrets = {
  'face.embed': ['photo'],
  'face.match': ['code', 'min'],
};

class MissionSecrets {
  /// Leader: photo (base64 JPEG, until embedded), code (face code), min (match threshold).
  final Map<String, Object?> held = {};

  /// Any drone: task id -> the secret that came with its task.assign.
  final Map<String, Map<String, Object?>> mine = {};

  /// Why Eyes can't start yet, set by the Brain's result ("no face in the photo").
  String problem = '';

  /// Leader, mission start: keeps photo inputs here and returns the public inputs
  /// (a photo becomes `true`: "given", so the Console can say a photo was enrolled).
  Map<String, Object?> start(Mission m, Map<String, Object?> inputs) {
    clear();
    final public = <String, Object?>{};
    final photoKeys = {for (final i in m.inputs) if (i.type == 'photo') i.key};
    for (final e in inputs.entries) {
      if (photoKeys.contains(e.key)) {
        if (e.value is String && (e.value as String).isNotEmpty) {
          held[e.key] = e.value;
          public[e.key] = true;
        }
      } else {
        public[e.key] = e.value;
      }
    }
    final rule = m.rules.where((r) => r.on == 'face.match').firstOrNull;
    if (rule != null) held['min'] = rule.minConfidence(public);
    return public;
  }

  void clear() {
    held.clear();
    mine.clear();
    problem = '';
  }

  /// Leader: the secret for an assignee of [tool] (null = the tool needs none).
  /// face.embed after the code exists gets an empty secret: its work is done.
  Map<String, Object?>? secretFor(String tool) {
    final keys = toolSecrets[tool];
    if (keys == null) return null;
    return {for (final k in keys) if (held.containsKey(k)) k: held[k]};
  }

  /// Leader: tools that can't be given out yet, with the reason (shown on the task).
  Map<String, String> holds() {
    final out = <String, String>{};
    final hasCode = isFaceCode(held['code']);
    if (!hasCode && !held.containsKey('photo')) {
      out['face.embed'] = 'no photo here (photos are not kept across a leader change): start Seek again';
    }
    if (!hasCode) {
      out['face.match'] = problem.isNotEmpty
          ? problem
          : held.containsKey('photo')
              ? 'waiting for the face code from the Brain'
              : 'no face code here (lost with the old leader): start Seek again';
    }
    return out;
  }

  /// Leader: the Brain's face.embed result. Returns a line for the event log.
  String acceptEmbedResult(Map<String, Object?> r) {
    final code = r['code'];
    if (isFaceCode(code)) {
      held['code'] = [for (final x in code as List) x as int];
      held.remove('photo'); // the photo is not needed any more: delete it (DEVELOPMENT_NOTES.md section 1)
      problem = '';
      final n = (r['faces'] as num?)?.toInt() ?? 1;
      return 'Face code ready (${n > 1 ? 'largest of $n faces' : '1 face'}); photo deleted';
    }
    problem = 'no face found in the photo: start Seek again with a clearer, front-facing photo';
    return 'No face found in the photo';
  }

  /// Any drone: keep only the secrets of tasks it still runs.
  void prune(Set<String> taskIds) => mine.removeWhere((id, _) => !taskIds.contains(id));
}
