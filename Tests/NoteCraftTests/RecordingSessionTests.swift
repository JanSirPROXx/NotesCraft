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
