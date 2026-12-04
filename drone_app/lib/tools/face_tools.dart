// Seek mission tools (CLAUDE.md section 1, missions/seek.yaml).
//
// face.embed (Brain): the enrolled photo (private, from task.assign) -> largest
//   face -> 128-int face code -> the leader. The photo is dropped right after;
//   the leader deletes its copy when the code arrives.
// face.match (Eyes): this phone's OWN camera, at most 2 frames a second -> faces
//   (ML Kit) -> codes (MobileFaceNet) -> similarity to the enrolled code. Frames
//   and faces never leave the phone. Only a possible match (similarity >= the
//   mission's threshold) is reported: a crop around that face, the similarity
//   and the time, at most once a second. Other people's faces are never stored,
//   sent or logged; their boxes show only on this phone's own preview.

import 'dart:async';
import 'dart:convert';

import 'package:camera/camera.dart';

import '../core/drone.dart';
import '../core/facecode.dart';
import '../core/runner.dart';
import '../platform/device_profile.dart' show keepScreenOn;
import 'eyes_view.dart';
import 'face_embedder.dart';
import 'face_ops.dart';

class FaceEmbedTool implements ToolInstance {
  FaceEmbedTool._();

  static Future<ToolInstance> start(ToolContext ctx, Drone drone, FaceEmbedder emb) async {
    final secret = drone.secrets.mine[ctx.task.id];
    final photo = secret?['photo'];
    if (photo is! String || photo.isEmpty) {
      // Code already made (or the photo is gone): nothing to do; the task just holds the Brain role.
      return FaceEmbedTool._();
    }
    secret!.remove('photo'); // only this local copy is used below, then dropped
    final sw = Stopwatch()..start();
    final faces = await FaceOps.inJpeg(base64.decode(photo));
    await FaceOps.forget();
    if (faces.isEmpty) {
      ctx.report({'faces': 0});
      drone.log('task', 'face.embed: no face found in the photo; photo deleted here', 'warn');
      return FaceEmbedTool._();
    }
    final codes = await emb.embed([faces.first.rgb]);
    if (codes.isEmpty) throw StateError('face model busy');
    ctx.report({'code': codes.first, 'faces': faces.length, 'ms': sw.elapsedMilliseconds});
    drone.log('task', 'face.embed: face code made in ${sw.elapsedMilliseconds} ms; photo deleted here');
    return FaceEmbedTool._();
  }

  @override
  Future<void> stop() async {}
}

class FaceMatchTool implements ToolInstance {
  FaceMatchTool._(this.ctx, this.drone, this.emb, this.cam, this.rotation, this.code, this.min);

  final ToolContext ctx;
  final Drone drone;
  final FaceEmbedder emb;
  final CameraController cam;
  final int rotation;
  List<int>? code; // the enrolled face code; wiped on stop
  final int min; // similarity % that counts as a possible match
  final Stopwatch _clock = Stopwatch()..start();
  bool _busy = false;
  bool _stopped = false;
  int _lastMs = -1000;
  int _lastReportMs = -10000;
  int _done = 0, _windowStart = -2000, faces = 0, matches = 0;

  static const int minGapMs = 500; // <= 2 checks a second: face models are heavy on old phones

  /// Best similarity % of each checked frame with a face (numbers only: no image,
  /// no face code). Read by `devmesh seek-calibrate` (localhost test hook) to set
  /// the Seek threshold from measured same-person vs other-person scores.
  static final List<int> recentBest = [];

  static Future<ToolInstance> start(ToolContext ctx, Drone drone, FaceEmbedder emb) async {
    final s = drone.secrets.mine[ctx.task.id];
    final code = s?['code'];
    if (!isFaceCode(code)) throw StateError('no face code yet (it comes with the task from the leader)');
    final min = (s!['min'] as num?)?.toInt() ?? 60;
    final cams = await availableCameras();
    if (cams.isEmpty) throw StateError('no camera');
    final desc = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
    final c = CameraController(desc, ResolutionPreset.medium,
        enableAudio: false, imageFormatGroup: ImageFormatGroup.yuv420);
    await c.initialize();
    final tool = FaceMatchTool._(ctx, drone, emb, c, desc.sensorOrientation,
        [for (final x in code as List) x as int], min);
    drone.profile.live['face_fps10'] = 0;
    await c.startImageStream(tool._onImage);
    EyesView.controller.value = c;
    EyesView.status.value = 'Matching on this phone · nothing leaves it unless it matches';
    await keepScreenOn(true);
    return tool;
  }

  Future<void> _onImage(CameraImage img) async {
    final now = _clock.elapsedMilliseconds;
    if (_stopped || _busy || now - _lastMs < minGapMs) return;
    _lastMs = now;
    _busy = true;
    try {
      final found = await FaceOps.inYuv(
        width: img.width,
        height: img.height,
        planes: [for (final p in img.planes) p.bytes],
        rowStrides: [for (final p in img.planes) p.bytesPerRow],
        pixelStrides: [for (final p in img.planes) p.bytesPerPixel ?? 1],
        rotation: rotation,
      );
      final target = code;
      if (_stopped || target == null) return;
      final top = found.take(4).toList();
      final codes = top.isEmpty ? const <List<int>>[] : await emb.embed([for (final f in top) f.rgb]);
      faces += top.length;
      var best = -1, bestI = -1;
      final boxes = <List<Object?>>[];
      for (var i = 0; i < codes.length && i < top.length; i++) {
        final sim = similarity(codes[i], target);
        if (sim > best) {
          best = sim;
          bestI = i;
        }
        boxes.add([sim >= min ? 'match' : 'face', sim, ...top[i].box]);
      }
      EyesView.boxes.value = boxes; // this phone's preview only
      if (best >= 0) {
        recentBest.add(best);
        if (recentBest.length > 300) recentBest.removeAt(0);
      }
      _publish(_clock.elapsedMilliseconds);
      if (bestI < 0 || best < min || _clock.elapsedMilliseconds - _lastReportMs < 1000) return;
      final ev = await FaceOps.evidence(top[bestI].box);
      if (ev == null || _stopped) return;
      _lastReportMs = _clock.elapsedMilliseconds;
      drone.profile.live['matches_sent'] = ++matches;
      ctx.report({
        'camera': drone.id,
        'dets': [
          ['match', best, ...ev.$2],
        ],
        'snap': base64.encode(ev.$1),
        'brain_ms': _clock.elapsedMilliseconds - now, // frame -> report, all on this phone
      });
      drone.log('task', 'Possible match $best % on this camera (crop sent to the leader)', 'alert');
    } catch (e) {
      EyesView.status.value = 'Face check error: $e';
    } finally {
      _busy = false;
    }
  }

  void _publish(int now) {
    _done++;
    if (now - _windowStart < 2000) return;
    drone.profile.live['face_fps10'] = (_done * 10000 / (now - _windowStart)).round();
    _done = 0;
    _windowStart = now;
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    code = null; // wipe the face code from this phone
    drone.profile.live
      ..remove('face_fps10')
      ..remove('matches_sent');
    if (EyesView.controller.value == cam) EyesView.controller.value = null;
    EyesView.boxes.value = const [];
    try {
      await cam.stopImageStream();
    } catch (_) {}
    await cam.dispose();
    await FaceOps.forget();
    await keepScreenOn(false);
  }
}
