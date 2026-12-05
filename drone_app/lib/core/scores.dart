// Leader and Brain scores (docs/OWNER_GUIDE.md "Election, scores and roles") in integer milli-units 0..1000.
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

/// Spec: RAM (8 GB = full), CPU cores (8 = full) and measured speed, averaged.
/// Unknown RAM or cores count as half.
int sSpec(Map<String, Object?> live) {
  final ram = live['ram_gb'];
  final cores = live['cores'];
  final r = ram is int && ram > 0 ? (ram > 8 ? 8 : ram) * 125 : 500;
  final c = cores is int && cores > 0 ? (cores > 8 ? 8 : cores) * 125 : 500;
  return (r + c + sSpeed(live)) ~/ 3;
}

/// Heat: the worse of Android's thermal status and battery temperature
/// (`temp_dc`, °C x10): full at 35 °C or cooler, zero at 45 °C.
int sHeat(Map<String, Object?> live) {
  final status = sThermal(live);
  final dc = live['temp_dc'];
  if (dc is! int) return status;
  final t = _clamp((450 - dc) * 10, 0, 1000);
  return t < status ? t : status;
}

/// Not in someone's hand: 500 if still (no movement for 60 s; fixed devices say
/// still) + 500 if the screen is off. A phone lying untouched makes a steady leader.
int sHands(Map<String, Object?> live) =>
    (live['still'] == true ? 500 : 0) + (live['screen_off'] == true ? 500 : 0);

/// Weights and election constants from config/scoring.yaml. [defaults] equal the
/// file (test/scoring_test.dart checks it), so a drone that can't read the file
/// still scores like everyone else. Weights are whole percent (integer maths).
class ScoringConfig {
  const ScoringConfig({required this.leader, required this.brain, required this.hysteresisS,
      required this.preemptMargin, required this.pinBonus});

  final Map<String, int> leader; // energy, spec, thermal, link, idle (percent)
  final Map<String, int> brain; // speed, energy, thermal, link, load, stable (percent)
  final int hysteresisS;
  final int preemptMargin;
  final int pinBonus;

  static const ScoringConfig defaults = ScoringConfig(
    leader: {'energy': 35, 'spec': 25, 'thermal': 15, 'link': 15, 'idle': 10},
    brain: {'speed': 40, 'energy': 20, 'thermal': 15, 'link': 10, 'load': 5, 'stable': 10},
    hysteresisS: 10,
    preemptMargin: 200,
    pinBonus: 2000,
  );

  /// Parse the YAML file's maps (already decoded). Throws [FormatException] when
  /// weights are missing or don't add up to 1.0.
  static ScoringConfig fromMaps(Map<Object?, Object?> doc) {
    Map<String, int> weights(String section, List<String> keys) {
      final m = doc[section];
      if (m is! Map) throw FormatException('no $section section');
      final out = <String, int>{};
      for (final k in keys) {
        final v = m[k];
        if (v is! num) throw FormatException('$section.$k missing');
        out[k] = (v * 100).round();
      }
      final sum = out.values.fold<int>(0, (a, b) => a + b);
      if (sum != 100) throw FormatException('$section weights add up to ${sum / 100}, not 1.0');
      return out;
    }

    final e = doc['election'] is Map ? doc['election'] as Map : const {};
    int num0(String k, int d) => e[k] is num ? (e[k] as num).round() : d;
    return ScoringConfig(
      leader: weights('leader', const ['energy', 'spec', 'thermal', 'link', 'idle']),
      brain: weights('brain', const ['speed', 'energy', 'thermal', 'link', 'load', 'stable']),
      hysteresisS: num0('hysteresis_s', 10),
      preemptMargin: num0('preempt_margin', 200),
      pinBonus: num0('pin_bonus', 2000),
    );
  }
}

/// The scoring in use (app start loads config/scoring.yaml into it).
ScoringConfig scoring = ScoringConfig.defaults;

/// Leader score parts, 0..1000 each, for the score and its on-screen reason.
Map<String, int> leaderParts(Map<String, Object?> live) => {
      'energy': sEnergy(live),
      'spec': sSpec(live),
      'thermal': sHeat(live),
      'link': sLink(live),
      'idle': sHands(live),
    };

int leaderScore(Map<String, Object?> live, int uptimeS) {
  final parts = leaderParts(live);
  var sum = 0;
  scoring.leader.forEach((k, w) => sum += w * (parts[k] ?? 0));
  return sum ~/ 100 + (live['pinned'] == true ? scoring.pinBonus : 0);
}

int brainScore(Map<String, Object?> live) {
  final parts = {
    'speed': sSpeed(live),
    'energy': sEnergy(live),
    'thermal': sHeat(live),
    'link': sLink(live),
    'load': sIdle(live),
    'stable': sHands(live), // a Brain lying still is less likely to walk off mid-task
  };
  var sum = 0;
  scoring.brain.forEach((k, w) => sum += w * (parts[k] ?? 0));
  return sum ~/ 100;
}
