// Compass heading (CompassChannel.kt) for the Beacon Finder arrow. Android only;
// on other platforms the stream is empty and the Finder shows no arrow.

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

const EventChannel _compass = EventChannel('hordeos/compass');

/// One reading: [deg] 0..359 clockwise from north (top of the phone, held flat);
/// [calibrate] = the magnetometer says its accuracy is low (wave the phone in a figure 8).
/// [none] = this phone has no magnetometer.
class Heading {
  const Heading(this.deg, {this.calibrate = false, this.none = false});
  final int deg;
  final bool calibrate;
  final bool none;
}

class Compass {
  /// Listening starts the sensor; cancelling the subscription stops it.
  static Stream<Heading> headings() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return const Stream.empty();
    return _compass.receiveBroadcastStream().map((e) {
      final m = e as Map;
      if (m['none'] == true) return const Heading(0, none: true);
      return Heading((m['deg'] as num).toInt(), calibrate: ((m['acc'] as num?)?.toInt() ?? 3) < 2);
    });
  }
}
