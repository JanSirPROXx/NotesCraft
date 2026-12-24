import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

@MainActor @Suite struct QuickNoteTests {
  private func vault(open: Bool = true) async throws -> (VaultController, URL) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
    let vault = VaultController(preferences: preferences)
    if open {
      vault.root = root
      vault.folder = root
    }
    return (vault, root)
  }

  @Test func aQuickNoteIsMadeOnTheLastPaperAndOpens() async throws {
    let (vault, root) = try await vault()
    defer { try? FileManager.default.removeItem(at: root) }
    let day = Date(timeIntervalSinceReferenceDate: 0)
    await vault.quickNote(on: day, paper: Paper(pattern: .dotted))
    await vault.quickNote(on: day, paper: Paper(pattern: .dotted))
    #expect(vault.sessions.count == 2, "the second does not replace the first")
    let session = try #require(vault.active)
    #expect(session.document.package.notebook.title == QuickNote.title(on: day))
    #expect(session.document.package.notebook.pages.first?.paper.pattern == .dotted)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".notecraft") }.count == 2)
  }

  @Test func theLastPaperIsRemembered() throws {
    let preferences = try #require(UserDefaults(suiteName: UUID().uuidString))
    #expect(QuickNote.paper(in: preferences).pattern == .ruled)
    var paper = Paper(pattern: .dotted)
    paper.landscape = true
    QuickNote.remember(paper, in: preferences)
    #expect(QuickNote.paper(in: preferences) == paper)
  }

  @Test func aShortcutWaitsForTheFolderAndTheLockButNotForLong() async throws {
    let (vault, root) = try await vault(open: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let request = QuickNoteRequest()
    let start = Date()
    await request.answer(in: vault, locked: false, at: start)
    #expect(vault.sessions.isEmpty, "nobody asked")
    request.ask(at: start)
    await request.answer(in: vault, locked: false, at: start)
    #expect(vault.sessions.isEmpty && request.asked != nil, "the folder is not open yet")
    vault.root = root
    vault.folder = root
    await request.answer(in: vault, locked: true, at: start)
    #expect(vault.sessions.isEmpty && request.asked != nil, "locked")
    await request.answer(in: vault, locked: false, at: start + 5)
    #expect(vault.sessions.count == 1 && request.asked == nil)
    await request.answer(in: vault, locked: false, at: start + 6)
    #expect(vault.sessions.count == 1, "once")
    request.ask(at: start)
    await request.answer(in: vault, locked: false, at: start + 61)
    #expect(vault.sessions.count == 1 && request.asked == nil, "too late")
  }
}
