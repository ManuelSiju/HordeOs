// Web: no on-device model. The web Console still sends goals to an AI phone in
// the horde (Drone.aiGoalHorde) and otherwise plans with the rules.

import '../core/goal_planner.dart';
import '../core/missions.dart';

class IntentLlm {
  IntentLlm._();
  static final IntentLlm instance = IntentLlm._();
  bool get available => false;
  bool get goalReady => false;
  int? get checkMs => null;
  int? get lastMs => null;
  String get status => 'not on this device';
  Future<void> start(MissionLibrary lib) async {}
  Future<Intent?> parse(String goal, MissionLibrary lib, {Duration limit = Duration.zero}) async => null;
}
