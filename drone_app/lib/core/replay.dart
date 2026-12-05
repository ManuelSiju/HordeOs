// Per-sender anti-replay window (DEVELOPMENT_NOTES.md D5). Line-by-line port of
// drone_py/hordeos_drone/replay.py. A Set is used instead of a 64-bit mask
// because bit operations are 32-bit when compiled to JavaScript.

const int replayWindow = 64;

class ReplayWindow {
  int top = -1;
  final Set<int> seen = {};

  bool accept(int seq) {
    if (seq > top) {
      top = seq;
      seen.add(seq);
      final floor = top - replayWindow;
      seen.removeWhere((s) => s <= floor);
      return true;
    }
    if (seq <= top - replayWindow || seen.contains(seq)) return false;
    seen.add(seq);
    return true;
  }
}

class ReplayGuard {
  final Map<String, ReplayWindow> _windows = {};

  bool accept(String sender, int seq) => _windows.putIfAbsent(sender, ReplayWindow.new).accept(seq);

  void forget(String sender) => _windows.remove(sender);
}
