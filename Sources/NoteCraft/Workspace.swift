import NoteCraftCore
import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
  import VisionKit
#endif

struct NotebookExport: FileDocument {
  static let readableContentTypes: [UTType] = [.pdf, .png]
  var data: Data
  init(data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    data = configuration.file.regularFileContents ?? Data()
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

struct Workspace: View {
  @Binding var document: NoteDocument
  @Binding var activePage: Int
  let fileURL: URL?
  var onBack: (() -> Void)? = nil
  var tabs: [WorkspaceTab] = []
  var onSelectTab: ((UUID) -> Void)? = nil
  var onCloseTab: ((UUID) -> Void)? = nil
  var history: EditHistory = EditHistory()
  // The storage the notebook lives in: "Save as template" puts the template in its Templates folder.
  var vault: VaultController? = nil
  @Environment(\.dismiss) private var dismiss
  #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    // Slide Over and the narrow side of Split View.
    private var narrow: Bool { horizontalSizeClass == .compact }
  #else
    private var narrow: Bool { false }
  #endif
  @Environment(\.openURL) private var openURL
  @Environment(\.openWindow) private var openWindow
  @State private var tool: InkTool = .pen
  @State private var previousTool: InkTool = .pen
  @State private var calculator = CalculatorCoordinator()
  // Sound recording of this notebook (RecordingController); the recordings themselves are in the manifest.
  let recorder: RecordingController
  // The package that holds the sound: the notebook, or the one beside a PDF.
  let recordingPackage: URL?
  @State private var player = RecordingPlayer()
  @State private var tracker = PlaybackTracker()
  // The strokes the playhead has not reached yet: drawn faded while a recording plays.
  @State private var playbackDimmed: Set<UUID> = []
  @State private var playbackFailed = false
  @State private var calculationEdit: CalculationEdit?
  @AppStorage("inkColorHex") private var colorHex = "#1F2B3D"
  @AppStorage(Preferences.calculatorColor) private var calculatorColorHex = InkColor.blue.hex
  @AppStorage(Preferences.calculatorWidth) private var calculatorWidth = 2.5
  @AppStorage(Preferences.calculatorIntroSeen) private var calculatorIntroSeen = false
  @State private var calculatorIntro = false
  @AppStorage(Preferences.tapeColor) private var tapeColorHex = QuickPalette.tape[0].hex
  @AppStorage("laserColorHex") private var laserColorHex = "#FF3B30"
  @AppStorage(Preferences.tapeWidth) private var tapeWidth = 22.0
  @AppStorage(Preferences.tapePattern) private var tapePattern = TapePattern.stripes
  @AppStorage(Preferences.straightTape) private var straightTape = true
  @AppStorage("tapeWidth1") private var tapeFirst = 14.0
  @AppStorage("tapeWidth2") private var tapeSecond = 22.0
  @AppStorage("tapeWidth3") private var tapeThird = 32.0
  @State private var tapePatterns = false
  @AppStorage("penWidth") private var penWidth = 2.5
  @AppStorage("highlighterWidth") private var highlighterWidth = 16.0
  @AppStorage("eraserWidth") private var eraserWidth = 12.0
  @AppStorage("penWidth1") private var firstWidth = 1.0
  @AppStorage("penWidth2") private var secondWidth = 2.5
  @AppStorage("penWidth3") private var thirdWidth = 5.0
  @AppStorage("highlighterWidth1") private var highlighterFirst = 10.0
  @AppStorage("highlighterWidth2") private var highlighterSecond = 16.0
  @AppStorage("highlighterWidth3") private var highlighterThird = 26.0
  @State private var elements = ElementLibrary.shared
  @State private var sticker: StickerChoice?
  @State private var saveElementSheet = false
  @State private var elementName = tr("Element")
  @State private var fillShapes = false
  @State private var shapeFillOpacity = 0.2
  // The shape the shapes tool inserts; nil keeps freehand drawing that snaps to exact shapes.
  @State private var shapePreset: ShapeChoice?
  @State private var shapesPalette = false
  // Set by "Sticky note" in the shapes palette: the next tap on the page puts a note there.
  @State private var noteArmed = false
  @State private var notePaperPopover = false
  // The ruler that lies over this document (`RulerHost`).
  @State private var rulerShown = false
  @State private var hexColor = "#1F2B3D"
  @AppStorage("penStyle") private var penStyle: PenStyle = .ballpoint
  @AppStorage("fountainSharpness") private var tipSharpness = 0.5
  @AppStorage("fountainPressure") private var tipPressure = 0.5
  @AppStorage("fountainFlatness") private var tipFlatness = 0.0
  // Off keeps the fountain pen's width steady whatever the speed; the default is as it always was.
  @AppStorage("fountainThicknessBySpeed") private var thicknessBySpeed = true
  @AppStorage(Preferences.stabilization) private var stabilization = 0.0
  @State private var eraserMode: EraserMode = .stroke
  @State private var highlighterOnly = false
  @State private var autoDeselect = false
  @State private var straightHighlight = false
  @AppStorage(Preferences.pencilOnly) private var pencilOnly = Device.expectsPencil
  @AppStorage(Preferences.holdToShape) private var holdToShape = true
  @AppStorage(Preferences.snapShapes) private var snapShapes = true
  @AppStorage(Preferences.scratchToErase) private var scratchToErase = true
  @AppStorage(Preferences.circleToLasso) private var circleToLasso = true
  // The tool to go back to once a selection made by Circle to Lasso has been dismissed.
  @State private var lassoReturnTool: InkTool?
  @AppStorage(Preferences.gpuInk) private var gpuInk = true
  @AppStorage(Preferences.scribbleHint) private var scribbleHintMode = ScribbleHintMode.sometimes
  // Shown after a scribble took ink away, so a drawing that was mistaken for one can be kept.
  @State private var scribbleHint: ScribbleHint?
  @State private var pagePullProgress = 0.0
  @State private var settings = false
  @State private var thumbnails = false
  @State private var navigator = false
  @State private var pdfForms = false
  @State private var signaturePad = false
  @State private var signatureManager = false
  @State private var templateSheet = false
  @State private var quickOpen = false
  @State private var linkEdit: LinkEdit?
  @State private var saveTemplateSheet = false
  @State private var cameraSheet = false
  @State private var paperSheet = false
  @State private var renameSheet = false
  @State private var titleDraft = ""
  @State private var importer = false
  @State private var importing = false
  @State private var photoLibrary = false
  @State private var photoItem: PhotosPickerItem?
  @State private var scanner = false
  @State private var importType: UTType = .pdf
  @State private var exporter = false
  @State private var exportData = Data()
  @State private var exportType: UTType = .pdf
  // nil offers the notebook's title (the screenshot's name); a PDF export names the page it holds.
  @State private var exportName: String?
  @State private var exportSheet = false
  @State private var studySheet = false
  // Convert to text (Selection) and the text of the page or notebook (⋯ menu), see HandwritingConvert.swift.
  @State private var convertRequest: ConvertRequest?
  @State private var transcriptRequest: TranscriptExport.Request?
  @State private var replaySource: ReplaySource?
  @State private var exportChoice = ExportChoice.page
  @State private var exportFinalCopy = false
  @AppStorage("exportSearchable") private var exportSearchable = true
  @State private var exportJob = ExportJob()
  // What a finished export hands over once its sheet is gone: a file picker presented while the
  // sheet is still on its way out is dropped, so it waits for `onDismiss`.
  @State private var exportOutcome: Result<(Data, String), any Error>?
  @State private var selectInk = true
  @State private var selectImages = true
  @State private var selectTexts = true
  private var clipboardImages: [PageAsset] {
    get { InkClipboard.shared.images }
    nonmutating set { InkClipboard.shared.images = newValue }
  }
  private var clipboardTexts: [TextBox] {
    get { InkClipboard.shared.texts }
    nonmutating set { InkClipboard.shared.texts = newValue }
  }
  private var clipboardNotes: [StickyNote] {
    get { InkClipboard.shared.notes }
    nonmutating set { InkClipboard.shared.notes = newValue }
  }
  @State private var errorMessage: String?
  @State private var selection: Set<UUID> = []
  @State private var selectionMenuPresented = false
  @State private var selectionPalette = false
  // Where (page index, document point) a long finger press asked for the paste bar.
  @State private var pasteSpot: (index: Int, point: Point)?
  private var undoStack: [NotebookPackage] {
    get { history.undo }
    nonmutating set { history.undo = newValue }
  }
  private var redoStack: [NotebookPackage] {
    get { history.redo }
    nonmutating set { history.redo = newValue }
  }
  private var clipboard: [Stroke] {
    get { InkClipboard.shared.strokes }
    nonmutating set { InkClipboard.shared.strokes = newValue }
  }
  @State private var textSheet = false
  @State private var cropTarget: PictureCropTarget?
  @State private var text = ""
  @State private var textSize = 20.0
  @State private var textFont = "System"
  @State private var textAlignment = "left"
  @State private var textBorder = false
  @State private var textBackground = false
  @State private var textWidth = 280.0
  @State private var editingTextID: UUID?
  @State private var insertPoint = Point(60, 80)
  @State private var searchVisible = false
  @State private var search = ""
  @State private var documentSearch = DocumentSearch()
  @State private var searchedDocument: VaultSession?
  @AppStorage(Preferences.horizontalPages) private var horizontalSetting = false
  @AppStorage(Preferences.infiniteScroll) private var infinite = false
  @AppStorage(Preferences.pullToAddPage) private var pullToAddPage = true
  @AppStorage(Preferences.showPageIndicator) private var showPageIndicator = true
  @AppStorage(Preferences.showZoomIndicator) private var showZoomIndicator = true
  @AppStorage(Preferences.undoRedoPosition) private var undoRedoPosition = UndoRedoPosition.left
  @AppStorage(Preferences.toolbarOrder) private var toolbarOrder = ""
  @AppStorage(Preferences.toolbarHidden) private var toolbarHidden = ""
  @State private var appSettings = false
  private var toolbarLayout: ToolbarLayout {
    ToolbarLayout(storedOrder: toolbarOrder, storedHidden: toolbarHidden)
  }
  // Infinite scrolling is one continuous vertical sheet, so it overrides page-by-page layout.
  private var horizontal: Bool { horizontalSetting && !infinite }
  // A blank page after the last one: swiping onto it turns it into a real page, so adding a
  // page is part of the swipe instead of a separate pull-and-hold gesture.
  @State private var trailingPage: Page?
  // How far the paper is zoomed; the bars that float over a selection stay the same size on screen.
  @State private var documentZoom = 1.0
  // Counts up to ask the notebook view to fit the pages to its width (⌘0).
  @State private var fitRequest = 0
  @State private var zoomRequest = ZoomRequest()
  @State private var zoom = 1.0
  @State private var zoomBase = 1.0
  @State private var customColor = Color.black
  @State private var inlineText: InlineText?
  @State private var coalesce: (key: String, date: Date)?
  private var boardViewport: ViewTransform {
    get { notebook.viewport ?? ViewTransform(scale: 1, offset: Point(30, 30)) }
    nonmutating set {
      document.package.notebook.viewport = newValue
      document.package.notebook.revision += 1
    }
  }
  private var accent: Color { Color.theme(.accent) }
  private var color: InkColor {
    get {
      switch tool {
      case .calculator: InkColor(hex: calculatorColorHex) ?? .blue
      case .tape: InkColor(hex: tapeColorHex) ?? QuickPalette.tape[0]
      case .laser: InkColor(hex: laserColorHex) ?? .red
      default: InkColor(hex: colorHex) ?? .ink
      }
    }
    nonmutating set {
      switch tool {
      case .calculator: calculatorColorHex = newValue.hex
      case .tape: tapeColorHex = newValue.hex
      case .laser: laserColorHex = newValue.hex
      default: colorHex = newValue.hex
      }
    }
  }
  private var colorBinding: Binding<InkColor> {
    Binding(get: { color }, set: { color = $0 })
  }
  // Each tool remembers its own size; a shared value made the eraser and highlighter
  // inherit the pen's thickness.
  private var width: Double {
    get {
      switch tool {
      case .highlighter: highlighterWidth
      case .eraser: eraserWidth
      case .calculator: calculatorWidth
      case .tape: tapeWidth
      default: penWidth
      }
    }
    nonmutating set {
      switch tool {
      case .highlighter: highlighterWidth = newValue
      case .eraser: eraserWidth = newValue
      case .calculator: calculatorWidth = newValue
      case .tape: tapeWidth = newValue
      default: penWidth = newValue
      }
    }
  }
  private var widthBinding: Binding<Double> { Binding(get: { width.tenths }, set: { width = $0.tenths }) }
  private var widthSlots: Binding<[Double]> {
    if tool == .highlighter {
      Binding(
        get: { [highlighterFirst, highlighterSecond, highlighterThird] },
        set: { (highlighterFirst, highlighterSecond, highlighterThird) = ($0[0], $0[1], $0[2]) })
    } else if tool == .tape {
      Binding(
        get: { [tapeFirst, tapeSecond, tapeThird] },
        set: { (tapeFirst, tapeSecond, tapeThird) = ($0[0], $0[1], $0[2]) })
    } else {
      Binding(
        get: { [firstWidth, secondWidth, thirdWidth] },
        set: { (firstWidth, secondWidth, thirdWidth) = ($0[0], $0[1], $0[2]) })
    }
  }
  @ViewBuilder private func notebookScroller(_ geometry: GeometryProxy) -> some View {
    #if os(iOS)
      // The blank page that swiping creates is part of the same list as the real pages and keeps its
      // ID when it becomes one, so its view is never rebuilt.
      let slots = pagesWithTrailing
      NotebookDocumentView(
        ids: slots.map(\.id), sizes: slots.map(\.dimensions),
        axis: horizontal ? .horizontal : .vertical, infinite: infinite, selectedIndex: activePage,
        trailingIndex: trailingPage == nil ? nil : notebook.pages.count,
        canPull: !horizontal && !infinite && pullToAddPage,
        showsPageIndicator: showPageIndicator, showsZoomIndicator: showZoomIndicator,
        onCurrentPage: { index in
          guard index < notebook.pages.count, index != activePage else { return }
          // A page the person turned to while the ink is followed: playback stops following.
          if tracker.recording != nil { tracker.pageChangedByHand() }
          activePage = index
        },
        onZoom: { documentZoom = $0 },
        onPull: { pagePullProgress = $0 },
        fitRequest: fitRequest, zoomRequest: zoomRequest,
        onAppend: {
          if let last = notebook.pages.last { appendPage(InkGestures.blankPage(matching: last)) }
        },
        onTrailingReached: {
          if let next = trailingPage {
            trailingPage = nil
            appendPage(next)
          }
        },
        content: { index, size in
          AnyView(
            pageView(
              slots[index], index: index, availableWidth: size.width + 56,
              availableHeight: size.height + 80
            ).allowsHitTesting(index < notebook.pages.count))
        },
        state: { index, size in
          pageViewState(
            slots[index], index: index, availableWidth: size.width + 56,
            availableHeight: size.height + 80)
        }
      ).frame(width: geometry.size.width, height: geometry.size.height)
    #else
      ScrollView {
        LazyVStack(spacing: infinite ? 0 : 28) {
          ForEach(Array(notebook.pages.enumerated()), id: \.element.id) { index, p in
            notebookPage(p, index: index, size: geometry.size, vertical: true)
          }
        }.frame(maxWidth: .infinity)
      }.frame(width: geometry.size.width, height: geometry.size.height)
        .background(Color.theme(.editorSurround))
    #endif
  }
  private var pagesWithTrailing: [Page] {
    var slots = notebook.pages
    if let trailingPage { slots.append(trailingPage) }
    return slots
  }
  #if os(iOS)
    private static let canvasPullsToAddPages = false
  #else
    private static let canvasPullsToAddPages = true
  #endif
  private var notebook: Notebook { document.package.notebook }
  private var page: Page { notebook.pages[min(activePage, notebook.pages.count - 1)] }
  private var editorContent: some View {
    VStack(spacing: 0) {
      RedrawGate(key: tabBarKey) { tabBar($0) }.equatable()
      RedrawGate(key: toolBarKey, always: settings) { toolBar($0) }.equatable()
      if searchVisible { searchBar }
      HStack(spacing: 0) {
        if thumbnails && !narrow { pageSidebar.ignoresSafeArea(.container, edges: .bottom) }
        GeometryReader { geometry in
          if notebook.kind == .whiteboard {
            pageView(
              page, index: 0, availableWidth: geometry.size.width, boardHeight: geometry.size.height
            )
          } else {
            notebookScroller(geometry)
          }
        }
        // The page area reaches the bottom edge, under the home indicator, instead of stopping at
        // the safe area and leaving a white strip of the window behind.
        .ignoresSafeArea(.container, edges: .bottom)
      }
      .overlay(alignment: .top) {
        // In Split View or Slide Over the bar can be wider than the window: it then scrolls.
        RedrawGate(key: quickBarKey, always: shapesPalette || tapePatterns) { key in
          ViewThatFits(in: .horizontal) {
            contextualToolBar(key)
            contextualToolBar(key, spacing: 6)
            ScrollView(.horizontal, showsIndicators: false) { contextualToolBar(key).padding(.horizontal, 8) }
          }
        }.equatable().padding(.top, 8)
          // Over the page, not over the first thumbnail or the outline.
          .padding(.leading, thumbnails && !narrow ? Self.sidebarWidth : 0)
      }
      .overlay(alignment: .bottom) {
        if pagePullProgress > 0 {
          HStack(spacing: 10) {
            ProgressView(value: pagePullProgress).frame(width: 60)
            Text("Keep pulling to add a page").font(.theme(12))
          }.padding(10).background(.regularMaterial, in: Capsule()).padding(18)
            .allowsHitTesting(false).accessibilityIdentifier("pagePullProgress")
        }
      }
      .overlay(alignment: .bottom) { scribbleHintBar }
      .overlay(alignment: .topTrailing) { TimerPill().padding(.top, 64).padding(.trailing, 14) }
      if importing { ProgressView("Importing…").padding(8) }
    }
    .background(Color.theme(.background)).foregroundStyle(Color.theme(.textPrimary)).tint(accent)
    .frame(minHeight: 500)
    .modifier(RecordingHost(recorder: recorder, document: $document, package: recordingPackage))
    .modifier(
      PlaybackHost(
        player: player, tracker: tracker, recordingIDs: (notebook.recordings ?? []).map(\.id),
        dimmed: $playbackDimmed,
        // Almost always the page in front, so that one is looked at first.
        pageOf: { [notebook, activePage] id in
          func holds(_ index: Int) -> Bool { notebook.pages[index].strokes.contains { $0.id == id } }
          if notebook.pages.indices.contains(activePage), holds(activePage) { return activePage }
          return notebook.pages.indices.first(where: holds)
        },
        showPage: { index in if index != activePage { activePage = index } })
    )
    .alert(tr("Could not play this recording."), isPresented: $playbackFailed) {
      Button(tr("OK"), role: .cancel) {}
    }
  }
  // What the bars above the page show (`RedrawGate`). Every value a bar reads for its looks has to
  // be here; its actions read the workspace's state when they run.
  private struct TabBarKey: Equatable {
    var tabs: [WorkspaceTab]
    var title: String
    var whiteboard: Bool
    var closable: Bool
  }
  private var tabBarKey: TabBarKey {
    TabBarKey(
      tabs: tabs, title: notebook.title, whiteboard: notebook.kind == .whiteboard,
      closable: onCloseTab != nil)
  }
  private struct ToolBarKey: Equatable {
    var tools: [InkTool]
    var tool: InkTool
    var bookmarked: Bool
    var pdfPage: Bool
    var whiteboard: Bool
    var canPaste: Bool
    var singlePage: Bool
    // An organisation that turned export off hides the export entry points (ManagedSettings).
    var exportAllowed: Bool
  }
  private var toolBarKey: ToolBarKey {
    ToolBarKey(
      tools: toolbarLayout.visible, tool: tool, bookmarked: page.bookmarked,
      pdfPage: page.backgroundPDF != nil, whiteboard: notebook.kind == .whiteboard,
      canPaste: !(clipboard.isEmpty && clipboardImages.isEmpty && clipboardTexts.isEmpty && clipboardNotes.isEmpty),
      singlePage: notebook.pages.count == 1, exportAllowed: !ManagedSettings.shared.exportDisabled)
  }
  private struct QuickBarKey: Equatable {
    var tool: InkTool
    var undoRedo: UndoRedoPosition
    var canUndo: Bool
    var canRedo: Bool
    var shapePreset: ShapeChoice?
    var fillShapes: Bool
    var penStyle: PenStyle
    var color: InkColor
    var width: Double
    var widths: [Double]
    var straightTape: Bool
    var tapePattern: TapePattern
    var tapeOnPage: Bool
    var coveredTapeOnPage: Bool
    var eraserMode: EraserMode
    var selectInk: Bool
    var selectImages: Bool
    var selectTexts: Bool
    var ruler: Bool
  }
  private var quickBarKey: QuickBarKey {
    QuickBarKey(
      tool: tool, undoRedo: undoRedoPosition, canUndo: !undoStack.isEmpty,
      canRedo: !redoStack.isEmpty, shapePreset: shapePreset, fillShapes: fillShapes,
      penStyle: penStyle, color: color, width: width, widths: widthSlots.wrappedValue,
      straightTape: straightTape, tapePattern: tapePattern,
      // Only the tape tool shows them, and looking costs a pass over the page.
      tapeOnPage: tool == .tape && pageHasTape, coveredTapeOnPage: tool == .tape && pageHasCoveredTape,
      eraserMode: eraserMode, selectInk: selectInk, selectImages: selectImages,
      selectTexts: selectTexts, ruler: rulerShown)
  }
  private var syncedContent: some View {
    pageSyncedContent
    .onChange(of: selection) { returnFromCircleLasso() }
    .onChange(of: tool) { if tool != .lasso { lassoReturnTool = nil } }
    #if os(iOS)
      .background(RulerHost(shown: rulerShown, zoom: documentZoom))
    #endif
  }
  private var pageSyncedContent: some View {
    // Split into stages: one chained expression this long exceeds the type checker.
    editorContent
    .onChange(of: notebook.pages.count) { refreshTrailingPage() }
    .onChange(of: horizontal) { refreshTrailingPage() }
    .onChange(of: notebook.pages.last?.paper) { refreshTrailingPage() }
    .onChange(of: lastPageHasContent) { ensureBlankTrailingPage() }
    .onChange(of: infinite) { ensureBlankTrailingPage() }
    .onAppear {
      #if DEBUG
        // Screenshot tour (scripts/screenshots.sh): fill a new, empty document with a sample page.
        if notebook.pages.count == 1, page.strokes.isEmpty, page.texts.isEmpty,
          let scene = ScreenshotScenes.next()
        {
          ScreenshotScenes.fill(&document.package.notebook, scene: scene)
        }
        // UI tests of cropping: one picture on the first page.
        if CommandLine.arguments.contains("--ui-test-picture"), page.images.isEmpty,
          let data = DebugPicture.png()
        {
          let name = "debug-picture.png"
          edit { package in
            package.assets[name] = data
            package.notebook.pages[activePage].images.append(
              PageAsset(filename: name, frame: Rect(x: 120, y: 160, width: 300, height: 200)))
          }
        }
      #endif
      refreshTrailingPage()
      ensureBlankTrailingPage()
      // Opened from a search of the library: the same search, on the page it led to.
      if let query = vault?.active?.searchRequest {
        vault?.active?.searchRequest = nil
        searchVisible = true
        search = query
      }
    }
    .onChange(of: notebook.pages.first?.id) {
      // The tab switched to another notebook; this view's state is reused across tabs.
      selection = []
      inlineText = nil
      refreshTrailingPage()
    }
    .focusedSceneValue(\.workspaceActions, workspaceActions)
  }
  var body: some View {
    syncedContent
    .sheet(isPresented: $appSettings) { SettingsView(vault: vault) }
    .sheet(isPresented: $studySheet) {
      let storage = vault?.activeStorageID?.uuidString
      let source = StudySource(
        notebook: notebook, assets: document.package.assets,
        path: (vault?.active?.url).map { StudyPath.relative($0, root: vault?.root) } ?? notebook.title,
        storage: storage,
        isGone: StudySource.gone(
          root: vault?.root, storage: storage,
          storages: Set((vault?.storages ?? []).map { $0.id.uuidString })))
      StudySheet(title: "Study") { cramming in
        await StudySession.make(source, cramming: cramming, store: StudyIndex.shared.store)
      }
    }
    .sheet(item: $replaySource) { source in
      InkReplaySheet(page: source.page, assets: source.assets)
    }
    .sheet(isPresented: $exportSheet, onDismiss: handOverExport) {
      ExportSheet(
        pageNumber: activePage + 1, pageCount: notebook.pages.count, choice: $exportChoice,
        finalCopy: $exportFinalCopy,
        searchable: vault?.handwriting?.isOn == true ? $exportSearchable : nil,
        job: exportJob, onExport: startExport,
        onClose: { exportSheet = false })
    }
    .sheet(item: $convertRequest) { request in
      HandwritingConvertSheet(
        request: request, canCopy: !ManagedSettings.shared.exportDisabled,
        onReplace: { text, outcome in applyConversion(text, outcome, replace: true) },
        onInsert: { text, outcome in applyConversion(text, outcome, replace: false) },
        onClose: { convertRequest = nil })
    }
    .sheet(item: $transcriptRequest) { request in
      TranscriptSheet(request: request, onClose: { transcriptRequest = nil })
    }
    .sheet(isPresented: $templateSheet) {
      TemplatePicker(
        initialPaper: page.paper, pageNumber: activePage + 1,
        // A PDF page keeps its own size: a blank sheet between two of them must not be an A4 in a
        // book of letter pages.
        sizeToMatch: page.backgroundPDF != nil ? page.dimensions : nil,
        onCreate: { next, position in insertPage(next, position) },
        onTemplate: { package, position in addPages(of: package, position) })
    }
    .sheet(isPresented: $paperSheet) {
      PaperBackgroundSheet(
        initialPattern: page.paper.pattern, initialColor: page.paper.color,
        isPDFPage: page.backgroundPDF != nil, whiteboard: notebook.kind == .whiteboard
      ) { pattern, color, allPages in
        let currentID = page.id
        edit { package in
          for index in package.notebook.pages.indices {
            if package.notebook.pages[index].backgroundPDF == nil,
              allPages || package.notebook.pages[index].id == currentID
            {
              package.notebook.pages[index].paper.pattern = pattern
              package.notebook.pages[index].paper.color = color
            }
          }
        }
      }
    }
    .sheet(item: $linkEdit) { edit in
      LinkSheet(
        root: vault?.root, pages: notebook.pages.map(\.id), existing: edit.existing,
        onSave: { storeLink(replacing: edit.existing, with: PageLink(anchors: edit.anchors, target: $0)) },
        onRemove: { storeLink(replacing: edit.existing, with: nil) })
    }
    .sheet(isPresented: $quickOpen) {
      if let root = vault?.root {
        OpenQuicklySheet(root: root) { entry in Task { await vault?.open(entry) } }
      }
    }
    .sheet(isPresented: $navigator) {
      DocumentNavigator(
        package: document.package, currentPage: activePage,
        onSelect: { id in
          if let i = notebook.pages.firstIndex(where: { $0.id == id }) { activePage = i }
        },
        onOutlineChange: { outlineEdit($0) })
    }
    .sheet(isPresented: $pdfForms) {
      PDFFormsSheet(package: document.package, page: page) { assets, strokes in
        edit {
          $0.assets.merge(assets) { _, updated in updated }
          $0.notebook.pages[activePage].strokes += strokes
        }
      }
    }
    .sheet(isPresented: $signaturePad) {
      SignaturePadSheet { placeSignature($0) }
    }
    .sheet(isPresented: $signatureManager) { SignatureManagerSheet() }
    .sheet(isPresented: $textSheet) { textEditor }
    .sheet(item: $cropTarget) { target in cropSheet(for: target.id) }
    .sheet(isPresented: $calculatorIntro, onDismiss: { calculatorIntroSeen = true }) {
      CalculatorIntroView(color: InkColor(hex: calculatorColorHex) ?? .blue) {
        calculatorIntro = false
      }
      .presentationDetents([.height(470)]).presentationDragIndicator(.visible)
    }
    .sheet(item: $calculationEdit) { edit in
      CalculationEditor(
        expression: edit.expression,
        onApply: { outcome in
          applyCalculation(outcome, to: edit.id)
          calculationEdit = nil
        },
        onRemove: {
          self.edit { package in
            for p in package.notebook.pages.indices {
              package.notebook.pages[p].texts.removeAll { $0.id == edit.id }
            }
          }
          calculationEdit = nil
        },
        onCancel: { calculationEdit = nil })
    }
    .sheet(isPresented: $saveElementSheet) {
      VStack(alignment: .leading, spacing: 20) {
        Text("Save element").font(.theme(.title2).bold())
        TextField("Name", text: $elementName).textFieldStyle(.roundedBorder)
        HStack {
          Button("Cancel") { saveElementSheet = false }
          Spacer()
          Button("Save") {
            do {
              let clip = try ElementClip.capture(
                title: elementName, page: page, ids: selection,
                assets: document.package.assets)
              try elements.add(clip)
              sticker = .clip(clip.id)
              saveElementSheet = false
            } catch { errorMessage = error.localizedDescription }
          }.disabled(elementName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }.padding(28).frame(minWidth: 300)
    }
    .photosPicker(isPresented: $photoLibrary, selection: $photoItem, matching: .images)
    .onChange(of: photoItem) {
      Task {
        do {
          if let data = try await photoItem?.loadTransferable(type: Data.self) {
            try await placeImage(data)
          }
          photoItem = nil
        } catch { errorMessage = error.localizedDescription }
      }
    }
    #if os(iOS)
      .sheet(isPresented: $scanner) {
        DocumentScanner(onScan: insertScans, onError: { errorMessage = $0 })
      }
      // Over the whole screen: in a sheet the camera's preview does not follow the iPad's rotation.
      .fullScreenCover(isPresented: $cameraSheet) {
        CameraCapture(
          onCapture: { data in
            cameraSheet = false
            takePhoto(data)
          },
          onCancel: { cameraSheet = false }
        ).ignoresSafeArea()
      }
    #endif
    .sheet(isPresented: $saveTemplateSheet) {
      if let vault {
        SaveTemplateSheet(vault: vault, title: notebook.title) { document.package }
      }
    }
    // On a view of its own: the library above holds a file importer too (for the storage folder), and
    // two importers on the same chain of views leave the inner one without a picker.
    .background(
      Color.clear.fileImporter(isPresented: $importer, allowedContentTypes: [importType]) { result in
        importFile(result)
      }
    )
    .fileExporter(
      isPresented: $exporter, document: NotebookExport(data: exportData), contentType: exportType,
      defaultFilename: exportName ?? notebook.title
    ) { result in if case .failure(let error) = result { errorMessage = error.localizedDescription }
    }
    .alert(
      tr("Unable to complete the operation"),
      isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    ) {
      Button("OK") { errorMessage = nil }
    } message: {
      Text(errorMessage ?? "")
    }
    .alert(tr("Notebook title"), isPresented: $renameSheet) {
      TextField("Title", text: $titleDraft)
      Button("Cancel", role: .cancel) {}
      Button("Rename") { edit { $0.notebook.title = titleDraft } }
        .disabled(titleDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    .onChange(of: activePage) {
      let ids = Set(page.strokes.map(\.id) + page.images.map(\.id) + page.texts.map(\.id))
      selection.formIntersection(ids)
    }
  }
  // What a notebook can do. The system shows about twelve entries on an 11-inch iPad and cuts off the rest without
  // a hint, so there are at most eleven: what belongs to one page, what goes onto it and what makes something else
  // of the notebook are menus of their own.
  private func documentMenu(_ key: ToolBarKey) -> some View {
    Menu {
      Button("Rename notebook", systemImage: Icon.name("pencil")) {
        titleDraft = notebook.title
        renameSheet = true
      }
      Button("Navigate document", systemImage: Icon.name("list.bullet")) { navigator = true }
        .accessibilityIdentifier("documentNavigatorMenu")
      Divider()
      pageMenu(key)
      insertMenu(key)
      if key.pdfPage {
        Button("Fill PDF forms", systemImage: Icon.name("rectangle.and.pencil.and.ellipsis")) {
          pdfForms = true
        }
      }
      Divider()
      Button("Study", systemImage: Icon.name("rectangle.on.rectangle.angled")) { studySheet = true }
        .accessibilityIdentifier("studyMenu")
      if !key.whiteboard {
        Button("Ink Replay", systemImage: Icon.name("play.rectangle")) {
          replaySource = ReplaySource(page: page, assets: document.package.assets)
        }
        .accessibilityIdentifier("inkReplayMenu")
      }
      Button("Timer", systemImage: Icon.name("timer")) { NoteTimer.shared.show() }
        .accessibilityIdentifier("timerMenu")
      Divider()
      if key.exportAllowed {
        Button("Export", systemImage: Icon.name("square.and.arrow.up")) { exportSheet = true }
          .accessibilityIdentifier("exportMenu")
      }
      saveAsMenu(key)
      Button("Settings", systemImage: Icon.name("gearshape")) { appSettings = true }
    } label: {
      Symbol("ellipsis").font(.theme(20)).hitTarget()
    }
    .accessibilityLabel("More")
  }
  // What concerns the page being read.
  private func pageMenu(_ key: ToolBarKey) -> some View {
    Menu {
      Button("Add page", systemImage: Icon.name("plus")) { templateSheet = true }
      Button("Paper background", systemImage: Icon.name("square.grid.3x3")) { paperSheet = true }
        .disabled(key.pdfPage)
      Divider()
      Button(
        isOutlined(page) ? "Remove from outline" : "Add page to outline",
        systemImage: Icon.name("list.bullet.indent")
      ) { toggleOutline(activePage) }
      Button("Copy link to this page", systemImage: Icon.name("link")) {
        if let session = vault?.active {
          AddressLinks.copyLink(to: session, root: vault?.root, page: activePage + 1)
        }
      }.disabled(vault?.active == nil)
      Divider()
      Button("Delete current page", systemImage: Icon.name("trash"), role: .destructive) {
        if notebook.pages.count > 1 {
          edit { $0.notebook.pages.remove(at: activePage) }
          activePage = min(activePage, notebook.pages.count - 1)
        }
      }.disabled(key.singlePage)
    } label: {
      Label("Page", systemImage: Icon.name("doc"))
    }.accessibilityIdentifier("pageMenu")
  }
  private func insertMenu(_ key: ToolBarKey) -> some View {
    Menu {
      Button("Import PDF", systemImage: Icon.name("doc")) {
        importType = .pdf
        presentImporter()
      }
      Button("Photo library", systemImage: Icon.name("photo.on.rectangle")) { photoLibrary = true }
      #if os(iOS)
        if CameraCapture.isAvailable {
          Button("Take photo", systemImage: Icon.name("camera")) { cameraSheet = true }
        }
        Button("Scan documents", systemImage: Icon.name("doc.viewfinder")) { scanner = true }.disabled(
          !VNDocumentCameraViewController.isSupported)
      #endif
      Button("Paste ink", systemImage: Icon.name("doc.on.clipboard")) { paste() }.disabled(
        !key.canPaste)
      Divider()
      Button("Add signature", systemImage: Icon.name("signature")) { addSignature() }
        .accessibilityIdentifier("addSignatureMenu")
      Button("Manage signature", systemImage: Icon.name("pencil.tip")) { signatureManager = true }
    } label: {
      Label("Insert", systemImage: Icon.name("plus.square.on.square"))
    }.accessibilityIdentifier("insertMenu")
  }
  private func saveAsMenu(_ key: ToolBarKey) -> some View {
    Menu {
      if key.exportAllowed {
        Button("Copy page as text", systemImage: Icon.name("doc.on.doc")) { copyAsText(.page(activePage)) }
          .accessibilityIdentifier("copyPageTextMenu")
        if vault?.root != nil {
          Button("Save notebook as Markdown", systemImage: Icon.name("doc.text")) {
            saveAsMarkdown()
          }
          .accessibilityIdentifier("saveMarkdownMenu")
        }
      }
      Button("Save as template", systemImage: Icon.name("doc.badge.plus")) {
        saveTemplateSheet = true
      }.disabled(vault == nil)
    } label: {
      Label("Copy or save as", systemImage: Icon.name("doc.on.doc"))
    }.accessibilityIdentifier("saveAsMenu")
  }
  private func documentActions(bookmarked: Bool) -> some View {
    HStack(spacing: 0) {
      Button {
        thumbnails.toggle()
      } label: {
        Symbol("sidebar.left").font(.theme(20)).hitTarget()
      }
      .accessibilityLabel("Pages")
      Button {
        searchVisible.toggle()
      } label: {
        Symbol("magnifyingglass").font(.theme(20)).hitTarget()
      }
      .accessibilityLabel("Search text")
      Button {
        edit { $0.notebook.pages[activePage].bookmarked.toggle() }
      } label: {
        Symbol(bookmarked ? "bookmark.fill" : "bookmark").font(.theme(20))
          .hitTarget()
      }.accessibilityLabel("Bookmark page")
    }
  }
  private var exportButton: some View {
    Button {
      exportSheet = true
    } label: {
      Symbol("square.and.arrow.up").font(.theme(20)).hitTarget()
    }
    .accessibilityLabel("Export").accessibilityIdentifier("exportButton")
  }
  // The saved signature goes to the middle of the page and is selected, so the selection handles
  // move and resize it like any other object. Without a saved one the pad opens first.
  private func addSignature() {
    if let saved = SignatureStore.standard.load() {
      placeSignature(saved)
    } else {
      signaturePad = true
    }
  }
  private func placeSignature(_ signature: Signature) {
    let strokes = SignatureInk.placed(
      signature, in: SignatureInk.placementBox(for: signature, on: page.dimensions))
    edit { $0.notebook.pages[activePage].write(strokes) }
    // The handles of a selection only work with a tool that moves things.
    tool = .lasso
    selection = Set(strokes.map(\.id))
  }
  // Renders off the main actor; the sheet stays up with its progress until the PDF is ready.
  private func startExport() {
    let scope: ExportScope = notebook.pages.count > 1 && exportChoice == .notebook ? .notebook : .page(activePage)
    do {
      let plan = try ExportPlan(scope: scope, notebook: notebook, flattened: exportFinalCopy)
      let title = notebook.title
      exportJob.start(document.package, plan: plan, read: exportReading()) { result in
        exportOutcome = result.map { ($0, plan.fileName(title: title)) }
        exportSheet = false
      }
    } catch {
      exportOutcome = .failure(error)
      exportSheet = false
    }
  }
  // The reading of the handwriting and the scans that goes with an export, if it is wanted.
  private func exportReading() -> ExportJob.Read? {
    guard exportSearchable, let index = vault?.handwriting, index.isOn else { return nil }
    let request = makeTranscriptRequest(.notebook, folder: nil)
    let reader = index.reader
    return { package, progress in
      let kept = await TranscriptJob.keptReadings(request)
      return try await PageReader.layer(of: package, kept: kept, reader: reader, progress: progress)
    }
  }
  private func handOverExport() {
    defer { exportOutcome = nil }
    switch exportOutcome {
    case .success(let (data, name))?:
      exportData = data
      exportName = name
      exportType = .pdf
      exporter = true
    case .failure(let error)?: errorMessage = error.localizedDescription
    case nil: break
    }
  }

  private func tabBar(_ key: TabBarKey) -> some View {
    HStack(spacing: 0) {
      Button {
        if let onBack { onBack() } else { dismiss() }
      } label: {
        Symbol("house").font(.theme(17)).frame(width: 56, height: 40)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain).accessibilityLabel("Documents")

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 0) {
          if key.tabs.isEmpty { Text(key.title).padding(.horizontal, 20).frame(height: 34) }
          ForEach(key.tabs) { tab in
            let title = tab.selected ? key.title : tab.title
            HStack(spacing: 0) {
              Button {
                onSelectTab?(tab.id)
              } label: {
                Label(title, systemImage: Icon.name("book.closed"))
                  .lineLimit(1).padding(.leading, 18).padding(.trailing, onCloseTab == nil ? 18 : 4)
                  .frame(height: 40).contentShape(Rectangle())
              }.buttonStyle(.plain)
              if let onCloseTab {
                Button {
                  onCloseTab(tab.id)
                } label: {
                  Symbol("xmark").font(.theme(11, .bold)).opacity(0.75)
                    .frame(width: 40, height: 40).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Close \(title)")
                  .accessibilityIdentifier("closeTab")
              }
            }
            .background(
              tab.selected ? Color.theme(.toolBarText).opacity(0.2) : .clear, ignoresSafeAreaEdges: []
            )
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9))
          }
        }
      }
      Button {
        quickOpen = true
      } label: {
        // Not the plain glass: that one is the search in this document, right below.
        Symbol("doc.text.magnifyingglass").font(.theme(17)).frame(width: 44, height: 40)
          .contentShape(Rectangle())
      }.buttonStyle(.plain).accessibilityLabel("Open quickly")
        .accessibilityIdentifier("openQuicklyButton").disabled(vault?.root == nil)
      if !key.whiteboard {
        Button {
          templateSheet = true
        } label: {
          Symbol("plus").font(.theme(17)).frame(width: 52, height: 40)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Add page").accessibilityIdentifier(
          "newPageButton")
      }
    }.font(.theme(13, .medium)).foregroundStyle(Color.theme(.toolBarText)).background(
      Color.theme(.tabBar))
  }
  // A selection made by Circle to Lasso hands the page back to the pen once it is dismissed.
  private func returnFromCircleLasso() {
    guard selection.isEmpty, let back = lassoReturnTool, tool == .lasso else { return }
    tool = back
    lassoReturnTool = nil
  }
  private static func icon(for style: PenStyle) -> String {
    switch style {
    case .fountain: "pencil.tip"
    case .ballpoint: "pencil"
    case .brush: "paintbrush.pointed"
    case .pencil: "pencil.line"
    }
  }
  private func switchTool(to item: InkTool) {
    previousTool = tool
    lassoReturnTool = nil
    tool = item
    selection = []
    commitInlineText()
    if item == .elements || item == .image { settings = true }
    // The first time the calculator pen is picked it says what it does.
    if item == .calculator && !calculatorIntroSeen { calculatorIntro = true }
    if item == .calculator { CalculatorCorpusStore.shared.warmUp() }
  }
  private var workspaceActions: WorkspaceActions {
    WorkspaceActions(
      tools: toolbarLayout.visible.map { .init(tool: $0, title: label($0)) },
      selectTool: { item in if tool != item { switchTool(to: item) } },
      toggleEraser: {
        if tool == .eraser {
          tool = previousTool
        } else {
          previousTool = tool
          tool = .eraser
        }
      },
      previousPage: { activePage = max(0, activePage - 1) },
      nextPage: { activePage = min(notebook.pages.count - 1, activePage + 1) },
      addPage: { insertPage(InkGestures.blankPage(matching: page), .after) },
      openQuickly: { quickOpen = true },
      fitToWidth: { fitRequest += 1 },
      zoomBy: { zoomRequest = ZoomRequest(id: zoomRequest.id + 1, factor: $0) },
      canGoBack: activePage > 0,
      canGoForward: activePage < notebook.pages.count - 1)
  }
  // The tools move closer together before they have to scroll. Export is in the ⋯ menu as well, and that
  // one is always there, however narrow the window is and however many tools the bar has.
  private func toolBar(_ key: ToolBarKey) -> some View {
    GeometryReader { geometry in
      let share: Bool = key.exportAllowed && geometry.size.width >= 500
      let pinned: CGFloat = share ? 106 : 60
      let room: CGFloat = geometry.size.width - pinned
      HStack(spacing: 0) {
        ScrollView(.horizontal, showsIndicators: false) { toolRow(key, room: room) }
        HStack(spacing: 2) {
          if share { exportButton }
          documentMenu(key)
        }.buttonStyle(.plain).frame(width: pinned, height: 44, alignment: .leading)
      }
    }.frame(height: 44).foregroundStyle(Color.theme(.toolBarText)).background(
      Color.theme(.toolBar))
  }
  private func toolRow(_ key: ToolBarKey, room: CGFloat) -> some View {
    let needed: CGFloat = CGFloat(toolbarLayout.visible.count) * 52 + 236
    return HStack(spacing: needed <= room ? 8 : 2) {
      documentActions(bookmarked: key.bookmarked)
      Spacer(minLength: 8)
      Divider().frame(height: 24)
      ForEach(toolbarLayout.visible, id: \.self) { item in toolButton(item) }
      RecordingButton(
        recorder: recorder, document: $document, package: recordingPackage, onPlay: startPlayback)
      Spacer(minLength: 8)
    }.buttonStyle(.plain).frame(minWidth: max(0, room - 16)).padding(.leading, 16).frame(height: 44)
  }
  private func toolButton(_ item: InkTool) -> some View {
    Button {
      if tool == item {
        settings.toggle()
      } else {
        switchTool(to: item)
      }
    } label: {
      Symbol(icon(item)).font(.theme(21)).hitTarget(width: 44)
        .foregroundStyle(
          tool == item ? Color.theme(.toolSelectionText) : Color.theme(.toolBarText)
        )
        .background(
          tool == item ? Color.theme(.toolSelection) : .clear,
          in: RoundedRectangle(cornerRadius: .corner(7)))
    }
    .help(label(item)).accessibilityLabel(label(item))
    .popover(
      isPresented: Binding(get: { settings && tool == item }, set: { settings = $0 })
    ) {
      ScrollView { toolSettings.padding(22) }
        .adaptiveWidth(320).frame(maxHeight: 640)
    }
  }
  private func undoRedoButtons(_ key: QuickBarKey) -> some View {
    HStack(spacing: 12) {
      Button {
        undo()
      } label: {
        Symbol("arrow.uturn.backward").font(.theme(19)).hitTarget(width: 42)
      }.disabled(!key.canUndo).help("Undo").accessibilityLabel("Undo").keyboardShortcut(
        "z", modifiers: .command)
      Button {
        redo()
      } label: {
        Symbol("arrow.uturn.forward").font(.theme(19)).hitTarget(width: 42)
      }.disabled(!key.canRedo).help("Redo").accessibilityLabel("Redo").keyboardShortcut(
        "z", modifiers: [.command, .shift])
    }
  }
  private func rulerButton(_ key: QuickBarKey) -> some View {
    Button {
      rulerShown.toggle()
    } label: {
      Symbol("ruler").font(.theme(18)).hitTarget()
        .background(
          key.ruler ? Color.theme(.secondaryAccent).opacity(0.35) : .clear,
          in: RoundedRectangle(cornerRadius: .corner(7)))
    }
    .accessibilityLabel(tr("Ruler"))
    .accessibilityValue(key.ruler ? tr("On") : tr("Off"))
    .accessibilityIdentifier("rulerButton")
  }
  private func contextualToolBar(_ key: QuickBarKey, spacing: Double = 12) -> some View {
    HStack(spacing: spacing) {
      if undoRedoPosition == .left { undoRedoButtons(key) }

      if [.pen, .highlighter, .shapes, .calculator].contains(tool) {
        Divider().frame(height: 24)
        if tool != .calculator && !Device.isMac { rulerButton(key) }
        if tool == .shapes {
          Button {
            shapesPalette.toggle()
          } label: {
            Group {
              if let preset = key.shapePreset {
                ShapeIcon(kind: preset.kind, equalSides: preset.equalSides,
                  ink: InkColor(Color.theme(.quickBarText)))
              } else {
                Symbol("scribble").font(.theme(18))
              }
            }.frame(width: 26, height: 26).hitTarget(width: 46)
              .background(Color.theme(.quickBarText).opacity(0.2), in: RoundedRectangle(cornerRadius: .corner(7)))
          }
          .accessibilityLabel(tr("Shape: \(key.shapePreset?.title ?? tr("Freehand"))"))
          .popover(isPresented: $shapesPalette) {
            ShapePalette(selection: $shapePreset, onNote: { shapesPalette = false; noteArmed = true }) {
              shapesPalette = false
            }
              .presentationCompactAdaptation(.popover)
          }
          Button {
            fillShapes.toggle()
          } label: {
            Symbol(key.fillShapes ? "square.fill" : "square").font(.theme(18)).hitTarget()
          }.accessibilityLabel(key.fillShapes ? "Fill on" : "Fill off")
        }
        if tool == .pen {
          ForEach(PenStyle.allCases, id: \.self) { style in
            Button {
              penStyle = style
            } label: {
              Symbol(Self.icon(for: style))
              .font(.theme(18)).hitTarget(width: 38)
              .background(
                penStyle == style ? Color.theme(.secondaryAccent).opacity(0.35) : .clear,
                in: RoundedRectangle(cornerRadius: .corner(7)))
            }.accessibilityLabel(style.accessibilityName)
          }
        }
        Divider().frame(height: 24)
        QuickColorRow(color: colorBinding, accent: accent)
        Divider().frame(height: 24)
        QuickWidthRow(
          slots: widthSlots, width: widthBinding,
          range: tool == .highlighter ? 6...40 : 0.5...12, color: color,
          highlighter: tool == .highlighter)
      } else if tool == .laser {
        Divider().frame(height: 24)
        QuickColorRow(color: colorBinding, accent: accent, palette: QuickPalette.laser)
      } else if tool == .tape {
        Divider().frame(height: 24)
        tapeQuickControls(key)
        Divider().frame(height: 24)
        QuickColorRow(color: colorBinding, accent: accent, palette: QuickPalette.tape)
        Divider().frame(height: 24)
        QuickWidthRow(
          slots: widthSlots, width: widthBinding, range: 8...48, color: color, highlighter: true)
      } else if tool == .eraser {
        ForEach(EraserMode.allCases, id: \.self) { mode in
          Button {
            eraserMode = mode
          } label: {
            Text(mode.title).padding(.horizontal, 10).frame(height: 44)
              .contentShape(Rectangle())
          }.foregroundStyle(
            eraserMode == mode ? Color.theme(.secondaryAccent) : Color.theme(.quickBarText))
        }
      } else if tool == .lasso {
        Toggle("Ink", isOn: $selectInk)
        Toggle("Images", isOn: $selectImages)
        Toggle("Text", isOn: $selectTexts)
      }
      if undoRedoPosition == .right {
        if [.pen, .highlighter, .shapes, .calculator, .tape, .eraser, .lasso].contains(tool) {
          Divider().frame(height: 24)
        }
        undoRedoButtons(key)
      }
    }.buttonStyle(.plain).font(.theme(16)).foregroundStyle(Color.theme(.quickBarText))
      .padding(.horizontal, 14).frame(height: 44)
      .background(Color.theme(.quickBar), in: Capsule())
      .overlay(Capsule().stroke(Color.theme(.quickBarOutline)))
      .fixedSize(horizontal: true, vertical: false)
  }
  // Whether a strip on the page being read still hides something.
  private var pageHasCoveredTape: Bool { page.strokes.contains(where: \.isCover) }
  private var pageHasTape: Bool { page.strokes.contains(where: \.isTape) }
  @ViewBuilder private func tapeQuickControls(_ key: QuickBarKey) -> some View {
    Button {
      straightTape.toggle()
    } label: {
      Symbol("line.diagonal").font(.theme(18)).hitTarget(width: 38)
        .background(
          straightTape ? Color.theme(.secondaryAccent).opacity(0.35) : .clear,
          in: RoundedRectangle(cornerRadius: .corner(7)))
    }
    .accessibilityLabel(tr("Straight tape")).accessibilityAddTraits(straightTape ? .isSelected : [])
    .accessibilityIdentifier("straightTape")
    Button {
      tapePatterns.toggle()
    } label: {
      TapeSwatch(pattern: tapePattern, color: color).frame(width: 30, height: 16)
        .hitTarget(width: 46)
    }
    .accessibilityLabel(tr("Tape pattern: \(tapePattern.title)"))
    .accessibilityIdentifier("tapePatternButton")
    .popover(isPresented: $tapePatterns) {
      TapePatternPicker(selection: $tapePattern, color: color) { tapePatterns = false }
        .padding(14).presentationCompactAdaptation(.popover)
    }
    // One tap starts a round of asking yourself, another one shows every answer.
    Button {
      setTapes(revealed: pageHasCoveredTape)
    } label: {
      Symbol(key.coveredTapeOnPage || !key.tapeOnPage ? "eye" : "eye.slash").font(.theme(18))
        .hitTarget(width: 38)
    }
    .disabled(!key.tapeOnPage).opacity(key.tapeOnPage ? 1 : 0.4)
    .accessibilityLabel(
      key.coveredTapeOnPage || !key.tapeOnPage ? tr("Reveal all tape") : tr("Cover all tape"))
    .accessibilityIdentifier("toggleAllTape")
  }
  @ViewBuilder private var toolSettings: some View {
    VStack(alignment: .leading, spacing: 16) {
      if tool != .elements { Text(label(tool)).font(.theme(.headline)) }
      switch tool {
      case .pen:
        Picker("Pen style", selection: $penStyle) {
          ForEach(PenStyle.allCases, id: \.self) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented)
        if penStyle == .fountain {
          PenTipSettings(
            sharpness: $tipSharpness, pressure: $tipPressure, flatness: $tipFlatness,
            varyWithSpeed: $thicknessBySpeed, color: color, width: width)
        }
        DraftSlider(title: "Stroke stabilization", value: $stabilization)
        PointSlider(title: "Thickness", value: widthBinding, range: 0.5...12)
        ColorPicker("Custom color", selection: $customColor).onChange(of: customColor) {
          color = convertColor(customColor)
        }
        TextField("Hex color, e.g. #265DD4", text: $hexColor).onSubmit {
          if let parsed = InkColor(hex: hexColor) { color = parsed }
        }
        Stepper(
          "Preset 1: \(firstWidth.pointLabel) pt", value: $firstWidth, in: 0.5...12, step: 0.1)
        Stepper(
          "Preset 2: \(secondWidth.pointLabel) pt", value: $secondWidth, in: 0.5...12, step: 0.1)
        Stepper(
          "Preset 3: \(thirdWidth.pointLabel) pt", value: $thirdWidth, in: 0.5...12, step: 0.1)
      case .eraser:
        Picker("Mode", selection: $eraserMode) {
          ForEach(EraserMode.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Toggle("Erase highlighter only", isOn: $highlighterOnly)
        Toggle("Auto-deselect", isOn: $autoDeselect)
        PointSlider(title: "Radius", value: widthBinding, range: 0.1...40)
      case .laser:
        Text("A light on the paper. It is never saved, never written into the page and never exported.")
          .font(.theme(.callout))
      case .calculator:
        Text("Write a calculation and end it with =. The answer is written next to it.")
          .font(.theme(.callout))
        Button("How it works") {
          settings = false
          calculatorIntro = true
        }.accessibilityIdentifier("calculatorHowItWorks")
        PointSlider(title: "Thickness", value: widthBinding, range: 0.5...12)
        ColorPicker("Custom color", selection: $customColor).onChange(of: customColor) {
          color = convertColor(customColor)
        }
        TextField("Hex color, e.g. #265DD4", text: $hexColor).onSubmit {
          if let parsed = InkColor(hex: hexColor) { color = parsed }
        }
      case .highlighter:
        Toggle("Draw straight lines", isOn: $straightHighlight)
        PointSlider(title: "Width", value: widthBinding, range: 6...40)
      case .tape:
        Text("Draw a strip over what you want to hide. Tap a strip to peel it back, and tap it again to cover it.")
          .font(.theme(.callout))
        Toggle("Straight tape", isOn: $straightTape)
        TapePatternPicker(selection: $tapePattern, color: color)
        PointSlider(title: "Width", value: widthBinding, range: 8...48)
        Divider()
        menuRow("Reveal all tape on this page", "eye", disabled: !pageHasCoveredTape) {
          setTapes(revealed: true)
        }
        menuRow(
          "Cover all tape on this page", "eye.slash",
          disabled: !page.strokes.contains { $0.tape?.revealed == true }
        ) { setTapes(revealed: false) }
        menuRow(
          "Remove all tape on this page", "trash", role: .destructive, disabled: !pageHasTape
        ) {
          settings = false
          edit { $0.notebook.pages[activePage].removeTapes() }
        }
      case .shapes:
        Toggle("Fill closed shapes", isOn: $fillShapes)
        if fillShapes {
          DraftSlider(title: "Fill opacity", value: $shapeFillOpacity)
        }
        Text("Draw a line, rectangle or circle. Closed strokes snap to geometric shapes.").font(
          .callout)
      case .lasso:
        Toggle("Handwriting", isOn: $selectInk)
        Toggle("Images", isOn: $selectImages)
        Toggle("Text boxes", isOn: $selectTexts)
        Text("Circle content to select it, then use the selection menu.").font(.theme(.callout))
      case .image:
        Text("Insert image from").font(.theme(.headline))
        Button("Files") {
          settings = false
          importType = .image
          presentImporter()
        }
        Button("Photo library") {
          settings = false
          photoLibrary = true
        }
        #if os(iOS)
          if CameraCapture.isAvailable {
            Button("Take photo") {
              settings = false
              cameraSheet = true
            }
          }
        #endif
        Divider()
        Button("Cancel") { settings = false }
      case .text: Text("Tap the page to type a text box.")
      case .elements:
        ElementPicker(
          library: elements,
          onSelect: { choice in
            sticker = choice
            settings = false
          }, onError: { errorMessage = $0 })
      case .readOnly: Text("Drawing is locked. Use the scroll view to read your pages.")
      }
    }
  }
  private var pageSidebar: some View {
    ScrollView {
      LazyVStack(spacing: 18) {
        if let outline = notebook.outline, !outline.isEmpty {
          OutlineSidebarList(
            entries: outline, pages: notebook.pages, current: activePage,
            onOpen: { activePage = $0 }, onChange: { outlineEdit($0) }
          )
          Divider()
        }
        ForEach(Array(notebook.pages.enumerated()), id: \.element.id) { index, p in
          Button {
            activePage = index
          } label: {
            VStack(spacing: 8) {
              Canvas { context, size in
                context.withCGContext { c in
                  c.scaleBy(x: size.width / p.dimensions.x, y: size.width / p.dimensions.x)
                  PageRenderer.render(p, assets: document.package.assets, in: c)
                }
              }.frame(width: 112, height: 112 * p.dimensions.y / p.dimensions.x).background(.white)
                .overlay(
                  Rectangle().stroke(
                    index == activePage ? accent : Color.gray.opacity(0.25),
                    lineWidth: index == activePage ? 2 : 1))
              HStack {
                Text("\(index + 1)")
                if p.bookmarked { Symbol("bookmark.fill") }
              }.font(.theme(.caption))
            }
          }.buttonStyle(.plain).accessibilityLabel(tr("Page \(index + 1)"))
            .accessibilityAddTraits(index == activePage ? .isSelected : [])
            .accessibilityIdentifier("pageThumbnail-\(index)").contextMenu {
              Button("Insert page after") {
                edit { $0.notebook.pages.insert(InkGestures.blankPage(matching: p), at: index + 1) }
                activePage = index + 1
              }
              Button("Duplicate page") {
                let copy = InkGestures.duplicatePage(p)
                edit { $0.notebook.insertPageCopy(copy, after: index) }
                activePage = index + 1
              }
              Button(
                isOutlined(p) ? "Remove from outline" : "Add page to outline",
                systemImage: Icon.name("list.bullet.indent")
              ) { toggleOutline(index) }
              Button("Move earlier") {
                edit { $0.notebook.pages.swapAt(index, index - 1) }
                activePage = index - 1
              }.disabled(index == 0)
              Button("Move later") {
                edit { $0.notebook.pages.swapAt(index, index + 1) }
                activePage = index + 1
              }.disabled(index == notebook.pages.count - 1)
              Button(p.bookmarked ? "Remove bookmark" : "Bookmark") {
                edit { $0.notebook.pages[index].bookmarked.toggle() }
              }
              Button("Delete page", role: .destructive) {
                edit { $0.notebook.pages.remove(at: index) }
                activePage = min(activePage, notebook.pages.count - 1)
              }.disabled(notebook.pages.count == 1)
            }
        }
      }.padding(20)
    }.frame(width: Self.sidebarWidth).background(Color.theme(.surface))
      .accessibilityIdentifier("pageSidebar")
  }
  private static let sidebarWidth: CGFloat = 160
  // The page a canvas acts on becomes the current one. Writing on the blank page after the last one
  // makes it a page of the notebook first. False when there is no such page (any more).
  private func reach(_ index: Int) -> Bool {
    if index == notebook.pages.count, let next = trailingPage {
      trailingPage = nil
      appendPage(next)
    }
    guard notebook.pages.indices.contains(index) else { return false }
    if activePage != index { activePage = index }
    return true
  }
  // Plays a recording over the page. Not while recording: the microphone and the playback session
  // cannot both be used, so the list says so and this refuses too.
  private func startPlayback(_ recording: Recording) {
    guard !recorder.isActive else { return }
    player.load(recording, in: recordingPackage)
    guard !player.failed else {
      playbackFailed = true
      return
    }
    playbackDimmed = tracker.begin(recording)
    player.togglePlaying()
  }
  // Kept out of `pageView`: one expression holding every canvas callback is too big for the type checker.
  private func canvasConfiguration(
    _ p: Page, index: Int, boardHeight: Double?, viewScale: Double
  ) -> CanvasConfiguration {
      CanvasConfiguration(
        page: displayPage(p, index: index), assets: document.package.assets,
        tool: tool == .calculator ? .pen : tool,
        color: color, width: width, style: tool == .calculator ? .ballpoint : penStyle,
        pencilOnly: pencilOnly, selection: index == activePage ? selection : [],
        onStroke: { stroke in
          guard reach(index) else { return }
          let s = stroke
          if tool == .shapes {
            selection = s.tool == .shapes ? [s.id] : []
          }
          let scribble = tool == .pen && s.tool == .pen && scratchToErase ? s.samples.map(\.point) : nil
          var certainty: InkGestures.ScratchOutcome.Certainty?
          edit { package in
            // Judge the scribble against the page as it is now, not the snapshot this closure
            // captured: two quick scribbles would otherwise both start from the same old page
            // and the second would bring back what the first had erased.
            let current = package.notebook.pages[index].strokes
            if let scribble,
              let outcome = InkGestures.scratchOutcome(
                scribble, strokes: current, locked: package.notebook.pages[index].coveredStrokeIDs)
            {
              package.notebook.pages[index].strokes = outcome.strokes
              certainty = outcome.certainty
            } else {
              // Ink that starts on an open sticky note is written on it: it moves and folds with it.
              package.notebook.pages[index].write([s])
            }
          }
          // Whatever is written while a recording runs is marked with the moment it was written.
          recorder.noteStrokes([s.id])
          if let certainty, scribbleHintMode.shows(for: certainty) {
            scribbleHint = ScribbleHint(
              page: index, stroke: s, revision: document.package.notebook.revision)
          }
          if s.calculator { requestCalculation(after: s, pageIndex: index) }
        },
        onGesture: { points in
          guard reach(index) else { return }
          if tool == .eraser {
            edit { package in
              let before = package.notebook.pages[index].strokes
              let after = Editing.erase(
                strokes: before, along: points,
                radius: max(8, width), mode: eraserMode, highlighterOnly: highlighterOnly,
                covered: package.notebook.pages[index].coveredStrokeIDs)
              package.notebook.pages[index].strokes = after
              // Pieces of writing that was recorded still appear at its moment, not from the start, and a link
              // stays on what is left of its word.
              if recorder.isActive || package.notebook.recordings?.isEmpty == false
                || package.notebook.pages[index].links != nil
              {
                let cut = StrokePieces(from: before, to: after)
                package.notebook.pages[index].carryLinks(cut)
                package.notebook.carryMarks(cut)
                recorder.noteCut(cut)
              }
            }
            if autoDeselect { tool = previousTool == .eraser ? .pen : previousTool }
          } else if let tapped = points.first, tapExtent(points) < 10 / viewScale {
            selectObject(at: tapped, on: p, viewScale: viewScale)
          } else {
            selection = InkGestures.lassoSelection(
              page: p.uncoveredView, polygon: points,
              bounds: boardHeight == nil
                ? Rect(x: 0, y: 0, width: p.dimensions.x, height: p.dimensions.y)
                : PageRenderer.contentBounds(p),
              ink: selectInk, images: selectImages, texts: selectTexts)
          }
        },
        onTap: { point in
          // During playback a tap on a stroke that was written in the recording jumps to its moment.
          if tracker.recording != nil,
            let stroke = InkGestures.objectID(at: point, page: p, tolerance: 10 / viewScale),
            let seconds = tracker.moment(of: stroke)
          {
            player.seek(to: seconds)
            return
          }
          guard reach(index) else { return }
          insertPoint = point
          if noteArmed {
            noteArmed = false
            edit {
              $0.notebook.pages[index].addNote(
                StickyNote.at(point, on: boardHeight == nil ? p.dimensions : nil))
            }
            return
          }
          if tapNote(at: point, pageIndex: index, page: p, tolerance: 8 / viewScale) { return }
          // A tap on a check box ticks it, unless the tool is one that writes.
          if [.readOnly, .text, .lasso].contains(tool),
            toggleCheckBox(at: point, pageIndex: index, tolerance: 14 / viewScale)
          {
            return
          }
          // Reading is when tape is used: a tap peels a strip back, anywhere else it follows a link.
          if tool == .readOnly, !toggleTape(at: point, pageIndex: index, tolerance: 8 / viewScale) {
            followLink(at: point, on: p)
          }
          if tool == .tape { toggleTape(at: point, pageIndex: index, tolerance: 8 / viewScale) }
          if tool == .calculator { openCalculation(at: point, on: p, tolerance: 10 / viewScale) }
          if tool == .lasso { selectObject(at: point, on: p, viewScale: viewScale) }
          if tool == .shapes {
            let id = InkGestures.objectID(at: point, page: p, tolerance: 9 / viewScale, shapesOnly: true)
            selection = id.map { [$0] } ?? []
          }
          if tool == .text {
            // A tap beside a selected text box first lets go of it; the next one starts a new box.
            if selection.isEmpty { beginInlineText(at: point, on: p) } else { selection = [] }
          }
          if tool == .image {
            if let image = p.images.last(where: { $0.contains(point) }) {
              selection = [image.id]
            } else {
              selection = []
              importType = .image
              presentImporter()
            }
          }
          if tool == .elements { insertSticker(point) }
        }, viewport: boardHeight == nil ? nil : boardViewport,
        onViewportChange: { boardViewport = $0 },
        onTranslateSelection: { delta in
          guard reach(index) else { return }
          edit { package in
            package.notebook.pages[index] = InkGestures.translate(
              package.notebook.pages[index], ids: selection, by: delta)
          }
        },
        onTransformSelection: { transform in
          guard reach(index) else { return }
          edit { package in
            package.notebook.pages[index] = InkGestures.transform(
              package.notebook.pages[index],
              ids: selection, by: transform)
          }
        },
        onSelectionMenu: { point in
          if [.text, .lasso].contains(tool), toggleCheckBox(at: point, pageIndex: index, tolerance: 14 / viewScale) {
            return
          }
          // A tap on a selected text box edits it, like a second tap in Goodnotes.
          if tool == .text, selection.count == 1, let id = selection.first,
            let box = document.package.notebook.pages[index].texts.first(where: { $0.id == id })
          {
            activePage = index
            editInline(box)
          } else {
            selectionMenuPresented = true
          }
        },
        onLongPress: { point in
          // A bar with nothing to paste only gets in the way of the pen.
          guard !(clipboard.isEmpty && clipboardImages.isEmpty && clipboardTexts.isEmpty && clipboardNotes.isEmpty) else {
            return false
          }
          activePage = index
          pasteSpot = (index, point)
          return true
        },
        onLoopHold: circleToLasso && tool == .pen
          ? { point in
            guard reach(index) else { return false }
            // Judged against the page as it is now, like a scribble.
            let current = document.package.notebook.pages[index]
            guard
              let target = InkGestures.loopSelection(
                at: point, page: current, tolerance: 14 / viewScale,
                bounds: boardHeight == nil
                  ? Rect(x: 0, y: 0, width: current.dimensions.x, height: current.dimensions.y)
                  : PageRenderer.contentBounds(current),
                ink: selectInk, images: selectImages, texts: selectTexts)
            else { return false }
            activePage = index
            edit { $0.notebook.pages[index].strokes.removeAll { $0.id == target.loop } }
            previousTool = tool
            lassoReturnTool = tool
            tool = .lasso
            selection = target.selection
            return true
          } : nil,
        onSelectObject: { id in
          activePage = index
          // A box that is still being edited is committed first, then the new one is selected.
          commitInlineText()
          selection = [id]
        },
        onTouchDown: {
          calculator.penWentDown()
          if pasteSpot != nil { pasteSpot = nil }
          if scribbleHint != nil { scribbleHint = nil }
        },
        onPencilDetected: { if !pencilOnly { pencilOnly = true } },
        onPencilAction: { action in
          switch action {
          case .switchEraser:
            if tool == .eraser {
              tool = previousTool
            } else {
              previousTool = tool
              tool = .eraser
            }
          case .switchPrevious:
            (tool, previousTool) = (previousTool, tool)
          case .showPalette:
            settings.toggle()
          }
        },
        // On iPad the document view watches for the pull; the Mac test host leaves it to the canvas.
        onAppendPage: Self.canvasPullsToAddPages && boardHeight == nil && !horizontal && !infinite
          && index == notebook.pages.count - 1
          ? {
            let next = InkGestures.blankPage(matching: p)
            appendPage(next)
          } : nil,
        onPagePull: { pagePullProgress = $0 }, horizontalPages: horizontal,
        holdToShape: holdToShape && tool != .calculator,
        scribblePreview: scratchToErase && tool != .calculator, gpuInk: gpuInk,
        eraserMode: eraserMode, highlighterOnly: highlighterOnly,
        searchHighlights: searchVisible
          ? documentSearch.results.first(where: { $0.pageID == p.id })?.highlights ?? [] : [],
        tip: PenTip(
          sharpness: tipSharpness, pressure: tipPressure, flatness: tipFlatness,
          varyWithSpeed: thicknessBySpeed ? nil : false),
        stabilization: stabilization, shapePreset: tool == .shapes ? shapePreset : nil,
        fillShapes: tool == .shapes && fillShapes, shapeFillOpacity: shapeFillOpacity,
        snapShapes: snapShapes,
        straightHighlight: tool == .highlighter && straightHighlight,
        calculator: tool == .calculator,
        calculatorActivities: calculator.activities.filter { $0.pageID == p.id },
        tapePattern: tapePattern, straightTape: straightTape,
        laserColor: InkColor(hex: laserColorHex) ?? .red)
  }
  private func pageView(
    _ p: Page, index: Int, availableWidth: Double, availableHeight: Double? = nil,
    boardHeight: Double? = nil
  )
    -> some View
  {
    let (w, viewScale) = pageMetrics(
      p, availableWidth: availableWidth, availableHeight: availableHeight, boardHeight: boardHeight)
    return VStack(spacing: 10) {
      NativeCanvas(
        configuration: canvasConfiguration(p, index: index, boardHeight: boardHeight, viewScale: viewScale))
      .accessibilityElement()
      .accessibilityLabel("Drawing canvas")
      .accessibilityIdentifier("drawingCanvas")
      .accessibilityValue(CanvasConfiguration.accessibilitySummary(of: p))
      .overlay(alignment: .topLeading) {
        selectionBar(p, index: index, pageWidth: w, boardHeight: boardHeight, scale: viewScale)
      }
      .overlay(alignment: .topLeading) {
        pasteBar(index: index, pageWidth: w, boardHeight: boardHeight, scale: viewScale, page: p)
      }
      .overlay(alignment: .topLeading) {
        LinkMarkerLayer(
          links: p.links ?? [], rects: LinkRectCache.shared.rects(for: p, revision: notebook.revision),
          scale: viewScale,
          offset: boardHeight == nil ? Point(0, 0) : boardViewport.offset,
          onFollow: { followUserLink($0) })
      }
      .overlay(alignment: .top) {
        if index == activePage, linkReturn != nil {
          LinkBackPill { goBackFromLink() }.padding(.top, 12)
        }
      }
      .overlay(alignment: .topLeading) {
        if index == activePage, inlineText != nil {
          InlineTextEditor(
            draft: Binding(
              get: { inlineText ?? InlineText(origin: Point(0, 0), size: 20, width: 220, color: .ink) },
              set: { inlineText = $0 }),
            scale: viewScale, offset: boardHeight == nil ? Point(0, 0) : boardViewport.offset,
            pageWidth: boardHeight == nil ? p.dimensions.x : nil, onDone: { commitInlineText() },
            onDelete: { discardInlineText() }, onMore: { moreTextOptions() })
        }
      }
      .dropDestination(for: URL.self) { urls, location in
        guard let url = urls.first else { return false }
        activePage = index
        insertPoint =
          boardHeight == nil
          ? Point(location.x * p.dimensions.x / w, location.y * p.dimensions.x / w)
          : boardViewport.documentPoint(Point(location.x, location.y))
        importType = .image
        importFile(.success(url))
        return true
      }
      .frame(width: w, height: boardHeight ?? (w * p.dimensions.y / p.dimensions.x))
      // The shadow belongs to a plain sheet behind the page, not to the page: on the page it made
      // Core Animation render the whole page (tiles, overlay, the live ink) offscreen again for
      // every frame of ink, scroll and zoom, just to find its outline.
      .background {
        Rectangle().fill(.white).shadow(
          color: Color.black.opacity(infinite ? 0 : 0.10), radius: infinite ? 0 : 6, y: 2)
      }
    }.id(p.id)
  }
  // The width a page is drawn at and the scale from page units to that width.
  private func pageMetrics(
    _ p: Page, availableWidth: Double, availableHeight: Double?, boardHeight: Double?
  ) -> (width: Double, viewScale: Double) {
    let fittedWidth =
      availableHeight.map { max(120, ($0 - 80) * p.dimensions.x / p.dimensions.y) } ?? 780
    let w =
      boardHeight == nil
      ? max(120, min(availableWidth - 56, fittedWidth)) * zoom : availableWidth
    return (w, boardHeight == nil ? w / p.dimensions.x : boardViewport.scale)
  }
  // Everything `pageView` reads for a page of the notebook view, so the view can tell whether the
  // page has to be drawn again (`PageViewState`).
  private func pageViewState(
    _ p: Page, index: Int, availableWidth: Double, availableHeight: Double
  ) -> PageViewState {
    let (w, viewScale) = pageMetrics(
      p, availableWidth: availableWidth, availableHeight: availableHeight, boardHeight: nil)
    let active = index == activePage
    return PageViewState(
      canvas: canvasConfiguration(p, index: index, boardHeight: nil, viewScale: viewScale),
      overlays: PageViewState.Overlays(
        index: index, width: w, viewScale: viewScale, interactive: index < notebook.pages.count,
        infinite: infinite, active: active, documentZoom: documentZoom,
        pasteSpot: pasteSpot.flatMap { $0.index == index ? $0.point : nil },
        canPaste: !(clipboard.isEmpty && clipboardImages.isEmpty && clipboardTexts.isEmpty && clipboardNotes.isEmpty),
        inlineText: active ? inlineText : nil,
        popoverOpen: active && (selectionPalette || selectionMenuPresented),
        linkBack: active && linkReturn != nil))
  }
  private var lastPageHasContent: Bool {
    InkGestures.blankPageNeeded(after: notebook.pages) != nil
  }
  // Infinite mode keeps one blank page below the writing at all times. It is added outside the
  // undo history so undoing a stroke never leaves the user at a visible "page break".
  private func ensureBlankTrailingPage() {
    guard infinite, notebook.kind != .whiteboard,
      let next = InkGestures.blankPageNeeded(after: notebook.pages)
    else { return }
    document.package.notebook.pages.append(next)
    document.package.notebook.revision += 1
  }
  private func refreshTrailingPage() {
    guard horizontal, pullToAddPage, notebook.kind != .whiteboard, let last = notebook.pages.last
    else {
      trailingPage = nil
      return
    }
    let next = InkGestures.blankPage(matching: last)
    trailingPage = next
  }
  // The pages of an installed template, where the reader chose to put them.
  private func addPages(of template: NotebookPackage, _ position: PageInsertion) {
    var first: Int?
    let current = activePage
    edit { first = try? $0.insertPages(of: template, after: position.following(current: current)) }
    if let first { activePage = first }
  }
  // A new page where the reader is: between two pages of a PDF as well as after the last one.
  private func insertPage(_ next: Page, _ position: PageInsertion) {
    var index = 0
    let current = activePage
    edit { index = $0.notebook.insertPage(next, position, current: current) }
    activePage = index
  }
  private func appendPage(_ next: Page) {
    edit { $0.notebook.pages.append(next) }
    activePage = notebook.pages.count - 1
  }
  private func displayPage(_ page: Page, index: Int) -> Page {
    var result = page
    if index == activePage, let id = inlineText?.id { result.texts.removeAll { $0.id == id } }
    // Ink that the recording has not reached yet is faded while it plays.
    if !playbackDimmed.isEmpty {
      for i in result.strokes.indices where playbackDimmed.contains(result.strokes[i].id) {
        result.strokes[i].color = result.strokes[i].color.faded(by: 0.75)
      }
    }
    return result
  }
  private func menuRow(
    _ title: LocalizedStringKey, _ symbol: String, role: ButtonRole? = nil, disabled: Bool = false,
    action: @escaping () -> Void
  ) -> some View {
    Button(role: role) {
      action()
    } label: {
      Label { Text(title) } icon: { Symbol(symbol) }.frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        .contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.4 : 1)
  }
  private var selectedStrokes: [Stroke] { page.strokes.filter { selection.contains($0.id) } }
  private var selectionColor: InkColor {
    if let stroke = selectedStrokes.first {
      return stroke.shape?.kind.isSticker == true && stroke.fillOpacity == 1
        ? (stroke.fillColor ?? stroke.color) : stroke.color
    }
    return page.texts.first { selection.contains($0.id) }?.color ?? color
  }
  private var selectionColorBinding: Binding<InkColor> {
    Binding(get: { selectionColor }, set: { recolorSelection($0) })
  }
  private var selectionWidthBinding: Binding<Double> {
    Binding(
      get: { selectedStrokes.first?.width ?? penWidth },
      set: { value in
        edit(coalescing: "selectionWidth") { p in
          for i in p.notebook.pages[activePage].strokes.indices
          where selection.contains(p.notebook.pages[activePage].strokes[i].id) {
            p.notebook.pages[activePage].strokes[i].width = value
          }
        }
      })
  }
  private var selectionFill: Int {
    guard let stroke = selectedStrokes.first(where: \.isClosedShape) else {
      return 0
    }
    return stroke.fillColor == nil ? 0 : stroke.fillOpacity == 1 ? 2 : 1
  }
  private var selectionFillOpacity: Binding<Double> {
    Binding(
      get: { selectedStrokes.first { $0.isClosedShape && $0.fillColor != nil }?.fillOpacity ?? 0.2 },
      set: { value in
        edit(coalescing: "selectionFillOpacity") { p in
          for i in p.notebook.pages[activePage].strokes.indices
          where selection.contains(p.notebook.pages[activePage].strokes[i].id)
            && p.notebook.pages[activePage].strokes[i].isClosedShape
            && p.notebook.pages[activePage].strokes[i].fillColor != nil
          {
            p.notebook.pages[activePage].strokes[i].fillOpacity = value > 0 ? value : nil
            if value == 0 { p.notebook.pages[activePage].strokes[i].fillColor = nil }
          }
        }
      })
  }
  private var selectionActions: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 2) {
        Text("\(selection.count) selected").font(.theme(.caption)).foregroundStyle(.secondary)
          .padding(.bottom, 4)
        if selectedStrokes.contains(where: { $0.shape != nil || $0.tool == .shapes }) {
          PointSlider(title: "Line width", value: selectionWidthBinding, range: 0.5...20)
            .padding(.vertical, 4)
          if selectedStrokes.contains(where: \.isClosedShape) {
            Picker(
              "Fill",
              selection: Binding(get: { selectionFill }, set: { setSelectionFill($0) })
            ) {
              Text("No fill").tag(0)
              Text("Light").tag(1)
              Text("Solid").tag(2)
            }.pickerStyle(.segmented).padding(.vertical, 4)
            if selectionFill != 0 {
              DraftSlider(title: "Fill opacity", value: selectionFillOpacity).padding(.vertical, 4)
            }
          }
          Divider().padding(.vertical, 4)
        }
        if selection.count == 1, let box = page.texts.first(where: { selection.contains($0.id) }),
          box.calculation != nil
        {
          menuRow("Edit calculation", "plus.forwardslash.minus") {
            selectionMenuPresented = false
            editCalculation(box)
          }
          Divider().padding(.vertical, 4)
        }
        menuRow("Cut", "scissors") {
          copySelection()
          deleteSelection()
          selectionMenuPresented = false
        }
        if selectedStrokes.contains(where: Handwriting.isWriting) {
          menuRow("Convert to text", "text.viewfinder") {
            selectionMenuPresented = false
            convertRequest = ConvertRequest(page: page.strokes, selection: selection)
          }
        }
        menuRow("Copy", "doc.on.doc") { copySelection() }
        menuRow(
          "Paste", "doc.on.clipboard",
          disabled: clipboard.isEmpty && clipboardImages.isEmpty && clipboardTexts.isEmpty && clipboardNotes.isEmpty
        ) {
          paste()
          selectionMenuPresented = false
        }
        menuRow("Duplicate", "plus.square.on.square") {
          copySelection()
          paste()
          selectionMenuPresented = false
        }
        Divider().padding(.vertical, 4)
        menuRow("Bring to front", "square.3.layers.3d.top.filled") { reorderSelection(toFront: true) }
        menuRow("Send to back", "square.3.layers.3d.bottom.filled") {
          reorderSelection(toFront: false)
        }
        Divider().padding(.vertical, 4)
        menuRow("Link", "link") {
          startLink()
          selectionMenuPresented = false
        }
        menuRow("Save as element", "star.square") {
          elementName = tr("Element \(elements.clips.count + 1)")
          selectionMenuPresented = false
          saveElementSheet = true
        }
        if !ManagedSettings.shared.exportDisabled {
          menuRow("Screenshot", "camera.viewfinder") {
            do {
              exportData = try PageRenderer.screenshot(
                page, assets: document.package.assets, bounds: selectionBounds())
              exportType = .png
              exportName = nil
              exporter = true
            } catch { errorMessage = error.localizedDescription }
          }
        }
        menuRow("Deselect", "xmark.circle") {
          selection = []
          selectionMenuPresented = false
        }
        menuRow("Delete", "trash", role: .destructive) {
          deleteSelection()
          selectionMenuPresented = false
        }
      }
    }
    .padding(14).adaptiveWidth(270).frame(maxHeight: 520)
    .foregroundStyle(.primary)
    .onChange(of: selection) { if selection.isEmpty { selectionMenuPresented = false } }
  }
  @ViewBuilder private func selectionBar(
    _ p: Page, index: Int, pageWidth w: Double, boardHeight: Double?, scale: Double
  ) -> some View {
    if index == activePage, !selection.isEmpty,
      let b = InkGestures.selectionBounds(page: p, ids: selection)
    {
      let offset = boardHeight == nil ? Point(0, 0) : boardViewport.offset
      let height = boardHeight ?? w * p.dimensions.y / p.dimensions.x
      // The page sits in a zoom surface that magnifies everything on it, so the bar is shrunk
      // back to a constant on-screen size.
      let zoomed = boardHeight == nil ? max(1, documentZoom) : 1
      HStack(spacing: 0) {
        Button {
          copySelection()
          deleteSelection()
        } label: {
          Symbol("scissors").hitTarget(width: 44, height: 44)
        }.accessibilityLabel("Cut selection")
        Button {
          copySelection()
        } label: {
          Symbol("doc.on.doc").hitTarget(width: 44, height: 44)
        }.accessibilityLabel("Copy selection")
        if selectionIsOnlyNotes(p) {
          // A note's paper has its own few colours, and folding it, in one menu.
          Button {
            notePaperPopover.toggle()
          } label: {
            Symbol("note.text").hitTarget(width: 44, height: 44)
          }
          .accessibilityLabel(tr("Note paper"))
          .popover(isPresented: $notePaperPopover) {
            StickyNotePaperMenu(
              notes: selection.compactMap { p.note(id: $0) },
              onColor: { color in
                edit { package in
                  for id in selection { package.notebook.pages[activePage].setNoteColor(id, color) }
                }
              },
              onFold: { folded in
                edit { package in
                  for id in selection { package.notebook.pages[activePage].setNoteFolded(id, folded) }
                }
              }
            )
            .presentationCompactAdaptation(.popover)
          }
        } else {
          Button {
            selectionPalette.toggle()
          } label: {
            Circle().fill(selectionColor.swiftUI).frame(width: 22, height: 22)
              .overlay(Circle().stroke(Color.theme(.quickBarText).opacity(0.7), lineWidth: 1.5))
              .hitTarget(width: 44, height: 44)
          }
          .accessibilityLabel("Change color")
          .popover(isPresented: $selectionPalette) {
            ColorPalette(color: selectionColorBinding).presentationCompactAdaptation(.popover)
          }
        }
        if selection.count == 1, let picture = p.images.first(where: { selection.contains($0.id) }) {
          Button {
            cropTarget = PictureCropTarget(id: picture.id)
          } label: {
            Symbol("crop").hitTarget(width: 44, height: 44)
          }.accessibilityLabel(tr("Crop picture"))
        }
        Button {
          deleteSelection()
        } label: {
          Symbol("trash").hitTarget(width: 44, height: 44)
        }.foregroundStyle(Color.theme(.danger)).accessibilityLabel("Delete selection")
        Button {
          selectionMenuPresented.toggle()
        } label: {
          Symbol("ellipsis.circle").hitTarget(width: 44, height: 44)
        }
        .accessibilityLabel("Selection actions")
        .popover(isPresented: $selectionMenuPresented) {
          selectionActions.presentationCompactAdaptation(.popover)
        }
      }
      .font(.theme(18)).padding(.horizontal, 6)
      .buttonStyle(.plain).foregroundStyle(Color.theme(.quickBarText))
      .background(Color.theme(.quickBar), in: Capsule())
      .fixedSize()
      .scaleEffect(1 / zoomed)
      .position(
        x: min(w - 150 / zoomed, max(150 / zoomed, (b.x + b.width / 2) * scale + offset.x)),
        y: min(
          height - 30 / zoomed, max(30 / zoomed, (b.y + b.height) * scale + offset.y + 48 / zoomed)
        ))
    }
  }
  @ViewBuilder private func pasteBar(
    index: Int, pageWidth w: Double, boardHeight: Double?, scale: Double, page p: Page
  ) -> some View {
    if let spot = pasteSpot, spot.index == index {
      let offset = boardHeight == nil ? Point(0, 0) : boardViewport.offset
      let height = boardHeight ?? w * p.dimensions.y / p.dimensions.x
      let zoomed = boardHeight == nil ? max(1, documentZoom) : 1
      let empty = clipboard.isEmpty && clipboardImages.isEmpty && clipboardTexts.isEmpty && clipboardNotes.isEmpty
      Button {
        paste(at: spot.point)
        pasteSpot = nil
      } label: {
        Label("Paste", systemImage: Icon.name("doc.on.clipboard")).font(.theme(17, .medium))
          .padding(.horizontal, 16).frame(minHeight: 44).contentShape(Capsule())
      }
      .buttonStyle(.plain).foregroundStyle(
        empty ? Color.theme(.quickBarText).opacity(0.4) : Color.theme(.quickBarText)
      )
      .disabled(empty)
      .background(Color.theme(.quickBar), in: Capsule())
      .fixedSize().scaleEffect(1 / zoomed).accessibilityIdentifier("pasteBar")
      .position(
        x: min(w - 60 / zoomed, max(60 / zoomed, spot.point.x * scale + offset.x)),
        y: min(height - 30 / zoomed, max(30 / zoomed, spot.point.y * scale + offset.y - 40 / zoomed)))
    }
  }
  @ViewBuilder private var scribbleHintBar: some View {
    if let hint = scribbleHint, hint.revision == document.package.notebook.revision {
      Button {
        keepScribbleAsInk(hint)
      } label: {
        Label("Erased  ·  Keep as ink", systemImage: Icon.name("arrow.uturn.backward"))
          .font(.theme(15, .medium))
          .padding(.horizontal, 16).frame(minHeight: 44).contentShape(Capsule())
      }
      .buttonStyle(.plain).foregroundStyle(Color.theme(.quickBarText))
      .background(Color.theme(.quickBar), in: Capsule())
      .padding(18).accessibilityIdentifier("scribbleHint")
      .task(id: hint.id) {
        try? await Task.sleep(for: .seconds(3))
        if scribbleHint?.id == hint.id { scribbleHint = nil }
      }
    }
  }
  // Takes the scribble back and puts it on the page as the stroke it was drawn as.
  private func keepScribbleAsInk(_ hint: ScribbleHint) {
    scribbleHint = nil
    guard hint.revision == document.package.notebook.revision else { return }
    undo()
    guard notebook.pages.indices.contains(hint.page) else { return }
    edit { $0.notebook.pages[hint.page].write([hint.stroke]) }
  }
  private func updateSearch(keepingResults: Bool = false) {
    let read = vault?.active.flatMap { vault?.handwriting?.pages(of: $0) } ?? [:]
    documentSearch.update(
      document.package, query: search, handwriting: read, keepingResults: keepingResults)
  }
  private func followHandwriting(_ open: Bool) {
    // As the bar goes away the vault may already show another document.
    if open { searchedDocument = vault?.active }
    if let session = searchedDocument { vault?.handwriting?.search(session, isOpen: open) }
  }
  private var searchBar: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Symbol("magnifyingglass")
        TextField("Search text and handwriting", text: $search)
          .accessibilityIdentifier("documentSearchField")
          .onChange(of: search) { updateSearch() }
        if documentSearch.isSearching { ProgressView().controlSize(.small) }
        Button("Done") {
          searchVisible = false
          search = ""
          updateSearch()
        }
      }
      if !search.isEmpty {
        if !documentSearch.isSearching && documentSearch.results.isEmpty {
          Text("No matches in searchable text").font(.theme(.caption)).foregroundStyle(.secondary)
            .accessibilityIdentifier("noSearchMatches")
        }
        if let session = vault?.active, let index = vault?.handwriting, index.isOn {
          HandwritingSearchStatus(
            index: index, session: session,
            nothingFound: !documentSearch.isSearching && documentSearch.results.isEmpty)
        }
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 16) {
            ForEach(documentSearch.results) { result in
              Button {
                if let index = notebook.pages.firstIndex(where: { $0.id == result.pageID }) {
                  activePage = index
                }
              } label: {
                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 5) {
                    Text("Page \(result.pageNumber)").font(.theme(.caption).bold())
                    if let source = result.source.title {
                      Text(source).font(.theme(.caption)).foregroundStyle(.secondary)
                    }
                  }
                  Text(result.snippet).font(.theme(.caption)).lineLimit(2)
                }.frame(width: 190, alignment: .leading)
              }.buttonStyle(.plain).accessibilityLabel(tr("Search result page \(result.pageNumber)"))
                .accessibilityValue(result.source.title ?? "")
            }
          }
        }.frame(maxHeight: 48)
      }
    }.padding(12).background(accent.opacity(0.04))
      .onChange(of: notebook.revision) {
        if searchVisible && !search.isEmpty { updateSearch() }
      }
      // Pages are read while the search is open: what is found grows with them.
      .onChange(of: vault?.handwriting?.revision) {
        if !search.isEmpty { updateSearch(keepingResults: true) }
      }
      .onAppear {
        followHandwriting(true)
        // Opened from the library the bar comes with its text, which is no change of it.
        if !search.isEmpty { updateSearch() }
      }
      .onDisappear { followHandwriting(false) }
  }
  // The Mac test host shows pages in a plain column; on iPad the document view lays them out.
  @ViewBuilder private func notebookPage(
    _ p: Page, index: Int, size: CGSize, vertical: Bool = false
  ) -> some View {
    pageView(
      p, index: index, availableWidth: size.width, availableHeight: vertical ? nil : size.height
    )
    .simultaneousGesture(
      MagnifyGesture().onChanged { value in
        zoom = min(5, max(1, zoomBase * value.magnification))
      }.onEnded { _ in zoomBase = zoom })
  }
  // The crop sheet of a picture: the whole picture with its crop handles; Done writes the crop.
  @ViewBuilder private func cropSheet(for id: UUID) -> some View {
    NavigationStack {
      if let image = page.images.first(where: { $0.id == id }),
        let data = document.package.assets[image.filename],
        let picture = PageRenderer.decodedImage(image.filename, data)
      {
        PictureCropSheet(
          picture: picture, initial: image.crop ?? Rect(x: 0, y: 0, width: 1, height: 1),
          onDone: { part in
            edit { package in
              if let i = package.notebook.pages[activePage].images.firstIndex(where: { $0.id == id }) {
                package.notebook.pages[activePage].images[i].crop(to: part)
              }
            }
            cropTarget = nil
          },
          onCancel: { cropTarget = nil })
      } else {
        Text("This picture could not be opened.").padding()
      }
    }
    .themedSheet()
  }
  private var textEditor: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(editingTextID == nil ? "Add text" : "Edit text").font(.theme(.title2).bold())
      TextEditor(text: $text).font(.system(size: textSize)).frame(height: 180).border(
        .gray.opacity(0.2))
      HStack {
        Text("Font size")
        Slider(value: $textSize, in: 10...60)
        Text("\(Int(textSize)) pt")
      }
      Picker("Font", selection: $textFont) {
        Text("System").tag("System")
        Text("Helvetica").tag("Helvetica")
        Text("Georgia").tag("Georgia")
        Text("Courier").tag("Courier")
      }
      Picker("Alignment", selection: $textAlignment) {
        Text("Left").tag("left")
        Text("Center").tag("center")
        Text("Right").tag("right")
      }.pickerStyle(.segmented)
      HStack {
        Toggle("Border", isOn: $textBorder)
        Toggle("Background", isOn: $textBackground)
      }
      HStack {
        Text("Box width")
        Slider(value: $textWidth, in: 80...500)
      }
      HStack {
        Button("Cancel") { textSheet = false }
        if let id = editingTextID {
          Button("Delete", role: .destructive) {
            edit { $0.notebook.pages[activePage].texts.removeAll { $0.id == id } }
            textSheet = false
          }
        }
        Spacer()
        Button(editingTextID == nil ? "Insert" : "Save") {
          var box = TextBox(origin: insertPoint, text: text)
          box.size = textSize
          box.color = color
          box.fontName = textFont == "System" ? nil : textFont
          box.alignment = textAlignment
          box.border = textBorder
          box.background = textBackground ? color : nil
          box.boxWidth = textWidth
          edit { p in
            if let id = editingTextID,
              let i = p.notebook.pages[activePage].texts.firstIndex(where: { $0.id == id })
            {
              box.id = id
              box.rotation = p.notebook.pages[activePage].texts[i].rotation
              box.note = p.notebook.pages[activePage].texts[i].note
              // This sheet edits the plain text; bold words and lists around a change stay.
              var formatted = p.notebook.pages[activePage].texts[i]
              formatted.changeText(to: text)
              box.runs = formatted.runs
              box.paragraphs = formatted.paragraphs
              p.notebook.pages[activePage].texts[i] = box
            } else {
              box.note = p.notebook.pages[activePage].owner(startingAt: box.origin)
              p.notebook.pages[activePage].texts.append(box)
            }
          }
          textSheet = false
        }.buttonStyle(.themedProminent).disabled(text.isEmpty)
      }
    }.padding(28).adaptiveWidth(440)
  }
  // Edits that share a `coalescing` key within two seconds (dragging through colors, say) form a
  // single undo step instead of filling the history.
  private func edit(coalescing key: String? = nil, _ mutation: (inout NotebookPackage) -> Void) {
    let now = Date()
    if let key, let last = coalesce, last.key == key, now.timeIntervalSince(last.date) < 2 {
      coalesce = (key, now)
    } else {
      undoStack.append(document.package)
      if undoStack.count > 60 { undoStack.removeFirst() }
      coalesce = key.map { ($0, now) }
    }
    redoStack = []
    mutation(&document.package)
    dropOrphanedAnswers()
    document.package.notebook.keepOutlineAndLinksConsistent(editedPage: activePage)
    document.package.notebook.revision += 1
  }
  // Links: the selection gets a link, or the link it already has is changed.
  private func startLink() {
    let existing = page.links?.first { !Set($0.anchors).isDisjoint(with: selection) }
    linkEdit = LinkEdit(anchors: Array(selection), existing: existing)
  }
  // Replaces a link of the active page (nil removes it), so the change is one undoable edit.
  private func storeLink(replacing old: PageLink?, with new: PageLink?) {
    let index = activePage
    edit { package in
      guard package.notebook.pages.indices.contains(index) else { return }
      var links = package.notebook.pages[index].links ?? []
      if let old { links.removeAll { $0.id == old.id } }
      if let new { links.append(new) }
      package.notebook.pages[index].links = links.isEmpty ? nil : links
    }
  }
  // Following a link: a page of this notebook, a web address, or another notebook of the storage folder. The
  // Back pill returns to where the reader was.
  private func followUserLink(_ link: PageLink) {
    let target = link.target
    switch target.kind {
    case .page:
      guard let id = target.page, let i = notebook.pages.firstIndex(where: { $0.id == id }) else {
        errorMessage = tr("This link goes to a page that is not in this notebook anymore.")
        return
      }
      vault?.linkReturn = vault?.active.map { LinkReturn(page: page.id, shownIn: $0.url.vaultPath) }
      activePage = i
    case .web:
      guard let text = target.url, let url = LinkTarget.webURL(from: text) else { return }
      openURL(url)
    case .document:
      let from = page.id
      Task {
        if await vault?.follow(target, from: from) == false {
          errorMessage = tr("The linked document is not in the storage folder anymore.")
        }
      }
    }
  }
  private func goBackFromLink() { Task { await vault?.goBackFromLink() } }
  private var linkReturn: LinkReturn? {
    vault?.linkReturn.flatMap { $0.shownIn == vault?.active?.url.vaultPath ? $0 : nil }
  }
  // The outline: an empty list is stored as no outline (see OutlineSupport).
  private func outlineEdit(_ change: @escaping OutlineChange) {
    edit { $0.notebook.outline = OutlineSupport.stored(change($0.notebook.outline ?? [])) }
  }
  private func isOutlined(_ p: Page) -> Bool {
    (notebook.outline ?? []).contains { $0.page == p.id }
  }
  private func toggleOutline(_ index: Int) {
    let pages = notebook.pages
    guard pages.indices.contains(index) else { return }
    let p = pages[index]
    if isOutlined(p) {
      outlineEdit { Outline.pagesRemoved($0, removed: [p.id]) }
    } else {
      let read = vault?.active.flatMap { vault?.handwriting?.pages(of: $0)[p.id] }
      let title = OutlineSupport.proposedTitle(
        for: p, number: index + 1, reading: read?.parts.handwriting?.lines ?? [])
      outlineEdit { Outline.adding($0, page: p.id, title: title, pageOrder: pages.map(\.id)) ?? $0 }
    }
  }
  // An answer whose writing was erased, cut or replaced answers nothing any more.
  private func dropOrphanedAnswers() {
    for index in document.package.notebook.pages.indices
    where document.package.notebook.pages[index].texts.contains(where: { $0.calculation != nil }) {
      let current = document.package.notebook.pages[index]
      let cleaned = Calculator.pruned(current)
      if cleaned.texts.count != current.texts.count {
        document.package.notebook.pages[index] = cleaned
      }
    }
  }
  // A tap on a folded note's marker opens it; a tap on the turned corner of an open note folds it.
  // Anything else is left to the tool. Writing on a note is the pen's, not a tap's.
  private func tapNote(at point: Point, pageIndex: Int, page: Page, tolerance: Double) -> Bool {
    if let note = page.noteMarker(at: point, tolerance: tolerance) {
      edit { $0.notebook.pages[pageIndex].setNoteFolded(note.id, false) }
      return true
    }
    if let note = page.openNote(at: point),
      point.x >= note.frame.x + note.frame.width - 44, point.y <= note.frame.y + 44
    {
      edit { $0.notebook.pages[pageIndex].setNoteFolded(note.id, true) }
      return true
    }
    return false
  }
  // Ticks or unticks the check box under a tap. False when there is none.
  private func toggleCheckBox(at point: Point, pageIndex: Int, tolerance: Double) -> Bool {
    guard notebook.pages.indices.contains(pageIndex) else { return false }
    let hidden = notebook.pages[pageIndex].coveredTextIDs
    for box in notebook.pages[pageIndex].texts.reversed() where !hidden.contains(box.id) {
      guard let start = CheckBoxTaps.paragraph(in: box, at: point, tolerance: tolerance) else { continue }
      let id = box.id
      edit { package in
        guard let i = package.notebook.pages[pageIndex].texts.firstIndex(where: { $0.id == id })
        else { return }
        package.notebook.pages[pageIndex].texts[i].toggleCheckBox(atParagraph: start)
      }
      #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
      #endif
      return true
    }
    return false
  }
  // Peels the strip of tape under a tap back, or covers it again. False when there is none.
  @discardableResult
  private func toggleTape(at point: Point, pageIndex: Int, tolerance: Double) -> Bool {
    guard notebook.pages.indices.contains(pageIndex),
      notebook.pages[pageIndex].tape(at: point, tolerance: tolerance) != nil
    else { return false }
    // Looking under one strip after another is one step to undo, not a history full of them.
    edit(coalescing: "tape") {
      $0.notebook.pages[pageIndex].toggleTape(at: point, tolerance: tolerance)
    }
    #if os(iOS)
      UIImpactFeedbackGenerator(style: .light).impactOccurred()
    #endif
    return true
  }
  private func setTapes(revealed: Bool) {
    edit { $0.notebook.pages[activePage].setTapes(revealed: revealed) }
  }
  private func requestCalculation(after stroke: Stroke, pageIndex: Int) {
    guard pageIndex < document.package.notebook.pages.count else { return }
    let pageID = document.package.notebook.pages[pageIndex].id
    calculator.strokeEnded(
      stroke, pageID: pageID, color: color,
      page: { document.package.notebook.pages.first { $0.id == pageID } },
      insert: { box in
        // Part of the undo step of the "=" that asked for it: one undo takes both away.
        guard let at = document.package.notebook.pages.firstIndex(where: { $0.id == pageID })
        else { return }
        document.package.notebook.pages[at].texts.append(box)
        document.package.notebook.revision += 1
      })
  }
  private func openCalculation(at point: Point, on p: Page, tolerance: Double) {
    guard
      let box = p.texts.last(where: { text in
        guard text.calculation != nil else { return false }
        let r = text.layoutBounds
        return point.x >= r.x - tolerance && point.x <= r.x + r.width + tolerance
          && point.y >= r.y - tolerance && point.y <= r.y + r.height + tolerance
      })
    else { return }
    editCalculation(box)
  }
  private func editCalculation(_ box: TextBox) {
    guard let link = box.calculation else { return }
    calculationEdit = CalculationEdit(id: box.id, expression: link.expression)
  }
  private func applyCalculation(_ outcome: CalculationOutcome, to id: UUID) {
    // What the reader says the writing was is the best sample there is of how it is written.
    for page in document.package.notebook.pages {
      guard let link = page.texts.first(where: { $0.id == id })?.calculation else { continue }
      let written = page.strokes.filter { link.strokeIDs.contains($0.id) }.map { $0.samples.map(\.point) }
      CalculatorCorpusStore.shared.add(kind: .calculation, label: outcome.expression, strokes: written)
    }
    edit { package in
      for p in package.notebook.pages.indices {
        guard let t = package.notebook.pages[p].texts.firstIndex(where: { $0.id == id }) else { continue }
        package.notebook.pages[p].texts[t] = Calculator.corrected(
          package.notebook.pages[p].texts[t], with: outcome)
      }
    }
  }
  private func undo() {
    guard let old = undoStack.popLast() else { return }
    coalesce = nil
    redoStack.append(document.package)
    var restored = old
    // Audio is not part of the history: an undo keeps the recordings as they are now.
    restored.notebook.recordings = document.package.notebook.recordings
    restored.notebook.revision = document.package.notebook.revision + 1
    document.package = restored
    activePage = min(activePage, notebook.pages.count - 1)
    selection = []
  }
  private func redo() {
    guard let next = redoStack.popLast() else { return }
    coalesce = nil
    undoStack.append(document.package)
    var restored = next
    restored.notebook.recordings = document.package.notebook.recordings
    restored.notebook.revision = document.package.notebook.revision + 1
    document.package = restored
    activePage = min(activePage, notebook.pages.count - 1)
    selection = []
  }
  // Only notes selected: the colour button becomes the note's paper menu.
  private func selectionIsOnlyNotes(_ p: Page) -> Bool {
    !selection.isEmpty && selection.allSatisfy { p.note(id: $0) != nil }
  }
  private func deleteSelection() {
    edit { p in
      // A note goes with the writing on it.
      for id in selection { p.notebook.pages[activePage].deleteNote(id) }
      p.notebook.pages[activePage].strokes.removeAll { selection.contains($0.id) }
      p.notebook.pages[activePage].images.removeAll { selection.contains($0.id) }
      p.notebook.pages[activePage].texts.removeAll { selection.contains($0.id) }
    }
    selection = []
  }
  // Replace takes the writing that was read away and puts one text box in its place; Insert keeps the
  // writing and puts the text beside it. One undo step either way.
  private func applyConversion(_ text: String, _ outcome: HandwritingConverter.Outcome, replace: Bool) {
    convertRequest = nil
    guard let bounds = outcome.bounds else { return }
    let place =
      replace
      ? bounds : Rect(x: bounds.x + bounds.width + 16, y: bounds.y, width: bounds.width, height: bounds.height)
    let box = HandwritingText.box(text: text, reading: outcome.lines, in: place, color: outcome.color)
    edit { p in
      if replace { p.notebook.pages[activePage].strokes.removeAll { outcome.ink.contains($0.id) } }
      p.notebook.pages[activePage].texts.append(box)
    }
    selection = []
  }
  private func copyAsText(_ scope: TranscriptExport.Scope) {
    transcriptRequest = makeTranscriptRequest(scope, folder: nil)
  }
  private func saveAsMarkdown() {
    guard let fileURL else { return }
    transcriptRequest = makeTranscriptRequest(.notebook, folder: fileURL.deletingLastPathComponent())
  }
  private func makeTranscriptRequest(_ scope: TranscriptExport.Scope, folder: URL?) -> TranscriptExport.Request {
    let root = vault?.root
    let path = root.flatMap { root in fileURL.flatMap { HandwritingIndex.path(of: $0, in: root) } }
    return TranscriptExport.Request(
      scope: scope, title: notebook.title, package: document.package, folder: folder,
      storage: vault?.activeStorageID?.uuidString, path: path, files: vault?.files ?? VaultFiles())
  }
  private func copySelection() {
    // A selected note is copied with what is written on it.
    let members = selection.union(InkGestures.writingOf(notes: selection, in: page))
    clipboardNotes = (page.notes ?? []).filter { selection.contains($0.id) }
    clipboard = page.strokes.filter { members.contains($0.id) }
    clipboardImages = page.images.filter { selection.contains($0.id) }
    // Images are only file names; the bytes must travel with them to survive a paste into
    // another notebook, whose package has never seen these assets.
    InkClipboard.shared.assets = Dictionary(
      uniqueKeysWithValues: clipboardImages.compactMap { image in
        document.package.assets[image.filename].map { (image.filename, $0) }
      })
    clipboardTexts = page.texts.filter { members.contains($0.id) }
  }
  private func selectionBounds() -> Rect {
    let bounds =
      page.strokes.filter { selection.contains($0.id) }.map(\.bounds)
      + page.images.filter { selection.contains($0.id) }.map(\.bounds)
      + page.texts.filter { selection.contains($0.id) }.map(\.bounds)
      + (page.notes ?? []).filter { selection.contains($0.id) }.map(\.frame)
    let x = bounds.map(\.x).min() ?? 0
    let y = bounds.map(\.y).min() ?? 0
    return Rect(
      x: x - 8, y: y - 8, width: (bounds.map { $0.x + $0.width }.max() ?? x) - x + 16,
      height: (bounds.map { $0.y + $0.height }.max() ?? y) - y + 16)
  }
  // With a target the copy is centred there (long press); without one it lands slightly offset
  // from the original so a duplicate is visible.
  private func paste(at target: Point? = nil) {
    let clip = PageClip(
      strokes: clipboard, images: clipboardImages, texts: clipboardTexts, notes: clipboardNotes)
    var pasted: Set<UUID> = []
    edit { package in
      package.assets.merge(InkClipboard.shared.assets) { existing, _ in existing }
      pasted = package.notebook.pages[activePage].paste(clip, at: target)
    }
    // The pasted copy is what the next drag should move.
    selection = pasted
  }
  private func tapExtent(_ points: [Point]) -> Double {
    guard let first = points.first else { return 0 }
    return points.reduce(0) { max($0, $1.distance(to: first)) }
  }
  // Tapping with the lasso (or a finger) selects the object under the tap, like GoodNotes.
  private func selectObject(at point: Point, on p: Page, viewScale: Double) {
    if let id = InkGestures.objectID(at: point, page: p.uncoveredView, tolerance: 12 / viewScale) {
      selection = [id]
    } else {
      selection = []
    }
  }
  private func insertSticker(_ point: Point) {
    guard let choice = sticker else {
      settings = true
      return
    }
    switch choice {
    case .vector(let kind):
      let object = Stroke.sticker(kind, at: point)
      edit { $0.notebook.pages[activePage].write([object]) }
      selection = [object.id]
    case .emoji(let symbol):
      var box = TextBox(origin: point, text: symbol)
      box.size = 56
      box.boxWidth = 80
      box.alignment = "center"
      let frame = box.layoutBounds
      box.origin = Point(point.x - frame.width / 2, point.y - frame.height / 2)
      edit { $0.notebook.pages[activePage].texts.append(box) }
      selection = [box.id]
    case .clip(let id):
      guard let clip = elements.clips.first(where: { $0.id == id }) else { return }
      do {
        let before = Set(page.strokes.map(\.id) + page.images.map(\.id) + page.texts.map(\.id))
        var updated = document.package
        try clip.insert(into: &updated, pageIndex: activePage, at: point)
        edit { $0 = updated }
        let inserted = page
        selection = Set(
          (inserted.strokes.map(\.id) + inserted.images.map(\.id) + inserted.texts.map(\.id))
            .filter { !before.contains($0) })
      } catch { errorMessage = error.localizedDescription }
    }
  }
  private func recolorSelection(_ ink: InkColor) {
    edit(coalescing: "selectionColor") { p in
      for i in p.notebook.pages[activePage].strokes.indices
      where selection.contains(p.notebook.pages[activePage].strokes[i].id) {
        p.notebook.pages[activePage].strokes[i].recolor(ink)
      }
      for i in p.notebook.pages[activePage].texts.indices
      where selection.contains(p.notebook.pages[activePage].texts[i].id) {
        p.notebook.pages[activePage].texts[i].color = ink
      }
    }
  }
  private func setSelectionFill(_ mode: Int) {
    edit { p in
      for i in p.notebook.pages[activePage].strokes.indices
      where selection.contains(p.notebook.pages[activePage].strokes[i].id)
        && p.notebook.pages[activePage].strokes[i].isClosedShape
      {
        let stroke = p.notebook.pages[activePage].strokes[i]
        // A solid sticker keeps its fill as the main color; plain shapes fill with their line color.
        let base = stroke.fillColor ?? stroke.color
        switch mode {
        case 0: p.notebook.pages[activePage].strokes[i].fillColor = nil
        case 1:
          p.notebook.pages[activePage].strokes[i].fillColor = base
          p.notebook.pages[activePage].strokes[i].fillOpacity = nil
        default:
          p.notebook.pages[activePage].strokes[i].fillColor = base
          p.notebook.pages[activePage].strokes[i].fillOpacity = 1
        }
      }
    }
  }
  private func reorderSelection(toFront: Bool) {
    edit { p in
      let strokes = p.notebook.pages[activePage].strokes
      let chosen = strokes.filter { selection.contains($0.id) }
      let others = strokes.filter { !selection.contains($0.id) }
      p.notebook.pages[activePage].strokes = toFront ? others + chosen : chosen + others
    }
  }
  private func beginInlineText(at point: Point, on p: Page) {
    commitInlineText()
    if let box = p.texts.last(where: { $0.contains(point) }) {
      editInline(box)
    } else {
      inlineText = InlineText(
        origin: point, size: textSize, width: 220, color: color)
      selection = []
    }
  }
  private func editInline(_ box: TextBox) {
    commitInlineText()
    inlineText = InlineText(
      id: box.id, origin: box.layoutBounds.originPoint, text: box.text, size: box.size,
      width: box.boxWidth ?? 280, color: box.color, runs: box.runs, paragraphs: box.paragraphs,
      fontName: box.fontName, alignment: box.alignment)
    selection = []
  }
  private func commitInlineText() {
    guard let draft = inlineText else { return }
    inlineText = nil
    textSize = draft.size
    let empty = draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    if let id = draft.id {
      edit { package in
        guard let i = package.notebook.pages[activePage].texts.firstIndex(where: { $0.id == id })
        else { return }
        if empty {
          package.notebook.pages[activePage].texts.remove(at: i)
        } else {
          package.notebook.pages[activePage].texts[i].text = draft.text
          package.notebook.pages[activePage].texts[i].runs = draft.runs
          package.notebook.pages[activePage].texts[i].paragraphs = draft.paragraphs
          package.notebook.pages[activePage].texts[i].size = draft.size
          package.notebook.pages[activePage].texts[i].color = draft.color
          package.notebook.pages[activePage].texts[i].boxWidth = draft.width
        }
      }
      if !empty { selectAfterTyping(id) }
    } else if !empty {
      var box = TextBox(origin: draft.origin, text: draft.text)
      box.size = draft.size
      box.color = draft.color
      box.boxWidth = draft.width
      box.runs = draft.runs
      box.paragraphs = draft.paragraphs
      edit { package in
        box.note = package.notebook.pages[activePage].owner(startingAt: box.origin)
        package.notebook.pages[activePage].texts.append(box)
      }
      selectAfterTyping(box.id)
    }
  }
  // The box that was just typed stays selected, with its handles, so it can be moved right away.
  private func selectAfterTyping(_ id: UUID) {
    if tool == .text { selection = [id] }
  }
  private func discardInlineText() {
    guard let draft = inlineText else { return }
    inlineText = nil
    if let id = draft.id {
      edit { $0.notebook.pages[activePage].texts.removeAll { $0.id == id } }
    }
  }
  // Font, alignment, border and background live in the full editor; the box is committed first
  // so the editor always works on a real text box.
  private func moreTextOptions() {
    guard let draft = inlineText else { return }
    commitInlineText()
    let target = draft.id ?? page.texts.last?.id
    guard let id = target, let box = page.texts.first(where: { $0.id == id }) else { return }
    editingTextID = id
    insertPoint = box.origin
    text = box.text
    textSize = box.size
    textFont = box.fontName ?? "System"
    textAlignment = box.alignment ?? "left"
    textBorder = box.border ?? false
    textBackground = box.background != nil
    textWidth = box.boxWidth ?? 280
    textSheet = true
  }
  private func followLink(at point: Point, on page: Page) {
    guard let name = page.backgroundPDF, let data = document.package.assets[name],
      let pdf = PDFDocument(data: data), let background = pdf.page(at: page.backgroundPage ?? 0)
    else { return }
    guard let provider = CGDataProvider(data: data as CFData), let cgPDF = CGPDFDocument(provider),
      let source = cgPDF.page(at: (page.backgroundPage ?? 0) + 1)
    else { return }
    let transform = source.getDrawingTransform(
      .mediaBox, rect: CGRect(x: 0, y: 0, width: page.dimensions.x, height: page.dimensions.y),
      rotate: 0, preserveAspectRatio: true)
    let location = CGPoint(x: point.x, y: page.dimensions.y - point.y).applying(
      transform.inverted())
    guard let annotation = background.annotations.first(where: { $0.bounds.contains(location) })
    else { return }
    if let action = annotation.action as? PDFActionURL, let url = action.url { openURL(url) }
    let destination = (annotation.action as? PDFActionGoTo)?.destination ?? annotation.destination
    if let destination, let target = destination.page {
      let pageNumber = pdf.index(for: target)
      if let i = notebook.pages.firstIndex(where: {
        $0.backgroundPDF == name && $0.backgroundPage == pageNumber
      }) {
        activePage = i
      }
    }
  }
  // Asks for a file of `importType`. On iPad it is the system picker shown from UIKit (see
  // `FilePicker`); the Mac build that hosts the tests keeps SwiftUI's importer.
  private func presentImporter() {
    #if os(iOS)
      FilePicker.open(types: [importType]) { result in importFile(result) }
    #else
      importer = true
    #endif
  }
  private func importFile(_ result: Result<URL, Error>) {
    do {
      let url = try result.get()
      let isPDF = importType == .pdf
      importing = true
      Task {
        do {
          let engine = ImportEngine()
          if isPDF {
            let imported = try await engine.pdf(url)
            edit {
              $0.assets.merge(imported.assets) { _, new in new }
              $0.notebook.pages.append(contentsOf: imported.notebook.pages)
            }
            activePage = notebook.pages.count - imported.notebook.pages.count
          } else {
            let data = try await engine.read(url)
            try await placeImage(data)
          }
        } catch { errorMessage = error.localizedDescription }
        importing = false
      }
    } catch { errorMessage = error.localizedDescription }
  }
  // Every picture (camera, Photos, Files, a drop) takes this one path: it is bounded and stripped of
  // metadata off the main actor (ImageIntake) before it becomes an asset on the page.
  private func placeImage(_ raw: Data) async throws {
    let prepared = try await ImageIntake.prepared(raw)
    try insertImage(prepared.data, name: UUID().uuidString + "." + prepared.fileExtension)
  }
  // A photo goes under the last picture on the page, so a run of photos fills the page in order with
  // no dragging. A page with no room left gets a new page, and the photo starts it.
  private func takePhoto(_ raw: Data) {
    if notebook.kind != .whiteboard, let last = page.images.last {
      let y = last.frame.y + last.frame.height + 16
      if y > page.dimensions.y - 160 {
        let paper = page.paper
        edit { $0.notebook.pages.append(Page(paper: paper)) }
        activePage = notebook.pages.count - 1
        insertPoint = Point(40, 40)
      } else {
        insertPoint = Point(last.frame.x, y)
      }
    }
    Task {
      do { try await placeImage(raw) } catch { errorMessage = error.localizedDescription }
    }
  }
  private func insertImage(_ data: Data, name: String) throws {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw PackageError.invalidAsset(name) }
    let board = notebook.kind == .whiteboard
    let x = board ? insertPoint.x : max(0, min(insertPoint.x, page.dimensions.x - 40))
    let y = board ? insertPoint.y : max(0, min(insertPoint.y, page.dimensions.y - 40))
    let ratio = Double(image.height) / Double(image.width)
    let w =
      board
      ? 260 : max(20, min(260, page.dimensions.x - x - 20, (page.dimensions.y - y - 20) / ratio))
    let asset = PageAsset(filename: name, frame: Rect(x: x, y: y, width: w, height: w * ratio))
    edit {
      $0.assets[name] = data
      $0.notebook.pages[activePage].images.append(asset)
    }
    tool = .image
    selection = [asset.id]
  }
  private func insertScans(_ scans: [Data]) {
    edit { package in
      for data in scans {
        let name = UUID().uuidString + ".jpg"
        var page = Page(paper: Paper(pattern: .blank))
        page.images = [
          PageAsset(
            filename: name,
            frame: Rect(x: 0, y: 0, width: page.dimensions.x, height: page.dimensions.y))
        ]
        package.assets[name] = data
        package.notebook.pages.append(page)
      }
    }
    activePage = max(0, notebook.pages.count - scans.count)
  }
  private func convertColor(_ c: Color) -> InkColor {
    #if os(macOS)
      let rgb = NSColor(c).usingColorSpace(.deviceRGB) ?? .black
      return InkColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
    #else
      var r: CGFloat = 0
      var g: CGFloat = 0
      var b: CGFloat = 0
      var a: CGFloat = 0
      UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
      return InkColor(red: r, green: g, blue: b)
    #endif
  }
  private func icon(_ tool: InkTool) -> String { tool.symbol }
  private func label(_ tool: InkTool) -> String { tool.title }
}

