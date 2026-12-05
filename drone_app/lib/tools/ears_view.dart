// Live state of this phone's Ears (mic.keywords tool -> sound_level LiveSurface).
// Numbers and event words only: audio never leaves EarsChannel.kt.

import 'package:flutter/foundation.dart';

class EarsEvent {
  const EarsEvent(this.kind, this.conf, this.detail, this.clock);
  final String kind; // help | whistle | knock
  final int conf;
  final String detail;
  final String clock; // display only
}

class EarsView {
  /// Sound level now and the background, dBFS (about -90 quiet .. 0 loudest).
  static final ValueNotifier<(int, int)?> level = ValueNotifier(null);
  static final ValueNotifier<String> status = ValueNotifier('');
  static final ValueNotifier<List<EarsEvent>> recent = ValueNotifier(const []);
}
