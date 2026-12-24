import Foundation
import NoteCraftCore
import Observation

// Reads the handwriting and the printed text of the open documents in the background, so that search can
// find it, and keeps what was read (`HandwritingStore`). Reading a page costs a second or more of work, so
// most of this is about when not to:
//   - never while somebody writes: it starts when the pen has been up for a moment, and a reading under
//     way is given up as soon as the pen comes down (`InkActivity`),
//   - never on the main thread, which only hands over a copy of the page,
//   - only ink that changed, and a page that is being written on not after every word,
//   - in between it rests as long as it worked, and it stops for a hot device or Low Power Mode, unless
//     somebody is searching and waits for it.
// A reading belongs to the exact ink (`Handwriting.fingerprint`) and the exact print (`PrintReader.key`) it
// was made from. The two are kept apart: changing the writing on a scanned page reads the writing again and
// not the scan, and a picture is read once for its file (`ContentDigest`).
@MainActor @Observable final class HandwritingIndex {
  static let shared = HandwritingIndex(
    store: HandwritingStore(root: defaultRoot), recognizer: defaultRecognizer(),
    isOn: UserDefaults.standard.object(forKey: Preferences.findHandwriting) as? Bool ?? true)

  // What was read of one page: the handwriting and the print, each with the key it was made from.
  struct Parts: Sendable {
    var handwriting: PageReading?
    var printed: PrintedReading?
    var isEmpty: Bool { handwriting == nil && printed == nil }
  }
  // A page as it was read: the strokes are the page's own array, so whether it is still the same is
  // settled without looking at the samples.
  struct ReadPage: Sendable {
    let strokes: [Stroke]
    // Handwriting and print together: what search looks through.
    let page: SearchablePage
    let parts: Parts

    static func make(strokes: [Stroke], parts: Parts) -> ReadPage {
      // What is under a strip of tape is not found.
      let lines = HandwritingText.uncovered(
        (parts.handwriting?.lines ?? []) + (parts.printed?.lines ?? []), under: strokes)
      let reading = PageReading(
        ink: parts.handwriting?.ink ?? "", reader: parts.handwriting?.reader ?? parts.printed?.reader ?? "",
        lines: lines)
      return ReadPage(strokes: strokes, page: SearchablePage(reading), parts: parts)
    }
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
  // What a page still needs: its writing, its print, or both.
  struct Need: Sendable {
    var handwriting: Bool
    var printing: Bool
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
  @ObservationIgnored private var reading: Task<Fresh, Error>?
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
    // The parts that were read, kept until the page's ink or print changes (validated by key).
    var parts: [UUID: Parts] = [:]
    // Pictures by the digest of their file, and the digests of the files of the document.
    var pictures: [String: PictureReading] = [:]
    var digests: [String: String] = [:]
    // Pages that could not be read, by the key that failed: not tried again until it changes.
    var failed: [UUID: String] = [:]
    // What a failed page held: compared before anything is hashed, so a failed page costs nothing on a look.
    var failedStrokes: [UUID: (strokes: [Stroke], print: String)] = [:]
    var readAt: [UUID: ContinuousClock.Instant] = [:]
    var toRead: [UUID] = []
    var needs: [UUID: Need] = [:]
    init(session: VaultSession, storage: String, documents: URL) {
      self.session = session
      self.storage = storage
      self.documents = documents
    }
  }
  // What a reading of a page gave, before it is kept.
  private struct Fresh: Sendable {
    var parts = Parts()
    var pictures: [String: PictureReading] = [:]
    var failure = ""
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
  // The reader itself: "Convert to text" reads a selection with the same one.
  var reader: any HandwritingRecognizing { recognizer }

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
    let need = entry.needs[page.id] ?? Need(handwriting: true, printing: true)
    let assets = session.document.package.assets
    let digests = entry.digests, pictures = entry.pictures
    do {
      let fresh = try await read(page, need: need, assets: assets, digests: digests, pictures: pictures)
      guard isOn, entries[session.id] === entry else { return }
      var parts = entry.parts[page.id] ?? Parts()
      if need.handwriting { parts.handwriting = fresh.parts.handwriting }
      if need.printing { parts.printed = fresh.parts.printed }
      entry.parts[page.id] = parts.isEmpty ? nil : parts
      entry.pictures.merge(fresh.pictures) { _, new in new }
      entry.read[page.id] = ReadPage.make(strokes: page.strokes, parts: parts)
      entry.failed[page.id] = nil
      entry.failedStrokes[page.id] = nil
      entry.unsaved = true
      revision += 1
    } catch is CancellationError {
      // The pen came down: the page is read when it is up again.
      return
    } catch {
      if isInBackground { return }
      entry.failed[page.id] = await Task.detached { Self.failureKey(page, digests: digests) }.value
      entry.failedStrokes[page.id] = (page.strokes, PrintReader.key(of: page, digests: digests))
    }
    entry.toRead.removeAll { $0 == page.id }
    entry.readAt[page.id] = .now
    report(entry)
    if entry.unsaved, entry.toRead.count % 10 == 0 { await save(entry, of: session) }
    if timing.rests, !waitedFor, !entry.toRead.isEmpty {
      try? await Task.sleep(for: ContinuousClock.now - started)
    }
  }
  // The key a failed page is remembered by: its writing and its print.
  nonisolated private static func failureKey(_ page: Page, digests: [String: String]) -> String {
    Handwriting.fingerprint(page.strokes) + "|" + PrintReader.key(of: page, digests: digests)
  }

