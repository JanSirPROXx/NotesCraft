# Clean-room parity audit

This is an independently implemented local notebook app. Visual references inform the
layout; no proprietary Goodnotes code, artwork or services are used. Full 1:1 parity
has not been established.

## Implemented

- Direct lasso corner resize, rotation handle and a nearby selection menu. Mixed groups
  transform around a shared center; each gesture creates one undo operation.
- Rotated text rendering, hit testing, storage and searchable PDF export.
- Named reusable elements containing handwriting, text and images; rename/delete,
  persistent storage and insertion across notebooks without asset collisions.
- Thumbnail actions to insert, duplicate, reorder, bookmark and delete pages.
- Appearance packages (Obsidian-style): light/dark/system, built-in themes, and added themes that can change every color of the chrome, the typeface, icons and corner roundness; no code, so they are safe to install.
- Several windows on iPad and Mac (Split View, Stage Manager): Open in New Window for a document, a tab set, folder and page per window, the same document in two windows as one live document with one undo history. Checked with tests of the shared state and one simulator run; dragging and resizing windows on a real iPad is not checked yet.
- Reopens where you left off: after a restart of the iPad or the app, the open notebooks come back as tabs, on the page that was in front, in the library folder you were in (or in the library if that is where you left it).
- Marketplace: a free community catalog (themes, stickers, page templates, planners) hosted as plain files on GitHub, browsed in the library with search, Home/Work/Study/Life tabs, product pages, Saved and Installed; packs are checked by size and hash and never hold code. No accounts or payments, so no paid packs, creator profiles or reviews. See docs/MARKETPLACE.md.
- Horizontal page snapping and PDF/typed-text search with page navigation and highlights. Zoomed in, the pages of a row come together to a thin line and share the zoom: a swipe inside a page pans it and stops at the edge, a swipe from the edge turns to the next page at the same zoom and height, as long and as fast as a swipe at fit.
- Sticky notes: a coloured paper placed with a tap from the Shapes palette, written on, typed on, folded to a marker with a tap and opened again, drawn in tiles, PDF exports and final copies. Moving, stretching, colouring and deleting a note with its ink, via the lasso. A note is copied and pasted with its writing; words typed on a folded note are found. Not yet: touch-and-hold on a note.
- Tape: strips that hide what is under them and are peeled back and covered again with a tap (also in read-only mode), straight or drawn by hand, in four patterns, with reveal all, cover all and Remove All Tape. Tape is the top of the page, over typed text and PDF pages too, and the eraser never takes what a covered strip hides.
- The library's search looks into every document of the storage folder, also into those never opened on this device: typed text, the text of PDFs and Markdown files, listed by document and page with the words around the match.
- Search finds handwriting, scanned PDF pages and print in pictures, in the notebook and in the library, read on the device while the pen is up; an uncertain word is a "Possible match" ([`HANDWRITING.md`](HANDWRITING.md)).
- An exported PDF can be searched by handwriting: words read with certainty, from the writing and from scanned pages, lie over the ink as invisible text. Checked by searching the exported files with PDFKit; other PDF readers and real handwriting are not checked yet.
- Handwriting converts to text (in its place, beside it or on the clipboard), a page is copied as text, and a notebook is saved as Markdown next to it. Unsure words are marked. Quality is measured with made-up writing only.
- Quick note: a dated notebook on the paper used last, without a dialog, from the New menu, with ⌥⌘N, or as an App Shortcut (Shortcuts, Siri, Spotlight, Action button). The shortcut itself is not checked on a device yet.
- Timer over the page: 5 to 90 minutes, pause and reset, goes on while documents change. It rings only while the app is in front.
- Pencil-only drawing remains the default; fingers navigate.
- Library rename, move, duplicate, recoverable trash, restore, permanent deletion and
  Empty Trash; PDF sidecars and open sessions follow file operations.
- Visible file actions, folder breadcrumbs, persistent view/sort settings and trash undo.
- The notebook is one scroll view: whole-document finger pinch zoom (50 % to 600 %) and panning.
- Vertical scrolling is the persistent default, as in Goodnotes; Settings can switch to
  horizontal paging. Pulling beyond the last page appends matching paper in either direction.
