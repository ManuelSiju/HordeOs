// App state: owns the Drone while this device is in a horde. The UI listens to it.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show AssetManifest, HapticFeedback, rootBundle;
import 'package:permission_handler/permission_handler.dart';
import 'package:yaml/yaml.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;

import 'core/ask.dart';
import 'core/crypto.dart';
import 'core/drone.dart';
import 'core/fall_rule.dart';
import 'core/geo.dart';
import 'core/goal_planner.dart';
import 'core/scores.dart';
import 'ui/local_reference.dart';
import 'core/missions.dart';
import 'tools/ble_view.dart';
import 'tools/presence.dart';
import 'tools/sms_view.dart';
import 'tools/tools.dart';
import 'net/transport.dart';
import 'platform/ble.dart';
import 'platform/motion.dart';
import 'platform/sms.dart';
import 'platform/compass.dart';
import 'platform/device_profile.dart';
import 'platform/hotspot.dart';
import 'platform/intent_llm.dart';
import 'platform/permissions.dart';
import 'platform/storage.dart';


/// Bundled privacy policy (symlink to docs/privacy-policy.md): Consent sheet and GET /privacy.
const privacyAsset = 'assets/privacy-policy.md';

class AppState extends ChangeNotifier {
  Storage? _storage;
  Drone? drone;
  String deviceName = '';
  String error = '';
  List<String> myIps = [];
  bool starting = false;

  /// This phone hosts the horde's own Wi-Fi (item 10); null = it uses the Wi-Fi it is on.
  HotspotResult? hosting;

  /// Shown under the Join buttons while the phone switches Wi-Fi.
  String joinNote = '';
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

  /// Horde message to show as a pop-up on whatever screen is open: (from, text).
  final ValueNotifier<(String, String)?> note = ValueNotifier(null);

  /// Latest new Finding (any priority), for a toast on the Drone screen.
  final ValueNotifier<String?> newFinding = ValueNotifier(null);

  // ------------------------------------------------------------- Beacon SOS
  /// SOS service status (SosService.kt): running, battery, mode, rescuers...
  Map<String, Object?> sos = const {'running': false};
  bool get sosOn => sos['running'] == true;
  Timer? _sosPoll;

  /// SOS button on the Join screen: no horde needed. The phone becomes a BLE
  /// beacon (foreground service, keeps going if the app is swiped away).
  /// [stillS]: seconds the phone is known to have been still already (auto-SOS).
  Future<void> startSos(String message, {int stillS = 0}) async {
    error = '';
    final missing = await Ble.ensurePermissions(sos: true);
    if (missing.isNotEmpty) {
      error = 'SOS needs Bluetooth permission (${missing.join(', ')}). Allow it in the dialog and try again.';
      notifyListeners();
      return;
    }
    if (!await Ble.sosStart(deviceName, message, stillS: stillS)) {
      error = "This phone can't run SOS (no Bluetooth service).";
      notifyListeners();
      return;
    }
    platformLog('alert', 'sos', 'SOS started: "$message"');
    // SOS stops all other HordeOS work (battery). The horde is remembered and
    // rejoined after Stop SOS.
    await Motion.watch(false); // the SOS service watches motion itself (last_moved_s)
    final d = drone;
    if (d != null) {
      drone = null;
      await d.stop(graceful: true);
      await Motion.steady(false);
      platformLog('info', 'sos', 'Left the horde for SOS; it rejoins after Stop SOS');
    }
    await Ble.brightness(0.05); // dark, dim screen: save battery
    _watchSos();
  }

  Future<void> stopSos() async {
    await Ble.sosStop();
    await Ble.brightness(-1);
    _sosPoll?.cancel();
    sos = const {'running': false};
    notifyListeners();
    final saved = _storage?.horde;
    if (drone == null && saved != null) await _start(saved.key, saved.seeds);
    await _applyFallCheck();
  }

