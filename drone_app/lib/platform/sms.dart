// The Gateway's SMS (SmsChannel.kt). demo flavor: sent directly; store flavor:
// opens the SMS app with the text filled in. Android only; elsewhere it fails softly.

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'permissions.dart';

const MethodChannel _sms = MethodChannel('hordeos/sms');

bool get smsPlatform => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

class Sms {
  /// {direct, telephony, sim}; all false off Android.
  static Future<({bool direct, bool telephony, bool sim})> info() async {
    if (!smsPlatform) return (direct: false, telephony: false, sim: false);
    try {
      final m = await _sms.invokeMethod<Map<Object?, Object?>>('info') ?? const {};
      return (direct: m['direct'] == true, telephony: m['telephony'] == true, sim: m['sim'] == true);
    } catch (_) {
      return (direct: false, telephony: false, sim: false);
    }
  }

  /// Check only, never a dialog (the Gateway tool calls this inside a 3 s lease).
  static Future<bool> hasPermission() async {
    final i = await info();
    return !i.direct || await Permission.sms.isGranted;
  }

  /// demo flavor needs the SEND_SMS runtime permission; store flavor needs none.
  static Future<bool> ensurePermission() async {
    final i = await info();
    if (!i.direct) return true;
    return (await requestQueued([Permission.sms]))[Permission.sms]?.isGranted ?? false;
  }

  /// "sent" | "opened", or throws the reason as a String.
  static Future<String> send(String to, String text) async {
    try {
      return await _sms.invokeMethod<String>('send', {'to': to, 'text': text}) ?? 'unknown';
    } on PlatformException catch (e) {
      throw e.message ?? 'SMS failed';
    }
  }
}
