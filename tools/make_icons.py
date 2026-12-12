#!/usr/bin/env python3
"""Android, iOS and macOS app icons from docs/printvoyant-icon-large.png.

- Adaptive icon (Android 8+): a full-bleed layer made from the tile's
  inside, with the artwork scaled into the safe zone (a 66 dp circle of
  the 108 dp layer), so any launcher mask shape shows all of it.
- Legacy icons (Android 7): the rounded tile itself.
- iOS: one opaque 1024 px square (Xcode makes the other sizes), cut from
  the full-bleed layer like the Play Store icon; iOS rounds the corners.
- macOS: the rounded tile itself, 824 px inside a clear 1024 px square
  (Apple's icon grid), at every size flutter create's Contents.json names.

Usage: python3 tools/make_icons.py
"""
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "docs/printvoyant-icon-large.png"
RES = ROOT / "android/app/src/main/res"
IOS_ICONS = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
MAC_ICONS = ROOT / "macos/Runner/Assets.xcassets/AppIcon.appiconset"

DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}

im = Image.open(SRC).convert("RGBA")
tile = im.crop(im.split()[3].getbbox())          # rounded tile with halo
tw = tile.width
inset = round(tw * 0.075)                         # clear of halo and corners
inner = tile.crop((inset, inset, tw - inset, tw - inset))
iw = inner.width

# Artwork (eye and ring) half-width in the inner crop, measured on the
# source: the eye tips sit ~0.38 of the tile width from its centre.
art_half = tw * 0.382
SAFE_RADIUS = 31.0                                 # dp, inside the 33 dp safe circle


def _edge_colour(row: int) -> tuple:
    strip = inner.crop((iw // 4, row, 3 * iw // 4, row + 4)).resize((1, 1), Image.LANCZOS)
    return strip.getpixel((0, 0))[:3]


TOP = _edge_colour(0)
BOTTOM = _edge_colour(iw - 4)


def adaptive_layer(px: int) -> Image.Image:
    unit = px / 108.0
    scale = SAFE_RADIUS * unit / art_half
    size = round(iw * scale)
    # Outside the artwork: a plain vertical gradient in the tile's own top
    # and bottom edge colours, so square-ish masks show no seam.
    base = Image.new("RGBA", (px, px))
    draw = ImageDraw.Draw(base)
    for y in range(px):
        t = y / max(1, px - 1)
        draw.line([(0, y), (px, y)], fill=tuple(round(TOP[i] + (BOTTOM[i] - TOP[i]) * t) for i in range(3)) + (255,))
    art = inner.resize((size, size), Image.LANCZOS)
    mask = Image.new("L", (size, size), 0)
    feather = max(2, size // 40)
    ImageDraw.Draw(mask).rectangle((feather, feather, size - feather, size - feather), fill=255)
    mask = mask.filter(ImageFilter.GaussianBlur(feather / 2))
    off = (px - size) // 2
    base.paste(art, (off, off), mask)
    return base


for name, d in DENSITIES.items():
    folder = RES / f"mipmap-{name}"
    folder.mkdir(parents=True, exist_ok=True)
    adaptive_layer(round(108 * d)).save(folder / "ic_launcher_foreground.png", optimize=True)
    tile.resize((round(48 * d), round(48 * d)), Image.LANCZOS).save(folder / "ic_launcher.png", optimize=True)

any_dpi = RES / "mipmap-anydpi-v26"
any_dpi.mkdir(exist_ok=True)
(any_dpi / "ic_launcher.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background" />\n'
    '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
    '</adaptive-icon>\n'
)
r, g, b, _ = inner.resize((1, 1), Image.LANCZOS).getpixel((0, 0))
(RES / "values/ic_launcher_colors.xml").write_text(
    '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
    f'    <color name="ic_launcher_background">#{r:02X}{g:02X}{b:02X}</color>\n</resources>\n'
)


def square_icon(px: int) -> Image.Image:
    """The full-bleed layer's middle 72 of 108 dp: what a square mask shows."""
    full = adaptive_layer(px * 108 // 72)
    off = (full.width - px) // 2
    return full.crop((off, off, off + px, off + px))


# Play Store icon: 512 px, square; Play applies its own corner mask.
square_icon(512).save(ROOT / "docs/play-icon-512.png", optimize=True)

# iOS: no alpha allowed; replaces flutter create's per-size placeholders.
for old in IOS_ICONS.glob("*.png"):
    old.unlink()
square_icon(1024).convert("RGB").save(IOS_ICONS / "AppIcon-1024.png", optimize=True)
(IOS_ICONS / "Contents.json").write_text(json.dumps({
    "images": [{"filename": "AppIcon-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
    "info": {"author": "xcode", "version": 1},
}, indent=2) + "\n")
# macOS: no system mask, so the icon brings its own shape and margin.
mac = Image.new("RGBA", (1024, 1024))
mac_tile = tile.resize((824, 824), Image.LANCZOS)
mac.paste(mac_tile, (100, 100), mac_tile)
for px in (16, 32, 64, 128, 256, 512, 1024):
    mac.resize((px, px), Image.LANCZOS).save(MAC_ICONS / f"app_icon_{px}.png", optimize=True)

print("background colour", f"#{r:02X}{g:02X}{b:02X}")
