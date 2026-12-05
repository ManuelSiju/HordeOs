// Predictive handoff (pure Dart, unit-tested in test/drain_test.dart).
//
// A phone that is about to die or overheat should hand its work over while it
// still works, instead of failing and waiting for leases to expire. Every drone
// predicts this for itself from what it measures:
//
// - battery: the time between whole-percent drops, smoothed (EMA). Phones only
//   report whole percents, so the rate is learnt from the second drop on (the
//   first drop ends a partial interval). If no drop comes for longer than the
//   learnt interval the rate is clearly lower now: it is capped by
//   1 % / (time since the last drop). Predicted empty = battery % / rate.
// - heat: battery temperature (all Android phones report it), sampled every
//   [tempEveryS] s, rise rate smoothed (EMA). Predicted throttle = time to reach
//   [throttleC]. Android's own thermal status "severe" or worse = throttling now.
//
// Times are seconds on the drone's monotonic clock (no wall clock). The values
// go into `live` as ints (DEVELOPMENT_NOTES.md D2): tte_s (to empty), ttt_s (to throttle).
// A debug trigger [simulate] fakes a fast drain for filming; it is marked as
// simulated wherever it shows up.

import 'dart:math' as math;

class DrainPredictor {
  DrainPredictor({this.alpha = 0.3, this.throttleC = 45, this.tempEveryS = 20});

  final double alpha; // EMA weight of the newest interval
  final int throttleC; // battery temperature (°C) where phones start throttling
  final double tempEveryS;

  // Battery.
  int? _level; // last whole percent seen while discharging
  double? _dropAt; // when it dropped to [_level]
  bool _anchored = false; // seen one drop: the next interval is a whole one
  double? _rate; // %/s, smoothed

  // Heat.
  double? _tempAt;
  int? _tempDc; // tenths of °C
  double? _tempRate; // tenths of °C per second, smoothed
  int _thermalLevel = 0;

  // Debug: simulated drain (start time, seconds to empty at start).
  (double, int)? _sim;

  bool get simulated => _sim != null;

  /// Start (or stop) a fake drain for filming: predicted empty in [startS]
  /// seconds from now, counting down in real time. Runs even on a charger (the
  /// leader phone usually is); only [stopSimulation] ends it.
  void simulate(double t, {int startS = 130}) => _sim = (t, startS);
  void stopSimulation() => _sim = null;

  /// Feed one reading (every few seconds is plenty).
  void sample(double t,
      {required int battery, required bool charging, int? tempDc, String thermal = 'none'}) {
    _thermalLevel = thermalLevels.indexOf(thermal).clamp(0, thermalLevels.length - 1);
    _sampleTemp(t, tempDc);
    if (charging) {
      _level = null;
      _dropAt = null;
      _anchored = false;
      _rate = null;
      return;
    }
    final last = _level;
    if (last == null || battery > last) {
      // First reading, or the level went up without charging (noise): restart the interval.
      _level = battery;
      _dropAt = t;
      _anchored = false;
      return;
    }
    if (battery == last) return;
    final drop = last - battery;
    final dt = t - _dropAt!;
    if (_anchored && dt > 0) {
      final r = drop / dt;
      _rate = _rate == null ? r : alpha * r + (1 - alpha) * _rate!;
    }
    _anchored = true;
    _level = battery;
    _dropAt = t;
  }

  void _sampleTemp(double t, int? tempDc) {
    if (tempDc == null) return;
    final at = _tempAt, last = _tempDc;
    if (at == null || last == null) {
      _tempAt = t;
      _tempDc = tempDc;
      return;
    }
    final dt = t - at;
    if (dt < tempEveryS) return;
    final r = (tempDc - last) / dt;
    _tempRate = _tempRate == null ? r : alpha * r + (1 - alpha) * _tempRate!;
    _tempAt = t;
    _tempDc = tempDc;
  }

  /// Battery %/s now, or null while unknown (charging, fewer than two drops).
  double? rate(double t) {
    final r = _rate, at = _dropAt;
    if (r == null || at == null) return null;
    final since = t - at;
    return since > 0 ? math.min(r, 1 / since) : r;
  }

  /// Predicted seconds until the battery is empty; null when unknown.
  int? tteS(double t, int battery) {
    final s = _sim;
    if (s != null) return math.max(0, s.$2 - (t - s.$1).round());
    final r = rate(t);
    if (r == null || r <= 0) return null;
    return (battery / r).round();
  }

  /// Predicted seconds until the phone throttles from heat; 0 = throttling now
  /// (thermal status severe or worse); null when not heading there.
  int? tttS() {
    if (_thermalLevel >= severe) return 0;
    final temp = _tempDc, r = _tempRate;
    if (temp == null || r == null) return null;
    if (temp >= throttleC * 10) return 0;
    if (r < 0.01) return null; // < 0.6 °C a minute: not heading anywhere soon
    return ((throttleC * 10 - temp) / r).round();
  }

  /// Android PowerManager thermal status names, coolest first.
  static const List<String> thermalLevels = [
    'none', 'light', 'moderate', 'severe', 'critical', 'emergency', 'shutdown' //
  ];
  static const int severe = 3;
}

/// "~2 min", "~45 s": a rounded, human time for a prediction.
String approxTime(int s) {
  if (s < 90) return '~${math.max(5, (s / 5).round() * 5)} s';
  if (s < 3600) return '~${(s / 60).round()} min';
  final h = s / 3600;
  return h < 10 ? '~${h.toStringAsFixed(1)} h' : '~${h.round()} h';
}
