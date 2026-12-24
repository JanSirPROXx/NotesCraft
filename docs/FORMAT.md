# NoteCraft package format, version 1

A `.notecraft` document is a directory containing `manifest.json` and `assets/`.
The manifest has `version: 1` and a `notebook` object. Notebook and page IDs are UUIDs.
Coordinates and thickness are PDF points, independent of screen scale. A4 is 595 × 842;
Letter is 612 × 792. Landscape swaps the dimensions. Each stroke stores an ordered
array of samples plus color, tool, pen style and width. A stroke's `samples` is one Base64 string of packed 12-byte little-endian records, so a page with hundreds of thousands of samples opens and saves quickly: `x` and `y` as Int32 in hundredths of a point, `pressure` as UInt16 in thousandths, `altitude` as UInt16 in ten-thousandths of a radian. The app keeps samples on exactly that grid, so nothing is lost on a save. Files from earlier builds that list each sample as `[x, y, pressure, altitude]`, or as `{"point":{"x":…,"y":…},"pressure":…,"altitude":…}`, are still read. Fountain strokes may carry an optional `tip` object (`sharpness`, `pressure`, `flatness`, each 0–1) that fixes their nib behaviour; strokes without it render with the default tip. The tip may also carry `varyWithSpeed: false` (absent means the width follows the pen's speed, as it always did); older builds ignore the key. The laser pointer and the ruler are never stored: no stroke, tool value or page field is written for them, and a bar that holds the laser tool is read by older builds without it. A stroke's `style` is `fountain`, `ballpoint`, `brush` or `pencil`. Pencil ink gets its texture from a fixed grain tile laid out from the page origin, so a pencil stroke carries no data beyond its samples.
Highlighter strokes render before ink. Pages contain text boxes, image frames, bookmark
state, paper settings and optional PDF asset filename plus zero-based page index.
Assets have flat, validated filenames. Missing referenced assets and unsupported versions
are rejected rather than silently discarded. Revision is incremented on document edits.

VaultController retains the chosen folder security scope and schedules autosave.
PackageStore coordinates atomic package writes, checking the expected revision.
VaultFiles coordinates ordinary PDF/Markdown reads and atomic writes, checking a SHA-256
fingerprint to reject external changes. No account or server is used.

Optional fields extend version 1 compatibly: pages may include `backgroundSize` for
non-standard/rotated PDF dimensions, strokes may include `fillColor`, and text boxes
may include `fontName`, `alignment`, `background`, `border`, `boxWidth` and `rotation`. Missing
optional fields retain default rendering. Asset paths may not traverse directories.
Invalid geometry, empty notebooks, missing media and future versions are rejected.

Text formatting ([`TextFormatting.swift`](../Sources/NoteCraftCore/TextFormatting.swift)): a text box may carry `runs` (`start`, `length` in UTF-16 units of `text`, `style` as a bit set: bold 1, italic 2, underline 4, strikethrough 8) and `paragraphs` (`start`, `kind` `bullet`, `number`, `checkOpen` or `checkDone`; a plain paragraph has no entry). Both are absent for plain text, so such a box is written exactly as before. `text` is always the plain text; older builds show it without formatting.

Calculator pen ([`CALCULATOR.md`](CALCULATOR.md)): a stroke written with it is stored as an ordinary `pen` stroke plus `calculator: true`, and the result is an ordinary text box that may carry a `calculation` object (`strokeIDs`, the canonical `expression`, `state` `done` or `uncertain`, `recognizerVersion`). Earlier builds ignore both keys, so they show the ink as a normal pen and the result as plain text. A stored result is never recomputed on open.

