import '../core/drone.dart';

/// Browser: no tools (a browser drone is a Commander, never Eyes or Brain).
Future<void> registerTools(Drone drone) async {}

/// Seek calibration numbers (see FaceMatchTool.recentBest): none off Android.
List<int> faceCalibration({bool clear = false}) => const [];

/// Sweep calibration numbers: none off Android.
List<int> personCalibration({bool clear = false}) => const [];
