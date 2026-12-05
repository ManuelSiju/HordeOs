"""camera.stream for the Python drone: a Pi camera (Sentinel) or a laptop webcam (item 17).

Same wire contract as the phone Eyes (drone_app/lib/tools/camera_tool.dart):
  - frames go straight to the drone running the task named in input["to"] (the
    Brain), over ws://<brain>:<port>/data; the first TEXT message is a signed
    `frame` opener {to, task}; then BINARY frames: 8 bytes md5(task id),
    4 bytes frame number (big endian), 4 reserved, then the JPEG;
  - JPEG 480 px wide, quality 70, at most 5 fps, frames without motion skipped
    except one per second (a still person is still checked);
  - frames live in memory only and are never queued: one in flight at a time.
Sources: picamera2 (Pi), else OpenCV (webcam). Neither installed -> the task
fails with that reason and the leader gives it to another camera.
"""

from __future__ import annotations

import asyncio
import hashlib
import struct
import time

import aiohttp

MIN_GAP_S = 0.2        # <= 5 fps
KEEPALIVE_S = 1.0      # send a still scene once a second
WIDTH = 480
QUALITY = 70
MAX_FRAME = 200 * 1024
HEADER = 16


class Source:
    """Grabs BGR frames as numpy arrays (OpenCV) or RGB (picamera2); encode() makes JPEG."""

    def __init__(self, device: str):
        self.cv2 = None
        self.pi = None
        self.file = False
        if device == "pi":
            from picamera2 import Picamera2  # system package on Raspberry Pi OS
            self.pi = Picamera2()
            self.pi.configure(self.pi.create_video_configuration(main={"size": (640, 480), "format": "RGB888"}))
            self.pi.start()
        import cv2  # needed for JPEG encoding in both cases
        self.cv2 = cv2
        if self.pi is None:
            self.file = not device.isdigit()  # a video file (tests) instead of a webcam
            self.cap = cv2.VideoCapture(int(device) if device.isdigit() else device)
            if not self.cap.isOpened():
                raise RuntimeError(f"camera {device} not available")

    def grab(self):
        if self.pi is not None:
            return self.pi.capture_array()
        ok, img = self.cap.read()
        if not ok and self.file:
            self.cap.set(self.cv2.CAP_PROP_POS_FRAMES, 0)  # a test video loops
            ok, img = self.cap.read()
        if not ok:
            raise RuntimeError("camera read failed")
        return img

    def encode(self, img) -> bytes:
        h, w = img.shape[:2]
        if w > WIDTH:
            img = self.cv2.resize(img, (WIDTH, int(h * WIDTH / w)), interpolation=self.cv2.INTER_AREA)
        ok, buf = self.cv2.imencode(".jpg", img, [self.cv2.IMWRITE_JPEG_QUALITY, QUALITY])
        if not ok:
            raise RuntimeError("JPEG encode failed")
        return buf.tobytes()

    def small_gray(self, img):
        g = self.cv2.cvtColor(img, self.cv2.COLOR_BGR2GRAY)
        return self.cv2.resize(g, (32, 24), interpolation=self.cv2.INTER_AREA).astype("int16")

    def close(self):
        if self.pi is not None:
            self.pi.stop()
        elif self.cv2 is not None:
            self.cap.release()


def frame_bytes(task_id: str, n: int, jpeg: bytes) -> bytes:
    return hashlib.md5(task_id.encode()).digest()[:8] + struct.pack(">II", n, 0) + jpeg


def make_camera_tool(device: str):
    """Returns the async tool function for camera.stream on [device] ("0", "pi", a path)."""

    async def run(ctx) -> None:
        drone, task = ctx.drone, ctx.task
        to = (task.get("input") or {}).get("to")
        if not to:
            raise RuntimeError("camera task has no Brain to send to")
        loop = asyncio.get_running_loop()
        src = await loop.run_in_executor(None, Source, device)
        sent = 0
        window_start = time.monotonic()
        last_sent = 0.0
        prev = None
        n = 0
        ws = None
        try:
            while True:
                # (Re)connect to whoever runs the Brain task now (it may move).
                holder = drone.task_holder(to)
                if ws is None or ws.closed:
                    peer = drone.peers.get(holder) if holder else None
                    if peer is None or not peer.ip or not peer.port:
                        await asyncio.sleep(1)
                        continue
                    try:
                        ws = await drone.http.ws_connect(f"http://{peer.ip}:{peer.port}/data", heartbeat=None)
                        # Signed opener as TEXT; the Brain accepts binary frames only after it.
                        await ws.send_str(drone.seal("frame", {"to": to, "task": task["id"]}).decode())
                        drone.log("task", f"Frames link open: {drone.display(holder)} ← {task['id']}")
                    except (aiohttp.ClientError, OSError, asyncio.TimeoutError):
                        ws = None
                        await asyncio.sleep(1)
                        continue
                img = await loop.run_in_executor(None, src.grab)
                now = time.monotonic()
                small = src.small_gray(img)
                moved = prev is None or float(abs(small - prev).mean()) > 4.0
                prev = small
                if moved or now - last_sent >= KEEPALIVE_S:
                    jpeg = await loop.run_in_executor(None, src.encode, img)
                    if len(jpeg) <= MAX_FRAME:
                        n += 1
                        await ws.send_bytes(frame_bytes(task["id"], n, jpeg))
                        last_sent = now
                        sent += 1
                if now - window_start >= 2:
                    drone.profile.live["cam_fps10"] = round(sent * 10 / (now - window_start))
                    sent, window_start = 0, now
                await asyncio.sleep(max(0.0, MIN_GAP_S - (time.monotonic() - now)))
        finally:
            drone.profile.live.pop("cam_fps10", None)
            if ws is not None:
                await ws.close()
            await loop.run_in_executor(None, src.close)

    return run
