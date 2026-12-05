"""Seal and open signed envelopes (docs/OWNER_GUIDE.md "Protocol").

Wire form: canonical JSON of the envelope without "sig", with
',"sig":"<64 hex>"' inserted before the final '}'. The receiver checks the
HMAC over the raw bytes minus that suffix, so it never re-canonicalizes.
"""

import json
import re

from . import PROTOCOL_VERSION
from .canonical import canonical
from .crypto import hmac_equal, hmac_hex

MAX_JSON_BYTES = 64 * 1024
SIG_SUFFIX_LEN = 74  # len(',"sig":"') + 64 + len('"}')
_SUFFIX_RE = re.compile(rb',"sig":"([0-9a-f]{64})"\}\Z')

# Messages that may carry an older term: they are how a drone learns the term.
TERM_EXEMPT = {"beacon", "hello"}

_FIELDS = {"v": int, "mesh": str, "from": str, "seq": int, "type": str, "term": int, "body": dict}


class Drop(Exception):
    """A message we refuse. reason is one of: size, format, sig, json, version, mesh, replay, term."""

    def __init__(self, reason: str, detail: str = ""):
        super().__init__(f"{reason}: {detail}" if detail else reason)
        self.reason = reason
        self.detail = detail


def seal(key: bytes, mesh: str, sender: str, seq: int, msg_type: str, term: int, body: dict) -> bytes:
    env = {"v": PROTOCOL_VERSION, "mesh": mesh, "from": sender, "seq": seq,
           "type": msg_type, "term": term, "body": body}
    return seal_raw(key, env)


def seal_raw(key: bytes, env: dict) -> bytes:
    """Sign any dict (used by tests to build deliberately bad envelopes)."""
    canon = canonical(env)
    return sign_bytes(key, canon)


def sign_bytes(key: bytes, canon: bytes) -> bytes:
    sig = hmac_hex(key, canon)
    return canon[:-1] + b',"sig":"' + sig.encode("ascii") + b'"}'


def wire_mesh(raw: bytes) -> str | None:
    """Top-level mesh id of a canonical wire message, without parsing it.

    Keys are sorted, so "body" comes before "mesh" and only "seq", "sig", "term",
    "type", "v" follow it: the LAST '"mesh":"' is the envelope's own.
    """
    i = raw.rfind(b'"mesh":"')
    if i < 0:
        return None
    j = raw.find(b'"', i + 8)
    if j < 0 or j - (i + 8) > 64:
        return None
    try:
        return raw[i + 8:j].decode("ascii")
    except UnicodeDecodeError:
        return None


def open_envelope(key: bytes, mesh: str, raw: bytes, replay=None, current_term: int | None = None) -> dict:
    """Verify and parse. Returns the envelope dict (with "sig"), or raises Drop."""
    if len(raw) > MAX_JSON_BYTES:
        raise Drop("size", f"{len(raw)} bytes")
    match = _SUFFIX_RE.search(raw)
    if match is None or len(raw) < SIG_SUFFIX_LEN + 2:
        raise Drop("format", "missing or malformed sig")
    # Another horde on the same Wi-Fi is not an attack (docs/OWNER_GUIDE.md D14): read the
    # top-level mesh id before the HMAC so the caller can drop it silently.
    other = wire_mesh(raw)
    if other is not None and other != mesh:
        raise Drop("mesh", f"mesh={other}")
    signed = raw[:-SIG_SUFFIX_LEN] + b"}"
    if not hmac_equal(hmac_hex(key, signed), match.group(1).decode("ascii")):
        raise Drop("sig", "HMAC mismatch")
    try:
        env = json.loads(raw)
    except (ValueError, UnicodeDecodeError) as exc:
        raise Drop("json", str(exc)) from exc
    if not isinstance(env, dict):
        raise Drop("json", "not an object")
    for name, kind in _FIELDS.items():
        value = env.get(name)
        if not isinstance(value, kind) or (kind is int and isinstance(value, bool)):
            raise Drop("json", f"field {name!r} missing or wrong type")
    if env["v"] != PROTOCOL_VERSION:
        raise Drop("version", f"v={env['v']}")
    if env["mesh"] != mesh:
        raise Drop("mesh", f"mesh={env['mesh']}")
    check_fresh(env, replay, current_term)
    return env


def check_fresh(env: dict, replay=None, current_term: int | None = None) -> None:
    """Steps 7-8 (replay, term). Split out so a drone can first look at env["from"]."""
    if replay is not None and not replay.accept(env["from"], env["seq"]):
        raise Drop("replay", f"seq={env['seq']} from {env['from'][:8]}")
    if current_term is not None and env["type"] not in TERM_EXEMPT and env["term"] < current_term:
        raise Drop("term", f"term {env['term']} < {current_term}")
