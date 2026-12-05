// Horde radar maths (core/geo.dart, D23).

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/geo.dart';

Fix fx(double lat, double lon, {int acc = 5, int age = 1}) =>
    Fix((lat * 1e7).round(), (lon * 1e7).round(), accM: acc, ageS: age);

void main() {
  test('distance: known pairs', () {
    // 0.001 deg of latitude ~ 111.2 m anywhere.
    expect(distanceM(fx(10.0, 76.0), fx(10.001, 76.0)), closeTo(111.2, 0.5));
    // Sanity check over a long distance: Kochi -> Thrissur, ~66 km great circle (0.6 deg lat).
    expect(distanceM(fx(9.9312, 76.2673), fx(10.5276, 76.2144)) / 1000, closeTo(66.5, 1.0));
    expect(distanceM(fx(10, 76), fx(10, 76)), 0);
  });

  test('bearing: the four directions', () {
    final o = fx(10.0, 76.0);
    expect(bearingDeg(o, fx(10.001, 76.0)), closeTo(0, 0.1)); // north
    expect(bearingDeg(o, fx(10.0, 76.001)), closeTo(90, 0.1)); // east
    expect(bearingDeg(o, fx(9.999, 76.0)), closeTo(180, 0.1)); // south
    expect(bearingDeg(o, fx(10.0, 75.999)), closeTo(270, 0.1)); // west
  });

  test('heading filter wraps through north', () {
    final f = HeadingFilter(alpha: 0.5);
    f.add(350);
    final h = f.add(10);
    expect(h < 5 || h > 355, isTrue, reason: 'got $h'); // halfway between 350 and 10 is 0
  });

  test('radar placement and range', () {
    final (x, y) = radarXY(90, 50, 100);
    expect(x, closeTo(0.5, 1e-9));
    expect(y, closeTo(0, 1e-9));
    final (_, yn) = radarXY(0, 200, 100); // beyond the range: on the rim, north = up
    expect(yn, closeTo(-1, 1e-9));
    expect(radarRangeM(8), 10);
    expect(radarRangeM(30), 50);
    expect(radarRangeM(400), 500);
  });

  test('indoor fallback', () {
    expect(fx(10, 76, acc: 12).good, isTrue);
    expect(fx(10, 76, acc: 45).good, isFalse); // > 30 m: indoor
    expect(fx(10, 76, age: 600).good, isFalse); // stale
    expect(rssiBand(-55), 'very close');
    expect(rssiBand(-73), 'nearby'); // measured ~1 m, TX medium
    expect(rssiBand(-88), 'farther away');
    expect(Fix.fromLive({'lat_e7': 100000000, 'lon_e7': 760000000, 'acc_m': 8, 'age_s': 2})!.good, isTrue);
    expect(Fix.fromLive({'lat_e7': 1.5}), isNull);
    expect(formatDistance(12.4), '12 m');
    expect(formatDistance(1430), '1.4 km');
  });
}
