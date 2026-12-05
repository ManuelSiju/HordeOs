// Event log: ring buffer shown newest-first by the UI and dashboard.

import 'dart:collection';

const int maxEvents = 500;

class HordeEvent {
  HordeEvent(this.n, this.tMs, this.kind, this.level, this.text, this.drone);
  final int n;
  final int tMs;
  final String kind; // election | peer | security | info
  final String level; // info | warn | alert
  final String text;
  final String drone;

  Map<String, Object?> toJson() =>
      {'n': n, 't_ms': tMs, 'kind': kind, 'level': level, 'text': text, 'drone': drone};
}

class EventLog {
  EventLog({this.onEvent});

  final void Function(HordeEvent)? onEvent;
  final Queue<HordeEvent> _events = Queue();
  final Stopwatch _clock = Stopwatch()..start();
  int _n = 0;

  HordeEvent add(String kind, String text, {String level = 'info', String drone = ''}) {
    _n++;
    final e = HordeEvent(_n, _clock.elapsedMilliseconds, kind, level, text, drone);
    _events.addLast(e);
    while (_events.length > maxEvents) {
      _events.removeFirst();
    }
    onEvent?.call(e);
    return e;
  }

  List<HordeEvent> recent([int limit = 60]) {
    final all = _events.toList();
    return all.length <= limit ? all : all.sublist(all.length - limit);
  }

  List<HordeEvent> get all => _events.toList();

  /// This log's clock (ms since start) and the last event number: mission reports.
  int get nowMs => _clock.elapsedMilliseconds;
  int get lastN => _n;
}
