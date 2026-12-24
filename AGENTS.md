# NoteCraft – Agent Guide

Clean-room, native Swift notebook app for iPad and Apple Pencil, also running on iPhone and on the Mac as Mac Catalyst (the package also builds on macOS with AppKit, only as the host for `swift test`), modelled on the classic
GoodNotes workflow. Product scope and philosophy live in [`Plan.md`](Plan.md); user-facing
behaviour in [`docs/GUIDE.md`](docs/GUIDE.md); file format in [`docs/FORMAT.md`](docs/FORMAT.md);
remaining feature gaps in [`docs/PARITY.md`](docs/PARITY.md).

## Guardrails (from Plan.md)

- Lean: Apple frameworks only, no third-party dependencies, no backend, accounts or cloud/AI services. The one bundled model is the on-device symbol recognizer of the calculator pen ([`docs/CALCULATOR.md`](docs/CALCULATOR.md)); handwriting is read for the search by the system's Vision ([`docs/HANDWRITING.md`](docs/HANDWRITING.md)). Nothing either reads leaves the device.
- GoodNotes parity for layout, tool hierarchy and gestures. Tap a selected tool again for its settings.
- Document based: files open and autosave in place (iCloud Drive, OneDrive, local) through file coordination.
- Performance first: Pencil-to-screen latency must feel like paper; target 120 Hz on ProMotion.
- Swift 6, strict concurrency (`SWIFT_STRICT_CONCURRENCY: complete`). UI is `@MainActor`; heavy work goes to actors.
- Original code and assets only. Never copy Goodnotes source or artwork.

## Layout

| Path | Role |
| --- | --- |
| `Sources/NoteCraftCore` | Platform-neutral models (`Notebook`, `Page`, `Stroke`, `Sample`), quadtree, lasso, erasure, shape recognition, package codec, vault file actors. |
| `Sources/NoteCraft` | SwiftUI app: `Library` (folder browser), `Workspace` (editor, toolbars), `NativeCanvas` (UIKit/AppKit drawing view), `Renderer` (CoreGraphics page/stroke rendering and PDF export), `PDFEditor`, `VaultSession`. |
| `Tests/NoteCraftCoreTests`, `Tests/NoteCraftTests` | Swift Testing unit/integration tests. |
| `Tests/NoteCraftUITests` | XCUITest flows on the iPad simulator. |
| `project.yml` | XcodeGen spec; `NoteCraft.xcodeproj` is checked in and regenerated with `xcodegen generate`. |

Coordinates are PDF points everywhere in the model. Views convert through `ViewTransform` or the page scale.

## Drawing pipeline (read before touching `NativeCanvas.swift` / `Renderer.swift`)

1. `DrawingView` (UIView/NSView) receives touches, appends `Sample`s and, on iPad, coalesced and predicted touches. Pen samples pass through `InkSmoother` (a time-based 1 € filter, parameters in screen points) as they arrive, so the live ink and the stored stroke are the same line and the stabilization setting only changes its strength; predicted samples go through a copy of the filter. Pencil force and tilt arrive late as estimates: `PendingEstimates` tracks the samples still waiting, `touchesEstimatedPropertiesUpdated` patches them and `FountainTrack` re-derives the widths from there. `LiveInkPlan` decides which segments are baked for good (never past a sample still waiting) and which are redrawn each frame, for both the GPU and the CoreGraphics path.
2. Existing page content is cached. A page shown by the document view (iPad) is drawn as tiles: `PageTileView` (Sources/NoteCraft/PageTiles.swift, grid maths in `TileGrid`) keeps only the tiles near the visible part of the page, at exactly the density it is seen at (screen scale times zoom, from the `canvasDensity` environment value), so a page is sharp at 6x and costs memory in proportion to the screen, not the zoom. `DrawingView` then draws nothing itself: everything that is not the page (selection, moving objects, eraser reach, the stroke just lifted) is painted by `paintDynamic` into the transparent `inkOverlay`, and `setNeedsDisplay` is forwarded there. A committed stroke goes into the tiles it touches (`append`), the eraser patches them (`patch`), any other model change is turned into the changed area by `PageDiff` and only those tiles are redrawn (`invalidate(inPageRect:)`, deferred to layout so it sees the final state). Whiteboards and the Library preview still use one `CGLayer` (`cachedPage`) at device resolution; invalidate it only when the page, assets, viewport or resolution change.
3. The active pen stroke is drawn on the GPU (iOS): `MetalInkView` (a `CAMetalLayer` above the page) fills "cones" produced by `InkTessellator`, which mirrors `PageRenderer.smoothInkSegments`. Finished segments accumulate in a persistent texture, only the unstable tail plus predicted samples are drawn each frame, and rendering runs once per display frame (mid-frame from the `UIUpdateLink` action on iOS 18+, which also asks for low-latency Pencil event dispatch while inking; the `CADisplayLink` then does not draw ink, since a second draw in a frame blocks in `nextDrawable`). `MetalInkTests` keeps the GPU output within a small error of the CoreGraphics stroke so nothing changes at pen-up. The "Fast GPU ink" toggle switches back to the previous CoreGraphics path: the stroke is rendered incrementally into `inkOverlay`, a transparent subview of `DrawingView`, so a new sample never re-blits the page cache: finished segments are baked into `input.liveLayer`, only the tail plus predicted samples is redrawn each frame. macOS draws the live stroke in the view itself.
   On a page in tiles the Metal view covers only the part of the page that is on screen, at the page's tile density, and is placed when a stroke starts (`placeGPUInkWindow`): the drawable is a screen of pixels at any zoom, and the live ink is as sharp as the committed ink.
4. On touch end the stroke is stored as `pendingStroke`, handed to `onStroke`, and drawn straight into the page cache or tiles once the model update arrives, so no full re-render is needed.
5. A final copy (`FlatExport`) draws the source page, its annotations and the notebook's content into new pages; the normal export (`PDFEditor.export`) keeps annotations editable. Something new that can be put on a page must show in both. What was read from a page goes into both as invisible text (`TextLayer`, made by `PageReader.layer`): only sure words, and `TextLayer.shown` drops what the page hides, so something new that can hide ink has to be known there (`Page.coveredStrokeIDs`).

