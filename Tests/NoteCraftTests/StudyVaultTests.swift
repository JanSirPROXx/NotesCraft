import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// The study records against a real storage folder: a notebook on disk, read the way the app reads it.
@Suite @MainActor struct StudyVaultTests {
  private func temporaryFolder() -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("study-vault-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  // One page with one strip of tape: one card.
  private func notebook() -> Notebook {
    var page = Page()
    page.strokes = [
      Stroke.tape(
        along: [Point(80, 260), Point(480, 260)], color: .yellow, width: 40, pattern: .stripes,
        straight: true)!
    ]
    return Notebook(title: "Maths", pages: [page])
  }

  // Waits until the answers have been written (they are saved in the background).
  private func waitForRecord(_ store: StudyStore, _ check: @Sendable ([StudyRecord]) -> Bool) async {
    for _ in 0..<200 {
      if check(await store.allRecords()) { return }
      try? await Task.sleep(nanoseconds: 10_000_000)
    }
  }

  // Studies the document at `url` (relative to `root`) as the app does, and gives its first card a "Good".
  private func studyAndAnswer(_ url: URL, root: URL, store: StudyStore) async throws -> UUID {
    let package = try await PackageStore().read(from: url)
    let source = StudySource(
      notebook: package.notebook, assets: package.assets,
      path: StudyPath.relative(url, root: root), exists: StudySource.inFolder(root))
    let session = await StudySession.make(source, cramming: false, store: store)
    let card = try #require(session.current)
    session.reveal()
    session.answer(.good)
    await waitForRecord(store) { $0.contains { !$0.states.isEmpty } }
    return card.strokeID
  }

  @Test("A path is kept relative to the storage folder")
  func relativePath() {
    let root = temporaryFolder()
    let inside = root.appendingPathComponent("Maths/Algebra.notecraft")
    #expect(StudyPath.relative(inside, root: root) == "Maths/Algebra.notecraft")
    #expect(StudyPath.relative(inside, root: nil) == inside.vaultPath)
  }

  @Test("A copy of a notebook (same id, another file) starts with cards of its own")
  func copyKeepsItsOwnProgress() async throws {
    let root = temporaryFolder()
    let storeFolder = temporaryFolder()
    let store = StudyStore(root: storeFolder)
    let original = root.appendingPathComponent("A.notecraft")
    try await PackageStore().save(NotebookPackage(notebook: notebook()), to: original)
    let stroke = try await studyAndAnswer(original, root: root, store: store)

    let copy = root.appendingPathComponent("B.notecraft")
    try FileManager.default.copyItem(at: original, to: copy)
    // Opening the copy: its own record, nothing answered there, its card is due.
    let package = try await PackageStore().read(from: copy)
    let source = StudySource(
      notebook: package.notebook, assets: package.assets,
      path: StudyPath.relative(copy, root: root), exists: StudySource.inFolder(root))
    _ = await StudySession.make(source, cramming: false, store: store)

    let records = await store.allRecords()
    #expect(records.count == 2)
    let originalRecord = try #require(records.first { $0.path == "A.notecraft" })
    let copyRecord = try #require(records.first { $0.path == "B.notecraft" })
    #expect(originalRecord.state(of: stroke)?.interval == 1)
    #expect(copyRecord.states.isEmpty)
    #expect(copyRecord.key != originalRecord.key)
  }

  @Test("A document that is moved keeps its progress, both when the app moves it and when it was moved outside")
  func movedDocumentKeepsProgress() async throws {
    let root = temporaryFolder()
    let store = StudyStore(root: temporaryFolder())
    let original = root.appendingPathComponent("A.notecraft")
    try await PackageStore().save(NotebookPackage(notebook: notebook()), to: original)
    let stroke = try await studyAndAnswer(original, root: root, store: store)

    // Moved by the app: the record follows at once.
    let moved = root.appendingPathComponent("Moved.notecraft")
    try FileManager.default.moveItem(at: original, to: moved)
    await store.move(from: "A.notecraft", to: "Moved.notecraft")
    // The card was answered and is not due, so there is no badge; the record is at the new path already.
    #expect(await store.allRecords().first?.path == "Moved.notecraft")
    #expect(await store.allRecords().first?.state(of: stroke)?.interval == 1)

    // Moved outside the app (Files): the record is taken over by the notebook id, since its old path is gone.
    let elsewhere = root.appendingPathComponent("Elsewhere.notecraft")
    try FileManager.default.moveItem(at: moved, to: elsewhere)
    let package = try await PackageStore().read(from: elsewhere)
    let found = await store.resolve(
      notebookID: package.notebook.id, path: "Elsewhere.notecraft",
      exists: StudySource.inFolder(root))
    #expect(found?.state(of: stroke)?.interval == 1)
  }
}
