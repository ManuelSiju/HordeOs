"""Peer table. Times are local time.monotonic() values, never wall clock."""

from dataclasses import dataclass, field

from .election import LEADER_TIMEOUT_S, Candidate

SUSPECT_S = LEADER_TIMEOUT_S  # no news for 3 s -> suspect (not counted as alive)
DEAD_S = 10                   # 10 s -> dead (greyed out)
FORGET_S = 30                 # 30 s -> removed


@dataclass
class Peer:
    id: str
    manifest: dict = field(default_factory=dict)
    ip: str = ""
    port: int = 0
    uptime_s: int = 0
    term: int = 0
    leader: str = ""
    heard_direct: float = 0.0     # last beacon / WS message from the peer itself
    heard_via_leader: float = 0.0  # leader's state said it is alive

    @property
    def name(self) -> str:
        return self.manifest.get("name") or self.id[:8]

    def heard(self) -> float:
        return max(self.heard_direct, self.heard_via_leader)

    def status(self, now: float) -> str:
        age = now - self.heard()
        if age < SUSPECT_S:
            return "alive"
        return "suspect" if age < DEAD_S else "dead"

    def candidate(self) -> Candidate:
        m = self.manifest
        return Candidate(id=self.id, name=self.name, platform=m.get("platform", "python"),
                         leader_eligible=m.get("leader_eligible") is True,
                         live=m.get("live", {}) if isinstance(m.get("live"), dict) else {},
                         uptime_s=self.uptime_s)


class PeerTable:
    def __init__(self):
        self.peers: dict[str, Peer] = {}

    def get(self, drone_id: str) -> Peer | None:
        return self.peers.get(drone_id)

    def upsert(self, drone_id: str) -> tuple[Peer, bool]:
        """Return (peer, created)."""
        peer = self.peers.get(drone_id)
        if peer is not None:
            return peer, False
        peer = self.peers[drone_id] = Peer(id=drone_id)
        return peer, True

    def alive(self, now: float) -> list[Peer]:
        return [p for p in self.peers.values() if p.status(now) == "alive"]

    def expire(self, now: float) -> list[Peer]:
        gone = [p for p in self.peers.values() if now - p.heard() > FORGET_S]
        for p in gone:
            del self.peers[p.id]
        return gone

    def mark_gone(self, drone_id: str) -> None:
        """Peer said goodbye: make it dead right away."""
        peer = self.peers.get(drone_id)
        if peer is not None:
            peer.heard_direct = peer.heard_via_leader = -1e9
