#!/usr/bin/env python3
"""Generate the HordeOS app icons from the mesh mark (docs/OWNER_GUIDE.md "UI and design").

Three nodes in a triangle, #FAFAFA on #09090B. Same geometry as the HordeMark
widget and the prototype SVG (24-unit viewbox). Dev tool only: needs Pillow.

    python3 tools/make_icons.py      # rewrites drone_app android + web icons
"""
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent / "drone_app"
BG = (9, 9, 11, 255)        # #09090B
FG = (250, 250, 250, 255)   # #FAFAFA
SS = 4                      # supersampling for smooth edges

NODES = [(12, 5), (5, 18), (19, 18)]
LINKS = [((10.5, 7.2), (6.5, 15.8)), ((13.5, 7.2), (17.5, 15.8)), ((7.5, 18), (16.5, 18))]


def mark(size: int, scale: float, bg, radius: float) -> Image.Image:
    """Icon of `size` px: background `bg` (or transparent) with corner `radius`
    (fraction of size), mark drawn over the central `scale` fraction."""
    s = size * SS
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    if bg:
        d.rounded_rectangle([0, 0, s - 1, s - 1], radius=radius * s, fill=bg)
    box = s * scale
    off = (s - box) / 2
    u = box / 24  # one viewbox unit
    def p(x, y):
        return off + x * u, off + y * u
    w = 2.2 * u
    for a, b in LINKS:
        d.line([p(*a), p(*b)], fill=FG, width=round(w))
        for x, y in (a, b):  # round caps
            cx, cy = p(x, y)
            d.ellipse([cx - w / 2, cy - w / 2, cx + w / 2, cy + w / 2], fill=FG)
    for x, y in NODES:
        cx, cy = p(x, y)
        r_out, r_in = 2.5 * u + w / 2, 2.5 * u - w / 2
        d.ellipse([cx - r_out, cy - r_out, cx + r_out, cy + r_out], fill=FG)
        d.ellipse([cx - r_in, cy - r_in, cx + r_in, cy + r_in], fill=bg if bg else (0, 0, 0, 0))
    return img.resize((size, size), Image.LANCZOS)


def main() -> None:
    res = ROOT / "android/app/src/main/res"
    legacy = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
    for dpi, px in legacy.items():
        mark(px, 0.62, BG, 0.22).save(res / f"mipmap-{dpi}/ic_launcher.png")
        # Adaptive icon foreground (108 dp canvas, mark inside the 66 dp safe zone).
        mark(round(px * 108 / 48), 0.40, None, 0).save(res / f"mipmap-{dpi}/ic_launcher_foreground.png")
    anydpi = res / "mipmap-anydpi-v26"
    anydpi.mkdir(exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '    <monochrome android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        '</adaptive-icon>\n')
    (res / "values/ic_launcher_background.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
        '    <color name="ic_launcher_background">#09090B</color>\n</resources>\n')

    web = ROOT / "web"
    mark(192, 0.62, BG, 0.22).save(web / "icons/Icon-192.png")
    mark(512, 0.62, BG, 0.22).save(web / "icons/Icon-512.png")
    mark(192, 0.50, BG, 0).save(web / "icons/Icon-maskable-192.png")
    mark(512, 0.50, BG, 0).save(web / "icons/Icon-maskable-512.png")
    mark(32, 0.70, BG, 0.22).save(web / "favicon.png")
    print("icons written under", ROOT)


if __name__ == "__main__":
    main()
