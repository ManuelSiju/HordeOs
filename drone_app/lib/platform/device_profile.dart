// Real device profile: battery (battery_plus), Wi-Fi signal and multicast lock
// (Android channel "hordeos/system"), and a startup benchmark.

import 'dart:convert';

import 'package:battery_plus/battery_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/profile.dart';

const MethodChannel _system = MethodChannel('hordeos/system');

bool get isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

String currentPlatform() {
  if (kIsWeb) return 'web';
  return isAndroid ? 'android' : 'linux';
}

class DeviceProfile extends Profile {
  DeviceProfile(super.name) : super(platform: currentPlatform(), leaderEligible: !kIsWeb);

  final Battery _battery = Battery();
  bool _hwRead = false;

  @override
  Future<void> refresh() async {
    if (isAndroid && !_hwRead) {
      _hwRead = true;
      try {
        final h = await _system.invokeMethod<Map<Object?, Object?>>('hardware');
        if (h != null) {
          hw = {
            for (final e in h.entries)
              '${e.key}': e.value is List ? [for (final x in e.value as List) '$x'] : e.value,
          };
          // Leader eligibility (D20) reads live, which every peer sees in beacons.
          if (hw['ram_gb'] is int) live['ram_gb'] = hw['ram_gb'];
          if (hw['cores'] is int) live['cores'] = hw['cores']; // spec score (D22)
        }
      } catch (_) {}
    }
    try {
      final b = isAndroid ? await _system.invokeMethod<Map<Object?, Object?>>('battery') : null;
      if (b != null) {
        live['battery'] = b['level'] as int;
        live['charging'] = b['charging'] == true; // plugged in (charging or full)
        // Heat trend for predictive handoff (core/drain.dart): battery °C x10, and
        // Android's thermal status on API 29+ (older phones keep 'none').
        if (b['temp_dc'] is int) live['temp_dc'] = b['temp_dc'] as int;
        if (b['thermal'] is String) live['thermal'] = b['thermal'] as String;
        if (b['interactive'] is bool) live['screen_off'] = b['interactive'] != true; // idle score (D22)
      } else {
        live['battery'] = await _battery.batteryLevel;
        final state = await _battery.batteryState;
        live['charging'] = state == BatteryState.charging || state == BatteryState.full;
      }
    } catch (_) {
      // No battery API (desktop without battery, Safari): report mains power.
      live['battery'] = 100;
      live['charging'] = true;
    }
    if (isAndroid) {
      try {
        final rssi = await _system.invokeMethod<int>('wifiRssi');
        // -90 dBm (unusable) .. -40 dBm (excellent) -> 0..100
        live['link'] = rssi == null ? 50 : ((rssi + 90) * 2).clamp(0, 100);
      } catch (_) {}
    }
  }

  /// Synthetic placeholder until a real model runs (M2). Labelled "synthetic" in every UI.
  Future<void> runBenchmark() async {
    live['infer_ms'] = await compute(_syntheticBenchmark, 2000);
    live['bench'] = 'synthetic';
  }
}

/// ms per "unit" of work (20 SHA-256 passes over 4 KB), measured for [millis] ms.
int _syntheticBenchmark(int millis) {
  var data = Uint8List(4096);
  final sw = Stopwatch()..start();
  var units = 0;
  while (sw.elapsedMilliseconds < millis) {
    for (var i = 0; i < 20; i++) {
      final digest = sha256.convert(data).bytes;
      data = Uint8List.fromList(List<int>.generate(4096, (j) => digest[j % 32]));
    }
    units++;
  }
  return units == 0 ? millis : (sw.elapsedMilliseconds / units).ceil();
}

/// Name for a browser drone from its user agent: "iPhone", "iPad", "Android browser", … or "Browser".
String webName(String ua) {
  if (ua.contains('iPhone')) return 'iPhone';
  if (ua.contains('iPad')) return 'iPad';
  if (ua.contains('Android')) return 'Android browser';
  if (ua.contains('Macintosh')) return 'Mac browser';
  return 'Browser';
}

Future<String> defaultDeviceName() async {
  try {
    final info = DeviceInfoPlugin();
    if (kIsWeb) return webName((await info.webBrowserInfo).userAgent ?? '');
    if (isAndroid) {
      final a = await info.androidInfo;
      final brand = a.manufacturer.isEmpty ? '' : '${a.manufacturer[0].toUpperCase()}${a.manufacturer.substring(1)} ';
      return '$brand${a.model}';
    }
    final l = await info.linuxInfo;
    return l.prettyName.isEmpty ? 'Linux' : 'Linux ${l.name}';
  } catch (_) {
    return 'Drone';
  }
}

Future<int> androidSdk() async {
  if (!isAndroid) return 0;
  try {
    return (await DeviceInfoPlugin().androidInfo).version.sdkInt;
  } catch (_) {
    return 0;
  }
}

