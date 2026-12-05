"""Build the ESP32 lite drone's protocol code for this machine and check it against
tests/protocol_vectors.json (the same vectors Dart and Python pass). Run:
    python3 tests/esp32/run_host_test.py      (needs g++)"""

import json
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def main() -> int:
    vec = json.loads((ROOT / "tests" / "protocol_vectors.json").read_text())
    if vec["key_hex"] != bytes(range(32)).hex():
        print("test key changed: update kTestKey in host_test.cpp")
        return 1
    exe = pathlib.Path(tempfile.mkdtemp()) / "esp32_host_test"
    subprocess.run(["g++", "-std=c++17", "-O1", "-Wall", "-Wextra", "-o", str(exe), str(HERE / "host_test.cpp")], check=True)
    cmds, expect = [], []
    for c in vec["canonical"]:
        # Feed the input as plain (non-canonical) JSON: spaces, raw UTF-8.
        cmds.append("C " + json.dumps(c["input"], ensure_ascii=False))
        expect.append(("ERR" if c.get("error") else c["canonical"], f"canonical: {c['name']}"))
    for e in vec["envelopes"]:
        cmds.append("O " + e["wire"])
        expect.append(("OK " + e["canonical"], f"open: {e['name']}"))
        cmds.append("S " + json.dumps(e["envelope"], ensure_ascii=False))
        expect.append((e["wire"], f"seal: {e['name']}"))
        bad = e["wire"].replace('"type":"', '"type":"x', 1)          # tampered body
        cmds.append("O " + bad)
        expect.append(("DROP sig", f"tampered: {e['name']}"))
    cmds += ["M", "R"]
    expect += [(vec["mesh"], "mesh id"), ("OK", "replay window")]
    out = subprocess.run([str(exe)], input="\n".join(cmds) + "\n", capture_output=True, text=True, check=True).stdout
    got = out.split("\n")
    fails = [f"{what}: expected {want!r}, got {g!r}" for (want, what), g in zip(expect, got) if want != g]
    for f in fails:
        print("FAIL", f)
    print(f"{len(expect) - len(fails)}/{len(expect)} ESP32 host checks passed")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