  // Finds the pages whose ink or print is not the one that was read, away from the main thread: the first
  // time that means going through every sample of the document, and every file of it once.
  private func look(at entry: Entry) async {
    guard let session = entry.session else { return }
    entry.changed = false
    let package = session.document.package
    let pages = package.notebook.pages
    let assets = package.assets
    if !entry.loaded, let path = Self.path(of: session.url, in: entry.documents),
      let record = await store.record(storage: entry.storage, path: path)
    {
      for page in record.pages {
        entry.parts[page.id] = Parts(handwriting: page.reading, printed: page.printed)
      }
      entry.pictures = record.pictures ?? [:]
    }
    let known = entry.read, failedStrokes = entry.failedStrokes, version = recognizer.version
    let parts = entry.parts, pictures = entry.pictures, digests = entry.digests
    let ids = Set(pages.map(\.id))
    let (kept, toRead, needs, found, settled, news) = await Task.detached(priority: .utility) {
      var digests = digests
      var layers = PrintReader.TextLayers(assets: assets)
      // Something to keep that no reading brought: a page with its own text, or a strip put down or peeled.
      var news = false
      var settled: [UUID: PrintedReading] = [:]
      for page in pages {
        for name in PrintReader.files(of: page) where digests[name] == nil {
          if let data = assets[name] { digests[name] = ContentDigest.of(data) }
        }
      }
      var kept: [UUID: ReadPage] = [:]
      var toRead: [UUID] = []
      var needs: [UUID: Need] = [:]
      // Settled first, without hashing: a page whose strokes and print are the ones it was read with. Only
      // the others are fingerprinted, so a long notebook costs little on every look.
      for page in pages {
        let print = PrintReader.key(of: page, digests: digests)
        if let read = known[page.id], read.strokes == page.strokes,
          (read.parts.printed?.key ?? "") == print
        {
          kept[page.id] = read
          continue
        }
        if page.strokes.isEmpty && print.isEmpty { continue }
        if let failure = failedStrokes[page.id], failure.print == print, failure.strokes == page.strokes { continue }
        let ink = Handwriting.fingerprint(page.strokes)
        if ink.isEmpty && print.isEmpty { continue }
        var current = parts[page.id]
        let writingOK = ink.isEmpty
          || (current?.handwriting?.ink == ink && current?.handwriting?.reader == version)
        var printOK = print.isEmpty
          || (current?.printed?.key == print && current?.printed?.reader == version)
        // A PDF page with its own text is searched as it is. Settled here with the document opened once: a
        // slide deck of 300 pages is not 300 pages waiting to be read.
        if !printOK, page.images.isEmpty, layers.has(page) {
          let own = PrintedReading(key: print, reader: version, lines: [])
          current = current ?? Parts()
          current?.printed = own
          settled[page.id] = own
          printOK = true
          news = true
        }
        if writingOK && printOK {
          // Kept as it is: only something that is not writing changed, a color or a strip of tape say.
          var same = current ?? Parts()
          if ink.isEmpty { same.handwriting = nil }
          if print.isEmpty { same.printed = nil }
          let read = ReadPage.make(strokes: page.strokes, parts: same)
          if let before = known[page.id], before.page.reading.lines != read.page.reading.lines { news = true }
          kept[page.id] = read
        } else {
          toRead.append(page.id)
          needs[page.id] = Need(handwriting: !writingOK, printing: !printOK)
        }
      }
      return (kept, toRead, needs, digests, settled, news)
    }.value
    if news { entry.unsaved = true }
    for (id, printed) in settled { entry.parts[id, default: Parts()].printed = printed }
    if !entry.loaded || kept.count != entry.read.count { revision += 1 }
    entry.loaded = true
    entry.read = kept
    entry.toRead = toRead
    entry.needs = needs
    entry.digests = found
    // What belongs to pages that are gone from the document goes too.
    entry.parts = entry.parts.filter { ids.contains($0.key) }
    entry.failed = entry.failed.filter { failure in ids.contains(failure.key) && !toRead.contains(failure.key) }
    entry.failedStrokes = entry.failedStrokes.filter { ids.contains($0.key) && !toRead.contains($0.key) }
    report(entry)
  }

  // Reads what a page needs, off the main thread: its writing with the recognizer, its print page by page.
  private func read(
    _ page: Page, need: Need, assets: [String: Data], digests: [String: String], pictures: [String: PictureReading]
  ) async throws -> Fresh {
    let recognizer = recognizer, pen = pen
    let version = recognizer.version
    let reading = Task.detached(priority: .utility) { () async throws -> Fresh in
      var fresh = Fresh()
      if need.handwriting {
        let ink = Handwriting.fingerprint(page.strokes)
        if !ink.isEmpty {
          let lines = try await recognizer.read(page.strokes.filter(Handwriting.isWriting))
          fresh.parts.handwriting = PageReading(ink: ink, reader: version, lines: lines)
        }
      }
      if need.printing {
        let print = PrintReader.key(of: page, digests: digests)
        if !print.isEmpty {
          let result = try await PrintReader.read(
            page, assets: assets, digests: digests, pictures: pictures, reader: recognizer, version: version)
          fresh.parts.printed = PrintedReading(key: print, reader: version, lines: result.lines)
          fresh.pictures = result.pictures
        }
      }
      return fresh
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
    let pages = session.document.package.notebook.pages.map { page in
      let read = entry.read[page.id]
      return HandwritingRecord.Page(
        id: page.id, reading: read?.parts.handwriting, printed: read?.parts.printed,
        shown: read.flatMap { $0.strokes.contains(where: \.isCover) ? $0.page.reading.lines : nil })
    }
    // A full disk costs a later reading, nothing else.
    try? await store.save(
      HandwritingRecord(pages: pages, pictures: entry.pictures.isEmpty ? nil : entry.pictures), storage: entry.storage,
      path: path)
    saves += 1
  }
}
