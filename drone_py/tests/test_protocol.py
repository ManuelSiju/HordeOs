"""Python side of the shared protocol vectors (tests/protocol_vectors.json)."""

import json
import pathlib

import pytest

from hordeos_drone.canonical import CanonicalError, canonical
from hordeos_drone.crypto import make_join_string, mesh_id, new_key, parse_join_string
from hordeos_drone.envelope import Drop, open_envelope, seal
from hordeos_drone.replay import ReplayGuard, ReplayWindow

VECTORS = json.loads((pathlib.Path(__file__).resolve().parents[2] / "tests" / "protocol_vectors.json")
                     .read_text(encoding="utf-8"))
KEY = bytes.fromhex(VECTORS["key_hex"])
MESH = VECTORS["mesh"]


@pytest.mark.parametrize("case", VECTORS["canonical"], ids=lambda c: c["name"])
def test_canonical(case):
    if case.get("error"):
        with pytest.raises(CanonicalError):
            canonical(case["input"])
    else:
        assert canonical(case["input"]).decode("ascii") == case["canonical"]


@pytest.mark.parametrize("case", VECTORS["envelopes"], ids=lambda c: c["name"])
def test_envelope_signature(case):
    e = case["envelope"]
    wire = seal(KEY, e["mesh"], e["from"], e["seq"], e["type"], e["term"], e["body"])
    assert wire.decode("ascii") == case["wire"]
    assert canonical(e).decode("ascii") == case["canonical"]
    opened = open_envelope(KEY, MESH, wire)
    assert opened["sig"] == case["sig"]
    assert opened["body"] == e["body"]


@pytest.mark.parametrize("case", VECTORS["open"], ids=lambda c: c["name"])
def test_open(case):
    guard = ReplayGuard()
    wire = case["wire"].encode("ascii")
    sender = json.loads(wire)["from"] if case["expect"] != "json" else ""
    for seq in case["prior_seqs"]:
        assert guard.accept(sender, seq)
    if case["expect"] == "ok":
        open_envelope(KEY, MESH, wire, guard, case["current_term"])
    else:
        with pytest.raises(Drop) as info:
            open_envelope(KEY, MESH, wire, guard, case["current_term"])
        assert info.value.reason == case["expect"]


def test_replay_window_edges():
    w = ReplayWindow()
    assert w.accept(100)
    assert w.accept(37)        # 100-63: still inside the window
    assert not w.accept(36)    # 100-64: too old
    assert not w.accept(37)    # already seen
    assert w.accept(200)
    assert not w.accept(100)   # fell out of the window


def test_join_string_roundtrip():
    key = new_key()
    s = make_join_string(key, ["192.168.1.5:7700", "192.168.1.9:7700"])
    k2, peers = parse_join_string(s)
    assert k2 == key and peers == ["192.168.1.5:7700", "192.168.1.9:7700"]
    with pytest.raises(ValueError):
        parse_join_string(s.replace(f"m={mesh_id(key)}", "m=00000000"))
