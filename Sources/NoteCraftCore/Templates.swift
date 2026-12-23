import Foundation

public enum TemplateError: LocalizedError, Equatable {
  // A template with this name is already in the folder; nothing was written.
  case nameTaken(URL)

  public var errorDescription: String? {
    switch self {
    case .nameTaken(let url):
      coreText("A template named “\(url.deletingPathExtension().lastPathComponent)” already exists.")
    }
  }
}

// What saving does when a template of that name is already there. Only `.ask` is the default: an
// existing template is never overwritten unless the person chose to replace it.
public enum TemplateNameConflict: Sendable {
  case ask, replace, keepBoth
}

public struct TemplateEntry: Identifiable, Sendable, Equatable {
  public var id: URL { url }
  public let url: URL
  public let title: String
  public let kind: VaultEntryKind
  public let modified: Date
  // False while iCloud is still bringing the template down; it is listed but cannot be used yet.
  public let ready: Bool

  public var vaultEntry: VaultEntry {
    VaultEntry(url: url, kind: kind, title: title, modified: modified)
  }
}

// Templates are ordinary notebooks and PDFs in the `Templates` folder at the root of a storage. The
// folder is not hidden: a team that shares a OneDrive or iCloud folder shares its templates with it.
public actor TemplateStore {
  public static let shared = TemplateStore()
  public static let folderName = "Templates"

  private let packages = PackageStore()
  private let files = VaultFiles()

  public static func folder(in root: URL) -> URL {
    root.appendingPathComponent(folderName, isDirectory: true)
  }

  public init() {}

  // The templates in `folder`, sorted by name. A missing folder is an empty list, a package that cannot
  // be read is left out, and a package iCloud has not downloaded yet is listed as not ready (its
  // download is started), so the sheet never waits on the network.
  public func list(in folder: URL) -> [TemplateEntry] {
    let keys: [URLResourceKey] = [
      .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey,
    ]
    guard
      let urls = try? FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
    else { return [] }
    var entries: [TemplateEntry] = []
    for url in urls {
      let values = try? url.resourceValues(forKeys: Set(keys))
      let modified = values?.contentModificationDate ?? .distantPast
      let downloaded = values?.ubiquitousItemDownloadingStatus != .notDownloaded
      if !downloaded { try? FileManager.default.startDownloadingUbiquitousItem(at: url) }
      switch url.pathExtension.lowercased() {
      case "notecraft":
        if downloaded, let header = Self.header(of: url) {
          let kind: VaultEntryKind = header.kind == .whiteboard ? .whiteboard : .notebook
          entries.append(
            TemplateEntry(
              url: url, title: header.title, kind: kind, modified: modified, ready: true))
        } else if !downloaded {
          entries.append(
            TemplateEntry(
              url: url, title: url.deletingPathExtension().lastPathComponent, kind: .notebook,
              modified: modified, ready: false))
        }
      case "pdf":
        entries.append(
          TemplateEntry(
            url: url, title: url.deletingPathExtension().lastPathComponent, kind: .pdf,
            modified: modified, ready: downloaded))
      default:
        continue
      }
    }
    return entries.sorted {
      $0.title.localizedStandardCompare($1.title) == .orderedAscending
    }
  }

  // Saves `package` as a template named `title` in `folder` and returns where it was written. The
  // copy is the notebook as it is, or only its empty form when `keepHandwriting` is false.
  @discardableResult
  public func save(
    _ package: NotebookPackage, title: String, in folder: URL, keepHandwriting: Bool,
    conflict: TemplateNameConflict = .ask
  ) async throws -> URL {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let stem = Self.fileStem(for: title)
    var url = folder.appendingPathComponent(stem).appendingPathExtension("notecraft")
    if FileManager.default.fileExists(atPath: url.path) {
      switch conflict {
      case .ask: throw TemplateError.nameTaken(url)
      case .replace: break
      case .keepBoth:
        url = await files.availableURL(in: folder, title: stem, extension: "notecraft")
      }
    }
    var copy = keepHandwriting ? package : Self.emptyForm(package)
    copy.notebook.title = title
    try await packages.save(copy, to: url)
    return url
  }

  // A new notebook made from a template. The template is only read: it keeps its own identities and
  // bytes, and the copy gets fresh page and object IDs, so the two never share anything.
  public func newNotebook(from entry: TemplateEntry, now: Date = Date()) async throws
    -> NotebookPackage
  {
    let source: NotebookPackage
    if entry.kind == .pdf {
      source = try await ImportEngine().pdf(entry.url)
    } else {
      source = try await packages.read(from: entry.url)
    }
    var fresh = try source.asNewNotebook(title: Self.datedTitle(entry.title, now: now))
    fresh.notebook.kind = source.notebook.kind
    // An answer keeps its text, but the strokes it was read from get new IDs in the copy, so its
    // link to them would point at nothing and be dropped on the first edit.
    for index in fresh.notebook.pages.indices {
      for box in fresh.notebook.pages[index].texts.indices {
        fresh.notebook.pages[index].texts[box].calculation = nil
      }
    }
    return fresh
  }

  // The template without what was written on it: pages, backgrounds, text boxes, pictures and PDF
  // pages stay, strokes go. A text box that was an answer keeps its text but no longer links to ink.
  public static func emptyForm(_ package: NotebookPackage) -> NotebookPackage {
    var form = package
    for index in form.notebook.pages.indices {
      form.notebook.pages[index].strokes = []
      for box in form.notebook.pages[index].texts.indices {
        form.notebook.pages[index].texts[box].calculation = nil
      }
    }
    return form
  }

  // "Visit" on 23 December 2026 becomes "Visit Dec 23, 2026" in the locale of that moment. The title
  // is data once it is stored, so it is formatted here, once, and not again when it is shown.
  public static func datedTitle(_ name: String, now: Date) -> String {
    let date = now.formatted(date: .abbreviated, time: .omitted)
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? date : "\(trimmed) \(date)"
  }

  // The file name a title gets, with the characters a file name cannot hold replaced.
  public static func fileStem(for title: String) -> String {
    let safe = title.components(separatedBy: CharacterSet(charactersIn: "/\\:\n\r")).joined(
      separator: " "
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    return safe.isEmpty ? coreText("Untitled") : safe
  }

  // The title and kind of a notebook, read from the start of its manifest. Nil when the package is
  // missing or its manifest does not decode, so a damaged template is skipped, not fatal.
  private static func header(of package: URL) -> (title: String, kind: NotebookKind?)? {
    struct Header: Decodable {
      struct Summary: Decodable {
        var title: String
        var kind: NotebookKind?
      }
      var notebook: Summary
    }
    guard
      let data = try? Data(contentsOf: package.appendingPathComponent("manifest.json")),
      let header = try? JSONDecoder().decode(Header.self, from: data)
    else { return nil }
    return (header.notebook.title, header.notebook.kind)
  }
}
