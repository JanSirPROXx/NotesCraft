import Foundation

// The study records of the notebooks opened on this device, in the app's own container and never in the
// notebook: an answer changes only this file, so it does not autosave the notebook, is not in undo, is not
// synced through iCloud with the notebook and is not seen by an older build. One small file per notebook, named
// by the notebook's id. Missing or damaged files only mean that the cards start again, so nothing is lost
// that the notebook holds. Excluded from backups for the same reason.
public actor StudyStore {
  private let root: URL
  private let manager = FileManager.default

  public init(root: URL) { self.root = root }

  private func file(_ notebookID: UUID) -> URL {
    root.appendingPathComponent(notebookID.uuidString + ".json")
  }

  public func record(_ notebookID: UUID) -> StudyRecord? {
    guard let data = try? Data(contentsOf: file(notebookID)) else { return nil }
    return try? JSONDecoder().decode(StudyRecord.self, from: data)
  }

  public func save(_ record: StudyRecord) throws {
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    var top = root
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? top.setResourceValues(values)
    var options: Data.WritingOptions = [.atomic]
    #if os(iOS)
      options.insert(.completeFileProtection)
    #endif
    try JSONEncoder().encode(record).write(to: file(record.notebookID), options: options)
  }

  // Every record kept on this device. The library reads them to count the due cards of all documents
  // without opening a single notebook.
  public func allRecords() -> [StudyRecord] {
    guard let names = try? manager.contentsOfDirectory(atPath: root.path) else { return [] }
    return names.compactMap { name -> StudyRecord? in
      guard name.hasSuffix(".json"), let id = UUID(uuidString: String(name.dropLast(5))) else { return nil }
      return record(id)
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

  public func remove(_ notebookID: UUID) {
    try? manager.removeItem(at: file(notebookID))
  }
}
