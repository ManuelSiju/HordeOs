"""One WebSocket connection (server or client side) with a small send queue.

The queue is bounded: if a peer can't keep up we drop messages instead of
queueing without limit (control messages are resent every second anyway).
"""

import asyncio

SEND_QUEUE = 32


class Session:
    def __init__(self, ws, ip: str):
        self.ws = ws
        self.ip = ip
        self.drone_id = ""
        self.dropped = 0
        self._queue: asyncio.Queue = asyncio.Queue(maxsize=SEND_QUEUE)
        self._writer = asyncio.create_task(self._write())

    def send(self, raw: bytes) -> bool:
        try:
            self._queue.put_nowait(raw.decode("ascii"))
            return True
        except asyncio.QueueFull:
            self.dropped += 1
            return False

    async def _write(self) -> None:
        try:
            while True:
                text = await self._queue.get()
                await self.ws.send_str(text)
        except (ConnectionError, RuntimeError, asyncio.CancelledError):
            pass
        except Exception:  # noqa: BLE001 - aiohttp raises various errors on a dead socket
            pass

    async def close(self) -> None:
        self._writer.cancel()
        try:
            await self.ws.close()
        except Exception:  # noqa: BLE001
            pass
