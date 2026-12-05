// Horde radar maths (D23). Pure Dart: distance and bearing between two GPS
// fixes, a smoothed compass heading, the radar scale, and whether a fix is good
// enough to place a phone by GPS (else the indoor fallback: BLE signal rings,
// no bearing). Positions travel as ints (degrees x 1e7, D2).

import 'dart:math' as math;

const double earthRadiusM = 6371008.8;

/// A fix is good enough to draw a bearing when it is this accurate...
const int outdoorAccuracyM = 30;

/// ... and at most this old.
const int maxFixAgeS = 120;

class Fix {
  const Fix(this.latE7, this.lonE7, {this.accM = 0, this.ageS = 0});
  final int latE7;
  final int lonE7;
  final int accM;
  final int ageS;

  double get lat => latE7 / 1e7;
  double get lon => lonE7 / 1e7;

  bool get good => accM <= outdoorAccuracyM && ageS <= maxFixAgeS;

  /// From `live.geo` ({lat_e7, lon_e7, acc_m, age_s}); null if missing or malformed.
  static Fix? fromLive(Object? geo) {
    if (geo is! Map) return null;
    final la = geo['lat_e7'], lo = geo['lon_e7'];
    if (la is! int || lo is! int) return null;
    final acc = geo['acc_m'], age = geo['age_s'];
    return Fix(la, lo, accM: acc is int ? acc : 9999, ageS: age is int ? age : 9999);
  }

  Map<String, Object?> toLive() => {'lat_e7': latE7, 'lon_e7': lonE7, 'acc_m': accM, 'age_s': ageS};
}

double _rad(double d) => d * math.pi / 180;
double _deg(double r) => r * 180 / math.pi;

/// Great-circle distance in metres (haversine).
double distanceM(Fix a, Fix b) {
  final dLat = _rad(b.lat - a.lat), dLon = _rad(b.lon - a.lon);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(_rad(a.lat)) * math.cos(_rad(b.lat)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * earthRadiusM * math.asin(math.min(1, math.sqrt(h)));
}

/// Initial compass bearing from a to b, 0..360 clockwise from north.
double bearingDeg(Fix a, Fix b) {
  final la1 = _rad(a.lat), la2 = _rad(b.lat), dLon = _rad(b.lon - a.lon);
  final y = math.sin(dLon) * math.cos(la2);
  final x = math.cos(la1) * math.sin(la2) - math.sin(la1) * math.cos(la2) * math.cos(dLon);
  return (_deg(math.atan2(y, x)) + 360) % 360;
}

/// Low-pass for compass headings that wraps correctly (359 -> 1 is +2, not -358).
class HeadingFilter {
  HeadingFilter({this.alpha = 0.25});
  final double alpha;
  double? _x, _y;

  /// Feed a raw heading (deg); returns the smoothed one (0..360).
  double add(num deg) {
    final r = _rad(deg.toDouble());
    _x = _x == null ? math.cos(r) : _x! + alpha * (math.cos(r) - _x!);
    _y = _y == null ? math.sin(r) : _y! + alpha * (math.sin(r) - _y!);
    return (_deg(math.atan2(_y!, _x!)) + 360) % 360;
  }

  double? get value => _x == null ? null : (_deg(math.atan2(_y!, _x!)) + 360) % 360;
}

/// Radar outer ring: the next round range that holds [farthestM] (10 m .. 5 km).
int radarRangeM(double farthestM) {
  const steps = [10, 25, 50, 100, 250, 500, 1000, 2500, 5000];
  for (final s in steps) {
    if (farthestM <= s * 0.9) return s;
  }
  return steps.last;
}

/// Screen offset (unit circle, north up) for a peer at [bearing] and [distance]
/// inside [rangeM]: x to the right (east), y down (south).
(double, double) radarXY(double bearing, double distance, int rangeM) {
  final r = math.min(1.0, distance / rangeM);
  final a = _rad(bearing);
  return (math.sin(a) * r, -math.cos(a) * r);
}

/// Indoor fallback: Bluetooth signal strength -> rough band, never metres.
/// Measured 5 Dec 2026: A73 <-> Oppo A11k about 1 m apart, member adverts at TX
/// medium: -71 .. -75 dBm. Walls and bodies change this a lot, so only words.
String rssiBand(int rssi) => rssi >= -70 ? 'very close' : (rssi >= -85 ? 'nearby' : 'farther away');

/// 0..1 signal bar for the indoor list (-100 dBm empty .. -50 dBm full).
double rssiBar(int rssi) => ((rssi + 100) / 50).clamp(0.0, 1.0);

/// "12 m", "1.4 km".
String formatDistance(double m) =>
    m < 1000 ? '${m.round()} m' : '${(m / 1000).toStringAsFixed(m < 10000 ? 1 : 0)} km';
