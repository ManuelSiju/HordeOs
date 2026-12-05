// ble.scan (Beacon mission, every rescuer; DEVELOPMENT_NOTES.md section 7a).
//
// - ONE continuous BLE scan filtered on the SOS service UUID (BleChannel.kt);
//   RSSI smoothed per SOS id with an EMA (adverts jump by ~10 dB between packets).
// - Reports to the leader at most once a second (task.result: beacons heard +
//   contact records). The leader fuses all rescuers (lib/core/sos.dart).
// - Contact: when a beacon is close (smoothed RSSI >= contactDbm), read the full SOS
//   over GATT (message, name, battery, last fix + its age) and leave our name.
// - Store-and-forward: contact records stay here for the whole mission and go out
//   with every report until the CURRENT leader's state shows that (id, seq). A
//   new leader (failover, or a rescuer that was cut off and healed back into the
//   horde) gets them again; the leader drops duplicates by (id, seq). held_s says
//   how long the record waited here.

import 'dart:async';

import '../core/drone.dart';
import '../core/runner.dart';
import '../platform/ble.dart';
import '../platform/compass.dart';
import 'ble_view.dart';

export 'ble_view.dart';

const double emaAlpha = 0.25;

class BleScanTool implements ToolInstance {
  BleScanTool._(this.ctx, this.drone);

  final ToolContext ctx;
  final Drone drone;
  final Stopwatch _clock = Stopwatch()..start();
  final Map<String, BeaconTrack> _tracks = {};
  // SOS id -> (record, when we got it ms, leader that confirmed it or '')
  final Map<String, (Map<String, Object?>, int, String)> _held = {};
  StreamSubscription<Map<Object?, Object?>>? _sub;
  StreamSubscription<Heading>? _compass; // arrow: each reading is filed under the heading it was taken at
  Timer? _timer;
  bool _stopped = false;
  bool _scanning = false;
  int _lastReportMs = -10000;

  static Future<ToolInstance> start(ToolContext ctx, Drone drone) async {
    final missing = await Ble.missingPermissions();
    if (missing.isNotEmpty) {
      throw StateError('Bluetooth permission missing: ${missing.join(', ')} (turn Bluetooth off and on in the Consent sheet)');
    }
    final tool = BleScanTool._(ctx, drone);
    tool._sub = Ble.scans.listen(tool._onEvent);
    tool._compass = Compass.headings().listen((h) => BleView.heading.value = h);
    unawaited(Ble.pressurePa()); // warm the barometer before any contact
    await tool._startScan();
    tool._timer = Timer.periodic(const Duration(seconds: 1), (_) => tool._tick());
    return tool;
  }

  Future<void> _startScan() async {
    final r = await Ble.startScan(this);
    _scanning = r == 'scanning' || r == 'already scanning';
    BleView.status.value = _scanning ? 'Listening for SOS phones' : 'Not scanning: $r';
    if (!_scanning) drone.log('task', 'Finder ${ctx.task.id}: $r', 'warn');
  }

  void _onEvent(Map<Object?, Object?> e) {
    if (_stopped) return;
    if (e['error'] != null) {
      _scanning = false;
      BleView.status.value = 'Scan stopped: ${e['error']}';
      return;
    }
    final b = parseAdvert(e);
    if (b == null) return;
    final t = _tracks.putIfAbsent(b.id, () {
      drone.log('task', 'Finder: SOS ${b.id} heard at ${b.rssi} dBm');
      return BeaconTrack(b.id);
    });
    final now = _clock.elapsedMilliseconds;
    t
      ..address = b.address
      ..raw = b.rssi
      ..rssi = now - t.lastSeenMs > 10000 ? b.rssi.toDouble() : t.rssi + emaAlpha * (b.rssi - t.rssi)
      ..battery = b.battery
      ..seq = b.seq
      ..lastSeenMs = now;
    final h = BleView.heading.value;
    if (h != null && !h.none) t.sweep.add(h.deg, b.rssi, now);
  }

