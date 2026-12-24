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

    #expect(await store.record(record.notebookID) == record)
    #expect(await store.dueCounts(at: now) == ["Maths/Algebra.notecraft": 2])

    record.answer(.easy, card: stroke, at: now)
    try await store.save(record)
    #expect(await store.dueCounts(at: now) == ["Maths/Algebra.notecraft": 1])
    #expect(await store.dueCounts(at: now.addingTimeInterval(7 * 86_400)) == ["Maths/Algebra.notecraft": 2])

    await store.remove(record.notebookID)
    #expect(await store.record(record.notebookID) == nil)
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
    #expect(await store.record(id) == nil)
    #expect(await store.dueCounts(at: Date()).isEmpty)
  }
}
