// Remote AI goal understanding (D25): which AI phone the leader picks.

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/ask.dart';

AskCandidate c(String id, {bool ai = true, bool linked = true, int brain = 500}) =>
    (id: id, name: 'phone $id', ai: ai, linked: linked, brainScore: brain);

void main() {
  test('nobody offers ai.goal: no AI phone', () {
    expect(pickAnswerer([c('a', ai: false), c('b', ai: false)]), isNull);
    expect(pickAnswerer(const []), isNull);
  });
  test('needs a live link from the leader', () {
    expect(pickAnswerer([c('a', linked: false), c('b')])!.id, 'b');
    expect(pickAnswerer([c('a', linked: false)]), isNull);
  });
  test('highest brain score first, then the lower id', () {
    expect(pickAnswerer([c('a', brain: 400), c('b', brain: 898)])!.id, 'b');
    expect(pickAnswerer([c('b'), c('a')])!.id, 'a');
  });
  test('a slow or departed AI phone is skipped: the next one, then none', () {
    final all = [c('a', brain: 900), c('b', brain: 700)];
    expect(pickAnswerer(all, tried: {'a'})!.id, 'b');
    expect(pickAnswerer(all, tried: {'a', 'b'}), isNull);
  });
  test('reply: understood only with a mission (or "none") and no error', () {
    expect(const AiGoalReply(mission: 'sweep', by: 'Galaxy A73').ok, isTrue);
    expect(const AiGoalReply(mission: 'none').ok, isTrue);
    expect(const AiGoalReply.failed('none').ok, isFalse);
  });
  test('one plain message when the horde has no AI phone', () {
    expect(aiNoneText, 'No phone in this horde can run the AI model yet. Planned with built-in rules.');
    expect(aiTrySeconds, 10);
    expect(aiCheckSeconds, 8);
  });
}
