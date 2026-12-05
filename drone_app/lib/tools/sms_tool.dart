// sms.send (Beacon mission, Gateway role; DEVELOPMENT_NOTES.md section 7a).
//
// The Gateway is the horde's way out: a phone with a SIM whose owner lends `sms`
// and set a number in the Consent sheet. It watches the SOS Findings the leader
// shares in `state`; once a rescuer has made contact (message, name, last fix),
// it texts the SOS to that number.
//
// - demo flavor: sent directly (SmsManager); store flavor: the SMS app opens with
//   the text filled in and the owner presses Send (Play policy).
// - Each (SOS id, record seq) goes out once. The leader marks the Finding
//   ("sms_seq"), so a Gateway that takes over after a failover does not text the
//   same SOS again. We keep telling the leader until its state shows the mark
//   (a new leader learns it again).
// - A failed send (no signal, radio off) stays in the outbox and is retried
//   every 30 s: the SOS waits here until it gets out.

import 'dart:async';

import '../core/drone.dart';
import '../core/findings.dart';
import '../core/runner.dart';
import '../platform/sms.dart';
import 'sms_view.dart';

const int retryMs = 30000;

class SmsSendTool implements ToolInstance {
  SmsSendTool._(this.ctx, this.drone, this.to);

  final ToolContext ctx;
  final Drone drone;
  final String to;
  final Stopwatch _clock = Stopwatch()..start();
  final Map<String, (int, String)> _sent = {}; // SOS id -> (record seq, "sent" | "opened")
  final Map<String, (int, String)> _failed = {}; // SOS id -> (when ms, reason)
  final Set<String> _inFlight = {};
  Timer? _timer;
  bool _stopped = false;

  static Future<ToolInstance> start(ToolContext ctx, Drone drone) async {
    final to = SmsView.number.value.trim();
    if (to.isEmpty) throw StateError('no SMS number set (Consent sheet, under Send SMS)');
    final info = await Sms.info();
    if (!info.telephony) throw StateError('this phone has no mobile radio');
    if (!await Sms.hasPermission()) {
      throw StateError('SMS permission not granted (turn Send SMS off and on in the Consent sheet)');
    }
    final tool = SmsSendTool._(ctx, drone, to);
    drone.log(
      'task',
      'Gateway: SOS go out by SMS to ${maskNumber(to)} '
          '(${info.direct ? 'sent directly' : 'owner presses Send'}${info.sim ? '' : '; no SIM ready'})',
    );
    tool._timer = Timer.periodic(const Duration(seconds: 2), (_) => tool._tick());
    tool._tick();
    return tool;
  }

  List<Finding> get _sos => [
    for (final f in drone.findings.items)
      if ('${f.fields['key'] ?? ''}'.startsWith('sos:') && f.status != 'found') f,
  ];

  void _tick() {
    if (_stopped) return;
    final now = _clock.elapsedMilliseconds;
    final rows = <OutboxRow>[];
    final report = <Map<String, Object?>>[];
    for (final f in _sos) {
      final id = '${f.fields['sos_id']}';
      final who = '${f.fields['who']}';
      final seq = (f.fields['record_seq'] as num?)?.toInt() ?? -1;
      final marked = (f.fields['sms_seq'] as num?)?.toInt() ?? -1;
      final what = 'SOS ${id.toUpperCase()}';
      if (f.fields['contact'] != true || seq < 0) {
        rows.add((what: what, to: maskNumber(to), state: 'waiting for contact'));
        continue;
      }
      final mine = _sent[id];
      if (marked >= seq) {
        rows.add((what: '$what · $who', to: maskNumber(to), state: mine?.$2 ?? 'sent'));
        continue;
      }
      if (mine != null && mine.$1 >= seq) {
        // Sent by us; the leader hasn't shown it yet (or a new leader): tell it again.
        report.add({'id': id, 'seq': mine.$1, 'state': mine.$2, 'to': maskNumber(to)});
        rows.add((what: '$what · $who', to: maskNumber(to), state: mine.$2));
        continue;
      }
      final fail = _failed[id];
      if (_inFlight.contains(id)) {
        rows.add((what: '$what · $who', to: maskNumber(to), state: 'sending…'));
      } else if (fail != null && now - fail.$1 < retryMs) {
        rows.add((what: '$what · $who', to: maskNumber(to), state: 'waiting: ${fail.$2}'));
      } else {
        rows.add((what: '$what · $who', to: maskNumber(to), state: 'sending…'));
        unawaited(_send(id, seq, f));
      }
    }
    SmsView.outbox.value = rows;
    if (report.isNotEmpty) ctx.report({'sms': report});
  }

  Future<void> _send(String id, int seq, Finding f) async {
    _inFlight.add(id);
    try {
      final state = await Sms.send(to, smsText(f));
      if (_stopped) return;
      _sent[id] = (seq, state);
      _failed.remove(id);
      drone.log(
        'task',
        'Gateway: SOS $id ${state == 'sent' ? 'sent by SMS' : 'opened in the SMS app'} '
            'to ${maskNumber(to)}',
        'alert',
      );
      ctx.report({
        'sms': [
          {'id': id, 'seq': seq, 'state': state, 'to': maskNumber(to)},
        ],
      });
    } catch (e) {
      _failed[id] = (_clock.elapsedMilliseconds, '$e');
      drone.log('task', 'Gateway: SOS $id not sent yet: $e (retry in ${retryMs ~/ 1000} s)', 'warn');
      if (!_stopped) {
        ctx.report({
          'sms_wait': [
            {'id': id, 'reason': '$e'},
          ],
        });
      }
    } finally {
      _inFlight.remove(id);
    }
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    SmsView.outbox.value = const [];
  }
}

/// The SMS a Gateway sends for one SOS Finding (plain text; one or two parts).
String smsText(Finding f) {
  final fl = f.fields;
  final msg = '${fl['message'] ?? ''}';
  return [
    'SOS (HordeOS) from ${fl['who']}',
    if (msg.isNotEmpty) '"$msg"',
    'Location: ${fl['place']} (${fl['location_age']})',
    if ('${fl['map'] ?? ''}'.isNotEmpty) '${fl['map']}',
    if (fl['height'] != null) 'Height: ${fl['height']}',
    'Battery ${fl['battery']}, ${fl['last_moved']}. Reached by ${fl['reached_by']}.',
  ].join('\n');
}
