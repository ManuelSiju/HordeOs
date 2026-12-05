// Goal chat planner: 20 example goals with the expected answer, against the real
// mission files and a demo-like horde (A73 Brain, J7 Max camera, J7 Prime SIM).

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/goal_planner.dart';
import 'package:hordeos/core/scheduler.dart';

import 'tasks_test.dart' show loadRepoMissions;

DroneInfo phone(String name, Set<String> tools, Set<String> lent, {int brain = 0, bool charging = false, int battery = 80, bool relay = false}) =>
    DroneInfo(
        id: name.toLowerCase(),
        name: name,
        tools: tools,
        consent: {for (final c in lent) c: true},
        brainScore: brain,
        charging: charging,
        battery: battery,
        relay: relay);

final a73 = phone('A73', {'camera.stream', 'vision.detect', 'face.embed', 'face.match', 'ble.scan'}, {'compute', 'bluetooth'},
    brain: 800, charging: true);
final j7max = phone('J7 Max', {'camera.stream', 'face.match', 'ble.scan'}, {'camera', 'bluetooth'});
final j7prime = phone('J7 Prime', {'camera.stream', 'face.match', 'ble.scan', 'sms.send'}, {'sms', 'bluetooth'});
final full = [a73, j7max, j7prime];

void main() {
  final lib = loadRepoMissions();
  GoalPlan plan(String goal, [List<DroneInfo>? devices]) => planGoal(goal, lib, devices ?? full);

  void expectPlan(String goal, Feasibility status, String? mission, {List<DroneInfo>? devices, String? missingHas}) {
    final p = plan(goal, devices);
    expect(p.status, status, reason: '$goal -> ${p.summary} ${p.missing}');
    expect(p.mission?.id, mission, reason: goal);
    if (missingHas != null) {
      expect(p.missing.join(' | '), contains(missingHas), reason: '$goal: ${p.missing}');
    }
  }

  group('POSSIBLE', () {
    test('1 find people in a collapsed building', () {
      expectPlan('Find people in the collapsed building', Feasibility.possible, 'sweep');
      final p = plan('Find people in the collapsed building');
      expect(p.steps.firstWhere((s) => s.role == 'brain').devices, ['A73']);
      expect(p.steps.firstWhere((s) => s.role == 'eyes').devices, ['J7 Max']);
    });
    test('2 search the area for survivors', () => expectPlan('search the area for survivors', Feasibility.possible, 'sweep'));
    test('3 someone sends SOS', () => expectPlan('someone is trapped and sending SOS', Feasibility.possible, 'beacon'));
    test('4 SOS phone buried + text police (gateway)', () {
      expectPlan('find the SOS phone buried in the landslide and text the police', Feasibility.possible, 'beacon');
      final p = plan('find the SOS phone buried in the landslide and text the police');
      expect(p.intent!.outsideContact, isTrue);
      expect(p.steps.firstWhere((s) => s.role == 'gateway').devices, ['J7 Prime']);
    });
    test('5 lost daughter in a crowd', () {
      expectPlan('my daughter is lost in the crowd', Feasibility.possible, 'seek');
      expect(plan('my daughter is lost in the crowd').notes.join(), contains('Photo'));
    });
    test('6 missing child from a photo', () => expectPlan('find a missing child from this photo', Feasibility.possible, 'seek'));
    test('7 anyone in room 3', () => expectPlan('look for anyone in room 3', Feasibility.possible, 'sweep'));
    test('8 just SOS', () => expectPlan('SOS', Feasibility.possible, 'beacon'));
  });

  group('PARTIAL', () {
    test('9 Seek + tell the family: texting out not built for Seek', () => expectPlan(
        'reunite a lost grandmother with her family', Feasibility.partial, 'seek',
        missingHas: 'texting out is built for Beacon SOS only'));
    test('10 only the A73, camera not lent', () => expectPlan('find people', Feasibility.partial, 'sweep',
        devices: [a73], missingHas: 'A73 can, but does not lend Camera'));
    test('11 cameras off everywhere names every phone', () {
      final off = [a73, phone('J7 Max', j7max.tools, {'bluetooth'}), phone('J7 Prime', j7prime.tools, {'sms'})];
      expectPlan('search for survivors', Feasibility.partial, 'sweep', devices: off, missingHas: 'J7 Max, J7 Prime');
    });
    test('12 SOS + SMS, no SIM phone', () => expectPlan('find the SOS phone and send an SMS to the ambulance',
        Feasibility.partial, 'beacon',
        devices: [a73, j7max], missingHas: 'no phone here has a SIM card'));
    test('13 Seek without compute lent', () {
      final noCompute = phone('A73', a73.tools, {'bluetooth'}, brain: 800);
      expectPlan('find my lost son', Feasibility.partial, 'seek',
          devices: [noCompute, j7max, j7prime], missingHas: 'does not lend Compute');
    });
    test('14 Bluetooth off everywhere', () {
      final dark = [phone('A73', a73.tools, {'compute'}), phone('J7 Max', j7max.tools, {'camera'})];
      expectPlan('locate the trapped person by their phone signal', Feasibility.partial, 'beacon',
          devices: dark, missingHas: 'not lend Bluetooth');
    });
    test('15 Sweep + notify authorities', () => expectPlan(
        'search the building for people and notify the authorities', Feasibility.partial, 'sweep',
        missingHas: 'keeps its findings inside the horde'));
    test('16 Brain phone is Relay (low battery): reason given', () {
      final tired = phone('A73', a73.tools, {'compute', 'bluetooth'}, brain: 800, battery: 14, relay: true);
      expectPlan('find people', Feasibility.partial, 'sweep',
          devices: [tired, j7max, j7prime], missingHas: 'battery 14 % (Relay)');
    });
  });

  group('OUT_OF_SCOPE', () {
    test('17 weather', () => expectPlan("what's the weather tomorrow", Feasibility.outOfScope, null));
    test('18 music', () => expectPlan('play some music', Feasibility.outOfScope, null));
    test('19 hidden Watch mission says experimental', () {
      expectPlan('guard the fence at night', Feasibility.outOfScope, 'watch');
      expect(plan('guard the fence at night').summary, contains('experimental'));
    });
    test('20 search the web is not a Sweep', () => expectPlan('search the web for pizza', Feasibility.outOfScope, null));
  });
}

