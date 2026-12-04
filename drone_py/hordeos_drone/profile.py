"""Self profile: the capability manifest this drone publishes."""

import hashlib
import os
import platform as _platform
import time

import psutil

from . import PROTOCOL_VERSION


class Profile:
    """Manifest values. Virtual drones use this directly and edit .live by hand."""

    def __init__(self, name: str, platform: str = "python", leader_eligible: bool = True):
        self.name = name
        self.platform = platform
        self.leader_eligible = leader_eligible
        self.tools: list[str] = []          # M2 adds real tools
        self.hw = {"ram_gb": 0, "cores": 0, "camera": False, "mic": False, "gps": False}
        # Consent defaults OFF for a new device (privacy rule).
        self.consent = {k: False for k in ("camera", "mic", "location", "compute", "internet", "share_frames")}
        self.live = {"battery": 100, "charging": True, "thermal": "none", "load_pct": 0,
                     "infer_ms": 1000, "link": 80, "bench": "none",
                     "still": True, "screen_off": True}  # laptop / Pi: fixed, nobody holding it (idle, D22)

    def refresh(self) -> None:
        """Re-read live values (no-op for virtual drones)."""

    def manifest(self, drone_id: str) -> dict:
        return {"id": drone_id, "name": self.name, "platform": self.platform, "v": PROTOCOL_VERSION,
                "tools": list(self.tools), "hw": dict(self.hw), "live": dict(self.live),
                "consent": dict(self.consent), "leader_eligible": self.leader_eligible}


class SystemProfile(Profile):
    """Real machine (laptop / Pi): battery and load from psutil."""

    def __init__(self, name: str):
        super().__init__(name or _platform.node() or "python-drone")
        self.hw.update(ram_gb=max(1, round(psutil.virtual_memory().total / 2**30)),
                       cores=os.cpu_count() or 1)
        self.live["ram_gb"] = self.hw["ram_gb"]  # leader eligibility + spec score read live (D20, D22)
        self.live["cores"] = self.hw["cores"]
        self.live["infer_ms"] = synthetic_benchmark()
        self.live["bench"] = "synthetic"
        psutil.cpu_percent(None)  # prime the counter
        self.refresh()

    def refresh(self) -> None:
        battery = psutil.sensors_battery()
        if battery is None:  # desktop / Pi on mains
            self.live.update(battery=100, charging=True)
        else:
            self.live.update(battery=int(battery.percent), charging=bool(battery.power_plugged))
        self.live["load_pct"] = int(psutil.cpu_percent(None))


def synthetic_benchmark(seconds: float = 2.0) -> int:
    """Placeholder until a real model runs (M2): ms per 'unit' of hashing work.

    One unit = 200 SHA-256 passes over 4 KB. Labelled "synthetic" everywhere it is shown,
    and not comparable across runtimes (Python hashlib is C, Dart's is pure Dart).
    """
    data = os.urandom(4096)
    units = 0
    start = time.perf_counter()
    while time.perf_counter() - start < seconds:
        for _ in range(200):
            data = hashlib.sha256(data).digest() * 128
        units += 1
    return max(1, int((time.perf_counter() - start) * 1000 / units))
