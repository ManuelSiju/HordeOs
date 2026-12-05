"""water.level for the Python drone: a stand-in for the ESP32 water sensor (item 17).

Lets the Watch mission be tested end to end without the ESP32: `--water sim`
ramps the level 0 -> 100 % over 60 s, `--water <file>` reads a number (0-100)
from a file you edit. Results use the same shape as the ESP32 lite drone:
{"dets": [["water", level, 0, 0, 0, 0]], "camera": <drone id>}. The siren is
the drone's `siren_check` (a log line here, a GPIO on the ESP32).
"""

from __future__ import annotations

import asyncio
import pathlib
import time


def make_water_tool(source: str):
    async def run(ctx) -> None:
        start = time.monotonic()
        while True:
            if source == "sim":
                level = min(100, int((time.monotonic() - start) * 100 / 60))
            else:
                try:
                    level = max(0, min(100, int(float(pathlib.Path(source).read_text().strip() or 0))))
                except (OSError, ValueError):
                    level = 0
            ctx.drone.profile.live["water_pct"] = level
            ctx.result({"dets": [["water", level, 0, 0, 0, 0]], "camera": ctx.drone.id})
            await asyncio.sleep(1)

    return run
