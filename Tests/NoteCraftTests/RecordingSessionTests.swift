import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// The recording of a notebook as the session sees it: it survives a rename of the notebook, and a
// notebook that is gone gets its recording kept in the journal, not a folder created in its place.
@MainActor
private func makeController(_ journal: URL, package: @escaping @MainActor () -> URL?) -> RecordingController {
  let controller = RecordingController(journalDirectory: journal, registry: RecordingRegistry(), makeSource: { SyntheticSource() })
  controller.currentPackage = package
  return controller
}

private func scratch() throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    "recording-session-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  return url
}

@Suite(.serialized) @MainActor struct RecordingSessionTests {
  @Test func renamingTheNotebookWhileRecordingStillFilesTheAudioThere() async throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let before = root.appendingPathComponent("Before.notescraft", isDirectory: true)
    let after = root.appendingPathComponent("After.notescraft", isDirectory: true)
    try FileManager.default.createDirectory(at: before, withIntermediateDirectories: true)
    var current = before
    let controller = makeController(root.appendingPathComponent("journal")) { current }
    var finished: Recording?
    controller.onFinished = { finished = $0 }

    await controller.start(notebookID: UUID(), package: before, title: "Rename test")
    #expect(controller.state == .recording, "failure: \(String(describing: controller.failure))")
    try await Task.sleep(for: .milliseconds(300))

    // The notebook is renamed while it records: the session knows its new place.
    try FileManager.default.moveItem(at: before, to: after)
    current = after
    try await Task.sleep(for: .milliseconds(300))
    await controller.stop()