  /// Lent before, but Android lost the permission (reinstall, "remove permissions
  /// if app is unused"): ask once now, outside any task lease. Denied = stop lending.
  Future<void> _recheckPermissions(Drone d) async {
    final c = d.profile.consent;
    if (c['bluetooth'] == true && (await Ble.missingPermissions()).isNotEmpty) {
      if ((await Ble.ensurePermissions()).isNotEmpty && drone == d) await setConsent('bluetooth', false);
    }
    if (c['sms'] == true && !await Sms.hasPermission()) {
      if (!await Sms.ensurePermission() && drone == d) await setConsent('sms', false);
    }
  }

  // ------------------------------------------------------------- horde radar
  // D23: while this phone lends location, its GPS fix and smoothed compass
  // heading go into live (beacons + heartbeats, 1 Hz) so every member's radar
  // can place it. Ints only (D2). Nothing is sent while location is not lent.
  Timer? _radarTimer;
  bool _locOn = false;
  StreamSubscription<Heading>? _hdgSub;
  final HeadingFilter _hdgFilter = HeadingFilter();
  final HeadingFilter _camFilter = HeadingFilter();
  int _camAtMs = -100000; // last upright camera reading (Stopwatch ms)
  final Stopwatch _camClock = Stopwatch()..start();

  void _watchRadar() {
    _radarTimer ??= Timer.periodic(const Duration(seconds: 1), (_) => _radarTick());
  }

  Future<void> _radarTick() async {
    final d = drone;
    if (kIsWeb) return;
    final lend = d != null && d.profile.consent['location'] == true;
    // Indoors the radar measures members by Bluetooth signal (needs Bluetooth lent too).
    final ble = lend && d.profile.consent['bluetooth'] == true;
    if (ble && !Presence.instance.running) {
      await Presence.instance.start(d);
    } else if (!ble && Presence.instance.running) {
      await Presence.instance.stop();
    }
    Presence.instance.prune();
    if (lend && !_locOn) {
      _locOn = await startLocation();
      _hdgSub ??= Compass.headings().listen((h) {
        if (h.none) return;
        _hdgFilter.add(h.deg);
        if (h.cam != null) {
          _camFilter.add(h.cam!);
          _camAtMs = _camClock.elapsedMilliseconds;
        }
      });
    } else if (!lend && (_locOn || _hdgSub != null)) {
      _locOn = false;
      await stopLocation();
      await _hdgSub?.cancel();
      _hdgSub = null;
      d?.profile.live
        ?..remove('geo')
        ..remove('hdg')
        ..remove('cam_hdg')
        ..remove('place');
      return;
    }
    if (!lend) return;
    final fix = await locationFix();
    if (drone != d) return;
    if (fix != null) {
      d.profile.live['geo'] = fix;
    } else {
      d.profile.live.remove('geo');
    }
    final h = _hdgFilter.value;
    if (h != null) d.profile.live['hdg'] = h.round() % 360;
    // Sighting location: where the back camera looks, while it stands upright and
    // lends its camera (fresh in the last 3 s), and the owner's name for the spot.
    final cam = _camFilter.value;
    if (cam != null && d.profile.consent['camera'] == true && _camClock.elapsedMilliseconds - _camAtMs < 3000) {
      d.profile.live['cam_hdg'] = cam.round() % 360;
    } else {
      d.profile.live.remove('cam_hdg');
    }
    final place = _storage?.placeLabel ?? '';
    if (place.isEmpty) {
      d.profile.live.remove('place');
    } else {
      d.profile.live['place'] = place;
    }
  }

  String get placeLabel => _storage?.placeLabel ?? '';

  /// Consent sheet: a short name for where this phone is ("North gate").
  void setPlaceLabel(String v) {
    final t = v.trim();
    _storage?.placeLabel = t.length > 24 ? t.substring(0, 24) : t;
    notifyListeners();
  }

  // ------------------------------------------------------------- stability
  // Leader score (D11) prefers a phone lying still: live.still after 60 s
  // without movement (low-rate accelerometer), false again when it moves.
  StreamSubscription<String>? _steadySub;

  void _watchSteady(Drone d) {
    d.profile.live['still'] = false;
    _steadySub ??= Motion.events.where((k) => k.startsWith('steady:')).listen((k) {
      final dd = drone;
      if (dd == null) return;
      final still = k == 'steady:still';
      if (dd.profile.live['still'] == still) return;
      dd.profile.live['still'] = still;
      unawaited(locationRate(still: still)); // GPS slower while still (battery)
      dd.log('device', still ? 'Lying still for 60 s: steadier leader candidate' : 'Moving: no longer counted as still');
    });
    Motion.steady(true);
  }

