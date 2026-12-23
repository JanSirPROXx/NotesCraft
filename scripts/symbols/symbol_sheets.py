#!/usr/bin/env python3
"""Checks what the network guessed of the symbols cut from somebody's pages: pictures to look at, then labels.

  symbol_sheets.py make  <dir of pN.json> <symbols.json> <predictions.tsv> <sheet dir>
  symbol_sheets.py apply <symbols.json> <sheet dir> <checked.txt> <reader.json>

`symbols.json` comes from goodnotes_symbols.py and `predictions.tsv` from the network
(`NOTECRAFT_SYMBOLS_IN=<symbols.json> NOTECRAFT_SYMBOLS_OUT=<predictions.tsv> swift test -c release -Xswiftc
-enable-testing --filter theNetworkReadsEachCutSymbol`).

`make` draws sheets of 80 symbols that were guessed the same, the least certain first, each in its place
among its neighbours (grey) with its number. Most of a page is words, which the network refuses: of those
only the ones it was in doubt about are drawn, and a few hundred others as examples of what is no symbol.

`checked.txt` is written while looking at them. Only symbols on a sheet that is named there are used:

  sheet 7-01        everything on this sheet is what it was guessed to be, except:
  1234 1            symbol 1234 is a 1
  1240 reject       symbol 1240 is no symbol (part of a word, two symbols cut as one)
  1251 ?            nobody can tell: left out

`apply` writes `[{"label", "page", "strokes"}]` for `train_symbols.py --mine`. Labels the network has no
class for yet (x, =) are kept too; the training script says how many it left out.
"""
import collections, json, os, random, sys
from PIL import Image, ImageDraw, ImageFont

COLUMNS, ROWS = 10, 8
CELL_W, CELL_H, CAPTION = 140, 150, 22
# Pixels per point; the pages are scaled to writing 7 points tall. Drawn at twice that and reduced.
ZOOM, FINE = 7.0, 2
# File names cannot hold every symbol.
NAMES = {"*": "times", "÷": "divided", "+": "plus", "-": "minus", "(": "open", ")": "close"}


def polyline(draw, line, to, colour):
    q = [to(p) for p in line]
    r = 1.0 * FINE
    if len(q) > 1:
        draw.line(q, fill=colour, width=int(2 * r), joint="curve")
    for x, y in (q[0], q[-1]):
        draw.ellipse([x - r, y - r, x + r, y + r], fill=colour)


def cell(symbol, strokes):
    x0, y0, x1, y1 = symbol["box"]
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    w, h = CELL_W * FINE, (CELL_H - CAPTION) * FINE
    image = Image.new("RGB", (w, h), "white")
    draw = ImageDraw.Draw(image)
    to = lambda p: (w / 2 + (p[0] - cx) * ZOOM * FINE, h / 2 + (p[1] - cy) * ZOOM * FINE)
    reach_x, reach_y = w / 2 / ZOOM / FINE, h / 2 / ZOOM / FINE
    own = set(symbol["idx"])
    for s in strokes:
        a, b, c, d = s["bbox"]
        if s["i"] not in own and a < cx + reach_x and c > cx - reach_x and b < cy + reach_y and d > cy - reach_y:
            polyline(draw, s["pl"][0], to, (200, 200, 200))
    for line in symbol["pl"]:
        polyline(draw, line, to, (0, 0, 0))
    return image.resize((CELL_W, CELL_H - CAPTION), Image.LANCZOS)


def make(pages, symbols_path, predictions, out, others=320, seed=1):
    symbols = {s["id"]: s for s in json.load(open(symbols_path))}
    rows = [line.rstrip("\n").split("\t") for line in open(predictions)]
    names = rows[0][1:]
    guesses, refused = collections.defaultdict(list), []
    for r in rows[1:]:
        p = [float(v) for v in r[1:]]
        best = max(range(len(p)), key=p.__getitem__)
        if names[best] == "reject" and p[best] > 0.97:
            refused.append((p[best], int(r[0])))
        else:
            guesses[names[best]].append((p[best], int(r[0])))
    random.Random(seed).shuffle(refused)
    guesses["reject"] += refused[:others]
    os.makedirs(out, exist_ok=True)
    font = ImageFont.load_default(15)
    page_strokes, index = {}, {}
    for name in sorted(guesses):
        found = sorted(guesses[name])
        for k in range(0, len(found), COLUMNS * ROWS):
            part = found[k:k + COLUMNS * ROWS]
            sheet = f"{NAMES.get(name, name)}-{k // (COLUMNS * ROWS) + 1:02d}"
            image = Image.new("RGB", (COLUMNS * CELL_W, ROWS * CELL_H + 30), "white")
            draw = ImageDraw.Draw(image)
            draw.text((8, 5), f"sheet {sheet}: read as {name}", fill="black", font=font)
            for i, (p, id) in enumerate(part):
                s = symbols[id]
                if s["page"] not in page_strokes:
                    page_strokes[s["page"]] = json.load(open(f"{pages}/p{s['page']}.json"))["strokes"]
                x, y = i % COLUMNS * CELL_W, 30 + i // COLUMNS * CELL_H
                image.paste(cell(s, page_strokes[s["page"]]), (x, y))
                draw.rectangle([x, y, x + CELL_W, y + CELL_H], outline=(170, 170, 170))
                draw.text((x + 5, y + CELL_H - CAPTION + 2), f"{id}  {p:.2f}", fill=(0, 70, 160), font=font)
            image.save(f"{out}/{sheet}.png")
            index[sheet] = {"label": name, "ids": [id for _, id in part]}
    json.dump(index, open(f"{out}/sheets.json", "w"))
    print({n: len(g) for n, g in sorted(guesses.items())}, "on", len(index), "sheets;", len(refused), "refused for sure")


def apply(symbols_path, sheets, checked, out):
    symbols = {s["id"]: s for s in json.load(open(symbols_path))}
    index = json.load(open(f"{sheets}/sheets.json"))
    labels, fixes = {}, {}
    for number, line in enumerate(open(checked), 1):
        words = line.split("#")[0].split()
        if not words:
            continue
        if len(words) != 2 or (words[0] == "sheet" and words[1] not in index) or (
                words[0] != "sheet" and (not words[0].isdigit() or int(words[0]) not in symbols)):
            sys.exit(f"{checked}:{number}: {line.strip()!r} is neither a sheet nor a symbol")
        if words[0] == "sheet":
            labels.update({id: index[words[1]]["label"] for id in index[words[1]]["ids"]})
        else:
            fixes[int(words[0])] = words[1]
    stray = [id for id in fixes if id not in labels]
    if stray:
        sys.exit(f"corrected, but on no sheet that was checked: {stray}")
    wrong = sum(labels[id] != label for id, label in fixes.items() if label != "?")
    labels.update(fixes)
    items = [{"label": label, "page": symbols[id]["page"], "strokes": symbols[id]["pl"]}
             for id, label in sorted(labels.items()) if label != "?"]
    json.dump(items, open(out, "w"), separators=(",", ":"))
    print(len(items), "labelled,", wrong, "guesses corrected:", dict(sorted(collections.Counter(i["label"] for i in items).items())))


if __name__ == "__main__":
    steps = {("make", 6): make, ("apply", 6): apply}
    step = steps.get((sys.argv[1] if len(sys.argv) > 1 else "", len(sys.argv)))
    if step is None:
        sys.exit(__doc__)
    step(*sys.argv[2:])
