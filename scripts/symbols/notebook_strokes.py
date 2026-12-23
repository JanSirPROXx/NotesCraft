#!/usr/bin/env python3
"""NotesCraft handwriting export (Settings > Storage > Export handwriting) -> one stroke file per page.

  notebook_strokes.py <export.zip> [<export.zip> ...] <out dir>

Writes `pN.json` with the pages of all exports numbered through, in the form goodnotes_strokes.py makes, so
the steps after it are the same: goodnotes_symbols.py cuts the strokes into symbols, the network guesses,
symbol_sheets.py is where the guesses are checked. The format of the export is `HandwritingSamples` in
Sources/NoteCraftCore/Calculator/HandwritingSamples.swift.

The cutting step knows handwriting that is about 7 points tall. People write larger or smaller, and zoom in,
so every page is scaled to that. The strokes are somebody's own notes: keep them out of the repository.
"""
import json, os, sys, zipfile
import numpy as np

TALL = 7.0


def points(steps):
    """Hundredths of a point, first absolute and then as steps, to points."""
    return np.cumsum(np.asarray(steps, dtype=float).reshape(-1, 2), axis=0) / 100


def heights(strokes):
    return [np.ptp(s[:, 1]) for s in strokes if 2 < np.ptp(s[:, 1]) < 80]


def writing_height(strokes, fallback):
    """How tall digits and capitals are: most strokes are shorter (joints, bars, dots), a few are lines."""
    h = heights(strokes)
    return float(np.percentile(h, 75)) if len(h) >= 30 else fallback


def main():
    *exports, out = sys.argv[1:]
    if not exports:
        sys.exit(__doc__)
    os.makedirs(out, exist_ok=True)
    n = total = 0
    for export in exports:
        with zipfile.ZipFile(export) as archive:
            for name in sorted(archive.namelist()):
                notebook = json.loads(archive.read(name))
                if notebook["version"] != 1:
                    sys.exit(f"{name}: version {notebook['version']} is not known here")
                pages = [[points(s) for s in page["strokes"]] for page in notebook["pages"]]
                h = heights([s for page in pages for s in page])
                usual = float(np.percentile(h, 75)) if h else TALL
                for page in pages:
                    n += 1
                    scale = TALL / writing_height(page, usual)
                    strokes = []
                    for i, line in enumerate(page):
                        line = np.round(line * scale, 3)
                        strokes.append({
                            "bbox": [*line.min(axis=0).tolist(), *line.max(axis=0).tolist()],
                            "pl": [line.tolist()], "c": "k", "i": i})
                    total += len(strokes)
                    with open(f"{out}/p{n}.json", "w") as f:
                        json.dump({"strokes": strokes}, f, separators=(",", ":"))
    print(total, "strokes on", n, "pages")


if __name__ == "__main__":
    main()
