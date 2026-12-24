import NoteCraftCore
import SwiftUI

// The names of the preferences. The workspace and the settings screen read the same keys, so a
// switch flipped in one is flipped in the other.
enum Preferences {
  static let pencilOnly = "pencilOnlyDrawing"
  static let holdToShape = "holdToShape"
  static let snapShapes = "snapShapes"
  static let scratchToErase = "scratchToErase"
  static let circleToLasso = "circleToLasso"
  static let gpuInk = "gpuInk"
  static let scribbleHint = "scribbleHint"
  static let horizontalPages = "horizontalNotebookPages"
  static let infiniteScroll = "infiniteScroll"
  static let stabilization = "penStabilization"
  static let pullToAddPage = "pullToAddPage"
  static let showPageIndicator = "showPageIndicator"
  static let showZoomIndicator = "showZoomIndicator"
  static let undoRedoPosition = "undoRedoPosition"
  static let toolbarOrder = "toolbarOrder"
  static let toolbarHidden = "toolbarHidden"
  static let calculatorColor = "calculatorColorHex"
  static let calculatorWidth = "calculatorWidth"
  static let calculatorIntroSeen = "calculatorIntroSeen"
  // The one-time line that others may have to agree before they are recorded.
  static let recordingNoticeSeen = "recordingNoticeSeen"
  static let calculatorRecognition = "calculatorRecognition"
  static let tapeColor = "tapeColorHex"
  static let tapeWidth = "tapeWidth"
  static let tapePattern = "tapePattern"
  static let straightTape = "straightTape"
  static let findHandwriting = "findHandwriting"
  static let searchDocuments = "searchDocuments"
}

// What the calculator pen reads handwriting with: the network that comes with the app, or shapes
// that are matched against the symbols the reader taught it (docs/CALCULATOR.md).
enum CalculatorRecognition: String, CaseIterable {
  case pretrained, personal

  var title: String { self == .pretrained ? tr("Pretrained model") : tr("My handwriting") }
  var detail: String {
    self == .pretrained
      ? tr("Reads digits and operators out of the box. Nothing to teach.")
      : tr("Reads with the symbols you write in the trainer, and basic shapes for the rest.")
  }

  // The choice as it is stored; without one the pretrained model reads.
  static var current: CalculatorRecognition {
    UserDefaults.standard.string(forKey: Preferences.calculatorRecognition)
      .flatMap(CalculatorRecognition.init(rawValue:)) ?? .pretrained
  }
}

// Where undo and redo sit in the bar that floats over the page.
enum UndoRedoPosition: String, CaseIterable {
  case left, right
  var title: String { self == .left ? tr("Left") : tr("Right") }
}

extension Theme {
  // The themes that come with the app are named in the language that is chosen; one that was
  // added keeps the name its author gave it.
  var displayName: String {
    switch id {
    case "app.notecraft.classic": tr("Classic")
    case "app.notecraft.sepia": tr("Sepia")
    case "app.notecraft.mono": tr("Mono")
    default: name
    }
  }
}

extension EraserMode {
  var title: String {
    switch self {
    case .precision: tr("Precision")
    case .stroke: tr("Stroke")
    case .entireStroke: tr("Entire stroke")
    }
  }
}

extension TapePattern {
  var title: String {
    switch self {
    case .plain: tr("Plain")
    case .stripes: tr("Stripes")
    case .dots: tr("Dots")
    case .checks: tr("Checks")
    }
  }
}

extension PenStyle {
  var title: String {
    switch self {
    case .fountain: tr("Fountain")
    case .ballpoint: tr("Ballpoint")
    case .brush: tr("Brush")
    case .pencil: tr("Pencil")
    }
  }
  var accessibilityName: String {
    switch self {
    case .fountain: tr("Fountain pen")
    case .ballpoint: tr("Ballpoint pen")
    case .brush: tr("Brush pen")
    case .pencil: tr("Pencil")
    }
  }
}

extension VaultEntryKind {
  var title: String {
    switch self {
    case .folder: tr("Folder")
    case .notebook: tr("Notebook")
    case .whiteboard: tr("Whiteboard")
    case .pdf: tr("PDF")
    case .markdown: tr("Text document")
    case .image: tr("Image")
    case .other: tr("File")
    }
  }
}

