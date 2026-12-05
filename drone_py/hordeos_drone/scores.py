"""Leader and Brain scores (docs/OWNER_GUIDE.md "Election, scores and roles"), in integer milli-units 0..1000.

All maths is integer so Python, Dart (incl. JavaScript) and C++ get identical
results from the same inputs. Inputs come from a drone's manifest["live"]
plus the uptime it reports in its beacon.
"""

import pathlib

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


def s_spec(live: dict) -> int:
    """RAM (8 GB = full), CPU cores (8 = full) and measured speed, averaged.
    Unknown RAM or cores count as half."""
    ram, cores = live.get("ram_gb"), live.get("cores")
    r = min(ram, 8) * 125 if isinstance(ram, int) and not isinstance(ram, bool) and ram > 0 else 500
    c = min(cores, 8) * 125 if isinstance(cores, int) and not isinstance(cores, bool) and cores > 0 else 500
    return (r + c + s_speed(live)) // 3


def s_heat(live: dict) -> int:
    """The worse of Android's thermal status and battery temperature (temp_dc, C x10):
    full at 35 C or cooler, zero at 45 C."""
    status = s_thermal(live)
    dc = live.get("temp_dc")
    if not isinstance(dc, int) or isinstance(dc, bool):
        return status
    return min(status, _clamp((450 - dc) * 10, 0, 1000))


def s_hands(live: dict) -> int:
    """Not in someone's hand: 500 if still + 500 if the screen is off."""
    return (500 if live.get("still") is True else 0) + (500 if live.get("screen_off") is True else 0)


# ---- config/scoring.yaml (weights in whole percent; integer maths) --------------------
CONFIG_PATH = pathlib.Path(__file__).resolve().parents[2] / "config" / "scoring.yaml"
LEADER_KEYS = ("energy", "spec", "thermal", "link", "idle")
BRAIN_KEYS = ("speed", "energy", "thermal", "link", "load", "stable")


def _read_simple_yaml(text: str) -> dict:
    """The tiny YAML subset config/scoring.yaml uses: top-level sections holding
    `key: number` lines, # comments. (No pyyaml on the Pi image.)"""
    doc, section = {}, None
    for raw in text.splitlines():
        line = raw.split("#", 1)[0].rstrip()
        if not line.strip():
            continue
        key, _, value = line.strip().partition(":")
        if not raw.startswith((" ", "\t")):
            section = doc.setdefault(key, {})
        elif section is not None:
            section[key] = float(value) if "." in value else int(value)
    return doc


def load_config(path: pathlib.Path = CONFIG_PATH) -> dict:
    doc = _read_simple_yaml(path.read_text())

    def weights(name, keys):
        out = {k: round(doc[name][k] * 100) for k in keys}
        if sum(out.values()) != 100:
            raise ValueError(f"{name} weights add up to {sum(out.values()) / 100}, not 1.0")
        return out

    e = doc.get("election", {})
    return {"leader": weights("leader", LEADER_KEYS), "brain": weights("brain", BRAIN_KEYS),
            "hysteresis_s": int(e.get("hysteresis_s", 10)), "preempt_margin": int(e.get("preempt_margin", 200)),
            "pin_bonus": int(e.get("pin_bonus", 2000))}


CONFIG = load_config()


def leader_parts(live: dict) -> dict:
    return {"energy": s_energy(live), "spec": s_spec(live), "thermal": s_heat(live),
            "link": s_link(live), "idle": s_hands(live)}


def leader_score(live: dict, uptime_s: int = 0) -> int:
    parts = leader_parts(live)
    return (sum(w * parts[k] for k, w in CONFIG["leader"].items()) // 100
            + (CONFIG["pin_bonus"] if live.get("pinned") is True else 0))


def brain_score(live: dict) -> int:
    parts = {"speed": s_speed(live), "energy": s_energy(live), "thermal": s_heat(live),
             "link": s_link(live), "load": s_idle(live), "stable": s_hands(live)}
    return sum(w * parts[k] for k, w in CONFIG["brain"].items()) // 100