  // ------------------------------------------------------------- attended
  // Leader score (D16) prefers a phone with a person behind it: live.attended =
  // touched in the last [attendedForS] s and the app is on screen.
  static const int attendedForS = 600;
  final Stopwatch _sinceTouch = Stopwatch();
  bool _onScreen = true;
  Timer? _attendTimer;

  /// Any touch on any screen (main.dart).
  /// Test hooks for tools/devmesh.py `torture` (demo build, localhost only; see
  /// ServerHandlers.dev). `leave` = graceful leave, back after `down` s with the
  /// saved horde; `drain` toggles the simulated fast drain (same as long-pressing
  /// the battery); `mission` starts (`id`) or stops (`id` empty) a mission.
  Future<Map<String, Object?>> _dev(String cmd, Map<String, String> args) async {
    final d = drone;
    if (d == null) return {'ok': false, 'why': 'no drone'};
    switch (cmd) {
      case 'status':
        return d.devStatus();
      case 'leave':
        final down = int.tryParse(args['down'] ?? '') ?? 6;
        unawaited(() async {
          await Future<void>.delayed(const Duration(milliseconds: 300)); // let this reply go out
          if (drone != d) return;
          platformLog('info', 'dev', 'test: graceful leave, back in $down s');
          drone = null;
          notifyListeners();
          await d.stop(graceful: true);
          await Future<void>.delayed(Duration(seconds: down));
          final h = _storage!.horde;
          if (h != null && drone == null) await _start(h.key, h.seeds);
        }());
        return {'ok': true};
      case 'drain':
        return {'ok': true, 'simulating': d.toggleSimulatedDrain()};
      case 'mission':
        final id = args['id'] ?? '';
        // A body is the mission's photo input (base64 JPEG), for Seek calibration.
        final photo = args['body'];
        id.isEmpty ? d.stopMission() : d.startMission(id, {'photo': ?photo});
        return {'ok': true};
      case 'touch':
        touched();
        return {'ok': true};
      case 'goal':
        // Goal chat check: `text` -> the same path as the goal bar (this phone's AI,
        // another phone's AI, or the rules) + who understood it and the timing.
        final sw = Stopwatch()..start();
        final (intent, note) = await goalIntent(args['text'] ?? '');
        final p = planGoal(args['text'] ?? '', d.missions, d.planDevices(), intent: intent);
        return {
          'by': intent.by, 'note': note, 'ai_here': IntentLlm.instance.goalReady,
          'ok': true, 'status': p.statusWord, 'mission': p.mission?.id, 'source': intent.source,
          'outside': intent.outsideContact, 'ms': sw.elapsedMilliseconds, 'llm': llmStatus,
          'missing': p.missing, 'steps': [for (final s in p.steps) '${s.role}: ${s.devices.join(', ')}'],
        };
      case 'radar':
        // Radar check: smoothed Bluetooth signal (dBm) per member this phone hears.
        return {'ok': true, 'rssi': {for (final e in Presence.instance.rssi.entries) d.display(e.key): e.value}};
      case 'invite':
        // tools/web_check.py: open the web Console in a laptop browser the way the
        // iPhone does (invite link). Localhost + demo build only, like every hook.
        return {'ok': true, 'link': inviteLink()};
      case 'person':
        // Sweep calibration: best person confidence % per frame on this Brain; `clear=1` resets.
        return {'ok': true, 'confs': personCalibration(clear: args['clear'] == '1')};
      case 'face':
        // Seek calibration: best similarity % per checked frame; `clear=1` resets.
        return {'ok': true, 'sims': faceCalibration(clear: args['clear'] == '1')};
    }
    return {'ok': false, 'why': 'unknown command $cmd'};
  }

  void touched() {
    _sinceTouch
      ..reset()
      ..start();
    _updateAttended();
  }

  void _watchAttended() {
    if (_attendTimer == null) WidgetsBinding.instance.addObserver(_Lifecycle(this));
    _attendTimer ??= Timer.periodic(const Duration(seconds: 5), (_) => _updateAttended());
  }

