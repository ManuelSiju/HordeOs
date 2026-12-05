"""Per-sender anti-replay window (IPsec style, see DEVELOPMENT_NOTES.md D5).

Accept a seq if it is newer than anything seen, or within the last WINDOW
numbers and not seen before. Everything else is a replay.
A plain set is used instead of a bitmask so the Dart port (which also runs
in JavaScript, where bit ops are 32-bit) can be a line-by-line copy.
"""

WINDOW = 64


class ReplayWindow:
    def __init__(self):
        self.top = -1
        self.seen: set[int] = set()

    def accept(self, seq: int) -> bool:
        if seq > self.top:
            self.top = seq
            self.seen.add(seq)
            floor = self.top - WINDOW
            self.seen = {s for s in self.seen if s > floor}
            return True
        if seq <= self.top - WINDOW or seq in self.seen:
            return False
        self.seen.add(seq)
        return True


class ReplayGuard:
    """One window per sender UUID."""

    def __init__(self):
        self._windows: dict[str, ReplayWindow] = {}

    def accept(self, sender: str, seq: int) -> bool:
        window = self._windows.get(sender)
        if window is None:
            window = self._windows[sender] = ReplayWindow()
        return window.accept(seq)

    def forget(self, sender: str) -> None:
        self._windows.pop(sender, None)
