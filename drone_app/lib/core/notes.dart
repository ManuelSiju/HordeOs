// Horde messages (Console "Message"): a short text for every phone. The sender
// hands it to the leader (signed `note`), the leader keeps the last few with its
// own clock time and shares them in `state` (`notes`, age in seconds, no wall
// clock). Every phone keeps a copy too, so a new leader after failover still has
// them, and shows each id once: a pop-up when it is fresh and not its own.

class NoteBoard {
  static const maxChars = 200;
  static const keep = 5;
  static const popupS = 30; // older than this when first seen: logged only

  static const minGapS = 3.0; // per sender: one phone can't flood every screen

  final List<Map<String, Object?>> notes = [];
  final Set<String> _seen = {};
  final Map<String, double> _lastFrom = {};

  /// Leader: accept a message from a member. False = ignored (empty, too long, repeat).
  bool add(String id, String from, String name, String text, double t) {
    final clean = text.trim();
    if (id.isEmpty || clean.isEmpty || clean.length > maxChars || notes.any((n) => n['id'] == id)) return false;
    final last = _lastFrom[from];
    if (last != null && t - last < minGapS) return false;
    _lastFrom[from] = t;
    _put({'id': id, 'from': from, 'name': name, 'text': clean, 't': t});
    return true;
  }

  /// Follower: messages from the leader's `state`, re-timed on our own clock.
  void adopt(Object? list, double t) {
    if (list is! List) return;
    for (final n in list) {
      if (n is! Map || n['id'] is! String || n['text'] is! String) continue;
      if (notes.any((x) => x['id'] == n['id'])) continue;
      final age = n['age_s'] is int ? n['age_s'] as int : 0;
      _put({'id': n['id'], 'from': '${n['from'] ?? ''}', 'name': '${n['name'] ?? '?'}', 'text': n['text'], 't': t - age});
    }
  }

  void _put(Map<String, Object?> n) {
    notes.add(n);
    if (notes.length > keep) notes.removeAt(0);
  }

  /// For `state`.
  List<Map<String, Object?>> toState(double now) => [
    for (final n in notes)
      {'id': n['id'], 'from': n['from'], 'name': n['name'], 'text': n['text'], 'age_s': (now - (n['t'] as double)).round()},
  ];

  /// Messages not handled yet: (name, text, popup). Each id is returned once.
  List<(String, String, bool)> fresh(double t, String myId) => [
    for (final n in notes)
      if (_seen.add(n['id'] as String))
        (n['from'] == myId ? 'You' : '${n['name']}', '${n['text']}', n['from'] != myId && t - (n['t'] as double) <= popupS),
  ];
}