struct TemplatePicker: View {
  @Environment(\.dismiss) private var dismiss
  @State private var pattern: PaperPattern = .ruled
  @State private var size: PaperSize = .a4
  @State private var landscape = false
  @State private var color: InkColor?
  @State private var position = PageInsertion.after
  @State private var matchSize = true
  let pageNumber: Int
  // The size of the page being read when it is a PDF page: the new page can take it.
  let sizeToMatch: Point?
  let onCreate: (Page, PageInsertion) -> Void
  let onTemplate: (NotebookPackage, PageInsertion) -> Void
  @State private var templateError: String?
  init(
    initialPaper: Paper = Paper(), pageNumber: Int = 1, sizeToMatch: Point? = nil,
    onCreate: @escaping (Page, PageInsertion) -> Void,
    onTemplate: @escaping (NotebookPackage, PageInsertion) -> Void = { _, _ in }
  ) {
    _pattern = State(initialValue: initialPaper.pattern)
    _size = State(initialValue: initialPaper.size)
    _landscape = State(initialValue: initialPaper.landscape)
    _color = State(initialValue: initialPaper.color)
    self.pageNumber = pageNumber
    self.sizeToMatch = sizeToMatch
    self.onCreate = onCreate
    self.onTemplate = onTemplate
  }
  private var takesSize: Bool { sizeToMatch != nil && matchSize }
  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      HStack {
        Text("New page").font(.theme(.title2).bold())
        Spacer()
        Button("Cancel") { dismiss() }
      }
      Picker("Where", selection: $position) {
        Text("Before page \(pageNumber)").tag(PageInsertion.before)
        Text("After page \(pageNumber)").tag(PageInsertion.after)
        Text("At the end").tag(PageInsertion.end)
      }.pickerStyle(.segmented).accessibilityIdentifier("pagePosition")
      templates
      if sizeToMatch != nil {
        Toggle("Same size as this PDF page", isOn: $matchSize).accessibilityIdentifier("matchPageSize")
      }
      Picker("Paper size", selection: $size) {
        ForEach(PaperSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented).disabled(takesSize)
      Toggle("Landscape", isOn: $landscape).disabled(takesSize)
      PaperPatternPicker(pattern: $pattern, color: color)
      PaperColorRow(color: $color)
      Button("Add page") {
        var next = Page(paper: Paper(size: size, pattern: pattern, landscape: landscape, color: color))
        if takesSize { next.backgroundSize = sizeToMatch }
        onCreate(next, position)
        dismiss()
      }.buttonStyle(.themedProminent).frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityIdentifier("confirmAddPage")
    }.padding(28).adaptiveWidth(450)
  }
}