extension InkTool {
  var symbol: String {
    switch self {
    case .pen: "pencil.tip"
    case .eraser: "eraser"
    case .highlighter: "highlighter"
    case .shapes: "square.on.circle"
    case .tape: "bandage"
    case .lasso: "lasso"
    case .elements: "star.square"
    case .image: "photo"
    case .text: "textformat"
    case .calculator: "plus.forwardslash.minus"
    case .readOnly: "hand.draw"
    case .laser: "light.max"
    }
  }
  var title: String {
    switch self {
    case .pen: tr("Pen")
    case .eraser: tr("Eraser")
    case .highlighter: tr("Highlighter")
    case .shapes: tr("Shapes")
    case .tape: tr("Tape")
    case .lasso: tr("Lasso")
    case .elements: tr("Elements")
    case .image: tr("Image")
    case .text: tr("Text")
    case .calculator: tr("Calculator")
    case .readOnly: tr("Read only")
    case .laser: tr("Laser pointer")
    }
  }
}

// What the library tells the settings about where the notebooks live.
struct SettingsStorage {
  var activeName: String
  var addFolder: () -> Void
}

// All the preferences in one place, grouped the way people look for them. Whatever is here works
// without a notebook open; it is reached from the library and from the menu of a notebook.
struct SettingsView: View {
  var storage: SettingsStorage?
  @Environment(\.dismiss) private var dismiss
  @AppStorage(Preferences.horizontalPages) private var horizontal = false
  @AppStorage(Preferences.infiniteScroll) private var infinite = false
  @AppStorage(Preferences.pullToAddPage) private var pullToAddPage = true
  @AppStorage(Preferences.showPageIndicator) private var showPageIndicator = true
  @AppStorage(Preferences.showZoomIndicator) private var showZoomIndicator = true
  @AppStorage(Preferences.pencilOnly) private var pencilOnly = Device.expectsPencil
  @AppStorage(Preferences.gpuInk) private var gpuInk = true
  @AppStorage(Preferences.holdToShape) private var holdToShape = true
  @AppStorage(Preferences.snapShapes) private var snapShapes = true
  @AppStorage(Preferences.scratchToErase) private var scratchToErase = true
  @AppStorage(Preferences.scribbleHint) private var scribbleHint = ScribbleHintMode.sometimes
  @AppStorage(Preferences.circleToLasso) private var circleToLasso = true
  @AppStorage(Preferences.stabilization) private var stabilization = 0.0
  @AppStorage(Preferences.undoRedoPosition) private var undoRedo = UndoRedoPosition.left
  @AppStorage(Preferences.findHandwriting) private var findHandwriting = true
  @AppStorage(Preferences.searchDocuments) private var searchDocuments = true
  @State private var trainer = false
  @AppStorage(Preferences.calculatorRecognition) private var recognition = CalculatorRecognition.pretrained

  // Whose open documents are read when finding handwriting is switched on.
  private let vault: VaultController?

  init(storage: SettingsStorage? = nil, vault: VaultController? = nil) {
    self.storage = storage
    self.vault = vault
  }

  var body: some View {
    NavigationStack {
      Form {
        documentSection
        pencilSection
        #if os(iOS)
          if Device.expectsPencil { StrokeCheckSection() }
        #endif
        gestureSection
        toolbarSection
        if Features.calculatorPen { calculatorSection }
        languageSection
        searchSection
        appearanceSection
        if let storage { storageSection(storage) }
        if !ManagedSettings.shared.marketplaceDisabled { marketplaceSection }
        privacySection
        aboutSection
      }
      .navigationTitle(tr("Settings"))
      .onAppear { AppLock.shared.refreshAvailability() }
      #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
    }
    // A sheet keeps the scheme it was opened in unless it is told: here the reader can change it.
    .preferredColorScheme(ThemeStore.shared.preferredColorScheme)
    // Shown from here and not from its row in the list: a row that scrolls out of sight takes the
    // presentation with it, and the pad would vanish under the pen.
    #if os(iOS)
      .fullScreenCover(isPresented: $trainer) {
        NavigationStack { CalculatorTrainer() }
          .preferredColorScheme(ThemeStore.shared.preferredColorScheme)
      }
    #else
      .sheet(isPresented: $trainer) { NavigationStack { CalculatorTrainer() } }
    #endif
    #if os(macOS)
      .frame(minWidth: 460, minHeight: 560)
    #endif
  }