  void _tick() {
    if (_stopped) return;
    final now = _clock.elapsedMilliseconds;
    if (!_scanning) unawaited(_startScan()); // e.g. Bluetooth was off; startScan never restarts a running scan
    _tracks.removeWhere((_, t) => now - t.lastSeenMs > 60000);
    _confirmDelivered();
    final heard = [for (final t in _tracks.values) if (now - t.lastSeenMs < 10000) t];
    for (final t in heard) {
      t.direction = t.sweep.guess(now);
    }
    BleView.beacons.value = [...heard]..sort((a, b) => b.rssi.compareTo(a.rssi));
    for (final t in heard) {
      if (!t.contacting && t.rssi >= contactDbm && t.contactSeq < t.seq && now - t.lastTryMs > 8000) {
        unawaited(_contact(t));
      }
    }
    final pending = [for (final h in _held.values) if (h.$3 != drone.leader) h];
    if (heard.isEmpty && pending.isEmpty && now - _lastReportMs < 5000) return;
    _lastReportMs = now;
    ctx.report({
      'beacons': [
        for (final t in heard)
          {'id': t.id, 'rssi': t.rssi.round(), 'battery': t.battery, 'seq': t.seq, 'age_ms': now - t.lastSeenMs},
      ],
      'contacts': [
        for (final (rec, at, _) in pending) {...rec, 'held_s': (now - at) ~/ 1000},
      ],
    });
  }

  Future<void> _contact(BeaconTrack t) async {
    t
      ..contacting = true
      ..lastTryMs = _clock.elapsedMilliseconds;
    BleView.beacons.value = [...BleView.beacons.value];
    final rec = await Ble.readSos(t.address, drone.name);
    final myPa = await Ble.pressurePa(); // read within a second of the SOS phone's own
    t.contacting = false;
    if (_stopped) return;
    if (rec == null || '${rec['id']}' != t.id) {
      drone.log('task', 'Finder: contact with SOS ${t.id} failed (will retry)', 'warn');
      return;
    }
    // Ints and strings only from here on (it is re-signed inside the horde).
    final clean = <String, Object?>{
      'id': t.id,
      'seq': (rec['seq'] as num?)?.toInt() ?? t.seq,
      'message': '${rec['message'] ?? ''}',
      'name': '${rec['name'] ?? ''}',
      'battery': (rec['battery'] as num?)?.toInt() ?? t.battery,
      if (rec['last_moved_s'] is num) 'last_moved_s': (rec['last_moved_s'] as num).toInt(),
      if (rec['fix'] is Map) 'fix': {for (final e in (rec['fix'] as Map).entries) '${e.key}': (e.value as num).toInt()},
      // Air pressure on both phones at contact (only if both have a barometer):
      // the leader turns it into "about N floors above / below" (sos.dart).
      if (rec['pa'] is num && myPa != null) 'pa': (rec['pa'] as num).toInt(),
      if (rec['pa'] is num && myPa != null) 'by_pa': myPa,
      'by': drone.id,
      'rssi': t.rssi.round(),
    };
    final first = t.contactSeq < 0;
    t.contactSeq = clean['seq'] as int;
    _held[t.id] = (clean, _clock.elapsedMilliseconds, '');
    // The SOS bumps its seq when its battery or fix changes; re-reads are updates, not news.
    if (first) drone.log('task', 'Finder: contact made with SOS ${t.id} (${clean['name']}): "${clean['message']}"', 'alert');
    BleView.beacons.value = [...BleView.beacons.value];
  }

  /// Stop resending a record once the current leader's state shows it (seq >= ours).
  void _confirmDelivered() {
    for (final e in _held.entries.toList()) {
      final (rec, at, by) = e.value;
      if (by == drone.leader) continue;
      final seq = rec['seq'] as int;
      final has = drone.findings.items.any((f) =>
          f.fields['sos_id'] == e.key && ((f.fields['record_seq'] as num?)?.toInt() ?? -1) >= seq);
      if (has) _held[e.key] = (rec, at, drone.leader);
    }
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _timer?.cancel();
    await _sub?.cancel();
    await _compass?.cancel();
    BleView.heading.value = null;
    await Ble.stopScan(this);
    BleView.beacons.value = const [];
    BleView.status.value = '';
  }
}