  void _updateAttended() {
    final d = drone;
    if (d == null || d.profile.platform == 'web') return; // browsers never lead anyway
    final now = _onScreen && _sinceTouch.isRunning && _sinceTouch.elapsed.inSeconds < attendedForS;
    if (d.profile.live['attended'] == now) return;
    // Reported only (no longer scored: D22 prefers a phone nobody is holding).
    d.profile.live['attended'] = now;
  }

  // ------------------------------------------------------------ Fall check
  // The owner's choice (default off). A fall, or no movement for [stillAfterS],
  // shows "Are you OK?" for [okSeconds]; no answer -> SOS starts by itself.
  // Works while the app is open (Android stops sensors for background apps).
  static const int okSeconds = 30;
  static const int stillAfterS = 300;

  bool get fallCheck => _storage?.fallCheck ?? false;
  StreamSubscription<String>? _motionSub;
  Timer? _okTimer;

  /// Non-empty while "Are you OK?" is showing: why we ask.
  String okReason = '';
  int okLeft = 0;
  bool _okStill = false;

  Future<void> setFallCheck(bool on) async {
    _storage?.fallCheck = on;
    platformLog('info', 'safety', 'Fall check ${on ? 'on' : 'off'}');
    await _applyFallCheck();
    notifyListeners();
  }

  Future<void> _applyFallCheck() async {
    final on = fallCheck && !sosOn;
    if (on) {
      _motionSub ??= Motion.events.listen(_onMotion);
    } else {
      await _motionSub?.cancel();
      _motionSub = null;
    }
    await Motion.watch(on, stillS: stillAfterS);
  }

  void _onMotion(String kind) {
    if (sosOn || okReason.isNotEmpty) return;
    _okStill = kind == 'still';
    if (kind != 'fall' && kind != 'still') return;
    final d = drone;
    final charging = (d?.profile.live['charging'] ?? check?.charging) == true;
    final working = d != null && d.runner.running.isNotEmpty;
    final why = okPromptReason(kind, charging: charging, working: working, stillAfterS: stillAfterS);
    if (why != null) {
      _askOk(why);
    } else {
      platformLog('info', 'safety', '${kind == 'fall' ? 'Drop-like movement' : 'No movement for ${stillAfterS ~/ 60} min'}, '
          'but ${charging ? 'charging' : 'working for the horde'}: not asking');
    }
  }

