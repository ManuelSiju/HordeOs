// config/scoring.yaml (D22): the file and the built-in defaults agree, and the
// score parts behave as documented.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/election.dart';
import 'package:hordeos/core/scores.dart';
import 'package:yaml/yaml.dart';

void main() {
  test('config/scoring.yaml equals the built-in defaults', () {
    final doc = loadYaml(File('../config/scoring.yaml').readAsStringSync()) as Map;
    final c = ScoringConfig.fromMaps(doc);
    const d = ScoringConfig.defaults;
    expect(c.leader, d.leader);
    expect(c.brain, d.brain);
    expect([c.hysteresisS, c.preemptMargin, c.pinBonus], [d.hysteresisS, d.preemptMargin, d.pinBonus]);
    expect(c.leader, {'energy': 35, 'spec': 25, 'thermal': 15, 'link': 15, 'idle': 10});
  });

  test('weights that do not add up to 1.0 are refused', () {
    expect(
        () => ScoringConfig.fromMaps({
              'leader': {'energy': 0.5, 'spec': 0.25, 'thermal': 0.15, 'link': 0.15, 'idle': 0.10},
              'brain': {'speed': 0.40, 'energy': 0.25, 'thermal': 0.15, 'link': 0.10, 'load': 0.10},
            }),
        throwsFormatException);
  });

  test('score parts', () {
    expect(sSpec({'ram_gb': 8, 'cores': 8, 'infer_ms': 100}), 1000);
    expect(sSpec({'ram_gb': 2, 'cores': 4, 'infer_ms': 1000}), (250 + 500 + 100) ~/ 3);
    expect(sHeat({'temp_dc': 300}), 1000);
    expect(sHeat({'temp_dc': 420}), 300);
    expect(sHeat({'temp_dc': 300, 'thermal': 'moderate'}), 500); // the worse of the two
    expect(sHands({'still': true, 'screen_off': true}), 1000);
    expect(sHands({'still': true, 'screen_off': false}), 500);
  });

  test('a phone lying on a charger, screen off, beats one in a hand', () {
    final table = Candidate(id: 'b', live: {'charging': true, 'still': true, 'screen_off': true, 'ram_gb': 4, 'cores': 8});
    final hand = Candidate(id: 'a', live: {'charging': true, 'still': false, 'screen_off': false, 'ram_gb': 4, 'cores': 8});
    expect(expectedWinner([hand, table])!.id, 'b');
    expect(leaderReason(table), startsWith('leader score ${table.leaderScore}: energy 1000 (charging), spec'));
    expect(leaderReason(table), contains('idle 1000'));
  });
}
