"""Leader and Brain scores (CLAUDE.md section 6), in integer milli-units 0..1000.

All maths is integer so Python, Dart (incl. JavaScript) and C++ get identical
results from the same inputs. Inputs come from a drone's manifest["live"]
plus the uptime it reports in its beacon.
"""

THERMAL = {"none": 1000, "light": 800, "moderate": 500, "severe": 200,
           "critical": 0, "emergency": 0, "shutdown": 0}


def _clamp(value, lo, hi):
    return max(lo, min(hi, value))


def _int(live, name, default):
    v = live.get(name, default)
    return v if isinstance(v, int) and not isinstance(v, bool) else default


def s_energy(live: dict) -> int:
    """1000 when charging, else battery x 10, and 0 below 15 %."""
    if live.get("charging") is True:
        return 1000
    battery = _clamp(_int(live, "battery", 0), 0, 100)
    return 0 if battery < 15 else battery * 10


def s_uptime(uptime_s: int) -> int:
    """Ramps up in whole minutes, full marks after 10 minutes (minute steps keep views in sync)."""
    return min(max(uptime_s, 0) // 60, 10) * 100


def s_link(live: dict) -> int:
    return _clamp(_int(live, "link", 50), 0, 100) * 10


def s_idle(live: dict) -> int:
    """(1 - load) in milli-units."""
    return (100 - _clamp(_int(live, "load_pct", 0), 0, 100)) * 10


def s_speed(live: dict) -> int:
    """100 ms per inference or faster = 1000; 1000 ms = 100."""
    return min(1000, 100_000 // max(_int(live, "infer_ms", 1000), 100))


def s_thermal(live: dict) -> int:
    return THERMAL.get(live.get("thermal", "none"), 0)


def s_stable(live: dict) -> int:
    """Stability (D11): a phone lying still and charging makes a steady leader.
    500 if still (no movement for 60 s; fixed devices say still), + 500 if charging."""
    return (500 if live.get("still") is True else 0) + (500 if live.get("charging") is True else 0)


# A person is using this phone (D16): owner touched the app in the last 10 min and
# it is on screen. On top of the 0..1000 score, more than PREEMPT_MARGIN (200), so a
# phone with someone behind it leads over one nobody watches. A preference only.
ATTENDED_BONUS = 300

# Filming profile (D20): `make demo-reset` pins the leader on one phone. Bigger than
# any other score, so that phone wins every election it is eligible for; it still
# fails over like any leader when it dies, drains or leaves.
PIN_BONUS = 2000


def leader_score(live: dict, uptime_s: int) -> int:
    return ((35 * s_energy(live) + 25 * s_uptime(uptime_s) + 20 * s_link(live) + 10 * s_idle(live)
             + 10 * s_stable(live)) // 100 + (ATTENDED_BONUS if live.get("attended") is True else 0)
            + (PIN_BONUS if live.get("pinned") is True else 0))


def brain_score(live: dict) -> int:
    return (40 * s_speed(live) + 25 * s_energy(live) + 15 * s_thermal(live)
            + 10 * s_link(live) + 10 * s_idle(live)) // 100
