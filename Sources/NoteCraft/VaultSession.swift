import Foundation
import ImageIO
import NoteCraftCore
import Observation
import PDFKit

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
  }
  var title: String {
    entryKind == .markdown
      ? url.deletingPathExtension().lastPathComponent : document.package.notebook.title
  }
}

// The open documents of the whole app. A document that is open in two windows is one `VaultSession`
// here, so there is one truth, one undo history and one save; a window only keeps which of them it
// shows and in which order (`VaultController.sessions`). A session is released when the last window
// that holds it closes it.
@MainActor final class VaultShared {
  static let app = VaultShared()
  private var byPath: [String: VaultSession] = [:]
  private var holders: [UUID: Set<UUID>] = [:]
  func session(at path: String) -> VaultSession? { byPath[path] }
  // Registers a session that a window has just opened or found here.
  func hold(_ session: VaultSession, by window: UUID) {
    byPath[session.url.vaultPath] = session
    holders[session.id, default: []].insert(window)
  }
  // Gives up a session for one window. True when no window holds it any more: the caller saves and
  // releases what only that session held.
  func release(_ session: VaultSession, by window: UUID) -> Bool {
    var set = holders[session.id] ?? []
    set.remove(window)
    if set.isEmpty {
      holders[session.id] = nil
      byPath[session.url.vaultPath] = nil
      return true
    }
    holders[session.id] = set
    return false
  }
  func isHeld(_ session: VaultSession) -> Bool { !(holders[session.id] ?? []).isEmpty }
}

