"""Generate tests/protocol_vectors.json — the shared cross-language test vectors.

Python is the reference implementation. Dart (drone_app/test/) and C++
(drone_esp32, M2) must reproduce every canonical string and signature here and
reach the same verdict on every "open" case.

Run:  drone_py/.venv/bin/python tests/gen_vectors.py
"""

import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "drone_py"))

from hordeos_drone.canonical import CanonicalError, canonical  # noqa: E402
from hordeos_drone.crypto import mesh_id  # noqa: E402
from hordeos_drone.envelope import seal, seal_raw, sign_bytes  # noqa: E402

# Fixed, public test key. NEVER use for a real horde.
KEY = bytes(range(32))
OTHER_KEY = bytes(range(1, 33))
MESH = mesh_id(KEY)
A = "0f1e2d3c-4b5a-4968-8778-695a4b3c2d1e"
B = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
BOOT_SEQ = 7 * 2**32 + 1  # boot_count 7, first message


def canonical_cases():
    ok = [
        ("empty object", {}),
        ("sorted keys", {"b": 1, "a": 2, "C": 3, "_": 4}),
        ("nested", {"z": {"y": [1, {"b": True, "a": None}], "x": []}, "a": [False, 0, -1]}),
        ("ascii string", {"name": "Galaxy A73"}),
        ("escapes", {"s": "quote\" backslash\\ slash/ nl\n cr\r tab\t bs\b ff\f"}),
        ("control chars", {"s": "\x00\x01\x1f\x7f"}),
        ("malayalam", {"kw": "രക്ഷിക്കണേ"}),
        ("emoji surrogates", {"e": "help 🆘 now"}),
        ("max safe int", {"n": 2**53 - 1, "m": -(2**53 - 1)}),
        ("boot seq", {"seq": BOOT_SEQ}),
    ]
    out = [{"name": n, "input": v, "canonical": canonical(v).decode("ascii")} for n, v in ok]
    bad = [
        ("float", {"load": 0.2}),
        ("integral float", {"ram_gb": 8.0}),
        ("int too big", {"n": 2**53}),
        ("non-ascii key", {"clé": 1}),
    ]
    for name, value in bad:
        try:
            canonical(value)
        except CanonicalError:
            out.append({"name": name, "input": value, "error": True})
        else:
            raise SystemExit(f"case {name} should have failed")
    return out


def envelope_cases():
    cases = [
        ("beacon", A, BOOT_SEQ, "beacon", 0,
         {"manifest": {"name": "Oppo A11k", "live": {"battery": 41, "charging": False, "load_pct": 20}},
          "port": 7700, "leader": "", "uptime_s": 12}),
        ("heartbeat", B, 1842, "heartbeat", 4, {"live": {"battery": 82, "thermal": "none"}}),
        ("unicode body", A, BOOT_SEQ + 1, "alert", 4, {"text": "രക്ഷിക്കണേ 🆘"}),
        ("empty body", B, 1, "leave", 0, {}),
    ]
    out = []
    for name, sender, seq, mtype, term, body in cases:
        env = {"v": 1, "mesh": MESH, "from": sender, "seq": seq, "type": mtype, "term": term, "body": body}
        wire = seal(KEY, MESH, sender, seq, mtype, term, body)
        canon = canonical(env)
        out.append({"name": name, "envelope": env, "canonical": canon.decode("ascii"),
                    "sig": wire[-66:-2].decode("ascii"), "wire": wire.decode("ascii")})
    return out


def open_cases():
    def env(**over):
        e = {"v": 1, "mesh": MESH, "from": A, "seq": 10, "type": "heartbeat", "term": 5, "body": {"x": 1}}
        e.update(over)
        return e

    good = seal_raw(KEY, env())
    tampered = good.replace(b'"x":1', b'"x":2')
    cases = [
        # name, wire bytes, current_term, prior seqs already accepted from A, expected verdict
        ("ok", good, 5, [], "ok"),
        ("ok newer term", seal_raw(KEY, env(term=6)), 5, [], "ok"),
        ("ok out-of-order within window", seal_raw(KEY, env(seq=8)), 5, [10, 9], "ok"),
        ("tampered body", tampered, 5, [], "sig"),
        ("wrong key", seal_raw(OTHER_KEY, env()), 5, [], "sig"),
        ("sig removed", good[:-74] + b"}", 5, [], "format"),
        ("sig uppercase", good[:-66] + good[-66:-2].upper() + b'"}', 5, [], "format"),
        ("oversize", seal_raw(KEY, env(body={"pad": "x" * 66000})), 5, [], "size"),
        ("broken json", sign_bytes(KEY, b'{"broken":}'), 5, [], "json"),
        ("missing field", seal_raw(KEY, {"v": 1, "mesh": MESH}), 5, [], "json"),
        ("bool seq", seal_raw(KEY, env(seq=True)), 5, [], "json"),
        ("wrong version", seal_raw(KEY, env(v=2)), 5, [], "version"),
        ("wrong mesh", seal_raw(KEY, env(mesh="deadbeef")), 5, [], "mesh"),
        ("other horde (own key, own mesh)", seal_raw(OTHER_KEY, env(mesh=mesh_id(OTHER_KEY))), 5, [], "mesh"),
        ("replay same seq", good, 5, [10], "replay"),
        ("replay older than window", seal_raw(KEY, env(seq=10)), 5, [100], "replay"),
        ("stale term", seal_raw(KEY, env(term=4)), 5, [], "term"),
        ("stale term ok for beacon", seal_raw(KEY, env(term=4, type="beacon")), 5, [], "ok"),
        ("stale term ok for hello", seal_raw(KEY, env(term=0, type="hello")), 5, [], "ok"),
    ]
    return [{"name": n, "wire": w.decode("ascii"), "current_term": t, "prior_seqs": p, "expect": e}
            for n, w, t, p, e in cases]


def main():
    vectors = {
        "comment": "Generated by tests/gen_vectors.py. Python is the reference. Test key only, never use for real.",
        "key_hex": KEY.hex(),
        "mesh": MESH,
        "canonical": canonical_cases(),
        "envelopes": envelope_cases(),
        "open": open_cases(),
    }
    path = ROOT / "tests" / "protocol_vectors.json"
    path.write_text(json.dumps(vectors, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"wrote {path} ({len(vectors['canonical'])} canonical, "
          f"{len(vectors['envelopes'])} envelopes, {len(vectors['open'])} open cases)")


if __name__ == "__main__":
    main()
