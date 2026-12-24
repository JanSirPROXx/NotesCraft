import CryptoKit
import Foundation
import NoteCraftCore
import Observation
import PDFKit

// Keeps the text of every document of the storage folder ready for the library's search, also of documents that
// were never opened on this device. It compares the folder with what it knows by date and size (`LibraryStamp`), so it needs
// no word from whoever saves, renames, moves or deletes a document, and a second start does next to nothing.
// It gives way to everything else: one document at a time, off the main thread, while the pen is up, and
// not in the background, on a hot device or in Low Power Mode, unless somebody is searching and waits for it.
// A document that is only in the cloud is left there: search never downloads anything.
@MainActor @Observable final class LibraryIndex {
  static let shared = LibraryIndex(
    store: LibraryTextStore(root: defaultRoot),
    isOn: UserDefaults.standard.object(forKey: Preferences.searchDocuments) as? Bool ?? true)

  struct Progress: Equatable {
    var done = 0
    var total = 0
    // Documents that are only in the cloud.
    var elsewhere = 0
    // Documents whose text could not be read: damaged, or a PDF with a password.
    var unread = 0
  }

  private(set) var isOn: Bool
  private(set) var progress = Progress()
  private(set) var isRunning = false
  // Goes up when something new can be found: an open search looks again.
  private(set) var saves = 0

  @ObservationIgnored let store: LibraryTextStore
  @ObservationIgnored private let pen: InkActivity
  @ObservationIgnored private let pause: Duration
  @ObservationIgnored private var worker: Task<Void, Never>?
  @ObservationIgnored private var wanted: (storage: String, documents: URL)?
  @ObservationIgnored var isSearching = false
  @ObservationIgnored var isInBackground = false
  // Documents that could not be read, by the stamp they had: not tried again until they change.
  @ObservationIgnored private var failed: [String: LibraryStamp] = [:]

  init(store: LibraryTextStore, isOn: Bool = true, pen: InkActivity = .shared, pause: Duration = .seconds(2)) {
    self.store = store
    self.isOn = isOn
    self.pen = pen
    self.pause = pause
  }
  private static var defaultRoot: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("NotesCraft/Text", isDirectory: true)
  }

  // The folder may differ from what is known: it was opened, a document was closed, the library is shown. Calls
  // that come while a pass is running make one more pass after it.
  func look(storage: String, documents: URL) {
    guard isOn else { return }
    wanted = (storage, documents)
    guard worker == nil else { return }
    isRunning = true
    worker = Task(priority: .utility) { [weak self] in
      while let self, let next = self.wanted, self.isOn {
        self.wanted = nil
        await self.pass(next.storage, next.documents)
      }
      guard let self else { return }
      self.worker = nil
      self.isRunning = false
    }
  }

  // Off means off: the texts are deleted, not only hidden.
  func setOn(_ on: Bool) async {
    isOn = on
    guard !on else { return }
    wanted = nil
    await worker?.value
    progress = Progress()
    failed = [:]
    await store.removeAll()
    saves += 1
  }

  func search(_ query: String, storage: String?) async -> [LibraryHit] {
    guard isOn, let storage, let query = LibraryQuery(query) else { return [] }
    return await store.search(query, storage: storage)
  }

  // Not switched off, and no other storage folder was opened since: then the pass ends where it is.
  private func isWanted(_ storage: String) -> Bool { isOn && (wanted == nil || wanted?.storage == storage) }

  private func quiet(_ storage: String) async {
    while isWanted(storage) {
      let process = ProcessInfo.processInfo
      if pen.isBusy(grace: isSearching ? .milliseconds(500) : pause) {
        try? await Task.sleep(for: .milliseconds(200))
      } else if isInBackground || process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        || (process.isLowPowerModeEnabled && !isSearching)
      {
        try? await Task.sleep(for: .seconds(2))
      } else {
        return
      }
    }
  }

  private func pass(_ storage: String, _ documents: URL) async {
    await quiet(storage)
    guard isWanted(storage), let listed = await Self.list(documents) else { return }
    let known = await store.stamps(storage: storage)
    let here = Set(listed.map(\.path))
    let gone = known.keys.filter { !here.contains($0) }
    if !gone.isEmpty {
      await store.remove(storage: storage, paths: gone)
      saves += 1
    }
    let due = listed.filter { $0.isHere && known[$0.path] != $0.stamp && failed[$0.path] != $0.stamp }
    var now = Progress(
      done: 0, total: listed.count, elsewhere: listed.count { !$0.isHere && known[$0.path] == nil },
      unread: listed.count { failed[$0.path] == $0.stamp })
    now.done = now.total - now.elsewhere - due.count
    if progress != now { progress = now }
    var unwritten = 0
    for document in due {
      await quiet(storage)
      guard isWanted(storage) else { break }
      let pen = pen
      let text = await Task.detached(priority: .utility) { LibraryReader.text(of: document, pen: pen) }.value
      guard isWanted(storage) else { break }
      if let text, (try? await store.save(text, stamp: document.stamp, storage: storage, path: document.path)) != nil {
        failed[document.path] = nil
        unwritten += 1
      } else {
        // What was known of an older version stays findable.
        failed[document.path] = document.stamp
        now.unread += 1
      }
      now.done += 1
      progress = now
      if unwritten == 25 || (isSearching && unwritten > 0) {
        await store.finish(storage: storage)
        saves += 1
        unwritten = 0
      }
    }
    if unwritten > 0 {
      await store.finish(storage: storage)
      saves += 1
    }
  }
  nonisolated private static func list(_ documents: URL) async -> [LibraryDocument]? {
    await Task.detached(priority: .utility) { LibraryListing.documents(in: documents) }.value
  }
}

