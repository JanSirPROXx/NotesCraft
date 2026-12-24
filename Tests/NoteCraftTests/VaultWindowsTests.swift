import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// Two windows of one app share the open documents: a document open in both is one VaultSession.
@MainActor @Test func aDocumentOpenInTwoWindowsIsOneSession() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let suite = try #require(UserDefaults(suiteName: UUID().uuidString))
  let shared = VaultShared()
  let first = VaultController(preferences: suite, shared: shared)
  let second = VaultController(preferences: suite, shared: shared)
  await first.choose(root)
  await first.create(title: "Shared", paper: Paper())
  let session = try #require(first.active)
  await second.choose(root)
  let entry = try #require(second.entries.first { $0.title == "Shared" })
  await second.open(entry)
  #expect(second.active === session)
  // Ink written in one window is in the document the other window shows.
  session.document.package.notebook.pages[0].texts = [TextBox(origin: Point(20, 30), text: "Once")]
  session.document.package.notebook.revision += 1
  first.changed(session)
  #expect(second.active?.document.package.notebook.pages[0].texts.first?.text == "Once")
  // Closing it in one window keeps it open in the other, and it is released with the last one.
  await first.closeTab(session.id)
  #expect(first.sessions.isEmpty)
  #expect(second.active === session)
  #expect(shared.isHeld(session))
  await second.closeTab(session.id)
  #expect(second.sessions.isEmpty)
  #expect(!shared.isHeld(session))
  #expect(!session.dirty)
}
