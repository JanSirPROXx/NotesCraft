import Foundation

// The print of a page: what was read of its PDF page without a text layer, or of its pictures. The key says
// what was read (`ContentDigest` of the PDF and the page, or of each picture with its place), so a reading
// is only used while the key is the same.
public struct PrintedReading: Codable, Equatable, Sendable {
  public var key: String
  public var reader: String
  // In the coordinates of the page.
  public var lines: [[HandwrittenWord]]
  public init(key: String, reader: String, lines: [[HandwrittenWord]]) {
    self.key = key
    self.reader = reader
    self.lines = lines
  }
}

// What was read of one picture: its words in its pixels (`width` by `height`, from the top left corner), so
// the same picture is found wherever it lies on a page and at whatever size. Keyed by the digest of the
// picture's file, so a picture that is on several pages is read once.
public struct PictureReading: Codable, Equatable, Sendable {
  public var reader: String
  public var width: Double
  public var height: Double
  public var lines: [[HandwrittenWord]]
  public init(reader: String, width: Double, height: Double, lines: [[HandwrittenWord]]) {
    self.reader = reader
    self.width = width
    self.height = height
    self.lines = lines
  }
}

// What was read of one document: its pages in order, with the reading of each page that has one.
public struct HandwritingRecord: Codable, Equatable, Sendable {
  public struct Page: Codable, Equatable, Sendable {
    public var id: UUID
    public var reading: PageReading?
    // Optional keys: a file written before printed text was read still opens.
    public var printed: PrintedReading?
    // The words that no strip of tape hides, when a strip hides some: the library's search looks through
    // these, so that it does not give away what is under the tape.
    public var shown: [[HandwrittenWord]]?
    public init(id: UUID, reading: PageReading?, printed: PrintedReading? = nil, shown: [[HandwrittenWord]]? = nil) {
      self.id = id
      self.reading = reading
      self.printed = printed
      self.shown = shown
    }
  }
  public var pages: [Page]
  // Pictures by the digest of their file.
  public var pictures: [String: PictureReading]?
  public init(pages: [Page], pictures: [String: PictureReading]? = nil) {
    self.pages = pages
    self.pictures = pictures
  }
}

// A page of some document of the library that a search found.
public struct HandwritingHit: Identifiable, Equatable, Sendable {
  public var id: String { path + "#" + pageID.uuidString }
  // Inside the storage folder.
  public let path: String
  public let pageID: UUID
  public let pageNumber: Int
  public let snippet: String
  public let sure: Bool
  public var title: String {
    URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
  }
}

