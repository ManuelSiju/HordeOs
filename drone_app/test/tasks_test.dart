// Missions (YAML), task table (leases, attempts) and the mission-pack scheduler.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/findings.dart';
import 'package:hordeos/core/missions.dart';
import 'package:hordeos/core/scheduler.dart';
import 'package:hordeos/core/tasks.dart';

MissionLibrary loadRepoMissions() => MissionLibrary([
      for (final f in Directory('../missions').listSync().whereType<File>().where((f) => f.path.endsWith('.yaml')))
        Mission.parse(f.readAsStringSync()),
    ]);

DroneInfo drone(String id, {Set<String> tools = const {}, Map<String, Object?> consent = const {}, int brain = 0}) =>
    DroneInfo(id: id, name: id.toUpperCase(), tools: tools, consent: consent, brainScore: brain);

void main() {
  final lib = loadRepoMissions();
  final sweep = lib['sweep']!;

  group('missions', () {
    test('every mission file parses', () {
      expect(lib.missions.map((m) => m.id), containsAll(['sweep', 'beacon', 'seek', 'watch']));
      expect(lib.missions.first.id, 'sweep'); // priority order
      expect(sweep.inputs, isEmpty);
      expect(sweep.actions.map((a) => a.label), ['Acknowledge', 'Dismiss']);
      expect(sweep.role('eyes')!.liveSurface, 'camera_boxes');
      expect(sweep.role('ears')!.optional, isTrue);
      expect(lib['beacon']!.role('eyes')!.label, 'Finder'); // roles.default
      expect(lib['seek']!.findingNote, contains('not an identification'));
    });

    test('goal bar planner picks by keywords', () {
      expect(lib.plan('search the rubble for people')!.id, 'sweep');
      expect(lib.plan('someone trapped is sending SOS')!.id, 'beacon');
      expect(lib.plan('lost child, I have a photo')!.id, 'seek');
      expect(lib.plan('hello world'), isNull);
    });
  });

  group('seek', () {
    final seek = lib['seek']!;
    const both = {'compute': true, 'camera': true};
    final a73 = drone('a73', tools: {'face.embed', 'face.match'}, consent: both, brain: 900);
    final oppo = drone('oppo', tools: {'face.embed', 'face.match'}, consent: both, brain: 300);

    test('Eyes wait for the face code; then every camera phone, the Brain too, matches', () {
      final table = TaskTable();
      final ch = Scheduler.step(
          mission: seek, table: table, drones: [a73, oppo], now: 0, holds: {'face.match': 'waiting for the face code from the Brain'});
      expect(table.all.where((t) => t.tool == 'face.embed').single.assigned, 'a73');
      expect(table.all.where((t) => t.tool == 'face.match' && t.active), isEmpty);
      expect(ch.map((c) => c.text).join('\n'), contains('waiting for the face code'));
      Scheduler.step(mission: seek, table: table, drones: [a73, oppo], now: 1);
      final eyes = {for (final t in table.all.where((t) => t.tool == 'face.match' && t.active)) t.assigned};
      expect(eyes, {'a73', 'oppo'}); // exclusive: false -> the Brain's camera helps too
      // RoleCard: the shared Brain shows its camera role.
      expect(Scheduler.roles(table, 'seek', shared: {'brain'})['a73']!.$1, 'eyes');
      expect(Scheduler.roles(table, 'seek')['a73']!.$1, 'brain');
    });

    test('face.match needs camera, not compute', () {
      expect(consentFor('face.match'), 'camera');
      expect(consentFor('face.embed'), 'compute');
    });
  });

  group('task table', () {
    test('lost drone: brain migrates to the next best, measured, retries reset when healthy', () {
      final table = TaskTable();
      const lend = {'compute': true};
      final a73 = drone('a73', tools: {'vision.detect'}, consent: lend, brain: 900);
      final j7 = drone('j7max', tools: {'vision.detect'}, consent: lend, brain: 500);
      final oppo = drone('oppo', tools: {'vision.detect', 'camera.stream'}, consent: {'camera': true});
      Scheduler.step(mission: sweep, table: table, drones: [a73, j7, oppo], now: 0);
      final brain = table.all.firstWhere((t) => t.role == 'brain');
      expect(brain.assigned, 'a73');

      // a73 alive: nothing moves.
      expect(table.migrateLost(1, (d) => null, (d) => d), isEmpty);
      // a73 goes silent: moved at once (the lease would still be valid until t=3).
      final ch = table.migrateLost(2, (d) => d == 'a73' ? (0.5, 'silent 1.5 s') : null, (d) => d);
      expect(ch.single.previous, 'a73');
      expect(brain.status, 'pending');
      expect(brain.lostAt, 0.5);
      expect(brain.retries, 1);
      Scheduler.step(mission: sweep, table: table, drones: [j7, oppo], now: 2);
      expect(brain.assigned, 'j7max');
      expect(brain.attempt, 2);
      expect(brain.reason, startsWith('moved from a73: silent 1.5 s; best brain score 500'));
      // The Eyes task's input still points at the Brain task id, so frames follow it.
      expect(table.all.firstWhere((t) => t.role == 'eyes').input['to'], brain.id);

      // Running fine for 20 s gives the retry budget back.
      expect(table.renew(brain.id, 2, 'j7max', 10), isTrue);
      expect(brain.retries, 1);
      expect(table.renew(brain.id, 2, 'j7max', 22.5), isTrue);
      expect(brain.retries, 0);
    });

    test('lost drone with no replacement: pending with the reason', () {
      final table = TaskTable();
      final a73 = drone('a73', tools: {'vision.detect'}, consent: {'compute': true}, brain: 900);
      Scheduler.step(mission: sweep, table: table, drones: [a73], now: 0);
      final brain = table.all.firstWhere((t) => t.role == 'brain');
      table.migrateLost(1, (d) => (1, 'left the horde'), (d) => d);
      Scheduler.step(mission: sweep, table: table, drones: const [], now: 1);
      expect(brain.status, 'pending');
      expect(brain.reason, contains('left the horde'));
    });

    test('lease renew, expiry, new attempt, stale result, fail after 3', () {
      final table = TaskTable();
      final t = table.create(mission: 'sweep', role: 'brain', tool: 'vision.detect');
      table.assign(t, 'a', 0, 'test');
      expect(t.attempt, 1);
      expect(table.renew(t.id, 1, 'a', 2.0), isTrue);
      expect(table.renew(t.id, 1, 'b', 2.0), isFalse); // not the assignee
      expect(table.expire(4.9, (id) => id), isEmpty); // renewed at 2.0, lease 3 s
      final ch = table.expire(5.1, (id) => id);
      expect(ch.single.level, 'warn');
      expect(t.status, 'pending');
      table.assign(t, 'b', 6, 'retry');
      expect(t.attempt, 2);
      expect(table.current(t.id, 1, 'a'), isNull); // late result from attempt 1 = stale
      expect(table.current(t.id, 2, 'b'), same(t));
      table.expire(10, (id) => id);
      table.assign(t, 'c', 11, 'retry');
      final last = table.expire(15, (id) => id);
      expect(t.attempt, 3);
      expect(t.status, 'failed');
      expect(last.single.level, 'alert');
    });

    test('consent withdrawal does not use up attempts', () {
      final table = TaskTable();
      final t = table.create(mission: 'sweep', role: 'eyes', tool: 'camera.stream');
      for (var i = 0; i < 5; i++) {
        table.assign(t, 'a', i.toDouble(), 'r');
        table.fail(t, 'owner stopped lending camera', counts: false);
      }
      expect(t.status, 'pending');
      expect(t.retries, 0);
      table.assign(t, 'a', 9, 'r');
      for (var i = 0; i < 2; i++) {
        table.fail(t, 'tool error');
        expect(t.status, 'pending');
        table.assign(t, 'a', 10.0 + i, 'r');
      }
      table.fail(t, 'tool error');
      expect(t.status, 'failed'); // third real failure ends it
    });

    test('adopt gives every lease a fresh period', () {
      final a = TaskTable();
      final t = a.create(mission: 'sweep', role: 'eyes', tool: 'camera.stream');
      a.assign(t, 'x', 0, 'r');
      final b = TaskTable()..adopt(a.toJson(), 100);
      expect(b[t.id]!.attempt, 1);
      expect(b.expire(102.9, (id) => id), isEmpty);
      expect(b.expire(103.1, (id) => id).length, 1);
      expect(b.create(mission: 'sweep', role: 'eyes', tool: 'camera.stream').id, 't-2'); // ids continue
    });
  });

  group('scheduler (Sweep)', () {
    final a73 = drone('a73',
        tools: {'vision.detect', 'camera.stream'}, consent: {'compute': true, 'camera': true}, brain: 700);
    final oppo = drone('oppo', tools: {'camera.stream', 'vision.detect'}, consent: {'camera': true}, brain: 200);

    test('brain = best brain score lending compute; eyes = other cameras', () {
      final table = TaskTable();
      Scheduler.step(mission: sweep, table: table, drones: [a73, oppo], now: 0);
      final roles = Scheduler.roles(table, 'sweep');
      expect(roles['a73']!.$1, 'brain');
      expect(roles['oppo']!.$1, 'eyes');
      final eyes = table.all.firstWhere((t) => t.role == 'eyes');
      final brain = table.all.firstWhere((t) => t.role == 'brain');
      expect(eyes.input['to'], brain.id);
      expect(table.all.where((t) => t.role == 'ears' || t.role == 'gateway'), isEmpty); // optional, nobody offers
    });

    test('nobody lends compute: brain stays pending with the reason', () {
      final table = TaskTable();
      Scheduler.step(mission: sweep, table: table, drones: [oppo], now: 0);
      final brain = table.all.firstWhere((t) => t.role == 'brain');
      expect(brain.status, 'pending');
      expect(brain.reason, contains('does not lend compute'));
      expect(Scheduler.roles(table, 'sweep')['oppo']!.$1, 'eyes');
    });

    test('low battery: a Relay loses its work at once, someone else takes it', () {
      final table = TaskTable();
      Scheduler.step(mission: sweep, table: table, drones: [a73, oppo], now: 0);
      expect(table.all.where((t) => t.role == 'eyes' && t.active).single.assigned, 'oppo');
      final oppoLow = DroneInfo(
          id: 'oppo', name: 'OPPO', tools: oppo.tools, consent: oppo.consent, battery: 18, relay: true);
      final ch = Scheduler.step(mission: sweep, table: table, drones: [a73, oppoLow], now: 1);
      expect(ch.any((c) => c.text.contains('cancelled on OPPO: battery 18 % (Relay)')), isTrue);
      expect(table.all.where((t) => t.role == 'eyes' && t.active).single.assigned, 'a73');
      expect(Scheduler.roles(table, 'sweep').containsKey('oppo'), isFalse); // the Drone shows Relay
    });

    test('consent withdrawn cancels at once and the next attempt goes elsewhere', () {
      final table = TaskTable();
      Scheduler.step(mission: sweep, table: table, drones: [a73, oppo], now: 0);
      final oppoOff = drone('oppo', tools: oppo.tools, consent: {'camera': false});
      final ch = Scheduler.step(mission: sweep, table: table, drones: [a73, oppoOff], now: 1);
      expect(ch.any((c) => c.text.contains('cancelled on OPPO: camera not lent')), isTrue);
      // The only camera left is the Brain's own: it takes Eyes too.
      expect(table.all.where((t) => t.role == 'eyes' && t.active).single.assigned, 'a73');
    });

    test('brain lost: lease expires, task moves to the next best drone with compute', () {
      final table = TaskTable();
      final oppoCompute = drone('oppo', tools: oppo.tools, consent: {'camera': true, 'compute': true}, brain: 200);
      Scheduler.step(mission: sweep, table: table, drones: [a73, oppoCompute], now: 0);
      final brain = table.all.firstWhere((t) => t.role == 'brain');
      expect(brain.assigned, 'a73');
      table.renew(brain.id, 1, 'a73', 0);
      expect(table.expire(3.5, (id) => id).any((c) => c.task == brain), isTrue);
      Scheduler.step(mission: sweep, table: table, drones: [oppoCompute], now: 3.5);
      expect(brain.assigned, 'oppo');
      expect(brain.attempt, 2);
    });
  });

  group('scheduler (Beacon)', () {
    final beacon = lib['beacon']!;
    final a73 = drone('a73', tools: {'ble.scan'}, consent: {'bluetooth': true});

    test('a tool that keeps failing to start cools down instead of looping', () {
      final table = TaskTable();
      var now = 0.0;
      for (var round = 0; round < 50; round++) {
        Scheduler.step(mission: beacon, table: table, drones: [a73], now: now);
        final t = table.all.where((t) => t.assigned == 'a73').firstOrNull;
        if (t != null) table.fail(t, 'permission dialog open', now: now);
        now += 0.1; // 50 fast ticks = 5 s
      }
      // Without the cooldown this made a new task every tick (seen on the A73).
      expect(table.all.length, 1);
      final t = table.all.single;
      expect(t.status, 'pending');
      expect(t.reason, contains('retrying in'));
      // After the cooldown the drone gets the role again.
      Scheduler.step(mission: beacon, table: table, drones: [a73], now: now + toolCooldownS);
      expect(t.assigned, 'a73');
    });

    test('a Finder phone leaves: its per-phone task closes instead of waiting forever', () {
      final oppo = drone('oppo', tools: {'ble.scan'}, consent: {'bluetooth': true});
      final table = TaskTable();
      Scheduler.step(mission: beacon, table: table, drones: [a73, oppo], now: 0);
      expect(table.all.where((t) => t.active).length, 2);
      final gone = table.all.firstWhere((t) => t.assigned == 'oppo');
      table.unassign(gone, 'moved off OPPO: left the horde'); // what migrateLost does
      Scheduler.step(mission: beacon, table: table, drones: [a73], now: 1);
      expect(table.all.length, 1);
      expect(table.all.single.assigned, 'a73');
      // The last Finder leaving keeps one pending task with its reason.
      table.unassign(table.all.single, 'moved off A73: left the horde');
      Scheduler.step(mission: beacon, table: table, drones: const [], now: 2);
      expect(table.all.single.status, 'pending');
    });
  });

  group('findings (Sweep rules)', () {
    Map<String, Object?> result(int conf, {String label = 'person', String cam = 'oppo', String? snap}) => {
          'camera': cam,
          'dets': [
            [label, conf, 100, 100, 300, 600],
          ],
          'brain_ms': 120,
          'snap': ?snap,
        };

    test('person >= 60 % makes a Finding; weaker or other labels do not', () {
      final book = FindingBook();
      FindingBook apply(Map<String, Object?> r, double now) {
        book.apply(mission: sweep, inputs: const {}, tool: 'vision.detect', result: r, brain: 'a73', now: now, clock: 'x');
        return book;
      }
      apply(result(55), 0);
      apply(result(90, label: 'chair'), 0);
      expect(book.items, isEmpty);
      final (f, isNew) = book.apply(
          mission: sweep, inputs: const {}, tool: 'vision.detect', result: result(72, snap: 'AAA'), brain: 'a73', now: 1, clock: 'x')!;
      expect(isNew, isTrue);
      expect(f.label, 'Person found');
      expect(f.brainMs, 120);
      expect(book.snaps[f.id], 'AAA');
    });

    test('Ears events become Findings by kind (Sweep + Beacon); weak or unknown sounds do not', () {
      Map<String, Object?> ear(String kind, int conf) => {
            'dets': [
              [kind, conf, 0, 0, 0, 0],
            ],
            'camera': 'j7prime',
          };
      for (final m in [sweep, lib['beacon']!]) {
        final book = FindingBook();
        (Finding, bool)? hear(String kind, int conf, double now) =>
            book.apply(mission: m, inputs: const {}, tool: 'mic.keywords', result: ear(kind, conf), brain: 'a73', now: now, clock: 'x');
        expect(hear('knock', 50, 0), isNull, reason: 'below 65 %');
        expect(hear('cough', 99, 0), isNull, reason: 'not a rule');
        expect(hear('knock', 80, 1)!.$1.label, 'Knocking heard');
        expect(hear('knock', 80, 1)!.$1.source, 'j7prime');
        expect(hear('whistle', 70, 2)!.$1.label, 'Whistle heard');
        expect(hear('help', 65, 3)!.$1.label, 'Call for help heard');
        expect(book.items.every((f) => f.high), isTrue);
      }
    });

    test('same camera within 30 s updates the Finding; later or other camera makes a new one', () {
      final book = FindingBook();
      Finding add(int conf, double now, {String cam = 'oppo'}) => book
          .apply(mission: sweep, inputs: const {}, tool: 'vision.detect', result: result(conf, cam: cam), brain: 'a73', now: now, clock: 'x')!
          .$1;
      final a = add(70, 0);
      expect(add(85, 5), same(a));
      expect(a.confidence, 85);
      expect(a.hits, 2);
      expect(add(80, 5, cam: 'j7'), isNot(same(a)));
      expect(add(80, 40), isNot(same(a)));
      expect(book.items.length, 3);
    });

    test('an open Finding is kept alive by weaker sightings; a weak first sighting opens none', () {
      final book = FindingBook();
      (Finding, bool)? add(int conf, double now) =>
          book.apply(mission: sweep, inputs: const {}, tool: 'vision.detect', result: result(conf), brain: 'a73', now: now, clock: 'x');
      expect(add(50, 0), isNull); // below 60: nothing opens
      final a = add(70, 1)!.$1;
      // Confidence of a still person wobbles 50-58 for a minute: still the same Finding.
      for (var t = 2.0; t < 60; t += 20) {
        expect(add(52, t)!.$1, same(a));
      }
      expect(book.items.length, 1);
      expect(add(40, 70), isNull); // far below: ignored
    });

    test('a new leader keeps merging into the open Finding after failover (no duplicate)', () {
      final old = FindingBook()
        ..apply(mission: sweep, inputs: const {}, tool: 'vision.detect', result: result(70), brain: 'a73', now: 100, clock: 'x');
      // Follower with a different monotonic clock (its t=5000 is the leader's t=103).
      final heir = FindingBook()..adopt(old.toJson(now: 103), now: 5000);
      final (f, isNew) = heir.apply(
          mission: sweep, inputs: const {}, tool: 'vision.detect', result: result(75), brain: 'j7', now: 5004, clock: 'x')!;
      expect(isNew, isFalse);
      expect(heir.items.length, 1);
      expect(f.hits, 2);
    });
  });

  group('hot camera (D21)', () {
    test('a hot phone gives its camera task up to a cooler one; a lone hot camera keeps working', () {
      const cam = {'camera.stream'};
      const lend = {'camera': true};
      final hot = DroneInfo(id: 'a', name: 'A', tools: cam, consent: lend, hotCameraC: 42);
      final cool = drone('b', tools: cam, consent: lend);
      expect(hot.whyNot('camera.stream'), contains('hot (42 °C)'));
      expect(hot.whyNot('vision.detect'), 'no vision.detect'); // only camera work is affected
      expect(cool.whyNot('camera.stream'), isNull);
      // hotCameraC is set only while a cooler camera exists (Drone._droneInfos), so a
      // lone hot phone is built without it and still qualifies.
      expect(drone('a', tools: cam, consent: lend).whyNot('camera.stream'), isNull);
    });
  });

  test('Watch: an ESP32-like drone gets the water.level task; >= 70 % raises "Water rising" (item 17)', () {
    final watch = lib['watch']!;
    expect(watch.hidden, isTrue); // experimental until the real ESP32 passes
    final table = TaskTable();
    final a73 = drone('a73', tools: {'vision.detect'}, consent: {'compute': true}, brain: 900);
    final j7 = drone('j7max', tools: {'camera.stream'}, consent: {'camera': true});
    final esp = drone('esp32', tools: {'water.level', 'siren'}); // lends nothing personal
    Scheduler.step(mission: watch, table: table, drones: [a73, j7, esp], now: 0);
    String? who(String role) => table.all.where((t) => t.role == role && t.active).firstOrNull?.assigned;
    expect(who('brain'), 'a73');
    expect(who('eyes'), 'j7max');
    expect(who('sentinel'), 'esp32');
    final book = FindingBook();
    Map<String, Object?> level(int pct) => {
          'dets': [
            ['water', pct, 0, 0, 0, 0],
          ],
          'camera': 'esp32',
        };
    expect(book.apply(mission: watch, inputs: const {}, tool: 'water.level', result: level(40), brain: 'esp32', now: 1, clock: 'x'), isNull);
    final hit = book.apply(mission: watch, inputs: const {}, tool: 'water.level', result: level(75), brain: 'esp32', now: 2, clock: 'x')!;
    expect(hit.$1.label, 'Water rising');
    expect(hit.$1.high, isTrue);
    expect(hit.$1.confidence, 75);
    expect(watch.actions.map((a) => a.id), ['siren', 'dismiss']);
  });
}

