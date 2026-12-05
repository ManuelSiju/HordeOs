// Bluetooth for the Beacon mission (DEVELOPMENT_NOTES.md section 7a): the SOS phone's
// foreground service (SosService.kt) and the rescuers' scan + contact
// (BleChannel.kt). Android only; on other platforms every call fails softly.

import 'dart:convert';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'permissions.dart';

const MethodChannel _system = MethodChannel('hordeos/system');
const MethodChannel _ble = MethodChannel('hordeos/ble');
const EventChannel _scan = EventChannel('hordeos/ble/scan');

bool get bleAvailable => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// One SOS advert seen by this rescuer.
class BeaconSeen {
  BeaconSeen(this.id, this.address, this.rssi, this.battery, this.seq);
  final String id; // 8 hex chars, random per SOS (not the drone id)
  final String address; // BLE address (may change over time; id does not)
  final int rssi; // dBm
  final int battery;
  final int seq;
}

/// Parse the 8-byte payload: [0x11, id x4, battery, seq hi, seq lo].
BeaconSeen? parseAdvert(Map<Object?, Object?> e) {
  final data = e['data'];
  if (data is! Uint8List || data.length < 8 || data[0] != 0x11) return null;
  final id = [for (final b in data.sublist(1, 5)) b.toRadixString(16).padLeft(2, '0')].join();
  return BeaconSeen(id, '${e['address']}', (e['rssi'] as num).toInt(), data[5], data[6] * 256 + data[7]);
}

class Ble {
  /// Runtime permissions. Android 12+: the Bluetooth trio; older: location for
  /// scans. Location also gives the SOS its last fix. Returns what is missing.
  static List<Permission> _wanted(bool sos) => [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        if (sos) Permission.bluetoothAdvertise,
        Permission.locationWhenInUse,
        if (sos) Permission.notification,
      ];

  /// Check only, never a dialog (tools call this inside a 3 s lease).
  static Future<List<String>> missingPermissions() async {
    if (!bleAvailable) return ['bluetooth'];
    return [
      for (final p in [Permission.bluetoothScan, Permission.bluetoothConnect])
        if (!await p.isGranted) p.toString().replaceFirst('Permission.', ''),
    ];
  }

  static Future<List<String>> ensurePermissions({bool sos = false}) async {
    if (!bleAvailable) return ['bluetooth'];
    final wanted = _wanted(sos);
    final got = await requestQueued(wanted);
    return [
      for (final e in got.entries)
        // Location / notification are nice to have; Bluetooth is required.
        if (!e.value.isGranted && e.key != Permission.locationWhenInUse && e.key != Permission.notification)
          e.key.toString().replaceFirst('Permission.', ''),
    ];
  }

  static Stream<Map<Object?, Object?>>? _events;

  /// Every SOS advert seen (one continuous scan, see BleChannel.kt).
  static Stream<Map<Object?, Object?>> get scans =>
      _events ??= _scan.receiveBroadcastStream().map((e) => (e as Map).cast<Object?, Object?>());

  // One native scan, shared: a task handed over on the same phone (new attempt)
  // can start before the old instance stops. Only the last user stops it.
  static final Set<Object> _scanUsers = {};

  /// Start (or join) the scan for [user]. 'scanning' / 'already scanning' = OK.
  static Future<String> startScan(Object user) async {
    try {
      final r = await _ble.invokeMethod<String>('startScan') ?? 'unknown';
      if (r == 'scanning' || r == 'already scanning') _scanUsers.add(user);
      return r;
    } on PlatformException catch (e) {
      return e.message ?? 'scan failed';
    }
  }

  static Future<void> stopScan(Object user) async {
    _scanUsers.remove(user);
    if (_scanUsers.isNotEmpty) return;
    try {
      await _ble.invokeMethod('stopScan');
    } on PlatformException {
      // nothing to stop
    }
  }

  /// Horde radar indoors (D23): advertise this member's 4-byte tag (low power).
  static Future<String> presenceStart(Uint8List tag) async {
    if (!bleAvailable) return 'no Bluetooth';
    try {
      return await _ble.invokeMethod<String>('presenceStart', tag) ?? 'unknown';
    } on PlatformException catch (e) {
      return e.message ?? 'advert failed';
    }
  }

  static Future<void> presenceStop() async {
    if (!bleAvailable) return;
    try {
      await _ble.invokeMethod('presenceStop');
    } on PlatformException {
      // nothing to stop
    }
  }

  /// Contact exchange: read the full SOS record and leave our name. Null on failure.
  static Future<Map<String, Object?>?> readSos(String address, String rescuerName) async {
    try {
      final raw = await _ble.invokeMethod<String>('readSos', {'address': address, 'name': rescuerName});
      if (raw == null) return null;
      final j = jsonDecode(raw);
      return j is Map ? j.cast<String, Object?>() : null;
    } on PlatformException {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// This phone's air pressure in Pa (barometer), or null without one / before the
  /// first reading. The first call starts the sensor (item 13: floor difference).
  static Future<int?> pressurePa() async {
    try {
      return await _system.invokeMethod<int>('pressurePa');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  // ------------------------------------------------------------- SOS phone
  static Future<bool> sosStart(String name, String message, {int stillS = 0}) async {
    try {
      await _system.invokeMethod('sosStart', {'name': name, 'message': message, 'still_s': stillS});
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> sosStop() async {
    try {
      await _system.invokeMethod('sosStop');
    } catch (_) {}
  }

  static Future<void> sosMessage(String text) async {
    try {
      await _system.invokeMethod('sosMessage', text);
    } catch (_) {}
  }

  /// {running, id, seq, battery, mode, advertising, rescuers, fix_age_s, error, message}
  static Future<Map<String, Object?>> sosStatus() async {
    try {
      final m = await _system.invokeMethod<Map<Object?, Object?>>('sosStatus');
      return m?.cast<String, Object?>() ?? const {'running': false};
    } catch (_) {
      return const {'running': false};
    }
  }

  /// Ask Android to turn Bluetooth on (system dialog).
  static Future<void> requestEnable() async {
    try {
      await _system.invokeMethod('bleEnable');
    } catch (_) {}
  }

  static Future<void> brightness(double v) async {
    try {
      await _system.invokeMethod('brightness', v);
    } catch (_) {}
  }
}
