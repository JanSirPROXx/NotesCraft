import Foundation
import NoteCraftCore
import Observation

// Reads the handwriting of the open documents in the background, so that search can find it, and keeps
// what was read (`HandwritingStore`). Reading a page costs a second or more of work, so most of this is
// about when not to:
//   - never while somebody writes: it starts when the pen has been up for a moment, and a reading under
//     way is given up as soon as the pen comes down (`InkActivity`),
//   - never on the main thread, which only hands over a copy of the page,
//   - only ink that changed, and a page that is being written on not after every word,
//   - in between it rests as long as it worked, and it stops for a hot device or Low Power Mode, unless
//     somebody is searching and waits for it.
// A reading belongs to the exact ink it was made from (`Handwriting.fingerprint`). What does not match
// the page any more is not searched.
@MainActor @Observable final class HandwritingIndex {
  static let shared = HandwritingIndex(
    store: HandwritingStore(root: defaultRoot), recognizer: defaultRecognizer(),
    isOn: UserDefaults.standard.object(forKey: Preferences.findHandwriting) as? Bool ?? true)

  // A page as it was read: the strokes are the page's own array, so whether it is still the same is
  // settled without looking at the samples.
  struct ReadPage: Sendable {
    let strokes: [Stroke]
    let page: SearchablePage
  }
  struct Progress: Equatable {
    // Pages still to be read, and pages Vision gave an error for.
    var waiting = 0
    var failed = 0
  }
  struct Timing {
    var pause = Duration.seconds(3)
    var pauseWhenSearching = Duration.seconds(1)
    // How long a page that is written on is left alone after it was read.
    var rest = Duration.seconds(20)
    var rests = true
  }

  private(set) var isOn: Bool
  private(set) var progress: [UUID: Progress] = [:]
  // Goes up with every page that was read: an open search looks again.
  private(set) var revision = 0
  // Goes up when readings were written to the store, which is what the library searches.
  private(set) var saves = 0

  @ObservationIgnored let store: HandwritingStore
  @ObservationIgnored private let recognizer: any HandwritingRecognizing
  @ObservationIgnored private let pen: InkActivity
  @ObservationIgnored private let timing: Timing
  @ObservationIgnored private var entries: [UUID: Entry] = [:]
  @ObservationIgnored private var worker: Task<Void, Never>?
  @ObservationIgnored private var searching: Set<UUID> = []
  @ObservationIgnored private var reading: Task<ReadPage, Error>?
  // The open document that is in front: its pages come first.
  @ObservationIgnored var front: () -> UUID? = { nil }
  // The system takes the GPU away from an app in the background.
  @ObservationIgnored var isInBackground = false {
    didSet { if isInBackground { reading?.cancel() } }
  }

  // What is known about one open document.
  private final class Entry {
    weak var session: VaultSession?
    let storage: String
    let documents: URL
    var loaded = false
    // The document may differ from what was last looked at.
    var changed = true
    var unsaved = false
    var read: [UUID: ReadPage] = [:]
    // Pages that could not be read, by the ink that failed: not tried again until it changes.
    var failed: [UUID: String] = [:]
    var readAt: [UUID: ContinuousClock.Instant] = [:]
    var toRead: [UUID] = []
    init(session: VaultSession, storage: String, documents: URL) {
      self.session = session
      self.storage = storage
      self.documents = documents
    }
  }

