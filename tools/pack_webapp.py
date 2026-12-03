#!/usr/bin/env python3
"""Copy the Flutter web build into the APK's native assets, trimmed.

Every phone then serves it at http://<phone>:7700/app/ (the iPhone Commander
opens it in Safari; no internet, no laptop). Run by `make webapp`.

Kept: the app (index.html, main.dart.js, bootstrap, assets/fonts...) and the two
CanvasKit builds browsers pick from (canvaskit/ for Safari/Firefox,
canvaskit/chromium/ for Chrome). Dropped: skwasm/wimp renderers (only used by
--wasm builds), debug symbols, and the detection models (the web build can't
run TFLite; phones load them from Flutter assets).
"""
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "drone_app" / "build" / "web"
DST = ROOT / "drone_app" / "android" / "app" / "src" / "main" / "assets" / "webapp"


def keep(rel: str) -> bool:
    name = rel.rsplit("/", 1)[-1]
    if name.endswith(".symbols"):
        return False
    if rel.startswith("canvaskit/") and (name.startswith("skwasm") or name.startswith("wimp")):
        return False
    if rel.startswith("assets/assets/models/"):
        return False
    return True


def main() -> int:
    if not (SRC / "index.html").exists():
        print(f"no web build in {SRC}; run: flutter build web", file=sys.stderr)
        return 1
    if 'href="/app/"' not in (SRC / "index.html").read_text():
        print("web build must use --base-href /app/ (make webapp)", file=sys.stderr)
        return 1
    if DST.exists():
        shutil.rmtree(DST)
    total = files = 0
    for f in sorted(SRC.rglob("*")):
        if not f.is_file():
            continue
        rel = f.relative_to(SRC).as_posix()
        if not keep(rel):
            continue
        out = DST / rel
        out.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(f, out)
        total += f.stat().st_size
        files += 1
    print(f"webapp: {files} files, {total / 1e6:.1f} MB -> {DST.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