  private var documentSection: some View {
    Section {
      LabeledContent("Scrolling direction") {
        Picker("Scrolling direction", selection: $horizontal) {
          Text("Vertical").tag(false)
          Text("Horizontal").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 240).disabled(infinite)
      }
      Toggle("Infinite scrolling", isOn: $infinite)
      Toggle("Add pages by pulling or swiping past the last one", isOn: $pullToAddPage)
        .disabled(infinite)
      Toggle("Show page number while scrolling", isOn: $showPageIndicator)
      Toggle("Show zoom while zooming", isOn: $showZoomIndicator)
    } header: {
      Text("Document")
    } footer: {
      Text(
        infinite
          ? "Infinite scrolling is one long sheet that grows as you write, so pages do not turn."
          : horizontal
            ? "Pages turn one at a time, side by side."
            : "Pages scroll in a column and zoom together, like a long document.")
    }
  }

  private var searchSection: some View {
    Section {
      Toggle(
        "Search inside documents",
        isOn: Binding(get: { searchDocuments }, set: { setSearchDocuments($0) }))
      if searchDocuments, let index = vault?.library { LibraryIndexStatus(index: index) }
      Toggle(
        "Find handwriting",
        isOn: Binding(get: { findHandwriting }, set: { setFindHandwriting($0) }))
    } header: {
      Text("Search")
    } footer: {
      Text(
        """
        The library searches the text of all documents in your storage folder, and the handwriting of the \
        notebooks you open. Both are read on this device, only while the pen is up. Nothing is sent \
        anywhere or downloaded. Turning a switch off deletes what was read.
        """)
    }
  }
  private func setSearchDocuments(_ on: Bool) {
    searchDocuments = on
    Task {
      if let vault { await vault.searchDocuments(on) } else { await LibraryIndex.shared.setOn(on) }
    }
  }
  private func setFindHandwriting(_ on: Bool) {
    findHandwriting = on
    Task {
      if let vault { await vault.findHandwriting(on) } else { await HandwritingIndex.shared.setOn(on) }
    }
  }

  private var pencilSection: some View {
    Section {
      // An iPhone or a Mac has no Pencil: the finger (or the pointer) always draws.
      if Device.expectsPencil { Toggle("Apple Pencil only", isOn: $pencilOnly) }
      Toggle("Fast GPU ink", isOn: $gpuInk)
    } header: {
      Text("Apple Pencil")
    } footer: {
      VStack(alignment: .leading, spacing: 6) {
        if pencilOnly {
          Text("Apple Pencil writes and one finger moves the page.")
        } else {
          Text("One finger draws and two fingers move the page.")
        }
        Text(
          """
          Fast GPU ink draws the line you are writing on the GPU for the lowest latency. \
          What a double tap or squeeze of the Pencil does follows Settings ▸ Apple Pencil.
          """)
      }
    }
  }

  private var gestureSection: some View {
    Section {
      Toggle("Draw and hold for shapes", isOn: $holdToShape)
      Toggle("Snap to other shapes", isOn: $snapShapes).accessibilityIdentifier("snapShapesSetting")
      Toggle("Scribble to erase", isOn: $scratchToErase)
      Picker("Scribble hint", selection: $scribbleHint) {
        ForEach(ScribbleHintMode.allCases, id: \.self) { Text($0.title).tag($0) }
      }.disabled(!scratchToErase)
      Toggle("Circle to lasso", isOn: $circleToLasso)
      DraftSlider(title: "Stroke stabilization", value: $stabilization)
    } header: {
      Text("Pen and gestures")
    } footer: {
      Text(
        """
        Hold the pen still at the end of a line to straighten it into a shape. Scribble over ink \
        to erase it. Hold the pen still on a loop you drew to select what it encloses. \
        Stabilization steadies the line you write.
        """)
    }
  }

  private var toolbarSection: some View {
    Section {
      NavigationLink("Customize toolbar") { ToolbarSettings() }
      Picker("Undo and redo", selection: $undoRedo) {
        ForEach(UndoRedoPosition.allCases, id: \.self) { Text($0.title).tag($0) }
      }
    } header: {
      Text("Toolbar")
    }
  }

