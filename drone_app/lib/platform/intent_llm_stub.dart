// Web: no on-device model; goal chat uses the rules.

import '../core/goal_planner.dart';
import '../core/missions.dart';

class IntentLlm {
  IntentLlm._();
  static final IntentLlm instance = IntentLlm._();
  bool get available => false;
  String get status => 'not on this device';
  Future<void> warmUp({required bool enabled}) async {}
  Future<Intent?> parse(String goal, MissionLibrary lib, {required bool enabled}) async => null;
}
