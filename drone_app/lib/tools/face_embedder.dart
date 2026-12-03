// MobileFaceNet (ArcFace, 112 x 112 RGB in 0..1, NCHW) -> 128-d face code, via
// tflite_flutter in a background isolate. The model file takes TWO faces per
// run (inputs img1, img2 -> embeddings [2, 128]), so faces are embedded in pairs.
//
// Model: assets/models/mobilefacenet.tflite (`make models` downloads it from
// Qualcomm AI Hub, Apache-2.0; not committed).

import 'dart:typed_data';

import 'package:tflite_flutter/tflite_flutter.dart';

import '../core/facecode.dart';

const faceModelAsset = 'assets/models/mobilefacenet.tflite';
const faceSize = 112;

class FaceEmbedder {
  FaceEmbedder._(this._interp, this._iso);

  final Interpreter _interp;
  final IsolateInterpreter _iso;
  bool _busy = false;

  String get describe {
    final t = _interp.getInputTensors().first;
    return 'MobileFaceNet ${t.shape} ${t.type}';
  }

  static Future<FaceEmbedder> load() async {
    final interp = await Interpreter.fromAsset(faceModelAsset, options: InterpreterOptions()..threads = 4);
    final iso = await IsolateInterpreter.create(address: interp.address);
    return FaceEmbedder._(interp, iso);
  }

  /// RGB bytes (HWC) -> float NCHW 0..1, as the model's input tensor bytes.
  static Uint8List _nchw(Uint8List rgb) {
    const plane = faceSize * faceSize;
    final f = Float32List(3 * plane);
    for (var i = 0; i < plane; i++) {
      f[i] = rgb[i * 3] / 255.0;
      f[plane + i] = rgb[i * 3 + 1] / 255.0;
      f[2 * plane + i] = rgb[i * 3 + 2] / 255.0;
    }
    return f.buffer.asUint8List();
  }

  /// Face codes for [faces] (aligned 112 x 112 RGB), in the same order.
  Future<List<List<int>>> embed(List<Uint8List> faces) async {
    if (_busy || faces.isEmpty) return const [];
    _busy = true;
    try {
      final out = <List<int>>[];
      for (var i = 0; i < faces.length; i += 2) {
        final a = faces[i], b = i + 1 < faces.length ? faces[i + 1] : faces[i];
        final buf = Uint8List(_interp.getOutputTensors().first.numBytes());
        await _iso.runForMultipleInputs([_nchw(a), _nchw(b)], {0: buf});
        final e = buf.buffer.asFloat32List();
        out.add(faceCode([for (var k = 0; k < faceCodeLength; k++) e[k].toDouble()]));
        if (i + 1 < faces.length) out.add(faceCode([for (var k = 0; k < faceCodeLength; k++) e[faceCodeLength + k].toDouble()]));
      }
      return out;
    } finally {
      _busy = false;
    }
  }

  /// Measured latency of one pair (startup log only).
  Future<int> benchmark() async {
    final blank = Uint8List(faceSize * faceSize * 3);
    await embed([blank]);
    final sw = Stopwatch()..start();
    await embed([blank]);
    return sw.elapsedMilliseconds;
  }
}
