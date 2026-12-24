import Foundation
import ImageIO
import NoteCraftCore
import Observation
import PDFKit
#if os(iOS)
  import UIKit
#endif

struct SavedStorage: Codable, Identifiable {
  let id: UUID
  var name: String
  var path: String
  var bookmark: Data
}
private struct ReadingPosition: Codable {
  var pageID: UUID
  var index: Int
}

// What was open when the app last went away: which documents, which of them was in front, whether the
// library was showing and in which folder. It comes back the way it was left, as after a restart of
// the iPad.
struct OpenState: Codable, Equatable {
  var storageID: UUID?
  var folder: String?
  var documents: [String] = []
  var active: String?
  var showLibrary = true
}

struct WorkspaceTab: Identifiable, Equatable {
  let id: UUID
  var title: String
  var selected: Bool
}
@MainActor @Observable final class EditHistory {
  var undo: [NotebookPackage] = []
  var redo: [NotebookPackage] = []
}

@MainActor @Observable final class VaultSession: Identifiable {
  let id = UUID()
  let history = EditHistory()
  // The recording of this notebook belongs to the session: it goes on while the tab is in the background.
  let recorder = RecordingController()
  var url: URL
  let entryKind: VaultEntryKind
  var document: NoteDocument
  var markdown: String = ""
  var dirty = false
  var status = tr("Saved")
  var saving = false
  var stamp: FileStamp?
  var currentPageIndex = 0
  var savedRevision: UInt64
  var sidecarURL: URL?
  var diskSidecarRevision: UInt64?
  // The package beside the PDF belongs to the PDF as it was before another application changed it, and holds
  // something. Before anything is written there it is set aside (`setAsideEarlierPackage`).
  var earlierPackage = false
  var generation: UInt64 = 0
  var lastSavedGeneration: UInt64 = 0
  var lastFailure: String?
  @ObservationIgnored var saveTask: Task<Void, Never>?
  // The page last written to the reading positions, so a stroke on the same page writes nothing.
  @ObservationIgnored var rememberedPage: UUID?
  // A search of the library led here: the document opens with it, and the word is marked.
  @ObservationIgnored var searchRequest: String?
  init(url: URL, kind: VaultEntryKind, package: NotebookPackage, stamp: FileStamp? = nil) {
    self.url = url
    self.entryKind = kind
    self.document = NoteDocument(package: package)
    self.stamp = stamp
    self.savedRevision = package.notebook.revision
    // The place of the notebook now, not when the recording started: it may have been renamed or moved.
    recorder.currentPackage = { [weak self] in self?.packageURL }
  }
  // The package that holds the document's manifest and the sound of its recordings: the notebook itself, or
  // the one beside a PDF. A text file has none.
  var packageURL: URL? {
    switch entryKind {
    case .notebook, .whiteboard: url
    case .pdf: sidecarURL
    default: nil
    }
  }
  // A PDF gets its package with the first save. A recording needs it before that: the sound goes there, and a
  // recording that was cut off is found again by the notebook ID the package keeps. Not while a save runs: that
  // one writes the package itself, together with a newer PDF.
  func makePackageBesidePDF(with packages: PackageStore) async {
    guard entryKind == .pdf, let sidecarURL, let digest = stamp?.digest,
      !FileManager.default.fileExists(atPath: sidecarURL.path)
    else { return }
    var package = document.package
    package.setPDF(digest)
    do {
      try await packages.save(package, to: sidecarURL, createOnly: true)
      diskSidecarRevision = package.notebook.revision
    } catch {
      // Without it the recording waits in the journal and is offered again.
    }
  }
  var title: String {
    entryKind == .markdown
      ? url.deletingPathExtension().lastPathComponent : document.package.notebook.title
  }
}

