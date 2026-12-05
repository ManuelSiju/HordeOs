// Horde radar maths (core/geo.dart, D23).

import 'package:flutter_test/flutter_test.dart';
import 'package:hordeos/core/geo.dart';

Fix fx(double lat, double lon, {int acc = 5, int age = 1}) => Fix((lat * 1e7).round(), (lon * 1e7).round(), accM: acc, ageS: age);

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

  test('radar zones: close phones are always a dot inside, far ones an arrow on the rim', () {
    expect(radarPlace(gpsM: 12).far, isFalse);
    expect(radarPlace(gpsM: 27).f, closeTo(radarInner * 27 / 30, 1e-9));
    expect(radarPlace(gpsM: 1).f, closeTo(radarInner * 0.72, 1e-9)); // never hidden under the middle dot (You)
    expect(radarPlace(gpsM: 80).far, isTrue);
    // Indoors: Bluetooth band decides (the phones on one table must show a dot).
    expect(radarPlace(band: 'very close').far, isFalse);
    expect(radarPlace(band: 'very close').f < radarInner, isTrue);
    expect(radarPlace(band: 'nearby').f < radarInner, isTrue);
    expect(radarPlace(band: 'farther away').far, isFalse); // heard over Bluetooth = within ~30 m
    // Good GPS beats Bluetooth; rough GPS only when nothing else.
    expect(radarPlace(gpsM: 200, band: 'very close').far, isTrue);
    expect(radarPlace(roughM: 20).far, isFalse);
    expect(radarPlace(roughM: 300).far, isTrue);
    expect(radarPlace(roughM: 300, band: 'nearby').far, isFalse); // Bluetooth hears it: close
    expect(radarPlace().far, isFalse);
    // Live signal moves the phone smoothly: weaker = farther out, always inside.
    final near = radarPlace(rssi: -55).f, mid = radarPlace(rssi: -72).f, edge = radarPlace(rssi: -95).f;
    expect(near < mid && mid < edge, isTrue);
    expect(edge < radarInner, isTrue);
    expect(radarPlace(gpsM: 80, rssi: -50).far, isTrue); // good GPS still wins // no measurement yet (same Wi-Fi): a dot, never missing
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

  group('sighting location (item 12)', () {
    test('box in the middle = camera bearing; at the edges = +-half the field of view', () {
      expect(cameraBearing(90, 450, 100), closeTo(90, 0.01));
      expect(cameraBearing(90, 0, 0), closeTo(90 - defaultHfovDeg / 2, 0.01));
      expect(cameraBearing(10, 1000, 0), closeTo(10 + defaultHfovDeg / 2, 0.01));
      expect(cameraBearing(5, 0, 0), closeTo(360 + 5 - defaultHfovDeg / 2, 0.01)); // wraps
    });
    test('compass points', () {
      expect(compassPoint(0), 'N');
      expect(compassPoint(44), 'NE');
      expect(compassPoint(181), 'S');
      expect(compassPoint(350), 'N');
    });
    test('two cameras 20 m apart looking at the same spot cross there', () {
      const a = Fix(100000000, 760000000, accM: 5);
      final b = fromLocal(a, 20, 0); // 20 m east of A
      final target = fromLocal(a, 10, 10); // 10 m east, 10 m north of A
      final c = crossBearings(a, bearingDeg(a, target), Fix(b.latE7, b.lonE7, accM: 5), bearingDeg(b, target))!;
      expect(distanceM(c.at, target), lessThan(0.5));
      expect(c.distA, closeTo(14.14, 0.2));
      expect(c.radiusM, inInclusiveRange(5, 12)); // GPS 5 m + bearing error
    });
    test('parallel or diverging bearings do not cross', () {
      const a = Fix(100000000, 760000000);
      final b = fromLocal(a, 20, 0);
      expect(crossBearings(a, 0, b, 5), isNull); // nearly parallel
      expect(crossBearings(a, 300, b, 60), isNull); // crossing behind both
    });
  });
}
