#!/usr/bin/env python3
"""Rogue sender: attacks a horde from the same Wi-Fi WITHOUT the mesh key.

For the security demo (CLAUDE.md section 8). Every attack must be rejected
and counted ("Blocked msgs" on the dashboard, "Rejected ..." in the event log).

What an outsider can do on the LAN, and what we send:
  1. sniff   - listen to the UDP beacons (broadcast, port 7701) to learn the
               mesh id, the drones' ids, IPs and the current term.
  2. forged  - an `alert` ("Evacuate now") claiming to come from the leader,
               signed with a guessed key                   -> Drop(sig)
  3. tampered- a captured real beacon turned into an alert, original
               signature kept                              -> Drop(sig)
  4. replay  - a captured real beacon from another drone, re-sent byte for
               byte                                        -> Drop(replay)
(The HMAC is checked before the mesh id, so without the key every content
change ends as Drop(sig); a drone ignores copies of its own messages.)
Each goes out over UDP 7701 and over WebSocket /ws on 7700 of every drone.

Usage (laptop on the horde Wi-Fi):
  drone_py/.venv/bin/python tools/rogue_sender.py            # sniff 4 s, attack all
  drone_py/.venv/bin/python tools/rogue_sender.py --target 192.168.1.6
"""

import argparse
import asyncio
import json
import os
import secrets
import socket
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "drone_py"))
from hordeos_drone.envelope import seal  # noqa: E402  (signing code; we just use a wrong key)

import aiohttp  # noqa: E402

UDP_PORT = 7701
WS_PORT = 7700


def sniff(seconds: float) -> list[tuple[bytes, str]]:
    """Capture raw beacons (bytes, sender ip). No key needed: they are broadcast."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    if hasattr(socket, "SO_REUSEPORT"):
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
    s.bind(("", UDP_PORT))
    s.settimeout(0.3)
    out, end = [], time.monotonic() + seconds
    while time.monotonic() < end:
        try:
            data, (ip, _) = s.recvfrom(65536)
            out.append((data, ip))
        except socket.timeout:
            pass
    s.close()
    return out


def parse(raw: bytes) -> dict | None:
    try:
        env = json.loads(raw)
        return env if isinstance(env, dict) and env.get("type") == "beacon" else None
    except ValueError:
        return None


async def view_metrics(session: aiohttp.ClientSession, ip: str) -> dict:
    try:
        async with session.ws_connect(f"http://{ip}:{WS_PORT}/view", timeout=3) as ws:
            msg = await ws.receive(timeout=3)
            return json.loads(msg.data).get("metrics", {})
    except Exception as e:  # noqa: BLE001 - demo tool, report and go on
        return {"error": str(e)}


async def send_ws(session: aiohttp.ClientSession, ip: str, payloads: list[bytes]) -> str:
    try:
        async with session.ws_connect(f"http://{ip}:{WS_PORT}/ws", timeout=3) as ws:
            for p in payloads:
                await ws.send_str(p.decode())
                await asyncio.sleep(0.05)
            await asyncio.sleep(0.3)
        return "sent"
    except Exception as e:  # noqa: BLE001
        return f"failed ({e})"


def send_udp(ip: str, payloads: list[bytes]) -> None:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    for p in payloads:
        s.sendto(p, (ip, UDP_PORT))
        time.sleep(0.05)
    s.close()


def tamper_to_alert(raw: bytes) -> bytes:
    """Keep the real signature, change the content: type beacon -> alert."""
    env = json.loads(raw.decode())
    sig = env.pop("sig")
    env["type"] = "alert"
    env["body"] = {"level": "alert", "text": "Evacuate now (rogue)"}
    canon = json.dumps(env, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    return (canon[:-1] + ',"sig":"' + sig + '"}').encode()


async def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--target", action="append", help="drone IP to attack (default: every drone heard)")
    ap.add_argument("--sniff", type=float, default=4.0, help="seconds to listen for beacons")
    args = ap.parse_args()

    print(f"[1] sniffing UDP {UDP_PORT} for {args.sniff:.0f} s (no key needed)...")
    captured = [(raw, ip, env) for raw, ip in sniff(args.sniff) if (env := parse(raw))]
    if not captured:
        sys.exit("    no beacons heard: is this laptop on the horde Wi-Fi?")
    mesh = captured[-1][2]["mesh"]
    term = max(env["term"] for _, _, env in captured)
    drones = {env["from"]: ip for _, ip, env in captured}
    leader = next((env["body"].get("leader") for _, _, env in reversed(captured) if env["body"].get("leader")), None)
    print(f"    mesh {mesh}, term {term}, {len(drones)} drones: " + ", ".join(f"{d[:8]}@{ip}" for d, ip in drones.items()))
    targets = args.target or sorted(set(drones.values()))

    victim = leader or next(iter(drones))
    fake_key = secrets.token_bytes(32)
    seq = 2**52  # far ahead of any real counter
    forged = seal(fake_key, mesh, victim, seq, "alert", term, {"level": "alert", "text": "Evacuate now (rogue)"})

    def capture_not_from(ip: str) -> bytes:
        # A drone ignores its own messages, so replay someone else's to it.
        for raw, src, _ in captured:
            if src != ip:
                return raw
        return captured[0][0]

    async with aiohttp.ClientSession() as session:
        before = {ip: await view_metrics(session, ip) for ip in targets}
        print("[2] waiting 2.5 s so the replay is not mistaken for a duplicate copy...")
        await asyncio.sleep(2.5)
        for ip in targets:
            real = capture_not_from(ip)
            attacks = [
                ("forged alert, guessed key", forged, "sig"),
                ("captured beacon turned into alert", tamper_to_alert(real), "sig"),
                ("exact replay of a captured beacon", real, "replay"),
            ]
            print(f"[3] attacking {ip}")
            for name, payload, expect in attacks:
                send_udp(ip, [payload])
                ws = await send_ws(session, ip, [payload])
                print(f"    - {name}: UDP sent, WS {ws}; expect Drop({expect})")
        await asyncio.sleep(1.5)
        print("[4] what the drones counted (from their /view feed):")
        for ip in targets:
            after = await view_metrics(session, ip)
            if "error" in after:
                print(f"    {ip}: {after['error']}")
                continue
            b = before[ip].get("rejected", 0) if "error" not in before[ip] else 0
            print(f"    {ip}: rejected {b} -> {after.get('rejected')}  by reason {after.get('rejected_by')}")


if __name__ == "__main__":
    asyncio.run(main())
