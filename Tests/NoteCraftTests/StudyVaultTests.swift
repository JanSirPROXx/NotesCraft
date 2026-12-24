import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// The study records against real storage folders: notebooks on disk, read the way the app reads them, trashed,
// restored and deleted with the Core trash.
@Suite @MainActor struct StudyVaultTests {
  private func folder() -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("study-vault-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  // One page with one strip of tape: one card.
  private func notebook(id: UUID = UUID(), title: String = "Bio") -> Notebook {
    var page = Page()
    page.strokes = [
      Stroke.tape(
        along: [Point(80, 260), Point(480, 260)], color: .yellow, width: 40, pattern: .stripes,
        straight: true)!
    ]
    var notebook = Notebook(title: title, pages: [page])
    notebook.id = id
    return notebook
  }

  private func write(_ notebook: Notebook, to url: URL) async throws {
    try await PackageStore().save(NotebookPackage(notebook: notebook), to: url)
  }

  // The source of the document at `url` as the app builds it: its path in `root`, its storage `storage`.
  private func source(_ url: URL, root: URL, storage: String, storages: Set<String>) async throws -> StudySource {
    let package = try await PackageStore().read(from: url)
    return StudySource(
      notebook: package.notebook, assets: package.assets,
      path: StudyPath.relative(url, root: root), storage: storage,
      isGone: StudySource.gone(root: root, storage: storage, storages: storages))
  }

  // Studies the document and gives its first card a "Good"; returns the card's strip.
  private func studyAndAnswer(
    _ url: URL, root: URL, storage: String, storages: Set<String>, store: StudyStore
  ) async throws -> UUID {
    let session = await StudySession.make(
      try await source(url, root: root, storage: storage, storages: storages), cramming: false, store: store)
    let card = try #require(session.current)
    session.reveal()
    session.answer(.good)
    await waitForAnswer(store, storage: storage)
    return card.strokeID
  }

  private func waitForAnswer(_ store: StudyStore, storage: String) async {
    for _ in 0..<300 {
      if await store.allRecords(storage: storage).contains(where: { !$0.states.isEmpty }) { return }
      try? await Task.sleep(nanoseconds: 10_000_000)
    }
  }

  @Test("A path is kept relative to the storage folder")
  func relativePath() {
    let root = folder()
    let inside = root.appendingPathComponent("Maths/Algebra.notecraft")
    #expect(StudyPath.relative(inside, root: root) == "Maths/Algebra.notecraft")
  }

  // A: two storage folders each hold a "Bio.notecraft"; their progress stays apart.
  @Test("Two storage folders with a document of the same name keep their own records")
  func twoStorages() async throws {
    let a = folder()
    let b = folder()
    let store = StudyStore(root: folder())
    let id = UUID()
    try await write(notebook(id: id), to: a.appendingPathComponent("Bio.notecraft"))
    try await write(notebook(id: id), to: b.appendingPathComponent("Bio.notecraft"))
    let storages: Set<String> = ["A", "B"]

    let strip = try await studyAndAnswer(
      a.appendingPathComponent("Bio.notecraft"), root: a, storage: "A", storages: storages, store: store)

    // Opening the same-named document of B finds nothing of A's: its own record, nothing answered.
    let sessionB = await StudySession.make(
      try await source(b.appendingPathComponent("Bio.notecraft"), root: b, storage: "B", storages: storages),
      cramming: false, store: store)
    #expect(sessionB.current != nil)
    let records = await store.allRecords(storage: "A")
    #expect(records.count == 1)
    #expect(records.first?.state(of: strip)?.interval == 2)
    #expect(await store.allRecords(storage: "B").first?.states.isEmpty == true)
    #expect(await store.dueCounts(at: Date(), storage: "B")["Bio.notecraft"] == 1)
  }

  // B: trash, a new "Bio", restore under a free name: the restored document keeps its progress.
  @Test("A trashed document keeps its progress for a restore, also when a new one has its name")
  func trashAndRestore() async throws {
    let root = folder()
    let store = StudyStore(root: folder())
    let storages: Set<String> = ["S"]
    let url = root.appendingPathComponent("Bio.notecraft")
    let oldID = UUID()
    try await write(notebook(id: oldID), to: url)
    let strip = try await studyAndAnswer(url, root: root, storage: "S", storages: storages, store: store)

    // Trash it, as the app does: the records move to the trash path.
    let files = VaultFiles()
    let item = try await files.trash(url, in: root)
    await store.move(
      from: StudyPath.relative(url, root: root),
      to: StudyPath.trashed(item.id, originalPath: item.originalPath), storage: "S")

    // A new "Bio" with the same name: its own notebook, its own record, nothing of the old one.
    let newURL = root.appendingPathComponent("Bio.notecraft")
    try await write(notebook(id: UUID()), to: newURL)
    _ = await StudySession.make(
      try await source(newURL, root: root, storage: "S", storages: storages), cramming: false, store: store)
    #expect(await store.allRecords(storage: "S").contains { $0.path == "Bio.notecraft" && $0.states.isEmpty })

    // The restore needs the name free: the new one is renamed first (its record follows), then the old one comes back.
    let renamed = root.appendingPathComponent("Bio 2.notecraft")
    try FileManager.default.moveItem(at: newURL, to: renamed)
    await store.move(from: "Bio.notecraft", to: "Bio 2.notecraft", storage: "S")
    let restored = try await files.restore(item, in: root)
    await store.move(
      from: StudyPath.trashed(item.id, originalPath: item.originalPath),
      to: StudyPath.relative(restored, root: root), storage: "S")
    let back = await StudySession.make(
      try await source(restored, root: root, storage: "S", storages: storages), cramming: false, store: store)
    #expect(back.current == nil)  // the good answer is not due yet
    let records = await store.allRecords(storage: "S")
    let record = try #require(records.first { $0.path == "Bio.notecraft" })
    #expect(record.state(of: strip)?.interval == 2)
    #expect(record.notebookID == oldID)
    #expect(records.first { $0.path == "Bio 2.notecraft" }?.states.isEmpty == true)
  }

  // C: trash, a new "Bio", the trash is emptied: only the trashed document's records go.
  @Test("Emptying the trash removes the records of the trashed document, not those of a new one with its name")
  func emptyTrash() async throws {
    let root = folder()
    let store = StudyStore(root: folder())
    let storages: Set<String> = ["S"]
    let url = root.appendingPathComponent("Bio.notecraft")
    try await write(notebook(), to: url)
    _ = try await studyAndAnswer(url, root: root, storage: "S", storages: storages, store: store)

    let files = VaultFiles()
    let item = try await files.trash(url, in: root)
    await store.move(
      from: StudyPath.relative(url, root: root),
      to: StudyPath.trashed(item.id, originalPath: item.originalPath), storage: "S")

    let newURL = root.appendingPathComponent("Bio.notecraft")
    let newNotebook = notebook()
    try await write(newNotebook, to: newURL)
    _ = await StudySession.make(
      try await source(newURL, root: root, storage: "S", storages: storages), cramming: false, store: store)

    // Empty the trash: the trashed item's records go, the new "Bio" keeps its record.
    try await files.permanentlyDelete(item, in: root)
    await store.removeRecords(atPath: StudyPath.trashPrefix + item.id.uuidString, storage: "S")
    let left = await store.allRecords(storage: "S")
    #expect(left.count == 1)
    #expect(left.first?.path == "Bio.notecraft")
    #expect(left.first?.notebookID == newNotebook.id)
  }

  // The container's path changes (an update or a restored backup): the records are found by their relative paths.
  @Test("Records written under one storage path are found under another")
  func containerPathChanges() async throws {
    let first = folder()
    let second = folder()
    let store = StudyStore(root: folder())
    let id = UUID()
    try await write(notebook(id: id), to: first.appendingPathComponent("Bio.notecraft"))
    let strip = try await studyAndAnswer(
      first.appendingPathComponent("Bio.notecraft"), root: first, storage: "S", storages: ["S"], store: store)

    // The same storage, found in another container path: the same relative path and the same storage id.
    try await write(notebook(id: id), to: second.appendingPathComponent("Bio.notecraft"))
    let session = await StudySession.make(
      try await source(second.appendingPathComponent("Bio.notecraft"), root: second, storage: "S", storages: ["S"]),
      cramming: false, store: store)
    #expect(await store.allRecords(storage: "S").count == 1)
    #expect(await store.allRecords(storage: "S").first?.state(of: strip)?.interval == 2)
    _ = session
  }
}
