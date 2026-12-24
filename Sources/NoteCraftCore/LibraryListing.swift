import Foundation

// The documents of a whole storage folder, and the typed text of a notebook without its ink.

public struct LibraryDocument: Equatable, Sendable {
  public enum Kind: Equatable, Sendable { case notebook, pdf, text }
  public var url: URL
  // Inside the storage folder.
  public var path: String
  public var kind: Kind
  public var stamp: LibraryStamp
  // On this device. A document that is only in the cloud is left alone: reading it would download it.
  public var isHere: Bool
}

public enum LibraryListing {
  // Every document that can hold text, the one changed last first. Nil when the folder cannot be read: a drive
  // that is not connected has nothing in it, and nothing may be forgotten because of that.
  public static func documents(in root: URL) -> [LibraryDocument]? {
    let manager = FileManager.default
    guard (try? manager.contentsOfDirectory(atPath: root.path)) != nil else { return nil }
    let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
    // Hidden files are the trash, the editable side files of PDFs and placeholders of the cloud.
    guard let files = manager.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
    else { return nil }
    let base = root.vaultPath + "/"
    var found: [LibraryDocument] = []
    for case let url as URL in files {
      if Task.isCancelled { return nil }
      let kind: LibraryDocument.Kind
      switch url.pathExtension.lowercased() {
      case "notecraft":
        kind = .notebook
        files.skipDescendants()
      case "pdf": kind = .pdf
      case "md", "markdown", "txt": kind = .text
      default: continue
      }
      let whole = url.vaultPath
      guard whole.hasPrefix(base) else { continue }
      let main = kind == .notebook ? url.appendingPathComponent("manifest.json") : url
      guard var stamp = stamp(of: main) else { continue }
      if kind == .pdf, let side = self.stamp(of: sidecar(of: url).appendingPathComponent("manifest.json")) {
        // What was typed on a PDF is in the file beside it.
        stamp.modified = max(stamp.modified, side.modified)
        stamp.size += side.size
      }
      found.append(
        LibraryDocument(
          url: url, path: String(whole.dropFirst(base.count)), kind: kind, stamp: stamp, isHere: isHere(main)))
    }
    return found.sorted { ($0.stamp.modified, $1.path) > ($1.stamp.modified, $0.path) }
  }

  // The same name as `VaultFiles.sidecar`.
  public static func sidecar(of url: URL) -> URL {
    url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".notecraft")
  }

  private static func stamp(of url: URL) -> LibraryStamp? {
    // Asked of the file again and not of the URL, which remembers its first answer.
    var url = url
    url.removeAllCachedResourceValues()
    guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
      let modified = values.contentModificationDate
    else { return nil }
    return LibraryStamp(modified: modified, size: values.fileSize ?? 0)
  }

  // Whether the content of a file is on this device. iCloud Drive says so itself; other providers leave a file
  // without its data, which the file system marks.
  static func isHere(_ url: URL) -> Bool {
    if let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
      .ubiquitousItemDownloadingStatus, status == .notDownloaded
    {
      return false
    }
    var info = stat()
    guard lstat(url.path, &info) == 0 else { return false }
    return info.st_flags & UInt32(SF_DATALESS) == 0
  }
}

// What a notebook's file says in typed text. The strokes are most of a notebook and hold none of it, so they are
// skipped, except on a page with a strip of tape: what the strip hides is left out, and that needs the page.
public struct NotebookText: Sendable {
  public struct Page: Sendable {
    public var id: UUID
    public var typed: String
    // The PDF page behind it.
    public var pdf: String?
    public var pdfPage: Int
    // The page itself when a strip of tape hides something on it.
    public var covered: NoteCraftCore.Page?
  }
  public var title: String
  public var pages: [Page]

  private struct Slim: Decodable {
    struct Strip: Decodable { var tape: Tape? }
    struct Page: Decodable {
      var id: UUID
      var strokes: [Strip]
      var texts: [TextBox]
      var backgroundPDF: String?
      var backgroundPage: Int?
    }
    // A damaged entry is left out, not the notebook.
    struct Entry: Decodable {
      var title: String?
      var page: UUID?
      private enum Key: CodingKey { case title, page }
      init(from decoder: Decoder) {
        let values = try? decoder.container(keyedBy: Key.self)
        title = try? values?.decode(String.self, forKey: .title)
        page = try? values?.decode(UUID.self, forKey: .page)
      }
    }
    struct Notebook: Decodable {
      var title: String
      var pages: [Page]
      var outline: [Entry]?
    }
    var version: Int
    var notebook: Notebook
  }

  public init(manifest data: Data) throws {
    let slim = try JSONDecoder().decode(Slim.self, from: data)
    guard slim.version == 1 else { throw PackageError.unsupportedVersion(slim.version) }
    title = slim.notebook.title
    let hides = slim.notebook.pages.contains { $0.strokes.contains { $0.tape?.revealed == false } }
    let whole = hides ? try NotebookPackage.notebook(manifest: data).pages : []
    // The names a person gave to pages: a chapter is found by its title.
    var titles: [UUID: [String]] = [:]
    for entry in slim.notebook.outline ?? [] {
      if let page = entry.page, let title = entry.title { titles[page, default: []].append(title) }
    }
    pages = slim.notebook.pages.enumerated().map { index, page in
      var covered: NoteCraftCore.Page?
      if page.strokes.contains(where: { $0.tape?.revealed == false }), whole.indices.contains(index) {
        covered = whole[index]
      }
      let typed: String
      if let covered {
        typed = HandwritingText.plain(HandwritingText.pageLines(covered, reading: []))
      } else {
        typed = page.texts.sorted { $0.origin.y < $1.origin.y }.map(\.text).joined(separator: "\n")
      }
      let named = (titles[page.id] ?? []).filter { !typed.contains($0) }
      return Page(
        id: page.id, typed: (named + [typed]).joined(separator: "\n"), pdf: page.backgroundPDF, pdfPage: page.backgroundPage ?? 0, covered: covered)
    }
  }
}