- Pictures are cropped with handles, also turned ones, and again later from the whole picture; what is cropped away is not found by search and not in an exported PDF, but stays in the notebook's file.
- Image tool immediately offers Files/Photos, selects inserted images, and provides direct
  move, corner resize, pinch resize and rotation gestures with undo.
- Standalone images open in a read-only, zoomable preview. Explicit import creates an editable
  notebook; images inserted into existing notebooks retain move/resize/rotation controls.
  Previously saved image annotation packages can be recovered through notebook import.
- Multiple storage folders persist as security-scoped bookmarks in the sidebar. Startup
  opens the last storage automatically and migrates the previous single-folder bookmark.
  Switching storage flushes open edits before releasing the old folder.
- Each PDF/notebook remembers its page independently across reopen and app restart.
  Stored page IDs survive reordering; page indexes provide a fallback for fresh PDF imports.
  Positions follow file renames and moves without changing document content.
- The user-provided NotesCraft artwork is configured as the iPad and macOS app icon.
- The bottom status/zoom bar is removed. A page indicator fades after navigation or strong scrolling. While the notebook is zoomed, a pill at the bottom left shows the zoom (100% is fit to width) with a button that fits the width again (⌘0 does the same). The scroll bar is a handle on the edge that appears while the notebook scrolls and can be dragged to run through the pages, with the page in a bubble beside it.
- Password entry opens a separate unlocked PDF copy. Page-number navigation, bookmarks,
  PDF table of contents, export of the current page or the whole notebook (off the main actor, with progress and cancel, or as a final copy with everything drawn into the pages) and form filling with radio groups and drawn signatures are available.
- Outline (table of contents) in the page sidebar and the navigator, exported as PDF bookmarks; links on
  selections to pages, notebooks of the storage folder and web addresses with a marker and a Back pill; Open Quickly
  (⌘K) over the storage folder; `notescraft://` addresses in and out. Not yet: a link on a text box while it is
  being typed, links copied with a paste, a Pencil-only setting for the marker tap, `[[wiki links]]` in the preview,
  and links or outline in flat final copies.
- Export preserves outlines and remaps internal link destinations after page reordering;
  links/outline leaves targeting removed pages are disabled/omitted.

## Remaining before claiming parity

- Physical iPad verification of Pencil pressure/tilt, palm rejection, double tap,
  scrolling while the hand rests on screen, shape holds and latency at 120 Hz.
- Renaming/moving Markdown files does not rewrite wiki links in other vault notes.
- Advanced PDF forms: certificate signatures, shared-field behavior and scripted
  calculations. Destination geometry in rotated PDFs with generated appearance pages
  and large-document rendering/import/export profiling.
- Provider-specific conflict recovery (what could not be saved is kept as a recovery copy and offered at the
  next start). A PDF and the package beside it are two files; a save that is cut off between them loses
  nothing: the package is written first and knows the PDF before and after.
- Audio recording is there: playback dims later ink and follows it, and a tap on a stroke jumps to its moment. Not checked with a real
  microphone or in the background. PDF documents can be recorded over too. Broader editing parity such as richer text
  formatting, study sets and more template/cover customization.
- Screenshot comparison on physical iPad sizes and both appearance settings, followed
  by spacing, toolbar, menu and animation refinements. Current editor is explicitly light.

## Compared with the Goodnotes Mac app (checked October 2026)

Its Tools menu lists Elements, Eraser, Highlighter, Image, Lasso, Laser, Pen, Pencil, Draw Shape,
Shape, Sticky Notes, Tape, Text, Writing, Ruler and Timer. The pen popover has fountain/ball/brush,
tip sharpness, pressure sensitivity, tip flatness and stroke stabilization (all present here), plus
Adjust Thickness by Speed, Reduce Latency, Draw and Hold (snap to other shapes, fill), Scribble to
Erase and Circle to Lasso.

Circle to Lasso (hold the pen on a loop), the Pencil and Tape are built here; the Pencil is a pen
style in the pen's quick bar rather than a separate tool in a palette.

