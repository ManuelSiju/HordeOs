// Pure election rules. Port of drone_py/hordeos_drone/election.py (see the
// summary there). No I/O, no clocks.

import 'envelope.dart' show protocolVersion;
import 'scores.dart';

const int tolerance = 50; // allowed disagreement between two drones' views
/// Replace a healthy leader only if beaten by > 0.2 for > 10 s (config/scoring.yaml).
int get preemptMargin => scoring.preemptMargin;
double get preemptHoldS => scoring.hysteresisS.toDouble();
const double leaderTimeoutS = 3; // 3 missed 1 Hz heartbeats
const double claimRoundS = 2; // wait this long for the expected winner, then skip it
const double startupWaitS = 3; // listen for beacons before the first claim
const Set<String> notEligiblePlatforms = {'esp32', 'web'};
const int minLeaderRamGb = 3; // D20: a 2 GB phone runs the horde too slowly to lead
// D20: Android thermal status at or past "moderate" = throttled (drain.dart thermalLevels).
const Set<String> throttledThermal = {'moderate', 'severe', 'critical', 'emergency', 'shutdown'};

class Candidate {
  Candidate({
    required this.id,
    this.name = '',
    this.platform = 'android',
    this.leaderEligible = true,
    Map<String, Object?>? live,
    this.uptimeS = 0,
    this.v = protocolVersion,
  }) : live = live ?? {};

  final String id;
  final String name;
  final String platform;
  final bool leaderEligible;
  final Map<String, Object?> live;
  final int uptimeS;
  final int v;

  int get leaderScore => leaderScoreOf(this);
  int get brainScore => brainScoreOf(live);
}

int leaderScoreOf(Candidate c) => leaderScore(c.live, c.uptimeS);
int brainScoreOf(Map<String, Object?> live) => brainScore(live);

/// Could ever lead: flag set, not ESP32/browser, protocol current.
bool platformOk(Candidate c) =>
    c.leaderEligible && !notEligiblePlatforms.contains(c.platform) && c.v == protocolVersion;

/// Leader-eligible: platform ok, not predicted to fail soon (`live.draining`,
/// drain.dart), at least 3 GB RAM (unknown RAM is not held against it), not
/// thermal-throttled, and battery > 20 % or charging (D20).
bool eligible(Candidate c) {
  if (!platformOk(c)) return false;
  if (c.live['draining'] == true) return false;
  final ram = c.live['ram_gb'];
  if (ram is int && ram > 0 && ram < minLeaderRamGb) return false;
  if (throttledThermal.contains(c.live['thermal'])) return false;
  if (c.live['charging'] == true) return true;
  final battery = c.live['battery'];
  return battery is int && battery > 20;
}

/// Eligible, or (fallback) no known drone is eligible (low battery, small RAM,
/// hot): then the best platform-ok drone leads anyway, so a horde of weak or
/// tired phones still has a leader.
bool canLead(Candidate? c, Iterable<Candidate> pool) {
  if (c == null) return false;
  if (eligible(c)) return true;
  return platformOk(c) && !pool.any(eligible);
}

/// Negative when a ranks before b (higher score, then lower UUID).
int compareRank(Candidate a, Candidate b) {
  final byScore = b.leaderScore.compareTo(a.leaderScore);
  return byScore != 0 ? byScore : a.id.compareTo(b.id);
}

Candidate? expectedWinner(Iterable<Candidate> candidates) {
  final pool = candidates.toList();
  Candidate? best;
  for (final c in pool) {
    if (!canLead(c, pool)) continue;
    if (best == null || compareRank(c, best) < 0) best = c;
  }
  return best;
}

/// True if a should lead instead of b.
bool better(Candidate? a, Candidate? b) {
  if (a == null) return false;
  if (b == null) return true;
  return compareRank(a, b) < 0;
}

class Verdict {
  const Verdict(this.accept, this.reason);
  final bool accept;
  final String reason;
}

String _label(Candidate c) => c.name.isNotEmpty ? c.name : (c.id.length > 8 ? c.id.substring(0, 8) : c.id);

Verdict judgeClaim(Candidate? claimant, Iterable<Candidate> candidates, Candidate? leader, bool leaderAlive) {
  if (claimant == null) return const Verdict(false, 'claimant unknown');
  if (!canLead(claimant, candidates)) return Verdict(false, '${_label(claimant)} is not leader-eligible');
  if (leaderAlive && leader != null && leader.id != claimant.id && canLead(leader, candidates)) {
    if (claimant.leaderScore < leader.leaderScore + preemptMargin - tolerance) {
      return Verdict(false, 'leader ${leader.name} is healthy (${leader.leaderScore} vs ${claimant.leaderScore})');
    }
    return Verdict(true, 'beats leader ${leader.name} by ${claimant.leaderScore - leader.leaderScore}');
  }
  final winner = expectedWinner(candidates);
  if (winner != null && winner.id != claimant.id && claimant.leaderScore + tolerance < winner.leaderScore) {
    return Verdict(false, 'expected ${winner.name} (${winner.leaderScore} vs ${claimant.leaderScore})');
  }
  return Verdict(true, leaderReason(claimant));
}

/// Human-readable reason for an election event, e.g. "best leader score 572, charging".
String leaderReason(Candidate c) {
  final p = leaderParts(c.live);
  final power = c.live['charging'] == true ? 'charging' : 'battery ${c.live['battery'] ?? '?'} %';
  final pin = c.live['pinned'] == true ? ', pinned for filming' : '';
  return 'leader score ${c.leaderScore}: energy ${p['energy']} ($power), spec ${p['spec']}, '
      'thermal ${p['thermal']}, link ${p['link']}, idle ${p['idle']}$pin';
}
