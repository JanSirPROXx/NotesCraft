#!/usr/bin/env python3
"""Builds the App Store "creative assets": the product page header (21:9, 3840 x 1646) and the search result
image (3:2, 3840 x 2560). Both show one short phrase on a pastel backdrop with real crops of the app around it.
The raw screenshots come from scripts/screenshots.sh (docs/screenshots/appstore/), the phrases are the
"banner-header" and "banner-search" entries of docs/appstore/headlines.json (one set per locale).

    python3 scripts/store_banners.py              # all locales -> build/store-banners/{header,search}-<locale>.png
    python3 scripts/store_banners.py de-DE        # one locale
    python3 scripts/store_banners.py --guides     # also writes build/store-banners/guides/ with the safe areas drawn in

Apple crops these per device and only promises the "art safe area" (centred): everything that has to be read sits
inside it, the rest of the canvas is background and decoration. No alpha channel, no prices or logos (Apple's rules,
developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications).
"""
import json
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
from store_art import BOLD, DEMI, HEADLINES, RAW, ROOT, fit, font, rounded  # noqa: E402

OUT = ROOT / "build/store-banners"

HEADER = {"size": (3840, 1646), "safe": (1097, 493, 2743, 1154)}
SEARCH = {"size": (3840, 2560), "safe": (836, 765, 3004, 1795)}

# crops of the raw screenshots (x0, y0, x1, y1), chosen for what reads well when small
CROPS = {
    "graph": ("3-graph", (120, 1280, 2000, 2580)),
    "board": ("4-whiteboard", (260, 740, 1990, 2200)),
    "notes": ("1-notes", (150, 590, 1720, 1170)),
    "tools": ("1-notes", (0, 140, 2064, 350)),
    "files": ("5-library", (540, 80, 2064, 1130)),
}


def rgb(code):
    return tuple(int(code[i:i + 2], 16) for i in (1, 3, 5))


