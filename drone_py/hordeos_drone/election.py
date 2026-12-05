"""Pure election rules (docs/OWNER_GUIDE.md "Election, scores and roles"). No I/O, no clocks: drone.py feeds them.

Summary (details in docs/OWNER_GUIDE.md "Election, scores and roles"):
- Every drone computes the same expected winner from the same beacons:
  the eligible candidate with the highest leader score; ties -> lower UUID.
- A drone claims term+1 only when the leader is gone and it is its own
  expected winner.
- Receivers accept a claim if the claimant is eligible and within TOLERANCE of
  their own expected winner (views may differ by one beacon). While a healthy
  leader exists, a claim must beat it by PREEMPT_MARGIN (minus tolerance).
- An announced higher term from a live, eligible leader is always followed
  (rules 3 and 5); that is what guarantees the mesh converges.
- Two leaders in the same term: the better-ranked one stays.
"""

from dataclasses import dataclass, field

from . import PROTOCOL_VERSION
from .scores import CONFIG, brain_score, leader_parts, leader_score

TOLERANCE = 50          # milli-units: allowed disagreement between two views
PREEMPT_MARGIN = CONFIG["preempt_margin"]  # replace a healthy leader only if beaten by > 0.2 ...
PREEMPT_HOLD_S = CONFIG["hysteresis_s"]    # ... for > 10 s (config/scoring.yaml)
LEADER_TIMEOUT_S = 3    # 3 missed 1 Hz heartbeats
CLAIM_ROUND_S = 2       # wait this long for the expected winner before skipping it
STARTUP_WAIT_S = 3      # listen for beacons before the first claim
NOT_ELIGIBLE_PLATFORMS = {"esp32", "web"}
MIN_LEADER_RAM_GB = 3   # D20: a 2 GB phone runs the horde too slowly to lead
# D20: Android thermal status at or past "moderate" = throttled.
THROTTLED_THERMAL = {"moderate", "severe", "critical", "emergency", "shutdown"}


@dataclass
class Candidate:
    id: str
    name: str = ""
    platform: str = "python"
    leader_eligible: bool = True
    live: dict = field(default_factory=dict)
    uptime_s: int = 0
    v: int = PROTOCOL_VERSION

    @property
    def leader_score(self) -> int:
        return leader_score(self.live, self.uptime_s)

    @property
    def brain_score(self) -> int:
        return brain_score(self.live)


def leader_reason(c: Candidate) -> str:
    """Human-readable reason for an election event, e.g.
    'leader score 812: energy 1000 (charging), spec 875, thermal 1000, link 700, idle 500'."""
    p = leader_parts(c.live)
    power = "charging" if c.live.get("charging") else f"battery {c.live.get('battery', '?')} %"
    pin = ", pinned for filming" if c.live.get("pinned") is True else ""
    return (f"leader score {c.leader_score}: energy {p['energy']} ({power}), spec {p['spec']}, "
            f"thermal {p['thermal']}, link {p['link']}, idle {p['idle']}{pin}")


def platform_ok(c: Candidate) -> bool:
    """Could ever lead: flag set, not ESP32/browser, protocol current."""
    return c.leader_eligible and c.platform not in NOT_ELIGIBLE_PLATFORMS and c.v == PROTOCOL_VERSION


def eligible(c: Candidate) -> bool:
    """Leader-eligible: platform ok, not predicted to fail soon (live.draining,
    see drone_app/lib/core/drain.dart), at least 3 GB RAM (unknown RAM is not held
    against it), not thermal-throttled, and battery > 20 % or charging (D20)."""
    if not platform_ok(c):
        return False
    if c.live.get("draining") is True:
        return False
    ram = c.live.get("ram_gb")
    if isinstance(ram, int) and not isinstance(ram, bool) and 0 < ram < MIN_LEADER_RAM_GB:
        return False
    if c.live.get("thermal") in THROTTLED_THERMAL:
        return False
    if c.live.get("charging") is True:
        return True
    battery = c.live.get("battery", 0)
    return isinstance(battery, int) and battery > 20


def can_lead(c: Candidate | None, candidates) -> bool:
    """Eligible, or (fallback) no known drone is eligible (low battery, small RAM,
    hot): then the best platform-ok drone leads anyway, so a horde of weak or
    tired phones still has a leader."""
    if c is None:
        return False
    if eligible(c):
        return True
    return platform_ok(c) and not any(eligible(x) for x in candidates)


def rank_key(c: Candidate) -> tuple:
    """Sort key: best first (highest score, then lowest UUID)."""
    return (-c.leader_score, c.id)


def expected_winner(candidates) -> Candidate | None:
    candidates = list(candidates)
    pool = [c for c in candidates if can_lead(c, candidates)]
    return min(pool, key=rank_key) if pool else None


def better(a: Candidate | None, b: Candidate | None) -> bool:
    """True if a should lead instead of b."""
    if a is None:
        return False
    if b is None:
        return True
    return rank_key(a) < rank_key(b)


def judge_claim(claimant: Candidate | None, candidates, leader: Candidate | None,
                leader_alive: bool) -> tuple[bool, str]:
    """Decide whether to follow a leadership claim. Returns (accept, human-readable reason)."""
    if claimant is None:
        return False, "claimant unknown"
    candidates = list(candidates)
    if not can_lead(claimant, candidates):
        return False, f"{claimant.name or claimant.id[:8]} is not leader-eligible"
    if leader_alive and leader is not None and leader.id != claimant.id and can_lead(leader, candidates):
        if claimant.leader_score < leader.leader_score + PREEMPT_MARGIN - TOLERANCE:
            return False, (f"leader {leader.name} is healthy ({leader.leader_score} vs "
                           f"{claimant.leader_score})")
        return True, f"beats leader {leader.name} by {claimant.leader_score - leader.leader_score}"
    winner = expected_winner(candidates)
    if winner is not None and winner.id != claimant.id and claimant.leader_score + TOLERANCE < winner.leader_score:
        return False, f"expected {winner.name} ({winner.leader_score} vs {claimant.leader_score})"
    return True, leader_reason(claimant)