Rules that keep every stroke (`StrokeCapture` in Core, tested; UIKit side in `DrawingView`):
- What Pencil has put on the paper stays there. A Pencil stroke whose touch is cancelled, overtaken by the next one before its end was reported, or whose page leaves the window is committed, not dropped. Only a finger's stroke, a selection under way and a Pencil swipe out of a bottom corner (Quick Note, screenshot) are given up.
- The canvas refuses Scribble (`UIScribbleInteraction`): iPadOS otherwise holds back or takes quick strokes near a text field. Text fields over a page keep it.
- While Pencil writes, `gestureRecognizerShouldBegin` refuses every recognizer, also those of the views around the canvas.
- Pencil on a page that is still a blank sheet, or on the blank page after the last one, builds that page and is passed on to it (`TouchObserver.route`).
- A tile on its way is not asked for again because a stroke was added: `InkJournal` keeps those strokes and puts them on the tile when it arrives, and a picture of them lies above the tiles until then. Without it, a full page never catches up with quick writing and the ink vanishes after the pen lifts.
- Scribble to erase never fires for joined-up writing ("minimum") across a line, a dot or a border: a path that runs like writing needs covered ink under 40 % of its way (`ScribbleWritingTests`).
- `InkLog` counts what became of every Pencil touch, shown in Settings ▸ Stroke check. A new way to end a stroke has to count itself.
- `Tests/NoteCraftInputTests` runs in the app on the simulator and drives the canvas with made-up Pencil touches; a UI test can only make fingers.

Rules that keep latency low:
- Invalidate with dirty rects (`setNeedsDisplay(_:)`), never the whole view, while drawing.
- Do not rebuild `cachedPage` or the tiles, or run SwiftUI state changes per touch sample.
- Config changes that do not affect pixels (color, width, pen style outside an active stroke) must not repaint.

## Notebook scrolling and zoom

The notebook is one `UIScrollView` (`NotebookDocumentController` in `NotebookDocumentView.swift`) that scrolls and zooms all pages together. `NotebookLayout` (Core, pure) works out where the pages sit at zoom 1, which are near the view and which one is current, and keeps the reader's place across a resize through anchors; only the pages near the view are built, one per pass, with a blank sheet in place of the others. The pages report their place and zoom to SwiftUI only when the paper has come to rest. Whatever floats over the document while it moves (`PageIndicator`, `ZoomIndicator`, `PageScrubber`) is UIKit, because a SwiftUI state change per frame of a scroll or pinch costs a pass over every page on screen; the maths of the scrubber handle is `Scrubber` in Core. Pencil never moves the paper and nothing floating over it takes a Pencil touch.

The hand that writes never moves the paper either. `TouchObserver` (PalmGuard.swift) sees every contact over the notebook and feeds `PalmGuard`, whose rules are `PalmRejection` (Core, tested): a broad contact, one that lands while Pencil is down or within `settle` after it lifted, and every finger already down when Pencil touches are the hand. Every recognizer that scrolls, zooms, turns, scrubs, taps or holds asks `PalmGuard.shared.allowsGesture()` before it begins (`gestureRecognizerShouldBegin`), and a finger that is the hand never operates objects. A glide that is under way when Pencil touches is stopped (`pencilChanged`), so ink never goes onto moving paper. A new finger recognizer gets the same check.

A stroke changes one page, so a page host is only given a new root view when its `PageViewState` changed (`refreshHosts`): its `CanvasConfiguration` compared by `sameState(as:)` (every value, and which optional callbacks are set; `PageViewStateTests` fails when a new property is not compared) plus what `Workspace.pageView` lays over the canvas. Anything new that `pageView` reads has to go into `PageViewState`, or other pages keep showing the old value. While a popover of the selection bar is open the page is always redrawn.

