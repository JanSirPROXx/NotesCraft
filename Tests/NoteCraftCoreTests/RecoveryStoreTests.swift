import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraftCore

private func temporaryRoot() throws -> URL {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  return root
}

private func info(_ path: String, title: String = "Lecture", date: Date = Date(timeIntervalSince1970: 1_000)) -> RecoveryInfo {
  RecoveryInfo(originalPath: path, storageID: nil, title: title, date: date, kind: "notebook")
}

@Test func aWrittenCopyIsListedWithItsInfoAndContent() async throws {
  let root = try temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = RecoveryStore(root: root)
  let key = RecoveryStore.key(forPath: "/Storage/Lecture.notecraft")
  try await store.write(key: key, info: info("/Storage/Lecture.notecraft")) { url in
    try Data("hello".utf8).write(to: url)
  }
  let copies = await store.list()
  #expect(copies.count == 1)
  let copy = try #require(copies.first)
  #expect(copy.id == key)
  #expect(copy.info?.title == "Lecture")
  #expect(copy.info?.originalPath == "/Storage/Lecture.notecraft")
  #expect(try Data(contentsOf: copy.content) == Data("hello".utf8))
}

@Test func aNewerCopyReplacesTheOlderOne() async throws {
  let root = try temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = RecoveryStore(root: root)
  let key = RecoveryStore.key(forPath: "/a.notecraft")
  try await store.write(key: key, info: info("/a.notecraft", date: .init(timeIntervalSince1970: 1))) { try Data("old".utf8).write(to: $0) }
  try await store.write(key: key, info: info("/a.notecraft", date: .init(timeIntervalSince1970: 2))) { try Data("new".utf8).write(to: $0) }
  let copies = await store.list()
  #expect(copies.count == 1)
  #expect(try Data(contentsOf: try #require(copies.first).content) == Data("new".utf8))
}

@Test func aFailingWriteKeepsThePreviousCopy() async throws {
  let root = try temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = RecoveryStore(root: root)
  let key = RecoveryStore.key(forPath: "/a.notecraft")
  try await store.write(key: key, info: info("/a.notecraft")) { try Data("kept".utf8).write(to: $0) }
  struct Broken: Error {}
  await #expect(throws: Broken.self) {
    try await store.write(key: key, info: info("/a.notecraft")) { _ in throw Broken() }
  }
  let copy = try #require(await store.list().first)
  #expect(try Data(contentsOf: copy.content) == Data("kept".utf8))
}

@Test func removeDropsTheCopyAndAMissingCopyIsNoError() async throws {
  let root = try temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = RecoveryStore(root: root)
  let key = RecoveryStore.key(forPath: "/a.notecraft")
  try await store.write(key: key, info: info("/a.notecraft")) { try Data("x".utf8).write(to: $0) }
  try await store.remove(key: key)
  #expect(await store.list().isEmpty)
  try await store.remove(key: key)
}

@Test func aDamagedInfoFileStillOffersTheWriting() async throws {
  let root = try temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = RecoveryStore(root: root)
  let key = RecoveryStore.key(forPath: "/a.notecraft")
  try await store.write(key: key, info: info("/a.notecraft")) { try Data("writing".utf8).write(to: $0) }
  try Data("{ not json".utf8).write(to: root.appendingPathComponent(key).appendingPathComponent("info.json"))
  let copy = try #require(await store.list().first)
  #expect(copy.info == nil)
  #expect(try Data(contentsOf: copy.content) == Data("writing".utf8))
}

@Test func restoreWritesANewFileAndNeverOverwrites() async throws {
  let root = try temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = RecoveryStore(root: root.appendingPathComponent("store"))
  let key = RecoveryStore.key(forPath: "/a.notecraft")
  try await store.write(key: key, info: info("/a.notecraft")) { try Data("recovered".utf8).write(to: $0) }
  let copy = try #require(await store.list().first)
  let original = root.appendingPathComponent("Lecture.txt")
  try Data("original".utf8).write(to: original)
  await #expect(throws: RecoveryError.self) { try await store.restore(copy, to: original) }
  #expect(try Data(contentsOf: original) == Data("original".utf8))
  let fresh = root.appendingPathComponent("Lecture 2.txt")
  try await store.restore(copy, to: fresh)
  #expect(try Data(contentsOf: fresh) == Data("recovered".utf8))
}

@Test func theStoreRefusesANewCopyAtItsBoundAndKeepsTheOldOnes() async throws {
  let root = try temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = RecoveryStore(root: root)
  for index in 0..<RecoveryStore.maximumCopies {
    try await store.write(key: RecoveryStore.key(forPath: "/\(index)"), info: info("/\(index)")) { try Data("x".utf8).write(to: $0) }
  }
  await #expect(throws: RecoveryError.self) {
    try await store.write(key: RecoveryStore.key(forPath: "/extra"), info: info("/extra")) { try Data("x".utf8).write(to: $0) }
  }
  #expect(await store.list().count == RecoveryStore.maximumCopies)
  // Replacing a copy that exists is not a new one, so it is still allowed at the bound.
  try await store.write(key: RecoveryStore.key(forPath: "/0"), info: info("/0")) { try Data("y".utf8).write(to: $0) }
}

@Test func keysAreStableAndContainNoPathCharacters() {
  let key = RecoveryStore.key(forPath: "/Storage/Notes/a b.notecraft")
  #expect(key == RecoveryStore.key(forPath: "/Storage/Notes/a b.notecraft"))
  #expect(key.count == 64)
  #expect(!key.contains("/"))
}

@Test func aFailedFirstWriteLeavesNoFolderBehind() async throws {
  let root = try temporaryRoot()
  defer { try? FileManager.default.removeItem(at: root) }
  let store = RecoveryStore(root: root)
  let key = RecoveryStore.key(forPath: "/a.notecraft")
  struct Broken: Error {}
  await #expect(throws: Broken.self) {
    try await store.write(key: key, info: info("/a.notecraft")) { _ in throw Broken() }
  }
  #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(key).path))
  #expect(await store.list().isEmpty)
}
