// Optional on-device model for goal chat intent (item 9). It only turns a goal
// into {mission, wants_outside_contact}; feasibility is always the deterministic
// planner. Strict JSON, 3 s timeout, any failure -> null -> the rules answer.
// Android only (flutter_gemma); web and desktop always use the rules.

import '../core/goal_planner.dart';
import '../core/missions.dart';

class IntentLlm {
  IntentLlm._();
  static final IntentLlm instance = IntentLlm._();

  /// Whether a model file is installed on this phone (shown next to the switch).
  bool get available => false;

  Future<Intent?> parse(String goal, MissionLibrary lib, {required bool enabled}) async => null;
}