  void _askOk(String reason) {
    okReason = reason;
    okLeft = okSeconds;
    platformLog('warn', 'safety', '$reason: asking "Are you OK?" ($okSeconds s, then SOS)');
    Motion.wake();
    HapticFeedback.vibrate();
    _okTimer?.cancel();
    _okTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      okLeft--;
      if (okLeft % 2 == 0) HapticFeedback.vibrate();
      if (okLeft <= 0) {
        final why = okReason;
        _endOk();
        platformLog('alert', 'safety', 'No answer for $okSeconds s: starting SOS');
        final stillS = (_okStill ? stillAfterS : 0) + okSeconds; // known still time (a fall: since the prompt)
        unawaited(startSos('Auto SOS: ${why.toLowerCase()}, no answer for $okSeconds s', stillS: stillS));
      }
      notifyListeners();
    });
    notifyListeners();
  }

  void imOk() {
    platformLog('info', 'safety', '"I\'m OK" after: $okReason');
    _endOk();
    notifyListeners();
  }

  void sosNow() {
    final why = okReason;
    _endOk();
    notifyListeners();
    unawaited(startSos('SOS: ${why.toLowerCase()}'));
  }

  void _endOk() {
    _okTimer?.cancel();
    okReason = '';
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
    await _loadScoring();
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
    final setup = await takeProvision();
    if (setup != null && setup['join'] is String) {
      // `make demo-reset` (USB, demo build): fresh state, this name, this consent preset.
      final consent = setup['consent'];
      _storage!.consent = {
        if (consent is Map)
          for (final e in consent.entries)
            if (e.value == true) '${e.key}': true,
      };
      _storage!.demoProfile = setup['profile'] == 'demo';
      _storage!.pinLeader = setup['pin_leader'] == true;
      await join(setup['join'] as String, '${setup['name'] ?? deviceName}');
      drone?.log('info', 'Set up by make demo-reset (USB): lends ${_storage!.consent.keys.join(', ')}');
      if (_storage!.demoProfile) {
        drone?.log('election', 'Filming profile: no voluntary leader moves'
            '${_storage!.pinLeader ? '; leader pinned to this phone' : ''}');
      }
      await _applyFallCheck();
      notifyListeners();
      return;
    }
    if (setup != null && setup['name'] is String) {
      // demo-reset's SOS phone: only a name, stays on the Join screen (SOS button).
      _setName(setup['name'] as String);
      notifyListeners();
      return;
    }
    final saved = _storage!.horde;
    final fromLink = joinFromAddress();
    if (fromLink.isNotEmpty) {
      await join(fromLink, deviceName); // opened from the invite QR (iPhone Camera -> Safari)
    } else if (saved != null) {
      // The hotspot died with the app: open it again (new name and password; members
      // rejoin with a fresh invite, a stated limit).
      if (_storage!.hostWifi) await _startHotspot();
      await _start(saved.key, saved.seeds); // rejoin automatically after a restart
    }
    await _applyFallCheck();
    notifyListeners();
  }

  /// config/scoring.yaml (D22), bundled. Built-in defaults equal the file, so a
  /// failure here still scores like every other drone.
  Future<void> _loadScoring() async {
    try {
      scoring = ScoringConfig.fromMaps(loadYaml(await rootBundle.loadString('assets/config/scoring.yaml')) as Map);
    } catch (e) {
      platformLog('warn', 'scoring', 'config/scoring.yaml not used ($e): built-in defaults');
    }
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

  /// Host the horde Wi-Fi by default only on a charging phone with room to lead
  /// (hosting costs battery; the host should be the phone that stays put).
  bool get suggestHostWifi => isAndroid && (check?.charging ?? false);

  Future<bool> _startHotspot() async {
    // Android 13+: Nearby Wi-Fi devices; older: location (LocalOnlyHotspot needs it).
    await [Permission.nearbyWifiDevices, Permission.locationWhenInUse].request();
    final r = await Hotspot.start();
    if (!r.ok) {
      hosting = null;
      error = "Couldn't host Wi-Fi on this phone (${r.why}). The horde uses the Wi-Fi this phone is on; "
          'a laptop or phone hotspot works too.';
      platformLog('warn', 'wifi', 'LocalOnlyHotspot failed: ${r.why}');
      return false;
    }
    hosting = r;
    _storage!.hostWifi = true;
    platformLog('info', 'wifi', 'Hosting horde Wi-Fi ${r.ssid} at ${r.ips.join(', ')}');
    return true;
  }

  Future<void> create(String name, {bool hostWifi = false}) async {
    _setName(name);
    error = '';
    if (hostWifi) await _startHotspot();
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
    final ssid = info.wifiSsid;
    if (ssid != null && !kIsWeb && await Hotspot.currentSsid() != ssid) {
      // The horde hosts its own Wi-Fi: join it first (Android 10+ asks once).
      joinNote = 'Joining the horde Wi-Fi "$ssid"…';
      starting = true;
      notifyListeners();
      final (ok, why) = await Hotspot.join(ssid, info.wifiPass ?? '');
      if (ok) await _waitForSubnet(info.peers);
      joinNote = '';
      starting = false;
      if (!ok) {
        error = 'Could not join the horde Wi-Fi "$ssid" ($why). Join it in Settings '
            '(password ${info.wifiPass}), then scan again.';
        notifyListeners();
        return;
      }
    }
    _storage!.saveHorde(info.key, info.peers);
    await _start(info.key, info.peers);
  }

  /// After switching Wi-Fi: wait (<= 20 s) until this phone has an address in
  /// the same /24 as the first seed, so the first beacons reach the horde.
  Future<void> _waitForSubnet(List<String> seeds) async {
    final want = seeds.isEmpty ? null : seeds.first.split(':').first.split('.').take(3).join('.');
    final t = Stopwatch()..start();
    while (t.elapsed < const Duration(seconds: 20)) {
      final ips = await createTransport().localIps();
      if (want == null ? ips.isNotEmpty : ips.any((ip) => ip.startsWith('$want.'))) return;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    platformLog('warn', 'wifi', 'No address on the horde Wi-Fi after 20 s; trying anyway');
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
    if (_storage!.pinLeader) profile.live['pinned'] = true; // filming profile (D20)
    final transport = createTransport();
    final d = Drone(
      key: key,
      id: id,
      profile: profile,
      transport: transport,
      bootCount: boot,
      seeds: seeds,
      dashboardHtml: () => rootBundle.loadString('assets/dashboard/index.html'),
      privacy: () => rootBundle.loadString(privacyAsset),
      webApp: webAppFile,
      onChange: () {
        LocalReference.missionIs(drone?.mission?['id'] as String?);
        notifyListeners();
      },
      onNewId: _storage!.saveId,
    )
      // Predictive handoff threshold (s): `flutter build ... --dart-define=HANDOFF_S=180`.
      ..handoffBeforeS = const int.fromEnvironment('HANDOFF_S', defaultValue: 120)
      ..noPreempt = _storage!.demoProfile
      ..onWifiRecover = cycleWifi
      ..onLog = platformLog
      // Revoke rotated the key: remember the new one (old invites stop working).
      ..onRekey = ((k) => _storage!.saveHorde(k, seeds))
      // Removed from the horde by another member: leave and say why.
      ..onRemoved = ((by) {
        removedNotice = 'This phone was removed from the horde by $by.';
        unawaited(leave());
      })
      ..missions = await loadMissions()
      // Remote AI goal understanding (D25): our model reads goals for phones without one.
      ..aiGoal = _aiGoalHere
      ..onNote = ((from, text) {
        note.value = (from, text);
        HapticFeedback.vibrate();
      })
      ..onFinding = (f, isNew) {
        if (!isNew) return;
        newFinding.value = f.id;
        if (f.high) takeover.value = f.id;
      };
    if ((await Sms.info()).direct) d.onDev = _dev; // demo build only (Sms.info().direct = demo flavor)
    try {
      multicastOk = await acquireMulticastLock();
      await d.start();
    } catch (e) {
      error = 'Could not start HordeOS on this phone: $e';
      starting = false;
      notifyListeners();
      return;
    }
    drone = d;
    // Goal AI (D25): load the model if this phone has the file, then offer ai.goal.
    unawaited(IntentLlm.instance.start(d.missions).then((_) => _syncAi(d)));
    if (kIsWeb) console = true; // a browser is the Commander's screen: Console first
    _watchSteady(d);
    d.profile.live['attended'] = false;
    _watchAttended();
    _updateAttended();
    _watchRadar();
    unawaited(_recheckPermissions(d));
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
  /// Goal AI state on this phone, for the dev hook and the log.
  String get llmStatus => IntentLlm.instance.status;

  /// Offer ai.goal once the model passed its speed check (D25).
  void _syncAi(Drone d) {
    final ll = IntentLlm.instance;
    if (ll.goalReady) {
      d.extraTools.add(aiGoalTool);
      d.log('mission', 'AI model ready on this phone: understands goals for the horde (test goal ${ll.checkMs} ms)');
    } else {
      d.extraTools.remove(aiGoalTool);
      if (ll.available) d.log('mission', 'AI model not offered: ${ll.status}', 'warn');
    }
    notifyListeners();
  }

  /// This phone's model reading a goal for another phone: {mission, outside}.
  Future<Map<String, Object?>?> _aiGoalHere(String goal) async {
    final d = drone;
    if (d == null || !IntentLlm.instance.goalReady) return null;
    final it = await IntentLlm.instance.parse(goal, d.missions);
    return it == null ? null : {'mission': it.mission ?? 'none', 'outside': it.outsideContact};
  }

  /// Goal bar (D25): this phone's model if it offers ai.goal, else the best AI
  /// phone in the horde, else the built-in rules. [status] gets "Understanding your
  /// goal on [phone]…" while it waits. Returns the intent and, when the rules had
  /// to plan, the one line that says so.
  Future<(Intent, String)> goalIntent(String text, {void Function(String status)? status}) async {
    final d = drone!;
    final lib = d.missions;
    final rules = parseIntent(text, lib);
    if (!aiGoalOn) return (rules, '');
    if (IntentLlm.instance.goalReady) {
      status?.call('Understanding your goal on this phone…');
      final it = await IntentLlm.instance.parse(text, lib);
      if (it != null) return (_aiIntent(it.mission, it.outsideContact, d.name, rules), '');
      return (rules, aiFailText);
    }
    status?.call('Understanding your goal…');
    final r = await d.aiGoalHorde(text, routed: (name, why) => status?.call('Understanding your goal on $name…'));
    if (r.ok) return (_aiIntent(r.mission == 'none' ? null : r.mission, r.outside, r.by, rules), '');
    return (rules, r.error == 'none' ? aiNoneText : aiFailText);
  }

  Intent _aiIntent(String? mission, bool outside, String by, Intent rules) {
    final m = mission == null ? null : drone!.missions[mission];
    if (mission != null && (m == null || m.hidden)) return rules; // not offered: not trusted
    drone!.log('mission', 'Goal understood by the AI model on $by: ${m?.title ?? 'no mission'}'
        '${outside ? ', wants outside contact' : ''} (rules said ${rules.mission ?? 'none'})');
    return Intent(mission: m?.id, outsideContact: outside, source: 'llm', by: by);
  }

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
    if (on && key == 'location') {
      final r = await requestQueued([Permission.locationWhenInUse]);
      if (r.values.any((x) => !x.isGranted)) {
        d.log('consent', 'Location not lent: permission denied', 'warn');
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
    await Motion.steady(false);
    _storage!.forgetHorde();
    if (hosting != null) {
      await Hotspot.stop();
      hosting = null;
    }
    await releaseMulticastLock();
    await keepScreenOn(false);
    notifyListeners();
  }

  String joinString() {
    final d = drone;
    if (d == null) return '';
    // Seeds: this phone first, then up to 3 alive peers, so a joiner can still
    // reach the horde if this phone leaves before the joiner's first beacon.
    final h = hosting;
    // Hosting: the hotspot address first, it is the one joiners can reach.
    final seeds = [
      for (final ip in [...?h?.ips, ...myIps.where((ip) => !(h?.ips.contains(ip) ?? false))]) '$ip:${d.port}'
    ];
    for (final p in d.peers.alive(d.now())) {
      if (seeds.length >= 4) break;
      final s = '${p.ip}:${p.port}';
      if (p.ip.isNotEmpty && p.port > 0 && !seeds.contains(s)) seeds.add(s);
    }
    return makeJoinString(d.key, seeds, wifiSsid: h?.ssid, wifiPass: h?.pass);
  }

  String? dashboardUrl() {
    final d = drone;
    if (d == null || myIps.isEmpty || !d.transport.canServe) return null;
    final ip = (hosting?.ips.isNotEmpty ?? false) ? hosting!.ips.first : myIps.first;
    return 'http://$ip:${d.port}/';
  }

  /// What the invite QR holds: the web app on this phone with the join code in the
  /// URL fragment (#...). An iPhone's Camera app opens it in Safari and the web
  /// app joins; HordeOS's own scanner reads the join code out of it. The fragment
  /// is never sent to a server.
  String inviteLink() {
    final url = dashboardUrl();
    final join = joinString();
    return url == null ? join : '${url}app/#$join';
  }

  /// Web: a join code in the address (#hordeos://join?...) from the invite QR.
  static String joinFromAddress() {
    if (!kIsWeb) return '';
    final f = Uri.base.fragment;
    return f.contains('hordeos') ? f : ''; // parseJoinString finds and decodes the code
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
      final m = Mission.parse(await rootBundle.loadString(path));
      if (!m.hidden) out.add(m);
    } catch (e) {
      platformLog('warn', 'mission', 'Skipped $path: $e');
    }
  }
  return MissionLibrary(out);
}

/// App on screen or not (attended, D16).
class _Lifecycle with WidgetsBindingObserver {
  _Lifecycle(this.app);
  final AppState app;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    app._onScreen = state == AppLifecycleState.resumed;
    app._updateAttended();
  }
}