@MainActor @Observable final class VaultController {
  // One per window: the storage folder, the tabs, the active one, the library folder and whether the
  // library shows. What the windows have in common is `VaultShared`.
  @ObservationIgnored let windowID = UUID()
  @ObservationIgnored let shared: VaultShared
  // The name the system keeps with this window, under which its state is found after a restart.
  @ObservationIgnored var windowKey: String?
  @ObservationIgnored var inBackground = false
  #if os(iOS)
    @ObservationIgnored weak var scene: UIWindowScene?
  #endif
  // The page this window shows of each document: two windows can be at different places of one.
  private var places: [UUID: ReadingPosition] = [:]
  var root: URL?
  var folder: URL?
  var entries: [VaultEntry] = []
  var sessions: [VaultSession] = []
  var activeID: UUID?
  // The way back from a followed link (the Back pill).
  var linkReturn: LinkReturn?
  var error: String?
  var busy = false
  var showLibrary = true
  var favorites: Set<String> = []
  var favoriteEntries: [VaultEntry] = []
  var trashItems: [TrashItem] = []
  var lockedPDF: VaultEntry?
  var managing: Bool {
    get { shared.isManaging }
    set { shared.setManaging(self, newValue) }
  }
  @ObservationIgnored private let preferences: UserDefaults
  var storages: [SavedStorage] = []
  var activeStorageID: UUID?
  @ObservationIgnored private var restoredStorage = false
  // While the open documents are brought back, the half-way state is not remembered.
  @ObservationIgnored private var restoringOpenState = false
  private static let openStateKey = "openDocuments"
  private static let windowStatesKey = "openWindows"
  init(preferences: UserDefaults = .standard, shared: VaultShared = VaultShared()) {
    self.preferences = preferences
    self.shared = shared
    if let data = preferences.data(forKey: "savedStorages") {
      storages = (try? JSONDecoder().decode([SavedStorage].self, from: data)) ?? []
    }
    activeStorageID = preferences.string(forKey: "activeStorageID").flatMap(UUID.init(uuidString:))
    shared.add(self)
  }
  var files: VaultFiles { shared.files }
  var packages: PackageStore { shared.packages }
  // What the autosave waits for; a test brings its own so it does not hold up other tests.
  @ObservationIgnored var inkActivity = InkActivity.shared
  // Makes handwriting findable; the app sets it, a test only when it is about that.
  @ObservationIgnored var handwriting: HandwritingIndex?
  // Makes the text of all documents findable in the library; set like `handwriting`.
  @ObservationIgnored var library: LibraryIndex?
  @ObservationIgnored private var listGeneration = 0
  var active: VaultSession? { sessions.first { $0.id == activeID } }
  var tabs: [WorkspaceTab] {
    sessions.map { WorkspaceTab(id: $0.id, title: $0.title, selected: $0.id == activeID) }
  }
  func choose(_ url: URL, storageID: UUID? = nil) async {
    guard !busy else { return }
    busy = true
    defer { busy = false }
    for session in sessions {
      rememberPage(session, index: page(of: session))
      session.saveTask?.cancel()
      while session.saving { try? await Task.sleep(for: .milliseconds(20)) }
      await save(session)
    }
    guard !sessions.contains(where: \.dirty) else {
      error = tr("Unable to switch storage until open changes are saved.")
      return
    }
    let scoped = url.startAccessingSecurityScopedResource()
    // Another window may have added a folder since this one started.
    storages = stored([SavedStorage].self, "savedStorages") ?? storages
    do {
      // Validate the new location before releasing the current folder's access.
      _ = try await files.list(url)
      let bookmark = try url.bookmarkData(
        options: Self.bookmarkCreation, includingResourceValuesForKeys: nil, relativeTo: nil)
      let existing = storages.firstIndex { $0.id == storageID || $0.path == url.vaultPath }
      let storage = SavedStorage(
        id: existing.map { storages[$0].id } ?? UUID(),
        name: url.lastPathComponent, path: url.vaultPath, bookmark: bookmark)
      if let existing { storages[existing] = storage } else { storages.append(storage) }
      if let root { root.stopAccessingSecurityScopedResource() }
      root = url
      folder = url
      activeStorageID = storage.id
      preferences.set(try JSONEncoder().encode(storages), forKey: "savedStorages")
      preferences.set(storage.id.uuidString, forKey: "activeStorageID")
      preferences.set(bookmark, forKey: "vaultBookmark")
      let closing = sessions
      sessions = []
      places = [:]
      activeID = nil
      for session in closing { await released(session) }
      showLibrary = true
      persistOpenState()
      loadFavorites()
      favoriteEntries = []
      entries = []
      trashItems = []
      error = nil
      handwriting?.opened(storage: storage.id.uuidString, documents: url)
      await refresh()
    } catch {
      if scoped { url.stopAccessingSecurityScopedResource() }
      self.error = error.localizedDescription
    }
  }
  // A sandboxed Mac app can only reach a folder again through a security-scoped bookmark; on iOS the
  // minimal bookmark of the picker's URL is what keeps access.
  #if targetEnvironment(macCatalyst)
    private static let bookmarkCreation: URL.BookmarkCreationOptions = [.withSecurityScope]
    private static let bookmarkResolution: URL.BookmarkResolutionOptions = [.withSecurityScope]
  #else
    private static let bookmarkCreation: URL.BookmarkCreationOptions = [.minimalBookmark]
    private static let bookmarkResolution: URL.BookmarkResolutionOptions = []
  #endif
  private func resolveBookmark(_ data: Data) throws -> URL {
    var stale = false
    return try URL(
      resolvingBookmarkData: data, options: Self.bookmarkResolution, relativeTo: nil,
      bookmarkDataIsStale: &stale)
  }
  func selectStorage(_ storage: SavedStorage) async {
    do { await choose(try resolveBookmark(storage.bookmark), storageID: storage.id) } catch {
      self.error =
        tr("Unable to open \(storage.name). Re-add the folder to restore access. \(error.localizedDescription)")
    }
  }
  // Brings a window back: with what it showed if the system restored it, with the document it was
  // opened for, or, as the first window of a start, with what was open last. Any other new window
  // starts in the library.
  func restoreLastStorage(request: WindowRequest? = nil) async {
    guard !restoredStorage else { return }
    restoredStorage = true
    // Read before the storage is opened: opening it starts from nothing and would write that down.
    let saved = stateToRestore(request)
    shared.hasRestored = true
    restoringOpenState = true
    defer {
      restoringOpenState = false
      persistOpenState()
    }
    let wanted = saved?.storageID ?? activeStorageID
    if let storage = storages.first(where: { $0.id == wanted }) ?? storages.first {
      await selectStorage(storage)
      if let saved, saved.storageID == storage.id { await restoreOpenState(saved) }
    } else if let previous = previousFolder() {
      await choose(previous)
    }
  }

  // MARK: open documents

