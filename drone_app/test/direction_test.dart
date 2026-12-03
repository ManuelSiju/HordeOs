import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/direction.dart';

/// Simulated body shadow: strongest facing [target], up to [depth] dB weaker facing away.
int rssiAt(int heading, int target, {int base = -60, int depth = 10}) {
  var d = (heading - target).abs() % 360;
  if (d > 180) d = 360 - d;
  return base - (depth * d / 180).round();
}

void main() {
  test('sector boundaries: 345..14 is north, 15..44 is 30', () {
    expect(DirectionSweep.sectorOf(0), 0);
    expect(DirectionSweep.sectorOf(350), 0);
    expect(DirectionSweep.sectorOf(14), 0);
    expect(DirectionSweep.sectorOf(15), 1);
    expect(DirectionSweep.sectorOf(-90), 9);
  });

  test('full slow circle finds the strong side', () {
    for (final target in [0, 90, 210, 330]) {
      final s = DirectionSweep();
      for (var h = 0; h < 360; h += 5) {
        s.add(h, rssiAt(h, target), h * 30); // ~11 s for the circle
      }
      final g = s.guess(360 * 30);
      expect(g.covered, 12);
      expect(g.bearing, target, reason: 'target $target');
      expect(g.spreadDb, greaterThanOrEqualTo(4));
    }
  });

  test('half a circle is not enough', () {
    final s = DirectionSweep();
    for (var h = 0; h < 180; h += 5) {
      s.add(h, rssiAt(h, 90), h * 30);
    }
    final g = s.guess(6000);
    expect(g.bearing, isNull);
    expect(g.covered, lessThan(DirectionSweep.needCovered));
  });

  test('same signal on every side gives no arrow', () {
    final s = DirectionSweep();
    for (var h = 0; h < 360; h += 5) {
      s.add(h, -60 + (h % 3) - 1, h * 30); // 1 dB jitter only
    }
    expect(s.guess(11000).bearing, isNull);
  });

  test('old readings expire (rescuer walked on)', () {
    final s = DirectionSweep();
    for (var h = 0; h < 360; h += 5) {
      s.add(h, rssiAt(h, 90), h * 30);
    }
    expect(s.guess(11000).bearing, 90);
    expect(s.guess(11000 + DirectionSweep.windowMs + 1).covered, 0);
  });

  test('one lucky packet does not beat the neighbours', () {
    final s = DirectionSweep();
    for (var h = 0; h < 360; h += 5) {
      s.add(h, rssiAt(h, 90), h * 30);
    }
    s.add(270, -40, 11000); // one strong reflection from behind
    expect(s.guess(11000).bearing, 90);
  });
}
