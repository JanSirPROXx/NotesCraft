# NotesCraft guide

A clean-room native Swift notebook app for iPad, iPhone and Mac. No third-party runtime
libraries, account system, proprietary cloud service, or generative AI. Notes are portable
`.notecraft` packages, alongside ordinary PDFs and Markdown files. Choose a storage folder
on launch, including an existing Obsidian vault or a connected file provider.

<img src="screenshots/new-menu.png" width="760" alt="NotesCraft Documents library and New menu on iPad">

## Build

Requires Xcode 16 or newer with Swift 6, macOS 14 / iPadOS 17 or newer.

- Open `NoteCraft.xcodeproj`, select the NoteCraft-iPad scheme and an iPad destination.
- To run on a physical device, choose your own signing team in Xcode.
- `swift test` runs core, rendering and vault integration tests on macOS (the package builds there only as a test host; the shipped Mac app is the Mac Catalyst build).
- The `NoteCraft-iPad` scheme runs the folder-picker, drawing and whiteboard UI test on an iPad simulator.
- Optional: `xcodegen generate` regenerates the checked-in project from `project.yml`.

## Workflow

On both Mac and iPad, choose a storage folder first. The Documents library shows the
folder's existing files and subfolders, with a dark sidebar, favorites, search, grid/list
views and document previews. Each item has a visible actions menu for rename, move,
duplicate and Move to Trash. Breadcrumbs navigate parent folders; sorting and grid/list
choice persist. Trash stores files and folders inside `.notecraft-trash` in the selected
vault. Restore returns an item to its original path and refuses to replace existing files.
Permanent deletion and Empty Trash have confirmation dialogs. Moving a PDF also moves
its editable sidecar; open sessions and favorites follow renamed/moved paths. New creates notebooks, whiteboards, Markdown documents or
folders in the current directory; Import copies files into that directory. A remembered
folder can be opened explicitly on the next launch. Connecting a vault does not import,
convert or rewrite its existing files.

Open PDFs to annotate the original file. Autosave writes standard PDF ink and text
annotations, preserving existing annotations. A hidden adjacent `.filename.pdf.notecraft`
package keeps the original background and editable NoteCraft objects; a SHA-256 digest
invalidates it if another app changes the PDF. Markdown edits save UTF-8 directly to the
original `.md` file, preserving wiki links as text. Markdown preview uses Apple's Markdown
renderer, rather than Obsidian-specific plugins. Opening an image creates a separate
editable notebook, preserving the image file.

On an iPad and a Mac the app can have several windows, next to each other in Split View and Stage Manager.
Choose Open in New Window in a document's actions menu, or New Window (⌘N on the Mac). Each window has its own
tabs, folder and page. The same document can be open in two windows at different pages: what is written in one
is in the other at once, with one undo history. Windows come back with what they showed.

By default only Apple Pencil draws; one finger scrolls notebooks or pans whiteboards.
Fingers still operate everything else: tap tools and objects, and drag an existing lasso selection (or its resize/rotate handles). Finger drawing can be enabled explicitly in Settings. The first Pencil contact
restores Pencil-only ink; fingers then navigate. Pencil owns its active stroke, other contacts cannot replace it,
and scrolling/pinch gestures are suspended while the Pencil is down. Broad direct
contacts are filtered. A hand resting on the page is not a finger: taps and holds only count for a single
fingertip, so a resting hand never opens the Paste bar under the pen. Hold one finger on the page to paste
what was copied; with nothing copied, a hold shows nothing. Disable Apple Pencil only in Settings to draw with fingers. Without Pencil-only mode, two fingers scroll while drawing; one finger scrolls in
read-only mode. Double-tap a supported Pencil to switch between the eraser and the previous
tool.

