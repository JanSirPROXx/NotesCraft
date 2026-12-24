import Foundation

// A document's place for the study records: its path inside the storage folder. Absolute paths change when the
// app is updated or restored (the container's path changes), so the folder itself is not part of a record.
public enum StudyPath {
  public static func relative(_ url: URL, root: URL?) -> String {
    let path = url.vaultPath
    guard let root else { return path }
    let base = root.vaultPath
    return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
  }

  // Where the records of a document in the trash are kept: no file can be at such a path, so the badge and the
  // study never see them, and a restore moves them back. The trash item's id keeps two trashed "Bio"s apart.
  public static let trashPrefix = "trash:"
  public static func trashed(_ id: UUID, originalPath: String) -> String {
    trashPrefix + id.uuidString + "/" + originalPath
  }
  public static func isTrashed(_ path: String) -> Bool { path.hasPrefix(trashPrefix) }
}

// The study records of the notebooks opened on this device, in the app's own container and never in the notebook:
// an answer changes only this file, so it does not autosave the notebook, is not in undo, is not synced with the
// notebook and is not seen by an older build. One small file per record, named by the record's key. Every call
// works on the records of one storage folder (`storage` is its id); two folders may hold a "Bio.notecraft" each.
// The records are the learner's progress of weeks and cannot be made again, so they are kept in backups; a missing
// or damaged file only means that its cards start again.
public actor StudyStore {
  private let root: URL
  private let manager = FileManager.default

  public init(root: URL) { self.root = root }

  private func file(_ key: UUID) -> URL {
    root.appendingPathComponent(key.uuidString + ".json")
  }

  public func save(_ record: StudyRecord) throws {
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    var options: Data.WritingOptions = [.atomic]
    #if os(iOS)
      options.insert(.completeFileProtection)
    #endif
    try JSONEncoder().encode(record).write(to: file(record.key), options: options)
  }

  // Every record of one storage folder, trashed ones included (their paths say so).
  public func allRecords(storage: String?) -> [StudyRecord] {
    guard let names = try? manager.contentsOfDirectory(atPath: root.path) else { return [] }
    return names.compactMap { name -> StudyRecord? in
      guard name.hasSuffix(".json"), let key = UUID(uuidString: String(name.dropLast(5))),
        let data = try? Data(contentsOf: file(key)),
        let record = try? JSONDecoder().decode(StudyRecord.self, from: data),
        record.storage == storage
      else { return nil }
      return record
    }
  }

  // The record of the document `notebookID` at `path` in `storage`. Found by the notebook id and the path in that
  // storage; otherwise by the notebook id where `isGone` says the record's document is no longer there (moved or
  // renamed outside the app, or its storage was removed). A path with another notebook id is another document.
  // Records in the trash are never taken over here: a restore moves them.
  public func resolve(
    notebookID: UUID, path: String, storage: String?, isGone: @Sendable (StudyRecord) -> Bool
  ) -> StudyRecord? {
    let all = allRecords(storage: storage)
    if let same = all.first(where: {
      $0.notebookID == notebookID && $0.path == path && $0.storage == storage
    }) {
      return same
    }
    return all.first { record in
      record.notebookID == notebookID && !StudyPath.isTrashed(record.path) && isGone(record)
    }
  }

  // Due cards by the path of the notebook in its storage folder, for the library's badges (only the records with due
  // cards, and never those in the trash). Done here, off the main actor.
  public func dueCounts(at now: Date, storage: String?) -> [String: Int] {
    var counts: [String: Int] = [:]
    for record in allRecords(storage: storage) where !StudyPath.isTrashed(record.path) {
      let due = record.dueCount(at: now)
      if due > 0 { counts[record.path] = due }
    }
    return counts
  }

  // A document or a folder was moved, renamed or restored: its records follow it. A copy does not come here: it
  // starts with records of its own.
  public func move(from source: String, to destination: String, storage: String?) {
    for var record in allRecords(storage: storage)
    where record.path == source || record.path.hasPrefix(source + "/") {
      record.path = destination + record.path.dropFirst(source.count)
      try? save(record)
    }
  }

  // A document or a folder was deleted for good. Its records go; `path` may be a trash path ("trash:<id>"), which
  // takes the records of everything in that trash item and nothing else.
  public func removeRecords(atPath path: String, storage: String?) {
    for record in allRecords(storage: storage)
    where record.path == path || record.path.hasPrefix(path + "/") {
      try? manager.removeItem(at: file(record.key))
    }
  }

  public func remove(_ key: UUID) {
    try? manager.removeItem(at: file(key))
  }
}
