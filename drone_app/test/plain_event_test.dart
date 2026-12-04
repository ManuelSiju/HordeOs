// Events page: log lines in plain language (ui/plain_event.dart).

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/events.dart';
import 'package:hordeos/ui/plain_event.dart';

HordeEvent ev(String kind, String text, [String level = 'info']) => HordeEvent(1, 0, kind, level, text, '');

void main() {
  test('leader change: who, why, recovery time', () {
    final p = plainEvent(ev('election', 'Leader is now J7 Max, term 4: leader score 712: energy 1000 (charging); failover 1663 ms after last contact'));
    expect(p.title, 'Leader changed: J7 Max');
    expect(p.why, startsWith('leader score 712'));
    expect(p.effect, 'Recovery time 1663 ms');
    expect(p.technical, isFalse);
    final learned = plainEvent(ev('election', 'Leader is now A73, term 221: A73 reports term 221'));
    expect(learned.title, 'Leader: A73');
    expect(learned.why, 'already leading when this phone joined');
  });

  test('rejected messages say why in words', () {
    final p = plainEvent(ev('security', 'Rejected udp message from 192.168.1.9: Drop(replay: seq=7 from 00b501af)', 'warn'));
    expect(p.group, 'security');
    expect(p.why, contains('old message replayed'));
    expect(plainEvent(ev('security', 'Rejected ws message from 10.0.0.5: Drop(sig: HMAC mismatch)')).why,
        contains('not signed by this horde'));
  });

  test('task moves read as work, protocol chatter is technical', () {
    expect(plainEvent(ev('task', 't-4 camera.stream → Oppo A11k (Eyes): camera lent, frames go to the Brain')).title,
        'Oppo A11k does camera (Eyes)');
    final moved = plainEvent(ev('task', 't-3 vision.detect resumed on J7 Max: first result 812 ms after A73 was last heard'));
    expect(moved.title, 'person detection (Brain) moved to J7 Max');
    expect(moved.effect, 'Back in 812 ms');
    expect(plainEvent(ev('task', 't-3 vision.detect running on A73 (me) (attempt 1)')).technical, isTrue);
    expect(plainEvent(ev('info', 'Drone A73 up on port 7700, mesh ab12cd34')).technical, isTrue);
  });

  test('peers join, leave, go offline; "drone" reads "phone"', () {
    expect(plainEvent(ev('peer', 'Discovered Oppo (android) at 192.168.1.9:7700')).title, 'Oppo joined');
    expect(plainEvent(ev('peer', 'Forgot J7 Prime (silent 30 s)')).title, 'J7 Prime went offline');
    expect(humanize('another drone; failover'), 'another phone; leader change');
  });
}
