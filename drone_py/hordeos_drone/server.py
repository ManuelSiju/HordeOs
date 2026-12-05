"""HTTP + WebSocket server on the control port (7700).

  GET /          dashboard (single HTML file)
  GET /ws        signed control channel (hello, heartbeat, state, ...)
  GET /view      dashboard feed: unsigned, read-only JSON snapshot every second (DEVELOPMENT_NOTES.md D8)
  GET /api/view  the same snapshot once, for curl and tests
"""

import asyncio
import json
import pathlib

import aiohttp
from aiohttp import web

from .envelope import MAX_JSON_BYTES
from .session import Session

DEFAULT_DASHBOARD = (pathlib.Path(__file__).resolve().parents[2]
                     / "drone_app" / "assets" / "dashboard" / "index.html")


def make_app(drone) -> web.Application:
    app = web.Application()

    async def index(request):
        path = pathlib.Path(drone.dashboard_path or DEFAULT_DASHBOARD)
        if not path.exists():
            return web.Response(text="HordeOS drone. Dashboard file not found.", content_type="text/plain")
        return web.FileResponse(path, headers={"Cache-Control": "no-store"})

    async def ws_control(request):
        # max_msg_size: anything over 64 KB closes the connection (reject, never queue).
        ws = web.WebSocketResponse(heartbeat=None, max_msg_size=MAX_JSON_BYTES + 1)
        await ws.prepare(request)
        session = Session(ws, request.remote or "")
        try:
            async for msg in ws:
                if msg.type == aiohttp.WSMsgType.TEXT:
                    drone.on_ws_message(msg.data.encode("utf-8"), session)
                elif msg.type == aiohttp.WSMsgType.BINARY:
                    pass  # frames arrive on the data channel (M2), not here
        finally:
            if session.drone_id and drone.sessions.get(session.drone_id) is session:
                del drone.sessions[session.drone_id]
            await session.close()
        return ws

    async def ws_view(request):
        ws = web.WebSocketResponse(heartbeat=None)
        await ws.prepare(request)
        try:
            while not ws.closed:
                await ws.send_str(json.dumps(drone.view()))
                # Wait 1 s by reading, not sleeping: reading is how aiohttp
                # answers the browser's close frame (else closing hangs 10 s).
                try:
                    msg = await ws.receive(timeout=1)
                    if msg.type in (web.WSMsgType.CLOSE, web.WSMsgType.CLOSING, web.WSMsgType.CLOSED):
                        break
                except asyncio.TimeoutError:
                    pass
        except (ConnectionError, RuntimeError):
            pass
        return ws

    async def api_view(request):
        return web.json_response(drone.view())

    async def api_state(request):
        return web.json_response(drone.api_state())

    app.router.add_get("/", index)
    app.router.add_get("/ws", ws_control)
    app.router.add_get("/view", ws_view)
    app.router.add_get("/api/view", api_view)
    app.router.add_get("/api/state", api_state)
    return app
