"""The drone: discovery, election, leader link and state. One instance per (virtual) device.

Loops (all asyncio tasks):
  beacon  1 Hz  signed UDP beacon with our manifest, term and leader
  tick    4 Hz  liveness + election decisions (pure rules live in election.py)
  link    1 Hz  follower: keep a WebSocket to the leader, send heartbeats
  state   1 Hz  leader: broadcast the full mesh state to every connected drone

Clocks: only time.monotonic() on this machine (no wall clock, see docs/OWNER_GUIDE.md "Project rules").
"""

import asyncio
import hashlib
import time
import uuid
from collections import Counter

import aiohttp
from aiohttp import web

from .crypto import mesh_id
from .election import (CLAIM_ROUND_S, LEADER_TIMEOUT_S, PREEMPT_HOLD_S, PREEMPT_MARGIN, TOLERANCE,
                       STARTUP_WAIT_S, Candidate, better, eligible, can_lead, expected_winner, judge_claim,
                       leader_reason)
from .envelope import Drop, check_fresh, open_envelope, seal, wire_mesh
from .events import EventLog
from .peers import PeerTable
from .replay import ReplayGuard
from .session import Session
from .tasks import TaskRunner


def mono() -> float:
    return time.monotonic()


class Drone:
    def __init__(self, *, key: bytes, drone_id: str, profile, hub, port: int, boot_count: int = 0,
                 seeds: list[str] = (), dashboard_path=None, host: str = "0.0.0.0", on_event=None,
                 on_new_id=None, tools: dict | None = None):
        self.key = key
        self.mesh = mesh_id(key)
        self.id = drone_id
        self.profile = profile
        self.hub = hub
        self.port = port
        self.host = host
        self.boot_count = boot_count
        self.seeds = list(seeds)
        self.dashboard_path = dashboard_path
        self.on_new_id = on_new_id      # callback(new_id) to persist a regenerated UUID
        self._n = 0

        self.term = 0
        self.leader = ""
        self.leader_heard = 0.0
        self.peers = PeerTable()
        self.replay = ReplayGuard()
        self.events = EventLog(on_event)
        self.rejected: Counter = Counter()
        self._last_reject_log: dict[str, float] = {}
        self._other_hordes: dict[str, float] = {}  # mesh id -> last heard (other hordes, D14)
        self.last_failover_ms: int | None = None

        self.started = mono()
        self.election_since: float | None = self.started
        self.skipped: set[str] = set()
        self.waiting_on: tuple[str, float] | None = None
        self.lost_leader: tuple[str, float] | None = None   # (id, last heard) of a leader we lost
        self._leader_left_at: float | None = None   # when the leader said goodbye (leave)
        self._goodbye_seq: dict[str, int] = {}       # sender -> seq of its last leave
        self.preempt_since: float | None = None
        self.last_beacon_rx = self.started
        self._recent_dgrams: dict[bytes, float] = {}   # hash -> when, see on_datagram

        self.sessions: dict[str, Session] = {}   # leader side: drone id -> session
        self.link: Session | None = None         # follower side: session to the leader
        self.state_cache: dict | None = None
        self.state_version = 0

        self.running = False
        self._tasks: list[asyncio.Task] = []
        self._runner: web.AppRunner | None = None
        self._http: aiohttp.ClientSession | None = None
        # Follower task runner (tasks.py): only when this drone offers tools (Pi camera...).
        self.task_runner = TaskRunner(self, tools) if tools else None
        self._direct: dict[str, tuple[dict, float]] = {}
        self._sirens: set[str] = set()  # Finding ids the siren already sounded for  # task.assign seen before the next state

    # ------------------------------------------------------------------ basics
    @property
    def name(self) -> str:
        return self.profile.name

    def uptime_s(self) -> int:
        return int(mono() - self.started)

    def is_leader(self) -> bool:
        return self.leader == self.id

    def next_seq(self) -> int:
        self._n += 1
        return self.boot_count * 2**32 + self._n   # multiplication, not <<, see docs/OWNER_GUIDE.md D6

    def seal(self, msg_type: str, body: dict) -> bytes:
        return seal(self.key, self.mesh, self.id, self.next_seq(), msg_type, self.term, body)

    def manifest(self) -> dict:
        return self.profile.manifest(self.id)

    def me(self) -> Candidate:
        m = self.manifest()
        return Candidate(id=self.id, name=self.name, platform=m["platform"],
                         leader_eligible=m["leader_eligible"], live=m["live"], uptime_s=self.uptime_s())

    def candidate(self, drone_id: str) -> Candidate | None:
        if drone_id == self.id:
            return self.me()
        peer = self.peers.get(drone_id)
        return peer.candidate() if peer else None

    def display(self, drone_id: str) -> str:
        if drone_id == self.id:
            return f"{self.name} (me)"
        peer = self.peers.get(drone_id)
        return peer.name if peer else drone_id[:8]

    def log(self, kind: str, text: str, level: str = "info") -> None:
        self.events.add(kind, text, level, self.id)

    # --------------------------------------------------------------- lifecycle
    async def start(self) -> None:
        self.running = True
        from .server import make_app   # local import: server imports Drone for typing only
        self._runner = web.AppRunner(make_app(self), access_log=None)
        await self._runner.setup()
        await web.TCPSite(self._runner, self.host, self.port, reuse_address=True).start()
        self._http = aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=None, sock_connect=2))
        self.hub.attach(self)
        self._tasks = [asyncio.create_task(c) for c in
                       (self._beacon_loop(), self._tick_loop(), self._link_loop(), self._state_loop())]
        self.log("info", f"Drone {self.name} up on port {self.port}, mesh {self.mesh}")

    async def stop(self, graceful: bool = False) -> None:
        """graceful=True says goodbye first; False simulates a crash (just vanish)."""
        was_running = self.running
        self.running = False
        # Loops first: a beacon or state sent after the goodbye made peers think the
        # leader was still alive (failover then waited the full 3 s timeout).
        for task in self._tasks:
            task.cancel()
        if self.task_runner is not None:
            self.task_runner.stop_all()  # camera off before the goodbye
        if graceful and was_running:
            self.hub.send(self, self.seal("leave", {"reason": "user left"}))
            if self.link:
                self.link.send(self.seal("leave", {"reason": "user left"}))
            for s in list(self.sessions.values()):
                s.send(self.seal("leave", {"reason": "user left"}))
            await asyncio.sleep(0.1)
        self.hub.detach(self)
        for s in list(self.sessions.values()):
            await s.close()
        self.sessions.clear()
        if self.link:
            await self.link.close()
            self.link = None
        if self._http:
            await self._http.close()
        if self._runner:
            await self._runner.cleanup()

    # --------------------------------------------------------------- receiving
    def open(self, raw: bytes, ip: str, channel: str) -> dict | None:
        """Verify a message. Returns the envelope or None (and counts the drop)."""
        try:
            env = open_envelope(self.key, self.mesh, raw)
            if env["from"] == self.id:
                self._on_own_id(env, ip)
                return None
            check_fresh(env, self.replay, self.term)
            return env
        except Drop as drop:
            if drop.reason == "mesh":
                self._other_horde(raw, ip)  # another horde on the Wi-Fi: not an attack (D14)
            else:
                self._reject(drop, ip, channel)
            return None

    def _other_horde(self, raw: bytes, ip: str) -> None:
        mesh = wire_mesh(raw) or "?"
        if mesh not in self._other_hordes:
            self.log("peer", f"Another horde nearby (HORDE-{mesh[:4].upper()}, {ip}): ignoring its messages")
        self._other_hordes[mesh] = mono()

    def other_hordes(self) -> int:
        """Other hordes heard in the last 30 s."""
        now = mono()
        for m in [m for m, at in self._other_hordes.items() if now - at > 30]:
            del self._other_hordes[m]
        return len(self._other_hordes)

    def _reject(self, drop: Drop, ip: str, channel: str) -> None:
        self.rejected[drop.reason] += 1
        # Count every drop, but log at most one line per reason per second (floods).
        now = mono()
        if now - self._last_reject_log.get(drop.reason, -10) >= 1:
            self._last_reject_log[drop.reason] = now
            self.log("security", f"Rejected {channel} message from {ip}: {drop}", "warn")

    def _on_own_id(self, env: dict, ip: str) -> None:
        """Someone else is using our UUID. The newer process (lower uptime) picks a new one."""
        if env["type"] != "beacon":
            return
        theirs = env["body"].get("uptime_s", 0)
        if isinstance(theirs, int) and self.uptime_s() <= theirs:
            old = self.id
            self.id = str(uuid.uuid4())
            self.log("security", f"Duplicate drone id {old[:8]} seen from {ip}; switched to {self.id[:8]}",
                     "warn")
            if self.on_new_id:
                self.on_new_id(self.id)

    def _is_recent_copy(self, raw: bytes) -> bool:
        """The same signed bytes can legitimately arrive more than once: one beacon goes to
        several broadcast addresses plus unicast (D10), and `leave` goes out on UDP and
        WebSocket. Byte-identical copies within 2 s, on any channel, are dropped silently
        (not a replay attack; older replays still reach the replay check and are counted)."""
        now = mono()
        digest = hashlib.blake2b(raw, digest_size=16).digest()
        if now - self._recent_dgrams.get(digest, -10) < 2:
            return True
        self._recent_dgrams[digest] = now
        if len(self._recent_dgrams) > 512:
            self._recent_dgrams = {k: t for k, t in self._recent_dgrams.items() if now - t < 2}
        return False

    def _before_goodbye(self, env: dict) -> bool:
        """A message sent before the sender's goodbye that arrived after it (UDP copies
        reorder; the replay window accepts them): it would make a leader that just left
        look alive again, and failover would wait the full timeout."""
        goodbye = self._goodbye_seq
        if env["type"] == "leave":
            goodbye[env["from"]] = env["seq"]
            return False
        g = goodbye.get(env["from"])
        return g is not None and env["seq"] < g

    def on_datagram(self, raw: bytes, ip: str) -> None:
        if not self.running:
            return
        if self._is_recent_copy(raw):
            return
        env = self.open(raw, ip, "udp")
        if env is None or self._before_goodbye(env):
            return
        handler = {"beacon": self._on_beacon, "election": self._on_election, "leave": self._on_leave}.get(env["type"])
        if handler:
            handler(env, ip)

    def on_ws_message(self, raw: bytes, session: Session) -> None:
        if self._is_recent_copy(raw):
            return
        env = self.open(raw, session.ip, "ws")
        if env is None or self._before_goodbye(env):
            return
        t = env["type"]
        if t == "hello":
            self._on_hello(env, session)
        elif t == "heartbeat":
            self._on_heartbeat(env, session)
        elif t == "state":
            self._on_state(env, session.ip)
        elif t == "welcome":
            self._on_welcome(env)
        elif t == "election":
            self._on_election(env, session.ip)
        elif t == "leave":
            self._on_leave(env, session.ip)
        elif t == "task.assign" and env["from"] == self.leader and self.task_runner is not None:
            body = env["body"]
            if isinstance(body, dict) and body.get("id"):
                self._direct[body["id"]] = (body, mono())
                self._reconcile()

    def _update_peer(self, env: dict, ip: str, manifest: dict | None, port=None, uptime=None) -> None:
        now = mono()
        peer, created = self.peers.upsert(env["from"])
        if isinstance(manifest, dict) and manifest:
            peer.manifest = manifest
        peer.ip = ip or peer.ip
        if isinstance(port, int):
            peer.port = port
        if isinstance(uptime, int):
            peer.uptime_s = uptime
        peer.term = env["term"]
        peer.heard_direct = now
        if env["from"] == self.leader:
            self.leader_heard = now
        if created:
            self.log("peer", f"Discovered {peer.name} ({peer.manifest.get('platform', '?')}) at {ip}:{peer.port}")

    def _on_beacon(self, env: dict, ip: str) -> None:
        body = env["body"]
        self.last_beacon_rx = mono()
        self._update_peer(env, ip, body.get("manifest"), body.get("port"), body.get("uptime_s"))
        self.peers.get(env["from"]).leader = body.get("leader", "") if isinstance(body.get("leader"), str) else ""
        self._consider_announcement(env["term"], self.peers.get(env["from"]).leader, env["from"])

    def _on_leave(self, env: dict, ip: str) -> None:
        sender = env["from"]
        self.log("peer", f"{self.display(sender)} left: {env['body'].get('reason', '')}")
        self.peers.mark_gone(sender)
        session = self.sessions.pop(sender, None)
        if session:
            asyncio.create_task(session.close())
        if sender == self.leader:
            # Start the election now instead of waiting 3 s; failover counts from the goodbye.
            self._leader_left_at = mono()
            self.leader_heard = self._leader_left_at - LEADER_TIMEOUT_S

    # ------------------------------------------------------------- leadership
    def _leader_alive(self, now: float) -> bool:
        if self.is_leader():
            return True
        return bool(self.leader) and now - self.leader_heard < LEADER_TIMEOUT_S

    def _consider_announcement(self, term: int, leader: str, source: str) -> None:
        """Someone told us who leads (beacon or state). Rules 3 and 5: higher term wins."""
        if not leader:
            return
        now = mono()
        cand = self.candidate(leader)
        peer = self.peers.get(leader)
        live = leader == self.id or (peer is not None and peer.status(now) == "alive")
        if term > self.term:
            if cand is not None and not can_lead(cand, self._candidates(now, exclude_leader=False)):
                return
            if peer is not None and not live:
                return   # a stale report of a leader we know is gone
            if self._outranks(leader):
                self._reclaim(term, leader)
                return
            self._set_leader(term, leader, f"{self.display(source)} reports term {term}")
        elif term == self.term and leader != self.leader and live:
            # A stale report naming me (I just stepped down) must not make me leader
            # again; nor may a report crown a drone that can't lead.
            if leader == self.id:
                return
            if cand is not None and not can_lead(cand, self._candidates(now, exclude_leader=False)):
                return
            if not self._leader_alive(now) or better(cand, self.candidate(self.leader)):
                why = ("no live leader" if not self._leader_alive(now)
                       else f"two leaders in term {term}, {self.display(leader)} ranks higher")
                self._set_leader(term, leader, why)

    def _on_election(self, env: dict, ip: str) -> None:
        body = env["body"]
        self._update_peer(env, ip, body.get("manifest"), body.get("port"), body.get("uptime_s"))
        term, claimant = env["term"], env["from"]
        now = mono()
        if term < self.term or (term == self.term and claimant == self.leader):
            return
        if term > self.term and self._outranks(claimant):
            self._reclaim(term, claimant)
            return
        if term == self.term:   # two claims for the same term: keep the better one
            if not self._leader_alive(now) or better(self.candidate(claimant), self.candidate(self.leader)):
                self._set_leader(term, claimant, f"same-term claim, {self.display(claimant)} ranks higher")
            return
        ok, why = judge_claim(self.candidate(claimant), self._candidates(now, exclude_leader=False),
                              self.candidate(self.leader) if self.leader else None,
                              self._leader_alive(now) and not self.is_leader())
        if ok:
            self._set_leader(term, claimant, f"claim accepted: {why}")
        else:
            self.log("election", f"Ignored claim by {self.display(claimant)} for term {term}: {why}", "warn")

    def _set_leader(self, term: int, leader: str, reason: str) -> None:
        now = mono()
        old = self.leader
        self.term = max(self.term, term)
        self.leader = leader
        self.leader_heard = now
        self.election_since = None
        self.skipped.clear()
        self.waiting_on = None
        self.preempt_since = None
        failover = ""
        if self.lost_leader is not None:
            self.last_failover_ms = int((now - self.lost_leader[1]) * 1000)
            failover = f"; failover {self.last_failover_ms} ms after last contact"
            self.lost_leader = None
        if old == self.id and leader != self.id:
            self.log("election", f"Stepped down as leader (term {self.term})", "warn")
        self.log("election", f"Leader is now {self.display(leader)}, term {self.term}: {reason}{failover}")

    def _candidates(self, now: float, exclude_leader: bool) -> list[Candidate]:
        out = [self.me()]
        for peer in self.peers.alive(now):
            if exclude_leader and peer.id == self.leader:
                continue
            out.append(peer.candidate())
        return out

    def _outranks(self, other: str) -> bool:
        """I lead, may lead, and clearly beat `other` (by more than TOLERANCE)."""
        if not self.is_leader() or other == self.id:
            return False
        me, cand = self.me(), self.candidate(other)
        pool = self._candidates(mono(), exclude_leader=False)
        return cand is not None and can_lead(me, pool) and me.leader_score > cand.leader_score + TOLERANCE

    def _reclaim(self, their_term: int, other: str) -> None:
        """A clearly worse drone claims a higher term (e.g. it rejoined and could not hear
        me yet). Instead of stepping down to it, claim the next term: every drone,
        that one included, accepts the expected winner. Found by tools/leader_torture.py."""
        self.term = max(self.term, their_term)
        self._claim(f"still the best leader: {self.display(other)} claimed term {their_term} "
                    f"with a lower score ({self.candidate(other).leader_score} vs {self.me().leader_score})")

    def _claim(self, reason: str) -> None:
        self.term += 1
        me = self.me()
        self._set_leader(self.term, self.id, reason)
        body = {"candidate": self.id, "score": me.leader_score, "manifest": self.manifest(),
                "port": self.port, "uptime_s": self.uptime_s()}
        raw = self.seal("election", body)
        self.hub.send(self, raw, self._unicast_targets())
        for s in self.sessions.values():
            s.send(raw)

    def _tick(self) -> None:
        now = mono()
        for gone in self.peers.expire(now):
            self.replay.forget(gone.id)
            self.log("peer", f"Forgot {gone.name} (silent 30 s)")
        me = self.me()
        pool = self._candidates(now, exclude_leader=False)

        if self.is_leader():
            # Step down only if someone else can take over (the last eligible drone keeps leading).
            heir = any(c.id != self.id and can_lead(c, pool) for c in pool)
            if not can_lead(me, pool) and heir:
                self.leader = ""
                self.election_since = now
                if me.live.get("draining") is True:
                    # Predicted to fail soon (drain.dart in the app): graceful-leave
                    # path, so the others elect at once instead of waiting 3 s.
                    why = me.live.get("drain_why", "predicted to fail soon")
                    self.hub.send(self, self.seal("leave", {"reason": f"{why}: handing leadership over"}))
                    for s in list(self.sessions.values()):
                        s.send(self.seal("leave", {"reason": f"{why}: handing leadership over"}))
                    self.log("election", f"Stepping down: {why}", "warn")
                else:
                    self.log("election", f"Stepping down: no longer leader-eligible "
                             f"(battery {me.live.get('battery')} %)", "warn")
            return

        leader = self.candidate(self.leader) if self.leader else None
        if self._leader_alive(now) and leader is not None and can_lead(leader, pool):
            # Healthy leader. Only replace it if we beat it clearly for a while (no flapping).
            if can_lead(me, pool) and me.leader_score > leader.leader_score + PREEMPT_MARGIN:
                self.preempt_since = self.preempt_since or now
                if now - self.preempt_since >= PREEMPT_HOLD_S:
                    self._claim(f"preempted {leader.name}: score {me.leader_score} vs {leader.leader_score} "
                                f"for {PREEMPT_HOLD_S} s")
            else:
                self.preempt_since = None
            return

        if leader is None and self.leader and self._leader_alive(now):
            # Leader known only from others' reports (we just joined): give it the
            # usual 3 s to be heard directly before calling it lost.
            return

        # No usable leader: start (or continue) an election.
        if self.election_since is None:
            self.election_since = now
            if self.leader:
                left = self._leader_left_at
                why = ("said goodbye" if left is not None
                       else "not leader-eligible any more" if leader is not None and not can_lead(leader, pool)
                       else f"silent for {now - self.leader_heard:.1f} s")
                self.lost_leader = (self.leader, left if left is not None else self.leader_heard)
                self._leader_left_at = None
                self.log("election", f"Leader {self.display(self.leader)} lost: {why}", "warn")
        if self.election_since == self.started and now - self.started < STARTUP_WAIT_S:
            return   # just booted: listen for an existing leader first

        lost = self.lost_leader[0] if self.lost_leader else self.leader
        pool = [c for c in self._candidates(now, exclude_leader=False)
                if c.id != lost and c.id not in self.skipped]
        winner = expected_winner(pool)
        if winner is None:
            return
        if winner.id == self.id:
            self._claim(leader_reason(winner))
            return
        if self.waiting_on is None or self.waiting_on[0] != winner.id:
            self.waiting_on = (winner.id, now)
        elif now - self.waiting_on[1] >= CLAIM_ROUND_S:
            self.skipped.add(winner.id)
            self.waiting_on = None
            self.log("election", f"{winner.name} did not claim within {CLAIM_ROUND_S} s; skipping it", "warn")

    # -------------------------------------------------------- leader side (WS)
    def _on_hello(self, env: dict, session: Session) -> None:
        body = env["body"]
        manifest = body.get("manifest")
        self._update_peer(env, session.ip, manifest, body.get("port"), body.get("uptime_s"))
        session.drone_id = env["from"]
        if not self.is_leader():
            leader = self.peers.get(self.leader)
            redirect = f"{leader.ip}:{leader.port}" if leader else ""
            session.send(self.seal("welcome", {"ok": False, "leader": self.leader, "redirect": redirect}))
            return
        old = self.sessions.get(env["from"])
        if old is not None and old is not session:
            asyncio.create_task(old.close())
        self.sessions[env["from"]] = session
        session.send(self.seal("welcome", {"ok": True, "leader": self.id}))

    def _on_heartbeat(self, env: dict, session: Session) -> None:
        peer = self.peers.get(env["from"])
        if peer is None:
            return
        live = env["body"].get("live")
        if isinstance(live, dict):
            peer.manifest["live"] = live
        if isinstance(env["body"].get("uptime_s"), int):
            peer.uptime_s = env["body"]["uptime_s"]
        peer.heard_direct = mono()

    def drone_views(self) -> list[dict]:
        now = mono()
        rows = []
        me = self.me()
        rows.append({"id": self.id, "name": self.name, "platform": me.platform, "ip": "", "port": self.port,
                     "status": "alive", "role": "leader" if self.is_leader() else "drone",
                     "live": me.live, "uptime_s": me.uptime_s, "leader_score": me.leader_score,
                     "brain_score": me.brain_score, "eligible": eligible(me), "self": True})
        for peer in self.peers.peers.values():
            c = peer.candidate()
            rows.append({"id": peer.id, "name": peer.name, "platform": c.platform, "ip": peer.ip,
                         "port": peer.port, "status": peer.status(now),
                         "role": "leader" if peer.id == self.leader else "drone",
                         "live": c.live, "uptime_s": peer.uptime_s, "leader_score": c.leader_score,
                         "brain_score": c.brain_score, "eligible": eligible(c), "self": False})
        return rows

    async def _state_loop(self) -> None:
        while True:
            await asyncio.sleep(1)
            if not self.is_leader() or not self.sessions:
                continue
            self.state_version += 1
            rows = []
            for row in self.drone_views():
                row = dict(row)
                row.pop("self")
                rows.append(row)
            raw = self.seal("state", {"version": self.state_version, "leader": self.id, "drones": rows})
            for s in list(self.sessions.values()):
                s.send(raw)

    # ------------------------------------------------------ follower side (WS)
    def _on_state(self, env: dict, ip: str) -> None:
        body = env["body"]
        leader = body.get("leader", "")
        if env["from"] != self.leader:
            self._consider_announcement(env["term"], leader if isinstance(leader, str) else "", env["from"])
            if env["from"] != self.leader:
                return
        now = mono()
        self.leader_heard = now
        self.state_cache = body
        self._reconcile()
        # Learn about drones the leader can hear but we can't (e.g. broadcast blocked).
        for row in body.get("drones", []):
            if not isinstance(row, dict) or row.get("id") in (self.id, env["from"]):
                continue
            if row.get("status") != "alive" and row["id"] not in self.peers.peers:
                continue  # don't resurrect drones the leader already lost (ghosts)
            peer, created = self.peers.upsert(row["id"])
            if created:
                peer.manifest = {"name": row.get("name", ""), "platform": row.get("platform", "?"),
                                 "live": row.get("live", {}), "leader_eligible": row.get("eligible", False)}
                peer.ip, peer.port = row.get("ip", ""), row.get("port", 0)
                self.log("peer", f"Learned of {peer.name} from the leader")
            if row.get("status") == "alive":
                peer.heard_via_leader = now

    # ------------------------------------------------------------------ tasks
    @property
    def http(self) -> aiohttp.ClientSession:
        return self._http

    def to_leader(self, msg_type: str, body: dict) -> None:
        if self.link is not None and not self.link.ws.closed:
            self.link.send(self.seal(msg_type, body))

    def task_holder(self, task_id: str) -> str:
        for t in (self.state_cache or {}).get("tasks", []):
            if isinstance(t, dict) and t.get("id") == task_id and t.get("status") in ("assigned", "running"):
                return t.get("assigned", "")
        return ""

    def _reconcile(self) -> None:
        """Run exactly the tasks the leader gives us (state table + fresh task.assign)."""
        if self.task_runner is None:
            return
        st = self.state_cache or {}
        rows = [t for t in st.get("tasks", []) if isinstance(t, dict)] if st.get("mission") else []
        known = {t.get("id") for t in rows}
        now = mono()
        for tid, (t, at) in list(self._direct.items()):
            if tid in known or now - at > 3:
                del self._direct[tid]
            else:
                rows.append(t)
        self.task_runner.reconcile(self.task_runner.mine(rows, self.profile.consent))
        # Siren (Watch): someone pressed "Sound siren" on a Finding -> sound once per Finding.
        if "siren" in self.profile.tools:
            for f in st.get("findings", []):
                if isinstance(f, dict) and f.get("status") == "siren" and f.get("id") not in self._sirens:
                    self._sirens.add(f.get("id"))
                    self.log("task", f"SIREN on for 10 s: {f.get('label', '')} ({f.get('id')})", "alert")

    def _on_welcome(self, env: dict) -> None:
        if env["body"].get("ok") is not True:
            self.log("info", f"{self.display(env['from'])} is not the leader; waiting for the leader's address")

    def _unicast_targets(self) -> list[str]:
        """IPs that also get every beacon by unicast, on top of the broadcast: the
        join-string seeds plus every peer we have heard (docs/OWNER_GUIDE.md D10). Some phones
        (Oppo/ColorOS) drop *incoming* broadcast even with a MulticastLock; unicast
        still reaches them. Duplicates are deduped on receive."""
        ips = {s.split(":")[0] for s in self.seeds}
        ips.update(p.ip for p in self.peers.peers.values() if p.ip and not p.ip.startswith("127."))
        return sorted(ips)

    async def _link_loop(self) -> None:
        current = None
        while True:
            target = None
            if self.leader and not self.is_leader():
                peer = self.peers.get(self.leader)
                if peer is not None and peer.port and peer.ip:
                    target = (self.leader, peer.ip, peer.port)
            if self.link is not None and (target != current or self.link.ws.closed):
                await self.link.close()
                self.link = None
            if self.link is None and target is not None:
                current = target
                await self._connect(target)
            if self.link is not None:
                me = self.me()
                hb = {"live": me.live, "uptime_s": me.uptime_s}
                if self.task_runner is not None:
                    hb["tasks"] = self.task_runner.running_list()  # the leader renews these leases
                self.link.send(self.seal("heartbeat", hb))
            await asyncio.sleep(1)

    async def _connect(self, target) -> None:
        _, ip, port = target
        try:
            ws = await self._http.ws_connect(f"http://{ip}:{port}/ws", heartbeat=None,
                                             max_msg_size=64 * 1024 + 1)
        except (aiohttp.ClientError, OSError, asyncio.TimeoutError):
            return
        session = Session(ws, ip)
        self.link = session
        me = self.me()
        session.send(self.seal("hello", {"manifest": self.manifest(), "port": self.port,
                                         "uptime_s": me.uptime_s}))
        asyncio.create_task(self._read_link(session))

    async def _read_link(self, session: Session) -> None:
        try:
            async for msg in session.ws:
                if msg.type == aiohttp.WSMsgType.TEXT:
                    self.on_ws_message(msg.data.encode("utf-8"), session)
        except Exception:  # noqa: BLE001 - connection died; the link loop reconnects
            pass

    # ---------------------------------------------------------------- beacons
    async def _beacon_loop(self) -> None:
        count = 0
        while True:
            if count % 5 == 0:
                self.profile.refresh()
            if count % 10 == 0:
                self.hub.refresh_targets()
            body = {"manifest": self.manifest(), "port": self.port, "leader": self.leader,
                    "uptime_s": self.uptime_s()}
            self.hub.send(self, self.seal("beacon", body), self._unicast_targets())
            count += 1
            await asyncio.sleep(1)

    async def _tick_loop(self) -> None:
        while True:
            try:
                self._tick()
            except Exception as exc:  # noqa: BLE001 - never let one bug kill the drone
                self.log("info", f"tick error: {exc!r}", "alert")
            await asyncio.sleep(0.25)

    # -------------------------------------------------------------- dashboard
    def api_state(self) -> dict:
        """Small snapshot for GET /api/state. Same shape as Drone.apiState() in Dart."""
        leader_name = ""
        if self.leader:
            leader_name = self.name if self.leader == self.id else self.display(self.leader)
        return {"me": self.id, "name": self.name, "term": self.term, "leader": self.leader,
                "leader_name": leader_name, "last_failover_ms": self.last_failover_ms,
                "peers": [{k: d[k] for k in ("id", "name", "role", "status", "ip")}
                          for d in self.drone_views() if d["id"] != self.id]}

    def view(self) -> dict:
        """Read-only snapshot for the dashboard /view feed (unsigned, see docs/OWNER_GUIDE.md D8)."""
        drones = self.drone_views()
        online = sum(1 for d in drones if d["status"] == "alive")
        return {"me": self.id, "name": self.name, "mesh": self.mesh, "term": self.term, "leader": self.leader,
                "drones": drones,
                "metrics": {"online": online, "rejected": sum(self.rejected.values()), "other_hordes": self.other_hordes(),
                            "rejected_by": dict(self.rejected), "last_failover_ms": self.last_failover_ms,
                            "term": self.term},
                "events": self.events.recent(60)}
