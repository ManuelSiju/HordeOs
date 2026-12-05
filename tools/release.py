#!/usr/bin/env python3
"""Release helper behind `make keystore` and `make release` (stdlib only).

keystore  One time: make the release signing key OUTSIDE the repo
          (~/.config/hordeos/release/hordeos-release.jks, random password) and
          write drone_app/android/key.properties (gitignored, mode 600) that
          Gradle reads. Back both up: Android only installs updates signed with
          the same key.
pack      After `make build`: copy the per-ABI release APKs to release/ with
          clear names, check each is signed with the release key (not the
          debug key) using apksigner, and write release/SHA256SUMS and
          release/SIZES.md (the table the README quotes).
          --flavor store (make store): the store-flavor APKs plus the signed
          Play App Bundle (.aab) go to store/build/ with their own SHA256SUMS.
"""

import argparse
import glob
import hashlib
import os
import pathlib
import re
import secrets
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "drone_app"
APK_DIR = APP / "build" / "app" / "outputs" / "flutter-apk"
KEY_PROPS = APP / "android" / "key.properties"
KEY_DIR = pathlib.Path.home() / ".config" / "hordeos" / "release"
KEYSTORE = KEY_DIR / "hordeos-release.jks"
OUT = ROOT / "release"
STORE_OUT = ROOT / "store" / "build"
AAB = APP / "build" / "app" / "outputs" / "bundle" / "storeRelease" / "app-store-release.aab"
ALIAS = "hordeos"

# Which phone takes which file (DEVELOPMENT_NOTES.md section 3). ABIs: `make doctor` shows each phone's.
ABI_NOTE = {
    "arm64-v8a": "64-bit Android phones: Oppo A11k (installed and run), Galaxy A73",
    "armeabi-v7a": "32-bit Android phones: old phones that run a 32-bit system "
                   "(check the J7 Max / J7 Prime with `make doctor`)",
    "x86_64": "emulators / x86 Chromebooks only (no demo phone)",
    "aab": "Google Play upload (Play builds the per-phone APKs from it)",
}