A row (horizontal pages) is a pager with a shared zoom. `NotebookLayout` gives every page a cell as wide as the view at fit, and, once the page is wider than the view, the page plus a gap that closes with the zoom (`rowGap(atZoom:)`, a thin line when zoomed); the layout is made again for the zoom when a pinch ends. A page is turned by `release`: a drag that starts inside a zoomed page may only pan across that page (`dragRange` becomes the scroll view's inset, so the edge bounces), a drag that starts at the edge of the page may go on into the next one and turns it when it is fast (`flickSpeed`) or far enough, and a turn only moves the view sideways, so the zoom and the height stay. Fit is the same rule with a page that fills its cell.

## Settings

`SettingsView` (Settings.swift) is the one place for preferences; it is a sheet reached from the gear in the library and from Settings in the ⋯ menu of a notebook, and the ⋯ menu otherwise only holds actions on the page and document. That menu has at most eleven entries: the system cuts off what does not fit on an 11-inch iPad without a hint, so a new action goes into one of its submenus (*Page*, *Insert*, *Copy or save as*), and `openSubmenu` in the UI tests learns where it is. Preferences are `@AppStorage` values whose keys are the constants in `Preferences`; the workspace reads the same keys, so a switch is read where it is used and written in one place only. A new preference gets a key there, a control in the right section of `SettingsView`, and a UI test that flips it. The toolbar's tools and their order are `ToolbarLayout` (Core, tested), stored as two strings.

## Appearance (themes)

Nothing in the UI chrome has a color, font or icon of its own: ask `ThemeStore.shared` through `Color.theme(.token)`, `UIColor.theme(.token)`, `.font(.theme(size, weight))` / `.font(.theme(.caption))`, `Symbol("sf.name")` (an icon the theme may replace; `Icon.name("sf.name")` where only a symbol name is taken, as in menu items) and `.corner(radius)`. The store is `@Observable`, so a view that reads it in its body is redrawn when the theme or the mode changes; UIKit views refresh in `update`. A new color is a case of `ThemeColorToken` with a value in every built-in theme (`ThemeTests` checks completeness and contrast) and a row in docs/THEMES.md. Page content (paper, ink, covers, the screenshot tour) is not chrome and keeps its own colors. Never force a color scheme on a view: the root draws in the theme's scheme (`ThemedRoot`), and sheets use `themedSheet()`. The format, the package checks and the built-in themes are in `Theme*.swift` in Core and the store in Appearance.swift; the authoring guide is docs/THEMES.md and `docs/themes/sunset.notecrafttheme` is tested.

## Restoring what was open

`VaultController` remembers what was open (`OpenState` in UserDefaults key `openDocuments`: the storage, the library's folder, the open documents in tab order, the one in front, whether the library was showing) and `restoreLastStorage()` brings it back before the "Opening your library…" screen goes away, so after the iPad was off or the app was closed it opens on the notebook and page it was left on (the page comes from the per-document reading positions). The state is written when documents open, tabs change, the library is entered, files are renamed, moved or trashed and when the scene leaves the foreground (`persistOpenState()`); it is not written while it is being restored. A document that is gone or unreadable is skipped without a dialog. Scroll offset and zoom inside a page are not restored.

## Several windows (iPad, Mac)

Each window has a `VaultController` of its own (storage folder, tabs, library folder, the page it shows of each document); what the windows have in common is `VaultShared` (`VaultWindows.swift`).
- **One document, one `VaultSession`.** A document that is open in two windows is the same session in both: one truth, one undo history, one save. `open` asks `VaultShared.session(at:)` before and after it reads a file; never make a second session for a path. `VaultFiles` and `PackageStore` are shared too, because `PackageStore` remembers what it last wrote.
- **The page belongs to the window**: read `vault.page(of: session)`, not `session.currentPageIndex` (that one is the page last shown anywhere, for the reading order and the reading positions). It never points at a page that is gone, and `followPage` keeps a window on its page when another one adds, moves or deletes pages.
- What a file operation does to open documents goes through `shared.sessions` and every window (`VaultActions.swift`), and `tellNeighbours()` refreshes the other windows on the same folder. While one window moves files, no window saves (`managing`).
- **State**: the system keeps a key with each window (`@SceneStorage("windowKey")`), under which `WindowStates` (UserDefaults `openWindows`, the latest 12) has its `OpenState`. `openDocuments` is the state of the window in front, and only the first window of a start takes it over. A new window shows what it was opened for (`WindowRequest`, "Open in New Window") or the library.
- A window's controller is kept until its scene disconnects (`VaultShared.keep`), then its documents are saved and let go (`windowClosed`).
- What belongs to the app and not to a window asks `VaultShared.app.front` (the window used last): the recovery sheet, the reading order of handwriting. The app lock covers every scene, and with the lock on a window that leaves the screen is covered although the app goes on in another one.
- Overlays that are added to a `UIWindow` (ruler, laser pointer) are found by their window, never through a singleton.

## Recovery copies, app lock, managed settings

The page for IT departments is docs/ENTERPRISE.md; it must say what the app does, so change it with the code (and docs/PRIVACY.md, the published policy, when data is kept somewhere new).
- **Recovery copies** (`RecoveryStore` in Core, `RecoveryCopies` and `RecoverySheet` in the app): a document whose save fails, or that is still unsaved when the app leaves the screen, is kept in Application Support. A copy belongs to the open document (`VaultSession.id`) that made it, never to a path: a later run that opens and saves the same file must not touch it. Nothing is deleted without the person's word, and a restore always writes a new file. A new kind of document needs a case in `capture`.
- **App lock** (`AppLockPolicy` in Core, tested; `AppLock` in the app): a cover in a window of its own, not encryption, and it never pauses a save. `inactive` only covers; only time in the `background` counts towards the delay, because the device's own check, Control Centre and system questions make the app inactive as well (counted, "Immediately" locks again the moment it is unlocked). The device is asked once per absence. On the Mac an inactive window is not covered.
- **Managed settings** (`ManagedConfiguration` in Core, `ManagedSettings` in the app): unknown keys and wrong types are ignored, an organisation's value is never made laxer, and a control it decides says "Set by your organization". A new way for a document to leave the app has to ask `ManagedSettings.shared.exportDisabled`.
- UI tests: `--ui-test-recovery` starts with a copy, `--ui-test-lock` together with `-appLockEnabled YES` starts locked.

## Marketplace

A free catalog of packs (`theme`, `sticker`, `template`, `planner`); the guide for people who make packs is docs/MARKETPLACE.md. The catalog is the folder `catalog/` (`index.json`, `packs/*.ncpack`, `previews/*.png`), served from GitHub raw by default (`MarketplaceStore.defaultAddress`, changeable in Settings ▸ Marketplace, https only) and bundled into the app as a folder resource so the first start and offline use work. Layers: Core has the zip reader/writer with limits (`ZipArchive`), the index and its checks (`Catalog.swift`), pack opening, building and per-kind payload validation and `NotebookPackage.insertPages(of:)` / `asNewNotebook(title:)` (`Pack.swift`); the app has `MarketplaceStore` (sources, cached index, install/uninstall per kind, saved set, previews decoded at a bounded size) in Marketplace.swift and the screens in MarketplaceView.swift (Library switches to it with `marketplaceVisible`; installed templates are listed in `TemplatePicker`). Rules: the index's size and SHA-256 are the only trust anchor (`Pack.open(_:expecting:)` checks them and that the manifest matches), a pack holds no code, paths are relative and inside `content/`, sticker clips get fresh ids on install, and everything a pack added is removed by `uninstall` while what was made with it stays. The starter packs are generated by `Tests/NoteCraftTests/StarterCatalog.swift` (`NOTECRAFT_BUILD_CATALOG=1 swift test --filter buildTheStarterCatalog`; deterministic) and `RepositoryCatalogTests` opens every committed pack the way the app does, so a pull request that adds a pack is tested by `swift test` and `python3 scripts/catalog.py check`. UI tests use `--ui-test-offline-catalog` (no network) and `--ui-test-reset-marketplace`.

## Toolbar and tool state

`Workspace.swift` owns tool state. `toolBar` (primary tools) and `contextualToolBar` (quick bar: undo/redo, pen style, colors, thickness presets) are SwiftUI. Every tappable control needs a minimum 44×44 pt hit area with an explicit `.contentShape`, because `.buttonStyle(.plain)` only hits drawn pixels.

The tab bar, `toolBar` and `contextualToolBar` sit in a `RedrawGate` with a key (`TabBarKey`, `ToolBarKey`, `QuickBarKey`): SwiftUI draws a bar again only when its key changed, which a stroke never does (re-evaluating the bars for every stroke was half of its main-thread cost). A bar takes what it shows from its key, never from `document`, `page`, `notebook` or the undo history while it is drawn: those are observed and change with every stroke, which would redraw it past the gate. Its actions may read anything, they run later. A value a bar shows goes into its key; a popover with state of its own sets `always` while it is open. Measure such changes with `WritingProfileUITests` under the Time Profiler (40 strokes on a page of 1620).

## Calculator pen

Write a calculation with the calculator pen, finish it with `=`, and the answer is written next to it; the concept, decisions and phases are in docs/CALCULATOR.md. Pieces: Core `Calculator/Expression.swift` (exact `Decimal` arithmetic and the parser, English notation: `.` is the decimal point, `,` only groups thousands, anything unreadable is an error and never a guess), `Gathering.swift` (`CalculatorTrigger.gathering(for:on:)`: is the stroke just written the second bar of an `=`, and which strokes make up the calculation; the distances `gapBeforeMark`, `gapInLine` and `barOverlap` are measured on a reader's own pages, see docs/CALCULATOR.md, and `RealPageAuditTests` re-measures them), `Reading.swift` (`ExpressionRecognizing`, `Calculator.outcome`, the answer `TextBox`, `pruned`); the app has `CalculatorCoordinator` (patience, glow and dots, reading off the main actor, inserting the answer), `CalculatorEffects.swift` (the Core Animation layers in `DrawingView`) and `CalculationEditor` (hand correction).

The 1.0 App Store release ships with the pen switched off: `Features.calculatorPen` (Core, `Features.swift`) is `false`, so `InkTool.available` leaves `.calculator` out of the toolbar (also from bars saved by a build that had it) and Settings hides the Calculator section. Debug builds turn it back on with the launch argument `--enable-calculator-pen`, which `CalculatorUITests` pass. Model, format and Core tests are untouched, and a page that already holds a calculator stroke opens as before. To release the pen, flip the constant and put the texts back into `docs/appstore/`.

Rules that hold the feature together:
- The pen is a *tool of the bar* only. The canvas gets `.pen` plus `CanvasConfiguration.calculator`, and the stroke is stored as a `pen` stroke with `calculator: true` (docs/FORMAT.md), so older builds still read the page. Only such strokes are ever read, never by colour. Set the marker where the stroke is made (`DrawingView.finish`) so the stroke equals `pendingStroke` and takes the fast path into the page cache.
- An answer is a `TextBox` with a `CalculationLink` naming its strokes. It is inserted without its own undo step (one undo takes the `=` and the answer), nothing is recalculated on open, and `Workspace.edit` drops an answer whose strokes are gone (`Calculator.pruned`).
- Nothing runs while writing. After the second bar of an `=` the coordinator waits `patience`; any pen-down cancels it. Reading is async and off the main actor; the dots stay at least `shortestReading` so a fast reading does not flash. A reading that is missing or below `minimumConfidence` becomes `?`, never a number.
- Glow and dots are layers in `CalculatorEffectsView`, driven by `CanvasConfiguration.calculatorActivities`. They never repaint tiles; state changes only when an animation starts or ends. Reduce Motion gets a plain fade.
- The first pick of the pen shows `CalculatorIntroView` (a looping drawn demo and two sentences; `Preferences.calculatorIntroSeen`), and the pen's settings reopen it ("How it works"). The demo is drawn in a `Canvas`, not a video, so it needs no asset and shows the pen's colour; Reduce Motion gets the finished picture. Do not put an `accessibilityIdentifier` on a container: it replaces those of the views inside.
- Two recognizers read through the same `LineReader` (cutting strokes into symbols, layout, grammar), chosen by `Preferences.calculatorRecognition` (Settings ▸ Calculator pen; `CalculatorRecognition.current`, default pretrained). Each is a `SymbolClassifying` that says which symbols a few strokes may be, how sure that is, and how a reading is costed. *My handwriting* is the template matcher (`SymbolClassifier`, `TemplateRecognizer`): the stock shapes of `Glyphs.swift` plus the reader's own symbol samples (`CalculatorCorpusStore`, Settings ▸ Calculator pen ▸ Teach your handwriting, shown full screen because a sheet's swipe-to-close cancels strokes written on it). *Pretrained model* is `NeuralSymbolClassifier` / `PretrainedRecognizer`: `SymbolRaster` draws the strokes of one symbol as an MNIST-style 28 x 28 picture, `SymbolNet` (plain Swift, float16 weights in the generated `SymbolNetWeights.swift`) gives 17 probabilities (the 16 symbols and "not a symbol"). The network is made by `scripts/symbols/train_symbols.py` from MNIST and the pendigits pen strokes with drawn operators, plus drawn "Λ"-shaped ones and (`--mine`, from `goodnotes_labels.py`) strokes of one reader's pages, because the Swiss/German 1 (rise, then drop) and a roofed 5 are in none of those sets (docs/CALCULATOR.md, "Formen, die in diesen Daten fehlen"; the reader's strokes are private and stay out of the repository); `SymbolRaster` and the script's `render` are the same algorithm and `SymbolNetTests` compares them, so change both and train again. The rule both aim at: a wrong reading is not presented as certain. The template reader keeps it by construction (0 in 900 synthetic calculations); the network keeps it by calibration (about 0.1 % of real digits are read wrong and sure, 2 of 300 calculations in the real-stroke benchmark), so a threshold there is checked with `--filter RealStroke`; an unclear symbol keeps its alternatives and the grammar decides, a rival cut of the strokes makes the reading unsure, and `Calculator.minimumConfidence` turns anything unsure into `?`. There is no handwritten "/" (a slanted "1" is the same stroke). A dot is a symbol of its own (never read into the digit beside it, except as the dot of a "÷" that has a bar) and `LineReader.settlingDots` tells it by height between two numbers: on the line a decimal point, halfway up a times sign ("2·3"), between the two levels unsure (`decimalDotLevel` / `timesDotLevel`, `RaisedDotTests`). Before changing a threshold or a glyph run the benchmark: `NOTECRAFT_RECOGNITION_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --filter SymbolRecognition` (the plain `swift test` runs a small sample); digits written by people are measured with `NOTECRAFT_PENDIGITS=<file> ... --filter RealStroke` (docs/CALCULATOR.md).
- Training data comes from normal notes, never from a screen that asks for samples and never from recording anything extra: *Export handwriting* (Settings ▸ Storage, `HandwritingExport.swift`, Core `HandwritingSamples`) writes the pen paths of chosen documents into one file, and `scripts/symbols` (`notebook_strokes.py`, `goodnotes_symbols.py`, `symbol_sheets.py`, then `train_symbols.py --mine`) cuts, labels and trains (docs/CALCULATOR.md, "Daten aus normalem Schreiben"). Such an export is somebody's notes: keep it, the sheets and `reader.json` out of the repository.
- A calculation that cannot be read ends as `?` and is corrected by a finger tap on it (Pencil-only on) or Selection ▸ Edit calculation; the correction is kept as a sample. UI tests use `--ui-test-calculator-reading=<expression>` to give a reading and `--ui-test-no-recognizer` for none.

## Recordings

Sound recorded with the notes. The microphone is in the top bar (`RecordingButton`), the pill and the one-time line are `RecordingHost`/`RecordingPill` (RecordingViews.swift), the list with playback is `RecordingsSheet`. `RecordingController` (main actor) owns one recording from the first tap to the audio being in the package; `RecordingWriter` writes the buffers on its own queue; `RecordingPlayer` plays from the package. Core `Recording.swift` has the model (`Recording`, `StrokeMark`, `RecordingFiles`, `RecordingJournal`).

Rules that hold the feature together:
- Audio is never in `NotebookPackage.assets` and never in memory with the document. It is `audio/<id>.aac` beside `assets/`, and a save never touches it (`PackageStore.update` only rewrites `assets/` and the manifest). Files are moved into the package with coordination (`RecordingFiles.attach`), off the main actor.
- The format is ADTS AAC (`.aac` through AVAudioFile). CAF or M4A keep their index until they are closed and read as empty after a crash; ADTS is readable mid-write (`RecordingWriterTests.unfinishedFileStillOpensWithTheAudioWritten`). Keep it that way.
- While it runs, the recording is a journal and an audio file in `Application Support/Recordings`, rewritten as marks arrive. A leftover is offered when its notebook opens (`RecordingController.leftovers`); audio in `audio/` that no recording lists (an older build saved the notebook) is offered the same way (`RecordingFiles.unlisted`). Nothing is deleted without the question.
- The microphone is only `MicrophoneSource`, and `makeRecordingSource()` returns the synthetic tone on the simulator and with `--ui-test-audio` (DEBUG). Never record a real room in a test or on a simulator.
- Marks: each stroke committed while recording gets `recorder.noteStrokes` (Workspace `onStroke`) with the writer's clock (`RecordingWriter.seconds`, the audio given to the file). A stroke keeps its first mark; erased strokes keep theirs so an undo brings the moment back. A stroke without a mark is ink from before the recording and is always shown.
- The recordings list is not in the undo history: undo and redo keep `notebook.recordings` as it is now (Workspace `undo`/`redo`). Change it only through `RecordingEdit.update`, which bumps the revision.
- Every AVAudioSession call is in `AudioSessionControl` behind `#if os(iOS)`: the package also compiles `Sources/NoteCraft` for macOS (`swift test`).
- The managed switch is `ManagedConfiguration.disableRecording` (`ManagedSettings.recordingDisabled`); sharing a recording is hidden by `exportDisabled`.
- Playback over the page (`PlaybackViews.swift`): `PlaybackIndex` (Core) answers crossings by binary search; later ink is faded through `displayPage` (`playbackDimmed`), so the tile cache sees it like any page change. Only the crossings of the playhead change the set; the position is not observed by the canvas. Tap-on-stroke jump is not done yet (docs/GUIDE.md, "Recording sound").

## Search in handwriting

The pages of open documents are read in the background and the words are searched; how, how well and why are in docs/HANDWRITING.md. Pieces: Core `Handwriting.swift` (words, `PageReading`, `Handwriting.fingerprint`, the matching) and `HandwritingStore.swift` (an actor, one file per document in the app's container); the app has `HandwritingReader.swift` (`HandwritingRecognizing`, Vision), `HandwritingIndex.swift` (when a page is read) and `HandwritingViews.swift`.

Rules that hold the feature together:
- A word that was not read with certainty is never shown as if it was: it is a "Possible match", in the document and in the library. Vision reports full confidence for guesses of its language correction, so "sure" means that the plain reading says the same at the same place.
- Nothing is read while somebody writes (`InkActivity`); a reading under way is given up when the pen comes down. Not in the background, not on a hot device, in Low Power Mode only while somebody searches. `changed(_:)` is called for every stroke and may only leave a note.
- A reading belongs to the exact ink (`fingerprint`) and the reader's `version`. What does not match the page any more is not searched. Raise the number in `VisionHandwriting.version` when the same ink would be read differently.
- The words stay in the app's container, never in the notebook or the storage folder: they are not shared, not backed up, and go with the document (trash, deleted elsewhere). Off in Settings deletes them. A new way to move, copy or delete a document reports itself to the index as `VaultActions` does.
- Print (`HandwritingScans.swift`, `PrintReader`): PDF pages without a text layer and pictures, kept apart from the writing (`HandwritingIndex.Parts`) and keyed by the digest of their file (`PrintReader.key`). A page with its own text is settled in `look` and never queued. PDF pages are placed with `PrintReader.placement`, the renderer's own transform; `PDFPage.draw` turns the page by itself, so go through `PageRenderer.drawWithAnnotations`.
- Tape: everything on a page is read, and `HandwritingText.uncovered` leaves out what a strip hides wherever words are found, shown, copied or converted. Anything new that shows words of a page has to do the same.
- Text out of it: `HandwritingConvert.swift` (a selection), `HandwritingTranscript.swift` (copy a page, Markdown of a notebook), Core `HandwritingText.swift` (reading order, size of the text box, Markdown).
- UI tests: `--ui-test-handwriting=<words>` gives the reading; Vision is not run.

## Text formatting

Core `TextFormatting.swift`: a text box keeps its plain `text` and adds optional `runs` (bold, italic, underline, strikethrough) and `paragraphs` (bullet, number, check box open or ticked). A plain box encodes exactly as before (docs/FORMAT.md). While formatting is kept, the text only changes through `type(_:over:)` (typing and pasting: the look of what is replaced or stands before it, lists continue) or `changeText(to:)` (a change made by something that only knows plain text: the differing stretch is replaced, on whole characters). `anyChangeKeepsTextAndFormattingTogether` checks both with random edits.

- `TextBoxText.swift` builds the styled text for the page, tiles, thumbnails, PDF and the editor. Markers of lists are never part of `text`: on the page they are put in front of the line, in the editor (`markers: false`) the line is only indented and `RichTextView` shows the markers as views beside it. `CheckBoxTaps.swift` lays the box out in the same way to find the check box under a tap.
- `RichTextField.swift` is the editor on the page (UIKit). `UITextView(usingTextLayoutManager:)` does not run the initial values of a Swift subclass, so the view puts its TextKit 1 stack together itself. Attributes are painted after each change and never while a character is being composed.
- In an annotated PDF a formatted box is drawn on the page, like a turned one: a text annotation has one font and no lists.

## Search of the library

`LibraryIndex` (app) keeps the text of every document of the storage folder in `LibraryTextStore` (Core `LibraryText.swift`: an actor, one file per document with the text and the same text folded for comparing). `LibraryListing.swift` lists the folder and reads a notebook's typed text without decoding its ink; `LibraryReader` adds the text of PDFs. `VaultController.search(library:)` puts it together with the hits in the handwriting (`LibraryHit.merged`), `LibraryHits.swift` shows them.

- A document is known by its path and `LibraryStamp` (date and size). Whoever saves, moves or deletes a document reports nothing: `lookThroughLibrary` compares the folder again when the library is shown or the app comes to the front.
- Nothing is downloaded (`LibraryListing.isHere`), nothing is read while somebody writes, in the background, on a hot device or in Low Power Mode.
- What tape hides is left out, as everywhere. New kinds of text in a notebook have to be added to `NotebookText`.
- A search must stay well under the time between two letters with 2000 documents (`twoThousandDocumentsAreSearchedBetweenTwoLetters`): look through the folded bytes, never decode.
- UI tests: `--ui-test-documents` puts a PDF and a Markdown file into the fresh storage folder.

## Tape

A strip of tape hides what is under it until it is tapped (study by covering the answer). Core `Tape.swift` has the model (`Tape`, `TapePattern`, `Stroke.tape(along:…)`, `tapeCovers`, `Page.toggleTape`), `TapeRendering.swift` draws it and `TapeControls.swift` has the swatch and the pattern picker; the tool's state is in `Workspace.swift` like every other tool's.

Rules that hold the feature together:
- The tape tool is a *tool of the bar* only, like the calculator pen. The canvas gets `.tape` and makes the strip in `DrawingView.finish` (so it equals `pendingStroke` and takes the fast path); the stroke is stored as a `pen` stroke with `Stroke.tape` set (docs/FORMAT.md), so older builds still read the page. Ask `stroke.isTape` / `stroke.isCover`, never the tool or the width.
- Tape is the top of the page. `PageRenderer.renderContent` skips strips in the run of ink and draws them after the text boxes; `PageRenderer.stroke` draws a strip when it is handed one; `PDFEditor.export` adds strips as the last annotations. Ink that is written across a strip must not stay on top of it: `DrawingView.goesUnderTape` keeps such a stroke off the cached page (tiles: appended for the moment, then that area is drawn again).
- A strip is drawn with fills and clips only (no Porter-Duff blending), so a tile, the page cache and an exported PDF show the same thing. The pattern is laid out along the strip from its start, and only over the part the context shows.
- What a covered strip hides is safe from gestures that take ink. The eraser takes what can be seen: a covered strip goes as a whole and only under the middle of the eraser, ink goes only where it is not under a strip that covered it *when the gesture began* (`EraseSession.covers`, `Editing.erase(_:at:radius:mode:covers:)`), and a peeled strip is left alone and lets the eraser through. Scribble to erase leaves strips and ink that is mostly under one (`Stroke.isHidden`). A strip is never a loop for Circle to Lasso. `tapeCovers` is the band as drawn (square ends), so "hidden" means "cannot be seen".
- A tap peels or covers: with the tape tool (Pencil, or a finger through `fingerTapped` when the finger does not ink) and in read-only mode, where a tap that hits no strip follows a link as before. The toggle is an `edit` with a coalescing key, so a round of peeking is one undo step. Never toggle from two paths for one touch: it would cover the strip again.
- A strip changes pixels only inside its bounds and is not part of a pencil run, so `PageDiff` reports its area also on a page with pencil ink.
- Peeling and covering fade (`DrawingView.fadeToggledTape`): the old picture of the tiles is copied into a layer above them before they are drawn again, and fades out. It is a layer animation only; nothing is repainted per frame.

## Sticky notes

A sticky note is paper on a page that holds its own writing. Core `StickyNotes.swift` has the model (`StickyNote`, `Page.notes`, `Stroke.note`, `TextBox.note`), the hit tests (`openNote(at:)`, `noteMarker(at:)`, `owner(startingAt:)`), `moveNote`, `setNoteFolded`, `deleteNote`; `StickyNoteRendering.swift` draws the paper, the folded marker and the turned corner; `Workspace.tapNote` folds and opens; placing is `noteArmed` (Shapes palette, then one tap).

Rules that hold the feature together:
- Ownership is stored on what is written: pen ink whose first sample lies on an open note gets `note` when it is committed (`onStroke`), a text box gets it when it is committed (`owner(startingAt:)`). A note's writing lies above the page's own ink and under tape; `renderContent` draws it in the note pass, never in the page's ink run.
- A folded note hides its writing everywhere the page is drawn: tiles, page cache, PDF (`PDFEditor` leaves folded children out of the annotations) and final copy. `PageDiff` redraws the paper and the writing of a changed note, in both places it was and is.
- A note is in the file as optional keys only (FORMAT.md). An old build shows the writing without the paper; no key is written for a page without notes.
- Selection: a tap on an open note's paper selects the note (`objectID`); `Editing.translate`, `transform` and `selectionBounds` take the writing of selected notes along (`writingOf`), delete removes it with the note (`Page.deleteNote`), the selection bar's note-paper menu (`StickyNotePaperMenu`, StickyNoteMenu.swift) holds the five paper colours and fold/open.
- Covered items (`Page.coveredStrokeIDs`, `coveredTextIDs`): the writing of a folded note and page ink or text under an open note's paper. The eraser (`Editing.erase(…, covered:)`), scribble to erase, the lasso and taps work on `Page.uncoveredView` or skip them; the eraser keeps covered ink as it is.
- Ink that meets a note is drawn again with the tiles (`goesUnderTape`), so the finished page matches a full redraw (`PageCacheWorker` test).
- Duplicating a page gives its notes new ids (`renewingNoteIDs`); pasted ink and text are page ink.
- Not built yet: search highlighting that skips covered text, touch-and-hold on a note, copy and paste of a note.

## Laser pointer, ruler, steadied highlighter

- The laser pointer is a tool of the bar (`InkTool.laser`, a case no stroke or page ever holds). Its touches are followed by `DrawingView` (`laserBegan` / `laserMoved`, counted in `InkLog` like any touch) and drawn by `LaserPointerView` (LaserPointer.swift), a layer overlay on the window: `CAShapeLayer`s whose path changes per touch and whose fade is a Core Animation opacity animation. `invalidateInk` returns at once for the laser and nothing is onStroke-ed, so no page is marked changed and no tile repainted. The trails fade one second after the last stroke lifts (`pauseBeforeFade`), and a new stroke within that pause keeps them.
- The ruler is `RulerController` / `RulerView` / `RulerTouchObserver` (RulerOverlay.swift) over the window of the document, one per window, not part of any page and not stored: `RulerHost` in the workspace shows it and takes it away with the document, `RulerController.of(window)` finds it for the canvas. Its geometry and rules are Core `Ruler.swift` (units, the stops at 0/45/90, `RulerEdge.project`). Only a finger that starts on it moves it (`covers(windowPoint:)` keeps that finger from inking), `PalmGuard.rulerIsHeld` stops the paper from scrolling under it, and Pencil never reaches it: the observer ignores Pencil and any touch while Pencil is down or a hand. A stroke that starts within 18 pt of a long edge is projected onto that edge in `accept` (`input.snapLine`), in `rawInk` and in the predicted tail, so the live ink and the stored ink are the same line.
- The highlighter goes through `InkSmoother` like the pen (`InkTool.isSteadied`), and is drawn as one path of midpoint curves (`PageRenderer.smoothedPath`) under its transparency layer, so an overlap inside one stroke is not darker.
- `PenTip.varyWithSpeed` (nil by default, false for a steady fountain pen) is stored in the fountain stroke's `tip`; `FountainInk` reads it, so live GPU ink, CoreGraphics and PDF export all follow it.

## Outline, links, open quickly and addresses

- The outline is the optional `outline` key of the notebook, the links the optional `links` key of a page (`docs/FORMAT.md`).
  Both are decoded one element at a time (`LenientDecoding.swift`): an unknown or damaged element is dropped alone.
  Rules for moving, duplicating and deleting pages live in `Outline.swift`, `Links.swift`
  (`Notebook.insertPageCopy`, `keepOutlineAndLinksConsistent(editedPage:)`); the consistency pass runs after every edit,
  so anything that removes a page is covered. Keep it cheap: anchors are pruned only on the edited page, and only
  page ids and link targets are looked at elsewhere. Do not add per-stroke work to it.
- A link is anchored to object ids; its marker geometry is computed once per page and notebook revision
  (`LinkRectCache`) and only moved by zoom and scroll. A link without a living anchor is removed.
- Documents are found by the notebook `id` first and the last known path second (`QuickFind.resolve`); a path read from a
  file is always run through `NotescraftAddress.contained`, so it cannot lead out of the storage folder.
- Open Quickly and the index are in `QuickFind.swift` (core, pure, tested) and `OpenQuickly.swift`. Ranking runs off the
  main actor for every change of the query.
- `notescraft://` addresses are parsed by `NotescraftAddress` and are untrusted. They open only in the window in front
  (`AddressLinks.open`), wait for unlocking while the app is locked, and never import a file.
- Texts for all of this are in the block "Outline, links, open quickly and addresses" in `scripts/l10n/translations.txt`.
## Study

Every strip of tape is a card (`Study/`, Core): the question is what it covers, the answer is the same picture with that strip peeled back. Pieces: Core `Study/SpacedRepetition.swift` (SM-2 with our spread for the first answers, due at 04:00 local time for intervals of a day or more), `Study/StudyCards.swift` (`StudyCard`, `StudyRecord`, `StudyDeck`), `Study/StudySitting.swift` (the order of one sitting; Again comes back in it), `Study/StudyStore.swift` (an actor, one file per record in the app's container); the app has `StudySession.swift` (the model, pictures made off the main actor by `PageRenderer.screenshot`, `StudyIndex` for the library's counts) and `StudyViews.swift`.

Rules that hold the feature together:
- The record is never in the notebook: an answer changes only the record, so it does not autosave, is not in undo, and an older build does not see it. Records are found by path first (`StudyStore.resolve`): a copy made in the Files app keeps the notebook id, so the id only takes over a record of a document that is gone from its path.
- A card is a strip, identified by its stroke id: moving, recolouring or resizing a strip keeps the card. Peeling a strip by hand is not an answer. Cramming ("Study everything anyway") does not change the schedule.
- Saves of answers run one after the other, so the newest record is written last; a failed save is shown in the sheet.
- Interval rules: the paper's SM-2 easiness update, but a wrong answer leaves the easiness alone. Hard, Good and Easy are spread by us from the second answer on (`SpacedRepetition.days`), so the three buttons differ.
- Library badges come from the records only (`StudyStore.dueCounts`, off the main actor), so no notebook is opened to count. A notebook that has tape but was never studied has no record and shows no badge yet.
- UI tests: `--ui-test-study` seeds two pages with ink above a strip; `StudyUITests` studies both cards and reads the summary.

## Localization

English, German, French, Spanish and Italian; the iPad's language by default, Settings ▸ Language to override (`LanguageStore`, applied at once). Every text a person reads is in `Sources/NoteCraft/Localizable.xcstrings`, written from `scripts/l10n/translations.txt` by `scripts/l10n.py`; the full guide is docs/LOCALIZATION.md. Rules to keep when writing UI code:
- A SwiftUI literal (`Text("…")`, `Button("…")`) is already a key. A parameter that is passed to such a view is a `LocalizedStringKey`. A string the code builds (status, error, enum title, accessibility label) is `tr("…")` in the app and `coreText("…")` in `NoteCraftCore`. `.navigationTitle`, `.alert` and `.confirmationDialog` titles take `tr("…")` because UIKit draws them.
- No `Text("a" + "b")` and no `Text(cond ? "a" : "b")`: neither is looked up. Variable parts are interpolations, never concatenated sentences.
- Never write `AppleLanguages` at runtime (UIKit's focus system aborts the app). The choice is the `appLanguage` default.
- A new text needs its line in the table, then `python3 scripts/l10n.py sync` after a build and `check` before committing.
- UI tests that must work in any language use identifiers; `--ui-test-reset-input` also resets the language.

## Documents, tabs and file picking

Open documents are closed from the ✕ on their tab (`closeTab`, id `closeTab`) and from the ✕ in the library's open-documents list (`closeOpenDocument`); closing saves first. Files are picked with `FilePicker` (a UIKit `UIDocumentPickerViewController`), not `.fileImporter`: a SwiftUI importer attached under another presentation (the library's sheets, a menu) is silently dropped, which is how "Import PDF" in the ⋯ menu once did nothing. Only macOS keeps `.fileImporter`.

## Memory

- A memory warning (`MemoryPressure`, App.swift) calls `PageRenderer.releaseCaches()`: the PDF documents kept for the pages and the decoded photos are let go, and read again when a page is drawn. Something new that keeps data between pages (a static cache, a document, a bitmap) goes into that function, or it stays in memory under pressure.
- Autosave writes `manifest.json` in pieces (`ManifestStream`, Core): the header and the tail are encoded from the notebook without its pages, each page that is equal to the one the last save wrote (`PackageStore` remembers the pages and where they lie in the file, `pageMemory`) is copied from the old file, and only changed or new pages are encoded. Whatever does not fit (no memory, the file was replaced or changed size, a range that is not one object) is encoded whole. The new manifest is complete in a temporary file before anything in the package is touched, then the pictures are written, then it is renamed over the old one; if the pieces cannot be made, `manifestData()` is written as before. Closed notebooks and memory warnings let the remembered pages go (`releasePages`). The bytes are always those of `manifestData()`; `ManifestStreamTests` checks that after random edits, external writes and a truncated file. The first save after a document is read encodes every page (reading does not record where the pages lie). Measured with `autosaveCostBeforeAndAfter` (`NOTECRAFT_COST_BENCHMARK=1`, 40 full pages): full encode 574 ms CPU and 72 MB; autosave after one stroke 42 ms CPU and 1.8 MB encoded.

## Platforms: iPad, iPhone, Mac

One app target (`NoteCraft`, bundle ID `ch.skyware.notescraft`) for iPhone and iPad (`TARGETED_DEVICE_FAMILY` `1,2`) and for the Mac as Mac Catalyst, so one App Store Connect record sells all three (universal purchase). The iPad with Apple Pencil is the reference for ink feel and layout; do not trade it for the others.
- `Platform.swift`: `Device.isPhone` / `isMac` / `expectsPencil` and the `compactWidth` environment value (a narrow window: an iPhone upright, Slide Over; read once at the root, `readsCompactWidth()`). The Library has its own narrow header and a two-column grid; the editor already scrolls its bars.
- Input: only the iPad starts with Pencil-only drawing (`Device.expectsPencil`); on an iPhone the finger inks and two fingers move the page, on the Mac a click of the mouse or trackpad inks (`DrawingView.isFingerLike`, `.indirectPointer`). Scrolling and zoom surfaces keep `.direct` only, so a drag with the mouse draws and the scroll wheel, trackpad and ⌘+ / ⌘− (Page menu) move and zoom the paper.
- The Mac build is sandboxed (`Config/NoteCraft-Mac.entitlements`: user-selected read/write, app-scope bookmarks, network client). Storage folders are remembered through a security-scoped bookmark there (`VaultController.bookmarkCreation`), the minimal bookmark on iOS. Mac Catalyst has no `UIUpdateLink` (guarded in `DrawingView`) and no camera scanner (the button is disabled where `VNDocumentCameraViewController.isSupported` is false). The UI renders in the scaled-iPad idiom (77 %), which is why a 1280 x 800 pt Mac window is 1663 x 1039 pt of UIKit.
- Debug builds take `--ui-test-storage=<name>` (a storage folder in the app's Documents, no system folder picker; UI tests start with `launchWithFreshStorage`), `--ui-test-width=<points>` and `--ui-test-height=<points>` (the content laid out at the size of a narrow window; sheets still use the whole one) and, on the Mac, `--ui-test-window=<w>x<h>` (window size in UIKit points). The Mac Debug build also has a Debug menu with "Save Window Snapshot" (⌘⌥⇧9), which draws the key window at 2x into `/private/tmp/notecraft-shots/<n>.png`, the only folder its entitlements (`NoteCraft-Mac-Debug.entitlements`) add.
- XCUITest cannot be run for the Mac from here (macOS asks for an automation approval), and `NoteCraftUITests` use iOS-only gestures: the Mac is checked by launching the app and by the snapshot. `NoteCraftMacUITests` holds only the screenshot tour for when automation is allowed.

## Build and test

```sh
swift build                      # macOS package build
swift test                       # core, rendering and vault tests (macOS)
# Pencil input inside the app: add -only-testing:NoteCraftInputTests to the iPad test command
xcodebuild -project NoteCraft.xcodeproj -scheme NoteCraft-iPad \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5)' build
xcodebuild ... test              # includes the iPad UI tests
xcodebuild -project NoteCraft.xcodeproj -scheme NoteCraft-iPad \
  -destination 'platform=iOS Simulator,name=iPhone 17' build           # iPhone
xcodebuild -project NoteCraft.xcodeproj -scheme NoteCraft-iPad \
  -destination 'platform=macOS,variant=Mac Catalyst' build             # Mac
```

## Conventions

- Commits: conventional (`feat:`, `fix:`, `perf:`, `test:`, `refactor:`), small and atomic; run the tests first.
- Comments explain *why* (Apple framework quirks, performance, invariants), never *what*.
- Prefer extending existing types over adding layers. Keep files focused; add tests for model, transform and rendering changes.
- Do not commit machine-specific paths, signing identities or secrets.
