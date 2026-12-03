// Peer table. Times are seconds on this drone's monotonic clock (never wall clock).

import 'election.dart';

const double suspectS = leaderTimeoutS; // no news for 3 s -> suspect (not alive)
const double deadS = 10; // 10 s -> dead (greyed out)
const double forgetS = 30; // 30 s -> removed

class Peer {
  Peer(this.id);

  final String id;
  Map<String, Object?> manifest = {};
  String ip = '';
  int port = 0;
  int uptimeS = 0;
  int term = 0;
  String leader = '';
  double heardDirect = -1e9; // last beacon / WS message from the peer itself
  double heardViaLeader = -1e9; // leader's state said it is alive

  String get name {
    final n = manifest['name'];
    return n is String && n.isNotEmpty ? n : (id.length > 8 ? id.substring(0, 8) : id);
  }

  Map<String, Object?> get live {
    final l = manifest['live'];
    return l is Map ? l.cast<String, Object?>() : <String, Object?>{};
  }

  double heard() => heardDirect > heardViaLeader ? heardDirect : heardViaLeader;

  String status(double now) {
    final age = now - heard();
    if (age < suspectS) return 'alive';
    return age < deadS ? 'suspect' : 'dead';
  }

  Candidate candidate() => Candidate(
        id: id,
        name: name,
        platform: (manifest['platform'] as String?) ?? 'android',
        leaderEligible: manifest['leader_eligible'] == true,
        live: live,
        uptimeS: uptimeS,
      );
}

class PeerTable {
  final Map<String, Peer> peers = {};

  Peer? operator [](String id) => peers[id];

  /// Returns the peer and whether it was just created.
  (Peer, bool) upsert(String id) {
    final existing = peers[id];
    if (existing != null) return (existing, false);
    final peer = Peer(id);
    peers[id] = peer;
    return (peer, true);
  }

  List<Peer> alive(double now) => peers.values.where((p) => p.status(now) == 'alive').toList();

  List<Peer> expire(double now) {
    final gone = peers.values.where((p) => now - p.heard() > forgetS).toList();
    for (final p in gone) {
      peers.remove(p.id);
    }
    return gone;
  }

  /// The peer said goodbye: dead now (not alive, greyed out), forgotten after
  /// the usual [forgetS] so its name stays in the map and the log meanwhile.
  void markGone(String id, double now) {
    final p = peers[id];
    if (p != null) {
      p.heardDirect = now - deadS;
      p.heardViaLeader = now - deadS;
    }
  }
}
