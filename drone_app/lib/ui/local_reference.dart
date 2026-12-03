// The photo the Commander picked for a mission (Seek), kept ONLY on the device
// that picked it, in memory. It is shown next to a possible match so a human
// can compare; it is never sent back from the horde (the Brain and the leader
// delete their copies once the face code exists). Cleared when that mission ends.

import 'package:flutter/foundation.dart';

class LocalReference {
  /// (mission id, JPEG bytes) or null.
  static final ValueNotifier<(String, Uint8List)?> photo = ValueNotifier(null);

  static Uint8List? forMission(String missionId) {
    final p = photo.value;
    return p != null && p.$1 == missionId ? p.$2 : null;
  }

  static bool _seen = false; // the horde has reported this mission as running

  static void set(String missionId, Uint8List jpeg) {
    _seen = false;
    photo.value = (missionId, jpeg);
  }

  /// Called on every drone update: once the mission was seen running, clear the
  /// photo when it stops or another mission starts.
  static void missionIs(String? missionId) {
    final p = photo.value;
    if (p == null) return;
    if (p.$1 == missionId) {
      _seen = true;
    } else if (_seen) {
      photo.value = null;
    }
  }
}
