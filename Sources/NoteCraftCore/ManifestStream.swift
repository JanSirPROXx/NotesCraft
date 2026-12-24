import Foundation
#if canImport(Darwin)
  import Darwin
#endif

// Writes `manifest.json` in pieces, so an autosave costs what changed and not the whole notebook.
//
// The bytes are exactly those of `NotebookPackage.manifestData()`: a header (everything before the
// pages), the pages separated by commas, and a tail. A page encodes to the same bytes alone as it
// does inside the notebook (sorted keys, no context), so a page that has not changed since the last
// save is copied from the manifest on disk, and only changed or new pages are encoded. Whatever does
// not fit (no memory of the file, another writer changed it, a range that does not hold a whole
// object) is encoded again, which is what `manifestData()` does. When the pieces cannot be made at all,
// `PackageStore` writes `manifestData()` as a whole: this way of saving can never be the reason that a save fails.
enum ManifestStream {
  // Where each page of the manifest on disk lies, with the file it was written to.
  struct Memory: Sendable {
    var pages: [Page]
    var ranges: [Range<Int>]
    var identity: Identity
  }

  struct Identity: Equatable, Sendable {
    var inode: UInt64
    var size: Int64
    var seconds: Int
    var nanoseconds: Int
  }

  // The manifest as `Manifest(version: 1, notebook:)` encodes it, so the same key order is kept.
  private struct Header: Encodable {
    var version = 1
    var notebook: Notebook
  }

  private static let marker = Data("\"pages\":[]".utf8)

  static func encoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return encoder
  }

  // Everything before the pages (up to the opening bracket), and from the closing bracket on.
  static func pieces(of notebook: Notebook) throws -> (header: Data, tail: Data) {
    var empty = notebook
    empty.pages = []
    let bytes = try encoder().encode(Header(notebook: empty))
    let found = bytes.ranges(of: marker)
    guard found.count == 1, let at = found.first else { throw PackageError.invalidPackage }
    let headerEnd = at.lowerBound + marker.count - 1  // keeps the opening bracket of the pages
    return (bytes.subdata(in: 0..<headerEnd), bytes.subdata(in: (at.upperBound - 1)..<bytes.count))
  }

  static func identity(of url: URL) -> Identity? {
    #if canImport(Darwin)
      var info = stat()
      guard stat(url.path, &info) == 0 else { return nil }
      return Identity(
        inode: UInt64(info.st_ino), size: Int64(info.st_size),
        seconds: Int(info.st_mtimespec.tv_sec), nanoseconds: Int(info.st_mtimespec.tv_nsec))
    #else
      return nil
    #endif
  }

  // The new manifest, complete in a temporary file beside the old one. Nothing of the notebook has changed yet;
  // `commit` renames it over the old manifest, `discard` takes it away.
  struct Prepared {
    var file: URL
    var memory: Memory
    var encoded: Int

    func commit(to manifest: URL) throws {
      guard rename(file.path, manifest.path) == 0 else {
        discard()
        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: manifest.path])
      }
    }
    func discard() { try? FileManager.default.removeItem(at: file) }
  }

  private static let prefix = ".manifest-"
  private static let suffix = ".tmp"
  // Temporary files of saves that were cut off by the end of the app. Only called while the package is
  // coordinated for writing, so none of them is in use.
  static func removeLeftovers(in folder: URL) {
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    where name.hasPrefix(prefix) && name.hasSuffix(suffix) {
      try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
    }
  }

  // Writes the manifest of `package` beside `manifest`. `previous` describes the file that is there now, if it is
  // known.
  static func prepare(_ package: NotebookPackage, replacing manifest: URL, previous: Memory?) throws -> Prepared {
    let (header, tail) = try pieces(of: package.notebook)
    let pages = package.notebook.pages
    let encoder = encoder()
    let folder = manifest.deletingLastPathComponent()
    let temporary = folder.appendingPathComponent(prefix + UUID().uuidString + suffix)
    var complete = false
    defer { if !complete { try? FileManager.default.removeItem(at: temporary) } }
    guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
      throw PackageError.invalidPackage
    }
    let handle = try FileHandle(forWritingTo: temporary)
    defer { try? handle.close() }

    // The page bytes of the file on disk, mapped: a page that has not changed is copied from it.
    var old: Data?
    var oldIndex: [Page.ID: Int] = [:]
    if let previous, previous.pages.count == previous.ranges.count,
      let mapped = try? Data(contentsOf: manifest, options: .mappedIfSafe),
      // Asked after the file was opened: if it was replaced in between, this is another one.
      identity(of: manifest) == previous.identity, mapped.count == previous.identity.size
    {
      old = mapped
      for (i, page) in previous.pages.enumerated() where oldIndex[page.id] == nil { oldIndex[page.id] = i }
    }

    var offset = 0
    var ranges: [Range<Int>] = []
    func put(_ data: Data) throws {
      try handle.write(contentsOf: data)
      offset += data.count
    }
    try put(header)
    var encoded = 0
    for (n, page) in pages.enumerated() {
      if n > 0 { try put(Data([0x2C])) }  // ","
      var bytes: Data?
      if let old, let previous, let i = oldIndex[page.id], previous.pages[i] == page {
        let range = previous.ranges[i]
        if range.upperBound <= old.count, range.count > 1, old[range.lowerBound] == 0x7B,
          old[range.upperBound - 1] == 0x7D
        {
          bytes = old.subdata(in: range)
        }
      }
      if bytes == nil {
        bytes = try encoder.encode(page)
        encoded += 1
      }
      let start = offset
      try put(bytes!)
      ranges.append(start..<offset)
    }
    try put(tail)
    try handle.synchronize()

    // Every byte that was meant to be written is there.
    guard let identity = identity(of: temporary), identity.size == offset else { throw PackageError.invalidPackage }
    complete = true
    return Prepared(
      file: temporary, memory: Memory(pages: pages, ranges: ranges, identity: identity), encoded: encoded)
  }
}

extension Data {
  // Every place where `needle` starts, without overlaps.
  fileprivate func ranges(of needle: Data) -> [Range<Int>] {
    var found: [Range<Int>] = []
    guard needle.count > 0, count >= needle.count else { return found }
    var i = startIndex
    while i <= endIndex - needle.count {
      if self[i] == needle[needle.startIndex], self[i..<(i + needle.count)].elementsEqual(needle) {
        found.append((i - startIndex)..<(i - startIndex + needle.count))
        i += needle.count
      } else {
        i += 1
      }
    }
    return found
  }
}