  private var calculatorSection: some View {
    Section {
      // Plain rows with a checkmark, like the languages: a Picker in this list is not safe on iPadOS 26.
      ForEach(CalculatorRecognition.allCases, id: \.self) { choice in
        Button {
          recognition = choice
        } label: {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(choice.title)
              Text(choice.detail).font(.theme(.caption)).opacity(0.7)
            }
            Spacer()
            if recognition == choice { Symbol("checkmark").foregroundStyle(Color.theme(.accent)) }
          }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("recognition-" + choice.rawValue)
        .accessibilityAddTraits(recognition == choice ? .isSelected : [])
      }
      Button {
        trainer = true
      } label: {
        HStack {
          Text("Teach your handwriting")
          Spacer()
          Symbol("chevron.right").font(.theme(13, .semibold)).opacity(0.5)
        }.contentShape(Rectangle())
      }
      .buttonStyle(.plain).accessibilityIdentifier("teachHandwriting")
    } header: {
      Text("Calculator pen")
    } footer: {
      Text(
        "The pretrained model was trained on public handwriting and runs on this iPad. Write each symbol a few times in the trainer and choose My handwriting for a pen that reads your hand. Samples stay on this iPad.")
    }
  }

  private var languageSection: some View {
    let languages = LanguageStore.shared
    return Section {
      // Plain rows with a checkmark, not a Picker: a Picker (menu or page) here aborted the app on
      // iPadOS 26 in UIKit's focus system after a language was chosen.
      ForEach(AppLanguage.allCases) { language in
        Button {
          languages.select(language)
        } label: {
          HStack {
            if let name = language.nativeName { Text(verbatim: name) } else { Text("System") }
            Spacer()
            if languages.selection == language { Symbol("checkmark").foregroundStyle(Color.theme(.accent)) }
          }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("language-" + language.rawValue)
        .accessibilityAddTraits(languages.selection == language ? .isSelected : [])
      }
    } header: {
      Text("Language")
    } footer: {
      Text(
        "NotesCraft uses the language of this iPad unless you choose one here. What the system itself shows, such as the file picker, always follows the iPad.")
    }
  }

  private var appearanceSection: some View {
    let store = ThemeStore.shared
    return Section {
      Picker(
        "Appearance",
        selection: Binding(get: { store.mode }, set: { store.setMode($0) })
      ) {
        ForEach(AppearanceMode.allCases, id: \.self) { Text($0.title).tag($0) }
      }.pickerStyle(.segmented)
      NavigationLink {
        ThemeGallery()
      } label: {
        LabeledContent("Theme", value: store.current.displayName)
      }
      ColorPicker(
        "Accent color",
        selection: Binding(
          get: { Color.theme(.accent) },
          set: { store.setAccent(InkColor($0).hex) }), supportsOpacity: false)
      ColorPicker(
        "Second color",
        selection: Binding(
          get: { Color.theme(.secondaryAccent) },
          set: { store.setSecondary(InkColor($0).hex) }), supportsOpacity: false)
      if store.accentHex != nil || store.secondaryHex != nil {
        Button("Use the theme's colors") {
          store.setAccent(nil)
          store.setSecondary(nil)
        }
      }
    } header: {
      Text("Appearance")
    } footer: {
      if store.mode == .system {
        Text("Light or dark as the iPad is set. A theme that is only light or only dark keeps its own.")
      } else {
        Text("Themes change the colors, type and icons of the app, never what it does.")
      }
    }
  }

  private func storageSection(_ storage: SettingsStorage) -> some View {
    Section {
      LabeledContent("Storage folder", value: storage.activeName)
      Button("Add storage folder…") {
        dismiss()
        storage.addFolder()
      }
      if let vault, vault.root != nil, !ManagedSettings.shared.exportDisabled {
        NavigationLink("Export handwriting") { HandwritingExportView(vault: vault) }
          .accessibilityIdentifier("exportHandwriting")
      }
    } header: {
      Text("Storage")
    } footer: {
      Text(
        """
        Notebooks are plain .notecraft packages in the folder you chose, so Files, iCloud Drive \
        and other apps can see and back them up.
        """)
    }
  }

  // The app lock: a switch that needs the device's own check, and how long the app may be away before
  // it asks again. The footer says what it does not do.
  private var privacySection: some View {
    let lock = AppLock.shared
    let settings = lock.settings
    return Section {
      Toggle(
        lock.method.toggleTitle,
        isOn: Binding(
          get: { settings.enabled },
          set: { on in Task { _ = await lock.setEnabled(on) } })
      )
      .disabled(settings.enabledIsManaged || !lock.passcodeAvailable)
      .accessibilityIdentifier("appLockSwitch")
      if settings.enabled {
        Picker(
          tr("Lock after"),
          selection: Binding(get: { settings.delay }, set: { lock.setDelay($0) })
        ) {
          // The organisation's delay is the longest the person may choose; shorter ones stay.
          ForEach(AppLockDelay.allCases.filter { $0.rawValue <= settings.longestDelay.rawValue }, id: \.self) { delay in
            Text(delay.title).tag(delay)
          }
        }
        .accessibilityIdentifier("appLockDelay")
      }
    } header: {
      Text("Privacy")
    } footer: {
      VStack(alignment: .leading, spacing: 6) {
        if !lock.passcodeAvailable { Text("Set a passcode on this device to use app lock.") }
        if settings.enabledIsManaged || settings.delayIsManaged { Text("Set by your organization") }
        Text(
          """
          The app lock hides your notes on the screen, also in the app switcher, until you check \
          with the device. It does not encrypt them: files in iCloud Drive and in other folders stay \
          readable to anyone who can open them.
          """)
      }
    }
  }

  private var marketplaceSection: some View {
    Section {
      NavigationLink("Marketplace") { MarketplaceSettings() }
        .accessibilityIdentifier("marketplaceSettings")
    } header: {
      Text("Marketplace")
    } footer: {
      Text("Where the free themes, stickers, templates and planners are downloaded from.")
    }
  }

  private var aboutSection: some View {
    Section {
      LabeledContent("Version", value: Self.version)
    } header: {
      Text("About")
    }
  }

  private static var version: String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
    let build = info?["CFBundleVersion"] as? String ?? "1"
    return "\(version) (\(build))"
  }
}

