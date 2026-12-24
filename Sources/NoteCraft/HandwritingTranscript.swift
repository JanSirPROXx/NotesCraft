import NoteCraftCore
import PDFKit
import SwiftUI

// Copy page as text, and Save notebook as Markdown: the handwriting, the printed text of scans and pictures,
// and the typed text of a page or of every page, in reading order. It is read off the main actor, page by
// page, and can be stopped. What the background reading kept is used where it still fits the page (the same
// ink, the same print, the same reader), so a notebook that was searched before is quick to export.
enum TranscriptExport {
  enum Scope: Equatable, Sendable {
    case page(Int)
    case notebook
  }
  // A request from the ⋯ menu: what to write, and the readings that were kept for it.
  struct Request: Identifiable, Sendable {
    let id = UUID()
    let scope: Scope
    let title: String
    let package: NotebookPackage
    // Where a Markdown file goes: next to the notebook. Nil for a copy.
    let folder: URL?
    // The file of this document in the store of readings, and the storage it is in.
    let storage: String?
    let path: String?
    // The storage's own file worker, which other windows and the autosave go through as well.
    var files = VaultFiles()
  }

  // The lines of each page in the scope, as text lines with their place.
  static func pages(
    _ request: Request, reader: any HandwritingRecognizing, kept: HandwritingRecord?,
    progress: @Sendable (Int, Int) async -> Void
  ) async throws -> [(number: Int, lines: [[HandwrittenWord]])] {
    let package = request.package
    let indices: [Int]
    switch request.scope {
    case .page(let index): indices = [index]
    case .notebook: indices = Array(package.notebook.pages.indices)
    }
    var pageReader = PageReader(reader: reader, kept: kept, assets: package.assets)
    // Only the last PDF stays open: a notebook has rarely more than one.
    var pdf: (name: String, document: PDFDocument?)?
    var result: [(number: Int, lines: [[HandwrittenWord]])] = []
    for (done, index) in indices.enumerated() {
      try Task.checkCancellation()
      let page = package.notebook.pages[index]
      let reading = try await pageReader.read(page)
      // The text of the PDF first, in its own order; what was written on it after that. What tape hides is
      // left out of both.
      var lines: [[HandwrittenWord]] = []
      if let name = page.backgroundPDF {
        if pdf?.name != name { pdf = (name, package.assets[name].flatMap(PDFDocument.init(data:))) }
        lines = HandwritingText.uncovered(PrintReader.textLines(page, in: pdf?.document), under: page.strokes)
      }
      lines += HandwritingText.pageLines(page, reading: ReadingOrder.lines(of: reading))
      result.append((index + 1, lines))
      await progress(done + 1, indices.count)
    }
    return result
  }

  // Plain text of the pages, for the clipboard: a blank line between pages.
  static func plain(_ pages: [(number: Int, lines: [[HandwrittenWord]])]) -> String {
    pages.map { HandwritingText.plain($0.lines, marked: true) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
  }
}

// Reads the writing, the scans and the pictures of pages, one page after the other. What the background reading
// kept is used where it still fits the page (the same ink, the same print, the same reader).
struct PageReader {
  let reader: any HandwritingRecognizing
  private let version: String
  private let kept: [UUID: HandwritingRecord.Page]
  private let assets: [String: Data]
  private var digests: [String: String] = [:]
  private var pictures: [String: PictureReading]

