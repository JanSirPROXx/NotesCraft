import Foundation

// "Open quickly": finds documents of the storage folder by a few letters. Matching is fuzzy and ignores case and
// accents; a match at the start of a word, or letters next to each other, rank higher; among equal matches the
// most recently changed document comes first. The index is built by `index(root:)`, which runs off the main actor.
public struct QuickItem: Identifiable, Sendable {
  public var id: URL { entry.url }
  public let entry: VaultEntry
  // The path inside the storage folder, without the file extension: what tells two same-named files apart.
  public let path: String
  public init(entry: VaultEntry, path: String) {
    self.entry = entry
    self.path = path
  }
}

public enum QuickFind {
  // Hidden files and the notebook packages' contents are not documents; a `.notecraft` package is one item.
  public static let documentExtensions: Set<String> = ["notecraft", "pdf", "md", "markdown"]

  public static func index(root: URL) -> [QuickItem] {
    let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
    guard
      let walker = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
    else { return [] }
    let rootPath = root.standardizedFileURL.path
    var items: [QuickItem] = []
    for case let url as URL in walker {
      let values = try? url.resourceValues(forKeys: Set(keys))
      let ext = url.pathExtension.lowercased()
      let isDirectory = values?.isDirectory == true
      if ext == "notecraft" {
        walker.skipDescendants()
      } else if isDirectory {
        continue
      } else if !documentExtensions.contains(ext) {
        continue
      }
      let kind: VaultEntryKind
      switch ext {
      case "notecraft": kind = .notebook
      case "pdf": kind = .pdf
      default: kind = .markdown
      }
      let full = url.standardizedFileURL.path
      var relative = full.hasPrefix(rootPath + "/") ? String(full.dropFirst(rootPath.count + 1)) : url.lastPathComponent
      if !relative.isEmpty { relative = (relative as NSString).deletingPathExtension }
      let title = url.deletingPathExtension().lastPathComponent
      let entry = VaultEntry(
        url: url, kind: kind, title: title, modified: values?.contentModificationDate ?? .distantPast)
      items.append(QuickItem(entry: entry, path: relative))
    }
    return items
  }

  // The score of `query` in `text`, or nil when the letters of the query do not occur in order.
  public static func score(_ query: String, in text: String) -> Int? {
    let needle = fold(query).filter { !$0.isWhitespace }
    guard !needle.isEmpty else { return 0 }
    let hay = Array(fold(text))
    var score = 0
    var position = 0
    var previousMatch = -2
    for letter in needle {
      var found = false
      while position < hay.count {
        let index = position
        position += 1
        guard hay[index] == letter else { continue }
        score += 10
        if index == 0 || " -_./()".contains(hay[index - 1]) { score += 15 }
        if index == previousMatch + 1 { score += 8 }
        score -= min(5, max(0, index - previousMatch - 1))
        previousMatch = index
        found = true
        break
      }
      if !found { return nil }
    }
    if hay.starts(with: needle) { score += 30 }
    return score - hay.count / 8
  }

  // The best matches for `query`, most relevant first. An empty query lists the most recent documents.
  public static func rank(_ items: [QuickItem], query: String, limit: Int = 60) -> [QuickItem] {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      return Array(items.sorted { $0.entry.modified > $1.entry.modified }.prefix(limit))
    }
    var scored: [(QuickItem, Int)] = []
    scored.reserveCapacity(min(items.count, 512))
    for item in items {
      let best = [score(trimmed, in: item.entry.title), score(trimmed, in: item.path)].compactMap { $0 }.max()
      if let best { scored.append((item, best)) }
    }
    scored.sort { lhs, rhs in
      if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
      return lhs.0.entry.modified > rhs.0.entry.modified
    }
    return scored.prefix(limit).map(\.0)
  }

  private static func fold(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
  }
}

// What a link to another document needs from the document's manifest: its id and the ids of its pages.
public struct DocumentHeader: Sendable, Equatable {
  public let id: UUID
  public let pages: [UUID]
  public init(id: UUID, pages: [UUID]) {
    self.id = id
    self.pages = pages
  }
}

extension QuickFind {
  private struct HeaderFile: Decodable {
    struct Notebook: Decodable {
      struct Page: Decodable { let id: UUID }
      let id: UUID
      let pages: [Page]
    }
    let notebook: Notebook
  }

  // Reads the header of a `.notecraft` package, or of the package beside a PDF. Nil for anything else, for a PDF
  // that was never written on and for an unreadable manifest.
  public static func header(of document: URL) -> DocumentHeader? {
    let package = document.pathExtension.lowercased() == "pdf" ? LibraryListing.sidecar(of: document) : document
    guard package.pathExtension.lowercased() == "notecraft",
      let data = try? Data(contentsOf: package.appendingPathComponent("manifest.json")),
      let file = try? JSONDecoder().decode(HeaderFile.self, from: data)
    else { return nil }
    return DocumentHeader(id: file.notebook.id, pages: file.notebook.pages.map(\.id))
  }

  // The path of a file inside the storage folder, with its extension ("Work/Plan.notecraft").
  public static func relativePath(of url: URL, in root: URL) -> String {
    let full = url.standardizedFileURL.path
    let base = root.standardizedFileURL.path
    return full.hasPrefix(base + "/") ? String(full.dropFirst(base.count + 1)) : url.lastPathComponent
  }

  // Finds the document a link means: the file at the link's last known path if it still is that document, else
  // any document of the folder with the same id (a rename or a move inside the folder). Nil when it is gone.
  // Reads manifests, so it must run off the main actor.
  public static func resolve(document id: UUID, lastPath: String, root: URL) -> URL? {
    // The last path comes from a file that may have been written by someone else: it must stay in the folder.
    let direct = NotescraftAddress.contained(lastPath, in: root)
      .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    if let direct, header(of: direct)?.id == id { return direct }
    if let moved = index(root: root).lazy.map(\.entry.url).first(where: { header(of: $0)?.id == id }) { return moved }
    // A PDF has no lasting id before it is written on, and gets a new one when another application changes it: it
    // is the document at its place.
    return direct?.pathExtension.lowercased() == "pdf" ? direct : nil
  }

  // The kind a document is shown as: a whiteboard is a `.notecraft` package whose manifest says so.
  public static func kind(of url: URL) -> VaultEntryKind {
    switch url.pathExtension.lowercased() {
    case "notecraft":
      guard let data = try? Data(contentsOf: url.appendingPathComponent("manifest.json")),
        let file = try? JSONDecoder().decode(KindFile.self, from: data)
      else { return .notebook }
      return file.notebook.kind == "whiteboard" ? .whiteboard : .notebook
    case "pdf": return .pdf
    case "md", "markdown", "txt": return .markdown
    default: return .other
    }
  }

  private struct KindFile: Decodable {
    struct Notebook: Decodable { let kind: String? }
    let notebook: Notebook
  }
}
