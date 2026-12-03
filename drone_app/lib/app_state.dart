// App state: owns the Drone while this device is in a horde. The UI listens to it.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show AssetManifest, rootBundle;

import 'core/crypto.dart';
import 'core/drone.dart';
import 'core/missions.dart';
import 'tools/ble_view.dart';
import 'tools/sms_view.dart';
import 'tools/tools.dart';
import 'net/transport.dart';
import 'platform/ble.dart';
import 'platform/sms.dart';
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

  /// Join-screen device check (real values only). Null until measured.
  DeviceCheck? check;

  bool get inHorde => drone != null;

  /// Console (coordinator view) instead of the Drone screen on this device.
  bool console = false;
  void showConsole(bool on) {
    console = on;
    notifyListeners();
  }

  /// Id of a new high-priority Finding the Console should show full screen.
  final ValueNotifier<String?> takeover = ValueNotifier(null);

  /// Latest new Finding (any priority), for a toast on the Drone screen.
  final ValueNotifier<String?> newFinding = ValueNotifier(null);

  // ------------------------------------------------------------- Beacon SOS
  /// SOS service status (SosService.kt): running, battery, mode, rescuers...
  Map<String, Object?> sos = const {'running': false};
  bool get sosOn => sos['running'] == true;
  Timer? _sosPoll;

  /// SOS button on the Join screen: no horde needed. The phone becomes a BLE
  /// beacon (foreground service, keeps going if the app is swiped away).
  Future<void> startSos(String message) async {
    error = '';
    final missing = await Ble.ensurePermissions(sos: true);
    if (missing.isNotEmpty) {
      error = 'SOS needs Bluetooth permission (${missing.join(', ')}). Allow it in the dialog and try again.';
      notifyListeners();
      return;
    }
    if (!await Ble.sosStart(deviceName, message)) {
      error = "This phone can't run SOS (no Bluetooth service).";
      notifyListeners();
      return;
    }
    platformLog('alert', 'sos', 'SOS started from the Join screen');
    await Ble.brightness(0.05); // dark, dim screen: save battery
    _watchSos();
  }

  Future<void> stopSos() async {
    await Ble.sosStop();
    await Ble.brightness(-1);
    _sosPoll?.cancel();
    sos = const {'running': false};
    notifyListeners();
  }

  void setSosMessage(String text) => Ble.sosMessage(text);

  void _watchSos() {
    _sosPoll?.cancel();
    _sosPoll = Timer.periodic(const Duration(seconds: 2), (_) => _refreshSos());
    _refreshSos();
  }

  Future<void> _refreshSos() async {
    sos = await Ble.sosStatus();
    if (!sosOn) _sosPoll?.cancel();
    notifyListeners();
  }

  /// Shown on the Join screen after another member removed this phone.
  String removedNotice = '';

  /// Short display name for the horde, from the mesh id: "HORDE-9043".
  String get hordeName => drone == null ? '' : 'HORDE-${drone!.mesh.substring(0, 4).toUpperCase()}';
  bool get canCreate => !kIsWeb; // a browser can't host a horde (no server, no UDP)

  Future<void> init() async {
    _storage = await Storage.open();
    SmsView.number.value = _storage!.smsNumber;
    deviceName = _storage!.name ?? await defaultDeviceName();
    await refreshCheck();
    // SOS keeps running in its service when the app is closed: show it again.
    sos = await Ble.sosStatus();
    if (sosOn) {
      _watchSos();
      notifyListeners();
      return;
    }
    final saved = _storage!.horde;
    if (saved != null) {
      await _start(saved.key, saved.seeds); // rejoin automatically after a restart
    }
    notifyListeners();
  }

  /// Measure what this phone can do right now (shown on the Join screen).
  Future<void> refreshCheck() async {
    final profile = DeviceProfile(deviceName);
    await profile.refresh();
    final ips = await createTransport().localIps();
    final ble = await bleAdvertiseSupport();
    check = DeviceCheck(
      battery: profile.live['battery'] as int? ?? 0,
      charging: profile.live['charging'] == true,
      ips: ips,
      ble: ble,
    );
    platformLog('info', 'device', 'BLE advertising: $ble; Wi-Fi ${ips.isEmpty ? 'none' : ips.join(', ')}');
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
    removedNotice = '';
    final JoinInfo info;
    try {
      info = parseJoinString(joinString);
    } on FormatException catch (e) {
      // Human message on screen, technical reason in the log.
      error = joinString.trim().isEmpty
          ? 'Paste a join code first. On a horde phone, tap the QR icon (Invite) and copy its code.'
          : "That isn't a valid join code (${e.message}). Copy it again from the Invite sheet.";
      notifyListeners();
      return;
    }
    _storage!.saveHorde(info.key, info.peers);
    await _start(info.key, info.peers);
  }

  void clearError() {
    if (error.isEmpty) return;
    error = '';
    notifyListeners();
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
    profile.consent.addAll(_storage!.consent); // saved choices; anything unsaved stays OFF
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
    )
      ..onLog = platformLog
      // Revoke rotated the key: remember the new one (old invites stop working).
      ..onRekey = ((k) => _storage!.saveHorde(k, seeds))
      // Removed from the horde by another member: leave and say why.
      ..onRemoved = ((by) {
        removedNotice = 'This phone was removed from the horde by $by.';
        unawaited(leave());
      })
      ..missions = await loadMissions()
      ..onFinding = (f, isNew) {
        if (!isNew) return;
        newFinding.value = f.id;
        if (f.high) takeover.value = f.id;
      };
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
    if (check != null) d.log('info', 'BLE advertising: ${check!.ble} (Beacon SOS ${check!.ble == 'yes' ? 'can broadcast' : 'would use the scan fallback'})');
    starting = false;
    await keepScreenOn(true);
    notifyListeners();
    // Real tools (camera, model). The model's measured latency replaces the
    // synthetic benchmark; phones without the model keep the synthetic one.
    await registerTools(d);
    if (!d.runner.tools.containsKey('vision.detect')) profile.runBenchmark();
  }

  /// A button on a Finding. "Guide me" (Beacon) also points this phone's Finder
  /// at that SOS and shows the Drone screen; every action is logged by the leader.
  void actOnFinding(String findingId, String action) {
    final d = drone;
    if (d == null) return;
    if (action == 'guide') {
      final sosId = d.findings[findingId]?.fields['sos_id'];
      if (sosId is String) BleView.focus.value = sosId;
      showConsole(false);
    }
    d.actOnFinding(findingId, action);
  }

  /// Gateway SMS destination (this phone only, never sent to the horde).
  String get smsNumber => _storage?.smsNumber ?? '';
  void setSmsNumber(String v) {
    _storage?.smsNumber = v;
    SmsView.number.value = v.trim(); // a running Gateway keeps its number; the next one uses this
  }

  /// Consent sheet toggle: remembered on this phone, applied to the drone at once.
  /// Turning on Bluetooth or SMS asks Android's permission right here, where the
  /// owner expects it (not later, while a task's 3 s lease is running). Denied =
  /// the toggle stays off.
  Future<void> setConsent(String key, bool on) async {
    final d = drone;
    if (d == null) return;
    if (on && key == 'bluetooth') {
      final missing = await Ble.ensurePermissions();
      if (missing.isNotEmpty) {
        d.log('consent', 'Bluetooth not lent: permission denied (${missing.join(', ')})', 'warn');
        return;
      }
    }
    if (on && key == 'sms' && !await Sms.ensurePermission()) {
      d.log('consent', 'SMS not lent: permission denied', 'warn');
      return;
    }
    if (drone != d) return; // left the horde while the dialog was open
    d.setConsent(key, on);
    _storage!.consent = Map.of(d.profile.consent);
    notifyListeners();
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
    // Seeds: this phone first, then up to 3 alive peers, so a joiner can still
    // reach the horde if this phone leaves before the joiner's first beacon.
    final seeds = [for (final ip in myIps) '$ip:${d.port}'];
    for (final p in d.peers.alive(d.now())) {
      if (seeds.length >= 4) break;
      final s = '${p.ip}:${p.port}';
      if (p.ip.isNotEmpty && p.port > 0 && !seeds.contains(s)) seeds.add(s);
    }
    return makeJoinString(d.key, seeds);
  }

  String? dashboardUrl() {
    final d = drone;
    if (d == null || myIps.isEmpty || !d.transport.canServe) return null;
    return 'http://${myIps.first}:${d.port}/';
  }
}

class DeviceCheck {
  const DeviceCheck({required this.battery, required this.charging, required this.ips, required this.ble});
  final int battery;
  final bool charging;
  final List<String> ips;
  final String ble; // see bleAdvertiseSupport()
}

/// Every missions/*.yaml bundled with the app (assets/missions is a symlink to the
/// repo's missions/ folder). A broken file is skipped, never fatal.
Future<MissionLibrary> loadMissions() async {
  final out = <Mission>[];
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  for (final path in manifest.listAssets().where((p) => p.startsWith('assets/missions/') && p.endsWith('.yaml'))) {
    try {
      out.add(Mission.parse(await rootBundle.loadString(path)));
    } catch (e) {
      platformLog('warn', 'mission', 'Skipped $path: $e');
    }
  }
  return MissionLibrary(out);
}
