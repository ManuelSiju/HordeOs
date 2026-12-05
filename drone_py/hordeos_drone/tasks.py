"""Follower task runner for the Python drone (Pi / laptop, item 17).

The leader (a phone) plans; this drone only runs what it is given:
  - tasks come from the leader's `state` task table and direct `task.assign`;
  - a task runs if it is assigned to us, active, and every consent it needs is ON;
  - start -> `task.ack`; the heartbeat lists [id, attempt] of running tasks so the
    leader renews their leases; a tool may send `task.result` / `task.fail`;
  - a task that disappears, moves away or gets a new attempt id is stopped at once.
The Python drone never plans missions: run it with --follower next to phones.
"""

from __future__ import annotations

import asyncio


class ToolContext:
    def __init__(self, drone, task: dict):
        self.drone = drone
        self.task = task

    def result(self, body: dict) -> None:
        self.drone.to_leader("task.result", {"id": self.task["id"], "attempt": self.task["attempt"], "result": body})

    def fail(self, reason: str) -> None:
        self.drone.to_leader("task.fail", {"id": self.task["id"], "attempt": self.task["attempt"], "reason": reason})


class TaskRunner:
    def __init__(self, drone, tools: dict):
        self.drone = drone
        self.tools = tools  # tool name -> async def run(ctx) (cancelled to stop)
        self.running: dict[str, tuple[dict, asyncio.Task]] = {}

    def running_list(self) -> list[list]:
        return [[t["id"], t["attempt"]] for t, _ in self.running.values()]

    def mine(self, rows: list, consent: dict) -> list[dict]:
        out = []
        for t in rows:
            if not isinstance(t, dict) or t.get("assigned") != self.drone.id:
                continue
            if t.get("status") not in ("assigned", "running") or t.get("tool") not in self.tools:
                continue
            if all(consent.get(n) is True for n in t.get("needs") or []):
                out.append(t)
        return out

    def reconcile(self, wanted: list[dict]) -> None:
        want = {t["id"]: t for t in wanted}
        for tid, (t, job) in list(self.running.items()):
            w = want.get(tid)
            if w is None or w.get("attempt") != t.get("attempt"):
                job.cancel()
                del self.running[tid]
                self.drone.log("task", f"{tid} {t['tool']} stopped here")
        for tid, t in want.items():
            if tid in self.running:
                continue
            ctx = ToolContext(self.drone, t)
            job = asyncio.create_task(self._run(ctx))
            self.running[tid] = (t, job)
            self.drone.to_leader("task.ack", {"id": tid, "attempt": t["attempt"]})
            self.drone.log("task", f"{tid} {t['tool']} running here (attempt {t['attempt']})")

    async def _run(self, ctx: ToolContext) -> None:
        try:
            await self.tools[ctx.task["tool"]](ctx)
        except asyncio.CancelledError:
            raise
        except Exception as e:  # noqa: BLE001 - a tool error fails the task, never the drone
            self.drone.log("task", f"{ctx.task['id']} {ctx.task['tool']} failed: {e}", "warn")
            ctx.fail(str(e)[:200])
            self.running.pop(ctx.task["id"], None)

    def stop_all(self) -> None:
        self.reconcile([])
