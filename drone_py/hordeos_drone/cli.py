"""Command line: run one real drone, or N virtual drones for testing.

  python -m hordeos_drone --create                 new horde, prints the join string
  python -m hordeos_drone --join "hordeos://join?..."
  python -m hordeos_drone                          rejoin the saved horde
  python -m hordeos_drone --create --virtual 5     5 simulated drones (ports 7700, 7710, ...)

Virtual mode reads commands from stdin: list, kill i, start i, leave i,
battery i N, charge i on|off, help.
"""

import argparse
import asyncio
import pathlib
import sys
import uuid

from . import CONTROL_PORT
from .config import DEFAULT_HOME, load_identity, load_mesh, save_identity_id, save_mesh
from .crypto import make_join_string, new_key, parse_join_string
from .drone import Drone
from .hub import UdpHub, local_ipv4
from .profile import Profile, SystemProfile

COLORS = {"info": "", "warn": "\033[33m", "alert": "\033[31m"}


def printer(name: str, quiet: bool):
    def on_event(event):
        if quiet and event["kind"] == "peer":
            return
        color = COLORS.get(event["level"], "")
        reset = "\033[0m" if color else ""
        print(f"{color}[{name:>10}] {event['kind']:<8} {event['text']}{reset}", flush=True)
    return on_event


def parse_args(argv):
    p = argparse.ArgumentParser(prog="hordeos_drone", description="HordeOS Python drone")
    g = p.add_mutually_exclusive_group()
    g.add_argument("--create", action="store_true", help="create a new horde (new mesh key)")
    g.add_argument("--join", metavar="JOIN_STRING", help="join with a hordeos://join?... string")
    p.add_argument("--name", default="", help="display name")
    p.add_argument("--port", type=int, default=CONTROL_PORT, help="control port (default 7700)")
    p.add_argument("--virtual", type=int, default=0, metavar="N", help="run N simulated drones")
    p.add_argument("--no-udp", action="store_true", help="no real UDP (virtual drones talk in-process)")
    p.add_argument("--home", type=pathlib.Path, default=DEFAULT_HOME, help="config dir (identity + mesh key)")
    p.add_argument("--dashboard", type=pathlib.Path, default=None, help="dashboard index.html to serve")
    p.add_argument("--quiet", action="store_true", help="hide peer discovery lines")
    p.add_argument("--leader", action="store_true",
                   help="let this (single) drone lead. Off by default: the Python drone runs no "
                        "missions, so phones lead; --virtual clusters are always eligible")
    p.add_argument("--camera", metavar="DEVICE", default="",
                   help="offer camera.stream: 'pi' (Pi camera, picamera2) or an OpenCV device "
                        "('0' = first webcam). Frames go straight to the Brain phone.")
    p.add_argument("--water", metavar="SOURCE", default="",
                   help="offer water.level like the ESP32 sensor: 'sim' (ramps to 100 %% in 60 s) "
                        "or a file holding a number 0-100 (Watch mission tests)")
    p.add_argument("--lend", metavar="LIST", default="",
                   help="consent to lend, comma separated (camera,compute,...). Everything else stays OFF")
    return p.parse_args(argv)


def resolve_mesh(args) -> tuple[bytes, list[str]]:
    if args.create:
        key = new_key()
        seeds = [f"{ip}:{args.port}" for ip in local_ipv4()]
        save_mesh(args.home, key, [])
        print("\nNew horde created. Join string (treat it like a password):\n")
        print("  " + make_join_string(key, seeds) + "\n", flush=True)
        return key, []
    if args.join:
        key, seeds = parse_join_string(args.join)
        save_mesh(args.home, key, seeds)
        return key, seeds
    saved = load_mesh(args.home)
    if saved is None:
        sys.exit("No saved horde. Use --create or --join.")
    return saved


async def run_single(args, key, seeds):
    drone_id, boot = load_identity(args.home)
    profile = SystemProfile(args.name)
    # Phones lead: a Python leader could not schedule missions or rotate keys.
    profile.leader_eligible = args.leader or args.create
    tools = {}
    if args.camera:
        from .camera import make_camera_tool
        tools["camera.stream"] = make_camera_tool(args.camera)
        profile.tools.append("camera.stream")
        profile.hw["camera"] = True
    if args.water:
        from .water import make_water_tool
        tools["water.level"] = make_water_tool(args.water)
        profile.tools += ["water.level", "siren"]
    for c in filter(None, (x.strip() for x in args.lend.split(","))):
        if c not in profile.consent:
            sys.exit(f"--lend: unknown capability {c!r} (one of {', '.join(profile.consent)})")
        profile.consent[c] = True
    hub = UdpHub(use_udp=not args.no_udp)
    await hub.start()
    drone = Drone(key=key, drone_id=drone_id, profile=profile, hub=hub, port=args.port, boot_count=boot,
                  seeds=seeds, dashboard_path=args.dashboard, on_event=printer(profile.name, args.quiet),
                  on_new_id=lambda new: save_identity_id(args.home, new), tools=tools)
    await drone.start()
    print(f"Dashboard: http://{(local_ipv4() or ['127.0.0.1'])[0]}:{args.port}/", flush=True)
    try:
        await asyncio.Event().wait()
    finally:
        await drone.stop(graceful=True)
        hub.stop()


