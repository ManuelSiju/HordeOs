"""Mesh key, mesh id, HMAC and the join string."""

import base64
import hashlib
import hmac
import secrets
from urllib.parse import parse_qs, urlparse

KEY_BYTES = 32  # 256-bit shared mesh key


def new_key() -> bytes:
    return secrets.token_bytes(KEY_BYTES)


def mesh_id(key: bytes) -> str:
    """First 8 hex chars of SHA-256(key). Public: identifies the horde, reveals nothing."""
    return hashlib.sha256(key).hexdigest()[:8]


def hmac_hex(key: bytes, data: bytes) -> str:
    return hmac.new(key, data, hashlib.sha256).hexdigest()


def hmac_equal(a: str, b: str) -> bool:
    return hmac.compare_digest(a.encode("ascii"), b.encode("ascii"))


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")


def _unb64url(text: str) -> bytes:
    return base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))


def make_join_string(key: bytes, peers: list[str]) -> str:
    """hordeos://join?m=<mesh id>&k=<base64url key>&p=ip:port,ip:port"""
    out = f"hordeos://join?m={mesh_id(key)}&k={_b64url(key)}"
    if peers:
        out += "&p=" + ",".join(peers)
    return out


def parse_join_string(text: str) -> tuple[bytes, list[str]]:
    """Return (key, peers). Raises ValueError if malformed or the mesh id doesn't match the key."""
    url = urlparse(text.strip())
    if url.scheme != "hordeos" or url.netloc != "join":
        raise ValueError("not a hordeos://join string")
    q = parse_qs(url.query)
    try:
        key = _unb64url(q["k"][0])
    except (KeyError, ValueError) as exc:
        raise ValueError("join string has no valid key") from exc
    if len(key) != KEY_BYTES:
        raise ValueError("mesh key must be 32 bytes")
    if q.get("m", [mesh_id(key)])[0] != mesh_id(key):
        raise ValueError("mesh id does not match key (typo?)")
    peers = [p for p in q.get("p", [""])[0].split(",") if p]
    return key, peers
