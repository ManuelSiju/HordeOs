"""Persistent drone identity and mesh key (~/.config/hordeos by default).

drone.json: {"id": uuid, "boot_count": n}
mesh.json:  {"key": base64url, "seeds": ["ip:port", ...]}   <- SECRET, mode 600, never commit
"""

import base64
import json
import os
import pathlib
import uuid

DEFAULT_HOME = pathlib.Path.home() / ".config" / "hordeos"


def _write_private(path: pathlib.Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, indent=1))
    os.chmod(tmp, 0o600)
    tmp.replace(path)


def load_identity(home: pathlib.Path) -> tuple[str, int]:
    """Return (drone id, boot count) and bump the boot count (seq = boot * 2^32 + n)."""
    path = home / "drone.json"
    data = json.loads(path.read_text()) if path.exists() else {}
    drone_id = data.get("id") or str(uuid.uuid4())
    boot = int(data.get("boot_count", 0)) + 1
    _write_private(path, {"id": drone_id, "boot_count": boot})
    return drone_id, boot


def save_identity_id(home: pathlib.Path, drone_id: str) -> None:
    path = home / "drone.json"
    data = json.loads(path.read_text()) if path.exists() else {}
    data["id"] = drone_id
    _write_private(path, data)


def save_mesh(home: pathlib.Path, key: bytes, seeds: list[str]) -> None:
    _write_private(home / "mesh.json", {"key": base64.urlsafe_b64encode(key).decode(), "seeds": seeds})


def load_mesh(home: pathlib.Path) -> tuple[bytes, list[str]] | None:
    path = home / "mesh.json"
    if not path.exists():
        return None
    data = json.loads(path.read_text())
    return base64.urlsafe_b64decode(data["key"]), list(data.get("seeds", []))