With the pen or highlighter, draw a shape and hold the tip still for about 0.45 seconds to clean it up: lines, circles and
ellipses, rectangles, diamonds, triangles, right angles, arrows (shaft plus two barbs in one
stroke), arcs and half circles, and any open or closed polyline, which keeps its corners and
straightens its sides. A smooth curve (a graph, an S-bend, a curved arrow with its head drawn in
the same stroke) becomes a clean spline through your path: jitter is averaged out, peaks and end
points stay where you drew them. Handwriting, loops and sharp zigzags are left alone. Before
lifting, drag the end of a straight line or arrow to change its length and angle. For a closed
shape, move toward or away from the center to scale it, or around the center to rotate it.
Nearby line and curve ends can join another shape while you draw. Turn this off under
Settings ▸ Pen and gestures ▸ Snap to other shapes.
Scribble back and forth over handwriting
with the pen to erase it in one undoable step. The scribble sweeps out a zone whose reach follows
how tightly it was drawn: a small scrub is precise, a big loose one also catches ink it did not
quite touch. A stroke is erased whole, from pen down to pen up, never in pieces: one with at
least 80 % of its length inside the zone goes, and so does a longer line (a wire, an underline)
that was scribbled over on several sweeps. The ink that will go turns
red while you scribble. A loose scribble across nothing but long lines stays ink, so a symbol
drawn over a wire is not mistaken for an eraser gesture. After an uncertain case a "Keep as ink"
button appears for a few seconds; Settings sets the hint to Off, When unsure or Always.
Both gestures can be disabled in Settings. Circle to lasso: draw a loop around ink with the pen as usual, lift, then hold the pen still on the loop for about half a second; the loop turns into a lasso selection of what it encloses and touches (the loop itself leaves the page), and the pen returns once the selection is dismissed. A circle around a word stays a circle unless it is held; Settings switches the gesture off. The eraser shows its reach as a ring that follows the pencil (and hovers with it on
supported iPads), and it sweeps the path between samples so a quick swipe leaves nothing
behind. Lasso handwriting, images and text, then drag inside the selection to
move the group with a live preview; release commits one undoable change.

Notebooks scroll vertically by default, like Goodnotes, and pinching zooms the whole document
(50 % to 600 %) around your fingers, so every page is at the same zoom. Settings switches to
horizontal pages: a swipe then settles on exactly one page (zoomed in, swipes pan inside the page and a swipe from its edge turns to the next page at the same zoom), and swiping past the last page turns the
blank page waiting there into a real one with the previous page's paper, orientation and
dimensions; undo removes it. At the bottom of a vertical notebook, pull upward beyond the end and
hold for a moment to append the same kind of page. Opening or closing the page sidebar, rotating the
iPad or entering Split View keeps the page and the place on it. In finger-drawing mode use
two fingers; with Pencil-only or read-only mode use one finger. On Mac, continue scrolling
downward at the end with the trackpad. The new page retains
the format but does not duplicate PDF content. Whiteboards support finger pan and two-finger
pinch zoom on iPad (pan uses two fingers unless Pencil-only mode is enabled), and trackpad scrolling/magnification on Mac. Whiteboard export fits the
content, including objects outside the initial page area. Open documents appear in the
workspace tab strip on both platforms. Changes autosave after a short pause and when
returning to the library. Failed saves keep changes in memory and show an error; concurrent
external changes are rejected instead of overwritten.

Select a toolbar tool; tap it again for settings. The pen supports fountain, ballpoint,
brush and pencil styles (the pencil is graphite with a paper grain that stays fixed to the page, wider when pressed harder or laid on its side), pressure/tilt, fountain tip sharpness, pressure sensitivity and flatness with a live
preview, stroke stabilization, custom colors, hex entry and three persistent thickness
presets. Erasure supports precision splits and whole strokes, with highlighter-only and
auto-deselect options. Highlighter ink renders beneath pen ink and is steadied like pen ink; an overlap inside one highlighter stroke is not darker. The fountain pen's settings have a *Thickness by speed* switch (on by default). Closed shapes support fill.

**Quick note** (New ▸ Quick note, or ⌥⌘N): a notebook named by its day, on the paper you chose last, open at once. In the
Shortcuts app it is the action "New quick note", for the Home Screen, Siri or the Action button.

**Timer** (⋯ menu): a countdown over the page. Tap the time to choose 5 to 90 minutes; it goes on while you change documents. It
rings and turns coloured when it is over, but only while NotesCraft is in front, and it stays silent while a recording runs.