// Which tools the toolbar shows and in what order.
struct ToolbarSettings: View {
  @AppStorage(Preferences.toolbarOrder) private var storedOrder = ""
  @AppStorage(Preferences.toolbarHidden) private var storedHidden = ""

  private var layout: ToolbarLayout {
    ToolbarLayout(storedOrder: storedOrder, storedHidden: storedHidden)
  }
  private func save(_ layout: ToolbarLayout) {
    storedOrder = layout.storedOrder
    storedHidden = layout.storedHidden
  }

  var body: some View {
    List {
      Section {
        ForEach(layout.order, id: \.self) { tool in
          Toggle(
            isOn: Binding(
              get: { layout.isVisible(tool) },
              set: { shown in
                var changed = layout
                changed.setVisible(tool, shown)
                save(changed)
              })
          ) {
            Label { Text(tool.title) } icon: { Symbol(tool.symbol) }
          }
          .disabled(layout.isVisible(tool) && !layout.canHide(tool))
        }
        .onMove { from, to in
          var changed = layout
          changed.order.move(fromOffsets: from, toOffset: to)
          save(changed)
        }
      } footer: {
        Text("Drag to reorder. The shortcuts ⌘1 to ⌘9 follow this order.")
      }
      Section {
        Button("Reset toolbar", role: .destructive) { save(.standard) }
          .disabled(layout.isStandard)
      }
    }
    .navigationTitle(tr("Customize toolbar"))
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      .environment(\.editMode, .constant(.active))
    #endif
  }
}

// The themes to choose from, and a way to add one.
struct ThemeGallery: View {
  @State private var importing = false
  @State private var message: String?

