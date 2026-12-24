import CryptoKit
import Foundation

// The text of the documents of a storage folder, kept so that the library can search in all of them without
// opening one: typed text boxes, the text of PDFs and Markdown files. Handwriting is read, not copied, and
// has its own store (`HandwritingStore`); the two answers are put together in `LibraryHit.merged`.

// The text of one document, page by page.
public struct LibraryText: Equatable, Sendable {
  public struct Page: Equatable, Sendable {
    // Nil for a page that has no id yet: a PDF that was never opened, a Markdown file.
    public var id: UUID?
    public var text: String
    public init(id: UUID? = nil, text: String) {
      self.id = id
      self.text = LibraryText.flat(text)
    }
  }
  public var title: String
  // A document without pages (Markdown) has its text in one, and a hit in it names no page.
  public var paged: Bool
  public var pages: [Page]
  public init(title: String, paged: Bool = true, pages: [Page]) {
    self.title = LibraryText.flat(title)
    self.paged = paged
    self.pages = pages
  }

  // One line with one space between words, so that a phrase is found across the line breaks of a PDF and the
  // n-th word of the folded text is the n-th word of the text.
  static func flat(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }
  // How text is compared: as `Handwriting.plain`, but with the punctuation, which typed text has for a reason.
  static func folded(_ flat: String) -> String {
    let folded = flat.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
      .replacingOccurrences(of: "ß", with: "ss")
    // Folding never adds or takes a space; if it ever did, the words would no longer correspond.
    return folded.utf8.count(where: { $0 == 32 }) == flat.utf8.count(where: { $0 == 32 }) ? folded : flat.lowercased()
  }
}

// What a search looks for. Nil for nothing, and for a single plain letter, which is on every page; a single
// Chinese or Japanese character is a word.
public struct LibraryQuery: Sendable {
  let bytes: [UInt8]
  let words: Int
  public init?(_ query: String) {
    let flat = LibraryText.flat(query)
    bytes = Array(LibraryText.folded(flat).utf8)
    words = bytes.count(where: { $0 == 32 }) + 1
    guard bytes.count >= 2 else { return nil }
  }
}

// A document that a search found, with the pages it was found on.
public struct LibraryHit: Identifiable, Equatable, Sendable {
  public enum Source: Int, Sendable { case text, handwriting, possible }
  public struct Page: Identifiable, Equatable, Sendable {
    public var id: String { (pageID?.uuidString ?? "") + "#\(number ?? 0)" }
    public var pageID: UUID?
    // Counted from 1; nil in a document without pages.
    public var number: Int?
    // The words around the match, and the match itself.
    public var before: String
    public var match: String
    public var after: String
    public var source: Source
    public init(
      pageID: UUID?, number: Int?, before: String = "", match: String = "", after: String = "", source: Source
    ) {
      self.pageID = pageID
      self.number = number
      self.before = before
      self.match = match
      self.after = after
      self.source = source
    }
  }
  public var id: String { path }
  // Inside the storage folder.
  public var path: String
  public var title: String
  public var titleMatches: Bool
  public var modified: Date
  public var pages: [Page]
  public init(path: String, title: String, titleMatches: Bool = false, modified: Date = .distantPast, pages: [Page]) {
    self.path = path
    self.title = title
    self.titleMatches = titleMatches
    self.modified = modified
    self.pages = pages
  }
  // Only words that were not read with certainty: listed after everything else.
  var isPossible: Bool { !titleMatches && pages.allSatisfy { $0.source == .possible } }

