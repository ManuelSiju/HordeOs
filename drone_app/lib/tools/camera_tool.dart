// camera.stream (Eyes). CLAUDE.md section 7 frame pipeline:
// - capture at most 5 fps; a frame arriving while one is in flight is dropped
//   (never queued);
// - skip frames with no motion (a cheap luma grid diff), but send one every 1 s
//   so a person who stops moving is still seen;
// - JPEG 480 px, quality 70, rotated upright (native code, FrameChannel.kt);
// - send directly to the Brain over /data (16-byte header + JPEG). Heavy data
//   never goes through the leader. Frames live in memory only.


import 'dart:async';

import 'package:camera/camera.dart';
import 'package:crypto/crypto.dart' show md5;
import 'package:flutter/foundation.dart';

import '../core/drone.dart';
import '../core/runner.dart';
import '../platform/device_profile.dart' show keepScreenOn;
import 'eyes_view.dart';
import 'frame_ops.dart';

export 'eyes_view.dart';

class CameraStreamTool implements ToolInstance {
  CameraStreamTool._(this.ctx, this.drone, this.cam, this.rotation);

  final ToolContext ctx;
  final Drone drone;
  final CameraController cam;
  final int rotation;
  final Stopwatch _clock = Stopwatch()..start();

  FrameLink? _link;
  bool _busy = false;
  bool _stopped = false;
  bool _connecting = false;
  int _lastFrameMs = -1000;
  int _lastSentMs = -10000;
  int _lastTryMs = -10000;
  int _frameNo = 0;
  Uint8List? _prevGrid;

  // Real counters, reported in heartbeats (live, ints only).
  int _sentWindow = 0;
  int _windowStartMs = 0;
  int skipped = 0;
  int images = 0; // camera callbacks received (proves the camera itself runs)
  String _linkState = '';

  late final Uint8List _taskHash = Uint8List.fromList(md5.convert(ctx.task.id.codeUnits).bytes.sublist(0, 8));

  static const int minGapMs = 200; // <= 5 fps
  static const int keepAliveMs = 1000; // a still person is still checked every second

  static Future<ToolInstance> start(ToolContext ctx, Drone drone) async {
    final cams = await availableCameras();
    if (cams.isEmpty) throw StateError('no camera');
    final desc = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
    final c = CameraController(desc, ResolutionPreset.medium,
        enableAudio: false, imageFormatGroup: ImageFormatGroup.yuv420);
    await c.initialize();
    final tool = CameraStreamTool._(ctx, drone, c, desc.sensorOrientation);
    drone.feedbackSinks[ctx.task.id] = tool._onFeedback;
    await c.startImageStream(tool._onImage);
    EyesView.controller.value = c;
    EyesView.status.value = 'Connecting to the Brain…';
    await keepScreenOn(true);
    return tool;
  }

  Timer? _boxesTimer;

  /// Boxes from the Brain for one of our frames. They vanish 1.5 s after the
  /// last update so a stale box never sits on a scene that has changed.
  void _onFeedback(Map<String, dynamic> body) {
    final b = body['boxes'];
    if (b is! List) return;
    EyesView.boxes.value = [for (final x in b) if (x is List) x.cast<Object?>()];
    _boxesTimer?.cancel();
    _boxesTimer = Timer(const Duration(milliseconds: 1500), () => EyesView.boxes.value = const []);
  }

  int? _darkSinceMs;
  bool _darkWarned = false;

  /// Found filming: the back camera faced the table, every frame was black and
  /// Sweep silently found nobody. After 4 s of near-black frames, say so on the
  /// camera view (and once in the log); clear it when there is light again.
  void _checkDark(Uint8List grid) {
    var sum = 0;
    for (final v in grid) {
      sum += v;
    }
    final dark = sum / grid.length < 18; // mean luma 0-255
    final now = _clock.elapsedMilliseconds;
    if (!dark) {
      _darkSinceMs = null;
      if (_darkWarned) {
        _darkWarned = false;
        EyesView.status.value = _linkState.isEmpty ? 'Camera sees again' : _linkState;
      }
      return;
    }
    _darkSinceMs ??= now;
    if (!_darkWarned && now - _darkSinceMs! > 4000) {
      _darkWarned = true;
      EyesView.status.value = 'Camera sees only darkness: point the BACK camera at the area, or add light';
      drone.log('task', 'Eyes ${ctx.task.id}: camera sees only darkness (back camera covered or no light)', 'warn');
    }
  }

