"""Canonical JSON: the exact bytes that get signed.

Rule (see docs/OWNER_GUIDE.md "Protocol"): identical to
    json.dumps(obj, sort_keys=True, separators=(',', ':'), ensure_ascii=True)
but we first walk the object and refuse anything the Dart and C++ encoders
cannot reproduce byte-for-byte: floats, non-ASCII keys, non-string keys and
integers outside +/-(2^53 - 1).
"""

import json

MAX_SAFE_INT = 2**53 - 1


class CanonicalError(ValueError):
    pass


def _check(value, path="$"):
    # bool is a subclass of int in Python, so test it first.
    if value is None or isinstance(value, bool) or isinstance(value, str):
        return
    if isinstance(value, int):
        if abs(value) > MAX_SAFE_INT:
            raise CanonicalError(f"{path}: integer outside +/-2^53")
        return
    if isinstance(value, float):
        raise CanonicalError(f"{path}: floats are not allowed (use integers)")
    if isinstance(value, (list, tuple)):
        for i, item in enumerate(value):
            _check(item, f"{path}[{i}]")
        return
    if isinstance(value, dict):
        for key, item in value.items():
            if not isinstance(key, str):
                raise CanonicalError(f"{path}: object key {key!r} is not a string")
            if not key.isascii():
                raise CanonicalError(f"{path}: object key {key!r} is not ASCII")
            _check(item, f"{path}.{key}")
        return
    raise CanonicalError(f"{path}: unsupported type {type(value).__name__}")


def canonical(value) -> bytes:
    """Return canonical JSON bytes (pure ASCII) or raise CanonicalError."""
    _check(value)
    text = json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    return text.encode("ascii")