extension TemplatePicker {
  // The page templates that were got from the marketplace.
  @ViewBuilder fileprivate var templates: some View {
    let store = MarketplaceStore.shared
    if store.templates.isEmpty {
      Text("Page templates from the Marketplace in the library show up here.")
        .font(.theme(.caption)).foregroundStyle(.secondary)
    } else {
      VStack(alignment: .leading, spacing: 10) {
        Text("Your templates").font(.theme(.headline))
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 14) {
            ForEach(store.templates) { pack in
              Button {
                do {
                  onTemplate(try store.notebook(of: pack.id), position)
                  dismiss()
                } catch { templateError = error.localizedDescription }
              } label: {
                VStack(spacing: 6) {
                  PackPreview(entry: pack.entry).frame(width: 96, height: 96)
                  Text(pack.entry.name).font(.theme(.caption)).lineLimit(1).frame(width: 96)
                }
              }.buttonStyle(.plain).accessibilityIdentifier("template-" + pack.id)
                .accessibilityLabel(pack.entry.name)
            }
          }
        }
        if let templateError {
          Text(templateError).font(.theme(.caption)).foregroundStyle(.red)
        }
      }
    }
  }
}

struct PaperPatternPicker: View {
  @Binding var pattern: PaperPattern
  var whiteboard = false
  var color: InkColor?
  var body: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 14) {
      ForEach(PaperPattern.allCases.filter { !whiteboard || $0 != .planner }, id: \.self) {
        option in
        Button {
          pattern = option
        } label: {
          VStack(spacing: 6) {
            Canvas { context, size in
              context.withCGContext { c in
                c.scaleBy(x: size.width / 200, y: size.width / 200)
                PageRenderer.paper(
                  Paper(pattern: option), in: c,
                  bounds: option == .planner ? nil : CGRect(x: 0, y: 0, width: 200, height: 140))
              }
            }.frame(height: 68).background(color?.swiftUI ?? .white)
              .clipShape(RoundedRectangle(cornerRadius: 6))
              .overlay(
                RoundedRectangle(cornerRadius: 6).stroke(
                  pattern == option ? Color.blue : Color.gray.opacity(0.35),
                  lineWidth: pattern == option ? 2 : 1))
            Text(option.title).font(.theme(.caption)).foregroundStyle(.primary)
          }
        }.buttonStyle(.plain).accessibilityLabel(option.title)
          .accessibilityAddTraits(pattern == option ? .isSelected : [])
      }
    }
  }
}

