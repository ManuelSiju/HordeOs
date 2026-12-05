// mic.keywords (Ears, item 11): this phone's microphone listens for a call for
// help ("help", "save", "rakshikkane", "bachao"), a whistle and knocking.
// Detection runs on the phone (EarsChannel.kt); only an event with its
// confidence goes to the leader, which turns it into a Finding by the mission's
// rules ("Knocking heard", source = this phone). Audio never leaves the phone.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/drone.dart';
import '../core/runner.dart';
import 'ears_view.dart';

export 'ears_view.dart';

const MethodChannel _ears = MethodChannel('hordeos/ears');
const EventChannel _events = EventChannel('hordeos/ears/events');

class EarsTool implements ToolInstance {
  EarsTool._(this.ctx, this.drone);
  final ToolContext ctx;
  final Drone drone;
  StreamSubscription<Object?>? _sub;

  static Future<ToolInstance> start(ToolContext ctx, Drone drone) async {
    if (!(await Permission.microphone.request()).isGranted) {
      throw StateError('microphone permission missing (turn Mic off and on in the Consent sheet)');
    }
    final t = EarsTool._(ctx, drone);
    t._sub = _events.receiveBroadcastStream().listen(t._onEvent);
    await _ears.invokeMethod('start');
    EarsView.status.value = 'Listening for a call for help, a whistle or knocking';
    drone.log('tool', 'Ears ${ctx.task.id}: listening on this phone (audio stays here)');
    return t;
  }

  void _onEvent(Object? e) {
    if (e is! Map) return;
    switch (e['type']) {
      case 'level':
        EarsView.level.value = ((e['db'] as num).toInt(), (e['floor'] as num).toInt());
      case 'status':
        EarsView.status.value = 'Ears: ${e['text']}';
        drone.log('tool', 'Ears: ${e['text']}');
      case 'sound':
        final kind = '${e['kind']}', conf = (e['conf'] as num).toInt(), detail = '${e['detail'] ?? ''}';
        EarsView.recent.value = [EarsEvent(kind, conf, detail, Drone.clockText()), ...EarsView.recent.value.take(4)];
        drone.log('tool', 'Ears heard $kind ($conf %): $detail');
        // Same shape as a detection: [label, confidence, box...]; no box for sound.
        ctx.report({
          'dets': [
            [kind, conf, 0, 0, 0, 0],
          ],
          'camera': drone.id,
          'detail': detail,
        });
    }
  }

  @override
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    await _ears.invokeMethod('stop');
    EarsView.level.value = null;
    EarsView.status.value = '';
  }
}
