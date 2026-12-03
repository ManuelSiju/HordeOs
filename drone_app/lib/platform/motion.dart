// "Fall check" (Motion.kt / MotionChannel.kt): fall and stillness events from the
// accelerometer while the app is open. Android only; elsewhere nothing happens.

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

const MethodChannel _motion = MethodChannel('hordeos/motion');
const EventChannel _events = EventChannel('hordeos/motion/events');

bool get motionPlatform => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

class Motion {
  static Stream<String>? _stream;

  /// "fall" | "still" | "moving" (Fall check); "steady:still" | "steady:moving" (stability).
  static Stream<String> get events => _stream ??= _events.receiveBroadcastStream().map((e) => '$e');

  /// Start/stop watching. [stillS] = seconds without movement before "still" (0 = never).
  static Future<bool> watch(bool on, {int stillS = 0}) async {
    if (!motionPlatform) return false;
    try {
      return await _motion.invokeMethod<bool>('watch', {'on': on, 'still_s': stillS}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Low-rate stillness for the leader score (D11): events "steady:still" / "steady:moving".
  static Future<bool> steady(bool on) async {
    if (!motionPlatform) return false;
    try {
      return await _motion.invokeMethod<bool>('steady', on) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Screen on, over the lock screen (to show "Are you OK?").
  static Future<void> wake() async {
    if (!motionPlatform) return;
    try {
      await _motion.invokeMethod('wake');
    } catch (_) {}
  }
}