def backdrop(size, corners, blobs):
    """Diagonal gradient between two colours plus soft blobs (centre x, centre y, radius, rgba)."""
    top, bottom = rgb(corners[0]), rgb(corners[1])
    mid = tuple((a + b) // 2 for a, b in zip(top, bottom))
    seed = Image.new("RGB", (2, 2))
    for xy, colour in (((0, 0), top), ((1, 0), mid), ((0, 1), mid), ((1, 1), bottom)):
        seed.putpixel(xy, colour)
    canvas = seed.resize(size, Image.BILINEAR).convert("RGBA")
    for cx, cy, r, colour in blobs:
        mask = Image.new("L", (size[0] // 4, size[1] // 4), 0)
        ImageDraw.Draw(mask).ellipse(((cx - r) / 4, (cy - r) / 4, (cx + r) / 4, (cy + r) / 4), fill=colour[3])
        mask = mask.filter(ImageFilter.GaussianBlur(45)).resize(size, Image.BILINEAR)
        layer = Image.new("RGBA", size, colour[:3] + (0,))
        layer.putalpha(mask)
        canvas.alpha_composite(layer)
    return canvas


def ink_stroke(canvas, points, widths, colour):
    """A hand-drawn line: round dabs along the path, supersampled so the edge is smooth."""
    pad = int(max(widths)) + 6
    xs, ys = zip(*points)
    x0, y0 = int(min(xs)) - pad, int(min(ys)) - pad
    x1, y1 = int(max(xs)) + pad, int(max(ys)) + pad
    s = 3
    patch = Image.new("RGBA", ((x1 - x0) * s, (y1 - y0) * s), (0, 0, 0, 0))
    draw = ImageDraw.Draw(patch)
    for (x, y), w in zip(points, widths):
        r, cx, cy = w * s / 2, (x - x0) * s, (y - y0) * s
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=colour)
    patch = patch.resize((x1 - x0, y1 - y0), Image.LANCZOS)
    canvas.alpha_composite(patch, (x0, y0))


def underline(canvas, x0, x1, y, colour, width):
    """A loose pen swoosh under the second line of the phrase."""
    n = int((x1 - x0) / 2)
    points, widths = [], []
    for i in range(n + 1):
        t = i / n
        points.append((x0 + (x1 - x0) * t, y + 14 * math.sin(math.pi * t) + 6 * math.sin(4 * math.pi * t)))
        widths.append(width * (0.45 + 0.55 * math.sin(math.pi * min(1, t * 1.15))))
    ink_stroke(canvas, points, widths, colour)


def sticker(canvas, kind, centre, size, angle, fill, line):
    """Small doodles in the look of the app's own ink: star, tick, bolt."""
    s = 3
    n = int(size * 1.5)
    patch = Image.new("RGBA", (n * s, n * s), (0, 0, 0, 0))
    draw = ImageDraw.Draw(patch)
    c, r = n * s / 2, size * s / 2
    if kind == "star":
        pts = []
        for i in range(10):
            rad = r if i % 2 == 0 else r * 0.46
            pts.append((c + rad * math.sin(i * math.pi / 5), c - rad * math.cos(i * math.pi / 5)))
        draw.polygon(pts, fill=fill)
        draw.line(pts + [pts[0]], fill=line, width=int(size * s * 0.07), joint="curve")
    elif kind == "tick":
        pts = [(c - r * 0.8, c + r * 0.05), (c - r * 0.25, c + r * 0.62), (c + r * 0.85, c - r * 0.72)]
        w = int(size * s * 0.2)
        draw.line(pts, fill=fill, width=w, joint="curve")
        for x, y in (pts[0], pts[2]):
            draw.ellipse((x - w / 2, y - w / 2, x + w / 2, y + w / 2), fill=fill)
    elif kind == "bolt":
        raw = [(0.3, -1), (-0.5, 0.1), (0.0, 0.1), (-0.25, 1), (0.55, -0.25), (0.05, -0.25)]
        pts = [(c + x * r, c + y * r) for x, y in raw]
        draw.polygon(pts, fill=fill)
        draw.line(pts + [pts[0]], fill=line, width=int(size * s * 0.06), joint="curve")
    patch = patch.rotate(angle, resample=Image.BICUBIC).resize((n, n), Image.LANCZOS)
    canvas.alpha_composite(patch, (int(centre[0] - n / 2), int(centre[1] - n / 2)))


def card(canvas, key, scale, centre, tilt, pad=30, radius=64):
    """A crop of the real app on a white card with a soft shadow, tilted a little."""
    name, box = CROPS[key]
    shot = Image.open(RAW / (name + ".png")).convert("RGB").crop(box)
    shot = shot.resize((round(shot.width * scale), round(shot.height * scale)), Image.LANCZOS)
    tile = Image.new("RGBA", (shot.width + 2 * pad, shot.height + 2 * pad), (0, 0, 0, 0))
    ImageDraw.Draw(tile).rounded_rectangle((0, 0, *tile.size), radius, fill="#FFFFFF")
    inner = rounded(shot, max(8, radius - pad // 2))
    tile.paste(inner, (pad, pad), inner)
    margin = 220
    sheet = Image.new("RGBA", (tile.width + 2 * margin, tile.height + 2 * margin), (0, 0, 0, 0))
    glow = Image.new("RGBA", sheet.size, (0, 0, 0, 0))
    ImageDraw.Draw(glow).rounded_rectangle(
        (margin, margin + 34, margin + tile.width, margin + tile.height + 34), radius, fill=(20, 20, 50, 110))
    sheet.alpha_composite(glow.filter(ImageFilter.GaussianBlur(46)))
    sheet.alpha_composite(tile, (margin, margin))
    sheet = sheet.rotate(tilt, resample=Image.BICUBIC, expand=True)
    canvas.alpha_composite(sheet, (int(centre[0] - sheet.width / 2), int(centre[1] - sheet.height / 2)))


def phrase(canvas, lines, ink, ink2, centre_x, top, limit, start, swoosh):
    """Two centred lines (bold, then demi bold) and the swoosh under the second. Returns the bottom edge."""
    draw = ImageDraw.Draw(canvas)
    first, second = fit(draw, lines[0], BOLD, start, limit), fit(draw, lines[1], DEMI, start, limit)
    size = min(first.size, second.size)
    first, second = font(BOLD, size), font(DEMI, size)
    y = top
    for text, face, colour in ((lines[0], first, ink), (lines[1], second, ink2)):
        width = draw.textlength(text, font=face)
        draw.text((centre_x - width / 2, y), text, font=face, fill=colour)
        bottom = draw.textbbox((centre_x - width / 2, y), text, font=face)[3]
        y += int(size * 1.2)
        last_width = width
    underline(canvas, centre_x - last_width / 2, centre_x + last_width / 2, bottom + size * 0.08, swoosh,
              size * 0.075)
    return bottom


def left_block(canvas, lines, ink, ink2, x, centre_y, limit, start, swoosh):
    """Two big lines, a swoosh under the second and a small third line, left aligned, centred on centre_y."""
    draw = ImageDraw.Draw(canvas)
    first, second = fit(draw, lines[0], BOLD, start, limit), fit(draw, lines[1], BOLD, start, limit)
    size = min(first.size, second.size)
    first, second = font(BOLD, size), font(BOLD, size)
    small = fit(draw, lines[2], DEMI, int(size * 0.42), limit)
    total = int(size * 1.2) * 2 + int(size * 0.2) + small.size
    y = centre_y - total / 2
    for text, face in ((lines[0], first), (lines[1], second)):
        draw.text((x, y), text, font=face, fill=ink)
        bottom = draw.textbbox((x, y), text, font=face)[3]
        width = draw.textlength(text, font=face)
        y += int(size * 1.2)
    underline(canvas, x, x + width, bottom + size * 0.08, swoosh, size * 0.07)
    draw.text((x, y + size * 0.2), lines[2], font=small, fill=ink2)


def header(texts):
    w, h = HEADER["size"]
    canvas = backdrop(
        HEADER["size"], ("#E6EEFF", "#DCD2FA"),
        [(w // 2, h // 2, 800, (255, 255, 255, 120)), (260, h - 100, 760, (196, 172, 250, 120)),
         (w - 240, 160, 760, (160, 200, 255, 120))])
    card(canvas, "graph", 0.52, (470, 800), 4)
    card(canvas, "board", 0.46, (3400, 790), -4)
    card(canvas, "tools", 0.4, (540, 1360), -3)
    sticker(canvas, "star", (1010, 300), 150, 12, "#FFC93C", "#B7870C")
    sticker(canvas, "tick", (2840, 1370), 150, -6, "#1FA85A", "#1FA85A")
    sticker(canvas, "bolt", (2960, 270), 150, 10, "#FFB020", "#B26A00")
    block = 2 * 150 * 1.2 + 20
    phrase(canvas, texts["banner-header"], "#18265E", "#3C4C9A", w // 2, int(h / 2 - block / 2 - 20),
           1500, 150, "#E5586A")
    return canvas


def search(texts):
    w, h = SEARCH["size"]
    left, top, right, bottom = SEARCH["safe"]
    canvas = backdrop(
        SEARCH["size"], ("#FFF5D6", "#FFE0C2"),
        [(520, 420, 900, (255, 226, 130, 130)), (w - 300, 2250, 1000, (255, 176, 140, 120)),
         (w // 2, 1280, 700, (255, 255, 255, 90))])
    left_block(canvas, texts["banner-search"], "#3F2A0C", "#7A5320", left + 50, (top + bottom) // 2,
               930, 190, "#2B63D9")
    card(canvas, "notes", 0.68, (2430, 1010), 3)
    card(canvas, "files", 0.5, (2330, 1470), -3)
    sticker(canvas, "star", (600, 560), 170, 12, "#FFC93C", "#B7870C")
    sticker(canvas, "tick", (3330, 2120), 170, -6, "#1FA85A", "#1FA85A")
    sticker(canvas, "bolt", (3300, 520), 170, 10, "#FFB020", "#B26A00")
    sticker(canvas, "star", (760, 2150), 110, -10, "#FFC93C", "#B7870C")
    return canvas


def guides(canvas, safe):
    draw = ImageDraw.Draw(canvas)
    draw.rectangle(safe, outline="#FF0000", width=6)
    return canvas


def build(locale, texts, with_guides):
    OUT.mkdir(parents=True, exist_ok=True)
    for name, make, spec in (("header", header, HEADER), ("search", search, SEARCH)):
        canvas = make(texts)
        flat = canvas.convert("RGB")
        path = OUT / f"{name}-{locale}.png"
        flat.save(path, optimize=True)
        print("wrote", path.relative_to(ROOT), flat.size, f"{path.stat().st_size / 1e6:.1f} MB")
        if with_guides:
            (OUT / "guides").mkdir(exist_ok=True)
            guides(flat.copy(), spec["safe"]).save(OUT / "guides" / f"{name}-{locale}.png")


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    data = json.loads(HEADLINES.read_text())
    for locale in args or list(data):
        build(locale, data[locale], "--guides" in sys.argv)
