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
  final h = math.pow(math.sin(dLat / 2), 2) + math.cos(_rad(a.lat)) * math.cos(_rad(b.lat)) * math.pow(math.sin(dLon / 2), 2);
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

/// Indoor fallback: Bluetooth signal strength -> rough band, never metres.
/// Measured 5 Dec 2026: A73 <-> Oppo A11k about 1 m apart, member adverts at TX
/// medium: -71 .. -75 dBm. Walls and bodies change this a lot, so only words.
String rssiBand(int rssi) => rssi >= -70 ? 'very close' : (rssi >= -85 ? 'nearby' : 'farther away');

/// 0..1 signal bar for the indoor list (-100 dBm empty .. -50 dBm full).
double rssiBar(int rssi) => ((rssi + 100) / 50).clamp(0.0, 1.0);

/// "12 m", "1.4 km".
String formatDistance(double m) => m < 1000 ? '${m.round()} m' : '${(m / 1000).toStringAsFixed(m < 10000 ? 1 : 0)} km';

// ---- Sighting location (item 12) ---------------------------------------------
// Where a camera's detection is, from the camera phone's GPS fix, the compass
// bearing its back camera faces, and where the box sits across the frame. Every
// answer is approximate and says so.

/// Horizontal field of view of a phone's back camera held upright (portrait).
/// Typical main cameras are 50-60° on the short side; not measured per phone.
const double defaultHfovDeg = 55;

/// Bearing error we assume: phone compass indoors/outdoors (~±10°) plus the
/// field-of-view guess. Used for the sector width and the cross radius.
const double sightErrDeg = 12;

/// Bearing to a detection: camera azimuth + offset of the box centre across the frame.
/// [boxX], [boxW]: permille of the upright frame width.
double cameraBearing(double camDeg, int boxX, int boxW, {double hfovDeg = defaultHfovDeg}) =>
    (camDeg + ((boxX + boxW / 2) / 1000 - 0.5) * hfovDeg + 360) % 360;

/// N, NE, E... for a bearing.
String compassPoint(double deg) => const ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'][((deg % 360) / 45).round() % 8];

/// East/north metres of [p] from [origin] (flat earth: fine for a few km).
(double, double) toLocal(Fix origin, Fix p) {
  final x = _rad(p.lon - origin.lon) * math.cos(_rad(origin.lat)) * earthRadiusM;
  final y = _rad(p.lat - origin.lat) * earthRadiusM;
  return (x, y);
}

Fix fromLocal(Fix origin, double x, double y) => Fix(
  (origin.latE7 + _deg(y / earthRadiusM) * 1e7).round(),
  (origin.lonE7 + _deg(x / (earthRadiusM * math.cos(_rad(origin.lat)))) * 1e7).round(),
);

class Cross {
  const Cross(this.at, this.radiusM, this.distA);
  final Fix at;
  final int radiusM; // uncertainty
  final double distA; // metres from camera A
}

/// Where two bearings from two camera phones cross. Null when they don't cross
/// usefully: nearly parallel (< 15° apart), crossing behind a camera, or farther
/// than [maxM]. Radius = bearing error at that distance over the crossing angle,
/// plus the worse GPS accuracy.
Cross? crossBearings(Fix a, double ba, Fix b, double bb, {double errDeg = sightErrDeg, double maxM = 300}) {
  final (bx, by) = toLocal(a, b);
  final dax = math.sin(_rad(ba)), day = math.cos(_rad(ba));
  final dbx = math.sin(_rad(bb)), dby = math.cos(_rad(bb));
  final det = dax * (-dby) - day * (-dbx);
  final angle = math.asin(det.abs().clamp(0.0, 1.0));
  if (angle < _rad(15)) return null;
  // a + t1*da = b + t2*db  ->  solve for t1, t2 (Cramer).
  final t1 = (bx * (-dby) - by * (-dbx)) / det;
  final t2 = (dax * by - day * bx) / det;
  if (t1 <= 0 || t2 <= 0 || t1 > maxM || t2 > maxM) return null;
  final e = math.tan(_rad(errDeg));
  final r = math.sqrt(math.pow(t1 * e, 2) + math.pow(t2 * e, 2)) / math.sin(angle) + math.max(a.accM, b.accM);
  return Cross(fromLocal(a, t1 * dax, t1 * day), r.round(), t1);
}

/// Radar zones (owner's design, 5 Dec): the inner circle holds close phones
/// (GPS <= 30 m, or a "very close" / "nearby" Bluetooth signal) as dots; phones
/// farther away sit on the outer rim as arrows pointing their way.
const radarCloseM = 30.0;
const radarInner = 0.62; // inner circle radius as a fraction of the disc radius

/// Where a member goes: `f` = fraction of the disc radius (0 = middle, 1 = rim),
/// `far` = on the rim as an arrow. `gpsM`: distance from two good GPS fixes;
/// `band`: Bluetooth band (rssiBand); `roughM`: distance from poor fixes that is
/// still larger than both accuracies together.
/// Only a measured distance over 30 m puts a phone on the rim. Hearing it over
/// Bluetooth at all means it is within Bluetooth range, and a phone with no
/// measurement yet is on the same Wi-Fi: both stay dots in the inner circle, so a
/// signal gap never throws a phone that is right next to you out to the rim.
({double f, bool far}) radarPlace({double? gpsM, String? band, double? roughM, int? rssi}) {
  if (gpsM != null) {
    return gpsM <= radarCloseM ? (f: radarInner * math.max(0.72, gpsM / radarCloseM), far: false) : (f: 1.0, far: true);
  }
  // Live Bluetooth signal: slides smoothly from just outside You (-60 dBm, phones
  // side by side; measured -71..-75 dBm at 1 m) to the edge of the inner circle
  // (-92 dBm), so walking away moves the phone outwards. Not metres: walls and
  // bodies change the signal.
  if (rssi != null) return (f: radarInner * (0.72 + 0.25 * ((-60 - rssi) / 32).clamp(0.0, 1.0)), far: false);
  if (band == 'very close') return (f: radarInner * 0.75, far: false);
  if (band == 'nearby') return (f: radarInner * 0.85, far: false);
  if (band != null) return (f: radarInner * 0.9, far: false);
  if (roughM != null && roughM > radarCloseM) return (f: 1.0, far: true);
  return (f: radarInner * 0.9, far: false);
}