Tape: a strip is stored as an ordinary `pen` stroke (style `ballpoint`) plus a `tape` object. The stroke's samples are the middle of the strip, from end to end (two samples for a straight strip), its `width` is the breadth of the strip and its `color` the color of the tape. `tape.pattern` is `plain`, `stripes`, `dots` or `checks` (an unknown value is drawn plain) and `tape.revealed` is `true` while the strip is peeled back; the key is absent while it covers. Tape is drawn after everything else on the page, text boxes included, whatever its place among the strokes; among strips, a later one lies over an earlier one. Earlier builds ignore the key and show a thick line of that color where the strip is, and lose the key when they save the page.
Sticky notes are optional keys and absent in every older file. `page.notes` is a list of notes, each with `id` (UUID), `frame` (`x`, `y`, `width`, `height` in page units, the paper when open), `color` (an RGB value like the ink colors) and `folded: true`, which is written only while the note is folded. A stroke or a text box written on a note has `note` (the note's `id`); its position is stored in page units like any other, so it moves in the file with the paper. Earlier builds ignore the keys: they show the writing without the paper, folded notes' writing included, and keep it when they save. A `note` that names no note in the page is drawn as ordinary page ink.

Notebook `kind` optionally identifies `notebook` or `whiteboard`; absent values are paged
notebooks. Optional `viewport` retains whiteboard scale and offset. Whiteboard coordinates can extend beyond the initial background dimensions.

For an annotated PDF, the adjacent hidden `.filename.pdf.notecraft` package contains the
original PDF background plus editable objects. Its `assets/source.sha256` stores the digest
of the PDF it belongs to. A save writes the sidecar first and the PDF after it; the sidecar
then also keeps the digest of the PDF that is replaced (`assets/source.sha256.previous`), so
a save that is cut off between the two files loses nothing: the session trusts the sidecar
when either digest matches the current PDF, and writes the PDF again when it was the older
one. Otherwise it imports the externally modified PDF afresh. The original file contains
standard PDF annotations for use in other applications.

Text rotation is stored in radians around the layout box center; absent values mean zero.
Named elements live in the app support directory as `Elements.json`, independently of vaults.
Each element stores selected objects and required image bytes. Insertion allocates fresh
object identifiers and asset filenames so existing vault media is never replaced.

The vault-local hidden `.notecraft-trash` directory contains UUID folders. Each has an
`info.json` with original relative path and deletion date, plus the original file/package
and an adjacent PDF sidecar when present. Restore checks vault containment and refuses
collisions. Trash is not automatically purged. Moving a file and sidecar uses coordinated
operations with rollback on ordinary errors; a provider failure or crash can still require
recovery. Hidden Obsidian folders are not listed or rewritten by connecting a vault.

Outline and links (optional, absent means none; older builds ignore both keys and drop them on the next save):
the notebook's `outline` is a list of `{id, title, page, level}`: `page` is the page's `id`, `level` 0 to 2, and the
list order is the outline order. An entry follows its page when pages move; moving a page changes nothing, duplicating
a page gives the copy an entry after the original's, and deleting a page removes its entry and lifts its sub-entries.
A page's `links` is a list of `{id, anchors, target}`: `anchors` are the ids of the strokes, text boxes and pictures the
link sits on (the marker is drawn beside their combined bounds, and a link with no living anchor is removed).
`target` has `kind` `page` (with `page`: a page id of this document), `document` (with `document`: the notebook's `id`,
`path`: the last known path inside the storage folder, and an optional `page`) or `web` (with `url`, http or https only).
A document is found by its `id` first, so a rename or a move inside the storage folder keeps the link working.

Addresses (not stored in the notebook): `notescraft://open?notebook=<id>&path=<Folder/Name.notecraft>&page=<number>`. `notebook` and `path` are
each optional, but one of them must be there; `path` must be a relative path to a document inside the storage folder, and `page` is a
1-based page number. Anything else is ignored.
Recordings: the optional `recordings` array of the notebook holds one object per recording: `id` (UUID),
`title`, `fileName` (`<id>.aac`), `startedAt` and `duration` (seconds; `startedAt` is the default Codable date), and
`marks`, a list of `{ "stroke": <stroke id>, "seconds": <time in the recording> }` sorted by time. The key is absent
when a notebook has no recordings, so older files are unchanged. Ink gets no field: a stroke's moment is its mark.
A stroke without a mark was on the page before its recording started. Marks of erased strokes are kept, so an undo
brings back the moment. Audio is a mono AAC file in an ADTS stream (44.1 kHz, 48 kbit/s, about 22 MB an hour) in the
package's `audio/` folder (for a PDF, in the package beside it), beside `assets/` and never in its dictionary: the assets are loaded and written with the
document, the audio is not. An older build keeps the `audio/` folder when it saves (it only rewrites `assets/` and
`manifest.json`), but it drops the `recordings` key, so its audio is found again as unlisted files and offered when the
notebook opens. While a recording runs it is a journal and an audio file in the app's container
(`Application Support/Recordings`); both move into the package when it stops, and the journal is removed after that.

## Readings kept on the device

Not part of the notebook. What the reader made of the writing, scans and pictures is kept in the app's own container
(`Application Support/NotesCraft/Handwriting/<storage>/<document path>.json`), one file per document, and is made again
from the notebook when it is missing. Its keys are optional, so a file written before a key existed still opens:
`pages[].reading` (`ink`, `reader`, `lines`) for the writing, `pages[].printed` (`key`, `reader`, `lines`) for the print
of a PDF page without a text layer or of the pictures on the page, and `pictures` (by the digest of the picture's file:
`reader`, `width`, `height`, `lines`) so a picture is read once. `pages[].shown` holds the lines that no strip of tape
hides, when there is a strip: the library's search looks through these. A word is `[text, x, y, width, height, sure]`. Pictures
keep their words in their own pixels; the print of a page is in the page's points.
