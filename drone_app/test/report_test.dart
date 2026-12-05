// Mission report + preflight (item 15).

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/events.dart';
import 'package:hordeos/core/findings.dart';
import 'package:hordeos/core/preflight.dart';
import 'package:hordeos/core/report.dart';

import 'goal_planner_test.dart' show a73, j7max, j7prime, full;
import 'tasks_test.dart' show loadRepoMissions;

void main() {
  test('report: timeline from mission start, findings with place + action, devices, leaders, SMS', () {
    final ev = EventLog();
    ev.add('task', 'before the mission'); // not in the report
    final rec = MissionRecorder()..start('sweep', 'Sweep', 'iPhone', '10:00:00', ev);
    ev.add('mission', 'Sweep started by iPhone');
    ev.add('task', 't-1 lease renewed'); // info task line: left out
    ev.add('task', 't-1 failed on J7 Max', level: 'warn');
    ev.add('election', 'A73 leads (term 5): Oppo stopped answering');
    rec.sample({'A73': 'Leader + Brain', 'J7 Max': 'Eyes', 'Oppo': 'standby'});
    rec.sample({'J7 Max': 'Relay'});
    final f = Finding(id: 'f1', mission: 'sweep', label: 'Person', high: true, confidence: 87,
        source: 'j7', checkedBy: 'a73', clock: '10:01:02', seen: 1, status: 'ack', actionBy: 'ip')
      ..fields = {'place': 'North gate'};
    final sos = Finding(id: 'f2', mission: 'sweep', label: 'SOS', high: true, confidence: 100,
        source: 'a73', checkedBy: 'a73', clock: '10:02:00', seen: 2)
      ..fields = {'who': 'Oppo', 'sms_seq': 3, 'delivered': 'SMS sent to …210 by J7 Prime'};
    final other = Finding(id: 'f3', mission: 'seek', label: 'Old', high: false, confidence: 50,
        source: 'a73', checkedBy: 'a73', clock: '09:00:00', seen: 0);
    final r = rec.finish(
      clock: '10:05:00',
      events: ev,
      findings: [f, sos, other],
      name: (id) => {'j7': 'J7 Max', 'a73': 'A73', 'ip': 'iPhone'}[id] ?? id,
      actionLabel: (s) => s == 'ack' ? 'Acknowledge' : s,
      numbers: {'findings': 2, 'rejected_messages': 1},
    );
    expect(rec.recording, isFalse);
    expect(rec.last, same(r));
    final text = reportText(r);
    expect(text, contains('HordeOS mission report: Sweep'));
    expect(text, contains('Started 10:00:00 by iPhone, ended 10:05:00'));
    expect(text, contains('10:01:02 Person · from J7 Max · North gate · Acknowledge by iPhone'));
    expect(text, contains('J7 Max: Eyes, Relay'));
    expect(text, isNot(contains('standby'))); // standby is not a role
    expect(text, contains('A73 leads (term 5)'));
    expect(text, contains('Oppo: SMS sent to …210 by J7 Prime'));
    expect(text, contains('t-1 failed on J7 Max'));
    expect(text, isNot(contains('lease renewed')));
    expect(text, isNot(contains('before the mission')));
    expect(text, isNot(contains('Old'))); // another mission's finding
    expect(text, contains('rejected messages: 1'));
    final csv = reportCsv(r).split('\n');
    expect(csv.first, 'section,time,what,from,where,status,by');
    expect(csv, contains('finding,10:01:02,Person,J7 Max,North gate,Acknowledge,iPhone'));
    expect(csv.any((l) => l.startsWith('event,+00:00,')), isTrue);
  });

  test('preflight: demo horde with a browser is all green; problems name the fix', () {
    final lib = loadRepoMissions();
    const devs = [
      PreDevice(name: 'A73', platform: 'android', charging: true, linked: true),
      PreDevice(name: 'J7 Max', platform: 'android', battery: 80, linked: true),
      PreDevice(name: 'J7 Prime', platform: 'android', battery: 70, linked: true),
      PreDevice(name: 'iPhone', platform: 'web', linked: true),
    ];
    final ok = preflight(devices: devs, plan: full, lib: lib, leaderName: 'A73');
    expect([for (final r in ok) if (!r.ok) '${r.title}: ${r.detail}'], isEmpty);
    expect(ok.map((r) => r.title), containsAll(['Sweep ready', 'Beacon ready', 'Seek ready']));
    expect(ok.map((r) => r.title), isNot(contains('Watch ready'))); // hidden mission

    final bad = preflight(
      devices: const [
        PreDevice(name: 'A73', platform: 'android', battery: 18, linked: true),
        PreDevice(name: 'Oppo', platform: 'android', tempDc: 425, linked: false),
      ],
      plan: [a73],
      lib: lib,
      leaderName: '',
    );
    String detail(String t) => bad.firstWhere((r) => r.title == t).detail;
    expect(bad.where((r) => !r.ok).map((r) => r.title),
        containsAll(['Leader', 'Links to the leader', 'Batteries', 'Temperature', 'Sweep ready', 'Browser Console (iPhone)']));
    expect(detail('Links to the leader'), contains('Oppo'));
    expect(detail('Batteries'), contains('A73 18 %'));
    expect(detail('Temperature'), contains('Oppo 43 °C'));
    expect(detail('Sweep ready'), contains('Camera')); // nobody lends a camera
    expect([j7max, j7prime], hasLength(2));
  });
}
