// Registers the tools this phone really has. Their names become the `tools` in
// the manifest, so the leader only assigns what can run here.

import 'dart:io' show Platform;

import '../core/drone.dart';
import 'ble_scan_tool.dart';
import 'camera_tool.dart';
import 'detector.dart';
import '../platform/sms.dart';
import 'sms_tool.dart';
import 'vision_tool.dart';

Detector? _detector; // one model per process, kept across horde joins

Future<void> registerTools(Drone drone) async {
  if (!Platform.isAndroid) return;
  drone.runner.tools['camera.stream'] = (ctx) => CameraStreamTool.start(ctx, drone);
  // Beacon rescuer: every Android phone with Bluetooth LE can scan (needs consent `bluetooth`).
  drone.runner.tools['ble.scan'] = (ctx) => BleScanTool.start(ctx, drone);
  // Beacon Gateway: only phones with a mobile radio offer SMS (needs consent `sms` + a number).
  final sms = await Sms.info();
  if (sms.telephony) drone.runner.tools['sms.send'] = (ctx) => SmsSendTool.start(ctx, drone);
  drone.log('device', 'SMS: ${!sms.telephony ? 'no mobile radio' : '${sms.sim ? 'SIM ready' : 'no SIM ready'}, '
      '${sms.direct ? 'sends directly (demo build)' : 'owner presses Send (store build)'}'}');
  try {
    final det = _detector ??= await Detector.load();
    final ms = await det.benchmark();
    drone.profile.live['infer_ms'] = ms; // real model latency replaces the synthetic benchmark
    drone.profile.live['bench'] = 'efficientdet_lite0';
    drone.runner.tools['vision.detect'] = (ctx) => VisionDetectTool.start(ctx, drone, det);
    drone.log('tool', 'vision.detect ready: ${det.describe}, $ms ms per frame (measured)');
  } catch (e) {
    drone.log('tool', 'vision.detect unavailable: $e', 'warn');
  }
}