    #expect(finished != nil)
    if let finished {
      #expect(RecordingFiles.exists(finished.fileName, in: after))
    }
    #expect(!FileManager.default.fileExists(atPath: before.path), "no folder is created at the old place")
    #expect(controller.state == .idle)
  }

  @Test func aNotebookThatIsGoneKeepsTheRecordingInTheJournal() async throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let journal = root.appendingPathComponent("journal", isDirectory: true)
    let gone = root.appendingPathComponent("Gone.notescraft", isDirectory: true)
    try FileManager.default.createDirectory(at: gone, withIntermediateDirectories: true)
    let controller = makeController(journal) { gone }
    var finished: Recording?
    controller.onFinished = { finished = $0 }

    await controller.start(notebookID: UUID(), package: gone, title: "Gone test")
    try await Task.sleep(for: .milliseconds(200))
    try FileManager.default.removeItem(at: gone)
    await controller.stop()

    #expect(finished == nil)
    #expect(controller.failure == .couldNotSave)
    #expect(!FileManager.default.fileExists(atPath: gone.path), "no folder is created in its place")
    #expect(RecordingJournal.pending(in: journal).count == 1, "the recording waits in the journal")
  }

  // The app ends after the recording is in the open notebook and before the notebook is saved.
  @Test func aRecordingIsOfferedAgainWithItsMarksUntilTheNotebookIsSaved() async throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let journal = root.appendingPathComponent("journal", isDirectory: true)
    let package = root.appendingPathComponent("Lecture.notescraft", isDirectory: true)
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    var notebook = Notebook(title: "Lecture")
    let controller = makeController(journal) { package }
    controller.onFinished = { notebook.recordings = [$0] }
    await controller.start(notebookID: notebook.id, package: package, title: "Physics")
    let stroke = UUID()
    controller.noteStrokes([stroke])
    try await Task.sleep(for: .milliseconds(200))
    await controller.stop()
    let finished = try #require(notebook.recordings?.first)
    #expect(controller.awaitingSave == [finished.id])
    #expect(controller.leftovers(for: notebook).isEmpty, "the open notebook lists it")
    #expect(RecordingJournal.pending(in: journal).count == 1)

    // Started again: the file of the notebook does not list it.
    let next = makeController(journal) { package }
    var onDisk = notebook
    onDisk.recordings = nil
    let left = try #require(next.leftovers(for: onDisk).first)
    let kept = try #require(await next.keep(left, in: package))
    #expect(kept.id == finished.id && kept.title == "Physics")
    #expect(kept.marks.map(\.stroke) == [stroke])
    #expect(RecordingFiles.exists(kept.fileName, in: package))
    #expect(RecordingJournal.pending(in: journal).count == 1, "not saved yet")

    // Saved, and the journal is done with; a save that began before the recording was listed changes nothing.
    next.saved([])
    #expect(RecordingJournal.pending(in: journal).count == 1)
    onDisk.recordings = [kept]
    next.listed([kept])
    next.saved(next.awaitingSave)
    #expect(RecordingJournal.pending(in: journal).isEmpty && next.awaitingSave.isEmpty)
    #expect(RecordingFiles.exists(kept.fileName, in: package))
  }

  @Test func aJournalOfASavedRecordingIsNotOfferedAndDeletingOneTakesTheSoundToo() async throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let journal = root.appendingPathComponent("journal", isDirectory: true)
    let package = root.appendingPathComponent("Lecture.notescraft", isDirectory: true)
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    var notebook = Notebook(title: "Lecture")
    let controller = makeController(journal) { package }
    controller.onFinished = { notebook.recordings = [$0] }
    await controller.start(notebookID: notebook.id, package: package, title: "Physics")
    try await Task.sleep(for: .milliseconds(200))
    await controller.stop()
    let finished = try #require(notebook.recordings?.first)

    var unsaved = notebook
    unsaved.recordings = nil
    let next = makeController(journal) { package }
    let left = try #require(next.leftovers(for: unsaved).first)
    #expect(next.leftovers(for: notebook).isEmpty)
    #expect(RecordingJournal.pending(in: journal).isEmpty)
    next.discard(left, in: package)
    #expect(!RecordingFiles.exists(finished.fileName, in: package))
  }

  // The sound of a PDF is in the package beside it, which a PDF that was never written on does not have yet.
  @Test func aRecordingOverAPDFIsKeptBesideItAndFollowsADuplicate() async throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = root.appendingPathComponent("Storage", isDirectory: true)
    try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
    var page = Page(paper: Paper(pattern: .blank))
    page.texts = [TextBox(origin: Point(40, 100), text: "Slides of the lecture")]
    let file = storage.appendingPathComponent("Slides.pdf")
    let slides = try PageRenderer.export(NotebookPackage(notebook: Notebook(title: "Slides", pages: [page])))
    try slides.write(to: file)
    let vault = VaultController(preferences: try #require(UserDefaults(suiteName: UUID().uuidString)))
    await vault.choose(storage)
    await vault.open(try #require(vault.entries.first))
    let session = try #require(vault.active)
    let package = try #require(session.packageURL)
    #expect(!FileManager.default.fileExists(atPath: package.path))

    let controller = makeController(root.appendingPathComponent("journal")) { session.packageURL }
    controller.preparePackage = session.recorder.preparePackage
    controller.onFinished = { recording in
      session.document.package.notebook.recordings = [recording]
      session.document.package.notebook.revision += 1
      vault.changed(session)
    }
    await controller.start(notebookID: session.document.package.notebook.id, package: package, title: "Lecture")
    #expect(controller.state == .recording, "failure: \(String(describing: controller.failure))")
    #expect(FileManager.default.fileExists(atPath: package.path), "made before the sound needs it")
    #expect(try Data(contentsOf: file) == slides, "the PDF itself is left alone")
    try await Task.sleep(for: .milliseconds(300))
    await controller.stop()
    let recording = try #require(session.document.package.notebook.recordings?.first)
    #expect(RecordingFiles.exists(recording.fileName, in: package))
    await vault.save(session)
    #expect(session.lastFailure == nil && !session.dirty)
    #expect(RecordingFiles.exists(recording.fileName, in: package), "a save leaves the sound alone")

    let id = session.document.package.notebook.id
    await vault.closeTab(session.id)
    await vault.duplicate(try #require(vault.entries.first))
    for entry in vault.entries {
      await vault.open(entry)
      let opened = try #require(vault.active)
      #expect(opened.document.package.notebook.id == id)
      #expect(opened.document.package.notebook.recordings?.first?.title == "Lecture")
      #expect(RecordingFiles.exists(recording.fileName, in: try #require(opened.packageURL)))
    }
    #expect(vault.entries.count == 2)
  }

  // A notebook moved to the trash while it records: the recording ends and its journal is kept.
  @Test func movingTheNotebookToTheTrashEndsTheRecordingAndKeepsItsJournal() async throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let journal = root.appendingPathComponent("journal", isDirectory: true)
    let notebook = root.appendingPathComponent("Trashed.notescraft", isDirectory: true)
    try FileManager.default.createDirectory(at: notebook, withIntermediateDirectories: true)
    let controller = makeController(journal) { notebook }
    await controller.start(notebookID: UUID(), package: notebook, title: "Trash test")
    #expect(controller.state == .recording)
    try await Task.sleep(for: .milliseconds(200))

    await controller.suspendKeepingJournal()

    #expect(controller.state == .idle)
    #expect(controller.isActive == false)
    #expect(RecordingJournal.pending(in: journal).count == 1)
  }
}