#if DEBUG
  // Documents for the UI tests of the library's search, as another app would leave them in the storage folder.
  enum SampleDocuments {
    static func write(to folder: URL) {
      let lectures = folder.appendingPathComponent("Lectures", isDirectory: true)
      try? FileManager.default.createDirectory(at: lectures, withIntermediateDirectories: true)
      var box = CGRect(x: 0, y: 0, width: 595, height: 842)
      guard let context = CGContext(lectures.appendingPathComponent("Cell Biology.pdf") as CFURL, mediaBox: &box, nil)
      else { return }
      let font = CTFontCreateWithName("Helvetica" as CFString, 20, nil)
      for page in 1...8 {
        context.beginPDFPage(nil)
        let lines = [
          "Chapter \(page)", page > 3 ? "Every cell needs energy, and photosynthesis" : "An introduction to the cell",
          "turns light into sugar in the leaves of a plant.",
        ]
        for (row, line) in lines.enumerated() {
          context.textPosition = CGPoint(x: 72, y: 740 - Double(row) * 34)
          let text = NSAttributedString(string: line, attributes: [.init(kCTFontAttributeName as String): font])
          CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        context.endPDFPage()
      }
      context.closePDF()
      try? Data("# Garden\n\nWater the plants, photosynthesis needs it.\n".utf8)
        .write(to: folder.appendingPathComponent("Garden.md"))
    }
  }
#endif

// Reads the text of one document. Runs away from the main thread.
enum LibraryReader {
  // A document with more text than this is cut: a data dump, not notes.
  static let longest = 4_000_000

  static func text(of document: LibraryDocument, pen: InkActivity) -> LibraryText? {
    let name = document.url.deletingPathExtension().lastPathComponent
    switch document.kind {
    case .text:
      guard let data = read(document.url), let text = String(data: data.prefix(longest), encoding: .utf8)
        ?? String(data: data.prefix(longest - 4), encoding: .utf8)
      else { return nil }
      return LibraryText(title: name, paged: false, pages: [.init(text: text)])
    case .notebook:
      return notebook(at: document.url, pen: pen)
    case .pdf:
      // The editable file beside it, when it belongs to the PDF as it is now: it has what was typed, the strips of
      // tape and the ids of the pages.
      let side = LibraryListing.sidecar(of: document.url)
      let stamps = NotebookPackage.pdfDigestNames.compactMap { read(side.appendingPathComponent("assets/" + $0)) }
      if !stamps.isEmpty, let pdf = read(document.url), stamps.contains(Data(SHA256.hash(data: pdf))),
        var text = notebook(at: side, pen: pen)
      {
        text.title = name
        return text
      }
      guard let pdf = PDFDocument(url: document.url), !pdf.isLocked else { return nil }
      var pages: [LibraryText.Page] = []
      var length = 0
      for index in 0..<pdf.pageCount {
        pen.waitUntilIdle(grace: .milliseconds(300), maxWait: .seconds(10))
        let text = length > longest ? "" : autoreleasepool { pdf.page(at: index)?.string ?? "" }
        length += text.utf8.count
        pages.append(.init(text: text))
      }
      return LibraryText(title: name, pages: pages)
    }
  }

  private static func read(_ url: URL) -> Data? { try? Data(contentsOf: url, options: .mappedIfSafe) }

  private static func notebook(at url: URL, pen: InkActivity) -> LibraryText? {
    guard let manifest = read(url.appendingPathComponent("manifest.json")),
      let notebook = try? NotebookText(manifest: manifest)
    else { return nil }
    var open: [String: PDFDocument] = [:]
    var length = 0
    let pages = notebook.pages.map { page in
      var text = page.typed
      if let name = page.pdf, !name.contains("/"), length < longest {
        if open[name] == nil { open[name] = PDFDocument(url: url.appendingPathComponent("assets/" + name)) }
        pen.waitUntilIdle(grace: .milliseconds(300), maxWait: .seconds(10))
        let printed: String = autoreleasepool {
          guard let covered = page.covered else { return open[name]?.page(at: page.pdfPage)?.string ?? "" }
          // What a strip of tape hides is not found.
          return HandwritingText.plain(
            HandwritingText.uncovered(PrintReader.textLines(covered, in: open[name]), under: covered.strokes))
        }
        text = printed + "\n" + text
      }
      length += text.utf8.count
      return LibraryText.Page(id: page.id, text: text)
    }
    return LibraryText(title: notebook.title, pages: pages)
  }
}
