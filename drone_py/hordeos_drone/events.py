"""Event log: a ring buffer the UI and dashboard show (newest first)."""

import time
from collections import deque

MAX_EVENTS = 500


class EventLog:
    def __init__(self, on_event=None):
        self._events: deque = deque(maxlen=MAX_EVENTS)
        self._n = 0
        self._t0 = time.monotonic()
        self.on_event = on_event  # optional callback(event dict), e.g. print to console

    def add(self, kind: str, text: str, level: str = "info", drone: str = "") -> dict:
        """kind: election | peer | security | info. level: info | warn | alert."""
        self._n += 1
        event = {"n": self._n, "t_ms": int((time.monotonic() - self._t0) * 1000),
                 "kind": kind, "level": level, "text": text, "drone": drone}
        self._events.append(event)
        if self.on_event:
            self.on_event(event)
        return event

    def recent(self, limit: int = 60) -> list[dict]:
        return list(self._events)[-limit:]

    def all(self) -> list[dict]:
        return list(self._events)
