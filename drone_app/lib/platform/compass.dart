// Compass heading (CompassChannel.kt) for the Beacon Finder arrow. Android only;
// on other platforms the stream is empty and the Finder shows no arrow.

import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

const EventChannel _compass = EventChannel('hordeos/compass');

/// One reading: [deg] 0..359 clockwise from north (top of the phone, held flat);
/// [calibrate] = the magnetometer says its accuracy is low (wave the phone in a figure 8).
/// [none] = this phone has no magnetometer.
class Heading {
  const Heading(this.deg, {this.calibrate = false, this.none = false, this.cam});
  final int deg;

  /// Where the back camera looks (0..359 from north) while the phone stands
  /// upright; null when it lies flat (sighting location, item 12).
  final int? cam;
  final bool calibrate;
  final bool none;
}

class Compass {
  static StreamController<Heading>? _shared;
  static StreamSubscription<Heading>? _native;

  /// One sensor stream shared by every listener (Beacon Finder arrow, horde
  /// radar): the native sensor starts with the first listener and stops after
  /// the last one leaves (an EventChannel has a single native listener).
  static Stream<Heading> headings() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return const Stream.empty();
    return (_shared ??= StreamController<Heading>.broadcast(
      onListen: () => _native = _raw().listen((h) => _shared?.add(h)),
      onCancel: () {
        _native?.cancel();
        _native = null;
      },
    ))
        .stream;
  }

  static Stream<Heading> _raw() => _compass.receiveBroadcastStream().map((e) {
        final m = e as Map;
        if (m['none'] == true) return const Heading(0, none: true);
        return Heading((m['deg'] as num).toInt(),
            calibrate: ((m['acc'] as num?)?.toInt() ?? 3) < 2, cam: (m['cam'] as num?)?.toInt());
      });
}
