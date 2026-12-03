// Live state of this phone's Eyes camera, shared between the camera.stream tool
// (writer) and the camera_boxes LiveSurface (reader). Kept apart from the tool
// so the UI does not import the tool's platform code.

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

class EyesView {
  /// The running camera (null when this phone is not Eyes).
  static final ValueNotifier<CameraController?> controller = ValueNotifier(null);

  /// Latest boxes from the Brain: [[label, conf, x, y, w, h], ...] in permille
  /// of the upright frame.
  static final ValueNotifier<List<List<Object?>>> boxes = ValueNotifier(const []);

  /// Where frames go, in words ("Sending to Brain (A73)", "Brain not reachable").
  static final ValueNotifier<String> status = ValueNotifier('');
}
