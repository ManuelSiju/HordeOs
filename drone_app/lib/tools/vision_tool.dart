// vision.detect (Brain). Receives frames from Eyes drones over /data, keeps only
// the NEWEST frame per camera (older ones are dropped, never queued), runs
// EfficientDet-Lite0 and:
// - sends the boxes back to that camera (for its live surface),
// - reports detections to the leader as task.result; the leader applies the
//   mission rules and builds Findings. A snapshot (320 px, q60) rides along at
//   most once a second per camera when a person is seen. Frames stay in memory.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../core/drone.dart';
import '../core/runner.dart';
import '../platform/device_profile.dart' show keepScreenOn;
import 'detector.dart';
import 'frame_ops.dart';

class _Pending {
  _Pending(this.jpeg, this.frameNo, this.arrivedMs);
  final Uint8List jpeg;
  final int frameNo;
  final int arrivedMs;
}

class VisionDetectTool implements ToolInstance {
  /// Best person confidence % per processed frame (0 = no person), numbers only.
  static final List<int> recentPerson = [];

  VisionDetectTool._(this.ctx, this.drone, this.det);

  final ToolContext ctx;
  final Drone drone;
  final Detector det;
  final Stopwatch _clock = Stopwatch()..start();
  final Map<String, _Pending> _latest = {}; // camera drone id -> newest frame
  final List<String> _order = []; // round-robin over cameras
  final Map<String, int> _lastSnapMs = {};
  final Map<String, int> _lastReportMs = {};
  Completer<void>? _wake;
  bool _stopped = false;

  // Real counters (ints, published in live / heartbeats).
  int framesIn = 0;
  int dropped = 0;
  int _doneWindow = 0;
  int _windowStartMs = 0;
  double _inferEma = 0;

  static const int personSnapMin = 50; // attach a snapshot from this confidence

  static Future<ToolInstance> start(ToolContext ctx, Drone drone, Detector det) async {
    final tool = VisionDetectTool._(ctx, drone, det);
    drone.frameSinks[ctx.task.id] = tool._onFrame;
    await keepScreenOn(true);
    unawaited(tool._loop());
    return tool;
  }

  void _onFrame(String camera, Uint8List frame) {
    if (_stopped || frame.length <= frameHeaderBytes) return;
    framesIn++;
    final no = ByteData.sublistView(frame).getUint32(8);
    if (_latest.containsKey(camera)) dropped++; // newer frame replaces an unprocessed one
    _latest[camera] = _Pending(Uint8List.sublistView(frame, frameHeaderBytes), no, _clock.elapsedMilliseconds);
    if (!_order.contains(camera)) _order.add(camera);
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
  }

  Future<void> _loop() async {
    while (!_stopped) {
      String? cam;
      for (var i = 0; i < _order.length; i++) {
        final c = _order.removeAt(0);
        _order.add(c);
        if (_latest.containsKey(c)) {
          cam = c;
          break;
        }
      }
      if (cam == null) {
        _wake = Completer<void>();
        await _wake!.future.timeout(const Duration(seconds: 1), onTimeout: () {});
        continue;
      }
      final p = _latest.remove(cam)!;
      try {
        await _process(cam, p);
      } catch (e) {
        drone.log('task', 'vision.detect error: $e', 'warn');
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    }
  }

  Future<void> _process(String cam, _Pending p) async {
    final t0 = _clock.elapsedMilliseconds;
    final rgb = await FrameOps.jpegToRgb(p.jpeg, size: modelInput);
    final t1 = _clock.elapsedMilliseconds;
    final dets = await det.detect(rgb);
    final t2 = _clock.elapsedMilliseconds;
    final inferMs = t2 - t1;
    _inferEma = _inferEma == 0 ? inferMs.toDouble() : _inferEma * 0.8 + inferMs * 0.2;
    _doneWindow++;
    _publish(t2);

    final cameraTask = drone.table.all
        .where((t) => t.active && t.assigned == cam && t.input['to'] == ctx.task.id)
        .map((t) => t.id)
        .firstOrNull;
    final boxes = [for (final d in dets) d.toJson()];
    if (cameraTask != null) drone.sendFeedback(cam, cameraTask, {'boxes': boxes, 'frame': p.frameNo});

    final best = dets.where((d) => d.label == 'person').fold<int>(0, (a, d) => d.conf > a ? d.conf : a);
    recentPerson.add(best); // numbers only: Sweep threshold calibration (devmesh sweep-calibrate)
    if (recentPerson.length > 600) recentPerson.removeAt(0);
    final now = _clock.elapsedMilliseconds;
    // Report when something is seen; otherwise a stats heartbeat every 2 s.
    if (dets.isEmpty && now - (_lastReportMs[cam] ?? -10000) < 2000) return;
    _lastReportMs[cam] = now;
    String? snap;
    if (best >= personSnapMin && now - (_lastSnapMs[cam] ?? -10000) >= 1000) {
      _lastSnapMs[cam] = now;
      snap = base64.encode(await FrameOps.scaleJpeg(p.jpeg));
    }
    ctx.report({
      'camera': cam,
      'frame': p.frameNo,
      'dets': boxes,
      'infer_ms': inferMs,
      'decode_ms': t1 - t0,
      'brain_ms': _clock.elapsedMilliseconds - p.arrivedMs, // frame arrival -> result, on this Brain
      'snap': ?snap,
    });
  }

  void _publish(int now) {
    drone.profile.live['infer_ms'] = _inferEma.round(); // real, feeds S_speed
    drone.profile.live['bench'] = 'efficientdet_lite0';
    if (now - _windowStartMs < 2000) return;
    drone.profile.live['det_fps10'] = (_doneWindow * 10000 / (now - _windowStartMs)).round();
    drone.profile.live['frames_in'] = framesIn;
    drone.profile.live['frames_dropped'] = dropped;
    _doneWindow = 0;
    _windowStartMs = now;
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    drone.frameSinks.remove(ctx.task.id);
    drone.profile.live.remove('det_fps10');
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
    _latest.clear();
    await keepScreenOn(false);
  }
}
