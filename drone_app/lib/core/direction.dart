// Which way is the SOS phone? (Beacon Finder, compass arrow.)
//
// RSSI alone gives no direction. The rescuer's own body does: held flat in front
// of the chest, the phone hears an SOS behind the rescuer several dB weaker,
// because the body absorbs 2.4 GHz. So the rescuer stands still and turns slowly
// in a full circle; every BLE reading is filed under the compass heading it was
// taken at (12 sectors of 30 degrees), and the sector with the strongest average
// signal is the direction to walk. This is the "body shadow" trick radio
// direction-finders use; walls and reflections can fool it, so the Finder only
// shows an arrow when the circle is nearly complete and one side is clearly
// stronger. Pure Dart, no platform code (unit-tested in test/direction_test.dart).

class DirectionGuess {
  const DirectionGuess({required this.covered, this.bearing, this.spreadDb = 0});

  /// Compass bearing of the strongest sector (0 = north, clockwise), or null if
  /// the circle is not complete or no side stands out.
  final int? bearing;

  /// How many of the [DirectionSweep.sectors] sectors have readings.
  final int covered;

  /// Strongest sector minus the median sector, in dB (how clear the answer is).
  final int spreadDb;
}

class DirectionSweep {
  static const int sectors = 12; // 30 degrees each
  static const int needCovered = 9; // three quarters of a circle
  static const int minSpreadDb = 4; // below this, all sides look the same
  static const int windowMs = 20000; // one slow turn; older readings are from elsewhere

  final List<List<(int, int)>> _s = List.generate(sectors, (_) => <(int, int)>[]); // (ms, rssi)

  static int sectorOf(int headingDeg) => (((headingDeg % 360) + 360 + 15) % 360) ~/ 30;

  void add(int headingDeg, int rssi, int nowMs) {
    _s[sectorOf(headingDeg)].add((nowMs, rssi));
  }

  void reset() {
    for (final l in _s) {
      l.clear();
    }
  }

  DirectionGuess guess(int nowMs) {
    for (final l in _s) {
      l.removeWhere((r) => nowMs - r.$1 > windowMs);
    }
    final mean = <int, double>{
      for (var i = 0; i < sectors; i++)
        if (_s[i].isNotEmpty) i: _s[i].fold<int>(0, (a, r) => a + r.$2) / _s[i].length,
    };
    if (mean.length < needCovered) return DirectionGuess(covered: mean.length);
    // Smooth with the two neighbours (1-2-1) so a single lucky packet can't win.
    final smooth = <int, double>{};
    for (final i in mean.keys) {
      var sum = 2 * mean[i]!, w = 2.0;
      for (final j in [(i + sectors - 1) % sectors, (i + 1) % sectors]) {
        if (mean.containsKey(j)) {
          sum += mean[j]!;
          w += 1;
        }
      }
      smooth[i] = sum / w;
    }
    final sorted = smooth.values.toList()..sort();
    final median = sorted[sorted.length ~/ 2];
    var best = smooth.keys.first;
    for (final i in smooth.keys) {
      if (smooth[i]! > smooth[best]! || (smooth[i] == smooth[best] && i < best)) best = i;
    }
    final spread = (smooth[best]! - median).round();
    return DirectionGuess(
      covered: mean.length,
      spreadDb: spread,
      bearing: spread >= minSpreadDb ? best * 30 : null,
    );
  }
}
