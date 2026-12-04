#!/usr/bin/env python3
"""Leader-switching torture test on N in-process Python drones (no phones).

    drone_py/.venv/bin/python tools/leader_torture.py            # 20 kills, 10 leaves, 10 handoffs
    drone_py/.venv/bin/python tools/leader_torture.py --kills 3 --leaves 2 --handoffs 2

Every event hits the current leader:
  kill     - crash, no goodbye (stop(graceful=False))
  leave    - graceful leave (says goodbye)
  handoff  - predictive handoff: live.draining (D15) -> steps down with a goodbye, stays in
After each event it asserts:
  - a new leader that every running drone agrees on, within --max-failover s (default 3.5)
  - exactly one drone thinks it leads at every 50 ms sample after convergence
  - no flip-back: the leader stays the same for --hold s
Then it restores the old leader (restart with a new boot count / prediction cleared) and
asserts that the rejoin does not change the leader either (a returning drone must not
grab leadership). Tasks and Findings live only in the Flutter drone: the phone run
(`make failover-test`) checks those.
"""

import argparse
import asyncio
import os
import random
import statistics
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "drone_py"))
from hordeos_drone.cli import virtual_profile  # noqa: E402
from hordeos_drone.drone import Drone  # noqa: E402
from hordeos_drone.hub import UdpHub  # noqa: E402

KEY = bytes(range(32))


def agreed(drones):
    """The leader id every running drone agrees on (and that one drone leads), else None."""
    live = [d for d in drones if d and d.running]
    views = {(d.term, d.leader) for d in live}
    if len(views) != 1:
        return None
    (_, leader), = views
    leaders = [d for d in live if d.is_leader()]
    return leader if len(leaders) == 1 and leaders[0].id == leader else None


def leader_count(drones):
    return sum(1 for d in drones if d and d.running and d.is_leader())


async def wait_for(pred, timeout, step=0.05):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        r = pred()
        if r:
            return r
        await asyncio.sleep(step)
    return None


async def watch_stable(drones, leader, seconds):
    """Leader must stay `leader` and be the only leader for `seconds`. Returns a problem or ''."""
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        n = leader_count(drones)
        if n != 1:
            return f"{n} leaders at once"
        a = agreed(drones)
        if a is not None and a != leader:
            return f"leader flipped to {name_of(drones, a)}"
        await asyncio.sleep(0.05)
    a = await wait_for(lambda: agreed(drones), 2)
    return "" if a == leader else f"leader ended as {name_of(drones, a) if a else 'none agreed'}"


def name_of(drones, drone_id):
    return next((d.profile.name for d in drones if d and d.id == drone_id), drone_id[:8] if drone_id else "?")


async def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--drones", type=int, default=5)
    ap.add_argument("--kills", type=int, default=20)
    ap.add_argument("--leaves", type=int, default=10)
    ap.add_argument("--handoffs", type=int, default=10)
    ap.add_argument("--max-failover", type=float, default=3.5)
    ap.add_argument("--hold", type=float, default=3.0, help="seconds the new leader must stay")
    ap.add_argument("--port", type=int, default=27800)
    ap.add_argument("--seed", type=int, default=7)
    a = ap.parse_args()

    hub = UdpHub(use_udp=False)
    await hub.start()
    ids = [f"{i:08d}-0000-4000-8000-000000000000" for i in range(a.drones)]
    profiles = [virtual_profile(i) for i in range(a.drones)]
    boots = [1] * a.drones
    drones = [None] * a.drones

    def make(i):
        return Drone(key=KEY, drone_id=ids[i], profile=profiles[i], hub=hub, port=a.port + 10 * i,
                     boot_count=boots[i], host="127.0.0.1")

    for i in range(a.drones):
        drones[i] = make(i)
        await drones[i].start()
    if not await wait_for(lambda: agreed(drones), 10):
        sys.exit("cluster never converged")

    events = ["kill"] * a.kills + ["leave"] * a.leaves + ["handoff"] * a.handoffs
    random.Random(a.seed).shuffle(events)
    times = {"kill": [], "leave": [], "handoff": []}
    failures = []
    for n, ev in enumerate(events, 1):
        lead_id = await wait_for(lambda: agreed(drones), 10)
        if not lead_id:
            failures.append(f"#{n} {ev}: no agreed leader before the event")
            break
        i = ids.index(lead_id)
        old = drones[i]
        t0 = time.monotonic()
        if ev == "kill":
            await old.stop(graceful=False)
        elif ev == "leave":
            await old.stop(graceful=True)
        else:
            profiles[i].live.update(draining=True, drain_why="predicted empty in ~2 min (test)")
        new_id = await wait_for(lambda: (x := agreed(drones)) and x != lead_id and x, a.max_failover + 3)
        took = time.monotonic() - t0
        problem = ""
        if not new_id:
            problem = f"no new agreed leader within {a.max_failover + 3:.1f} s"
        else:
            times[ev].append(took)
            if took > a.max_failover:
                problem = f"failover {took:.2f} s > {a.max_failover} s"
            p = await watch_stable(drones, new_id, a.hold)
            problem = problem or p
        # Restore the old leader; the rejoin must not move leadership.
        if ev == "handoff":
            profiles[i].live.pop("draining", None)
            profiles[i].live.pop("drain_why", None)
        else:
            boots[i] += 1
            drones[i] = make(i)
            await drones[i].start()
        if new_id and not problem:
            p = await watch_stable(drones, new_id, 6.0)
            if p:
                problem = f"after {profiles[i].name} came back: {p}"
        status = "ok " if not problem else "FAIL"
        print(f"{status} #{n:>2} {ev:<8} {profiles[i].name} -> {name_of(drones, new_id) if new_id else '-':<7} "
              f"{took * 1000:6.0f} ms  {problem}", flush=True)
        if problem:
            failures.append(f"#{n} {ev}: {problem}")
            # What the drones said about leadership in the last 12 s (diagnosis).
            since = time.monotonic() - 12
            for d in drones:
                if not d:
                    continue
                for e in d.events.all():
                    if e["kind"] == "election" and d.events._t0 + e["t_ms"] / 1000 >= since:
                        print(f"      {d.profile.name:<7} {e['text'][:140]}")
            await wait_for(lambda: agreed(drones), 10)

    for d in drones:
        if d and d.running:
            await d.stop()
    hub.stop()
    print()
    for ev, ts in times.items():
        if ts:
            print(f"{ev:<8} n={len(ts):>2}  median {statistics.median(ts) * 1000:.0f} ms  max {max(ts) * 1000:.0f} ms")
    passed = len(events) - len(failures)
    print(f"\n{passed}/{len(events)} events passed")
    for f in failures:
        print("  -", f)
    sys.exit(0 if not failures else 1)


if __name__ == "__main__":
    asyncio.run(main())
