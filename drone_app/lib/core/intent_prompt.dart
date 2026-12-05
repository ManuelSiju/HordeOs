// Prompt and strict parser for the optional on-device intent model (goal chat).
// Pure Dart so the parser is unit-tested: anything but one JSON object with a
// known mission id and a boolean is rejected, and the rules answer instead.

import 'dart:convert';

import 'goal_planner.dart';
import 'missions.dart';

/// Worked examples for the small model (D25): measured 5 Dec, Qwen2.5-0.5B with
/// the mission list alone answered "seek" for 8 of 10 goals. Each line is shown
/// only if its mission is offered.
const _examples = [
  ('search this area for people', 'sweep', false),
  ('look for survivors in the collapsed building', 'sweep', false),
  ('someone is trapped, their phone may be sending SOS', 'beacon', false),
  ('find the phone calling for help and tell the control room', 'beacon', true),
  ('find my missing son, here is his photo', 'seek', false),
  ('look for this woman in the crowd', 'seek', false),
  ('measure the air quality', 'none', false),
  ('translate this sign', 'none', false),
];

/// System instruction: the offered missions, from the mission files, then examples.
String intentInstruction(MissionLibrary lib) {
  final offered = {for (final m in lib.missions) if (!m.hidden) m.id};
  final lines = [
    for (final m in lib.missions)
      if (!m.hidden) '- ${m.id}: ${m.subtitle}. ${m.goal}.',
  ];
  final shots = [
    for (final (goal, mission, outside) in _examples)
      if (mission == 'none' || offered.contains(mission))
        'Goal: $goal\n{"mission":"$mission","wants_outside_contact":$outside}',
  ];
  return 'You map a goal typed by a rescue coordinator to one mission.\n'
      'Missions:\n${lines.join('\n')}\n- none: anything else.\n'
      'sweep = cameras look for any person. beacon = someone trapped or lost whose phone sends SOS. '
      'seek = one specific person, by a photo of their face. Not a rescue search = none.\n'
      'wants_outside_contact is true only if the goal asks to text, call or notify someone outside the team.\n'
      'Reply with one JSON object and nothing else.\nExamples:\n${shots.join('\n')}';
}

/// The model's reply -> Intent, or null if it is not exactly what was asked for.
Intent? parseModelIntent(String reply, MissionLibrary lib) {
  final start = reply.indexOf('{'), end = reply.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  final Object? doc;
  try {
    doc = jsonDecode(reply.substring(start, end + 1));
  } on FormatException {
    return null;
  }
  if (doc is! Map) return null;
  final mission = doc['mission'], outside = doc['wants_outside_contact'];
  if (mission is! String || outside is! bool) return null;
  if (mission == 'none') return Intent(outsideContact: outside, source: 'llm');
  final m = lib[mission];
  if (m == null || m.hidden) return null; // unknown or not offered: not trusted
  return Intent(mission: m.id, outsideContact: outside, matched: const [], source: 'llm');
}
