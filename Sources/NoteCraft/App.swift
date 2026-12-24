import NoteCraftCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
  static let noteCraft = UTType(exportedAs: "app.notecraft.notebook", conformingTo: .package)
}
struct NoteDocument: FileDocument {
  static let readableContentTypes: [UTType] = [.noteCraft]
  var package: NotebookPackage
  init(package: NotebookPackage = NotebookPackage()) { self.package = package }
  init(configuration: ReadConfiguration) throws {
    package = try NotebookPackage(fileWrapper: configuration.file)
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    try package.fileWrapper()
  }
}
@main struct NoteCraftApp: App {
  @Environment(\.scenePhase) private var scenePhase
  init() {
    MemoryPressure.observe()
    #if DEBUG
      if CommandLine.arguments.contains("--ui-test-reset-input") {
        UserDefaults.standard.removeObject(forKey: "keepZoomOnNewPage")
        // Everything a test can change in Settings starts from its default again.
        for key in [
          Preferences.pencilOnly, Preferences.holdToShape, Preferences.snapShapes, Preferences.scratchToErase,
          Preferences.circleToLasso, Preferences.gpuInk, Preferences.scribbleHint,
          Preferences.horizontalPages, Preferences.infiniteScroll, Preferences.stabilization,
          Preferences.pullToAddPage, Preferences.showPageIndicator, Preferences.showZoomIndicator,
          Preferences.undoRedoPosition, Preferences.toolbarOrder, Preferences.toolbarHidden,
          Preferences.calculatorColor, Preferences.calculatorWidth, Preferences.calculatorIntroSeen,
          Preferences.calculatorRecognition,
          Preferences.tapeColor, Preferences.tapeWidth, Preferences.tapePattern,
          Preferences.straightTape, Preferences.findHandwriting, Preferences.searchDocuments,
          AppLock.enabledKey, AppLock.delayKey,
          LanguageStore.defaultsKey,
          "appearanceTheme", "appearanceMode", "appearanceAccent", "appearanceSecondary",
          "savedStorages", "activeStorageID", "vaultBookmark", "readingPositions",
          "marketplaceAddress", "openDocuments", "openWindows",
        ] {
          UserDefaults.standard.removeObject(forKey: key)
        }
      }
      // Notebooks scroll vertically unless told otherwise; the paging tests ask for the row.
      if CommandLine.arguments.contains("--ui-test-horizontal-pages") {
        UserDefaults.standard.set(true, forKey: "horizontalNotebookPages")
      }
    #endif
  }
  var body: some Scene {
    // A window may be opened for a document (`NewWindowButton`); the first one and ⌘N have no request.
    WindowGroup("NotesCraft", id: NewWindowButton.windowID, for: WindowRequest.self) { $request in
      // The app lock covers the content as the app leaves the foreground, and asks for the device's
      // check on return (AppLock). A cold start is active without a change, hence the appearance too.
      // `scenePhase` read here is that of the whole app: active while any window is.
      ThemedRoot { VaultRoot(request: request) }.readsCompactWidth().pinsWindowSizeForTests()
        .pinsWindowWidthForTests()
        .onAppear { AppLock.shared.scenePhaseChanged(scenePhase) }
    }
    .onChange(of: scenePhase) { AppLock.shared.scenePhaseChanged(scenePhase) }
    .commands { WorkspaceCommands() }
  }
}
