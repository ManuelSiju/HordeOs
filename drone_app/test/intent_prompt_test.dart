// On-device intent model: its reply is used only when it is strict JSON naming
// an offered mission; anything else -> null -> the rules answer.

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/intent_prompt.dart';

import 'tasks_test.dart' show loadRepoMissions;

void main() {
  final lib = loadRepoMissions();

  test('valid JSON with an offered mission is accepted', () {
    final it = parseModelIntent('{"mission":"beacon","wants_outside_contact":true}', lib)!;
    expect(it.mission, 'beacon');
    expect(it.outsideContact, isTrue);
    expect(it.source, 'llm');
  });
  test('JSON wrapped in chatter is still found', () {
    expect(parseModelIntent('Sure! ```json\n{"mission":"seek","wants_outside_contact":false}\n```', lib)!.mission, 'seek');
  });
  test('none = out of scope', () {
    final it = parseModelIntent('{"mission":"none","wants_outside_contact":false}', lib)!;
    expect(it.mission, isNull);
  });
  test('unknown, hidden or malformed answers are rejected', () {
    expect(parseModelIntent('{"mission":"pizza","wants_outside_contact":false}', lib), isNull);
    expect(parseModelIntent('{"mission":"watch","wants_outside_contact":false}', lib), isNull); // hidden
    expect(parseModelIntent('{"mission":"sweep","wants_outside_contact":"yes"}', lib), isNull);
    expect(parseModelIntent('{"mission":"sweep"', lib), isNull);
    expect(parseModelIntent('I think you want Sweep.', lib), isNull);
  });
  test('the instruction lists offered missions only', () {
    final s = intentInstruction(lib);
    expect(s, contains('- sweep:'));
    expect(s, contains('- beacon:'));
    expect(s, isNot(contains('- watch:')));
  });
}
