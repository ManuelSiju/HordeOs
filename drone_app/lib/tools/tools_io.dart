// Registers the tools this phone really has. Their names become the `tools` in
// the manifest, so the leader only assigns what can run here.

import 'dart:io' show Platform;

import '../core/drone.dart';
import 'ble_scan_tool.dart';
import 'camera_tool.dart';
import 'detector.dart';
import 'ears_tool.dart';
import 'face_embedder.dart';
import 'face_tools.dart';
import '../platform/sms.dart';
import 'sms_tool.dart';
import 'vision_tool.dart';

Detector? _detector; // one model per process, kept across horde joins
FaceEmbedder? _faces;

Future<void> registerTools(Drone drone) async {
  if (!Platform.isAndroid) return;
  drone.runner.tools['camera.stream'] = (ctx) => CameraStreamTool.start(ctx, drone);
  // Ears: every phone has a mic (needs consent `mic`); detection stays on the phone.
  drone.runner.tools['mic.keywords'] = (ctx) => EarsTool.start(ctx, drone);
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
  // Seek: MobileFaceNet + ML Kit faces. face.embed (Brain, needs compute), face.match (Eyes, own camera).
  try {
    final emb = _faces ??= await FaceEmbedder.load();
    final ms = await emb.benchmark();
    drone.runner.tools['face.embed'] = (ctx) => FaceEmbedTool.start(ctx, drone, emb);
    drone.runner.tools['face.match'] = (ctx) => FaceMatchTool.start(ctx, drone, emb);
    drone.log('tool', 'face.embed / face.match ready: ${emb.describe}, $ms ms per 2 faces (measured)');
  } catch (e) {
    drone.log('tool', 'Seek face tools unavailable: $e', 'warn');
  }
}

/// Seek calibration: best similarity % per checked frame (numbers only).
List<int> faceCalibration({bool clear = false}) {
  final out = List<int>.of(FaceMatchTool.recentBest);
  if (clear) FaceMatchTool.recentBest.clear();
  return out;
}

/// Sweep calibration: best person confidence % per frame on this Brain (numbers only).
List<int> personCalibration({bool clear = false}) {
  final out = List<int>.of(VisionDetectTool.recentPerson);
  if (clear) VisionDetectTool.recentPerson.clear();
  return out;
}
