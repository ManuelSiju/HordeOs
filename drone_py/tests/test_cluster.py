"""Integration: real Drone objects, real WebSockets on localhost, in-process beacon bus."""

import asyncio
import time
import types

import pytest

from hordeos_drone.cli import virtual_profile
from hordeos_drone.drone import Drone
from hordeos_drone.envelope import seal
from hordeos_drone.hub import UdpHub

KEY = bytes(range(32))


async def make_cluster(n, base_port):
    hub = UdpHub(use_udp=False)
    drones = [Drone(key=KEY, drone_id=f"{i:08d}-0000-4000-8000-000000000000", profile=virtual_profile(i),
                    hub=hub, port=base_port + i, host="127.0.0.1") for i in range(n)]
    for d in drones:
        await d.start()
    return hub, drones


async def stop_all(drones):
    for d in drones:
        if d.running:
            await d.stop()


def agreed(drones):
    """All running drones agree on one live leader. Returns the leader id or None."""
    live = [d for d in drones if d.running]
    views = {(d.term, d.leader) for d in live}
    if len(views) != 1:
        return None
    (_, leader), = views
    leaders = [d for d in live if d.is_leader()]
    return leader if len(leaders) == 1 and leaders[0].id == leader else None


async def wait_for(pred, timeout):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        result = pred()
        if result:
            return result
        await asyncio.sleep(0.05)
    return None


async def test_five_drones_converge_and_link():
    hub, drones = await make_cluster(5, 17700)
    try:
        leader_id = await wait_for(lambda: agreed(drones), 6)
        assert leader_id, [(d.name, d.term, d.leader[:8]) for d in drones]
        leader = next(d for d in drones if d.id == leader_id)
        # every follower holds a WebSocket to the leader and receives state
        assert await wait_for(lambda: len(leader.sessions) == 4, 4)
        assert await wait_for(lambda: all(d.state_cache for d in drones if d is not leader), 3)
    finally:
        await stop_all(drones)


async def test_leader_crash_failover():
    hub, drones = await make_cluster(4, 17720)
    try:
        leader_id = await wait_for(lambda: agreed(drones), 6)
        old = next(d for d in drones if d.id == leader_id)
        old_term = old.term
        await old.stop(graceful=False)    # crash: no goodbye
        t0 = time.monotonic()
        new_id = await wait_for(lambda: (lid := agreed(drones)) and lid != leader_id and lid, 6)
        took = time.monotonic() - t0
        assert new_id, [(d.name, d.term, d.leader[:8]) for d in drones if d.running]
        assert took < 4.5, f"failover took {took:.2f} s"
        survivor = next(d for d in drones if d.running)
        assert survivor.term == old_term + 1
        texts = [e["text"] for e in survivor.events.all()]
        assert any("lost: silent" in t for t in texts)
        assert survivor.last_failover_ms is not None
    finally:
        await stop_all(drones)


async def test_graceful_leave_is_faster():
    hub, drones = await make_cluster(3, 17740)
    try:
        leader_id = await wait_for(lambda: agreed(drones), 6)
        old = next(d for d in drones if d.id == leader_id)
        await old.stop(graceful=True)
        t0 = time.monotonic()
        assert await wait_for(lambda: (lid := agreed(drones)) and lid != leader_id, 3)
        assert time.monotonic() - t0 < 1.5
        # `leave` goes out on UDP and WebSocket with the same bytes: never a security event.
        assert all(sum(d.rejected.values()) == 0 for d in drones if d.running)
    finally:
        await stop_all(drones)


async def test_same_bytes_on_two_channels_is_not_a_replay():
    hub, drones = await make_cluster(2, 17750)
    try:
        await wait_for(lambda: agreed(drones), 6)
        target = drones[1]
        raw = drones[0].seal("leave", {"reason": "test"})
        session = types.SimpleNamespace(ip="10.0.0.5", drone_id=None)
        target.on_datagram(raw, "10.0.0.5")
        target.on_ws_message(raw, session)
        assert target.rejected["replay"] == 0
    finally:
        await stop_all(drones)


async def test_forged_and_replayed_messages_rejected():
    hub, drones = await make_cluster(2, 17760)
    try:
        await wait_for(lambda: agreed(drones), 6)
        target = drones[1]
        captured = []
        original = target.on_datagram
        target.on_datagram = lambda raw, ip: (captured.append(raw), original(raw, ip))
        await asyncio.sleep(1.2)
        target.on_datagram = original
        forged = seal(bytes(32), target.mesh, drones[0].id, 10**12, "beacon", 99, {"leader": "evil"})
        target.on_datagram(forged, "10.0.0.66")
        await asyncio.sleep(2.1)   # copies within 2 s are treated as broadcast duplicates
        target.on_datagram(captured[0], "10.0.0.66")   # replay a real beacon
        assert target.rejected["sig"] == 1
        assert target.rejected["replay"] == 1
        assert agreed(drones)   # nothing changed
        assert any(e["kind"] == "security" for e in target.events.all())
    finally:
        await stop_all(drones)


async def test_no_flapping_on_small_changes():
    hub, drones = await make_cluster(3, 17780)
    try:
        leader_id = await wait_for(lambda: agreed(drones), 6)
        term = drones[0].term
        follower = next(d for d in drones if d.id != leader_id)
        follower.profile.live["battery"] = min(100, follower.profile.live["battery"] + 5)
        await asyncio.sleep(4)
        assert agreed(drones) == leader_id and drones[0].term == term
    finally:
        await stop_all(drones)


async def test_low_battery_leader_steps_down():
    hub, drones = await make_cluster(3, 17800)
    try:
        leader_id = await wait_for(lambda: agreed(drones), 6)
        old = next(d for d in drones if d.id == leader_id)
        old.profile.live.update(battery=15, charging=False)
        new_id = await wait_for(lambda: (lid := agreed(drones)) and lid != leader_id and lid, 6)
        assert new_id
        assert any("Stepping down" in e["text"] for e in old.events.all())
    finally:
        await stop_all(drones)
