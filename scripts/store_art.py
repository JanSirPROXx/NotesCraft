#!/usr/bin/env python3
"""Builds the App Store screenshots: a headline over a pastel background and the real app screenshot in an
iPad frame, with a zoomed detail floating over it. The raw screenshots come from scripts/screenshots.sh
(docs/screenshots/appstore/), the headlines are in docs/appstore/headlines.json (one set per locale).

    python3 scripts/store_art.py            # all locales -> build/store-art/<locale>/NN-name.png
    python3 scripts/store_art.py en-US      # one locale

Output is 2064 x 2752 (iPad 13"), flattened RGB without transparency, as App Store Connect wants it.
"""
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "docs/screenshots/appstore"
OUT = ROOT / "build/store-art"
HEADLINES = ROOT / "docs/appstore/headlines.json"
FONT = "/System/Library/Fonts/Avenir Next.ttc"
BOLD, DEMI, MEDIUM = 0, 2, 5
W, H = 2064, 2752

# name of the raw screenshot, background (top, bottom), text colour, detail card (source box in the raw
# screenshot, scale, centre on the canvas, tilt in degrees)
SLIDES = [
    {"name": "1-notes", "bg": ("#FBF0C8", "#F6E3A0"), "ink": "#3F2D0E",
     "card": {"box": (190, 1080, 1330, 1310), "scale": 1.3, "at": (1032, 2430), "tilt": -2}},
    {"name": "2-circuit", "bg": ("#E9E0FA", "#D9CBF4"), "ink": "#2E1F5A",
     "card": {"box": (560, 960, 1660, 1260), "scale": 1.35, "at": (1032, 2400), "tilt": 2}},
    {"name": "3-graph", "bg": ("#DCE9FD", "#C5DBFA"), "ink": "#17305E",
     "card": {"box": (605, 1320, 1706, 1706), "scale": 1.3, "at": (1032, 2380), "tilt": -2}},
    {"name": "4-whiteboard", "bg": ("#D9F3E6", "#BFE8D3"), "ink": "#103D2B",
     "card": {"box": (590, 1990, 1160, 2175), "scale": 1.75, "at": (1000, 2390), "tilt": 3}},
    {"name": "5-library", "bg": ("#FCE3DA", "#F8CDBE"), "ink": "#4D2214",
     "card": None},
]


def font(face, size):
    return ImageFont.truetype(FONT, size, index=face)


def gradient(top, bottom):
    base = Image.new("RGB", (W, H), top)
    low = Image.new("RGB", (W, H), bottom)
    mask = Image.linear_gradient("L").resize((W, H))
    return Image.composite(low, base, mask)


def soft_circles(canvas, tint):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    d.ellipse((-500, 150, 900, 1550), fill=tint + (90,))
    d.ellipse((1300, -450, 2600, 850), fill=tint + (70,))
    layer = layer.filter(ImageFilter.GaussianBlur(160))
    canvas.paste(layer, (0, 0), layer)


def rounded(img, radius):
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, *img.size), radius, fill=255)
    out = img.convert("RGBA")
    out.putalpha(mask)
    return out


def shadow(canvas, box, radius, blur, offset, alpha):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    x0, y0, x1, y1 = box
    ImageDraw.Draw(layer).rounded_rectangle((x0, y0 + offset, x1, y1 + offset), radius, fill=(20, 20, 40, alpha))
    layer = layer.filter(ImageFilter.GaussianBlur(blur))
    canvas.paste(layer, (0, 0), layer)


def fit(draw, text, face, size, limit):
    while size > 40:
        f = font(face, size)
        if draw.textlength(text, font=f) <= limit:
            return f
        size -= 4
    return font(face, size)


def headline(canvas, lines, ink, top=150, max_size=132):
    d = ImageDraw.Draw(canvas)
    limit = W - 220
    first = fit(d, lines[0], BOLD, max_size, limit)
    second = fit(d, lines[1], DEMI, max_size, limit)
    # Both lines use the smaller of the two sizes so they read as one block.
    size = min(first.size, second.size)
    first, second = font(BOLD, size), font(DEMI, size)
    y = top
    for text, f, colour in ((lines[0], first, ink), (lines[1], second, ink + "CC")):
        x = (W - d.textlength(text, font=f)) / 2
        d.text((x, y), text, font=f, fill=colour)
        y += int(size * 1.22)
    return y


def device(canvas, shot, top):
    width = 1740
    pad = 30
    scale = width / shot.width
    body = shot.resize((width, round(shot.height * scale)), Image.LANCZOS)
    x = (W - width) // 2
    outer = (x - pad, top, x + width + pad, top + body.height + 2 * pad)
    shadow(canvas, outer, 130, 70, 40, 110)
    frame = ImageDraw.Draw(canvas)
    frame.rounded_rectangle(outer, 130, fill="#15171C")
    frame.rounded_rectangle((outer[0] + 5, outer[1] + 5, outer[2] - 5, outer[3] - 5), 125, outline="#3A3D45", width=4)
    screen = rounded(body, 98)
    canvas.paste(screen, (x, top + pad), screen)


def card(canvas, shot, spec):
    crop = shot.crop(spec["box"])
    crop = crop.resize((round(crop.width * spec["scale"]), round(crop.height * spec["scale"])), Image.LANCZOS)
    pad = 26
    tile = Image.new("RGBA", (crop.width + 2 * pad, crop.height + 2 * pad), (0, 0, 0, 0))
    ImageDraw.Draw(tile).rounded_rectangle((0, 0, *tile.size), 64, fill="#FFFFFF")
    inner = rounded(crop, 40)
    tile.paste(inner, (pad, pad), inner)
    pad_out = 140
    sheet = Image.new("RGBA", (tile.width + 2 * pad_out, tile.height + 2 * pad_out), (0, 0, 0, 0))
    glow = Image.new("RGBA", sheet.size, (0, 0, 0, 0))
    ImageDraw.Draw(glow).rounded_rectangle(
        (pad_out, pad_out + 30, pad_out + tile.width, pad_out + tile.height + 30), 64, fill=(20, 20, 40, 120))
    glow = glow.filter(ImageFilter.GaussianBlur(40))
    sheet.alpha_composite(glow)
    sheet.alpha_composite(tile, (pad_out, pad_out))
    sheet = sheet.rotate(spec["tilt"], resample=Image.BICUBIC, expand=True)
    cx, cy = spec["at"]
    canvas.paste(sheet, (cx - sheet.width // 2, cy - sheet.height // 2), sheet)


def build(locale, texts):
    folder = OUT / locale
    folder.mkdir(parents=True, exist_ok=True)
    for number, slide in enumerate(SLIDES, 1):
        shot = Image.open(RAW / (slide["name"] + ".png")).convert("RGB")
        canvas = gradient(*slide["bg"]).convert("RGBA")
        tint = tuple(int(slide["bg"][1][i:i + 2], 16) for i in (1, 3, 5))
        soft_circles(canvas, tuple(max(0, c - 25) for c in tint))
        bottom = headline(canvas, texts[slide["name"]], slide["ink"])
        device(canvas, shot, bottom + 70)
        if slide["card"]:
            card(canvas, shot, slide["card"])
        path = folder / f"{number:02d}-{slide['name'].split('-', 1)[1]}.png"
        canvas.convert("RGB").save(path, optimize=True)
        print("wrote", path.relative_to(ROOT))


if __name__ == "__main__":
    data = json.loads(HEADLINES.read_text())
    wanted = sys.argv[1:] or list(data)
    for locale in wanted:
        build(locale, data[locale])