def virtual_profile(i: int) -> Profile:
    p = Profile(f"virt-{i}")
    p.live.update(battery=max(25, 90 - 10 * i), charging=(i == 0), load_pct=10 + 5 * i,
                  infer_ms=200 + 100 * i, link=80, bench="virtual")
    return p


async def run_virtual(args, key, seeds):
    hub = UdpHub(use_udp=not args.no_udp)
    await hub.start()
    slots = []   # [drone or None, profile, id, boot]
    for i in range(args.virtual):
        slots.append([None, virtual_profile(i), str(uuid.uuid4()), 1])

    def make(i):
        _, profile, drone_id, boot = slots[i]
        return Drone(key=key, drone_id=drone_id, profile=profile, hub=hub, port=args.port + 10 * i,
                     boot_count=boot, seeds=seeds, dashboard_path=args.dashboard,
                     on_event=printer(profile.name, args.quiet))

    for i in range(args.virtual):
        slots[i][0] = make(i)
        await slots[i][0].start()
    print(f"{args.virtual} virtual drones. Dashboard: http://127.0.0.1:{args.port}/  (type 'help')", flush=True)

    async def command(line: str):
        parts = line.split()
        if not parts:
            return
        cmd, rest = parts[0], parts[1:]
        try:
            i = int(rest[0]) if rest else -1
            if cmd == "list":
                for n, (d, prof, _, _) in enumerate(slots):
                    if d is None:
                        print(f"  {n} {prof.name:<8} DOWN")
                        continue
                    me = d.me()
                    lead = d.display(d.leader) if d.leader else "-"
                    print(f"  {n} {prof.name:<8} port {d.port}  term {d.term}  leader {lead:<14} "
                          f"score {me.leader_score:>4}  battery {me.live['battery']}%"
                          f"{' charging' if me.live['charging'] else ''}")
            elif cmd in ("kill", "leave"):
                if slots[i][0] is not None:
                    await slots[i][0].stop(graceful=(cmd == "leave"))
                    slots[i][0] = None
                    print(f"  {slots[i][1].name} {'left' if cmd == 'leave' else 'killed'}")
            elif cmd == "start":
                if slots[i][0] is None:
                    slots[i][3] += 1   # new boot -> new seq range, like a real restart
                    slots[i][0] = make(i)
                    await slots[i][0].start()
            elif cmd == "battery":
                slots[i][1].live["battery"] = int(rest[1])
            elif cmd == "charge":
                slots[i][1].live["charging"] = rest[1] == "on"
            elif cmd == "drain":
                # Predictive handoff test: the drone says it will be empty soon
                # (phones predict this themselves, drone_app/lib/core/drain.dart).
                live = slots[i][1].live
                if rest[1:] == ["off"]:
                    live.pop("draining", None)
                    live.pop("drain_why", None)
                else:
                    live["draining"], live["drain_why"] = True, "predicted empty in ~2 min (simulated)"
            else:
                print("  commands: list | kill i | leave i | start i | battery i N | charge i on|off | drain i [off]")
        except (IndexError, ValueError):
            print("  bad command (try 'help')")

    loop = asyncio.get_running_loop()
    queue: asyncio.Queue = asyncio.Queue()
    try:
        loop.add_reader(sys.stdin, lambda: queue.put_nowait(sys.stdin.readline()))
    except (OSError, ValueError):
        # stdin is /dev/null or a file (e.g. run in the background): no console, just run.
        queue.put_nowait("")
    try:
        while True:
            line = await queue.get()
            if line == "":   # stdin closed: keep running without a console
                loop.remove_reader(sys.stdin)
                await asyncio.Event().wait()
            await command(line.strip())
    finally:
        for d, *_ in slots:
            if d is not None:
                await d.stop()
        hub.stop()


def main(argv=None):
    sys.stdout.reconfigure(line_buffering=True)
    args = parse_args(argv if argv is not None else sys.argv[1:])
    key, seeds = resolve_mesh(args)
    runner = run_virtual if args.virtual else run_single
    try:
        asyncio.run(runner(args, key, seeds))
    except KeyboardInterrupt:
        print("\nbye")