Not built yet, in the order they matter for writing:

- Tape peels and covers with a short fade; there is no peeling motion, and on a whiteboard it changes at once.
- The ruler's ticks take the zoom of the page under it when it is shown or moved and after a pinch has
  ended, not during it. The laser pointer and the ruler still need a check with a real Pencil
  on an iPad (hover dot, the trail's fade, the ruler against palm rejection).
- New Quick Record (audio; recording is started from the notebook's microphone), Study Set and Text Document from the File menu.
- A zoomed page is drawn again as tiles when a pinch ends, and stays soft only until the tiles on
  screen have arrived. The selection handles and the live highlighter are still drawn into a
  full-page overlay whose density is capped, so they are soft past about 3.5x zoom.
- The pencil grain is laid out in page coordinates at two texels per point and sampled without
  smoothing, so it shows as small squares at high zoom.

Spell check of handwriting stays out of scope together with the items below. Handwriting is read only on the
device: for search by the text recognition of the system ([`HANDWRITING.md`](HANDWRITING.md)), and for the
calculator pen ([`CALCULATOR.md`](CALCULATOR.md)) by a small recognizer for digits and operators bundled in the app.

Accounts, proprietary cloud collaboration, marketplace and cloud or AI services are outside the
local clean-room scope described in Plan.md.

## Verification

Swift tests cover group geometry, rotated text/PDF round trips, reusable element
persistence and collision-safe insertion, page cloning, PDF search, vault conflicts,
drawing input and export. Native UI coverage exercises folder selection, default
finger navigation, opt-in finger ink, erase/undo, reopen, pull-to-add-page, thumbnail
duplication, both paging directions, transient page indicators, notebook pinch zoom,
immediate image source selection, library rename/duplicate/trash/restore, page-number
navigation, whiteboard drawing/zoom and last-storage/page restoration after app relaunch. Simulator input does
not establish physical Pencil or palm behavior. `NoteCraftInputTests` drives the canvas with made-up Pencil
touches (cancelled, overlapping, on a page still being built), which proves the rules, not the feel;
Settings ▸ Stroke check counts what became of every touch on a real iPad.

- Notebooks and whiteboards offer blank, lined, dotted, large squares and 5 mm / 2.5 mm graph backgrounds; notebooks also offer weekly planner paper. Backgrounds can be changed on existing pages without changing ink, images or page dimensions, and applied across non-PDF pages. Whiteboard patterns continue across negative and distant canvas coordinates and PDF exports. New notebook pages inherit the current paper selection.

- The workspace uses compact tabs and one blue tool row, with contextual pen, shape and eraser controls floating over the canvas. Horizontal gestures settle on one adjacent page; the paper viewport has no fixed top/bottom gutters. New pages retain the previous page zoom and start at the top left by default; “Keep zoom on new pages” disables this. Handwriting renders through quadratic curves with round caps, while geometric strokes retain corners. Actual Pencil latency and feel still require testing on physical iPad hardware.

- Live handwriting caches finalized midpoint segments and redraws only the provisional/predicted tail. Starting a stroke retains the paper/PDF cache, and an ordinary pen commit appends to it. Predicted points never enter the finalized cache or saved stroke. Hold-to-shape uses one reschedulable task per stroke; stationary ink no longer triggers continuous redraws. `swift test --filter longStrokeLiveRenderingBenchmark` compares 120 frames of a 2,000-point brush stroke; measured macOS debug rendering was approximately 18–22 times faster in this workload. This measures CPU rendering work, not physical Pencil-to-screen latency.

## Formatted text

- Bold, italic, underline and strikethrough on parts of a text box, bulleted and numbered lists and check lists, from a bar above the box while it is edited or with ⌘B, ⌘I and ⌘U. Return continues a list and ends it on an empty item. A check box is ticked with a tap, on the page and in the editor. Drawn by one builder on the page, in tiles, thumbnails, PDF and pictures; Markdown gets real lists. Checked with unit tests and a UI test on the iPad simulator, not on a device.
- Not yet: other colors, sizes or fonts within one box, nested lists, links in the text. The host app for `swift test` on macOS edits plain text only.
