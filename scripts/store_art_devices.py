#!/usr/bin/env python3
"""Builds the iPhone and Mac App Store screenshots in the style of scripts/store_art.py: a headline over
a pastel background, and the real screenshot in a device (iPhone) or as a window (Mac).

    python3 scripts/store_art_devices.py iphone      # build/store-art-iphone/<locale>/NN-name.png, 1320 x 2868
    python3 scripts/store_art_devices.py mac         # build/store-art-mac/<locale>/NN-name.png, 2880 x 1800
    python3 scripts/store_art_devices.py mac de-DE   # one locale

The raw shots come from `DEVICE="iPhone 17 Pro Max" OUT=docs/screenshots/appstore-iphone scripts/screenshots.sh`
and `scripts/screenshots-mac.sh` (docs/screenshots/appstore-mac/); the headlines are the ones of the iPad
set (docs/appstore/headlines.json) except the first, which docs/appstore/headlines-devices.json words without the Pencil. Output is flattened RGB, as App Store Connect wants it.
"""
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import store_art as base  # noqa: E402

ROOT = base.ROOT
HEADLINES = base.HEADLINES
# The first headline of the iPad set is about the Apple Pencil, which an iPhone or a Mac does not have.
OVERRIDES = ROOT / "docs/appstore/headlines-devices.json"
SLIDES = base.SLIDES
PHONE = {"raw": ROOT / "docs/screenshots/appstore-iphone", "out": ROOT / "build/store-art-iphone", "size": (1320, 2868)}
MAC = {"raw": ROOT / "docs/screenshots/appstore-mac", "out": ROOT / "build/store-art-mac", "size": (2880, 1800)}


def background(slide, size):
    base.W, base.H = size
    canvas = base.gradient(*slide["bg"]).convert("RGBA")
    tint = tuple(int(slide["bg"][1][i:i + 2], 16) for i in (1, 3, 5))
    base.soft_circles(canvas, tuple(max(0, c - 25) for c in tint))
    return canvas


def phone(canvas, shot, top, width):
    w, h = canvas.size
    pad = 22
    body = shot.convert("RGB").resize((width, round(shot.height * width / shot.width)), Image.LANCZOS)
    x = (w - width) // 2
    outer = (x - pad, top, x + width + pad, top + body.height + 2 * pad)
    base.shadow(canvas, outer, 150, 60, 36, 120)
    frame = ImageDraw.Draw(canvas)
    frame.rounded_rectangle(outer, 150, fill="#15171C")
    frame.rounded_rectangle((outer[0] + 4, outer[1] + 4, outer[2] - 4, outer[3] - 4), 146, outline="#3A3D45", width=4)
    screen = base.rounded(body, 128)
    canvas.paste(screen, (x, top + pad), screen)


def chrome(image):
    """The snapshot is the window's content at 2x, so the title bar that macOS draws on top (the three buttons
    and the name) is missing: put it back where the app leaves room for it."""
    scale = image.width / 2560
    draw = ImageDraw.Draw(image)
    for x, colour in ((32, "#FF5F57"), (78, "#FEBC2E"), (124, "#28C840")):
        r = 12 * scale
        draw.ellipse((x * scale - r, 32 * scale - r, x * scale + r, 32 * scale + r), fill=colour)
    face = base.font(base.DEMI, round(26 * scale))
    title = "NotesCraft"
    draw.text(((image.width - draw.textlength(title, font=face)) / 2, 32 * scale), title,
              font=face, fill=(255, 255, 255, 215), anchor="lm")
    return image


def window(canvas, shot, top, width):
    """The Mac window as it is, on a soft shadow."""
    w, _ = canvas.size
    image = chrome(shot.convert("RGBA"))
    # A window shot of a rounded window can carry transparent corners; one that does not gets them here.
    if image.getchannel("A").getextrema()[0] == 255:
        image = base.rounded(image.convert("RGB"), 36)
    height = round(image.height * width / image.width)
    image = image.resize((width, height), Image.LANCZOS)
    x = (w - width) // 2
    base.shadow(canvas, (x, top, x + width, top + height), 40, 50, 36, 130)
    canvas.paste(image, (x, top), image)


def build(kind, locale, texts):
    spec = PHONE if kind == "iphone" else MAC
    folder = spec["out"] / locale
    folder.mkdir(parents=True, exist_ok=True)
    for number, slide in enumerate(SLIDES, 1):
        raw = spec["raw"] / (slide["name"] + ".png")
        if not raw.exists():
            continue
        shot = Image.open(raw)
        canvas = background(slide, spec["size"])
        # The wide Mac canvas has less height to spare: a smaller headline, higher up.
        top, size = (150, 132) if kind == "iphone" else (70, 100)
        bottom = base.headline(canvas, texts[slide["name"]], slide["ink"], top=top, max_size=size)
        if kind == "iphone":
            phone(canvas, shot, bottom + 60, 1040)
        else:
            window(canvas, shot, bottom + 40, 2160)
        path = folder / f"{number:02d}-{slide['name'].split('-', 1)[1]}.png"
        canvas.convert("RGB").save(path, optimize=True)
        print("wrote", path.relative_to(ROOT), canvas.size)


if __name__ == "__main__":
    kind = sys.argv[1] if len(sys.argv) > 1 else "iphone"
    assert kind in ("iphone", "mac"), "usage: store_art_devices.py iphone|mac [locale]"
    data = json.loads(HEADLINES.read_text())
    overrides = json.loads(OVERRIDES.read_text())[kind]
    for locale in sys.argv[2:] or list(data):
        build(kind, locale, {**data[locale], **overrides.get(locale, {})})