  private func stored<Value: Decodable>(_ type: Value.Type, _ key: String) -> Value? {
    preferences.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
  }
  private func stateToRestore(_ request: WindowRequest?) -> OpenState? {
    if let windowKey, let state = stored(WindowStates.self, Self.windowStatesKey)?[windowKey] { return state }
    if let request {
      let path = request.path
      return OpenState(
        storageID: request.storageID,
        folder: path.map { URL(fileURLWithPath: $0).deletingLastPathComponent().vaultPath },
        documents: path.map { [$0] } ?? [], active: path, showLibrary: path == nil)
    }
    return shared.hasRestored ? nil : stored(OpenState.self, Self.openStateKey)
  }

  func persistOpenState() {
    guard !restoringOpenState, root != nil else { return }
    let state = OpenState(
      storageID: activeStorageID, folder: folder?.vaultPath, documents: sessions.map { $0.url.vaultPath },
      active: active?.url.vaultPath, showLibrary: showLibrary)
    // The window in front says what comes back when the system has forgotten its windows.
    if shared.front === self { preferences.set(try? JSONEncoder().encode(state), forKey: Self.openStateKey) }
    guard let windowKey else { return }
    var states = stored(WindowStates.self, Self.windowStatesKey) ?? WindowStates()
    states.set(state, for: windowKey, at: .now)
    preferences.set(try? JSONEncoder().encode(states), forKey: Self.windowStatesKey)
  }

