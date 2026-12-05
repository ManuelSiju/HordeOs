// EfficientDet-Lite0 (COCO, uint8 input 320 x 320, built-in NMS: 25 boxes) via tflite_flutter. Used by the
// Brain's vision.detect tool. Inference runs in a background isolate so the UI
// never stalls. ML Kit object detection has no person class: don't use it.
//
// Model: assets/models/efficientdet_lite0.tflite (`make models` downloads it;
// not committed). Labels: assets/models/labels.txt (from the model's metadata).

import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:tflite_flutter/tflite_flutter.dart';

const modelAsset = 'assets/models/efficientdet_lite0.tflite';
const modelInput = 320;

/// One detection; ints only (they go into signed JSON, docs/OWNER_GUIDE.md D2).
class Detection {
  Detection(this.label, this.conf, this.x, this.y, this.w, this.h);
  final String label;
  final int conf; // 0-100
  final int x, y, w, h; // box in permille (0-1000) of the frame

  List<Object> toJson() => [label, conf, x, y, w, h];
}

class Detector {
  Detector._(this._interp, this._iso, this._labels, this._order);

  final Interpreter _interp;
  final IsolateInterpreter _iso;
  final List<String> _labels;
  final List<int> _order; // output tensor index of [boxes, classes, scores, count]
  bool _busy = false;

  String get describe {
    final t = _interp.getInputTensors().first;
    return 'EfficientDet-Lite0 ${t.shape} ${t.type}';
  }

  static Future<Detector> load() async {
    final interp = await Interpreter.fromAsset(modelAsset, options: InterpreterOptions()..threads = 4);
    final labels = (await rootBundle.loadString('assets/models/labels.txt')).split('\n').map((l) => l.trim()).toList();
    // Find outputs by name, else the standard TFLite_Detection_PostProcess order.
    final outs = interp.getOutputTensors();
    int find(List<String> keys, int fallback) {
      for (var i = 0; i < outs.length; i++) {
        final n = outs[i].name.toLowerCase();
        if (keys.any(n.contains)) return i;
      }
      return fallback;
    }
    final order = [
      find(['location', 'box'], 0),
      find(['categor', 'class'], 1),
      find(['score'], 2),
      find(['number', 'num_det', 'count'], 3),
    ];
    final iso = await IsolateInterpreter.create(address: interp.address);
    return Detector._(interp, iso, labels, order);
  }

  /// [rgb] = 320 x 320 x 3 bytes. Returns detections with confidence >= [minConf].
  Future<List<Detection>> detect(Uint8List rgb, {int minConf = 30}) async {
    if (_busy) return const [];
    _busy = true;
    try {
      final outs = _interp.getOutputTensors();
      final buffers = <int, Object>{for (var i = 0; i < outs.length; i++) i: Uint8List(outs[i].numBytes())};
      await _iso.runForMultipleInputs([rgb], buffers);
      Float32List f(int i) => (buffers[_order[i]] as Uint8List).buffer.asFloat32List();
      final boxes = f(0), classes = f(1), scores = f(2), count = f(3);
      final n = count.isEmpty ? scores.length : count[0].round().clamp(0, scores.length);
      final out = <Detection>[];
      for (var i = 0; i < n; i++) {
        final conf = (scores[i] * 100).round();
        if (conf < minConf) continue;
        final c = classes[i].round();
        final label = c >= 0 && c < _labels.length ? _labels[c] : 'class$c';
        // Boxes are [ymin, xmin, ymax, xmax], normalized.
        int pm(double v) => (v.clamp(0.0, 1.0) * 1000).round();
        final y0 = pm(boxes[i * 4]), x0 = pm(boxes[i * 4 + 1]), y1 = pm(boxes[i * 4 + 2]), x1 = pm(boxes[i * 4 + 3]);
        out.add(Detection(label, conf, x0, y0, x1 - x0, y1 - y0));
      }
      return out;
    } finally {
      _busy = false;
    }
  }

  /// Real startup benchmark (docs/OWNER_GUIDE.md "Election, scores and roles": speed from measured inference latency).
  Future<int> benchmark({int runs = 3}) async {
    final blank = Uint8List(modelInput * modelInput * 3);
    await detect(blank); // warm-up
    final sw = Stopwatch()..start();
    for (var i = 0; i < runs; i++) {
      await detect(blank);
    }
    return (sw.elapsedMilliseconds / runs).round();
  }

  Future<void> close() async {
    await _iso.close();
    _interp.close();
  }
}
