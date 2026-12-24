import Foundation
import Testing

@testable import NoteCraftCore

@Suite("Study store")
struct StudyStoreTests {
  @Test("Records survive a save and a load, and due counts are by path")
  func roundTrip() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("study-store-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = StudyStore(root: root)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let stroke = UUID()
    var record = StudyRecord(notebookID: UUID(), path: "Maths/Algebra.notecraft", title: "Algebra")
    record.strips = [stroke, UUID()]
    try await store.save(record)

    #expect(await store.resolve(notebookID: record.notebookID, path: record.path, exists: { _ in true }) == record)
    #expect(await store.dueCounts(at: now) == ["Maths/Algebra.notecraft": 2])

    record.answer(.easy, card: stroke, at: now)
    try await store.save(record)
    #expect(await store.dueCounts(at: now) == ["Maths/Algebra.notecraft": 1])
    #expect(await store.dueCounts(at: now.addingTimeInterval(7 * 86_400)) == ["Maths/Algebra.notecraft": 2])

    await store.remove(record.key)
    #expect(await store.allRecords().isEmpty)
    #expect(await store.allRecords().isEmpty)
  }

  @Test("A damaged file reads as no record, so the cards start again")
  func damaged() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("study-store-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let id = UUID()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: root.appendingPathComponent(id.uuidString + ".json"))
    let store = StudyStore(root: root)
    #expect(await store.allRecords().isEmpty)
    #expect(await store.dueCounts(at: Date()).isEmpty)
  }

  @Test("Two documents with one notebook id (a copy in Files) keep records of their own")
  func sameIDDifferentPaths() async throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("study-store-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = StudyStore(root: root)
    let id = UUID()
    let original = StudyRecord(notebookID: id, path: "A.notecraft", title: "A")
    try await store.save(original)
    let everything: @Sendable (String) -> Bool = { _ in true }
    // The copy still has its own path, so it must not take the original's record.
    #expect(await store.resolve(notebookID: id, path: "Copy.notecraft", exists: everything) == nil)
    // Once the original is gone (moved), the record follows the document to its new path.
    let gone: @Sendable (String) -> Bool = { $0 != "A.notecraft" }
    let moved = await store.resolve(notebookID: id, path: "Moved.notecraft", exists: gone)
    #expect(moved?.key == original.key)
  }
}
