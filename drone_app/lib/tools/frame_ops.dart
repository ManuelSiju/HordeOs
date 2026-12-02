// Dart side of the Android channel "hordeos/frames" (FrameChannel.kt): the image
// work that is too slow in Dart on old phones (YUV -> JPEG, JPEG -> model input).


import 'package:flutter/services.dart';

const MethodChannel _frames = MethodChannel('hordeos/frames');

class FrameOps {
  /// Camera planes -> upright JPEG, longest side <= [maxSide].
  static Future<Uint8List> yuvToJpeg({
    required int width,
    required int height,
    required List<Uint8List> planes,
    required List<int> rowStrides,
    required List<int> pixelStrides,
    int rotation = 0,
    int maxSide = 480,
    int quality = 70,
  }) async =>
      (await _frames.invokeMethod<Uint8List>('yuvToJpeg', {
        'width': width,
        'height': height,
        'planes': planes,
        'rowStrides': rowStrides,
        'pixelStrides': pixelStrides,
        'rotation': rotation,
        'maxSide': maxSide,
        'quality': quality,
      }))!;

  /// JPEG -> [size] x [size] x 3 RGB bytes (model input).
  static Future<Uint8List> jpegToRgb(Uint8List jpeg, {int size = 320}) async {
    final r = await _frames.invokeMapMethod<String, Object?>('jpegToRgb', {'jpeg': jpeg, 'size': size});
    return r!['rgb'] as Uint8List;
  }

  /// Smaller JPEG for a Finding snapshot.
  static Future<Uint8List> scaleJpeg(Uint8List jpeg, {int maxSide = 320, int quality = 60}) async =>
      (await _frames.invokeMethod<Uint8List>('scaleJpeg', {'jpeg': jpeg, 'maxSide': maxSide, 'quality': quality}))!;
}