def fail(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(1)


def cmd_keystore(_):
    if KEY_PROPS.exists():
        fail(f"{KEY_PROPS.relative_to(ROOT)} already exists: keep using that key "
             "(a new key cannot update apps installed with the old one).")
    if KEYSTORE.exists():
        fail(f"{KEYSTORE} exists but key.properties is missing: restore key.properties from your backup.")
    keytool = shutil.which("keytool")
    if not keytool:
        fail("keytool not found (it comes with the JDK 17 that Flutter uses).")
    KEY_DIR.mkdir(parents=True, exist_ok=True)
    os.chmod(KEY_DIR, 0o700)
    pw = secrets.token_urlsafe(24)
    # Password via environment, never on the command line (ps would show it).
    env = dict(os.environ, HORDEOS_KS_PW=pw)
    r = subprocess.run([keytool, "-genkeypair", "-keystore", str(KEYSTORE), "-storetype", "PKCS12",
                        "-alias", ALIAS, "-keyalg", "RSA", "-keysize", "4096", "-validity", "10000",
                        "-dname", "CN=HordeOS, O=HordeOS", "-storepass:env", "HORDEOS_KS_PW",
                        "-keypass:env", "HORDEOS_KS_PW"], env=env, capture_output=True, text=True)
    if r.returncode != 0:
        fail(f"keytool failed: {r.stderr.strip() or r.stdout.strip()}")
    os.chmod(KEYSTORE, 0o600)
    KEY_PROPS.write_text(f"storeFile={KEYSTORE}\nstorePassword={pw}\nkeyAlias={ALIAS}\nkeyPassword={pw}\n")
    os.chmod(KEY_PROPS, 0o600)
    print(f"Release key: {KEYSTORE}")
    print(f"Gradle config: {KEY_PROPS.relative_to(ROOT)} (gitignored, holds the password)")
    print("Back up BOTH files somewhere safe and private. Never commit them.")
    print("Phones with a build signed by the old (debug) key must uninstall it once:")
    print("  `make demo-reset` does that for you (it wipes app data anyway).")


def apksigner():
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    if not sdk:
        props = APP / "android" / "local.properties"
        m = re.search(r"sdk\.dir=(.*)", props.read_text()) if props.exists() else None
        sdk = m.group(1).strip() if m else str(pathlib.Path.home() / "Android" / "Sdk")
    found = sorted(glob.glob(os.path.join(sdk, "build-tools", "*", "apksigner")))
    if not found:
        fail(f"apksigner not found under {sdk}/build-tools")
    return found[-1]


def cert_of(signer, apk):
    r = subprocess.run([signer, "verify", "--print-certs", str(apk)], capture_output=True, text=True)
    if r.returncode != 0:
        return None, None
    dn = re.search(r"certificate DN: (.*)", r.stdout)
    sha = re.search(r"certificate SHA-256 digest: (\w+)", r.stdout)
    return (dn.group(1) if dn else "?"), (sha.group(1) if sha else "?")


def aab_signer(aab):
    """Signer DN of an .aab (a jar-signed zip; apksigner does not read bundles)."""
    r = subprocess.run(["keytool", "-printcert", "-jarfile", str(aab)], capture_output=True, text=True)
    m = re.search(r"Owner:\s*(.+)", r.stdout)
    return m.group(1).strip() if r.returncode == 0 and m else None


def cmd_pack(a):
    apks = sorted(APK_DIR.glob(f"app-*-{a.flavor}-release.apk"))
    if not apks:
        fail(f"no {a.flavor} release APKs in {APK_DIR.relative_to(ROOT)}: run make build")
    version = "0"
    pub = (APP / "pubspec.yaml").read_text()
    m = re.search(r"^version:\s*(\S+)", pub, re.M)
    if m:
        version = m.group(1).split("+")[0]
    signer = apksigner()
    out = STORE_OUT if a.flavor == "store" else OUT
    out.mkdir(parents=True, exist_ok=True)
    rows, sums = [], []
    for apk in apks:
        abi = apk.name[len("app-"):-len(f"-{a.flavor}-release.apk")]
        dn, sha = cert_of(signer, apk)
        if dn is None:
            fail(f"{apk.name}: signature does not verify")
        if "Android Debug" in dn:
            fail(f"{apk.name} is signed with the DEBUG key. Run `make keystore` once, then `make build` again.")
        name = f"hordeos-{version}-{a.flavor}-{abi}.apk"
        dest = out / name
        shutil.copy2(apk, dest)
        digest = hashlib.sha256(dest.read_bytes()).hexdigest()
        sums.append(f"{digest}  {name}")
        rows.append((name, abi, dest.stat().st_size / 1e6))
    if a.flavor == "store":
        if not AAB.exists():
            fail(f"no {AAB.relative_to(ROOT)}: run make store")
        owner = aab_signer(AAB)
        if owner is None or "Android Debug" in owner:
            fail(f"{AAB.name} is unsigned or signed with the DEBUG key")
        name = f"hordeos-{version}-store.aab"
        shutil.copy2(AAB, out / name)
        sums.append(f"{hashlib.sha256((out / name).read_bytes()).hexdigest()}  {name}")
        rows.append((name, "aab", (out / name).stat().st_size / 1e6))
    (out / "SHA256SUMS").write_text("\n".join(sums) + "\n")
    lines = ["| File | Size | For |", "|---|---|---|"]
    lines += [f"| `{n}` | {mb:.1f} MB | {ABI_NOTE.get(abi, abi)} |" for n, abi, mb in rows]
    (out / "SIZES.md").write_text("\n".join(lines) + "\n")
    print("\n".join(lines))
    print(f"\nSigned by: {dn}\nCert SHA-256: {sha}")
    print(f"Written to {out.relative_to(ROOT)}/ (+ SHA256SUMS, SIZES.md). Install: make install, or adb install <file>.")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("keystore")
    k = sub.add_parser("pack")
    k.add_argument("--flavor", default="demo", choices=["demo", "store"])
    a = p.parse_args()
    {"keystore": cmd_keystore, "pack": cmd_pack}[a.cmd](a)


if __name__ == "__main__":
    main()