/// Without a MulticastLock many Android phones drop incoming broadcasts.
/// Horde radar (D23): this phone's GPS while it lends location. Android only.
Future<bool> startLocation() async {
  if (!isAndroid) return false;
  try {
    return await _system.invokeMethod<bool>('locationStart') ?? false;
  } catch (_) {
    return false;
  }
}

/// GPS rate: slow while the phone lies still, fast while it moves (battery).
Future<void> locationRate({required bool still}) async {
  if (!isAndroid) return;
  try {
    await _system.invokeMethod<bool>('locationRate', {'still': still});
  } catch (_) {}
}

Future<void> stopLocation() async {
  if (!isAndroid) return;
  try {
    await _system.invokeMethod<bool>('locationStop');
  } catch (_) {}
}

/// Latest fix as `live.geo` ({lat_e7, lon_e7, acc_m, age_s}, ints) or null.
Future<Map<String, Object?>?> locationFix() async {
  if (!isAndroid) return null;
  try {
    final m = await _system.invokeMethod<Map<Object?, Object?>>('location');
    return m == null ? null : {for (final e in m.entries) '${e.key}': (e.value as num).toInt()};
  } catch (_) {
    return null;
  }
}

/// Wi-Fi off and on (Android <= 9 only; false elsewhere). See drone.dart onWifiRecover.
Future<bool> cycleWifi() async {
  if (!isAndroid) return false;
  try {
    return await _system.invokeMethod<bool>('wifiCycle') ?? false;
  } catch (_) {
    return false;
  }
}

Future<bool> acquireMulticastLock() async {
  if (!isAndroid) return true;
  try {
    return await _system.invokeMethod<bool>('acquireMulticastLock') ?? false;
  } catch (_) {
    return false;
  }
}

Future<void> releaseMulticastLock() async {
  if (!isAndroid) return;
  try {
    await _system.invokeMethod('releaseMulticastLock');
  } catch (_) {}
}

Future<void> keepScreenOn(bool on) async {
  if (!isAndroid) return;
  try {
    await _system.invokeMethod('keepScreenOn', on);
  } catch (_) {}
}

/// Android Back on the root screen: hide the app instead of closing it (closing
/// the activity would stop this drone, and a leader would drop out of the horde).
Future<void> moveToBack() async {
  if (!isAndroid) return;
  try {
    await _system.invokeMethod('moveToBack');
  } catch (_) {}
}

/// One file of the Flutter web build bundled in the APK (served at /app/), or null.
Future<Uint8List?> webAppFile(String path) async {
  if (!isAndroid) return null;
  try {
    return await _system.invokeMethod<Uint8List>('webFile', path);
  } catch (_) {
    return null;
  }
}

String b64(List<int> bytes) => base64Url.encode(bytes);
List<int> unb64(String text) => base64Url.decode(text);

/// Writes one line to the Android log under tag "HordeOS" (`make logs`).
/// Elsewhere (Linux desktop, web) it prints to stdout. Never throws.
void platformLog(String level, String kind, String text) {
  final line = '[$kind] $text';
  _system.invokeMethod('log', {'level': level, 'text': line}).catchError((Object _) {
    // ignore: avoid_print
    print('HordeOS $level $line');
    return null;
  });
}

/// Can this phone send BLE advertisements (Beacon SOS)? "yes" | "no" | "off"
/// (Bluetooth off, Android can't tell) | "none" (no Bluetooth) | "unknown".
Future<String> bleAdvertiseSupport() async {
  try {
    return (await _system.invokeMethod<String>('bleAdvertise')) ?? 'unknown';
  } catch (_) {
    return 'unknown'; // web, Linux desktop
  }
}

/// `make demo-reset` setup pushed over adb (demo build only, read once and deleted
/// by the native side): {"join": code, "name": ..., "consent": {key: bool}}. Null
/// when there is none (always on web, desktop and the store build).
Future<Map<String, Object?>?> takeProvision() async {
  if (!isAndroid) return null;
  try {
    final text = await _system.invokeMethod<String>('takeProvision');
    if (text == null) return null;
    final doc = jsonDecode(text);
    return doc is Map ? doc.cast<String, Object?>() : null;
  } catch (_) {
    return null;
  }
}

/// Write a Dart/Flutter error to this device's crash.log (CrashLog.kt; read by
/// `make soak`) and to logcat. Android only; elsewhere logcat/console only.
void reportCrash(String kind, Object error, StackTrace? stack) {
  final lines = '$error\n${stack ?? ''}'.split('\n').take(30).join('\n');
  platformLog('alert', 'crash', '$kind: $error');
  if (!isAndroid) return;
  _system.invokeMethod('crash', {'kind': kind, 'text': lines}).catchError((Object _) => null);
}
