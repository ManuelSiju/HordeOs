// Horde radar indoors (D23): members hear each other over Bluetooth. Each member
// advertises a 4-byte tag (first bytes of sha256(drone id), BleChannel.kt
// presenceStart) and the one shared BLE scan reports the tags it hears with their
// signal. Smoothed signal per member -> near / medium / far rings, never metres.
// Runs only while the phone lends both Bluetooth and location.
// Direction indoors: like the Beacon Finder (core/direction.dart), each reading is
// filed under the compass heading it was taken at; after one slow full turn the
// strongest side of each member is its direction (the body shadows the signal).

import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import '../core/direction.dart';
import '../core/drone.dart';
import '../platform/ble.dart';
import '../platform/compass.dart';

class Presence {
  Presence._();
  static final Presence instance = Presence._();

  /// Drone id -> smoothed signal (dBm) of members this phone hears now.
  final Map<String, int> rssi = {};
  final Map<String, double> _ema = {};
  final Map<String, int> _heardMs = {};
  final Map<String, DirectionSweep> _sweeps = {}; // member -> readings by heading
  StreamSubscription<Heading>? _compass;
  int? _hdg;
  final Stopwatch _clock = Stopwatch()..start();
  StreamSubscription<Map<Object?, Object?>>? _sub;
  Drone? _drone;
  bool get running => _sub != null;

  static Uint8List tagOf(String droneId) => Uint8List.fromList(sha256.convert(droneId.codeUnits).bytes.sublist(0, 4));
  static String _hex(List<int> b) => [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();

  Future<void> start(Drone d) async {
    if (running && _drone == d) return;
    await stop();
    _drone = d;
    final adv = await Ble.presenceStart(tagOf(d.id));
    final scan = await Ble.startScan(this);
    d.log('device', 'Radar Bluetooth: advert $adv, scan $scan');
    _sub = Ble.scans.listen(_onEvent);
    _compass = Compass.headings().listen((h) => _hdg = h.none ? null : h.deg);
  }

  /// Which way a member is, once this phone has turned a full circle (else null bearing).
  DirectionGuess? direction(String id) => _sweeps[id]?.guess(_clock.elapsedMilliseconds);

  Future<void> stop() async {
    if (_sub == null) return;
    await _sub?.cancel();
    _sub = null;
    await _compass?.cancel();
    _compass = null;
    _hdg = null;
    _sweeps.clear();
    _drone = null;
    rssi.clear();
    _ema.clear();
    await Ble.presenceStop();
    await Ble.stopScan(this);
  }

  void _onEvent(Map<Object?, Object?> e) {
    final d = _drone;
    final m = e['member'];
    final r = e['rssi'];
    if (d == null || m is! Uint8List || m.length < 4 || r is! num) return;
    final tag = _hex(m.sublist(0, 4));
    String? id;
    for (final p in d.peers.alive(d.now())) {
      if (_hex(tagOf(p.id)) == tag) {
        id = p.id;
        break;
      }
    }
    if (id == null) return; // someone else's horde, or not in our table yet
    final prev = _ema[id];
    final v = prev == null ? r.toDouble() : prev + 0.3 * (r - prev);
    _ema[id] = v;
    rssi[id] = v.round();
    _heardMs[id] = _clock.elapsedMilliseconds;
    final h = _hdg;
    if (h != null) _sweeps.putIfAbsent(id, DirectionSweep.new).add(h, r.round(), _clock.elapsedMilliseconds);
  }

  /// Forget members not heard for 10 s (called once a second).
  void prune() {
    final now = _clock.elapsedMilliseconds;
    for (final id in _heardMs.keys.toList()) {
      if (now - _heardMs[id]! > 10000) {
        _heardMs.remove(id);
        _ema.remove(id);
        rssi.remove(id);
        _sweeps.remove(id);
      }
    }
  }
}