  // One list out of the text and the handwriting that were found. A page that was found by both is listed once,
  // by its text. Documents found by their title come first, then the ones changed last, then the possible ones.
  public static func merged(
    _ text: [LibraryHit], written: [HandwritingHit], query: LibraryQuery, titles: [String: String] = [:],
    modified: [String: Date] = [:]
  ) -> [LibraryHit] {
    var hits = Dictionary(text.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    for found in written {
      var hit = hits[found.path]
        ?? LibraryHit(
          path: found.path, title: titles[found.path] ?? found.title,
          modified: modified[found.path] ?? .distantPast, pages: [])
      let known = hit.pages.contains { $0.pageID == found.pageID || ($0.pageID == nil && $0.number == found.pageNumber) }
      if !known {
        let parts = found.sure ? cut(found.snippet, at: query) : nil
        hit.pages.append(
          Page(
            pageID: found.pageID, number: found.pageNumber, before: parts?.before ?? found.snippet,
            match: parts?.match ?? "", after: parts?.after ?? "", source: found.sure ? .handwriting : .possible))
      }
      hits[found.path] = hit
    }
    return hits.values.map { hit in
      var hit = hit
      hit.pages.sort {
        ($0.source == .possible ? 1 : 0, $0.number ?? 0) < ($1.source == .possible ? 1 : 0, $1.number ?? 0)
      }
      return hit
    }.sorted { a, b in
      if a.titleMatches != b.titleMatches { return a.titleMatches }
      if a.isPossible != b.isPossible { return b.isPossible }
      if a.modified != b.modified { return a.modified > b.modified }
      return a.path < b.path
    }
  }

  // The words before the match, the match and the words after it. `text` is flat.
  static func cut(_ text: String, at query: LibraryQuery) -> (before: String, match: String, after: String)? {
    let folded = Array(LibraryText.folded(text).utf8)
    return folded.withUnsafeBytes { bytes in
      guard let at = find(query.bytes, in: bytes, from: 0, to: bytes.count) else { return nil }
      let first = bytes[0..<at].count(where: { $0 == 32 })
      return cut(text, word: first, count: query.words)
    }
  }
  static let wordsBefore = 6
  static let wordsAfter = 12
  static func cut(_ text: String, word first: Int, count: Int) -> (before: String, match: String, after: String)? {
    let words = text.split(separator: " ", omittingEmptySubsequences: false)
    guard words.indices.contains(first) else { return nil }
    let last = min(words.count, first + count)
    let start = max(0, first - wordsBefore), end = min(words.count, last + wordsAfter)
    let before = (start > 0 ? "… " : "") + words[start..<first].joined(separator: " ")
    let after = words[last..<end].joined(separator: " ") + (end < words.count ? " …" : "")
    return (before, words[first..<last].joined(separator: " "), after)
  }

  static func find(_ needle: [UInt8], in bytes: UnsafeRawBufferPointer, from: Int, to: Int) -> Int? {
    guard to - from >= needle.count, let base = bytes.baseAddress else { return nil }
    return needle.withUnsafeBytes { needle in
      memmem(base + from, to - from, needle.baseAddress!, needle.count).map { UnsafeRawPointer($0) - base }
    }
  }
}

// When a document was last changed: what the pass over the storage folder compares.
public struct LibraryStamp: Codable, Equatable, Sendable {
  public var modified: Date
  public var size: Int
  public init(modified: Date, size: Int) {
    self.modified = modified
    self.size = size
  }
}

// The texts, on this device in the app's own container and never in the storage folder. One file per document:
// a line of JSON, the pages one per line, and the same pages folded for comparing. A search only looks through
// the folded bytes and cuts a snippet out of a page that has the word, so 2000 documents are searched in the
// time between two letters. A file that is missing or damaged is made again by the next pass.
public actor LibraryTextStore {
  private struct Entry: Codable {
    var stamp: LibraryStamp
    var title: String
  }
  private struct Header: Codable {
    var title: String
    var paged: Bool
    var ids: [String]
    // The length of the text in bytes; the folded text follows after a line break.
    var length: Int
  }
  // A document as a search needs it.
  private struct Loaded {
    var header: Header
    var data: Data
    var text: Int
    var folded: Int
  }
  private let root: URL
  private let manager = FileManager.default
  private var entries: [String: [String: Entry]] = [:]
  private var loaded: [String: [String: Loaded]] = [:]

  public init(root: URL) { self.root = root }

  private func folder(_ storage: String) -> URL { root.appendingPathComponent(storage, isDirectory: true) }
  private func list(_ storage: String) -> URL { folder(storage).appendingPathComponent("documents.json") }
  // Named by a digest: a path may be longer than a file name can be, and none can lead out of the folder.
  private func file(_ storage: String, _ path: String) -> URL {
    let name = SHA256.hash(data: Data(path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    return folder(storage).appendingPathComponent(name + ".text")
  }
  private func known(_ storage: String) -> [String: Entry] {
    if let known = entries[storage] { return known }
    let known = (try? Data(contentsOf: list(storage)))
      .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    entries[storage] = known
    return known
  }

  // What the pass compares the folder with.
  public func stamps(storage: String) -> [String: LibraryStamp] { known(storage).mapValues(\.stamp) }
  public func titles(storage: String) -> [String: String] { known(storage).mapValues(\.title) }

  // Keeps the text of a document. `finish` writes the list; a pass that ends before it reads those again.
  public func save(_ text: LibraryText, stamp: LibraryStamp, storage: String, path: String) throws {
    try manager.createDirectory(at: folder(storage), withIntermediateDirectories: true)
    // Made again from the documents when it is missing, so it has no place in a backup.
    var top = root
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? top.setResourceValues(values)
    try Self.encode(text).write(to: file(storage, path), options: Self.writing)
    var known = known(storage)
    known[path] = Entry(stamp: stamp, title: text.title)
    entries[storage] = known
    loaded[storage]?[path] = nil
  }
  private static var writing: Data.WritingOptions {
    #if os(iOS)
      [.atomic, .completeFileProtection]
    #else
      [.atomic]
    #endif
  }
  public func finish(storage: String) {
    guard let known = entries[storage], !known.isEmpty else { return }
    try? JSONEncoder().encode(known).write(to: list(storage), options: Self.writing)
  }
  public func remove(storage: String, paths: [String]) {
    guard !paths.isEmpty else { return }
    var known = known(storage)
    for path in paths {
      known[path] = nil
      loaded[storage]?[path] = nil
      try? manager.removeItem(at: file(storage, path))
    }
    entries[storage] = known
    if known.isEmpty { try? manager.removeItem(at: list(storage)) } else { finish(storage: storage) }
  }
  public func removeAll() {
    try? manager.removeItem(at: root)
    entries = [:]
    loaded = [:]
  }

  static func encode(_ text: LibraryText) throws -> Data {
    let body = Data(text.pages.map(\.text).joined(separator: "\n").utf8)
    let header = Header(
      title: text.title, paged: text.paged, ids: text.pages.map { $0.id?.uuidString ?? "" }, length: body.count)
    var data = try JSONEncoder().encode(header)
    data.append(10)
    data.append(body)
    data.append(10)
    data.append(Data(text.pages.map { LibraryText.folded($0.text) }.joined(separator: "\n").utf8))
    return data
  }
  private static func load(_ url: URL) -> Loaded? {
    guard let data = try? Data(contentsOf: url), let end = data.firstIndex(of: 10),
      let header = try? JSONDecoder().decode(Header.self, from: data[..<end])
    else { return nil }
    let text = end + 1, folded = text + header.length + 1
    guard header.length >= 0, folded <= data.count, data[folded - 1] == 10 else { return nil }
    return Loaded(header: header, data: data, text: text, folded: folded)
  }

  // The documents of the storage whose title or text has the query, with their pages.
  public func search(_ query: LibraryQuery, storage: String, documents limit: Int = 60, pages: Int = 200)
    -> [LibraryHit]
  {
    var hits: [LibraryHit] = []
    let known = known(storage)
    // The ones changed last first, so that the limit leaves out the oldest.
    for (path, entry) in known.sorted(by: { ($0.value.stamp.modified, $1.key) > ($1.value.stamp.modified, $0.key) }) {
      if Task.isCancelled || hits.count >= limit { break }
      if loaded[storage]?[path] == nil {
        loaded[storage, default: [:]][path] = Self.load(file(storage, path))
      }
      let title = Array(LibraryText.folded(entry.title).utf8).withUnsafeBytes {
        LibraryHit.find(query.bytes, in: $0, from: 0, to: $0.count) != nil
      }
      let found = loaded[storage]?[path].map { Self.pages(of: $0, query, limit: pages) } ?? []
      guard title || !found.isEmpty else { continue }
      hits.append(
        LibraryHit(
          path: path, title: entry.title, titleMatches: title, modified: entry.stamp.modified, pages: found))
    }
    return hits
  }
  public func searchEnded() { loaded = [:] }

  private static func pages(of document: Loaded, _ query: LibraryQuery, limit: Int) -> [LibraryHit.Page] {
    document.data.withUnsafeBytes { bytes in
      var found: [LibraryHit.Page] = []
      var page = 0
      var start = document.folded
      let end = bytes.count
      var from = start
      while found.count < limit, let at = LibraryHit.find(query.bytes, in: bytes, from: from, to: end) {
        // The page the match is in, and where that page starts.
        while let line = LibraryHit.find([10], in: bytes, from: start, to: at) {
          page += 1
          start = line + 1
        }
        let word = bytes[start..<at].count(where: { $0 == 32 })
        let parts = line(page, of: document, in: bytes).flatMap { LibraryHit.cut($0, word: word, count: query.words) }
        let id = document.header.ids.indices.contains(page) ? UUID(uuidString: document.header.ids[page]) : nil
        found.append(
          LibraryHit.Page(
            pageID: id, number: document.header.paged ? page + 1 : nil, before: parts?.before ?? "",
            match: parts?.match ?? "", after: parts?.after ?? "", source: .text))
        // One hit per page: on to the next one.
        guard let next = LibraryHit.find([10], in: bytes, from: at, to: end) else { break }
        page += 1
        start = next + 1
        from = start
      }
      return found
    }
  }
  // The n-th page of the text.
  private static func line(_ number: Int, of document: Loaded, in bytes: UnsafeRawBufferPointer) -> String? {
    var start = document.text
    let end = document.text + document.header.length
    for _ in 0..<number {
      guard let next = LibraryHit.find([10], in: bytes, from: start, to: end) else { return nil }
      start = next + 1
    }
    let stop = LibraryHit.find([10], in: bytes, from: start, to: end) ?? end
    return String(decoding: bytes[start..<stop], as: UTF8.self)
  }
}