struct PaperColorRow: View {
  @Binding var color: InkColor?
  var body: some View {
    HStack(spacing: 12) {
      ForEach(Array(Paper.colors.enumerated()), id: \.offset) { _, option in
        let selected = option.color == color
        Button {
          color = option.color
        } label: {
          Circle().fill(option.color?.swiftUI ?? .white).frame(width: 30, height: 30)
            .overlay(Circle().stroke(Color.gray.opacity(0.5), lineWidth: 1))
            .padding(4)
            .overlay(Circle().stroke(selected ? Color.blue : .clear, lineWidth: 2.5))
            .hitTarget(width: 44, height: 44)
        }
        .buttonStyle(.plain).accessibilityLabel("\(option.name) paper")
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
  }
}

private struct PaperBackgroundSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State private var pattern: PaperPattern
  @State private var color: InkColor?
  @State private var allPages = false
  let isPDFPage: Bool
  let whiteboard: Bool
  let onApply: (PaperPattern, InkColor?, Bool) -> Void
  init(
    initialPattern: PaperPattern, initialColor: InkColor?, isPDFPage: Bool, whiteboard: Bool,
    onApply: @escaping (PaperPattern, InkColor?, Bool) -> Void
  ) {
    _pattern = State(initialValue: initialPattern)
    _color = State(initialValue: initialColor)
    self.isPDFPage = isPDFPage
    self.whiteboard = whiteboard
    self.onApply = onApply
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      Text("Paper background").font(.theme(.title2).bold())
      if isPDFPage && !allPages {
        Text("This page is a PDF, so its own background stays. Turn on “Apply to all non-PDF pages” to change the others.")
          .font(.theme(.callout)).foregroundStyle(.secondary)
      }
      PaperPatternPicker(pattern: $pattern, whiteboard: whiteboard, color: color)
      Text("Paper color").font(.theme(.headline))
      PaperColorRow(color: $color)
      if !whiteboard { Toggle("Apply to all non-PDF pages", isOn: $allPages) }
      HStack {
        Button("Cancel") { dismiss() }
        Spacer()
        Button("Apply") {
          onApply(pattern, color, allPages)
          dismiss()
        }.buttonStyle(.themedProminent).disabled(isPDFPage && !allPages)
      }
    }.padding(28).frame(minWidth: 340, idealWidth: 440).themedSheet()
  }
}