**Laser pointer** (tool on the bar, red, green or blue): a glowing dot follows the Pencil (also when it hovers) and a trail follows the strokes. The trail fades about a second after the last stroke lifts, so quick strokes stay together until the pause. Nothing is saved, undone or exported, and the page is not changed; a finger draws it when Apple Pencil only is off.

**Ruler** (the ruler button in the bar of the pen, highlighter and shapes): a translucent ruler over the window that stays where it is while the paper scrolls. One finger moves it, two fingers move and turn it, and it stops gently at 0, 45 and 90 degrees with a tick. Its scale is real centimetres (inches where the region uses them) at the zoom of the page under its middle. A pen, highlighter or pencil stroke that starts within a fingertip of one of its long edges runs exactly along that edge. The writing hand never moves the ruler and nothing does while Pencil is down. Turn it off with the same button in the Shapes bar.
Lasso filters select handwriting, images and text, with cut/copy/paste, deletion, recoloring,
direct corner resize and rotation handles, cropped PNG export and a named reusable element
library. Elements preserve handwriting, images and rotated text across notebooks and vaults. Text boxes support font,
size, alignment, width, border and background; while one is edited, the bar above it makes the selected words **bold**, *italic*, underlined or struck through (⌘B, ⌘I and ⌘U on a keyboard; with nothing selected, what you type next) and turns lines into a bulleted, numbered or check list. Return adds the next item, Return on an empty item or Backspace in front of one ends the list. Tap a check box to tick it, with the text, lasso or reading tool; copied as Markdown, lists stay lists; with the text tool, touch a box to select it and drag it to move it; its handles widen, scale and rotate it, a tap on the selected box edits it, and a tap beside it lets go. Images can
be imported from Files or Photos, dropped as file URLs, moved, pinched and rotated. **Take photo** (the image tool, or ⋯ ▸ *Insert*) puts a picture from the camera on the page, under the last one, so a run of photos fills a page in order; a full page gets a new page. Every picture is reduced to 2400 pixels on its long side and stored without its metadata, location included. **Crop** (in the selection bar, with one picture selected) shows the picture with eight handles: drag an edge or a corner, **Reset crop** brings back the whole picture, **Done** keeps the crop and undo takes it back in one step. A cropped-away part is only hidden: it stays in the notebook file, and a crop can be reset at any time. Pages, tiles, thumbnails, PDF and flat exports and the copy of a page show only the part that is kept.

Tape is for learning by covering the answer. Pick the tape tool and draw a strip over a word, a
formula or a whole line: it lies on top of everything on the page (ink, images, text boxes, a
PDF) and hides it. Tap a strip to peel it back, tap it again to cover it; in read-only mode a
tap does the same, so a page can be studied without a tool in hand. The eye in the bar reveals
or covers every strip on the page for the next round. A strip is straight by default (nearly
level or upright becomes exactly so) or follows the pen, and comes in four patterns, any color
and any width. The eraser takes what can be seen: a covered strip goes as a whole and the
writing it hid stays, a peeled strip lets the eraser through to the writing. Strips are moved,
recolored and deleted with the lasso, and "Remove all tape on this page" is in the tool's
settings. An exported PDF shows what the notebook shows: covered stays covered.

**Study.** A strip of tape is also a card. Open the notebook's ⋯ menu and choose *Study*: the strips that are due come one after the other. The card shows the page around its strip, large, with every strip covered. A tap on it or *Show answer* peels the asked strip back; then *Again*, *Hard*, *Good* or *Easy*, each with the time until the card comes back (*Again* ten minutes, the others days, from the morning of the day they are due). Space and 1 to 4 on a keyboard do the same. *Again* brings the card back a few cards later in the same sitting. The sitting ends with a short summary and the time until the next card is due. When nothing is due, *Study everything anyway* goes through all cards; that does not change their schedule. Peeling a strip by hand is still just reading and never counts as an answer. The schedule is SM-2 with a spread for the first answers, see [AGENTS.md](../AGENTS.md#study). The progress is kept on this device only and is not in the notebook.

