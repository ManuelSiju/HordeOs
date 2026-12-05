// Self-hosted horde Wi-Fi (item 10): Dart side of Hotspot.kt. Android only; on
// the web and desktop every call answers "not here" and the horde uses whatever
// Wi-Fi the device is on (a router or the laptop hotspot, the documented fallback).

import 'package:flutter/services.dart';

import 'device_profile.dart' show isAndroid;

const MethodChannel _system = MethodChannel('hordeos/system');

class HotspotResult {
  const HotspotResult(this.ok, {this.ssid, this.pass, this.ips = const [], this.why});
  final bool ok;
  final String? ssid;
  final String? pass;
  final List<String> ips; // host's addresses on its own hotspot
  final String? why;
}

class Hotspot {
  static Map<String, Object?> _map(Object? r) => (r as Map?)?.cast<String, Object?>() ?? const {};

  /// Open this phone's own horde Wi-Fi (LocalOnlyHotspot).
  static Future<HotspotResult> start() async {
    if (!isAndroid) return const HotspotResult(false, why: 'only an Android phone can host the horde Wi-Fi');
    try {
      final m = _map(await _system.invokeMethod('hotspotStart'));
      return HotspotResult(m['ok'] == true,
          ssid: m['ssid'] as String?,
          pass: m['pass'] as String?,
          ips: [for (final ip in (m['ips'] as List? ?? const [])) '$ip'],
          why: m['why'] as String?);
    } on PlatformException catch (e) {
      return HotspotResult(false, why: e.message);
    }
  }

  static Future<void> stop() async {
    if (!isAndroid) return;
    try {
      await _system.invokeMethod('hotspotStop');
    } on PlatformException {
      // already gone
    }
  }

  static Future<bool> running() async {
    if (!isAndroid) return false;
    try {
      return await _system.invokeMethod<bool>('hotspotRunning') ?? false;
    } on PlatformException {
      return false;
    }
  }

  /// Join the horde's Wi-Fi from the QR. Android 10+ asks the person once.
  static Future<(bool, String?)> join(String ssid, String pass) async {
    if (!isAndroid) return (false, 'join the Wi-Fi "$ssid" in Settings first');
    try {
      final m = _map(await _system.invokeMethod('wifiJoin', {'ssid': ssid, 'pass': pass}));
      return (m['ok'] == true, m['why'] as String?);
    } on PlatformException catch (e) {
      return (false, e.message);
    }
  }

  /// The Wi-Fi this phone is on now (null if unknown).
  static Future<String?> currentSsid() async {
    if (!isAndroid) return null;
    try {
      return await _system.invokeMethod<String>('wifiSsid');
    } on PlatformException {
      return null;
    }
  }
}

/// Standard Wi-Fi QR text (phone cameras, including the iPhone's, offer to join).
String wifiQr(String ssid, String pass) {
  String esc(String s) => s.replaceAllMapped(RegExp(r'([\;,:"])'), (m) => '\\${m[1]}');
  return 'WIFI:T:WPA;S:${esc(ssid)};P:${esc(pass)};;';
}