@MainActor @Observable final class VaultController {
  // One per window: the tabs, the active one, the library folder and whether the library shows.
  @ObservationIgnored let windowID = UUID()
  @ObservationIgnored let shared: VaultShared
  var root: URL?
  var folder: URL?
  var entries: [VaultEntry] = []
  var sessions: [VaultSession] = []
  var activeID: UUID?
  var error: String?
  var busy = false
  var showLibrary = true
  var favorites: Set<String> = []
  var favoriteEntries: [VaultEntry] = []
  var trashItems: [TrashItem] = []
  var lockedPDF: VaultEntry?
  @ObservationIgnored var managing = false
  @ObservationIgnored private let preferences: UserDefaults
  var storages: [SavedStorage] = []
  var activeStorageID: UUID?
  @ObservationIgnored private var restoredStorage = false
  // While the open documents are brought back, the half-way state is not remembered.
  @ObservationIgnored private var restoringOpenState = false
  private static let openStateKey = "openDocuments"
  init(preferences: UserDefaults = .standard, shared: VaultShared = VaultShared()) {
    self.preferences = preferences
    self.shared = shared
    if let data = preferences.data(forKey: "savedStorages") {
      storages = (try? JSONDecoder().decode([SavedStorage].self, from: data)) ?? []
    }
    activeStorageID = preferences.string(forKey: "activeStorageID").flatMap(UUID.init(uuidString:))
  }
  @ObservationIgnored let files = VaultFiles()
  @ObservationIgnored let packages = PackageStore()
  // What the autosave waits for; a test brings its own so it does not hold up other tests.
  @ObservationIgnored var inkActivity = InkActivity.shared
  // Makes handwriting findable; the app sets it, a test only when it is about that.
  @ObservationIgnored var handwriting: HandwritingIndex?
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
      rememberPage(session, index: session.currentPageIndex)
      session.saveTask?.cancel()
      while session.saving { try? await Task.sleep(for: .milliseconds(20)) }
      await save(session)
    }
    guard !sessions.contains(where: \.dirty) else {
      error = tr("Unable to switch storage until open changes are saved.")
      return
    }
    let scoped = url.startAccessingSecurityScopedResource()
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
      for session in sessions { await detach(session) }
      sessions = []
      activeID = nil
      showLibrary = true
      persistOpenState()
      favorites = Set(
        (preferences.stringArray(forKey: favoritesKey) ?? []).map {
          URL(fileURLWithPath: $0).vaultPath
        })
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
  func restoreLastStorage() async {
    guard !restoredStorage else { return }
    restoredStorage = true
    // Read before the storage is opened: opening it starts from nothing and would write that down.
    let saved = savedOpenState
    restoringOpenState = true
    defer {
      restoringOpenState = false
      persistOpenState()
    }
    if let storage = storages.first(where: { $0.id == activeStorageID }) ?? storages.first {
      await selectStorage(storage)
      if let saved, saved.storageID == storage.id { await restoreOpenState(saved) }
    } else if let previous = previousFolder() {
      await choose(previous)
    }
  }

  // MARK: open documents

  private var savedOpenState: OpenState? {
    preferences.data(forKey: Self.openStateKey).flatMap { try? JSONDecoder().decode(OpenState.self, from: $0) }
  }

  func persistOpenState() {
    guard !restoringOpenState, root != nil else { return }
    let state = OpenState(
      storageID: activeStorageID, folder: folder?.vaultPath, documents: sessions.map { $0.url.vaultPath },
      active: active?.url.vaultPath, showLibrary: showLibrary)
    preferences.set(try? JSONEncoder().encode(state), forKey: Self.openStateKey)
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
  func rememberPage(_ session: VaultSession, index: Int) {
    guard session.entryKind != .markdown && session.entryKind != .image,
      !session.document.package.notebook.pages.isEmpty
    else { return }
    let pages = session.document.package.notebook.pages
    let index = min(max(0, index), pages.count - 1)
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
  func favorite(_ entry: VaultEntry) {
    if favorites.contains(entry.url.vaultPath) {
      favorites.remove(entry.url.vaultPath)
    } else {
      favorites.insert(entry.url.vaultPath)
    }
    preferences.set(Array(favorites), forKey: favoritesKey)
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
      activeID = existing.id
      showLibrary = false
      persistOpenState()
      return
    }
    // Open in another window: this window shows that same session, never a second copy of it.
    if let live = shared.session(at: entry.url.vaultPath) {
      sessions.append(live)
      shared.hold(live, by: windowID)
      activeID = live.id
      showLibrary = false
      persistOpenState()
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
        let useCache = cached?.assets["source.sha256"] == snapshot.stamp.digest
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
      sessions.append(session)
      shared.hold(session, by: windowID)
      readHandwriting(of: session)
      activeID = session.id
      showLibrary = false
      persistOpenState()
    } catch PackageError.lockedPDF {
      lockedPDF = entry
    } catch { self.error = error.localizedDescription }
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
        previous.assets["source.sha256"] == session.stamp?.digest
      {
        package = previous
      }
      package.notebook.id = UUID()
      package.notebook.title = session.title
      package.assets.removeValue(forKey: "source.sha256")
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
    if session.entryKind != .markdown {
      // Applied to the live document too, so the broken reference stops resurfacing.
      var repaired = session.document.package
      if !repaired.pruneMissingAssets().isEmpty { session.document.package = repaired }
    }
    let snapshot = session.document.package
    do {
      switch session.entryKind {
      case .markdown:
        session.stamp = try await files.write(
          Data(session.markdown.utf8), to: session.url, expected: session.stamp)
      case .pdf:
        let pdf = try await DocumentRenderWorker.shared.exportPDF(snapshot, yielding: background)
        session.stamp = try await files.write(pdf, to: session.url, expected: session.stamp)
        if let sidecar = session.sidecarURL {
          var editable = snapshot
          editable.assets["source.sha256"] = session.stamp!.digest
          try await packages.save(
            editable, to: sidecar, expectedRevision: session.diskSidecarRevision)
          session.diskSidecarRevision = editable.notebook.revision
        }
      default:
        try await packages.save(snapshot, to: session.url, expectedRevision: session.savedRevision)
      }
      session.lastFailure = nil
      RecoveryCopies.shared.saved(session)
      session.savedRevision = snapshot.notebook.revision
      session.lastSavedGeneration = generation
      session.dirty = session.generation != generation
      session.status = session.dirty ? tr("Unsaved changes") : tr("Saved")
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
  func saveCopy(_ session: VaultSession) async {
    let ext = session.entryKind == .markdown ? session.url.pathExtension : "notecraft"
    let destination = await files.availableURL(
      in: session.url.deletingLastPathComponent(), title: session.title + " copy", extension: ext)
    do {
      if session.entryKind == .markdown {
        try await files.write(
          Data(session.markdown.utf8), to: destination, expected: nil, createOnly: true)
      } else {
        try await packages.save(session.document.package, to: destination)
      }
      session.saveTask?.cancel()
      // The writing is in the new document now.
      RecoveryCopies.shared.saved(session)
      sessions.removeAll { $0.id == session.id }
      await detach(session)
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
    if let previous {
      rememberPage(previous, index: previous.currentPageIndex)
    }
    showLibrary = true
    persistOpenState()
    if let previous { await save(previous) }
    await refresh()
  }
  func selectTab(_ id: UUID) async {
    let previous = active
    if let previous {
      rememberPage(previous, index: previous.currentPageIndex)
    }
    activeID = id
    showLibrary = false
    persistOpenState()
    if let previous { await save(previous) }
  }
  // Closes a document's tab. It is saved first and stays open if that fails, so closing never costs
  // what was written. Then the neighbouring tab comes up, or the library when none is left.
  func closeTab(_ id: UUID) async {
    guard let session = sessions.first(where: { $0.id == id }) else { return }
    rememberPage(session, index: session.currentPageIndex)
    session.saveTask?.cancel()
    while session.saving { try? await Task.sleep(for: .milliseconds(20)) }
    await save(session)
    guard !session.dirty else {
      error = tr("Unable to close “\(session.title)” because its changes could not be saved.")
      return
    }
    let position = sessions.firstIndex { $0.id == id } ?? 0
    sessions.removeAll { $0.id == id }
    await detach(session)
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
  // Gives up this window's hold on a session; the handwriting index drops it when no window holds it.
  private func detach(_ session: VaultSession) async {
    if shared.release(session, by: windowID) { await handwriting?.closed(session) }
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
    if on { for session in sessions { readHandwriting(of: session) } }
  }
  // Opens what a search of the library found: the document, at the page, with the word marked.
  func open(_ hit: HandwritingHit, query: String) async {
    guard let root else { return }
    let url = root.appendingPathComponent(hit.path)
    let listed = try? await files.list(url.deletingLastPathComponent())
    guard let entry = listed?.first(where: { $0.url.vaultPath == url.vaultPath }) else {
      error = tr("“\(hit.title)” is no longer there.")
      return
    }
    await open(entry)
    guard let session = sessions.first(where: { $0.url.vaultPath == url.vaultPath }) else { return }
    session.searchRequest = query
    // The page may be gone since it was read; then the search in the document tells.
    if let index = session.document.package.notebook.pages.firstIndex(where: { $0.id == hit.pageID }) {
      rememberPage(session, index: index)
    }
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
    } catch { self.error = error.localizedDescription }
  }
}
