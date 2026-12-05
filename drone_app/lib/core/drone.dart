// The drone: discovery, election, leader link and state.
// Port of drone_py/hordeos_drone/drone.py; keep the two in step.
//
// Timers:
//   beacon  1 Hz  signed UDP beacon with our manifest, term and leader
//   tick    4 Hz  liveness + election decisions (pure rules in election.dart)
//   link    1 Hz  follower: keep a WebSocket to the leader, send heartbeats
//   state   1 Hz  leader: broadcast the full mesh state to connected drones
//
// Clock: a Stopwatch (monotonic, this device only). Never the wall clock.

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show md5;

import '../net/transport.dart';
import 'ask.dart';
import 'crypto.dart';
import 'drain.dart';
import 'election.dart';
import 'envelope.dart';
import 'events.dart';
import 'geo.dart';
import 'findings.dart';
import 'notes.dart';
import 'missions.dart';
import 'peers.dart';
import 'preflight.dart';
import 'profile.dart';
import 'rekey.dart';
import 'replay.dart';
import 'report.dart';
import 'runner.dart';
import 'scheduler.dart';
import 'secrets.dart';
import 'sos.dart';
import 'tasks.dart';

String newUuid() {
  // Random v4 UUID (no package needed).
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class Drone {
  Drone({
    required this.key,
    required this.id,
    required this.profile,
    required this.transport,
    this.port = controlPort,
    this.bootCount = 0,
    List<String> seeds = const [],
    required this.dashboardHtml,
    this.privacy,
    this.webApp,
    this.onChange,
    this.onNewId,
    void Function(HordeEvent)? onEvent,
  })  : mesh = meshId(key),
        seeds = List.of(seeds),
        events = EventLog(onEvent: onEvent);

  /// The shared mesh key and its public id. They change when a drone is
  /// removed (revoke rotates the key, see rekey.dart).
  List<int> key;
  String mesh;

  /// X25519 key pair for revoke key rotation; public half in the manifest (`kx`).
  KeyExchange? kx;

  /// Other keys accepted for a short time around a key change: the old key
  /// (messages still in flight) and, on the leader, the new one before it
  /// switches. (key, mesh id, until).
  final List<(List<int>, String, double)> _altKeys = [];
  final Set<String> revoked = {}; // drones removed from the horde (by id)
  bool _rekeying = false;

  /// Persist a new mesh key after a revoke.
  void Function(List<int> newKey)? onRekey;

  /// Android <= 9 (the Oppo): turn Wi-Fi off and on to recover a dead link to a
  /// leader whose beacons still arrive (see [linkTrouble]). Returns false where the
  /// OS forbids it (Android 10+): the banner then asks the owner to do it.
  Future<bool> Function()? onWifiRecover;

  /// This drone was removed from the horde (by whom). The app leaves.
  void Function(String by)? onRemoved;
  String id;
  final Profile profile;
  final Transport transport;
  final int port;
  final int bootCount;
  final List<String> seeds;
  final Future<String> Function() dashboardHtml;
  final Future<String> Function()? privacy; // GET /privacy
  final Future<Uint8List?> Function(String path)? webApp; // Flutter web build at /app/
  final void Function()? onChange; // UI refresh hook

  /// Mirrors every event to the platform log (Android tag "HordeOS", see `make logs`).
  void Function(String level, String kind, String text)? onLog;

  /// Test hooks (`POST /api/dev/<cmd>`, localhost only, demo build): set by AppState.
  Future<Map<String, Object?>> Function(String cmd, Map<String, String> args)? onDev;
  final void Function(String newId)? onNewId; // persist a regenerated UUID
  final EventLog events;

  int _n = 0;
  final Stopwatch _clock = Stopwatch()..start();
  double now() => _clock.elapsedMicroseconds / 1e6;

  int term = 0;
  String leader = '';
  double leaderHeard = 0;
  final PeerTable peers = PeerTable();
  final ReplayGuard replay = ReplayGuard();
  final Map<String, int> rejected = {};
  final Map<String, double> _lastRejectLog = {};
  int? lastFailoverMs;

  /// Leader-measured: last time a task moved off a lost drone, from when that
  /// drone was last heard to the first result (or ack) from the new holder.
  int? lastMigrationMs;
  String lastMigration = '';

  /// Predictive handoff (drain.dart): this drone predicts its own time to empty
  /// and to throttle; below [handoffBeforeS] it hands its work over while it
  /// still works (`live.draining`), instead of failing first.
  final DrainPredictor drain = DrainPredictor();
  int handoffBeforeS = 120;

  /// Filming profile (D20, `make demo-reset`): never take over from a healthy
  /// leader just because this drone scores better. Leadership still moves when
  /// the leader dies, leaves or hands off (predictive drain).
  bool noPreempt = false;

  /// Last predictive handoff as measured by the leader ("A73 predicted empty in
  /// ~2 min → Brain moved to J7 Max · 0 s downtime"). [handoffN] bumps on each
  /// one so every screen can toast it; followers get both from `state`.
  String lastHandoff = '';
  int handoffN = 0;

  /// Drones that said goodbye (`leave`) or were removed: (when, why). Cleared
  /// when they are heard again.
  final Map<String, (double, String)> _leftAt = {};
  double? _leaderLeftAt;

  double? electionSince = 0; // starts "in election" at boot
  bool _booting = true;
  final Set<String> skipped = {};
  (String, double)? waitingOn;
  (String, double)? lostLeader; // (id, last heard) of a leader we lost
  double? preemptSince;
  double lastBeaconRx = 0;
  final Map<String, double> _recentDgrams = {}; // hash -> when, see onDatagram

  final Map<String, WsConn> sessions = {}; // leader side: drone id -> connection
  WsConn? link; // follower side: connection to the leader
  (String, String, int)? _linkTarget;
  bool _connecting = false;
  int _linkFails = 0; // failed connects to the leader in a row
  String? _failTarget;

  /// Non-empty while this follower hears the leader but cannot connect to it
  /// (shown on the Drone screen: the usual cause is Wi-Fi client isolation).
  String linkTrouble = '';
  String _redirect = ''; // "ip:port" a non-leader told us (browser drones have no beacons)
  Map<String, Object?>? stateCache;
  int stateVersion = 0;

  // Missions and tasks (M2). The leader owns [table]; followers hold the copy from
  // the last `state`, so a new leader resumes from it.
  MissionLibrary missions = MissionLibrary(const []);
  final TaskTable table = TaskTable();
  Map<String, Object?>? mission; // {id, inputs, by} of the active mission, or null
  late final TaskRunner runner = TaskRunner(
    onAck: (t) => _toLeader('task.ack', {'id': t.id, 'attempt': t.attempt}),
    onResult: (t, r) => _toLeader('task.result', {'id': t.id, 'attempt': t.attempt, 'result': r}),
    onFail: (t, why) => _toLeader('task.fail', {'id': t.id, 'attempt': t.attempt, 'reason': why}),
    log: (text, level) => log('task', text, level),
  );
  int staleResults = 0; // results from an old attempt, discarded
  final FindingBook findings = FindingBook();
  final SosFusion sos = SosFusion(); // leader: Beacon readings -> one Finding per SOS
  final MissionSecrets secrets = MissionSecrets(); // Seek photo / face code: never in state (secrets.dart)
  double? _missionEnd; // leader-local monotonic deadline (expires_after_min), no wall clock

  /// The mission as shared in `state` and /view: public inputs + time left.
  Map<String, Object?>? get _missionShared => mission == null
      ? null
      : {
          ...mission!,
          if (_missionEnd != null) 'expires_in_s': max(0, (_missionEnd! - now()).round()),
        };

  /// Drones on low battery (DEVELOPMENT_NOTES.md section 6): Relay = no tool work, they only
  /// keep the horde connected. Decided by the leader with hysteresis (in below
  /// [relayIn] %, out at [relayOut] % or when charging) and shared in `state`.
  final Set<String> relays = {};
  static const int relayIn = 25, relayOut = 30, heartbeatOnly = 10;

  /// UI hook: a new Finding (or a new snapshot for one) arrived on this drone.
  void Function(Finding f, bool isNew)? onFinding;

  /// A message to the whole horde arrived (not one this phone sent): name, text.
  void Function(String from, String text)? onNote;

  /// Horde messages (Console "Message"), see notes.dart.
  final NoteBoard notes = NoteBoard();
  int _noteN = 0;

  /// Remote AI goal understanding (D25). [aiGoal] runs this phone's model on a
  /// goal and returns {mission, outside}, or null; set by the app (the core loads
  /// no models). [extraTools] holds 'ai.goal' while the model passed its check.
  Future<Map<String, Object?>?> Function(String goal)? aiGoal;
  final Set<String> extraTools = {};
  final Map<String, ({Completer<AiGoalReply> done, void Function(String name, String why)? routed})> _asks = {};
  final Map<String, _AiJob> _aiJobs = {}; // leader: goals being understood
  int _askN = 0;
  static const noteMaxChars = NoteBoard.maxChars;

  bool running = false;
  final List<Timer> _timers = [];
  int _beaconCount = 0;

  // ------------------------------------------------------------------ basics
  String get name => profile.name;
  int uptimeS() => now().floor();
  bool get isLeader => leader == id;

  int nextSeq() {
    _n++;
    return bootCount * 4294967296 + _n; // multiplication, not <<, see DEVELOPMENT_NOTES.md D6
  }

  String seal(String type, Map<String, Object?> body) =>
      sealEnvelope(key, mesh, id, nextSeq(), type, term, body);

  Map<String, Object?> manifest() {
    profile.tools = {...runner.tools.keys, ...extraTools}.toList()..sort();
    final m = profile.manifest(id);
    final x = kx;
    if (x != null) m['kx'] = x.publicB64;
    return m;
  }

  /// Tools a drone offers (ours from the runner, peers from their manifests).
  List<String> toolsOf(String droneId) => droneId == id
      ? runner.tools.keys.toList()
      : [for (final t in (peers[droneId]?.manifest['tools'] as List? ?? const [])) '$t'];

  Mission? get activeMission => mission == null ? null : missions['${mission!['id']}'];

  Candidate me() => Candidate(
        id: id,
        name: name,
        platform: profile.platform,
        leaderEligible: profile.leaderEligible,
        live: Map<String, Object?>.from(profile.live),
        uptimeS: uptimeS(),
      );

  Candidate? candidate(String droneId) {
    if (droneId.isEmpty) return null;
    if (droneId == id) return me();
    return peers[droneId]?.candidate();
  }

  String display(String droneId) {
    if (droneId == id) return '$name (me)';
    return peers[droneId]?.name ?? (droneId.length > 8 ? droneId.substring(0, 8) : droneId);
  }

  /// Name without " (me)": for text the leader shares with every viewer (Finding fields).
  String plainName(String droneId) => droneId == id ? name : display(droneId);

  void log(String kind, String text, [String level = 'info']) {
    events.add(kind, text, level: level, drone: id);
    onLog?.call(level, kind, text);
    onChange?.call();
  }

  // --------------------------------------------------------------- lifecycle
  Future<void> start() async {
    kx ??= await KeyExchange.create(); // before the first beacon: it goes in the manifest
    running = true;
    if (transport.canServe) {
      await transport.startServer(
        port,
        ServerHandlers(
          onControl: _onControlConn,
          onData: _onDataConn,
          view: view,
          state: apiState,
          dashboardHtml: dashboardHtml,
          privacy: privacy,
          webApp: webApp,
          dev: onDev,
          report: (fmt) {
            final r = report.last;
            return r == null ? null : (fmt == 'csv' ? reportCsv(r) : reportText(r));
          },
        ),
      );
      await transport.startUdp(onDatagram);
    }
    _timers
      ..add(Timer.periodic(const Duration(seconds: 1), (_) => _beacon()))
      ..add(Timer.periodic(const Duration(milliseconds: 250), (_) => _safeTick()))
      ..add(Timer.periodic(const Duration(seconds: 1), (_) => _linkStep()))
      ..add(Timer.periodic(const Duration(seconds: 1), (_) => _stateStep()))
      ..add(Timer.periodic(const Duration(seconds: 1), (_) => _reportStep()));
    log('info', 'Drone $name up on port $port, mesh $mesh');
    _beacon();
  }

  /// graceful = say goodbye first; false simulates a crash.
  Future<void> stop({bool graceful = true}) async {
    final wasRunning = running;
    running = false;
    // Timers first: a beacon or state sent after the goodbye made peers think the
    // leader was still alive, and failover waited the full 3 s timeout (seen once in
    // the phone torture test: graceful leave 3436 ms instead of ~250 ms).
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    if (graceful && wasRunning) {
      _sayGoodbye('user left');
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    await runner.stopAll();
    for (final s in sessions.values) {
      await s.close();
    }
    sessions.clear();
    await link?.close();
    link = null;
    await transport.stop();
  }

  /// Send `leave` everywhere (UDP + every WebSocket): the graceful-leave path.
  void _sayGoodbye(String reason) {
    final raw = seal('leave', {'reason': reason});
    transport.sendDatagram(_bytes(raw), _unicastTargets());
    link?.send(raw);
    for (final s in sessions.values) {
      s.send(raw);
    }
  }

  static Uint8List _bytes(String s) => Uint8List.fromList(ascii.encode(s));

  // --------------------------------------------------------------- receiving
  /// Verify a message. Returns the envelope or null (and counts the drop).
  Map<String, dynamic>? open(String raw, String ip, String channel) {
    try {
      final env = _openAnyKey(raw);
      if (env['from'] == id) {
        _onOwnId(env, ip);
        return null;
      }
      checkFresh(env, replay: replay, currentTerm: term);
      return env;
    } on Drop catch (d) {
      if (d.reason == 'mesh') {
        _otherHorde(raw, ip); // not ours, not an attack: no Blocked count
      } else {
        _reject(d, ip, channel);
      }
      return null;
    }
  }

  /// Verify with the current key; around a key change also with the old (or,
  /// on the leader, the next) key for a short grace period.
  Map<String, dynamic> _openAnyKey(String raw) {
    try {
      return openEnvelope(key, mesh, raw);
    } on Drop catch (d) {
      if (d.reason != 'sig' && d.reason != 'mesh') rethrow;
      final t = now();
      _altKeys.removeWhere((k) => t > k.$3);
      for (final (k, m, _) in _altKeys) {
        try {
          final env = openEnvelope(k, m, raw);
          if (revoked.contains(env['from'])) throw Drop('revoked', 'old key, removed drone');
          return env;
        } on Drop catch (e) {
          if (e.reason == 'revoked') rethrow;
        }
      }
      // Our own horde's key before a rotation: a removed drone or an old invite.
      if (d.reason == 'mesh' && retiredMeshes.contains(wireMesh(raw))) throw Drop('oldkey', d.detail);
      rethrow;
    }
  }

  /// Mesh ids of our own horde before key rotations: still a security drop.
  final Set<String> retiredMeshes = {};

  /// Other hordes on the same Wi-Fi (mesh id -> last heard, monotonic s). Not an
  /// attack: their messages are dropped silently, before any HMAC (DEVELOPMENT_NOTES.md D14).
  final Map<String, double> _otherHordes = {};

  /// How many other hordes were heard in the last 30 s.
  int get otherHordes {
    final t = now();
    _otherHordes.removeWhere((_, at) => t - at > 30);
    return _otherHordes.length;
  }

  void _otherHorde(String raw, String ip) {
    final m = wireMesh(raw) ?? '?';
    final isNew = !_otherHordes.containsKey(m);
    _otherHordes[m] = now();
    if (isNew) {
      log('peer', 'Another horde nearby (HORDE-${m.length >= 4 ? m.substring(0, 4).toUpperCase() : m}, $ip): '
          'ignoring its messages');
      onChange?.call();
    }
  }

  void _reject(Drop d, String ip, String channel) {
    rejected[d.reason] = (rejected[d.reason] ?? 0) + 1;
    // Count every drop, log at most one line per reason per second (floods).
    final t = now();
    if (t - (_lastRejectLog[d.reason] ?? -10) >= 1) {
      _lastRejectLog[d.reason] = t;
      log('security', 'Rejected $channel message from $ip: $d', 'warn');
    }
  }

  void _onOwnId(Map<String, dynamic> env, String ip) {
    // Someone else uses our UUID. The newer process (lower uptime) picks a new one.
    if (env['type'] != 'beacon') return;
    final theirs = (env['body'] as Map)['uptime_s'];
    if (theirs is int && uptimeS() <= theirs) {
      final old = id;
      id = newUuid();
      log('security', 'Duplicate drone id ${old.substring(0, 8)} seen from $ip; switched to ${id.substring(0, 8)}',
          'warn');
      onNewId?.call(id);
    }
  }

  /// The same signed bytes can legitimately arrive more than once: one beacon goes to
  /// several broadcast addresses plus unicast (D10), and `leave` goes out on UDP and
  /// WebSocket. Byte-identical copies within 2 s, on any channel, are dropped silently
  /// (not a replay attack; older replays still reach the replay check and are counted).
  bool _isRecentCopy(List<int> data) {
    final t = now();
    final digest = md5.convert(data).toString();
    if (t - (_recentDgrams[digest] ?? -10) < 2) return true;
    _recentDgrams[digest] = t;
    if (_recentDgrams.length > 512) _recentDgrams.removeWhere((_, when) => t - when >= 2);
    return false;
  }

  final Map<String, int> _goodbyeSeq = {}; // sender -> seq of its last `leave`

  /// A message the sender sent before its goodbye but that arrived after it (UDP
  /// broadcast and unicast copies reorder; the replay window accepts them). It
  /// would make a leader that just left look alive again, and failover would wait
  /// the full 3 s timeout (phone torture test: 3.5 s instead of ~0.25 s).
  bool _beforeGoodbye(Map<String, dynamic> env) {
    final from = env['from'] as String;
    final seq = (env['seq'] as num).toInt();
    if (env['type'] == 'leave') {
      _goodbyeSeq[from] = seq;
      return false;
    }
    final g = _goodbyeSeq[from];
    return g != null && seq < g;
  }

  void onDatagram(Uint8List data, String ip) {
    if (!running) return;
    if (_isRecentCopy(data)) return;
    final String raw;
    try {
      raw = utf8.decode(data);
    } on FormatException {
      _reject(Drop('format', 'not UTF-8'), ip, 'udp');
      return;
    }
    final env = open(raw, ip, 'udp');
    if (env == null || _beforeGoodbye(env)) return;
    switch (env['type']) {
      case 'beacon':
        _onBeacon(env, ip);
      case 'election':
        _onElection(env, ip);
      case 'leave':
        _onLeave(env, ip);
    }
  }

  void _onWsMessage(String raw, WsConn conn, {void Function(String id)? onHello}) {
    if (_isRecentCopy(utf8.encode(raw))) return;
    final env = open(raw, conn.ip, 'ws');
    if (env == null || _beforeGoodbye(env)) return;
    switch (env['type']) {
      case 'hello':
        _onHello(env, conn);
        onHello?.call(env['from'] as String);
      case 'heartbeat':
        _onHeartbeat(env);
      case 'state':
        _onState(env, conn.ip);
      case 'welcome':
        _onWelcome(env);
      case 'election':
        _onElection(env, conn.ip);
      case 'leave':
        _onLeave(env, conn.ip);
      case 'mission':
      case 'note':
      case 'task.ack':
      case 'task.result':
      case 'task.fail':
      case 'finding.action':
        if (isLeader) _onLeaderMsg(env['type'] as String, _body(env), env['from'] as String);
      case 'ask':
        // Leader: a phone sends a goal (D25). Follower: the leader picked us to understand it.
        if (isLeader) {
          _onLeaderMsg('ask', _body(env), env['from'] as String);
        } else if (env['from'] == leader) {
          unawaited(_answerAsk(_body(env)));
        }
      case 'ask.reply':
        if (isLeader) {
          _onAskReply(_body(env), env['from'] as String); // from an AI phone: check, pass on
        } else if (env['from'] == leader) {
          _gotReply(_body(env));
        }
      case 'alert':
        if (env['from'] == leader) _onAlert(_body(env));
      case 'task.assign':
        _onAssign(_body(env), env['from'] as String);
      case 'revoke':
        // Leader: a Console asks to remove a drone. Follower: the leader did it.
        if (isLeader) {
          unawaited(_removeDrone('${_body(env)['drone']}', env['from'] as String));
        } else if (env['from'] == leader) {
          unawaited(_onRevoke(_body(env)));
        }
    }
  }

  Map<String, dynamic> _body(Map<String, dynamic> env) => (env['body'] as Map).cast<String, dynamic>();

  void _updatePeer(Map<String, dynamic> env, String ip, Object? manifest, Object? port, Object? uptime) {
    final t = now();
    final (peer, created) = peers.upsert(env['from'] as String);
    if (manifest is Map && manifest.isNotEmpty) peer.manifest = manifest.cast<String, Object?>();
    if (ip.isNotEmpty) peer.ip = ip;
    if (port is int) peer.port = port;
    if (uptime is int) peer.uptimeS = uptime;
    peer.term = env['term'] as int;
    peer.heardDirect = t;
    _leftAt.remove(peer.id);
    if (env['from'] == leader) {
      leaderHeard = t;
      _linkDroppedAt = null;
    }
    if (created) {
      log('peer', 'Discovered ${peer.name} (${peer.manifest['platform'] ?? '?'}) at $ip:${peer.port}');
    }
  }

  void _onBeacon(Map<String, dynamic> env, String ip) {
    final body = _body(env);
    lastBeaconRx = now();
    _updatePeer(env, ip, body['manifest'], body['port'], body['uptime_s']);
    final peer = peers[env['from'] as String]!;
    peer.leader = body['leader'] is String ? body['leader'] as String : '';
    _considerAnnouncement(env['term'] as int, peer.leader, env['from'] as String);
  }

  void _onLeave(Map<String, dynamic> env, String ip) {
    final sender = env['from'] as String;
    log('peer', '${display(sender)} left: ${_body(env)['reason'] ?? ''}');
    final t = now();
    peers.markGone(sender, t);
    if (!revoked.contains(sender)) _leftAt[sender] = (t, 'left the horde');
    sessions.remove(sender)?.close();
    if (sender == leader && !isLeader) {
      // Start the election now, not in 3 s. Failover is measured from the goodbye.
      leaderHeard = t - leaderTimeoutS;
      _leaderLeftAt = t;
    }
    if (isLeader) _schedule(t); // hand its tasks to someone else right away
  }

  /// Leader: (last heard, why) for a drone that holds tasks but is gone; null if alive.
  (double, String)? _lost(String droneId, double t) {
    if (droneId == id || droneId.isEmpty) return null;
    final left = _leftAt[droneId];
    if (left != null) return left;
    final p = peers[droneId];
    if (p == null) return (t, 'not in the peer table');
    if (p.status(t) == 'alive') return null;
    return (p.heard(), 'silent ${(t - p.heard()).toStringAsFixed(1)} s');
  }

  /// Leader: the new holder of a moved task acked ([first] false) or sent its
  /// first result ([first] true). Logs the measured migration time.
  void _resumed(Task task, String who, double t, {required bool first}) {
    final lostAt = task.lostAt;
    if (lostAt == null) return;
    if (task.predicted.isNotEmpty) {
      _handedOver(task, who, t);
      return;
    }
    final ms = ((t - lostAt) * 1000).round();
    final from = display(task.movedFrom);
    if (ms > 30000 || task.assigned == task.movedFrom) {
      // Waited for a drone (or the same one came back): not a migration time.
      task.lostAt = null;
      return;
    }
    lastMigrationMs = ms;
    lastMigration = '${task.tool} $from → $who';
    if (first) {
      task.lostAt = null;
      log('task', '${task.id} ${task.tool} resumed on $who: first result $ms ms after $from was last heard');
    } else {
      log('task', '${task.id} ${task.tool} restarted on $who $ms ms after $from was last heard');
    }
  }

  /// Leader: [drone] (the old holder of a task handed over by prediction) still works on it.
  void _stillWorking(String taskId, String drone, double t) {
    final x = table[taskId];
    if (x != null && x.predicted.isNotEmpty && x.movedFrom == drone && x.assigned != drone) x.lastOutputAt = t;
  }

  /// Leader: the first sign (ack or result) that the new holder of a task handed
  /// over by prediction is working. Downtime = that moment minus the last time the
  /// old holder was still seen working on it (it keeps going until it sees the
  /// new state), never below 0.
  void _handedOver(Task task, String who, double t) {
    final from = display(task.movedFrom);
    final why = task.predicted;
    task
      ..lostAt = null
      ..predicted = '';
    if (task.assigned == task.movedFrom) return;
    final ms = max(0, ((t - task.lastOutputAt) * 1000).round());
    final secs = ms == 0 ? '0' : (ms / 1000).toStringAsFixed(1);
    final label = activeMission?.role(task.role)?.label ??
        (task.role.isEmpty ? task.tool : '${task.role[0].toUpperCase()}${task.role.substring(1)}');
    lastMigrationMs = ms;
    lastMigration = '${task.tool} $from → $who';
    lastHandoff = '$from $why → $label moved to $who · $secs s downtime';
    handoffN++;
    log('role', lastHandoff, 'warn');
    _stateStep(); // every screen toasts it now, not at the next tick
  }

  double? _drainClearSince; // when the drain/heat cause first looked gone

  /// This drone, every beacon (1 s): update the prediction; start or end the handoff.
  void _drainStep(double t) {
    final live = profile.live;
    if (profile.platform == 'web') return; // browsers lend nothing and report odd batteries
    final b = (live['battery'] as num?)?.toInt() ?? 100;
    final charging = live['charging'] == true && !drain.simulated; // the debug drain ignores the charger
    drain.sample(t,
        battery: b, charging: charging, tempDc: (live['temp_dc'] as num?)?.toInt(), thermal: '${live['thermal'] ?? 'none'}');
    final tte = drain.tteS(t, b), ttt = drain.tttS();
    if (tte == null) {
      live.remove('tte_s');
    } else {
      live['tte_s'] = tte;
    }
    if (ttt == null) {
      live.remove('ttt_s');
    } else {
      live['ttt_s'] = ttt;
    }
    final soonest = [?tte, ?ttt].fold<int?>(null, (a, x) => a == null ? x : min(a, x));
    final draining = live['draining'] == true;
    if (!draining && soonest != null && soonest < handoffBeforeS) {
      final why = tte == soonest ? 'predicted empty in ${approxTime(tte!)}' : 'predicted to overheat in ${approxTime(ttt!)}';
      live['draining'] = true;
      live['drain_why'] = why;
      log('role', '$name $why: handing its work over now'
          '${drain.simulated ? ' (simulated drain, debug trigger)' : ''}', 'warn');
      if (isLeader) {
        _updateRelays(t); // moves my own tasks first; I step down once they run elsewhere (_tick)
        _schedule(t);
      }
    } else if (draining) {
      // Charging fixes an empty battery, not heat (it adds heat): an overheat
      // handoff ends only when the temperature trend clears. Either way the cause
      // must stay gone for 30 s, or a phone near the line flips every second
      // (seen: Oppo at 42 °C on a charger restarted its tasks every 2 s).
      final heat = '${live['drain_why']}'.contains('overheat');
      final cleared = heat
          ? (ttt == null || ttt > handoffBeforeS * 3)
          : (charging || soonest == null || soonest > handoffBeforeS * 3);
      if (!cleared) {
        _drainClearSince = null;
      } else if ((_drainClearSince ??= t) <= t - 30) {
        _drainClearSince = null;
        live
          ..remove('draining')
          ..remove('drain_why');
        log('role', '$name no longer predicted to ${heat ? 'overheat' : 'run out'}'
            ' (${!heat && charging ? 'charging' : 'trend cleared for 30 s'}): can take work again');
      }
    }
  }

  /// Debug trigger for filming: start or stop a simulated fast drain on this phone.
  /// Returns true if a simulation is now running.
  bool toggleSimulatedDrain() {
    if (drain.simulated) {
      drain.stopSimulation();
      log('role', '$name: simulated drain stopped (debug)');
      return false;
    }
    drain.simulate(now(), startS: handoffBeforeS + 10);
    log('role', '$name: simulated fast drain started (debug): empty in ${handoffBeforeS + 10} s');
    return true;
  }

  /// Leader that is draining: moved tasks not yet running elsewhere (wait up to 8 s).
  bool _handoverPending(double t) =>
      table.all.any((x) => x.predicted.isNotEmpty && x.movedFrom == id && x.lostAt != null && t - x.lostAt! < 8);

  // ------------------------------------------------------------- leadership
  bool _leaderAlive(double t) {
    if (isLeader) return true;
    return leader.isNotEmpty && t - leaderHeard < leaderTimeoutS;
  }

  /// Someone told us who leads (beacon or state). Rules 3 and 5: higher term wins.
  void _considerAnnouncement(int announcedTerm, String announced, String source) {
    if (announced.isEmpty) return;
    final t = now();
    final cand = candidate(announced);
    final peer = peers[announced];
    final live = announced == id || (peer != null && peer.status(t) == 'alive');
    if (announcedTerm > term) {
      if (cand != null && !canLead(cand, _candidates(t))) return;
      if (peer != null && !live) return; // stale report of a leader we know is gone
      if (_outranks(announced)) {
        _reclaim(announcedTerm, announced);
        return;
      }
      _setLeader(announcedTerm, announced, '${display(source)} reports term $announcedTerm');
    } else if (announcedTerm == term && announced != leader && live) {
      // A stale report naming me (I just stepped down) must not make me leader again;
      // nor may a report crown a drone that can't lead.
      if (announced == id) return;
      if (cand != null && !canLead(cand, _candidates(t))) return;
      final alive = _leaderAlive(t);
      if (!alive || better(cand, candidate(leader))) {
        _setLeader(announcedTerm, announced,
            !alive ? 'no live leader' : 'two leaders in term $announcedTerm, ${display(announced)} ranks higher');
      }
    }
  }

  void _onElection(Map<String, dynamic> env, String ip) {
    final body = _body(env);
    _updatePeer(env, ip, body['manifest'], body['port'], body['uptime_s']);
    final claimTerm = env['term'] as int;
    final claimant = env['from'] as String;
    final t = now();
    if (claimTerm < term || (claimTerm == term && claimant == leader)) return;
    if (claimTerm > term && _outranks(claimant)) {
      _reclaim(claimTerm, claimant);
      return;
    }
    if (claimTerm == term) {
      // Two claims for the same term: keep the better one.
      if (!_leaderAlive(t) || better(candidate(claimant), candidate(leader))) {
        _setLeader(claimTerm, claimant, 'same-term claim, ${display(claimant)} ranks higher');
      }
      return;
    }
    final v = judgeClaim(candidate(claimant), _candidates(t), leader.isEmpty ? null : candidate(leader),
        _leaderAlive(t) && !isLeader);
    if (v.accept) {
      _setLeader(claimTerm, claimant, 'claim accepted: ${v.reason}');
    } else {
      log('election', 'Ignored claim by ${display(claimant)} for term $claimTerm: ${v.reason}', 'warn');
    }
  }

  void _setLeader(int newTerm, String newLeader, String reason) {
    final t = now();
    final old = leader;
    if (newTerm > term) term = newTerm;
    leader = newLeader;
    leaderHeard = t;
    electionSince = null;
    _booting = false;
    skipped.clear();
    waitingOn = null;
    preemptSince = null;
    var failover = '';
    final lost = lostLeader;
    if (lost != null) {
      lastFailoverMs = ((t - lost.$2) * 1000).round();
      failover = '; failover $lastFailoverMs ms after last contact';
      lostLeader = null;
    }
    if (old == id && newLeader != id) log('election', 'Stepped down as leader (term $term)', 'warn');
    log('election', 'Leader is now ${display(newLeader)}, term $term: $reason$failover');
    if (newLeader == id && old != id) {
      // Resume from the last state: every lease gets one fresh period.
      table.adopt(table.toJson(), t);
      final m = activeMission;
      final left = mission?['expires_in_s'];
      _missionEnd = left is int ? t + left : null; // the deadline moves with the mission, no wall clock
      if (m != null) {
        final active = table.all.where((x) => x.active).length;
        log('mission', 'Resumed ${m.title} from the last state: ${table.tasks.length} tasks, $active with leases');
        _schedule(t); // move tasks off the lost leader now, not at the next tick
      }
    }
  }

  List<Candidate> _candidates(double t) => [me(), for (final p in peers.alive(t)) p.candidate()];

  void _claim(String reason) {
    term += 1;
    final m = me();
    _setLeader(term, id, reason);
    final raw = seal('election', {
      'candidate': id,
      'score': m.leaderScore,
      'manifest': manifest(),
      'port': port,
      'uptime_s': m.uptimeS,
    });
    transport.sendDatagram(_bytes(raw), _unicastTargets());
    for (final s in sessions.values) {
      s.send(raw);
    }
  }

  /// I lead, may lead, and clearly beat [other] (by more than the tolerance).
  bool _outranks(String other) {
    if (!isLeader || other == id) return false;
    final m = me(), c = candidate(other);
    return c != null && canLead(m, _candidates(now())) && m.leaderScore > c.leaderScore + tolerance;
  }

  /// A clearly worse drone claims a higher term (e.g. it rejoined and could not hear
  /// me yet). Instead of stepping down to it, claim the next term: every drone, that
  /// one included, accepts the expected winner.
  void _reclaim(int theirTerm, String other) {
    if (theirTerm > term) term = theirTerm;
    _claim('still the best leader: ${display(other)} claimed term $theirTerm with a lower score '
        '(${candidate(other)?.leaderScore} vs ${me().leaderScore})');
  }

  void _safeTick() {
    try {
      _tick();
    } catch (e) {
      log('info', 'tick error: $e', 'alert');
    }
    onChange?.call();
  }

  void _tick() {
    if (!running) return;
    final t = now();
    for (final gone in peers.expire(t)) {
      replay.forget(gone.id);
      log('peer', 'Forgot ${gone.name} (silent 30 s)');
    }
    final m = me();
    final pool = _candidates(t);

    if (isLeader) {
      // Step down only if someone else can take over: a draining or overheating
      // leader that is the last eligible phone keeps leading (phone torture test:
      // the Oppo, alone and hot, stepped down and left the horde with no leader).
      final heir = pool.any((c) => c.id != id && canLead(c, pool));
      if (!canLead(m, pool) && heir) {
        final draining = m.live['draining'] == true;
        if (draining && _handoverPending(t)) {
          _schedule(t); // keep leading until my tasks run elsewhere, then go
          return;
        }
        leader = '';
        electionSince = t;
        if (draining) {
          // Graceful-leave path: followers elect at once instead of waiting 3 s.
          // I stay in the horde as Relay (heartbeats make the others see me again).
          _sayGoodbye('${m.live['drain_why']}: handing leadership over');
          log('election', 'Stepping down: ${m.live['drain_why']}', 'warn');
        } else {
          log('election', 'Stepping down: no longer leader-eligible (battery ${m.live['battery']} %)', 'warn');
        }
        return;
      }
      _schedule(t);
      return;
    }

    final current = candidate(leader);
    if (_leaderAlive(t) && current != null && canLead(current, pool)) {
      // Healthy leader. Replace it only if we beat it clearly for a while (no flapping).
      if (!noPreempt && canLead(m, pool) && m.leaderScore > current.leaderScore + preemptMargin) {
        preemptSince ??= t;
        if (t - preemptSince! >= preemptHoldS) {
          _claim('preempted ${current.name}: score ${m.leaderScore} vs ${current.leaderScore} for ${preemptHoldS.round()} s');
        }
      } else {
        preemptSince = null;
      }
      return;
    }

    if (current == null && leader.isNotEmpty && _leaderAlive(t)) {
      // Leader known only from others' reports (we just joined): give it the usual
      // 3 s to be heard directly before calling it lost (else a rejoining phone
      // crowned itself; found by tools/leader_torture.py).
      return;
    }

    // No usable leader: start (or continue) an election.
    if (electionSince == null) {
      electionSince = t;
      if (leader.isNotEmpty) {
        final why = _leaderLeftAt != null
            ? 'left the horde'
            : current != null && !canLead(current, pool)
                ? 'not leader-eligible any more'
                : _linkDroppedAt != null
                    ? 'connection closed ${(t - _linkDroppedAt!).toStringAsFixed(1)} s ago, not heard since'
                    : 'silent for ${(t - leaderHeard).toStringAsFixed(1)} s';
        // Failover is measured from the last real contact (not the shifted clock).
        lostLeader = (leader, _leaderLeftAt ?? (_linkDroppedAt != null ? _heardBeforeDrop : leaderHeard));
        _linkDroppedAt = null;
        _leaderLeftAt = null;
        log('election', 'Leader ${display(leader)} lost: $why', 'warn');
      }
    }
    if (_booting && t < startupWaitS) return; // just booted: listen for an existing leader first

    final lost = lostLeader?.$1 ?? leader;
    final winner = expectedWinner(pool.where((c) => c.id != lost && !skipped.contains(c.id)));
    if (winner == null) return;
    if (winner.id == id) {
      _claim(leaderReason(winner));
      return;
    }
    final w = waitingOn;
    if (w == null || w.$1 != winner.id) {
      waitingOn = (winner.id, t);
    } else if (t - w.$2 >= claimRoundS) {
      skipped.add(winner.id);
      waitingOn = null;
      log('election', '${winner.name} did not claim within ${claimRoundS.round()} s; skipping it', 'warn');
    }
  }


  // ------------------------------------------------------------- revoke
  /// Console: remove a drone from the horde (the leader rotates the key).
  void requestRemove(String droneId) {
    if (isLeader) {
      unawaited(_removeDrone(droneId, id));
    } else if (link != null) {
      link!.send(seal('revoke', {'drone': droneId}));
    } else {
      log('security', 'No leader link: remove not sent', 'warn');
    }
  }

  /// Leader: new mesh key for everyone except [target], each copy sealed for
  /// one drone (rekey.dart). Then switch, and move the target's tasks away.
  Future<void> _removeDrone(String target, String by) async {
    final x = kx;
    if (target.isEmpty || x == null || _rekeying) return;
    if (target == id) {
      log('security', "The leader can't remove itself: leave on this phone instead", 'warn');
      return;
    }
    _rekeying = true;
    try {
      final who = display(target), byName = display(by);
      final t = now();
      final newK = newKey();
      final boxes = <String, Object?>{};
      final notKeyed = <String>[];
      for (final p in peers.peers.values) {
        if (p.id == target || p.status(t) == 'dead') continue;
        final their = p.manifest['kx'];
        if (their is String && their.isNotEmpty) {
          boxes[p.id] = await x.wrap(their, newK, '$mesh|${p.id}');
        } else {
          notKeyed.add(p.name);
        }
      }
      // Accept the new key from drones that switch before we do.
      _altKeys.add((newK, meshId(newK), now() + 5));
      // A well-behaved app leaves when told; a rogue one is locked out by the new key anyway.
      sessions[target]?.send(seal('revoke', {'drone': target, 'by': by}));
      final raw = seal('revoke', {'drone': target, 'by': by, 'kx': x.publicB64, 'keys': boxes});
      for (final e in sessions.entries) {
        if (e.key != target) e.value.send(raw);
      }
      revoked.add(target);
      _leftAt[target] = (t, 'removed from the horde');
      await sessions.remove(target)?.close();
      // Give the followers a moment to open their box, then switch ourselves.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      _switchKey(newK,
          'removed $who (by $byName); ${boxes.length} drone${boxes.length == 1 ? '' : 's'} got the new key'
          '${notKeyed.isEmpty ? '' : '; not re-keyed (no key exchange): ${notKeyed.join(', ')}'}');
      peers.markGone(target, now());
      _schedule(now());
    } finally {
      _rekeying = false;
    }
  }

  /// Follower: the leader removed a drone. Open our box and switch keys.
  Future<void> _onRevoke(Map<String, dynamic> body) async {
    final target = '${body['drone']}';
    final by = display('${body['by']}');
    if (target == id) {
      log('security', 'This phone was removed from the horde by $by', 'alert');
      onRemoved?.call(by);
      return;
    }
    final who = display(target);
    revoked.add(target);
    _leftAt[target] = (now(), 'removed from the horde');
    peers.markGone(target, now());
    final boxes = body['keys'];
    final mine = boxes is Map ? boxes[id] : null;
    final x = kx;
    if (mine is! Map || x == null) {
      log('security', '$who was removed, but this drone got no new key: rejoin with a new invite', 'alert');
      return;
    }
    try {
      final k = await x.unwrap('${body['kx']}', mine.cast<String, Object?>(), '$mesh|$id');
      _switchKey(k, 'removed $who (by $by)');
    } catch (e) {
      log('security', 'Could not open the new key from the leader: $e', 'alert');
    }
  }

  void _switchKey(List<int> newK, String why) {
    final oldName = mesh;
    _altKeys
      ..removeWhere((k) => meshId(k.$1) == meshId(newK))
      ..add((key, mesh, now() + 2)); // messages still in flight under the old key
    key = newK;
    retiredMeshes.add(oldName);
    mesh = meshId(newK);
    log('security',
        'New horde key: HORDE-${oldName.substring(0, 4).toUpperCase()} → HORDE-${mesh.substring(0, 4).toUpperCase()}: $why',
        'warn');
    onRekey?.call(newK);
    onChange?.call();
  }

  // ------------------------------------------------------ missions and tasks
  /// Commander: start a mission (from the Console / Mission launcher).
  void startMission(String missionId, Map<String, Object?> inputs) =>
      _toLeader('mission', {'action': 'start', 'id': missionId, 'inputs': inputs});

  /// Console: send a short message to every phone in the horde (via the leader).
  /// False: not sent (no link to the leader right now).
  bool sendNote(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return false;
    if (!isLeader && link == null) {
      log('note', 'Message not sent: no link to the leader', 'warn');
      return false;
    }
    _noteN++;
    _toLeader('note', {
      'id': '${id.substring(0, 8)}-$bootCount-$_noteN',
      'text': clean.length > noteMaxChars ? clean.substring(0, noteMaxChars) : clean,
    });
    return true;
  }

  /// Goal bar (D25): have the best ai.goal phone understand [goal]. Goes through
  /// the leader, which picks the phone; [routed] gets its name and the reason.
  /// Never throws: a failed ask has [AiGoalReply.error] set and the caller plans
  /// with the rules.
  Future<AiGoalReply> aiGoalHorde(String goal, {void Function(String name, String why)? routed}) async {
    final q = goal.trim();
    if (q.isEmpty || (!isLeader && link == null)) return const AiGoalReply.failed('failed');
    final askId = '${id.substring(0, 8)}-$bootCount-${++_askN}';
    final c = Completer<AiGoalReply>();
    _asks[askId] = (done: c, routed: routed);
    _toLeader('ask', {'id': askId, 'text': q.length > askMaxChars ? q.substring(0, askMaxChars) : q});
    try {
      // Two AI phones at most (10 s each) plus the hops.
      return await c.future.timeout(const Duration(seconds: 2 * aiTrySeconds + 3));
    } on TimeoutException {
      return const AiGoalReply.failed('failed');
    } finally {
      _asks.remove(askId);
    }
  }

  /// Asker: the link to the leader is gone, so no reply can come: plan with rules now.
  void _dropAsks() {
    for (final a in _asks.values) {
      if (!a.done.isCompleted) a.done.complete(const AiGoalReply.failed('failed'));
    }
  }

  /// Leader: send the goal to the best AI phone not tried yet (maybe us).
  void _routeAsk(String askId) {
    final job = _aiJobs[askId];
    if (job == null) return;
    job.timer?.cancel();
    final t = now();
    final pick = pickAnswerer([
      if (aiGoal != null && extraTools.contains(aiGoalTool))
        (id: id, name: name, ai: true, linked: true, brainScore: me().brainScore),
      for (final p in peers.alive(t))
        (
          id: p.id,
          name: p.name,
          ai: (p.manifest['tools'] as List?)?.contains(aiGoalTool) == true,
          linked: sessions.containsKey(p.id),
          brainScore: p.candidate().brainScore,
        ),
    ], tried: job.tried);
    if (pick == null) {
      _aiJobs.remove(askId);
      final none = job.tried.isEmpty;
      log('note', none
          ? '${plainName(job.asker)} typed a goal: no phone can run the AI model, planned with rules'
          : 'Goal from ${plainName(job.asker)}: no AI phone answered in time, planned with rules', none ? 'info' : 'warn');
      _routeReply({'id': askId, 'to': job.asker, 'error': none ? 'none' : 'failed'});
      return;
    }
    job.tried.add(pick.id);
    job.target = pick.id;
    final why = 'best brain score ${pick.brainScore}';
    log('note', 'Goal from ${plainName(job.asker)} understood on ${pick.name}: $why');
    _routeReply({'id': askId, 'to': job.asker, 'stage': 'routed', 'by': pick.id, 'why': why});
    // Slow or silent AI phone: the next one gets it.
    job.timer = Timer(const Duration(seconds: aiTrySeconds), () {
      if (_aiJobs[askId] != job) return;
      log('note', '${pick.name} took over $aiTrySeconds s to understand a goal: trying the next AI phone', 'warn');
      _routeAsk(askId);
    });
    final body = {'id': askId, 'text': job.text, 'to': job.asker};
    if (pick.id == id) {
      unawaited(_answerAsk(body));
    } else {
      sessions[pick.id]!.send(seal('ask', body));
    }
  }

  /// Leader: an AI phone went away; move its goals to the next one at once.
  void _aiPhoneGone(String droneId) {
    for (final e in _aiJobs.entries.toList()) {
      if (e.value.target == droneId) _routeAsk(e.key);
    }
  }

  /// AI phone: understand the goal with our model, reply through the leader.
  Future<void> _answerAsk(Map<String, dynamic> body) async {
    final f = aiGoal;
    Map<String, Object?>? it;
    if (f != null) {
      try {
        it = await f('${body['text'] ?? ''}');
      } catch (_) {}
    }
    final reply = <String, Object?>{
      'id': '${body['id'] ?? ''}',
      'to': '${body['to'] ?? ''}',
      'by': id,
      if (it != null) 'intent': it else 'error': 'failed',
    };
    if (isLeader) {
      _onAskReply(reply, id);
    } else {
      link?.send(seal('ask.reply', reply));
    }
  }

  /// Leader: a reply from an AI phone. Understood -> to the asker; failed -> next phone.
  void _onAskReply(Map<String, dynamic> body, String from) {
    final askId = '${body['id'] ?? ''}';
    final job = _aiJobs[askId];
    if (job == null || job.target != from) return; // late or from a phone already replaced
    if (body['intent'] is! Map) {
      _routeAsk(askId);
      return;
    }
    job.timer?.cancel();
    _aiJobs.remove(askId);
    _routeReply({'id': askId, 'to': job.asker, 'by': from, 'intent': body['intent']});
  }

  /// Leader: deliver to the phone that asked (maybe us).
  void _routeReply(Map<String, Object?> body) {
    final to = '${body['to'] ?? ''}';
    if (to == id) {
      _gotReply(body);
    } else {
      sessions[to]?.send(seal('ask.reply', body));
    }
  }

  /// Asker: progress ('routed') or the final answer.
  void _gotReply(Map<String, dynamic> body) {
    final a = _asks['${body['id'] ?? ''}'];
    if (a == null || a.done.isCompleted) return;
    final by = '${body['by'] ?? ''}';
    final byName = by.isEmpty ? '' : plainName(by);
    if (body['stage'] == 'routed') {
      a.routed?.call(byName, '${body['why'] ?? ''}');
      return;
    }
    final it = body['intent'];
    if (it is Map && it['mission'] is String) {
      a.done.complete(AiGoalReply(mission: it['mission'] as String, outside: it['outside'] == true, by: byName));
    } else {
      a.done.complete(AiGoalReply.failed(body['error'] == 'none' ? 'none' : 'failed'));
    }
  }

  void stopMission() => _toLeader('mission', {'action': 'stop', 'id': '${mission?['id'] ?? ''}', 'inputs': {}});

  /// Send to the leader, or handle locally when we are the leader.
  void _toLeader(String type, Map<String, Object?> body) {
    if (isLeader) {
      _onLeaderMsg(type, body, id);
    } else if (link != null) {
      link!.send(seal(type, body));
    } else {
      log('task', 'No leader link: $type not sent', 'warn');
    }
  }

  /// Leader: mission commands and task reports.
  void _onLeaderMsg(String type, Map<String, dynamic> body, String from) {
    final t = now();
    final who = display(from);
    switch (type) {
      case 'ask':
        final askId = '${body['id'] ?? ''}', text = '${body['text'] ?? ''}'.trim();
        if (askId.isEmpty || text.isEmpty || _aiJobs.containsKey(askId)) return;
        _aiJobs[askId] = _AiJob(from, text.length > askMaxChars ? text.substring(0, askMaxChars) : text);
        _routeAsk(askId);
      case 'note':
        if (notes.add('${body['id'] ?? ''}', from, plainName(from), '${body['text'] ?? ''}', t)) _seeNotes(t);
      case 'mission':
        final m = missions['${body['id']}'];
        if (body['action'] == 'stop') {
          if (mission == null) return;
          log('mission', '${activeMission?.title ?? mission!['id']} stopped by $who');
          mission = null;
          table.clear();
          sos.clear();
          secrets.clear();
          _missionEnd = null;
        } else if (m == null) {
          log('mission', 'Unknown mission "${body['id']}" from $who', 'warn');
        } else {
          final inputs = body['inputs'] is Map ? (body['inputs'] as Map).cast<String, Object?>() : <String, Object?>{};
          // Photo inputs stay with the leader (secrets.dart); only public inputs go into state.
          mission = {'id': m.id, 'inputs': secrets.start(m, inputs), 'by': from};
          _missionEnd = m.expiresAfterMin == null ? null : t + m.expiresAfterMin! * 60;
          table.clear();
          findings.clear();
          sos.clear();
          log('mission', '${m.title} started by $who: ${m.goal}');
        }
        _schedule(t);
      case 'task.ack':
        final task = table.current('${body['id']}', body['attempt'] as int? ?? -1, from);
        if (task != null && table.renew(task.id, task.attempt, from, t)) {
          log('task', '${task.id} ${task.tool} running on $who (attempt ${task.attempt})');
          _resumed(task, who, t, first: false);
        }
      case 'task.result':
        final task = table.current('${body['id']}', body['attempt'] as int? ?? -1, from);
        _stillWorking('${body['id']}', from, t);
        if (task == null) {
          staleResults++;
          log('task', 'Discarded stale result for ${body['id']} attempt ${body['attempt']} from $who', 'warn');
          return;
        }
        table.renew(task.id, task.attempt, from, t);
        _resumed(task, who, t, first: true);
        final r = body['result'];
        _onResult(task, r is Map ? r.cast<String, Object?>() : {}, from, t);
      case 'finding.action':
        final f = findings['${body['id']}'];
        final m = activeMission;
        if (f == null) return;
        final action = '${body['action']}';
        final act = m?.actions.where((a) => a.id == action).firstOrNull;
        final label = act?.label ?? action;
        if (act?.isFinal ?? true) {
          f
            ..status = action
            ..actionBy = from;
        }
        log('finding', '$label by $who: ${f.label} (${f.id}${f.confidence > 0 ? ', ${f.confidence} %' : ''}, ${plainName(f.source)})');
      case 'task.fail':
        final task = table.current('${body['id']}', body['attempt'] as int? ?? -1, from);
        if (task == null) return;
        final consent = body['consent'];
        final peer = peers[from];
        if (consent is Map && peer != null && peer.manifest.isNotEmpty) {
          peer.manifest = {...peer.manifest, 'consent': consent};
        }
        table.fail(task, '${body['reason']} (on $who)', counts: consent is! Map, now: t);
        log('task', '${task.id} ${task.tool} ${task.status == 'failed' ? 'failed' : 'given back'}: ${task.reason}',
            task.status == 'failed' ? 'alert' : 'warn');
        _schedule(t);
    }
  }

  /// Leader: expire leases, renew our own, plan, tell assignees, run our own share.
  void _schedule(double t) {
    final end = _missionEnd;
    if (end != null && t >= end && mission != null) {
      log('mission', '${activeMission?.title ?? mission!['id']} expired after ${activeMission?.expiresAfterMin} min: '
          'face codes and private inputs wiped');
      mission = null;
      table.clear();
      sos.clear();
      secrets.clear();
      _missionEnd = null;
      _stateStep();
    }
    final m = activeMission;
    if (m == null) {
      if (runner.running.isNotEmpty) runner.reconcile(const []);
      return;
    }
    for (final c in table.migrateLost(t, (d) => _lost(d, t), display)) {
      log('task', c.text, c.level);
    }
    for (final c in table.expire(t, display)) {
      log('task', c.text, c.level);
    }
    for (final r in runner.runningList()) {
      table.renew(r[0] as String, r[1] as int, id, t);
      _stillWorking(r[0] as String, id, t);
    }
    final before = {for (final x in table.all) x.id: '${x.assigned}#${x.attempt}'};
    for (final c in Scheduler.step(mission: m, table: table, drones: _droneInfos(t), now: t, holds: secrets.holds())) {
      log('task', c.text, c.level);
    }
    var moved = false;
    for (final x in table.all) {
      if (before[x.id] != '${x.assigned}#${x.attempt}') moved = true;
      if (!x.active || before[x.id] == '${x.assigned}#${x.attempt}') continue;
      final secret = secrets.secretFor(x.tool); // only to the assignee, never in state
      if (x.assigned == id) {
        if (secret != null) secrets.mine[x.id] = secret;
        continue;
      }
      sessions[x.assigned]?.send(seal('task.assign', {...x.toJson(), 'secret': ?secret}));
    }
    // Assignments changed: send state now, not at the next 1 s tick, so Eyes
    // phones learn where the (new) Brain is without waiting.
    if (moved) _stateStep();
    final my = _myTasks();
    secrets.prune({for (final x in my) x.id});
    runner.reconcile(my);
  }

  /// Follower: a task.assign straight from the leader (faster than the next state).
  void _onAssign(Map<String, dynamic> body, String from) {
    if (from != leader) return;
    final task = Task.fromJson(body);
    table.tasks[task.id] = task;
    final secret = body['secret'];
    if (secret is Map) secrets.mine[task.id] = secret.cast<String, Object?>();
    runner.reconcile(_myTasks());
  }

  /// Follower: mission + task table from the leader's state.
  void _adoptMission(Map<String, dynamic> body, double t) {
    final m = body['mission'];
    mission = m is Map ? m.cast<String, Object?>() : null;
    final rows = body['tasks'];
    table.adopt(rows is List ? rows : const [], t);
    final fs = body['findings'];
    findings.adopt(fs is List ? fs : const [], now: t);
    final mig = body['migration'];
    if (mig is Map && mig['ms'] is int) {
      lastMigrationMs = mig['ms'] as int;
      lastMigration = '${mig['what'] ?? ''}';
    }
    final ho = body['handoff'];
    if (ho is Map && ho['n'] is int && '${ho['text']}' != lastHandoff) {
      lastHandoff = '${ho['text']}';
      handoffN++;
    }
    final my = _myTasks();
    if (mission == null) secrets.clear();
    secrets.prune({for (final x in my) x.id});
    runner.reconcile(my);
  }

  List<Task> _myTasks() => mission == null
      ? const []
      : [
          for (final x in table.all)
            if (x.active && x.assigned == id && x.needs.every((k) => profile.consent[k] == true)) x,
        ];

  /// Camera work avoids hot phones: above [hotCameraDc] (battery °C x10) a phone
  /// is "hot" until it cools below [coolCameraDc] (hysteresis, no flapping).
  static const int hotCameraDc = 400;
  static const int coolCameraDc = 380;
  final Set<String> _hotCams = {};

  List<DroneInfo> _droneInfos(double t) {
    final linked = [
      (id, manifest(), me()),
      for (final p in peers.alive(t))
        if (sessions[p.id]?.isClosed == false) (p.id, p.manifest, p.candidate()),
    ];
    // A hot phone gives up camera work only while a cooler phone lends its camera:
    // a single hot camera keeps working (an Eyes phone is better warm than gone).
    for (final (droneId, _, c) in linked) {
      final dc = c.live['temp_dc'];
      if (dc is! int) continue;
      if (dc > hotCameraDc && _hotCams.add(droneId)) {
        log('task', '${c.name} is hot (${dc ~/ 10} °C): camera work moves to a cooler phone if one lends a camera', 'warn');
      } else if (dc < coolCameraDc && _hotCams.remove(droneId)) {
        log('task', '${c.name} cooled to ${dc ~/ 10} °C: can take camera work again');
      }
    }
    final coolCamera = linked.any((x) =>
        !_hotCams.contains(x.$1) && (x.$2['consent'] as Map?)?['camera'] == true);
    DroneInfo info(String droneId, Map<String, Object?> man, Candidate c) => DroneInfo(
          id: droneId,
          name: c.name,
          tools: {for (final x in (man['tools'] as List? ?? const [])) '$x'},
          consent: (man['consent'] as Map?)?.cast<String, Object?>() ?? const {},
          brainScore: c.brainScore,
          charging: c.live['charging'] == true,
          battery: (c.live['battery'] as num?)?.toInt() ?? 0,
          relay: relays.contains(droneId),
          drainWhy: c.live['draining'] == true ? '${c.live['drain_why']}' : null,
          hotCameraC: coolCamera && _hotCams.contains(droneId) ? ((c.live['temp_dc'] as int?) ?? 0) ~/ 10 : null,
        );
    // `linked`: only drones with a live control connection can get work: a phone
    // heard over UDP but unreachable over TCP (Wi-Fi client isolation) would never
    // receive task.assign and its lease would expire forever.
    return [for (final (droneId, man, c) in linked) info(droneId, man, c)];
  }

  /// Goal chat (goal_planner.dart): every phone this phone hears now, self included,
  /// with what it offers and lends. Unlike [_droneInfos] it needs no control link,
  /// so any phone (and the web Console) can answer "can the horde do this?".
  List<DroneInfo> planDevices() {
    final t = now();
    DroneInfo info(String droneId, Map<String, Object?> man, Candidate c) => DroneInfo(
          id: droneId,
          name: c.name,
          tools: {for (final x in (man['tools'] as List? ?? const [])) '$x'},
          consent: (man['consent'] as Map?)?.cast<String, Object?>() ?? const {},
          brainScore: c.brainScore,
          charging: c.live['charging'] == true,
          battery: (c.live['battery'] as num?)?.toInt() ?? 0,
          relay: relays.contains(droneId),
          drainWhy: c.live['draining'] == true ? '${c.live['drain_why']}' : null,
        );
    return [info(id, manifest(), me()), for (final p in peers.alive(t)) info(p.id, p.manifest, p.candidate())];
  }

  /// Mission renames for a task role (Beacon `default` -> Finder, beacon hue).
  Map<String, Object?> _roleLook(String role) {
    if (role == 'standby' || role == 'commander' || role == 'relay') return const {};
    final r = activeMission?.role(role);
    return r?.label == null ? const {} : {'role_label': r!.label, 'role_hue': r.hue ?? role};
  }

  /// This drone's role in the active mission: (role, reason). Standby without a task.
  (String, String) roleOf(String droneId) {
    final m = mission;
    final shared = {for (final e in (activeMission?.roles.entries ?? const <MapEntry<String, MissionRole>>[])) if (!e.value.exclusive) e.key};
    final r = m == null ? null : Scheduler.roles(table, '${m['id']}', shared: shared)[droneId];
    if (r != null) return r;
    if (relays.contains(droneId)) {
      final live = droneId == id ? profile.live : (peers[droneId]?.candidate().live ?? const {});
      final b = live['battery'];
      if (live['draining'] == true) return ('relay', '${live['drain_why']}: work handed over, keeps the horde connected');
      return ('relay', 'battery $b %: keeps the horde connected, no other work'
          '${b is int && b < heartbeatOnly ? ' (heartbeat only)' : ''}');
    }
    if (m == null) return ('standby', '');
    if (m['by'] == droneId) return ('commander', 'you started it · act on findings in the Console');
    return ('standby', 'no task: lend camera or compute to help');
  }

  // ----------------------------------------------------------------- consent
  /// The owner changed what this phone lends. Withdrawing stops the tools that
  /// use it here and now (not at the next lease check), gives their tasks back to
  /// the leader, and beacons the new manifest at once.
  void setConsent(String key, bool on) {
    if ((profile.consent[key] ?? false) == on) return;
    profile.consent[key] = on;
    log('consent', '${on ? 'Lending' : 'Stopped lending'} $key');
    if (!on) {
      final hit = [for (final e in runner.running.values) if (e.$1.needs.contains(key)) e.$1];
      for (final t in hit) {
        // `consent` lets the leader update our manifest now, so it does not hand
        // the task straight back before our next beacon arrives.
        _toLeader('task.fail', {
          'id': t.id,
          'attempt': t.attempt,
          'reason': 'owner stopped lending $key',
          'consent': Map<String, Object?>.of(profile.consent),
        });
      }
      runner.reconcile([for (final t in _myTasks()) if (!t.needs.contains(key)) t]);
    }
    _beacon();
    onChange?.call();
  }

  // ---------------------------------------------------------------- findings
  /// Commander: a human pressed a Finding action button.
  void actOnFinding(String findingId, String action) =>
      _toLeader('finding.action', {'id': findingId, 'action': action});

  /// Leader: apply the mission rules to a result; new Findings are broadcast.
  void _onResult(Task task, Map<String, Object?> r, String from, double t) {
    final m = activeMission;
    if (m == null) return;
    if (task.tool == 'ble.scan') return _onSosResult(m, r, from, t);
    if (task.tool == 'sms.send') return _onSmsResult(r, from, t);
    if (task.tool == 'face.embed') {
      // Seek enrolment: the code stays with the leader (and Eyes), never in state.
      if (r.containsKey('code') || r.containsKey('faces')) {
        final text = secrets.acceptEmbedResult(r);
        log('mission', '$text (on ${display(from)})', secrets.problem.isEmpty ? 'info' : 'alert');
        _schedule(t);
      }
      return;
    }
    final inputs = (mission?['inputs'] as Map?)?.cast<String, Object?>() ?? const {};
    final res = findings.apply(
      mission: m,
      inputs: inputs,
      tool: task.tool,
      result: r,
      brain: from,
      now: t,
      clock: _clockText(),
    );
    if (res == null) return;
    final (f, isNew) = res;
    if (task.tool == 'vision.detect' || task.tool == 'face.match') _locate(f, t);
    if (task.tool == 'mic.keywords') {
      // Heard, not seen: where the listening phone is (its place name) and that
      // it has no direction; every radar rings that phone.
      final live = _liveOf(f.source);
      final place = live['place'] is String && '${live['place']}'.isNotEmpty ? ' · ${live['place']}' : '';
      f.fields
        ..['place'] = 'next to ${display(f.source)}$place'
        ..['heard'] = true;
    }
    if (isNew) {
      log(
        'finding',
        '${f.label} (${f.confidence} %): ${display(f.source)} camera, checked by ${display(from)}'
            '${f.brainMs != null ? ' in ${f.brainMs} ms' : ''}',
        f.high ? 'alert' : 'info',
      );
    }
    if (isNew || r['snap'] != null) {
      _sendAlert(f, sessions.values);
      onFinding?.call(f, isNew);
    }
  }

  /// Recent camera bearings per Finding label: (camera id, fix, bearing, leader time).
  final Map<String, List<(String, Fix, double, double)>> _bearings = {};

  /// Live map of a drone (self or peer) as last heard.
  Map<String, Object?> _liveOf(String droneId) =>
      droneId == id ? profile.live : (peers[droneId]?.candidate().live ?? const {});

  /// Leader: where a camera Finding is (item 12), always "approximate".
  ///  - two cameras saw the same label within 5 s, bearings cross -> a point + radius;
  ///  - one camera with GPS + upright compass -> a direction (sector) from it;
  ///  - otherwise just the camera and its place name.
  void _locate(Finding f, double t) {
    final live = _liveOf(f.source);
    // Short and plain: the Finding card already says "Seen by <camera>".
    final place = live['place'] is String && '${live['place']}'.isNotEmpty ? ' · ${live['place']}' : '';
    final cam = display(f.source);
    final fix = Fix.fromLive(live['geo']);
    final hdg = live['cam_hdg'];
    final box = f.box;
    if (fix == null || hdg is! int || box == null || box.length < 6 || box[2] is! num || box[4] is! num) {
      f.fields['place'] = 'next to $cam$place';
      return;
    }
    final brg = cameraBearing(hdg.toDouble(), (box[2] as num).toInt(), (box[4] as num).toInt());
    final list = _bearings.putIfAbsent(f.label, () => [])
      ..removeWhere((e) => t - e.$4 > 5 || e.$1 == f.source)
      ..add((f.source, fix, brg, t));
    Cross? cross;
    String? other;
    for (final e in list) {
      if (e.$1 == f.source) continue;
      cross = crossBearings(e.$2, e.$3, fix, brg);
      if (cross != null) {
        other = e.$1;
        break;
      }
    }
    f.fields
      ..remove('sight_r_m')
      ..remove('sight_brg');
    if (cross != null && other != null) {
      final d = distanceM(fix, cross.at), b = bearingDeg(fix, cross.at);
      f.fields
        ..['place'] = '≈ ${formatDistance(d)} ${compassPoint(b)} of $cam$place (2 cameras)'
        ..['sight_kind'] = 'cross'
        ..['sight_lat_e7'] = cross.at.latE7
        ..['sight_lon_e7'] = cross.at.lonE7
        ..['sight_r_m'] = cross.radiusM;
    } else {
      f.fields
        ..['place'] = '${compassPoint(brg)} of $cam$place'
        ..['sight_kind'] = 'sector'
        ..['sight_lat_e7'] = fix.latE7
        ..['sight_lon_e7'] = fix.lonE7
        ..['sight_brg'] = brg.round()
        ..['sight_spread'] = sightErrDeg.round();
    }
  }

  final Set<String> _contactLogged = {}; // SOS ids whose first contact is in the log

  /// Leader, Beacon mission: fuse one rescuer's readings (lib/core/sos.dart).
  void _onSosResult(Mission m, Map<String, Object?> r, String from, double t) {
    final (changed, contacted) = sos.apply(from, r, t);
    for (final id in changed) {
      final track = sos.tracks[id]!;
      final (f, isNew) = findings.upsertByKey(
        'sos:$id',
        (fid) => Finding(
          id: fid,
          mission: m.id,
          label: m.findingLabel,
          high: true,
          confidence: 0,
          source: from,
          checkedBy: id,
          clock: _clockText(),
          seen: t,
        ),
      );
      f
        ..seen = t
        ..fields = sos.fields(track, t, plainName);
      if (isNew) {
        log('finding', 'SOS ${track.id} heard by ${display(from)}: ${f.fields['signal']} (unverified until contact)', 'alert');
      }
      if (contacted.contains(id) && _contactLogged.add(id)) {
        log('finding',
            'SOS contact: ${f.fields['who']}, "${f.fields['message']}", battery ${f.fields['battery']}, '
                'location ${f.fields['location_age']}, reached by ${f.fields['reached_by']}',
            'alert');
      }
      if (isNew || contacted.contains(id)) {
        _sendAlert(f, sessions.values);
        onFinding?.call(f, isNew);
      }
    }
  }

  /// Leader, Beacon mission: a Gateway sent (or opened) an SOS SMS.
  void _onSmsResult(Map<String, Object?> r, String from, double t) {
    for (final id in sos.applySms(from, r)) {
      final f = findings.items.where((x) => x.fields['key'] == 'sos:$id').firstOrNull;
      if (f == null) continue;
      f.fields = sos.fields(sos.tracks[id]!, t, plainName);
      final out = sos.tracks[id]!.smsSeq >= 0;
      log('finding', 'SOS $id ${out ? 'is out of the horde' : 'still inside the horde'}: ${f.fields['delivered']}',
          out ? 'alert' : 'warn');
      _sendAlert(f, sessions.values);
      onFinding?.call(f, false);
    }
  }

  /// Leader, every second: SOS fields age (who still hears it, location age).
  void _refreshSos(double t) {
    if (sos.tracks.isEmpty) return;
    for (final track in sos.tracks.values) {
      final f = findings.items.where((x) => x.fields['key'] == 'sos:${track.id}').firstOrNull;
      if (f != null) f.fields = sos.fields(track, t, plainName);
    }
  }

  void _sendAlert(Finding f, Iterable<WsConn> to) {
    var raw = seal('alert', {'finding': f.toJson(), 'snap': findings.snaps[f.id]});
    if (raw.length > maxJsonBytes) raw = seal('alert', {'finding': f.toJson(), 'snap': null});
    for (final c in to.toList()) {
      c.send(raw);
    }
  }

  /// Follower: a Finding (with its snapshot) from the leader.
  void _onAlert(Map<String, dynamic> body) {
    final j = body['finding'];
    if (j is! Map) return;
    final f = Finding.fromJson(j.cast<String, Object?>());
    final i = findings.items.indexWhere((x) => x.id == f.id);
    final isNew = i < 0;
    if (isNew) {
      findings.items.insert(0, f);
    } else {
      findings.items[i] = f;
    }
    final snap = body['snap'];
    if (snap is String) findings.snaps[f.id] = snap;
    onFinding?.call(f, isNew);
    onChange?.call();
  }

  static String clockText() => _clockText();

  static String _clockText() {
    final n = DateTime.now(); // display only, never used for logic
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(n.hour)}:${two(n.minute)}:${two(n.second)}';
  }

  // ------------------------------------------------------------ data channel
  /// Frame consumers (Brain tools) by task id. Frames for that task land here.
  final Map<String, void Function(String from, Uint8List frame)> frameSinks = {};

  /// Brain side: open data connections by camera drone id (feedback goes back here).
  final Map<String, WsConn> dataConns = {};

  /// Eyes side: feedback (boxes) from a Brain, by our camera task id.
  final Map<String, void Function(Map<String, dynamic> body)> feedbackSinks = {};

  /// Eyes: a direct link to whoever runs task [toTask] (heavy data never goes
  /// through the leader). In-process when that task runs on this drone.
  Future<FrameLink?> openFrameLink(String toTask, String myTask) async {
    final target = table[toTask];
    if (target == null || !target.active) return null;
    if (target.assigned == id) return FrameLink.local(target.assigned, (f) => frameSinks[toTask]?.call(id, f));
    final p = peers[target.assigned];
    if (p == null || p.ip.isEmpty || p.port == 0) return null;
    final conn = await transport.connect(p.ip, p.port, path: '/data');
    if (conn == null) return null;
    conn.listen((text) {
      final env = open(text, conn.ip, 'data');
      if (env != null && env['type'] == 'frame') feedbackSinks[myTask]?.call(_body(env));
    }, () {});
    conn.send(seal('frame', {'to': toTask, 'task': myTask}));
    return FrameLink.remote(target.assigned, conn);
  }

  /// Brain: send feedback (boxes) to a camera drone over its data connection.
  void sendFeedback(String cameraDrone, String cameraTask, Map<String, Object?> body) {
    if (cameraDrone == id) {
      feedbackSinks[cameraTask]?.call(body.cast<String, dynamic>());
      return;
    }
    dataConns[cameraDrone]?.send(seal('frame', {...body, 'task': cameraTask}));
  }

  /// Server side of /data: the first text message must be a signed `frame` opener
  /// naming a task we run; only then are binary frames accepted on this socket.
  void _onDataConn(WsConn conn) {
    String? from;
    String? to;
    conn.listen(
      (text) {
        final env = open(text, conn.ip, 'data');
        if (env == null || env['type'] != 'frame' || from != null) return;
        final want = '${_body(env)['to']}';
        if (!frameSinks.containsKey(want)) {
          log('task', 'Refused frames from ${display(env['from'] as String)}: not running $want here', 'warn');
          conn.close();
          return;
        }
        from = env['from'] as String;
        to = want;
        log('task', 'Frames link open: ${display(from!)} → $want');
        dataConns[from!]?.close();
        dataConns[from!] = conn;
      },
      () {
        final f = from;
        if (f != null && identical(dataConns[f], conn)) dataConns.remove(f);
      },
      onBytes: (bytes) {
        final f = from, t = to;
        if (f == null || t == null) {
          _reject(Drop('auth', 'frame before a signed opener'), conn.ip, 'data');
          conn.close();
          return;
        }
        if (bytes.length > maxFrameBytes + frameHeaderBytes) {
          _reject(Drop('size', 'frame of ${bytes.length} bytes'), conn.ip, 'data');
          return;
        }
        frameSinks[t]?.call(f, bytes);
      },
    );
  }

  // -------------------------------------------------------- leader side (WS)
  void _onControlConn(WsConn conn) {
    String? droneId;
    conn.listen(
      (text) => _onWsMessage(text, conn, onHello: (id) => droneId = id),
      () {
        final d = droneId;
        if (d != null && identical(sessions[d], conn)) {
          sessions.remove(d);
          _aiPhoneGone(d); // a goal it was understanding goes to the next AI phone
        }
      },
    );
  }

  void _onHello(Map<String, dynamic> env, WsConn conn) {
    final body = _body(env);
    final from = env['from'] as String;
    _updatePeer(env, conn.ip, body['manifest'], body['port'], body['uptime_s']);
    if (!isLeader) {
      final l = peers[leader];
      conn.send(seal('welcome', {'ok': false, 'leader': leader, 'redirect': l != null ? '${l.ip}:${l.port}' : ''}));
      return;
    }
    final old = sessions[from];
    if (old != null && !identical(old, conn)) old.close();
    sessions[from] = conn;
    conn.send(seal('welcome', {'ok': true, 'leader': id}));
    // A drone that (re)joins gets the latest Findings with their snapshots.
    for (final f in findings.items.take(5)) {
      _sendAlert(f, [conn]);
    }
  }

  void _onHeartbeat(Map<String, dynamic> env) {
    final peer = peers[env['from'] as String];
    if (peer == null) return;
    final body = _body(env);
    final live = body['live'];
    if (live is Map) peer.manifest = {...peer.manifest, 'live': live.cast<String, Object?>()};
    if (body['uptime_s'] is int) peer.uptimeS = body['uptime_s'] as int;
    peer.heardDirect = now();
    final running = body['tasks'];
    if (isLeader && running is List) {
      for (final r in running) {
        if (r is List && r.length == 2 && r[0] is String && r[1] is int) {
          table.renew(r[0] as String, r[1] as int, peer.id, now());
          _stillWorking(r[0] as String, peer.id, now());
        }
      }
    }
  }

  List<Map<String, Object?>> droneViews({bool includeSelfFlag = true}) {
    final t = now();
    final m = me();
    final rows = <Map<String, Object?>>[
      {
        'id': id, 'name': name, 'platform': m.platform, 'ip': '', 'port': port, 'status': 'alive',
        'role': isLeader ? 'leader' : 'drone', 'task_role': roleOf(id).$1, ..._roleLook(roleOf(id).$1), 'live': m.live, 'uptime_s': m.uptimeS,
        'leader_score': m.leaderScore, 'brain_score': m.brainScore, 'eligible': eligible(m),
        'tools': runner.tools.keys.toList()..sort(),
        if (includeSelfFlag) 'self': true,
      },
    ];
    for (final p in peers.peers.values) {
      final c = p.candidate();
      rows.add({
        'id': p.id, 'name': p.name, 'platform': c.platform, 'ip': p.ip, 'port': p.port, 'status': p.status(t),
        'role': p.id == leader ? 'leader' : 'drone', 'task_role': roleOf(p.id).$1, ..._roleLook(roleOf(p.id).$1), 'live': c.live, 'uptime_s': p.uptimeS,
        'leader_score': c.leaderScore, 'brain_score': c.brainScore, 'eligible': eligible(c),
        'tools': [for (final t in (p.manifest['tools'] as List? ?? const [])) '$t'],
        if (includeSelfFlag) 'self': false,
      });
    }
    return rows;
  }

  /// Leader, every second: who is Relay now (battery), with a reason in the log.
  void _updateRelays(double t) {
    void check(String droneId, String who, Map<String, Object?> live) {
      final battery = (live['battery'] as num?)?.toInt() ?? 100;
      final charging = live['charging'] == true;
      final draining = live['draining'] == true;
      if (draining && !relays.contains(droneId)) {
        // Predicted to fail soon (drain.dart): hand its work over now, while it still works.
        relays.add(droneId);
        log('role', '$who is now Relay: ${live['drain_why']}; its work moves before it fails', 'warn');
        for (final x in table.all) {
          if (!x.active || x.assigned != droneId) continue;
          x
            ..lostAt = t
            ..movedFrom = droneId
            ..predicted = '${live['drain_why']}'
            ..lastOutputAt = t;
        }
        _schedule(t);
        return;
      }
      if (relays.contains(droneId)) {
        if (draining) return; // stays Relay until the prediction clears (e.g. charging)
        if (charging || battery >= relayOut) {
          relays.remove(droneId);
          log('role', '$who leaves Relay: ${charging ? 'charging' : 'battery $battery %'}; can take work again');
          _schedule(t);
        }
      } else if (!charging && battery < relayIn) {
        relays.add(droneId);
        log('role', '$who is now Relay: battery $battery % (below $relayIn %); its work moves to other phones', 'warn');
        _schedule(t);
      }
    }

    // Browsers lend nothing (and report odd batteries): never Relay.
    if (profile.platform != 'web') check(id, '$name (me)', profile.live);
    for (final p in peers.alive(t)) {
      final c = p.candidate();
      if (c.platform != 'web') check(p.id, p.name, c.live);
    }
    relays.removeWhere((r) => r != id && !peers.alive(t).any((p) => p.id == r));
  }

  // ------------------------------------------------------- mission report (item 15)
  /// This drone's record of the current / last mission (report.dart).
  final MissionRecorder report = MissionRecorder();
  int _repRejected0 = 0, _repHandoffs0 = 0;

  int get _rejectedTotal => rejected.values.fold<int>(0, (a, b) => a + b);

  /// Every second: start recording when a mission appears, sample who does what,
  /// and build the report when it ends (stopped, expired, or replaced).
  void _reportStep() {
    if (!running) return;
    final cur = mission == null ? null : '${mission!['id']}';
    final was = report.missionId;
    if (was != null && cur != was) {
      final m = missions[was];
      final mine = [for (final f in findings.items) if (f.mission == was) f];
      report.finish(
        clock: _clockText(),
        events: events,
        findings: findings.items,
        name: (x) => display(x).replaceAll(' (me)', ''),
        actionLabel: (st) => m?.actions.where((a) => a.id == st).firstOrNull?.label ?? st,
        numbers: {
          'findings': mine.length,
          'findings_open': mine.where((f) => f.status == 'new').length,
          'rejected_messages': _rejectedTotal - _repRejected0,
          'battery_handoffs': handoffN - _repHandoffs0,
        },
      );
      onChange?.call();
    }
    if (cur != null && !report.recording) {
      final by = '${mission!['by'] ?? ''}';
      report.start(cur, activeMission?.title ?? cur, by.isEmpty ? 'unknown' : display(by).replaceAll(' (me)', ''),
          _clockText(), events);
      _repRejected0 = _rejectedTotal;
      _repHandoffs0 = handoffN;
    }
    if (report.recording) {
      report.sample({
        for (final d in droneViews())
          if (d['status'] == 'alive')
            '${d['name']}': [
              if (d['role'] == 'leader') 'Leader',
              if ('${d['task_role']}'.isNotEmpty && d['task_role'] != 'standby')
                '${d['task_role']}'[0].toUpperCase() + '${d['task_role']}'.substring(1),
            ].join(' + '),
      });
    }
  }

  /// Preflight checks for the Console (preflight.dart). The leader knows every
  /// control link; a follower only its own.
  List<CheckRow> preflightRows() {
    final t = now();
    final rows = droneViews().where((d) => d['status'] == 'alive');
    final devices = [
      for (final d in rows)
        PreDevice(
          name: '${d['name']}',
          platform: '${d['platform']}',
          battery: ((d['live'] as Map?)?['battery'] as num?)?.toInt() ?? 100,
          charging: (d['live'] as Map?)?['charging'] == true,
          tempDc: ((d['live'] as Map?)?['temp_dc'] as num?)?.toInt(),
          thermal: '${(d['live'] as Map?)?['thermal'] ?? 'none'}',
          linked: d['id'] == leader
              ? true
              : isLeader
              ? sessions[d['id']]?.isClosed == false
              : d['id'] == id
              ? (link != null && !link!.isClosed)
              : null,
        ),
    ];
    return preflight(
      devices: devices,
      plan: planDevices(),
      lib: missions,
      leaderName: leader.isEmpty || !(leader == id || peers.peers[leader]?.status(t) == 'alive')
          ? ''
          : display(leader).replaceAll(' (me)', ''),
    );
  }

  void _stateStep() {
    if (!running || !isLeader) return;
    _updateRelays(now());
    _refreshSos(now());
    if (sessions.isEmpty) return;
    stateVersion++;
    final raw = seal('state', {
      'version': stateVersion,
      'leader': id,
      'drones': droneViews(includeSelfFlag: false),
      'mission': _missionShared,
      'tasks': table.toJson(),
      'findings': findings.toJson(now: now()),
      'relays': relays.toList(),
      if (notes.notes.isNotEmpty) 'notes': notes.toState(now()),
      if (lastMigrationMs != null) 'migration': {'ms': lastMigrationMs, 'what': lastMigration},
      if (handoffN > 0) 'handoff': {'n': handoffN, 'text': lastHandoff},
    });
    for (final s in sessions.values.toList()) {
      s.send(raw);
    }
  }

  // ------------------------------------------------------ follower side (WS)
  void _onState(Map<String, dynamic> env, String ip) {
    final body = _body(env);
    final from = env['from'] as String;
    if (from != leader) {
      final announced = body['leader'];
      _considerAnnouncement(env['term'] as int, announced is String ? announced : '', from);
      if (from != leader) return;
    }
    final t = now();
    leaderHeard = t;
    stateCache = body;
    final rl = body['relays'];
    if (rl is List) {
      relays
        ..clear()
        ..addAll([for (final r in rl) '$r']);
    }
    _adoptMission(body, t);
    notes.adopt(body['notes'], t);
    _seeNotes(t);
    // Learn about drones the leader hears but we don't (e.g. broadcast blocked, browsers).
    final drones = body['drones'];
    if (drones is! List) return;
    for (final row in drones) {
      // The leader's own row too: a browser hears no UDP beacons, so `state` is
      // the only way it learns the leader (without it, the leader looks lost).
      if (row is! Map || row['id'] is! String || row['id'] == id) continue;
      // Don't resurrect drones the leader already lost (ghosts).
      if (row['status'] != 'alive' && !peers.peers.containsKey(row['id'])) continue;
      final (peer, created) = peers.upsert(row['id'] as String);
      if (created) {
        peer.manifest = {
          'name': row['name'] ?? '',
          'platform': row['platform'] ?? '?',
          'live': row['live'] is Map ? row['live'] : <String, Object?>{},
          'leader_eligible': row['eligible'] == true,
          'tools': row['tools'] is List ? row['tools'] : const <Object?>[],
        };
        peer.ip = row['ip'] is String ? row['ip'] as String : '';
        peer.port = row['port'] is int ? row['port'] as int : 0;
        log('peer', 'Learned of ${peer.name} from the leader');
      } else if (t - peer.heardDirect > 3 && row['live'] is Map) {
        // Only known through the leader (browsers): keep battery/role data fresh.
        peer.manifest = {...peer.manifest, 'live': row['live']};
      }
      if (row['status'] == 'alive') peer.heardViaLeader = t;
    }
  }

  /// Log each new horde message once; pop it up when fresh and not ours.
  void _seeNotes(double t) {
    for (final (name, text, popup) in notes.fresh(t, id)) {
      log('note', '$name to the horde: $text');
      if (popup) onNote?.call(name, text);
    }
  }

  void _onWelcome(Map<String, dynamic> env) {
    final body = _body(env);
    if (body['ok'] == true) return;
    final redirect = body['redirect'];
    if (redirect is String && redirect.isNotEmpty) _redirect = redirect;
    log('info', '${display(env['from'] as String)} is not the leader; following redirect $redirect');
  }

  /// IPs that also get every beacon by unicast, on top of the broadcast:
  /// the join-string seeds plus every peer we have heard (DEVELOPMENT_NOTES.md D10).
  /// Some phones (Oppo/ColorOS) drop *incoming* broadcast even with a
  /// MulticastLock; unicast still reaches them, so a drone that hears such a
  /// phone's broadcast answers it directly. Duplicates are deduped on receive.
  List<String> _unicastTargets() {
    final ips = <String>{
      for (final s in seeds) s.split(':').first,
      for (final p in peers.peers.values)
        if (p.ip.isNotEmpty && !p.ip.startsWith('127.')) p.ip,
    };
    return ips.toList();
  }

  (String, String, int)? _wantedLinkTarget() {
    if (isLeader) return null;
    if (leader.isNotEmpty) {
      final p = peers[leader];
      if (p != null && p.port != 0 && p.ip.isNotEmpty) return (leader, p.ip, p.port);
    }
    if (!transport.canServe) {
      // Browser: no beacons. Use a redirect, else the first seed, to find the mesh.
      final target = _redirect.isNotEmpty ? _redirect : (seeds.isNotEmpty ? seeds.first : '');
      final parts = target.split(':');
      if (parts.length == 2) return ('?', parts[0], int.tryParse(parts[1]) ?? controlPort);
    }
    return null;
  }

  Future<void> _recoverWifi() async {
    final recover = onWifiRecover;
    if (recover == null) return;
    if (await recover()) {
      log('peer', 'Link to the leader lost while its beacons arrive: reconnecting Wi-Fi automatically', 'warn');
    }
  }

  Future<void> _linkStep() async {
    if (!running) return;
    final target = _wantedLinkTarget();
    if (target?.$1 != _failTarget) {
      _linkFails = 0; // another leader (or none, or we lead): count afresh
      linkTrouble = '';
      _failTarget = target?.$1;
    }
    final current = link;
    if (current != null && (target != _linkTarget || current.isClosed)) {
      await current.close();
      link = null;
      _dropAsks(); // goals in flight can't get a reply over the old link: rules now
    }
    if (link == null && target != null && !_connecting) {
      _connecting = true;
      final conn = await transport.connect(target.$2, target.$3);
      _connecting = false;
      if (conn == null && running && transport.canServe) {
        _linkFails++;
        if (_linkFails >= 3 && _linkFails % 30 == 3) unawaited(_recoverWifi());
        if (_linkFails == 3) {
          // Seen on the Oppo A11k: it ignores broadcast, ARP requests included, so once
          // a phone's ARP entry for it expires the two can no longer reach each other
          // over TCP while UDP broadcast still works. A Wi-Fi reconnect announces it again.
          linkTrouble = "Can't reach the leader ${display(target.$1)} over Wi-Fi, though its beacons arrive. "
              'Turn Wi-Fi off and on on this phone. If it keeps happening, the router blocks '
              'phone-to-phone traffic: use a phone hotspot.';
          log('peer', linkTrouble, 'warn');
          onChange?.call();
        }
      }
      if (conn != null && running) {
        if (linkTrouble.isNotEmpty) {
          log('peer', 'Connected to the leader ${display(target.$1)} again');
          linkTrouble = '';
          onChange?.call();
        }
        _linkFails = 0;
        link = conn;
        _linkTarget = target;
        conn.listen((text) => _onWsMessage(text, conn), () => _linkClosed(target.$1));
        conn.send(seal('hello', {'manifest': manifest(), 'port': port, 'uptime_s': uptimeS()}));
      }
    }
    link?.send(seal('heartbeat', {'live': profile.live, 'uptime_s': uptimeS(), 'tasks': runner.runningList()}));
  }

  /// The control link to the leader closed. A crashed leader's phone closes its
  /// sockets at once, so this is the earliest sign of a crash: elect after
  /// [linkLostGraceS] instead of the full 3 s, unless the leader is heard again
  /// (a beacon resets the clock). Phone test: kill failover max was 3.8 s.
  void _linkClosed(String who) {
    if (!running || isLeader || who != leader) return;
    final soon = now() - (leaderTimeoutS - linkLostGraceS);
    if (leaderHeard > soon) {
      _heardBeforeDrop = leaderHeard;
      leaderHeard = soon;
      _linkDroppedAt = now();
    }
  }

  double? _linkDroppedAt; // when the leader's connection closed (cleared when it is heard)
  double _heardBeforeDrop = 0; // last real contact with the leader before that

  static const double linkLostGraceS = 1.5;

  // ---------------------------------------------------------------- beacons
  Future<void> _beacon() async {
    if (!running) return;
    if (_beaconCount % 5 == 0) await profile.refresh();
    _beaconCount++;
    _drainStep(now());
    final raw = seal('beacon', {'manifest': manifest(), 'port': port, 'leader': leader, 'uptime_s': uptimeS()});
    transport.sendDatagram(_bytes(raw), _unicastTargets());
  }

  // -------------------------------------------------------------- dashboard
  /// Read-only snapshot for the dashboard /view feed (unsigned, DEVELOPMENT_NOTES.md D8).
  Map<String, Object?> view() {
    final drones = droneViews();
    final online = drones.where((d) => d['status'] == 'alive').length;
    return {
      'me': id,
      'name': name,
      'mesh': mesh,
      'term': term,
      'leader': leader,
      'drones': drones,
      'mission': _missionShared,
      // Display text from the mission file, so the dashboard needs no YAML.
      if (activeMission != null)
        'mission_info': {
          'title': activeMission!.title,
          'goal': activeMission!.goal,
          'actions': [for (final a in activeMission!.actions) {'id': a.id, 'label': a.label}],
        },
      'tasks': table.toJson(),
      'findings': findings.toJson(),
      'metrics': {
        'online': online,
        'rejected': rejected.values.fold<int>(0, (a, b) => a + b),
        'rejected_by': rejected,
        'other_hordes': otherHordes, // same Wi-Fi, different horde: ignored, not counted as attacks
        'last_failover_ms': lastFailoverMs,
        'last_migration_ms': lastMigrationMs,
        'last_migration': lastMigration,
        'last_handoff': lastHandoff,
        'handoff_n': handoffN,
        'term': term,
        'stale_results': staleResults,
        'has_report': report.last != null, // dashboard shows /report.txt + .csv links
        ...missionMetrics(),
      },
      'events': [for (final e in events.recent(60)) e.toJson()],
    };
  }

  /// Real pipeline numbers from every drone's live values (ints, x10 for fps).
  Map<String, Object?> missionMetrics() {
    var det10 = 0, cam10 = 0, dropped = 0, inFrames = 0, camImages = 0;
    int? brainInfer;
    for (final d in droneViews()) {
      if (d['status'] != 'alive') continue;
      final live = (d['live'] as Map?) ?? const {};
      det10 += (live['det_fps10'] as num?)?.toInt() ?? 0;
      cam10 += (live['cam_fps10'] as num?)?.toInt() ?? 0;
      dropped += (live['frames_dropped'] as num?)?.toInt() ?? 0;
      inFrames += (live['frames_in'] as num?)?.toInt() ?? 0;
      camImages += (live['cam_images'] as num?)?.toInt() ?? 0;
      if (d['task_role'] == 'brain') brainInfer = (live['infer_ms'] as num?)?.toInt();
    }
    final last = findings.items.where((f) => f.brainMs != null).firstOrNull;
    return {
      'det_fps10': det10,
      'cam_fps10': cam10,
      'frames_in': inFrames,
      'cam_images': camImages,
      'frames_dropped': dropped,
      'brain_infer_ms': brainInfer,
      'findings': findings.items.length,
      'last_brain_ms': last?.brainMs,
    };
  }

  /// Small snapshot for GET /api/state (tools/devmesh.py failover test).
  /// Same shape in drone_py/hordeos_drone/drone.py api_state().
  /// For the phone torture test (tools/devmesh.py): what the leader has
  /// scheduled and found. Served only through the localhost test hooks.
  Map<String, Object?> devStatus() => {
        ...apiState(),
        'mission': mission?['id'],
        'tasks': [
          for (final x in table.all)
            {'id': x.id, 'tool': x.tool, 'assigned': x.assigned, 'status': x.status, 'attempt': x.attempt},
        ],
        'findings': [
          for (final f in findings.items)
            {'id': f.id, 'label': f.label, 'source': f.source, 'hits': f.hits, 'status': f.status, 'by': f.actionBy},
        ],
        'alive': [for (final p in peers.alive(now())) p.id],
      };

  Map<String, Object?> apiState() => {
        'me': id,
        'name': name,
        'mesh_name': 'HORDE-${mesh.substring(0, 4).toUpperCase()}',
        // For tools/devmesh.py (demo-reset checklist, soak): what this drone lends and its health.
        'consent': profile.consent,
        'battery': profile.live['battery'],
        'charging': profile.live['charging'],
        'tte_s': profile.live['tte_s'],
        'hw': profile.hw, // hardware + sensor list (item 14 check)
        'role': roleOf(id).$1,
        'live': profile.live, // fps, dropped frames, temperature... (make soak)
        'term': term,
        'leader': leader,
        'leader_name': leader.isEmpty ? '' : display(leader).replaceAll(' (me)', ''),
        'last_failover_ms': lastFailoverMs,
        'last_migration_ms': lastMigrationMs,
        'last_migration': lastMigration,
        // Follower: control connection to the leader is up (false + beacons = Wi-Fi isolation).
        'linked': isLeader || (link != null && !link!.isClosed),
        'peers': [
          for (final d in droneViews(includeSelfFlag: false))
            if (d['id'] != id) {'id': d['id'], 'name': d['name'], 'role': d['role'], 'status': d['status'], 'ip': d['ip']},
        ],
      };
}

const int maxFrameBytes = 200 * 1024; // DEVELOPMENT_NOTES.md section 5: frame <= 200 KB, never queued
const int frameHeaderBytes = 16; // task id hash (8) + frame number (4) + reserved (4)

/// Eyes -> Brain frame link (remote WebSocket or in-process).
class FrameLink {
  FrameLink.remote(this.target, WsConn this._conn) : _local = null;
  FrameLink.local(this.target, void Function(Uint8List) this._local) : _conn = null;

  final String target; // drone id of the Brain
  final WsConn? _conn;
  final void Function(Uint8List)? _local;

  bool get isClosed => _conn?.isClosed ?? false;
  void send(Uint8List frame) => _local != null ? _local(frame) : _conn!.sendBytes(frame);
  Future<void> close() async => _conn?.close();
}

/// Leader side of one goal being understood (D25).
class _AiJob {
  _AiJob(this.asker, this.text);
  final String asker;
  final String text;
  final Set<String> tried = {};
  String? target;
  Timer? timer;
}