Sticky notes hold writing that belongs together. Pick Sticky note in the Shapes palette (the
shape button in the bar) and tap the page: a square of coloured paper lands there, with a soft
shadow. Write on it with the pen and type on it with the text tool, inside its paper; ink that
starts on a note belongs to it. The small turned corner at its top right folds it into a marker
(a tap on the corner), and a tap on the marker opens it again, also in read-only mode. A folded
note hides what is on it, in the notebook, in the thumbnails and in an exported PDF. A note is
drawn above the page's own ink, under tape, and a final copy draws it as it is.
To change a note, select it with the lasso tool: a tap on its empty paper selects the note (a tap on
its writing selects that stroke). Dragging the selection moves the note and everything written on it;
its handles stretch it with its writing. The note-paper button of the selection bar (shown when only
notes are selected) holds the five paper colours and Fold note / Open note. Delete takes the note and
what is on it, in one undo step. Ink and text under a note's
paper, and everything on a folded note, cannot be selected or erased until the note is open or moved
away. Folding only tidies up, it does not keep a secret: search finds the words on a folded note, and *Copy page
as text* and *Save notebook as Markdown* include them. Use tape for what must not be given away. A copied note is
pasted with its writing. Not yet: touch-and-hold on a note.

Infinite scrolling (Settings, off by default) turns a notebook into one continuous vertical
sheet: pages join without gaps, and a blank page is quietly appended below as soon as the last
page holds anything, so writing never runs out of room. Page zoom is disabled in this mode.

The thumbnail button reveals pages and bookmarks; its context menu inserts, duplicates,
reorders and deletes pages. Horizontal navigation snaps to one page. The plus button opens paper templates.
Settings ▸ Appearance sets Light, Dark or System, the accent and second color, and the theme: Classic, Sepia, Mono, or any theme added from Files (a folder with a theme.json, fonts and icons; see [THEMES.md](THEMES.md)). A theme changes colors, type, icons and how round things are, never what the app does.

The library has a free **Marketplace**: themes, sticker packs, page templates and planners from a community catalog that is just a folder in this repository (`catalog/`). Browse by Home, Work, Study and Life, search, save packs for later, get one with a tap, and take it away again. Templates are offered in *New page*; a planner starts a notebook of its own. Every download is checked against the size and SHA-256 in the index, a pack never holds code, and anyone can add one with a pull request: see [MARKETPLACE.md](MARKETPLACE.md).