  var body: some View {
    let store = ThemeStore.shared
    List {
      Section {
        ForEach(store.themes) { theme in
          Button {
            store.select(theme.id)
          } label: {
            HStack(spacing: 14) {
              ThemePreview(theme: theme)
              VStack(alignment: .leading, spacing: 2) {
                Text(theme.displayName).font(.theme(.body)).foregroundStyle(.primary)
                Text(Self.detail(theme)).font(.theme(.caption)).foregroundStyle(.secondary)
              }
              Spacer(minLength: 0)
              if store.selectedID == theme.id {
                Symbol("checkmark").foregroundStyle(Color.accentColor)
              }
            }.contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("theme-" + theme.id)
          .accessibilityAddTraits(store.selectedID == theme.id ? .isSelected : [])
          .swipeActions {
            if !theme.isBuiltIn {
              Button("Remove", role: .destructive) { store.remove(theme.id) }
            }
          }
        }
      } footer: {
        Text(
          """
          A theme is a folder ending in .notecrafttheme with a theme.json, and the fonts and icons \
          it names. Swipe an added theme to remove it.
          """)
      }
      Section {
        Button("Add a theme…") { importing = true }.accessibilityIdentifier("addTheme")
      }
    }
    .navigationTitle(tr("Theme"))
    #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
    #endif
    .fileImporter(isPresented: $importing, allowedContentTypes: [.noteCraftTheme, .folder]) { result in
      do {
        let theme = try ThemeStore.shared.install(from: try result.get())
        ThemeStore.shared.select(theme.id)
      } catch { message = error.localizedDescription }
    }
    .alert(
      tr("This theme could not be added"),
      isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })
    ) {
      Button("OK") { message = nil }
    } message: {
      Text(message ?? "")
    }
  }

  private static func detail(_ theme: Theme) -> String {
    var parts: [String] = []
    if !theme.author.isEmpty { parts.append(theme.author) }
    switch theme.schemes.count {
    case 2: parts.append("Light and dark")
    default: parts.append(theme.schemes.contains(.dark) ? "Dark" : "Light")
    }
    return parts.joined(separator: " · ")
  }
}

// A small picture of a theme: its background, bar, accent and text.
struct ThemePreview: View {
  let theme: Theme

  var body: some View {
    let store = ThemeStore.shared
    let preferred: ThemeScheme =
      switch store.mode {
      case .light: .light
      case .dark: .dark
      case .system: store.systemScheme
      }
    let palette = theme.palette(for: theme.scheme(preferring: preferred), base: .standard)
    func fill(_ token: ThemeColorToken) -> Color {
      guard let c = palette[token] else { return .clear }
      return Color(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }
    return ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: 10).fill(fill(.background))
      VStack(alignment: .leading, spacing: 5) {
        RoundedRectangle(cornerRadius: 3).fill(fill(.toolBar)).frame(height: 10)
        HStack(spacing: 4) {
          Circle().fill(fill(.accent)).frame(width: 9, height: 9)
          Circle().fill(fill(.secondaryAccent)).frame(width: 9, height: 9)
          Circle().fill(fill(.favorite)).frame(width: 9, height: 9)
        }
        RoundedRectangle(cornerRadius: 2).fill(fill(.textPrimary)).frame(width: 36, height: 4)
        RoundedRectangle(cornerRadius: 2).fill(fill(.textSecondary)).frame(width: 24, height: 4)
      }.padding(7)
    }
    .frame(width: 64, height: 52)
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.gray.opacity(0.35), lineWidth: 0.5))
  }
}

#if os(iOS)
  // What became of every touch of Pencil since the app was started. Whether a stroke was lost by the
  // app or never reached it cannot be told by looking at the paper.
  private struct StrokeCheckSection: View {
    // Read when Settings opens: nobody writes while it is up.
    @State private var tally = InkLog.shared.tally

    var body: some View {
      Section {
        LabeledContent("Pencil touches", value: tally.touches.formatted())
        LabeledContent("Saved from being lost", value: tally.rescued.formatted())
        LabeledContent("Beside the page or on buttons", value: tally.onControls.formatted())
        LabeledContent("Not accounted for", value: tally.unexplained.formatted())
          .accessibilityIdentifier("strokesUnaccounted")
        Button("Start counting again") {
          InkLog.shared.tally = InkTally()
          tally = InkTally()
        }.disabled(tally == InkTally())
      } header: {
        Text("Stroke check")
      } footer: {
        Text(
          """
          Counted on this iPad since the app was started, and never sent anywhere. If a stroke is \
          missing although nothing is unaccounted for, Pencil did not reach the app: check that its \
          tip is tight and that it is charged.
          """)
      }
    }
  }
#endif