  // Opens again what was open, the document that was in front first so it is there at once, then puts
  // the tabs back in their order. A document that is gone or cannot be read is left out quietly.
  private func restoreOpenState(_ state: OpenState) async {
    guard let root, sessions.isEmpty else { return }
    let inside = { (path: String) in path == root.vaultPath || path.hasPrefix(root.vaultPath + "/") }
    var isFolder: ObjCBool = false
    if let path = state.folder, inside(path),
      FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue
    {
      await navigate(URL(fileURLWithPath: path, isDirectory: true))
    }
    let previousError = error
    var listings: [String: [VaultEntry]] = [:]
    let first = state.active.map { [$0] } ?? []
    for path in first + state.documents.filter({ $0 != state.active }) where inside(path) {
      let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
      if listings[parent.path] == nil { listings[parent.path] = (try? await files.list(parent)) ?? [] }
      guard let entry = listings[parent.path]?.first(where: { $0.url.vaultPath == path }),
        entry.kind != .folder
      else { continue }
      await open(entry)
    }
    // Neither a failed open nor a locked PDF is worth a dialog at launch.
    error = previousError
    lockedPDF = nil
    let order = Dictionary(uniqueKeysWithValues: state.documents.enumerated().map { ($1, $0) })
    sessions.sort { (order[$0.url.vaultPath] ?? .max) < (order[$1.url.vaultPath] ?? .max) }
    if let path = state.active, let session = sessions.first(where: { $0.url.vaultPath == path }) {
      activeID = session.id
    } else {
      activeID = sessions.last?.id
    }
    showLibrary = state.showLibrary || sessions.isEmpty
  }
  func previousFolder() -> URL? {
    guard let data = preferences.data(forKey: "vaultBookmark") else { return nil }
    return try? resolveBookmark(data)
  }
  private var readingPositions: [String: ReadingPosition] {
    get {
      guard let data = preferences.data(forKey: "readingPositions") else { return [:] }
      return (try? JSONDecoder().decode([String: ReadingPosition].self, from: data)) ?? [:]
    }
    set { preferences.set(try? JSONEncoder().encode(newValue), forKey: "readingPositions") }
  }
  func page(of session: VaultSession) -> Int {
    let last = max(0, session.document.package.notebook.pages.count - 1)
    return min(max(0, places[session.id]?.index ?? session.currentPageIndex), last)
  }
  // Another window changed the document: this one stays on its page when pages were added, moved or
  // deleted before it, and goes to the one that took its place when its own is gone.
  private func followPage(of session: VaultSession) {
    guard let place = places[session.id] else { return }
    let pages = session.document.package.notebook.pages
    guard !pages.isEmpty, !pages.indices.contains(place.index) || pages[place.index].id != place.pageID
    else { return }
    let index = pages.firstIndex { $0.id == place.pageID } ?? min(place.index, pages.count - 1)
    places[session.id] = ReadingPosition(pageID: pages[index].id, index: index)
  }
  func rememberPage(_ session: VaultSession, index: Int) {
    guard session.entryKind != .markdown && session.entryKind != .image,
      !session.document.package.notebook.pages.isEmpty
    else { return }
    let pages = session.document.package.notebook.pages
    let index = min(max(0, index), pages.count - 1)
    if places[session.id]?.index != index || places[session.id]?.pageID != pages[index].id {
      places[session.id] = ReadingPosition(pageID: pages[index].id, index: index)
    }
    // Every stroke makes its page the active one and ends up here. Decoding, encoding and writing
    // all reading positions for a page that did not change cost a slice of every stroke.
    guard session.currentPageIndex != index || session.rememberedPage != pages[index].id else {
      return
    }
    session.currentPageIndex = index
    session.rememberedPage = pages[index].id
    var positions = readingPositions
    positions[session.url.vaultPath] = ReadingPosition(pageID: pages[index].id, index: index)
    readingPositions = positions
  }
  func relocateReadingPositions(_ source: URL, to destination: URL, copy: Bool = false) {
    var positions = readingPositions
    for (path, position) in positions
    where path == source.vaultPath || path.hasPrefix(source.vaultPath + "/") {
      let suffix = String(path.dropFirst(source.vaultPath.count))
      positions[destination.vaultPath + suffix] = position
      if !copy { positions.removeValue(forKey: path) }
    }
    readingPositions = positions
  }
  private var favoritesKey: String { "favorites." + (root?.absoluteString ?? "") }
  func persistFavorites() { preferences.set(Array(favorites), forKey: favoritesKey) }
  private func loadFavorites() {
    let paths = preferences.stringArray(forKey: favoritesKey) ?? []
    favorites = Set(paths.map { URL(fileURLWithPath: $0).vaultPath })
  }
  // Another window changed the files or favorites of the folder this one shows.
  private func followNeighbour() async {
    loadFavorites()
    if showLibrary { await refresh() }
  }
  func tellNeighbours() {
    for window in shared.neighbours(of: self) { Task { await window.followNeighbour() } }
  }
  func favorite(_ entry: VaultEntry) {
    if favorites.contains(entry.url.vaultPath) {
      favorites.remove(entry.url.vaultPath)
    } else {
      favorites.insert(entry.url.vaultPath)
    }
    persistFavorites()
    tellNeighbours()
    Task { await refreshFavorites() }
  }
  func refreshFavorites() async {
    let requested = favorites
    let parents = Set(requested.map { URL(fileURLWithPath: $0).deletingLastPathComponent() })
    var result: [VaultEntry] = []
    for parent in parents {
      if let entries = try? await files.list(parent) {
        result += entries.filter { requested.contains($0.url.vaultPath) }
      }
    }
    if requested == favorites {
      favoriteEntries = result.sorted {
        $0.title.localizedStandardCompare($1.title) == .orderedAscending
      }
    }
  }
  func refresh() async {
    guard let folder else { return }
    listGeneration += 1
    let token = listGeneration
    do {
      let result = try await files.list(folder)
      if token == listGeneration { entries = result }
      lookThroughLibrary()
      await refreshFavorites()
      if let root { trashItems = try await files.trashItems(in: root) }
    } catch { self.error = error.localizedDescription }
  }
  func navigate(_ url: URL) async {
    folder = url
    await refresh()
    persistOpenState()
  }
  func open(_ entry: VaultEntry) async {
    if entry.kind == .folder {
      await navigate(entry.url)
      return
    }
    if let existing = sessions.first(where: { $0.url.vaultPath == entry.url.vaultPath }) {
      show(existing)
      return
    }
    // Open in another window: this window shows that same session, never a second copy of it.
    if let live = shared.session(at: entry.url.vaultPath) {
      show(live)
      return
    }
    busy = true
    defer { busy = false }
    do {
      let session: VaultSession
      switch entry.kind {
      case .notebook, .whiteboard:
        session = VaultSession(
          url: entry.url, kind: entry.kind, package: try await packages.read(from: entry.url))
      case .pdf:
        let snapshot = try await files.read(entry.url)
        let sidecar = entry.url.deletingLastPathComponent().appendingPathComponent(
          "." + entry.url.lastPathComponent + ".notecraft")
        let cached = try? await packages.read(from: sidecar)
        // The PDF digest prevents a stale editable sidecar from masking edits made by another application.
        let useCache = cached?.belongs(toPDF: snapshot.stamp.digest) == true
        let package: NotebookPackage
        if useCache, let cached {
          package = cached
        } else {
          package = try await ImportEngine().pdf(entry.url)
        }
        var namedPackage = package
        namedPackage.notebook.title = entry.title
        session = VaultSession(
          url: entry.url, kind: .pdf, package: namedPackage, stamp: snapshot.stamp)
        session.sidecarURL = sidecar
        session.diskSidecarRevision = cached?.notebook.revision
        if !useCache, FileManager.default.fileExists(atPath: sidecar.path) {
          session.earlierPackage = cached?.notebook.holdsSomething ?? true
          // Its sound belongs to the notes in it, not to the PDF as it is now.
          session.recorder.offersLeftovers = !session.earlierPackage
        }
        session.recorder.preparePackage = { [weak self, weak session, packages] in
          guard let session else { return }
          while session.saving { try? await Task.sleep(for: .milliseconds(50)) }
          if session.earlierPackage, let kept = try? await self?.setAsideEarlierPackage(of: session) {
            self?.error = kept
          }
          await session.makePackageBesidePDF(with: packages)
        }
      case .markdown:
        let snapshot = try await files.read(entry.url)
        guard let text = String(data: snapshot.data, encoding: .utf8) else {
          throw PackageError.invalidPackage
        }
        session = VaultSession(
          url: entry.url, kind: .markdown, package: NotebookPackage(), stamp: snapshot.stamp)
        session.markdown = text
      case .image:
        let snapshot = try await files.read(entry.url)
        let name = entry.url.lastPathComponent
        var page = Page(paper: Paper(pattern: .blank))
        guard let image = CGImageSourceCreateWithData(snapshot.data as CFData, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [String: Any],
          let pixelWidth = properties[kCGImagePropertyPixelWidth as String] as? Double,
          let pixelHeight = properties[kCGImagePropertyPixelHeight as String] as? Double,
          pixelWidth > 0, pixelHeight > 0
        else { throw PackageError.invalidPackage }
        let scale = min(1, 1000 / max(pixelWidth, pixelHeight))
        let size = Point(pixelWidth * scale, pixelHeight * scale)
        page.backgroundSize = Point(size.x + 60, size.y + 60)
        page.images = [
          PageAsset(filename: name, frame: Rect(x: 30, y: 30, width: size.x, height: size.y))
        ]
        session = VaultSession(
          url: entry.url, kind: .image,
          package: NotebookPackage(
            notebook: Notebook(title: entry.title, pages: [page]), assets: [name: snapshot.data]),
          stamp: snapshot.stamp)
      default:
        error = tr("This file type can be browsed, but is not editable in NotesCraft.")
        return
      }
      if let position = readingPositions[session.url.vaultPath] {
        let pages = session.document.package.notebook.pages
        session.currentPageIndex =
          pages.firstIndex(where: { $0.id == position.pageID })
          ?? min(max(0, position.index), max(0, pages.count - 1))
      }
      // Two windows that come back together read the same file at the same time: the first one there wins.
      if let live = shared.session(at: entry.url.vaultPath) {
        show(live)
        return
      }
      show(session)
      readHandwriting(of: session)
      // The app ended before the PDF itself was written: this save writes it.
      if let digest = session.stamp?.digest, session.document.package.isNewer(thanPDF: digest) { changed(session) }
    } catch PackageError.lockedPDF {
      lockedPDF = entry
    } catch { self.error = error.localizedDescription }
  }
  private func show(_ session: VaultSession) {
    if !sessions.contains(where: { $0 === session }) {
      sessions.append(session)
      let pages = session.document.package.notebook.pages
      if pages.indices.contains(session.currentPageIndex) {
        places[session.id] = ReadingPosition(
          pageID: pages[session.currentPageIndex].id, index: session.currentPageIndex)
      }
    }
    activeID = session.id
    showLibrary = false
    shared.used(self)
    persistOpenState()
  }
  func importImageNotebook(_ session: VaultSession) async {
    guard session.entryKind == .image, !busy else { return }
    busy = true
    let destination = await files.availableURL(
      in: session.url.deletingLastPathComponent(),
      title: session.title, extension: "notecraft")
    do {
      var package = session.document.package
      // Existing annotation data remains recoverable by importing it into a notebook.
      let sidecar = await files.sidecar(for: session.url)
      if let previous = try? await packages.read(from: sidecar),
        let digest = session.stamp?.digest, previous.belongs(toPDF: digest)
      {
        package = previous
      }
      package.notebook.id = UUID()
      package.notebook.title = session.title
      package.setPDF(nil)
      try await packages.save(package, to: destination, createOnly: true)
      await refresh()
      busy = false
      await open(
        VaultEntry(url: destination, kind: .notebook, title: session.title, modified: Date()))
    } catch {
      busy = false
      self.error = error.localizedDescription
    }
  }
  func changed(_ session: VaultSession) {
    guard session.entryKind != .image else { return }
    shared.used(self)
    for window in shared.windows where window !== self { window.followPage(of: session) }
    session.generation += 1
    // Observed properties notify on every write, also of the same value: written once per stroke
    // they would redraw whatever shows them.
    if !session.dirty { session.dirty = true }
    let unsaved = tr("Unsaved changes")
    if session.status != unsaved { session.status = unsaved }
    handwriting?.changed(session)
    scheduleSave(session)
  }
  // The autosave after a pause in the edits. It is the heaviest thing the app does on its own (the
  // whole notebook is encoded again, a PDF is exported again), so it runs at a low priority and
  // starts only when the pen has been up for a moment: a save that begins as the next stroke does
  // takes the frames that stroke needs. Leaving the app, closing and switching documents still
  // save at once.
  private func scheduleSave(_ session: VaultSession) {
    session.saveTask?.cancel()
    let activity = inkActivity
    session.saveTask = Task(priority: .utility) {
      try? await Task.sleep(for: .milliseconds(600))
      guard !Task.isCancelled else { return }
      await activity.idle(grace: .seconds(1), maxWait: .seconds(10))
      guard !Task.isCancelled else { return }
      await save(session, background: true)
    }
  }
  // `background`: the debounced autosave. Whatever was written while it ran is saved by the next
  // scheduled one, not by an immediate second pass, which on a long document would be a second
  // export started under the pen for as long as the writing goes on.
  func save(_ session: VaultSession, background: Bool = false) async {
    guard session.entryKind != .image, session.dirty, !session.saving, !managing else { return }
    session.saving = true
    session.status = tr("Saving…")
    let generation = session.generation
    let recordings = session.recorder.awaitingSave
    if session.entryKind != .markdown {
      // Applied to the live document too, so the broken reference stops resurfacing.
      var repaired = session.document.package
      if !repaired.pruneMissingAssets().isEmpty { session.document.package = repaired }
    }
    let snapshot = session.document.package
    var kept: String?
    do {
      switch session.entryKind {
      case .markdown:
        session.stamp = try await files.write(
          Data(session.markdown.utf8), to: session.url, expected: session.stamp)
      case .pdf:
        let pdf = try await DocumentRenderWorker.shared.exportPDF(snapshot, yielding: background)
        // The package first, and it names both PDFs: the one that is there and the one that comes now. If the
        // app ends in between, it still belongs to its PDF; the other way round it would be taken for the
        // package of an older one, and the notes, the tape, the typed text and the recordings would be gone.
        if session.earlierPackage { kept = try await setAsideEarlierPackage(of: session) }
        if let sidecar = session.sidecarURL {
          var editable = snapshot
          editable.setPDF(await files.stamp(of: pdf).digest, replacing: session.stamp?.digest)
          try await packages.save(
            editable, to: sidecar, expectedRevision: session.diskSidecarRevision)
          session.diskSidecarRevision = editable.notebook.revision
        }
        session.stamp = try await files.write(pdf, to: session.url, expected: session.stamp)
      default:
        try await packages.save(snapshot, to: session.url, expectedRevision: session.savedRevision)
      }
      session.lastFailure = nil
      session.recorder.saved(recordings)
      RecoveryCopies.shared.saved(session)
      session.savedRevision = snapshot.notebook.revision
      session.lastSavedGeneration = generation
      session.dirty = session.generation != generation
      session.status = session.dirty ? tr("Unsaved changes") : tr("Saved")
      if let kept { error = kept }
    } catch {
      session.status = tr("Save failed")
      // What is unsaved is kept outside the memory too, in case the system ends the app before the
      // save works again (RecoveryCopies).
      RecoveryCopies.shared.failed(session, storageID: activeStorageID?.uuidString)
      // Every later edit retries the save; one dialog per distinct failure is enough.
      if session.lastFailure != error.localizedDescription { self.error = error.localizedDescription }
      session.lastFailure = error.localizedDescription
    }
    session.saving = false
    if session.dirty && session.generation != generation && session.lastFailure == nil {
      if background { scheduleSave(session) } else { await save(session) }
    }
  }
  // Another application changed the PDF since it was written on here, so it was read again, and the package beside
  // it is about to be written anew. The one that is there becomes a notebook of its own next to the PDF: its notes,
  // tape, typed text and recordings are in no PDF. Returns what to tell the person.
  private func setAsideEarlierPackage(of session: VaultSession) async throws -> String? {
    guard session.earlierPackage, let sidecar = session.sidecarURL else { return nil }
    let name = tr("\(session.title) (earlier notes)")
    let url = await files.availableURL(
      in: session.url.deletingLastPathComponent(), title: name, extension: "notecraft")
    try await files.setAside(sidecar, as: url)
    session.earlierPackage = false
    session.diskSidecarRevision = nil
    session.recorder.offersLeftovers = true
    if var package = try? await packages.read(from: url) {
      let revision = package.notebook.revision
      package.setPDF(nil)
      package.notebook.title = url.deletingPathExtension().lastPathComponent
      package.notebook.revision += 1
      try? await packages.save(package, to: url, expectedRevision: revision)
    }
    if showLibrary { await refresh() }
    return tr(
      "Another app changed “\(session.title)”. What you had written on it before is kept in “\(url.deletingPathExtension().lastPathComponent)”."
    )
  }
  func saveCopy(_ session: VaultSession) async {
    let ext = session.entryKind == .markdown ? session.url.pathExtension : "notecraft"
    let destination = await files.availableURL(
      in: session.url.deletingLastPathComponent(), title: session.title + " copy", extension: ext)
    do {
      if session.entryKind == .markdown {
        try await files.write(
          Data(session.markdown.utf8), to: destination, expected: nil, createOnly: true)
      } else {
        var copy = session.document.package
        // A document of its own: links and addresses find documents by this id.
        copy.notebook.id = UUID()
        copy.setPDF(nil)
        try await packages.save(copy, to: destination)
        // The copy keeps the audio of the recordings it lists.
        let source = session.packageURL
        try? await Task.detached(priority: .utility) {
          if let source { try RecordingFiles.copyAll(from: source, to: destination) }
        }.value
      }
      session.saveTask?.cancel()
      // The writing is in the new document now.
      RecoveryCopies.shared.saved(session)
      // A window that still held it would go on failing to save it.
      for window in shared.windows { window.drop([session.id]) }
      await released(session)
      persistOpenState()
      await refresh()
      let candidates = try await files.list(destination.deletingLastPathComponent())
      if let copy = candidates.first(where: {
        $0.url.standardizedFileURL.path == destination.standardizedFileURL.path
      }) {
        await open(copy)
      }
    } catch { self.error = error.localizedDescription }
  }
  func library() async {
    let previous = active
    if let previous { rememberPage(previous, index: page(of: previous)) }
    showLibrary = true
    persistOpenState()
    if let previous { await save(previous) }
    await refresh()
  }
  func selectTab(_ id: UUID) async {
    let previous = active
    if let previous { rememberPage(previous, index: page(of: previous)) }
    activeID = id
    showLibrary = false
    shared.used(self)
    persistOpenState()
    if let previous { await save(previous) }
  }
  // Closes a document's tab. It is saved first and stays open if that fails, so closing never costs
  // what was written. Then the neighbouring tab comes up, or the library when none is left.
  func closeTab(_ id: UUID) async {
    guard let session = sessions.first(where: { $0.id == id }) else { return }
    rememberPage(session, index: page(of: session))
    session.saveTask?.cancel()
    while session.saving { try? await Task.sleep(for: .milliseconds(20)) }
    await save(session)
    guard !session.dirty else {
      error = tr("Unable to close “\(session.title)” because its changes could not be saved.")
      return
    }
    let position = sessions.firstIndex { $0.id == id } ?? 0
    // Closing the notebook ends its recording: the audio goes into the notebook before it is let go.
    await session.recorder.stop()
    sessions.removeAll { $0.id == id }
    places[id] = nil
    await released(session)
    if activeID == id {
      if sessions.isEmpty {
        activeID = nil
        showLibrary = true
      } else {
        activeID = sessions[min(position, sessions.count - 1)].id
      }
    }
    persistOpenState()
    if showLibrary { await refresh() }
  }
  // After this window let go of a document: with the last window that showed it, it is closed.
  func released(_ session: VaultSession) async {
    guard !shared.isOpen(session) else { return }
    await packages.releasePages(keeping: shared.windows.flatMap(\.sessions).compactMap(\.packageURL))
    await handwriting?.closed(session)
  }
  // Takes away the tabs of documents that are gone, without saving them.
  func drop(_ ids: Set<UUID>) {
    guard sessions.contains(where: { ids.contains($0.id) }) else { return }
    for session in sessions where ids.contains(session.id) {
      Task { await session.recorder.stop() }
    }
    sessions.removeAll { ids.contains($0.id) }
    for id in ids { places[id] = nil }
    if let activeID, ids.contains(activeID) {
      self.activeID = nil
      showLibrary = true
    }
    persistOpenState()
  }
  // The window is gone: closed by the person, or taken down by the system, which brings it back with
  // its state later.
  func windowClosed() async {
    for session in sessions {
      rememberPage(session, index: page(of: session))
      await session.recorder.stop()
      while session.saving { try? await Task.sleep(for: .milliseconds(20)) }
      if session.dirty { await save(session) }
    }
    persistOpenState()
    let closing = sessions
    shared.remove(self)
    // A document that could not be saved stays in its recovery copy (`save`).
    for session in closing { await released(session) }
    root?.stopAccessingSecurityScopedResource()
  }

  // MARK: handwriting

  private func readHandwriting(of session: VaultSession) {
    guard let handwriting, let root, let storage = activeStorageID?.uuidString else { return }
    handwriting.opened(session, storage: storage, documents: root)
  }
  // Switches the search in handwriting on or off, for the documents that are open too.
  func findHandwriting(_ on: Bool) async {
    guard let handwriting, handwriting.isOn != on else { return }
    await handwriting.setOn(on)
    guard on else { return }
    for window in shared.windows { window.readOpenHandwriting() }
  }
  private func readOpenHandwriting() {
    for session in sessions { readHandwriting(of: session) }
  }
  // Compares the storage folder with the texts that are kept for the library's search.
  func lookThroughLibrary() {
    guard let library, let root, let storage = activeStorageID?.uuidString else { return }
    library.look(storage: storage, documents: root)
  }
  func searchDocuments(_ on: Bool) async {
    guard let library, library.isOn != on else { return }
    await library.setOn(on)
    if on { lookThroughLibrary() }
  }
  // Everything in the storage folder that has the words: in its title, its text or its handwriting.
  func search(library text: String) async -> [LibraryHit] {
    guard let query = LibraryQuery(text) else { return [] }
    let storage = activeStorageID?.uuidString
    async let typed = library?.search(text, storage: storage) ?? []
    async let written = handwriting?.search(library: text, storage: storage, documents: root) ?? []
    var titles: [String: String] = [:], modified: [String: Date] = [:]
    if let storage, let library, library.isOn {
      titles = await library.store.titles(storage: storage)
      modified = await library.store.stamps(storage: storage).mapValues(\.modified)
    }
    return await LibraryHit.merged(typed, written: written, query: query, titles: titles, modified: modified)
  }
  // Opens a document at a page of it. When the document does not open, or has no such page, nothing is turned.
  func open(_ entry: VaultEntry, at place: ([Page]) -> Int?) async {
    await open(entry)
    guard let session = sessions.first(where: { $0.url.vaultPath == entry.url.vaultPath }) else { return }
    let pages = session.document.package.notebook.pages
    if let index = place(pages), pages.indices.contains(index) { rememberPage(session, index: index) }
  }
  // Opens what a search of the library found: the document, at the page, with the word marked.
  func open(_ hit: LibraryHit, at page: LibraryHit.Page?, query: String) async {
    guard let root else { return }
    let url = root.appendingPathComponent(hit.path)
    let listed = try? await files.list(url.deletingLastPathComponent())
    guard let entry = listed?.first(where: { $0.url.vaultPath == url.vaultPath }) else {
      error = tr("“\(hit.title)” is no longer there.")
      return
    }
    await open(entry)
    guard let session = sessions.first(where: { $0.url.vaultPath == url.vaultPath }) else { return }
    guard let page else { return }
    session.searchRequest = query
    // The page may be gone since it was read; then the search in the document tells. A PDF that was never opened
    // has no ids for its pages yet, only their order.
    let pages = session.document.package.notebook.pages
    let place = page.pageID.flatMap { id in pages.firstIndex { $0.id == id } }
      ?? (page.pageID == nil ? page.number.map { $0 - 1 } : nil)
    if let place, pages.indices.contains(place) { rememberPage(session, index: place) }
  }

  func create(title: String, paper: Paper, whiteboard: Bool = false) async {
    guard let folder else { return }
    var notebook = Notebook(title: title, pages: [Page(paper: paper)])
    #if DEBUG
      if !whiteboard && CommandLine.arguments.contains("--ui-test-large-notebook") {
        notebook.pages = (0..<300).map { _ in Page(paper: paper) }
      }
      // Page n holds n dots, so a test can tell which page is on screen from its stroke count.
      if !whiteboard && CommandLine.arguments.contains("--ui-test-numbered-notebook") {
        notebook.pages = (1...12).map { number in
          var page = Page(paper: paper)
          page.strokes = (0..<number).map { index in
            Stroke(
              samples: [Sample(point: Point(60 + Double(index) * 16, 60))], width: 6)
          }
          return page
        }
      }
      // Six pages that each hold a page of handwriting (about 1600 strokes), for measuring how
      // smoothly a heavy notebook scrolls and zooms.
      if !whiteboard && CommandLine.arguments.contains("--ui-test-dense-notebook") {
        notebook.pages = (0..<6).map { _ in
          var page = Page(paper: paper)
          for line in 0..<36 {
            for word in 0..<9 {
              for letter in 0..<5 {
                let x = 40 + Double(word) * 60 + Double(letter) * 10
                let y = 50 + Double(line) * 22
                let samples = (0..<30).map { i -> Sample in
                  let t = Double(i) / 29
                  return Sample(
                    point: Point(x + 6 * sin(t * 6.28), y + 14 * t), pressure: 0.3 + 0.6 * t,
                    altitude: 1)
                }
                page.strokes.append(Stroke(samples: samples, width: 1.5, style: .ballpoint))
              }
            }
          }
          return page
        }
      }
      // Writing on the last of three pages; `HandwritingIndex` reads it as the words of the argument.
      if !whiteboard && CommandLine.arguments.contains(where: { $0.hasPrefix("--ui-test-handwriting=") }) {
        notebook.pages = (0..<3).map { _ in Page(paper: paper) }
        notebook.pages[2].strokes = (0..<8).map { letter in
          Stroke(
            samples: (0..<24).map { i in
              let t = Double(i) / 23
              return Sample(point: Point(90 + Double(letter) * 34 + 26 * t, 200 + 16 * sin(t * 6.28)))
            }, width: 2)
        }
      }
      // Two pages of ink, each with a strip of tape under the line: two cards for the study flow.
      if !whiteboard && CommandLine.arguments.contains("--ui-test-study") {
        notebook.pages = (0..<2).map { _ in Page(paper: paper) }
        for index in notebook.pages.indices {
          var strokes = (0..<6).map { word in
            Stroke(
              samples: (0..<20).map { i in
                let t = Double(i) / 19
                return Sample(point: Point(90 + Double(word) * 60 + 40 * t, 200 + 12 * sin(t * 6.28)))
              }, width: 2)
          }
          if let strip = Stroke.tape(
            along: [Point(80, 260), Point(480, 260)], color: .yellow, width: 40, pattern: .stripes,
            straight: true)
          {
            strokes.append(strip)
          }
          notebook.pages[index].strokes = strokes
        }
      }
      // A short word with a ring drawn around it, for the Circle to Lasso flow.
      if !whiteboard && CommandLine.arguments.contains("--ui-test-ring-notebook") {
        func stroke(_ a: Point, _ b: Point) -> Stroke {
          Stroke(
            samples: (0..<12).map { i in
              let t = Double(i) / 11
              return Sample(point: Point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
            }, width: 2)
        }
        let ring = Stroke(
          samples: (0...80).map { i in
            let angle = -Double.pi / 2 + Double(i) / 80 * 2 * .pi
            return Sample(point: Point(300 + 80 * cos(angle), 300 + 80 * sin(angle)))
          }, width: 2)
        notebook.pages[0].strokes = [
          stroke(Point(270, 285), Point(285, 320)), stroke(Point(300, 285), Point(318, 320)), ring,
        ]
      }
    #endif
    notebook.kind = whiteboard ? .whiteboard : .notebook
    if whiteboard { notebook.pages[0].backgroundSize = Point(2000, 2000) }
    let url = await files.availableURL(in: folder, title: title, extension: "notecraft")
    do {
      try await packages.save(NotebookPackage(notebook: notebook), to: url)
      await refresh()
      tellNeighbours()
      if let entry = entries.first(where: {
        $0.url.standardizedFileURL.path == url.standardizedFileURL.path
      }) {
        await open(entry)
      }
    } catch { self.error = error.localizedDescription }
  }
  // A notebook that is already made, a planner say, saved to the folder and opened.
  func create(from package: NotebookPackage) async {
    guard let folder else {
      error = tr("Choose a storage folder first.")
      return
    }
    let url = await files.availableURL(in: folder, title: package.notebook.title, extension: "notecraft")
    do {
      try await packages.save(package, to: url)
      await refresh()
      tellNeighbours()
      if let entry = entries.first(where: {
        $0.url.standardizedFileURL.path == url.standardizedFileURL.path
      }) {
        await open(entry)
      }
    } catch { self.error = error.localizedDescription }
  }
  func createText(title: String) async {
    guard let folder else { return }
    let url = await files.availableURL(in: folder, title: title, extension: "md")
    do {
      try await files.write(Data("# \(title)\n\n".utf8), to: url, expected: nil, createOnly: true)
      await refresh()
      tellNeighbours()
      if let entry = entries.first(where: {
        $0.url.standardizedFileURL.path == url.standardizedFileURL.path
      }) {
        await open(entry)
      }
    } catch { self.error = error.localizedDescription }
  }
  func createFolder(title: String) async {
    guard let folder else { return }
    do {
      try await files.createFolder(in: folder, name: title)
      await refresh()
      tellNeighbours()
    } catch { self.error = error.localizedDescription }
  }
}
