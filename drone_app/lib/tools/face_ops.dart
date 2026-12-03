// Dart side of "hordeos/faces" (FaceChannel.kt): ML Kit face detection + aligned
// 112 x 112 crops (Seek). Crops and frames stay in memory and are dropped after use.

import 'package:flutter/services.dart';

const MethodChannel _faces = MethodChannel('hordeos/faces');

class FaceCrop {
  FaceCrop(this.rgb, this.box);
  final Uint8List rgb; // 112 * 112 * 3
  final List<int> box; // [x, y, w, h] permille of the upright image
}

class FaceOps {
  static List<FaceCrop> _list(Object? r) => [
        for (final f in (r as List? ?? const []))
          FaceCrop((f as Map)['rgb'] as Uint8List, [for (final x in f['box'] as List) (x as num).toInt()]),
      ];

  /// Faces in a still photo (enrolment on the Brain), largest first.
  static Future<List<FaceCrop>> inJpeg(Uint8List jpeg) async =>
      _list(await _faces.invokeMethod('inJpeg', {'jpeg': jpeg}));

  /// Faces in a camera frame (Eyes), largest first.
  static Future<List<FaceCrop>> inYuv({
    required int width,
    required int height,
    required List<Uint8List> planes,
    required List<int> rowStrides,
    required List<int> pixelStrides,
    int rotation = 0,
  }) async =>
      _list(await _faces.invokeMethod('inYuv', {
        'width': width,
        'height': height,
        'planes': planes,
        'rowStrides': rowStrides,
        'pixelStrides': pixelStrides,
        'rotation': rotation,
      }));

  /// JPEG of the last frame around [box] (a possible match only) + the face box inside it.
  static Future<(Uint8List, List<int>)?> evidence(List<int> box, {int maxSide = 320}) async {
    final r = await _faces.invokeMapMethod<String, Object?>('evidence', {'box': box, 'maxSide': maxSide});
    if (r == null) return null;
    return (r['jpeg'] as Uint8List, [for (final x in r['box'] as List) (x as num).toInt()]);
  }

  /// Drop the last frame (tool stopped).
  static Future<void> forget() async {
    try {
      await _faces.invokeMethod('forget');
    } catch (_) {}
  }
}