  init(
    store: HandwritingStore, recognizer: any HandwritingRecognizing, isOn: Bool = true,
    pen: InkActivity = .shared, timing: Timing = Timing()
  ) {
    self.store = store
    self.recognizer = recognizer
    self.isOn = isOn
    self.pen = pen
    self.timing = timing
  }
  private static var defaultRoot: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("NotesCraft/Handwriting", isDirectory: true)
  }
  private static func defaultRecognizer() -> any HandwritingRecognizing {
    #if DEBUG
      let prefix = "--ui-test-handwriting="
      if let words = CommandLine.arguments.first(where: { $0.hasPrefix(prefix) }) {
        return FixedHandwriting(words: words.dropFirst(prefix.count).split(separator: " ").map(String.init))
      }
    #endif
    return VisionHandwriting()
  }

  // MARK: what the vault reports

  // `documents`: the storage folder the document is in.
  func opened(_ session: VaultSession, storage: String, documents: URL) {
    guard isOn, [.notebook, .whiteboard, .pdf].contains(session.entryKind) else { return }
    entries[session.id] = Entry(session: session, storage: storage, documents: documents)
    start()
  }
  // Called for every stroke: it only leaves a note.
  func changed(_ session: VaultSession) {
    guard let entry = entries[session.id] else { return }
    entry.changed = true
    start()
  }
  func closed(_ session: VaultSession) async {
    guard let entry = entries.removeValue(forKey: session.id) else { return }
    searching.remove(session.id)
    progress[session.id] = nil
    await save(entry, of: session)
  }
  func relocated(_ source: URL, to destination: URL, storage: String?, documents: URL?, copy: Bool = false) async {
    guard let storage, let documents, let from = Self.path(of: source, in: documents),
      let to = Self.path(of: destination, in: documents)
    else { return }
    await store.relocate(storage: storage, from: from, to: to, copy: copy)
  }
  func removed(_ url: URL, storage: String?, documents: URL?) async {
    guard let storage, let documents, let path = Self.path(of: url, in: documents) else { return }
    await store.remove(storage: storage, path: path)
  }
  // `documents` is the open storage folder: what was read of documents that are gone from it goes too.
  func opened(storage: String, documents: URL) {
    Task { await store.prune(storage: storage, documents: documents) }
  }

  // Off means off: what was read is deleted, not only hidden.
  func setOn(_ on: Bool) async {
    isOn = on
    guard !on else { return }
    reading?.cancel()
    entries = [:]
    progress = [:]
    revision += 1
    await store.removeAll()
  }

  // MARK: searching

  // While the search of a document is open somebody waits for the pages that are not read yet.
  func search(_ session: VaultSession, isOpen: Bool) {
    if isOpen { searching.insert(session.id) } else { searching.remove(session.id) }
    if isOpen { start() }
  }
  func pages(of session: VaultSession) -> [UUID: ReadPage] { entries[session.id]?.read ?? [:] }

  func search(library query: String, storage: String?, documents: URL?) async -> [HandwritingHit] {
    guard isOn, let storage, let documents, let query = HandwritingQuery(query) else { return [] }
    return await store.search(query, storage: storage, documents: documents)
  }

  static func path(of url: URL, in documents: URL) -> String? {
    let base = documents.vaultPath + "/", path = url.vaultPath
    return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : nil
  }

  // MARK: reading

  private func start() {
    guard worker == nil, isOn else { return }
    worker = Task(priority: .utility) { [weak self] in
      while let self, let entry = self.next() { await self.work(on: entry) }
      self?.worker = nil
    }
  }
  // The document being searched, else the one in front, comes first.
  private func next() -> Entry? {
    let due = entries.filter { $0.value.session != nil && ($0.value.changed || !$0.value.toRead.isEmpty) }
    let first = due.first { searching.contains($0.key) } ?? due.first { $0.key == front() } ?? due.first
    return first?.value
  }
  private func isWaitedFor(_ entry: Entry) -> Bool {
    entry.session.map { searching.contains($0.id) } ?? false
  }

  private func quiet(for entry: Entry) async {
    while !Task.isCancelled {
      let process = ProcessInfo.processInfo
      let waitedFor = isWaitedFor(entry)
      if pen.isBusy(grace: waitedFor ? timing.pauseWhenSearching : timing.pause) {
        try? await Task.sleep(for: .milliseconds(200))
      } else if isInBackground || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        || (process.isLowPowerModeEnabled && !waitedFor)
      {
        try? await Task.sleep(for: .seconds(2))
      } else {
        return
      }
    }
  }

  private func work(on entry: Entry) async {
    await quiet(for: entry)
    if entry.changed || !entry.loaded { await look(at: entry) }
    guard isOn, let session = entry.session, entries[session.id] === entry else { return }
    guard !entry.toRead.isEmpty else {
      await save(entry, of: session)
      return
    }
    let pages = session.document.package.notebook.pages
    let current = session.currentPageIndex
    let now = ContinuousClock.now
    let waitedFor = isWaitedFor(entry)
    // The page in front first, then its neighbours. A page that was just read rests.
    let ready = pages.enumerated().filter { _, page in
      guard entry.toRead.contains(page.id) else { return false }
      guard !waitedFor, let last = entry.readAt[page.id] else { return true }
      return now - last > timing.rest
    }
    guard let page = ready.min(by: { abs($0.offset - current) < abs($1.offset - current) })?.element else {
      await save(entry, of: session)
      try? await Task.sleep(for: .seconds(1))
      return
    }
    let started = ContinuousClock.now
    let strokes = page.strokes
    do {
      let reading = try await read(strokes)
      guard isOn, entries[session.id] === entry else { return }
      entry.read[page.id] = reading
      entry.failed[page.id] = nil
      entry.unsaved = true
      revision += 1
    } catch is CancellationError {
      // The pen came down: the page is read when it is up again.
      return
    } catch {
      if isInBackground { return }
      let ink = await Task.detached { Handwriting.fingerprint(strokes) }.value
      entry.failed[page.id] = ink
    }
    entry.toRead.removeAll { $0 == page.id }
    entry.readAt[page.id] = .now
    report(entry)
    if entry.unsaved, entry.toRead.count % 10 == 0 { await save(entry, of: session) }
    if timing.rests, !waitedFor, !entry.toRead.isEmpty {
      try? await Task.sleep(for: ContinuousClock.now - started)
    }
  }

  // Finds the pages whose ink is not the one that was read, away from the main thread: the first time
  // that means going through every sample of the document.
  private func look(at entry: Entry) async {
    guard let session = entry.session else { return }
    entry.changed = false
    let pages = session.document.package.notebook.pages.map { (id: $0.id, strokes: $0.strokes) }
    var stored: [UUID: PageReading] = [:]
    if !entry.loaded, let path = Self.path(of: session.url, in: entry.documents) {
      let record = await store.record(storage: entry.storage, path: path)
      for page in record?.pages ?? [] { stored[page.id] = page.reading }
    }
    let known = entry.read, failed = entry.failed, version = recognizer.version
    let (kept, toRead) = await Task.detached(priority: .utility) { [stored] in
      var kept: [UUID: ReadPage] = [:]
      var toRead: [UUID] = []
      for page in pages {
        if let read = known[page.id], read.strokes == page.strokes {
          kept[page.id] = read
          continue
        }
        let ink = Handwriting.fingerprint(page.strokes)
        if ink.isEmpty || failed[page.id] == ink { continue }
        if let read = known[page.id], read.page.reading.ink == ink {
          // Only something that is not writing changed, a color say.
          kept[page.id] = ReadPage(strokes: page.strokes, page: read.page)
        } else if let reading = stored[page.id], reading.ink == ink, reading.reader == version {
          kept[page.id] = ReadPage(strokes: page.strokes, page: SearchablePage(reading))
        } else {
          toRead.append(page.id)
        }
      }
      return (kept, toRead)
    }.value
    if !entry.loaded || kept.count != entry.read.count { revision += 1 }
    entry.loaded = true
    entry.read = kept
    entry.toRead = toRead
    entry.failed = failed.filter { failure in pages.contains { $0.id == failure.key } && !toRead.contains(failure.key) }
    report(entry)
  }

  private func read(_ strokes: [Stroke]) async throws -> ReadPage {
    let recognizer = recognizer, pen = pen
    let reading = Task.detached(priority: .utility) {
      let lines = try await recognizer.read(strokes)
      return ReadPage(
        strokes: strokes,
        page: SearchablePage(
          PageReading(ink: Handwriting.fingerprint(strokes), reader: recognizer.version, lines: lines)))
    }
    self.reading = reading
    let watch = Task.detached(priority: .userInitiated) {
      while !Task.isCancelled {
        if pen.isBusy(grace: .zero) {
          reading.cancel()
          return
        }
        try? await Task.sleep(for: .milliseconds(40))
      }
    }
    defer {
      watch.cancel()
      self.reading = nil
    }
    return try await reading.value
  }

  private func report(_ entry: Entry) {
    guard let id = entry.session?.id, entries[id] === entry else { return }
    let now = Progress(waiting: entry.toRead.count, failed: entry.failed.count)
    if progress[id] != now { progress[id] = now }
  }

  private func save(_ entry: Entry, of session: VaultSession) async {
    guard entry.unsaved, let path = Self.path(of: session.url, in: entry.documents) else { return }
    entry.unsaved = false
    let pages = session.document.package.notebook.pages.map {
      HandwritingRecord.Page(id: $0.id, reading: entry.read[$0.id]?.page.reading)
    }
    // A full disk costs a later reading, nothing else.
    try? await store.save(HandwritingRecord(pages: pages), storage: entry.storage, path: path)
    saves += 1
  }
}