**Your templates.** *Save as template* (⋯ ▸ *Copy or save as* in a notebook, or the library's menu for it) keeps a copy in the `Templates` folder at the root of the storage, either as an empty form or with its handwriting. The folder is an ordinary folder, so a team that shares a OneDrive or iCloud folder shares its templates. The sheet *New notebook* lists them under *Your templates*; choosing one makes a new, dated notebook in the folder you are in and leaves the template as it was. Saving under a name that is taken asks whether to replace the template or keep both.

The ⋯ menu of a notebook has the document navigator, studying, Ink Replay, the timer, PDF forms, export and Settings; *Page* in it holds what concerns the open page (add, paper, outline, link, delete), *Insert* import, photos, scans, paste and the signature. Settings (also the gear in the library) holds the preferences in one sheet: scrolling direction, infinite scrolling, adding pages by pulling past the last one, the page number and zoom indicators, Apple Pencil only, fast GPU ink, the pen gestures, stroke stabilization, which tools the toolbar shows and in what order, where undo and redo sit, the storage folder and the version.
**App lock** (Settings ▸ Privacy) covers the notes until Face ID, Touch ID or the passcode says it is you, at once or up to 15 minutes after the app was left. It hides them on the screen and in the app switcher; it does not encrypt the files.

**Recovered writing.** When a document cannot be saved (the provider is offline, the folder is gone), its writing is kept on the device. The app offers it at the next start: *Restore* saves it as a new document next to the original, *Delete* asks first. Settings that an organisation can preset are listed in [ENTERPRISE.md](ENTERPRISE.md).

**Convert to text.** Lasso the handwriting, then open the selection's menu ▸ *Convert to text*. A sheet shows what was
read, at once. You can edit it. Words the reader is unsure about are underlined: check them. *Replace handwriting* puts
one text box in the place of the writing, in its size and color, with the line breaks kept; one undo brings the ink back.
*Insert next to it* keeps the writing and puts the text beside it. *Copy* puts the text on the clipboard.

**Copy page as text** and **Save notebook as Markdown** (⋯ ▸ *Copy or save as*) write the handwriting, the typed text and the printed
text of PDF pages, scans and pictures, of the page or of every page, in order. The Markdown file gets a heading per page and goes
next to the notebook; it never replaces a file. Unsure words are in italics in the Markdown and in brackets, like
`[word?]`, in copied text. Stop cancels a long notebook; nothing is written then.

**Scanned pages.** PDF pages without a text layer and the pictures on a page are read in the background, like handwriting,
so search finds printed words in them and shows where they are. A PDF page that already has text is not read. A picture
that is on several pages is read once. What is under a strip of tape is not found, copied or converted, whether it is written, typed or printed; peeled back, it is.

**Export handwriting** (Settings in the library ▸ Storage) puts the pen strokes of the documents you choose into one file, to train the reading of handwriting (see [CALCULATOR.md](CALCULATOR.md), "Daten aus normalem Schreiben"). Titles, typed text, pictures and PDF pages stay out; what is written by hand can be read in it. An organisation that switches export off switches this off too.

**Stroke check** (Settings, on the iPad) counts what became of every touch of Apple Pencil since the app was started. If a stroke is missing, it tells whether the app lost it or never got it.

Navigate document opens a page-number jump, bookmarks and a PDF table of contents.

**Outline.** A table of contents for the notebook. Add a page with *Add page to outline* (⋯ ▸ *Page*, or a page's menu in the thumbnail column). The title is the first typed line of the page, or the top line of the handwriting when every word on it was read with certainty; otherwise it is "Page N". The outline shows in the page sidebar above the thumbnails (a tap goes to the page) and in *Navigate document* → Contents, beside the PDF's own table of contents. There you can reorder (Edit), indent or outdent by swiping, rename by long press and remove. Up to three levels. Pages that move keep their entry; a duplicated page gets an entry beside the original's; a deleted page's entry goes and its sub-entries move up. Edits are undone with ⌘Z. Exported PDFs carry the outline as bookmarks, merged with the source PDF's own bookmarks.

**Links.** Select ink, pictures, shapes or text boxes with the lasso and choose *Link* from the selection's menu. The link goes to a page of this notebook, to another notebook of the storage folder (optionally a page; it is found again after a rename or a move inside the folder), or to a web address (http or https only). A small round marker with a link symbol appears beside the selection (44 points, a tap follows it). After following a link, a *Back* pill returns to the page or notebook you came from. A link to a notebook that is no longer in the storage folder says so calmly. Exported PDFs keep web links and links between pages; links to other notebooks are left out of the PDF.

**Copy link to this page.** ⋯ ▸ *Page* copies a `notescraft://open?…` address for the open page. Other apps can open it; it opens in the window in front. Addresses from other apps are checked: only a notebook of the storage folder opens, a path that leads out of the folder is ignored, and nothing happens while the app is locked (an address that arrives while locked opens after unlocking).

**Open Quickly** (⌘K in the File menu, or the magnifier at the end of the tab bar): type a few letters of a title or a folder; the best matches come first, recent ones first among equal matches, and Return opens the first one as a tab. The storage folder is indexed in the background, so it stays quick with thousands of files.
**Ink Replay** in the ⋯ menu redraws the current notebook or annotated PDF page stroke by
stroke. Press Play, drag the timeline to any point, or change speed from ½× to 8×. It works
with existing pages and estimates the pace from each stroke’s length. Erased strokes are
absent, and moved ink replays in its current position. Covered tape still hides the ink
underneath it.
PDF export retains outlines and remaps internal links after page reordering; links to
removed pages are disabled. Export (toolbar or ⋯ menu) asks for the current page or the whole notebook and makes one PDF with the pages in notebook order; it renders off the main actor with a progress bar and can be cancelled.
Fill PDF forms edits text fields, choices, checkboxes and radio groups on the current page as an
undoable change; read-only fields are not edited. A signature field is signed with a signature you draw
once: it is kept on this device only, and goes into the field as ink. **Add signature** in ⋯ ▸ *Insert* puts it
anywhere on a page, **Manage signature** replaces or deletes it. It is a drawing of your signature, not a
certified electronic signature.
**Searchable handwriting** in the export sheet (on unless you switch it off, and there only while "Find handwriting" is on in
Settings) puts the words that were read from your writing and from scanned pages into the PDF, over the ink and invisible. Any PDF
reader then finds, marks and copies them. Pages that were not read yet are read first, on the device. Only words that were read with
certainty go in, and nothing that tape or a folded note hides. How much is found depends on how well your writing is read.

**Final copy** in the export sheet makes ink, text, pictures, form values and signatures part of the
pages, so a PDF reader can no longer move or change them. Links go with it; text stays searchable.
Password-protected PDFs prompt for a password and create an unlocked working PDF copy,
leaving the encrypted original unchanged. Passwords are not stored.
iPad scanning uses VisionKit on supported physical hardware. Read-only mode follows PDF
links. PDF import appends backgrounds with original dimensions; multi-page PDF export
retains vector ink, text and the original PDF backgrounds. Search covers typed text, the text of PDFs and your handwriting, with page results and highlighted matches.

**Search everything.** The search field of the library looks into all documents of your storage folder: typed text,
the text of PDFs and Markdown files, also in documents you never opened here, and your handwriting. Under *In your
documents* every document is listed with its pages and the words around the match; a tap opens the document on that page
with the same search. Documents that are only in the cloud are not downloaded for this; Settings ▸ Search says how many
that are and how far the reading is. **Search inside documents** switches it off and deletes the texts that were kept for it.

**Search in handwriting.** Write as you always do; NotesCraft reads the pages you open while the pen is up, on the
device. The search of a notebook marks the words on the page, and the search of the library lists the pages with
the others. A word the app is not sure about is shown as a *Possible match*, never as a certain one, and
very unclear writing can be missing. The library finds handwriting in the notebooks you have opened on this device.
Settings ▸ Search ▸ **Find handwriting** switches it off and deletes what was read. How it works, and how well it was
measured, is in [HANDWRITING.md](HANDWRITING.md).

<img src="screenshots/trash.png" width="760" alt="Recoverable trash with Restore and Undo on iPad">

## Architecture

- **NoteCraftCore**: Codable, Sendable notebook/page/ink types, point transforms,
  bounded-depth quadtree, lasso, erasure, shape recognition, package codec and actor I/O.
- **NoteCraft**: SwiftUI folder library and observable document sessions, workspace and settings,
  UIKit/AppKit pointer bridge, shared CoreGraphics rendering and PDFKit import.
- **Tests**: Swift Testing coverage for package round trips and integrity, coordinate
  transforms, spatial queries, selection, erasure, concurrent conflict-safe writes,
  original PDF dimensions, searchable vector text, import and PNG rendering.

Coordinates are PDF points. A page in the notebook is drawn as tiles at the density it is seen
at, whiteboards cache existing ink in one CoreGraphics layer; active samples render directly in
a native view. iPad input consumes coalesced Pencil
samples with pressure and altitude. UI is main-actor isolated with Swift 6 concurrency
checking. See [the format specification](FORMAT.md).

## Current boundaries

The app implements the local folder, notebook, whiteboard, PDF and Markdown workflow;
it does not yet provide every Goodnotes feature. There are no account or
collaboration features. Undo history stays with each open document. Library search matches
titles and the text of all documents in the storage folder, and the handwriting of notebooks opened on this device; workspace search matches text boxes,
embedded PDF text, handwriting, scanned pages and pictures. See [the parity audit](PARITY.md) for remaining work.

120 Hz is requested on supported iPads, but physical Pencil latency and palm rejection
still need device measurement. PDF export runs off the main actor, but PDFKit holds a whole document in memory while
it writes it (roughly 30 MB per page full of handwriting, measured on macOS), so notebooks of
hundreds of full pages need measuring on a device. PDF saves and editable sidecars are separate coordinated
writes, not a single transaction; a mismatched sidecar is ignored on reopen. PDFs containing
images or filled shapes use a generated visual page with preserved native annotations.
Encrypted originals remain unchanged; editing uses an explicitly unlocked copy.
Advanced forms (shared fields, certificate signatures and scripted calculations), destinations
in unusual rotated PDFs with generated appearance pages and provider-specific conflict
recovery need further work. Simulator UI tests exercise folder selection, notebook creation,
finger drawing, erasing, undo, continued-page creation and reopening.
Automated tests also cover existing-file protection,
external-change detection, editable PDF round trips and canvas rendering.

## Contributing

Open an issue describing a reproducible problem or proposed feature. Keep changes small,
run `swift test`, and build both platform destinations. Preserve PDF-point coordinates,
package compatibility, native APIs and clean-room provenance. Explain non-obvious
engineering decisions in comments; avoid describing self-evident syntax. Contributions
must use original code and assets, without proprietary Goodnotes source or artwork.

## License

MIT. Goodnotes is a trademark of its respective owner. NoteCraft is independent and
is not affiliated with or endorsed by Goodnotes.

## Shapes, stickers, text and images

- **Shapes** tool: pick a shape and drag diagonally to size it, or tap empty paper to place it at
  its default size. Square and Circle presets keep equal sides as you draw. Near-equal rectangles
  and ellipses snap to those proportions too. Freehand mode cleans up
  small squares, rounded rectangles, circles, triangles and other clear shapes on release.
  Fill closed shapes shows the fill as you drag, with an opacity control in the tool settings.
  Tap an existing outline to select it.
- Shapes, stickers, images and text boxes share one editor: drag to move, corners scale, edge handles
  stretch, the top handle rotates (snapping to 15°). A straight line or arrow's end handle moves
  freely while the other end stays fixed. With Pencil-only drawing, a finger can move a selected
  shape while the Pencil can still draw over it. The bar below the selection recolors, deletes and
  opens the full menu (line width, fill, order, duplicate, save as element).
- **Elements** tool: vector stickers, emoji and saved elements; tap the page to place one.
- **Text** tool: tap to type in a small box right on the page; the slider icon opens font options.
- Paper background: pattern and paper color, for one page or all non-PDF pages.

## Recording sound

- **Microphone** in the top bar of a notebook (or annotated PDF) starts a recording. The first time, the
  system asks for the microphone; a refusal shows a line that points to Settings. Writing goes on as usual.
- While it runs, a small pill floats over the bottom of the page: the elapsed time, a level meter, pause or
  resume, and stop. The line "Others may have to agree before they are recorded." is shown once, at the first
  recording, with an OK.
- The recording keeps going when the screen locks or another app is in front. A phone call, Siri or a change
  of input (headphones, Bluetooth) pauses it and keeps everything recorded so far; resume it from the pill.
- A recording is in the notebook when it stops. Long-press the microphone (or tap it while one runs) for
  **Recordings**: each one can be played, renamed, shared as an M4A file, or deleted after a confirmation.
  Several recordings per notebook are fine. Playing a recording shows a slim bar over the page (play and pause,
  scrubbing, 10 s back and forward, speeds 0.5x to 2x, close). The ink that is not written yet is faded, and with
  **Follow the ink** on (the default, switched on again by play) the page shows the stroke at the playhead. Turning
  to another page by hand switches following off. Playback cannot start while a recording runs.
  The app declares background audio, so a recording is meant to go on in the background; this is not yet checked
  on a device. Leaving a notebook does not stop its recording; closing the notebook or its window does.
- If the app stopped or the iPad ran out of battery during a recording, the next time the notebook opens it asks
  whether to keep the audio that was made. Nothing is deleted without that question.
- Undo does not touch recordings. A duplicate of a notebook keeps its recordings; a copy made with Save a copy
  keeps them too; Final copy and PDF export do not contain audio.
- Managed by an organisation: `disableRecording` switches the microphone off (see [ENTERPRISE.md](ENTERPRISE.md)).
- While a recording plays, a tap on a stroke that was written in it jumps to that moment.
- The sound of a PDF is kept in the hidden package beside the file that also holds its editable notes. The PDF
  itself stays an ordinary PDF: shared or opened elsewhere, it has no sound.
