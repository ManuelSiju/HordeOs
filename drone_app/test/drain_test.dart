// Predictive handoff: time-to-empty / time-to-throttle prediction (core/drain.dart)
// and what the leader does with it (scheduler + election).

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/drain.dart';
import 'package:hordeos/core/election.dart';
import 'package:hordeos/core/scheduler.dart';

void main() {
  group('battery', () {
    test('unknown until two whole-percent drops; then battery / rate', () {
      final p = DrainPredictor();
      p.sample(0, battery: 50, charging: false);
      expect(p.tteS(0, 50), isNull);
      p.sample(30, battery: 49, charging: false); // ends a partial interval: not used
      expect(p.tteS(30, 49), isNull);
      p.sample(90, battery: 48, charging: false); // 1 % per 60 s
      expect(p.tteS(90, 48), 48 * 60);
    });

    test('smoothed: one fast interval moves the estimate, not all the way', () {
      final p = DrainPredictor();
      var t = 0.0;
      p.sample(t, battery: 20, charging: false);
      for (var b = 19; b >= 15; b--) {
        t += 60;
        p.sample(t, battery: b, charging: false);
      }
      expect(p.tteS(t, 15), 15 * 60);
      t += 10; // a sudden 1 % in 10 s (camera + model on)
      p.sample(t, battery: 14, charging: false);
      final tte = p.tteS(t, 14)!;
      expect(tte, lessThan(14 * 60));
      expect(tte, greaterThan(14 * 10));
    });

    test('no drop for longer than the learnt interval lowers the rate', () {
      final p = DrainPredictor();
      p.sample(0, battery: 10, charging: false);
      p.sample(5, battery: 9, charging: false);
      p.sample(10, battery: 8, charging: false); // 1 % per 5 s: empty in 40 s
      expect(p.tteS(10, 8), 40);
      expect(p.tteS(70, 8), 8 * 60); // a minute without a drop: at most 1 % a minute
    });

    test('charging or a rising level resets', () {
      final p = DrainPredictor();
      p.sample(0, battery: 10, charging: false);
      p.sample(5, battery: 9, charging: false);
      p.sample(10, battery: 8, charging: false);
      p.sample(11, battery: 8, charging: true);
      expect(p.tteS(11, 8), isNull);
      p.sample(12, battery: 9, charging: false);
      expect(p.tteS(12, 9), isNull);
    });
  });

  group('heat', () {
    test('rising battery temperature predicts time to the throttle point', () {
      final p = DrainPredictor(throttleC: 45, tempEveryS: 20);
      p.sample(0, battery: 80, charging: true, tempDc: 400); // 40.0 °C
      expect(p.tttS(), isNull);
      p.sample(20, battery: 80, charging: true, tempDc: 410); // +1 °C in 20 s
      expect(p.tttS(), 80); // 4 °C to go at 0.05 °C/s
    });

    test('cooling or flat: no prediction; severe status: throttling now', () {
      final p = DrainPredictor();
      p.sample(0, battery: 80, charging: false, tempDc: 380);
      p.sample(20, battery: 80, charging: false, tempDc: 375);
      expect(p.tttS(), isNull);
      p.sample(21, battery: 80, charging: false, tempDc: 375, thermal: 'severe');
      expect(p.tttS(), 0);
    });
  });

  test('debug simulation counts down in real time, even on a charger', () {
    final p = DrainPredictor()..simulate(100, startS: 130);
    p.sample(100, battery: 90, charging: true);
    expect(p.tteS(100, 90), 130);
    expect(p.tteS(112, 90), 118);
    expect(p.simulated, isTrue);
    p.stopSimulation();
    expect(p.tteS(112, 90), isNull);
  });

  test('approxTime', () {
    expect(approxTime(115), '~2 min');
    expect(approxTime(42), '~40 s');
    expect(approxTime(2), '~5 s');
    expect(approxTime(7200), '~2.0 h');
  });

  test('a draining drone is never leader-eligible, even on a charger', () {
    final c = Candidate(id: 'a', live: {'battery': 90, 'charging': true, 'draining': true});
    expect(eligible(c), isFalse);
    expect(eligible(Candidate(id: 'a', live: {'battery': 90, 'charging': true})), isTrue);
  });

  test('scheduler gives the prediction as the reason a Relay drops its work', () {
    final d = DroneInfo(
        id: 'a73', name: 'A73', tools: {'vision.detect'}, consent: {'compute': true},
        relay: true, drainWhy: 'predicted empty in ~2 min');
    expect(d.whyNot('vision.detect'), 'predicted empty in ~2 min');
  });
}