@MainActor @Observable final class InkClipboard {
  static let shared = InkClipboard()
  var strokes: [Stroke] = []
  var images: [PageAsset] = []
  var texts: [TextBox] = []
  // Sticky notes copied with their writing (the writing is in `strokes` and `texts`).
  var notes: [StickyNote] = []
  var assets: [String: Data] = [:]
}

enum ScribbleHintMode: String, CaseIterable {
  case off, sometimes, always
  var title: String {
    switch self {
    case .off: tr("Off")
    case .sometimes: tr("When unsure")
    case .always: tr("Always")
    }
  }
  func shows(for certainty: InkGestures.ScratchOutcome.Certainty) -> Bool {
    switch self {
    case .off: false
    case .sometimes: certainty == .doubtful
    case .always: true
    }
  }
}
struct ScribbleHint: Equatable {
  let id = UUID()
  let page: Int
  let stroke: Stroke
  let revision: UInt64
}

// What a page of the notebook view shows and does: its canvas and what is laid over it. The notebook
// view draws a page again only when this changed, so everything `Workspace.pageView` reads has to be
// in here; a value that is missing leaves pages showing an old state.
@MainActor struct PageViewState {
  var canvas: CanvasConfiguration
  var overlays: Overlays
  struct Overlays: Equatable {
    // The callbacks of the canvas act on the page at this index.
    var index: Int
    var width: Double
    var viewScale: Double
    var interactive: Bool
    var infinite: Bool
    var active: Bool
    // The selection and paste bars are scaled back by the zoom.
    var documentZoom: Double
    var pasteSpot: Point?
    var canPaste: Bool
    var inlineText: InlineText?
    // The popovers of the selection bar show state of their own: while one is open on the page,
    // the page is always drawn again.
    var popoverOpen: Bool
    // The Back pill after following a link is a part of the page's overlay: it must redraw the page.
    var linkBack: Bool = false
  }
  func isSame(as drawn: PageViewState) -> Bool {
    !overlays.popoverOpen && overlays == drawn.overlays && canvas.sameState(as: drawn.canvas)
  }
}