  bool _motion(CameraImage img) {
    // 32 x 24 luma samples; mean absolute difference vs the previous frame.
    final y = img.planes[0];
    final grid = Uint8List(32 * 24);
    for (var gy = 0; gy < 24; gy++) {
      final row = (gy * img.height ~/ 24) * y.bytesPerRow;
      for (var gx = 0; gx < 32; gx++) {
        final i = row + gx * img.width ~/ 32;
        grid[gy * 32 + gx] = i < y.bytes.length ? y.bytes[i] : 0;
      }
    }
    _checkDark(grid);
    final prev = _prevGrid;
    _prevGrid = grid;
    if (prev == null) return true;
    var diff = 0;
    for (var i = 0; i < grid.length; i++) {
      diff += (grid[i] - prev[i]).abs();
    }
    return diff / grid.length > 6; // ~2.5 % luma change
  }

  Future<void> _onImage(CameraImage img) async {
    if (_stopped) return;
    images++;
    final now = _clock.elapsedMilliseconds;
    _publish(now);
    if (_busy) return;
    if (now - _lastFrameMs < minGapMs) return;
    _lastFrameMs = now;
    // Link first: a Brain that moved or died is noticed within one frame gap,
    // even when the scene is still (the motion gate below would hide it for 2 s).
    final link = _link;
    if (link == null || link.isClosed || !_linkCurrent(link)) {
      _ensureLink(now);
      _lastSentMs = -10000; // send the first frame on the new link at once
      return;
    }
    if (!_motion(img) && now - _lastSentMs < keepAliveMs) {
      skipped++;
      return;
    }
    _busy = true;
    try {
      final jpeg = await FrameOps.yuvToJpeg(
        width: img.width,
        height: img.height,
        planes: [for (final p in img.planes) p.bytes],
        rowStrides: [for (final p in img.planes) p.bytesPerRow],
        pixelStrides: [for (final p in img.planes) p.bytesPerPixel ?? 1],
        rotation: rotation,
      );
      if (_stopped || jpeg.length > maxFrameBytes) return;
      final frame = Uint8List(frameHeaderBytes + jpeg.length);
      frame.setRange(0, 8, _taskHash);
      ByteData.sublistView(frame).setUint32(8, ++_frameNo);
      frame.setRange(frameHeaderBytes, frame.length, jpeg);
      link.send(frame);
      _lastSentMs = now;
      _sentWindow++;
    } catch (e) {
      EyesView.status.value = 'Frame error: $e';
    } finally {
      _busy = false;
    }
  }

  bool _linkCurrent(FrameLink link) {
    final to = drone.table['${ctx.task.input['to']}'];
    return to != null && to.active && to.assigned == link.target;
  }

  void _ensureLink(int now) {
    if (_connecting || now - _lastTryMs < 500) return;
    _lastTryMs = now;
    _connecting = true;
    final old = _link;
    _link = null;
    old?.close();
    drone.openFrameLink('${ctx.task.input['to']}', ctx.task.id).then((l) {
      _connecting = false;
      if (_stopped) {
        l?.close();
        return;
      }
      _link = l;
      final to = drone.table['${ctx.task.input['to']}'];
      final state = l == null
          ? 'Brain not reachable${to == null || !to.active ? ' (no Brain yet)' : ''}'
          : 'Sending to Brain (${drone.display(l.target).replaceAll(' (me)', '')})';
      EyesView.status.value = state;
      if (state != _linkState) {
        _linkState = state;
        drone.log('task', 'Eyes ${ctx.task.id}: $state', l == null ? 'warn' : 'info');
      }
    });
  }

  void _publish(int now) {
    if (now - _windowStartMs < 2000) return;
    final fps10 = (_sentWindow * 10000 / (now - _windowStartMs)).round();
    drone.profile.live['cam_fps10'] = fps10;
    drone.profile.live['cam_skipped'] = skipped;
    drone.profile.live['cam_images'] = images;
    _sentWindow = 0;
    _windowStartMs = now;
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _boxesTimer?.cancel();
    drone.feedbackSinks.remove(ctx.task.id);
    drone.profile.live
      ..remove('cam_fps10')
      ..remove('cam_images');
    await _link?.close();
    if (EyesView.controller.value == cam) EyesView.controller.value = null;
    EyesView.boxes.value = const [];
    try {
      await cam.stopImageStream();
    } catch (_) {}
    await cam.dispose();
    await keepScreenOn(false);
  }
}