// The words that were read from handwriting, kept on this device in the app's own container and never in
// the storage folder: they are made from the ink, so they can be thrown away and made again at any time,
// and a notebook that is shared does not carry them along. One file per document, at the document's own
// path under the folder of its storage, so moving, copying or deleting a document or a whole folder is
// the same operation here. A file that is missing or damaged only means that the pages are read again.
public actor HandwritingStore {
  private let root: URL
  private let manager = FileManager.default
  // The library search asks again for every letter that is typed. Emptied when it is over.
  private var loaded: [String: [(id: UUID, page: SearchablePage?)]] = [:]

  public init(root: URL) { self.root = root }

  private func folder(_ storage: String) -> URL { root.appendingPathComponent(storage, isDirectory: true) }
  private static let suffix = ".json"
  private func file(_ storage: String, _ path: String) -> URL {
    folder(storage).appendingPathComponent(path + Self.suffix)
  }
  // A path from outside that would lead out of the folder is not one of ours.
  private func valid(_ path: String) -> Bool {
    !path.isEmpty && !path.split(separator: "/").contains("..")
  }

  public func record(storage: String, path: String) -> HandwritingRecord? {
    guard valid(path), let data = try? Data(contentsOf: file(storage, path)) else { return nil }
    return try? JSONDecoder().decode(HandwritingRecord.self, from: data)
  }

  public func save(_ record: HandwritingRecord, storage: String, path: String) throws {
    guard valid(path) else { return }
    guard record.pages.contains(where: { $0.reading != nil || $0.printed != nil }) else {
      remove(storage: storage, path: path)
      return
    }
    let url = file(storage, path)
    try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Made again from the notebooks when it is missing, so it has no place in a backup.
    var top = root
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? top.setResourceValues(values)
    var options: Data.WritingOptions = [.atomic]
    #if os(iOS)
      options.insert(.completeFileProtection)
    #endif
    try JSONEncoder().encode(record).write(to: url, options: options)
    loaded[storage + "/" + path] = nil
  }

  // The document or folder at `source` is now (also, for a copy) at `destination`.
  public func relocate(storage: String, from source: String, to destination: String, copy: Bool = false) {
    guard valid(source), valid(destination), source != destination else { return }
    for suffix in [Self.suffix, ""] {
      let from = folder(storage).appendingPathComponent(source + suffix)
      let to = folder(storage).appendingPathComponent(destination + suffix)
      guard manager.fileExists(atPath: from.path) else { continue }
      try? manager.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? manager.removeItem(at: to)
      if copy { try? manager.copyItem(at: from, to: to) } else { try? manager.moveItem(at: from, to: to) }
    }
    loaded = [:]
  }

  public func remove(storage: String, path: String) {
    guard valid(path) else { return }
    for suffix in [Self.suffix, ""] {
      try? manager.removeItem(at: folder(storage).appendingPathComponent(path + suffix))
    }
    loaded = [:]
  }

  public func removeAll() {
    try? manager.removeItem(at: root)
    loaded = [:]
  }

  // What was read of a document that is no longer in the storage folder (deleted in the Files app or on
  // another device) goes too. Only with the folder at hand: a drive that is not connected has nothing
  // in it either.
  public func prune(storage: String, documents: URL) {
    guard (try? manager.contentsOfDirectory(atPath: documents.path)) != nil else { return }
    for path in paths(storage) where !exists(path, in: documents) {
      remove(storage: storage, path: path)
    }
  }
  // iCloud Drive leaves a hidden placeholder for a document that is not on this device.
  private func exists(_ path: String, in documents: URL) -> Bool {
    let url = documents.appendingPathComponent(path)
    let placeholder = url.deletingLastPathComponent()
      .appendingPathComponent("." + url.lastPathComponent + ".icloud")
    return manager.fileExists(atPath: url.path) || manager.fileExists(atPath: placeholder.path)
  }

  private func paths(_ storage: String) -> [String] {
    let base = folder(storage)
    guard let files = manager.enumerator(atPath: base.path) else { return [] }
    return files.compactMap { $0 as? String }.filter { $0.hasSuffix(Self.suffix) }
      .map { String($0.dropLast(Self.suffix.count)) }.sorted()
  }

  // The pages of the storage's documents that match, the sure ones first.
  public func search(
    _ query: HandwritingQuery, storage: String, documents: URL, limit: Int = 400
  ) -> [HandwritingHit] {
    var sure: [HandwritingHit] = []
    var possible: [HandwritingHit] = []
    for path in paths(storage) {
      if Task.isCancelled || sure.count >= limit { break }
      guard exists(path, in: documents) else { continue }
      for (index, entry) in pages(storage, path).enumerated() {
        guard let matches = entry.page?.matches(query), let first = matches.first(where: \.sure) ?? matches.first
        else { continue }
        let hit = HandwritingHit(
          path: path, pageID: entry.id, pageNumber: index + 1, snippet: first.snippet, sure: first.sure)
        if first.sure { sure.append(hit) } else { possible.append(hit) }
      }
    }
    return Array((sure + possible).prefix(limit))
  }
  private func pages(_ storage: String, _ path: String) -> [(id: UUID, page: SearchablePage?)] {
    let key = storage + "/" + path
    if let known = loaded[key] { return known }
    let pages = record(storage: storage, path: path)?.pages.map {
      (id: $0.id, page: Self.searchable($0))
    } ?? []
    loaded[key] = pages
    return pages
  }
  public func searchEnded() { loaded = [:] }

  // The handwriting and the print of a page, read as one.
  public static func searchable(_ page: HandwritingRecord.Page) -> SearchablePage? {
    guard page.reading != nil || page.printed != nil else { return nil }
    return SearchablePage(
      PageReading(
        ink: page.reading?.ink ?? "", reader: page.reading?.reader ?? "",
        lines: page.shown ?? (page.reading?.lines ?? []) + (page.printed?.lines ?? [])))
  }
}
