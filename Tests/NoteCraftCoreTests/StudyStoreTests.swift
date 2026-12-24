import Foundation
import Testing

@testable import NoteCraftCore

private func scratch() -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent("study-store-\(UUID().uuidString)", isDirectory: true)
}

@Suite("Study store")
struct StudyStoreTests {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let nothingGone: @Sendable (StudyRecord) -> Bool = { _ in false }

  @Test("Records survive a save and a load; due counts are by path and by storage")
  func roundTrip() async throws {
    let root = scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = StudyStore(root: root)
    let stroke = UUID()
    var record = StudyRecord(
      notebookID: UUID(), path: "Maths/Algebra.notecraft", title: "Algebra", storage: "S1")
    record.strips = [stroke, UUID()]
    try await store.save(record)

    #expect(
      await store.resolve(
        notebookID: record.notebookID, path: record.path, storage: "S1", isGone: nothingGone) == record)
    #expect(await store.dueCounts(at: now, storage: "S1") == ["Maths/Algebra.notecraft": 2])
    #expect(await store.dueCounts(at: now, storage: "S2").isEmpty)

    record.answer(.easy, card: stroke, at: now)
    try await store.save(record)
    #expect(await store.dueCounts(at: now, storage: "S1") == ["Maths/Algebra.notecraft": 1])
    #expect(
      await store.dueCounts(at: now.addingTimeInterval(7 * 86_400), storage: "S1")
        == ["Maths/Algebra.notecraft": 2])

    await store.remove(record.key)
    #expect(await store.allRecords(storage: "S1").isEmpty)
  }

  @Test("A damaged file reads as no record, so its cards start again")
  func damaged() async throws {
    let root = scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let id = UUID()
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: root.appendingPathComponent(id.uuidString + ".json"))
    let store = StudyStore(root: root)
    #expect(await store.allRecords(storage: nil).isEmpty)
    #expect(await store.dueCounts(at: now, storage: nil).isEmpty)
  }

  @Test("Same notebook id and path in two storages are two documents")
  func twoStorages() async throws {
    let root = scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = StudyStore(root: root)
    let id = UUID()
    try await store.save(StudyRecord(notebookID: id, path: "Bio.notecraft", title: "Bio", storage: "A"))
    // Storage B has a "Bio" of the same id (a copy): it finds nothing in B and takes nothing from A.
    #expect(
      await store.resolve(notebookID: id, path: "Bio.notecraft", storage: "B", isGone: nothingGone) == nil)
  }

  @Test("A record of a document that is gone is taken over by the notebook id, another document never")
  func adoption() async throws {
    let root = scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = StudyStore(root: root)
    let id = UUID()
    let original = StudyRecord(notebookID: id, path: "A.notecraft", title: "A", storage: "S")
    try await store.save(original)
    // Another path with another id: never.
    #expect(
      await store.resolve(notebookID: UUID(), path: "A.notecraft", storage: "S", isGone: { _ in true }) == nil)
    // Moved outside the app: its old path is gone, so the id takes the record over.
    let moved = await store.resolve(notebookID: id, path: "Moved.notecraft", storage: "S", isGone: { $0.path == "A.notecraft" })
    #expect(moved?.key == original.key)
  }

  @Test("Moves and trash keep records in their storage; permanent delete removes one trash item only")
  func trashPaths() async throws {
    let root = scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let store = StudyStore(root: root)
    let trashed = UUID()
    let kept = StudyRecord(notebookID: UUID(), path: "Bio.notecraft", title: "Bio", storage: "S")
    let other = StudyRecord(notebookID: UUID(), path: "Bio.notecraft", title: "Bio", storage: "T")
    try await store.save(kept)
    try await store.save(other)

    await store.move(
      from: "Bio.notecraft", to: StudyPath.trashed(trashed, originalPath: "Bio.notecraft"), storage: "S")
    #expect(await store.dueCounts(at: now, storage: "S").isEmpty)
    #expect(await store.allRecords(storage: "S").first?.path == StudyPath.trashed(trashed, originalPath: "Bio.notecraft"))
    // A new document "Bio" in S has its own record now.
    let fresh = StudyRecord(notebookID: UUID(), path: "Bio.notecraft", title: "Bio", storage: "S")
    try await store.save(fresh)
    await store.removeRecords(atPath: StudyPath.trashPrefix + UUID().uuidString, storage: "S")
    #expect(await store.allRecords(storage: "S").count == 2)
    // Emptying the trash item of the old "Bio" leaves the new one and the other storage alone.
    await store.removeRecords(atPath: StudyPath.trashPrefix + trashed.uuidString, storage: "S")
    let left = await store.allRecords(storage: "S")
    #expect(left.map(\.key) == [fresh.key])
    #expect(await store.allRecords(storage: "T").map(\.key) == [other.key])
  }

  @Test("Two trashed documents of the same name have separate trash paths")
  func trashPathsDiffer() {
    let a = StudyPath.trashed(UUID(), originalPath: "Bio.notecraft")
    let b = StudyPath.trashed(UUID(), originalPath: "Bio.notecraft")
    #expect(a != b)
    #expect(StudyPath.isTrashed(a))
    #expect(!StudyPath.isTrashed("Bio.notecraft"))
  }
}
