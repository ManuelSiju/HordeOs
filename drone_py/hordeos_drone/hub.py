"""UDP discovery transport (port 7701) plus an in-process bus for virtual drones.

Every local drone attached to the hub gets every datagram: those from the LAN
and those broadcast by other local drones. Datagrams we sent ourselves and
that loop back from the LAN are recognised by hash and dropped, so a virtual
drone never sees a duplicate (which the replay check would flag).
"""

import asyncio
import hashlib
import ipaddress
import socket
from collections import deque

import psutil

from . import BEACON_PORT


VIRTUAL_IFACES = ("docker", "br-", "veth", "virbr", "lo")


def _lan_interfaces():
    """Interfaces that can reach phones (skip loopback, docker and VM bridges)."""
    for name, addrs in psutil.net_if_addrs().items():
        if not name.startswith(VIRTUAL_IFACES):
            yield addrs


def broadcast_addresses() -> list[str]:
    """255.255.255.255 plus each interface's directed broadcast (hotspots often need the latter)."""
    out = {"255.255.255.255"}
    for addrs in _lan_interfaces():
        for a in addrs:
            if a.family != socket.AF_INET or a.address.startswith("127.") or not a.netmask:
                continue
            net = ipaddress.IPv4Network(f"{a.address}/{a.netmask}", strict=False)
            out.add(str(net.broadcast_address))
    return sorted(out)


def local_ipv4() -> list[str]:
    out = []
    for addrs in _lan_interfaces():
        for a in addrs:
            if a.family == socket.AF_INET and not a.address.startswith("127."):
                out.append(a.address)
    return out


class _Protocol(asyncio.DatagramProtocol):
    def __init__(self, hub):
        self.hub = hub

    def datagram_received(self, data, addr):
        self.hub.on_lan_datagram(data, addr[0])


class UdpHub:
    def __init__(self, use_udp: bool = True, port: int = BEACON_PORT):
        self.use_udp = use_udp
        self.port = port
        self.drones: list = []
        self._transport = None
        self._sent: deque = deque(maxlen=512)
        self._targets: list[str] = []

    async def start(self) -> None:
        if not self.use_udp:
            return
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        if hasattr(socket, "SO_REUSEPORT"):  # lets a Flutter-linux drone share port 7701
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        sock.bind(("", self.port))
        loop = asyncio.get_running_loop()
        self._transport, _ = await loop.create_datagram_endpoint(lambda: _Protocol(self), sock=sock)
        self._targets = broadcast_addresses()

    def stop(self) -> None:
        if self._transport is not None:
            self._transport.close()
            self._transport = None

    def attach(self, drone) -> None:
        self.drones.append(drone)

    def detach(self, drone) -> None:
        if drone in self.drones:
            self.drones.remove(drone)

    def refresh_targets(self) -> None:
        if self._transport is not None:
            self._targets = broadcast_addresses()

    def send(self, sender, data: bytes, unicast_ips: list[str] = ()) -> None:
        """Broadcast to every other local drone and the LAN; also unicast to the given IPs."""
        for drone in list(self.drones):
            if drone is not sender:
                drone.on_datagram(data, "127.0.0.1")
        if self._transport is None:
            return
        self._sent.append(hashlib.sha256(data).digest())
        for ip in [*self._targets, *unicast_ips]:
            try:
                self._transport.sendto(data, (ip, self.port))
            except OSError:
                pass  # interface down, unreachable network: try again next second

    def on_lan_datagram(self, data: bytes, ip: str) -> None:
        if hashlib.sha256(data).digest() in self._sent:
            return  # our own broadcast looping back
        for drone in list(self.drones):
            drone.on_datagram(data, ip)
