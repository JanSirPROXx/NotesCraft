import CryptoKit
import Foundation

// What a recovery copy says about the document it holds.
public struct RecoveryInfo: Codable, Equatable, Sendable {
  // The document's path inside the storage folder, as `vaultPath` makes it.
  public var originalPath: String
  // The storage the document is in, if the app knows it.
  public var storageID: String?
  public var title: String
  public var date: Date
  // "notebook", "whiteboard" or "markdown".
  public var kind: String

  public init(
    originalPath: String, storageID: String?, title: String, date: Date, kind: String
  ) {
    self.originalPath = originalPath
    self.storageID = storageID
    self.title = title
    self.date = date
    self.kind = kind
  }
}

// One copy as it is on disk. `info` is nil when the info file is damaged: the writing is still
// there and is offered (with the date of the file), it is never dropped because a small file broke.
public struct RecoveryCopy: Identifiable, Equatable, Sendable {
  public let id: String
  public let content: URL
  public let info: RecoveryInfo?
  public let modified: Date
}

public enum RecoveryError: LocalizedError {
  case full(Int)
  case exists(URL)
  public var errorDescription: String? {
    switch self {
    case .full(let limit):
      coreText(
        "There are \(limit) recovery copies already. Restore or delete some before more are kept.")
    case .exists(let url):
      coreText("A file named \(url.lastPathComponent) is already there.")
    }
  }
}

// Recovery copies keep the writing of a document whose save keeps failing (the provider is offline,
// the file changed on disk, the folder is gone), so that it survives the app being ended by the system.
// One copy per document: a newer one replaces the older, and a normal save of the document removes it.
// Copies are kept in the app's own container, never in the storage folder, so they do not appear in
// the library or sync to another device.
//
// Files are written with complete-until-first-unlock protection (`protect`), so a copy can be written
// while the iPad is locked after it was unlocked once, as the app is leaving the foreground.
public actor RecoveryStore {
  // The bound. A copy is never removed to make room: a full store refuses the new copy with an error
  // that tells the person to restore or delete some, which the save error shows. Each copy is one
  // document, so the limit is far above what a person keeps open in a day.
  public static let maximumCopies = 100

  private let root: URL
  private let fileManager = FileManager.default

  public init(root: URL) {
    self.root = root
  }

  // The name of a document's folder in the store: a digest, so no path characters reach the disk.
  public static func key(forPath path: String) -> String {
    SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  // Writes the copy for `key`. `writeContent` gets a URL to write the document to (a file, or a
  // package directory); it writes into a staging folder first, so a failure leaves the previous copy
  // intact. Replaces an existing copy of the same document.
  public func write(
    key: String, info: RecoveryInfo, writeContent: @Sendable (URL) throws -> Void
  ) throws {
    let folder = root.appendingPathComponent(key, isDirectory: true)
    let isNew = !fileManager.fileExists(atPath: folder.path)
    if isNew, folders().count >= Self.maximumCopies { throw RecoveryError.full(Self.maximumCopies) }
    try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
    do {
      let staging = folder.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
      try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
      defer { try? fileManager.removeItem(at: staging) }
      let staged = staging.appendingPathComponent("content")
      try writeContent(staged)
      let infoStaged = staging.appendingPathComponent("info.json")
      try Self.encoder.encode(info).write(to: infoStaged, options: .atomic)
      // Both replacements are atomic: an interrupted write leaves the previous copy, never a half of one.
      // Content first, then the info: a copy whose info is missing still opens; the reverse would
      // describe a document that is not there.
      try place(staged, at: folder.appendingPathComponent("content"))
      try place(infoStaged, at: folder.appendingPathComponent("info.json"))
      Self.protect(folder)
    } catch {
      // A first write that failed leaves no folder behind, so it does not count towards the bound.
      if isNew { try? fileManager.removeItem(at: folder) }
      throw error
    }
  }

  // Moves `source` to `destination`, replacing an existing item atomically.
  private func place(_ source: URL, at destination: URL) throws {
    if fileManager.fileExists(atPath: destination.path) {
      _ = try fileManager.replaceItemAt(destination, withItemAt: source)
    } else {
      try fileManager.moveItem(at: source, to: destination)
    }
  }

  // Removes the copy of a document. A copy that is not there is not an error.
  public func remove(key: String) throws {
    let folder = root.appendingPathComponent(key, isDirectory: true)
    guard fileManager.fileExists(atPath: folder.path) else { return }
    try fileManager.removeItem(at: folder)
  }

  // Every copy in the store, newest first. A folder that is not a copy (a staging folder left by a
  // write that was ended) is skipped.
  public func list() -> [RecoveryCopy] {
    let copies: [RecoveryCopy] = folders().map { folder in
      let content = folder.appendingPathComponent("content")
      let info = (try? Data(contentsOf: folder.appendingPathComponent("info.json")))
        .flatMap { try? Self.decoder.decode(RecoveryInfo.self, from: $0) }
      let modified =
        info?.date
        ?? ((try? content.resourceValues(forKeys: [.contentModificationDateKey]))?
          .contentModificationDate ?? .distantPast)
      return RecoveryCopy(
        id: folder.lastPathComponent, content: content, info: info, modified: modified)
    }
    return copies.sorted { $0.modified > $1.modified }
  }

  // Copies the content of a copy to `destination`, which must not exist: a restore never overwrites
  // a document. The caller picks the name with `VaultFiles.availableURL`.
  public func restore(_ copy: RecoveryCopy, to destination: URL) throws {
    guard !fileManager.fileExists(atPath: destination.path) else {
      throw RecoveryError.exists(destination)
    }
    try fileManager.copyItem(at: copy.content, to: destination)
  }

  // The folders that hold a copy: a folder without content (a write that was ended) is not one.
  private func folders() -> [URL] {
    let all = (try? fileManager.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    return all.filter { fileManager.fileExists(atPath: $0.appendingPathComponent("content").path) }
  }

  // Applied to every file and folder of a copy. Files that exist get the protection; the attribute is
  // a no-op where the file system has none (the Mac), so a failure is not an error.
  private static func protect(_ folder: URL) {
    let manager = FileManager.default
    let attributes: [FileAttributeKey: Any] = [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
    guard let walker = manager.enumerator(at: folder, includingPropertiesForKeys: nil) else { return }
    try? manager.setAttributes(attributes, ofItemAtPath: folder.path)
    for case let url as URL in walker {
      try? manager.setAttributes(attributes, ofItemAtPath: url.path)
    }
  }

  private static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }()
  private static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }()
}
