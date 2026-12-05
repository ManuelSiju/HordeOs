"""Python drone follower tasks (item 17): run exactly what the leader assigns, ack,
report, stop on move / new attempt / consent; water.level stand-in for the ESP32."""

import asyncio

from hordeos_drone.camera import frame_bytes
from hordeos_drone.profile import Profile
from hordeos_drone.tasks import TaskRunner
from hordeos_drone.water import make_water_tool


class FakeDrone:
    def __init__(self):
        self.id = "me"
        self.profile = Profile("pi")
        self.sent = []

    def to_leader(self, t, body):
        self.sent.append((t, body))

    def log(self, *a):
        pass


def task(tid, tool, attempt=1, assigned="me", status="assigned", needs=()):
    return {"id": tid, "tool": tool, "attempt": attempt, "assigned": assigned, "status": status, "needs": list(needs)}


def test_runner_follows_the_leader():
    async def go():
        d = FakeDrone()
        r = TaskRunner(d, {"water.level": make_water_tool("sim")})
        rows = [task("t-1", "water.level"), task("t-2", "water.level", assigned="other"),
                task("t-3", "camera.stream"), task("t-4", "water.level", status="done"),
                task("t-5", "water.level", needs=["camera"])]
        mine = r.mine(rows, {"camera": False})
        assert [t["id"] for t in mine] == ["t-1"]  # not others', not unknown tools, not finished, not unlent
        r.reconcile(mine)
        await asyncio.sleep(0.05)
        assert d.sent[0] == ("task.ack", {"id": "t-1", "attempt": 1})
        res = [b for t, b in d.sent if t == "task.result"]
        assert res and res[0]["result"]["dets"][0][0] == "water" and res[0]["result"]["camera"] == "me"
        assert r.running_list() == [["t-1", 1]]
        r.reconcile([task("t-1", "water.level", attempt=2)])  # new attempt id: restart, ack again
        await asyncio.sleep(0.05)
        assert d.sent[-1][0] in ("task.ack", "task.result") and r.running_list() == [["t-1", 2]]
        r.stop_all()
        assert r.running_list() == []

    asyncio.run(go())


def test_frame_header_matches_the_phones():
    import hashlib
    b = frame_bytes("t-52", 7, b"JPEG")
    assert len(b) == 16 + 4 and b[:8] == hashlib.md5(b"t-52").digest()[:8]
    assert b[8:12] == (7).to_bytes(4, "big") and b[12:16] == b"\0\0\0\0" and b[16:] == b"JPEG"