  init(reader: any HandwritingRecognizing, kept: HandwritingRecord?, assets: [String: Data]) {
    self.reader = reader
    version = reader.version
    self.kept = Dictionary((kept?.pages ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    self.assets = assets
    pictures = kept?.pictures ?? [:]
  }

  mutating func read(_ page: Page) async throws -> [[HandwrittenWord]] {
    let saved = kept[page.id]
    var reading: [[HandwrittenWord]] = []
    let ink = Handwriting.fingerprint(page.strokes)
    if !ink.isEmpty {
      if let known = saved?.reading, known.ink == ink, known.reader == version {
        reading += known.lines
      } else {
        reading += try await reader.read(page.strokes.filter(Handwriting.isWriting))
      }
    }
    for name in PrintReader.files(of: page) where digests[name] == nil {
      if let data = assets[name] { digests[name] = ContentDigest.of(data) }
    }
    let print = PrintReader.key(of: page, digests: digests)
    if !print.isEmpty {
      if let known = saved?.printed, known.key == print, known.reader == version {
        reading += known.lines
      } else {
        let read = try await PrintReader.read(
          page, assets: assets, digests: digests, pictures: pictures, reader: reader, version: version)
        reading += read.lines
        pictures.merge(read.pictures) { _, new in new }
      }
    }
    return reading
  }

  // What goes into an exported PDF, page by page (`TextLayer`).
  static func layer(
    of package: NotebookPackage, kept: HandwritingRecord?, reader: any HandwritingRecognizing,
    progress: @Sendable (ExportProgress) -> Void
  ) async throws -> TextLayer {
    var pageReader = PageReader(reader: reader, kept: kept, assets: package.assets)
    var layer = TextLayer()
    let pages = package.notebook.pages
    for (done, page) in pages.enumerated() {
      try Task.checkCancellation()
      do { layer.add(try await pageReader.read(page), for: page) } catch is CancellationError {
        throw CancellationError()
      } catch {}  // A page that cannot be read is exported without its text.
      progress(ExportProgress(completed: done + 1, total: pages.count))
    }
    return layer
  }
}

@MainActor @Observable final class TranscriptJob {
  enum Phase: Equatable {
    case reading(done: Int, total: Int)
    case writing
    case saved(String)
    case copied
    case stopped
    case failed
  }
  private(set) var phase = Phase.reading(done: 0, total: 1)
  private var task: Task<Void, Never>?

  var isRunning: Bool {
    switch phase {
    case .reading, .writing: true
    default: false
    }
  }

  func start(_ request: TranscriptExport.Request, reader: any HandwritingRecognizing) {
    task?.cancel()
    phase = .reading(done: 0, total: 1)
    task = Task { [weak self] in
      let kept = await Self.keptReadings(request)
      do {
        let pages = try await Task.detached(priority: .userInitiated) { @Sendable in
          try await TranscriptExport.pages(request, reader: reader, kept: kept) { done, total in
            await MainActor.run { self?.report(done, total) }
          }
        }.value
        guard let self else { return }
        if let folder = request.folder {
          self.phase = .writing
          let markdown = HandwritingText.markdownDocument(title: request.title, pages: pages)
          let files = request.files
          let url = await files.availableURL(in: folder, title: request.title, extension: "md")
          _ = try await files.write(Data(markdown.utf8), to: url, expected: nil, createOnly: true)
          self.phase = .saved(url.lastPathComponent)
        } else {
          Pasteboard.copy(TranscriptExport.plain(pages))
          self.phase = .copied
        }
      } catch is CancellationError {
        self?.phase = .stopped
      } catch {
        self?.phase = .failed
      }
    }
  }
  private func report(_ done: Int, _ total: Int) {
    if case .reading = phase { phase = .reading(done: done, total: total) }
  }
  func stop() {
    task?.cancel()
  }

  // The readings the background kept for this document, if any.
  static func keptReadings(_ request: TranscriptExport.Request) async -> HandwritingRecord? {
    guard let storage = request.storage, let path = request.path else { return nil }
    return await HandwritingIndex.shared.store.record(storage: storage, path: path)
  }
}

// The progress of a copy or a Markdown export. It can be stopped; a Markdown file is only written when every
// page was read, so a stopped export leaves nothing behind.
struct TranscriptSheet: View {
  let request: TranscriptExport.Request
  let onClose: () -> Void
  @State private var job = TranscriptJob()

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(request.folder == nil ? "Copy as text" : "Save as Markdown").font(.theme(.title2).bold())
      switch job.phase {
      case .reading(let done, let total):
        ProgressView(value: Double(done), total: Double(max(total, 1))).accessibilityIdentifier("transcriptProgress")
        Text("Reading page \(min(done + 1, total)) of \(total)")
          .font(.theme(.callout)).foregroundStyle(.secondary)
        HStack {
          Spacer()
          Button("Stop", role: .cancel) { job.stop() }.accessibilityIdentifier("transcriptStop")
        }
      case .writing:
        ProgressView().frame(maxWidth: .infinity)
      case .saved(let name):
        Text("Saved as \(name), next to the notebook.").font(.theme(.callout))
          .accessibilityIdentifier("transcriptSaved")
        HStack { Spacer(); Button("Done") { onClose() }.buttonStyle(.themedProminent) }
      case .copied:
        Text("Copied. Unsure words are in brackets, like [word?].").font(.theme(.callout))
          .accessibilityIdentifier("transcriptCopied")
        HStack { Spacer(); Button("Done") { onClose() }.buttonStyle(.themedProminent) }
      case .stopped:
        Text("Stopped. Nothing was written.").font(.theme(.callout)).foregroundStyle(.secondary)
        HStack { Spacer(); Button("Close") { onClose() } }
      case .failed:
        Text("This could not be written. Check that the folder is still available.")
          .font(.theme(.callout)).foregroundStyle(.secondary)
        HStack { Spacer(); Button("Close") { onClose() } }
      }
    }
    .padding(28).frame(minWidth: 340, idealWidth: 440).themedSheet()
    .interactiveDismissDisabled(job.isRunning)
    .task { job.start(request, reader: HandwritingIndex.shared.reader) }
  }
}
