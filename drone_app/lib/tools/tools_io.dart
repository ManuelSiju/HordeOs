// Registers the tools this phone really has. Their names become the `tools` in
// the manifest, so the leader only assigns what can run here.

import 'dart:io' show Platform;

import '../core/drone.dart';
import 'ble_scan_tool.dart';
import 'camera_tool.dart';
import 'detector.dart';
import 'vision_tool.dart';

Detector? _detector; // one model per process, kept across horde joins

Future<void> registerTools(Drone drone) async {
  if (!Platform.isAndroid) return;
  drone.runner.tools['camera.stream'] = (ctx) => CameraStreamTool.start(ctx, drone);
  // Beacon rescuer: every Android phone with Bluetooth LE can scan (needs consent `bluetooth`).
  drone.runner.tools['ble.scan'] = (ctx) => BleScanTool.start(ctx, drone);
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
