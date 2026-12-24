import Foundation

// The study records of the notebooks opened on this device, in the app's own container and never in the
// notebook: an answer changes only this file, so it does not autosave the notebook, is not in undo, is not
// synced through iCloud with the notebook and is not seen by an older build. One small file per notebook, named
// by the record's key. The record is the learner's progress of weeks and cannot be made again from the notebook,
// so it is kept in backups like the rest of the app's data; a missing or damaged file means the cards start
// again, and nothing the notebook holds is lost.
// A document's place for the study records: its path inside the storage folder. Absolute paths change when the
// app is updated or restored (the container's path changes), so the folder itself is not part of a record.
public enum StudyPath {
  public static func relative(_ url: URL, root: URL?) -> String {
    let path = url.vaultPath
    guard let root else { return path }
    let base = root.vaultPath
    return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
  }
}

public actor StudyStore {
  private let root: URL
  private let manager = FileManager.default

  public init(root: URL) { self.root = root }

  private func file(_ key: UUID) -> URL {
    root.appendingPathComponent(key.uuidString + ".json")
  }

  // The record of the document at `path` in the storage folder. A record of the same notebook id at another
  // path is taken over only when that path is gone (the document was moved, renamed or copied away); a copy
  // that is still there keeps its own record, so two documents never write into one.
  public func resolve(
    notebookID: UUID, path: String, exists: @Sendable (String) -> Bool
  ) -> StudyRecord? {
    let all = allRecords()
    if let same = all.first(where: { $0.path == path }) { return same }
    return all.first { $0.notebookID == notebookID && !exists($0.path) }
  }

  public func save(_ record: StudyRecord) throws {
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    var options: Data.WritingOptions = [.atomic]
    #if os(iOS)
      options.insert(.completeFileProtection)
    #endif
    try JSONEncoder().encode(record).write(to: file(record.key), options: options)
  }

  // Every record kept on this device. The library reads them to count the due cards of all documents
  // without opening a single notebook.
  public func allRecords() -> [StudyRecord] {
    guard let names = try? manager.contentsOfDirectory(atPath: root.path) else { return [] }
    return names.compactMap { name -> StudyRecord? in
      guard name.hasSuffix(".json"), let key = UUID(uuidString: String(name.dropLast(5))),
        let data = try? Data(contentsOf: file(key))
      else { return nil }
      return try? JSONDecoder().decode(StudyRecord.self, from: data)
    }
  }

  // Due cards by the path of the notebook in its storage folder, for the library's badges. Only the
  // records that have due cards are returned. Done here, off the main actor.
  public func dueCounts(at now: Date) -> [String: Int] {
    var counts: [String: Int] = [:]
    for record in allRecords() {
      let due = record.dueCount(at: now)
      if due > 0 { counts[record.path] = due }
    }
    return counts
  }

  public func remove(_ key: UUID) {
    try? manager.removeItem(at: file(key))
  }

  // A document that was deleted for good: its record goes too. A document in the trash keeps its record.
  public func removeRecords(atPath path: String) {
    for record in allRecords() where record.path == path || record.path.hasPrefix(path + "/") {
      remove(record.key)
    }
  }

  // A document or a folder was moved or renamed inside the storage folder: its records follow it, so the badge is
  // right at once. A copy does not come here: it starts with records of its own.
  public func move(from source: String, to destination: String) {
    for var record in allRecords()
    where record.path == source || record.path.hasPrefix(source + "/") {
      record.path = destination + record.path.dropFirst(source.count)
      try? save(record)
    }
  }
}
