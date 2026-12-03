// What the Finder surface shows on this phone (filled by ble_scan_tool.dart).
// Kept apart from the tool so UI code can use it on every platform.

import 'package:flutter/foundation.dart';

/// Smoothed RSSI at which a rescuer reads the full SOS over GATT.
const int contactDbm = -80;

class BeaconTrack {
  BeaconTrack(this.id);
  final String id;
  String address = '';
  double rssi = -100; // smoothed
  int raw = -100;
  int battery = 0;
  int seq = 0;
  int lastSeenMs = 0;
  int contactSeq = -1; // seq of the record we hold
  bool contacting = false;
  int lastTryMs = -100000;
}

/// What the Finder surface shows (this phone only).
class BleView {
  static final ValueNotifier<List<BeaconTrack>> beacons = ValueNotifier(const []);
  static final ValueNotifier<String> status = ValueNotifier('');

  /// SOS id the user asked to be guided to ("Guide me"); null = strongest.
  static final ValueNotifier<String?> focus = ValueNotifier(null);
}
