import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

@Suite struct SignatureStoreTests {
  private func temporaryStore() -> SignatureStore {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "signature-tests-\(UUID().uuidString)", isDirectory: true)
    return SignatureStore(url: folder.appendingPathComponent("Signature.json"))
  }

  @Test func aSavedSignatureIsLoadedAgainAndReplacedAndDeleted() throws {
    let store = temporaryStore()
    #expect(store.load() == nil)
    let first = try #require(
      SignatureInk.normalized([Stroke(samples: [Sample(point: Point(0, 0)), Sample(point: Point(90, 30))])]))
    try store.save(first)
    #expect(store.load() == first)
    let second = try #require(
      SignatureInk.normalized([Stroke(samples: [Sample(point: Point(0, 0)), Sample(point: Point(10, 90))])]))
    try store.save(second)
    #expect(store.load() == second)
    try store.delete()
    #expect(store.load() == nil)
    try store.delete()
  }
}
