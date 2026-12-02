// App state: owns the Drone while this device is in a horde. The UI listens to it.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'core/crypto.dart';
import 'core/drone.dart';
import 'net/transport.dart';
import 'platform/device_profile.dart';
import 'platform/storage.dart';

class AppState extends ChangeNotifier {
  Storage? _storage;
  Drone? drone;
  String deviceName = '';
  String error = '';
  List<String> myIps = [];
  bool starting = false;
  bool multicastOk = true;

  bool get inHorde => drone != null;
  bool get canCreate => !kIsWeb; // a browser can't host a horde (no server, no UDP)

  Future<void> init() async {
    _storage = await Storage.open();
    deviceName = _storage!.name ?? await defaultDeviceName();
    final saved = _storage!.horde;
    if (saved != null) {
      await _start(saved.key, saved.seeds); // rejoin automatically after a restart
    }
    notifyListeners();
  }

  Future<void> create(String name) async {
    _setName(name);
    final key = newKey();
    _storage!.saveHorde(key, const []);
    await _start(key, const []);
  }

  Future<void> join(String joinString, String name) async {
    _setName(name);
    final JoinInfo info;
    try {
      info = parseJoinString(joinString);
    } on FormatException catch (e) {
      error = e.message;
      notifyListeners();
      return;
    }
    _storage!.saveHorde(info.key, info.peers);
    await _start(info.key, info.peers);
  }

  void _setName(String name) {
    final n = name.trim();
    if (n.isNotEmpty) {
      deviceName = n;
      _storage!.name = n;
    }
  }

  Future<void> _start(List<int> key, List<String> seeds) async {
    starting = true;
    error = '';
    notifyListeners();
    final (id, boot) = _storage!.identity();
    final profile = DeviceProfile(deviceName);
    await profile.refresh();
    final transport = createTransport();
    final d = Drone(
      key: key,
      id: id,
      profile: profile,
      transport: transport,
      bootCount: boot,
      seeds: seeds,
      dashboardHtml: () => rootBundle.loadString('assets/dashboard/index.html'),
      onChange: notifyListeners,
      onNewId: _storage!.saveId,
    )..onLog = platformLog;
    try {
      multicastOk = await acquireMulticastLock();
      await d.start();
    } catch (e) {
      error = 'Could not start the drone: $e';
      starting = false;
      notifyListeners();
      return;
    }
    drone = d;
    myIps = await transport.localIps();
    starting = false;
    await keepScreenOn(true);
    notifyListeners();
    profile.runBenchmark(); // 2 s in the background; manifest updates when done
  }

  /// One tap: say goodbye, forget the horde.
  Future<void> leave() async {
    final d = drone;
    drone = null;
    notifyListeners();
    await d?.stop(graceful: true);
    _storage!.forgetHorde();
    await releaseMulticastLock();
    await keepScreenOn(false);
    notifyListeners();
  }

  String joinString() {
    final d = drone;
    if (d == null) return '';
    return makeJoinString(d.key, [for (final ip in myIps) '$ip:${d.port}']);
  }

  String? dashboardUrl() {
    final d = drone;
    if (d == null || myIps.isEmpty || !d.transport.canServe) return null;
    return 'http://${myIps.first}:${d.port}/';
  }
}
