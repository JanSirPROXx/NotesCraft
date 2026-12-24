import Foundation

// `notescraft://open?notebook=<id>&path=<Folder/Name.notecraft>&page=<number>`: an address other apps can open
// (Obsidian, Notes, Calendar) and that "Copy link to this page" makes. Every incoming address is untrusted: a
// path must stay inside the storage folder, a page must be a real number, and anything else is ignored.
public enum NotescraftAddress {
  public static let scheme = "notescraft"
  public static let host = "open"

  public struct Target: Equatable, Sendable {
    public var notebook: UUID?
    public var path: String?
    public var page: Int?
    public init(notebook: UUID? = nil, path: String? = nil, page: Int? = nil) {
      self.notebook = notebook
      self.path = path
      self.page = page
    }
  }

  public static func make(notebook: UUID, path: String?, page: Int?) -> URL? {
    var parts = URLComponents()
    parts.scheme = scheme
    parts.host = host
    var items = [URLQueryItem(name: "notebook", value: notebook.uuidString)]
    if let path { items.append(URLQueryItem(name: "path", value: path)) }
    if let page { items.append(URLQueryItem(name: "page", value: String(page))) }
    parts.queryItems = items
    return parts.url
  }

  // Nil for anything that is not a valid address of this app. An address without a notebook and without a
  // safe path says nothing, so it is nil too.
  public static func parse(_ url: URL) -> Target? {
    guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == host,
      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
    else { return nil }
    var target = Target()
    for item in items {
      let value = item.value ?? ""
      switch item.name {
      case "notebook":
        target.notebook = UUID(uuidString: value)
      case "path":
        if isSafeRelativePath(value) { target.path = value }
      case "page":
        if let number = Int(value), (1...100_000).contains(number) { target.page = number }
      default:
        continue
      }
    }
    guard target.notebook != nil || target.path != nil else { return nil }
    return target
  }

  // A relative path of a document: no leading slash, no empty, hidden, `.` or `..` parts, no backslashes or control
  // characters, and a document extension.
  public static func isSafeRelativePath(_ path: String) -> Bool {
    guard !path.isEmpty, path.utf8.count <= 1024, !path.hasPrefix("/"), !path.contains("\\") else { return false }
    guard path.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) else { return false }
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    for part in parts where part.isEmpty || part == "." || part == ".." || part.hasPrefix(".") { return false }
    return QuickFind.documentExtensions.contains((path as NSString).pathExtension.lowercased())
  }

  // The file a safe relative path means inside the storage folder, following symbolic links only inside it. Nil
  // when it would lead out of the folder.
  public static func contained(_ relative: String, in root: URL) -> URL? {
    guard isSafeRelativePath(relative) else { return nil }
    let base = root.resolvingSymlinksInPath().standardizedFileURL.path
    let candidate = root.appendingPathComponent(relative).resolvingSymlinksInPath().standardizedFileURL
    guard candidate.path.hasPrefix(base + "/") else { return nil }
    return candidate
  }
}
