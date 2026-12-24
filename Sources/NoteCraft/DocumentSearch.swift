import NoteCraftCore
import Observation
import PDFKit

struct DocumentSearchResult: Identifiable, Sendable {
  var id: UUID { pageID }
  let pageID: UUID
  let pageNumber: Int
  let snippet: String
  let highlights: [Rect]
  // What the page was found by. Handwriting that was not read with certainty is only a possible match,
  // and is listed as one after the others.
  enum Source: Sendable {
    case text, handwriting, possible
    var title: String? {
      switch self {
      case .text: nil
      case .handwriting: tr("Handwriting")
      case .possible: tr("Possible match")
      }
    }
  }
  var source = Source.text
}

@MainActor @Observable final class DocumentSearch {
  private(set) var results: [DocumentSearchResult] = []
  private(set) var isSearching = false
  @ObservationIgnored private var worker: Task<[DocumentSearchResult], Never>?
  private var generation = 0

  func update(
    _ package: NotebookPackage, query: String, handwriting: [UUID: HandwritingIndex.ReadPage] = [:],
    keepingResults: Bool = false
  ) {
    worker?.cancel()
    generation += 1
    let generation = generation
    // A page that was read in the meantime adds to the list; emptying it first would make it flicker.
    if !keepingResults { results = [] }
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty else {
      results = []
      isSearching = false
      return
    }
    isSearching = true
    let worker = Task.detached(priority: .userInitiated) {
      Self.find(package, query: query, handwriting: handwriting)
    }
    self.worker = worker
    Task { [weak self] in
      let results = await worker.value
      guard let self, generation == self.generation else { return }
      self.results = results
      self.isSearching = false
    }
  }

  nonisolated static func find(
    _ package: NotebookPackage, query: String, handwriting: [UUID: HandwritingIndex.ReadPage] = [:]
  ) -> [DocumentSearchResult] {
    guard !query.isEmpty else { return [] }
    let written = HandwritingQuery(query)
    var documents: [String: PDFDocument] = [:]
    var result: [DocumentSearchResult] = []
    for (index, page) in package.notebook.pages.enumerated() {
      if Task.isCancelled { break }
      // What a strip of tape hides is not given away by the search.
      let covers = page.strokes.filter(\.isCover)
      func hidden(_ rect: Rect) -> Bool {
        let middle = Point(rect.x + rect.width / 2, rect.y + rect.height / 2)
        return covers.contains { $0.tapeCovers(middle) }
      }
      let texts = page.texts.filter { $0.text.localizedStandardContains(query) && !hidden($0.bounds) }
      // Words on a folded note are found too (folding only tidies up); their highlight marks the
      // marker, because the place where they were written is not drawn.
      var highlights = texts.map(\.bounds)
      var snippet = texts.first?.text
      if let name = page.backgroundPDF, let data = package.assets[name] {
        if documents[name] == nil { documents[name] = PDFDocument(data: data) }
        if let source = documents[name]?.page(at: page.backgroundPage ?? 0),
          let string = source.string, let reference = source.pageRef
        {
          let text = string as NSString
          let transform = reference.getDrawingTransform(
            .mediaBox,
            rect: CGRect(x: 0, y: 0, width: page.dimensions.x, height: page.dimensions.y),
            rotate: 0, preserveAspectRatio: true)
          var location = 0
          while location < text.length {
            if Task.isCancelled { return result }
            let range = text.range(
              of: query, options: [.caseInsensitive, .diacriticInsensitive],
              range: NSRange(location: location, length: text.length - location))
            guard range.location != NSNotFound, range.length > 0 else { break }
            let lines = source.selection(for: range)?.selectionsByLine() ?? []
            let places = lines.map { line in
              let r = line.bounds(for: source).applying(transform)
              return Rect(x: r.minX, y: page.dimensions.y - r.maxY, width: r.width, height: r.height)
            }
            let shown = places.filter { !hidden($0) }
            if places.isEmpty || !shown.isEmpty {
              // On a page with tape only the word itself is shown: its neighbors may be covered.
              if snippet == nil {
                var start = covers.isEmpty ? max(0, range.location - 35) : range.location
                // From the start of a word, not from the middle of one.
                if covers.isEmpty, start > 0 {
                  let gap = text.rangeOfCharacter(
                    from: .whitespacesAndNewlines, options: [],
                    range: NSRange(location: start - 1, length: range.location - start + 1))
                  if gap.location != NSNotFound { start = gap.location + gap.length }
                }
                let length = covers.isEmpty ? min(110, text.length - start) : range.length
                snippet = text.substring(with: NSRange(location: start, length: length))
              }
              highlights += shown
            }
            location = range.location + range.length
          }
        }
      }
      var source = DocumentSearchResult.Source.text
      // Only a reading of exactly the ink that is on the page now: what was erased or moved since is
      // not found where it no longer is.
      if let written, let read = handwriting[page.id], read.strokes == page.strokes {
        let matches = read.page.matches(written)
        let sure = matches.filter(\.sure)
        if snippet == nil { source = sure.isEmpty ? .possible : .handwriting }
        if !sure.isEmpty || snippet == nil {
          let shown = sure.isEmpty ? matches : sure
          snippet = snippet ?? shown.first?.snippet
          highlights += shown.flatMap(\.words)
        }
      }
      if let snippet {
        let folded = (page.notes ?? []).filter(\.isFolded)
        if !folded.isEmpty {
          highlights = highlights.map { rect in
            let centre = Point(rect.x + rect.width / 2, rect.y + rect.height / 2)
            return folded.first { $0.frame.contains(centre) }?.marker ?? rect
          }
        }
        result.append(
          DocumentSearchResult(
            pageID: page.id, pageNumber: index + 1,
            snippet: String(snippet.replacingOccurrences(of: "\n", with: " ").prefix(120)),
            highlights: highlights, source: source))
      }
    }
    return result.filter { $0.source != .possible } + result.filter { $0.source == .possible }
  }
}
