// Leader and Brain scores (CLAUDE.md section 6) in integer milli-units 0..1000.
// Line-by-line port of drone_py/hordeos_drone/scores.py; checked by
// test/election_vectors_test.dart. Integer maths only, so results match
// Python and JavaScript exactly. `~/` is Dart's integer division.

const Map<String, int> thermalScore = {
  'none': 1000,
  'light': 800,
  'moderate': 500,
  'severe': 200,
  'critical': 0,
  'emergency': 0,
  'shutdown': 0,
};

int _clamp(int v, int lo, int hi) => v < lo ? lo : (v > hi ? hi : v);

int _int(Map<String, Object?> live, String name, int fallback) {
  final v = live[name];
  return v is int ? v : fallback;
}

int sEnergy(Map<String, Object?> live) {
  if (live['charging'] == true) return 1000;
  final battery = _clamp(_int(live, 'battery', 0), 0, 100);
  return battery < 15 ? 0 : battery * 10;
}

int sUptime(int uptimeS) {
  final minutes = (uptimeS < 0 ? 0 : uptimeS) ~/ 60;
  return (minutes > 10 ? 10 : minutes) * 100;
}

int sLink(Map<String, Object?> live) => _clamp(_int(live, 'link', 50), 0, 100) * 10;

int sIdle(Map<String, Object?> live) => (100 - _clamp(_int(live, 'load_pct', 0), 0, 100)) * 10;

int sSpeed(Map<String, Object?> live) {
  final ms = _int(live, 'infer_ms', 1000);
  final s = 100000 ~/ (ms > 100 ? ms : 100);
  return s > 1000 ? 1000 : s;
}

int sThermal(Map<String, Object?> live) => thermalScore[live['thermal'] ?? 'none'] ?? 0;

/// Stability (D11): 500 if still (no movement for 60 s), + 500 if charging.
int sStable(Map<String, Object?> live) => (live['still'] == true ? 500 : 0) + (live['charging'] == true ? 500 : 0);

/// A person is using this phone (D16): its owner touched the app in the last
/// 10 min and the app is on screen. Added on top of the 0..1000 score, more than
/// the preemption margin (200), so a phone with someone behind it leads (after the
/// usual 10 s hold) over one nobody is watching. Only a preference: with nobody
/// attending, the plain score decides.
const int attendedBonus = 300;

/// Filming profile (D20): `make demo-reset` pins the leader on one phone
/// (`live.pinned`). Bigger than any other score, so that phone wins every
/// election it is eligible for; it still fails over like any leader when it
/// dies, drains or leaves.
const int pinBonus = 2000;

int leaderScore(Map<String, Object?> live, int uptimeS) =>
    (35 * sEnergy(live) + 25 * sUptime(uptimeS) + 20 * sLink(live) + 10 * sIdle(live) + 10 * sStable(live)) ~/ 100 +
    (live['attended'] == true ? attendedBonus : 0) +
    (live['pinned'] == true ? pinBonus : 0);

int brainScore(Map<String, Object?> live) =>
    (40 * sSpeed(live) + 25 * sEnergy(live) + 15 * sThermal(live) + 10 * sLink(live) + 10 * sIdle(live)) ~/ 100;
