// Prompt and strict parser for the optional on-device intent model (goal chat).
// Pure Dart so the parser is unit-tested: anything but one JSON object with a
// known mission id and a boolean is rejected, and the rules answer instead.

import 'dart:convert';

import 'goal_planner.dart';
import 'missions.dart';

/// System instruction: the offered missions, from the mission files.
String intentInstruction(MissionLibrary lib) {
  final lines = [
    for (final m in lib.missions)
      if (!m.hidden) '- ${m.id}: ${m.subtitle}. ${m.goal}.',
  ];
  return 'You map a goal typed by a rescue coordinator to one mission.\n'
      'Missions:\n${lines.join('\n')}\n- none: anything else.\n'
      'wants_outside_contact is true only if the goal asks to text, call or notify someone outside the team.\n'
      'Reply with one JSON object and nothing else, exactly like: '
      '{"mission":"sweep","wants_outside_contact":false}';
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
