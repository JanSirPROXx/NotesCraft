import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// A recording made in a notebook goes through the same saves a person triggers: the autosave, the copy
// ("Save a copy") and the duplicate. The audio stays with the notebook, and no stroke is lost.
@Suite(.serialized) @MainActor struct RecordingDataPathTests {
  private func scratch() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      "recording-data-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  private func stroke(_ x: Double) -> Stroke {
    Stroke(samples: [Sample(point: Point(x, 10)), Sample(point: Point(x + 40, 60))])
  }

  @Test func recordingSurvivesAutosaveCopyAndDuplicate() async throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("Lecture.notescraft", isDirectory: true)
    let store = PackageStore()
    try await store.save(NotebookPackage(notebook: Notebook(title: "Lecture")), to: url, createOnly: true)

    let controller = RecordingController(
      journalDirectory: root.appendingPathComponent("journal"), registry: RecordingRegistry(),
      makeSource: { SyntheticSource() })
    controller.currentPackage = { url }
    var finished: Recording?
    controller.onFinished = { finished = $0 }

    // Writing and recording at once: each stroke is marked as it is written.
    var package = try await store.read(from: url)
    await controller.start(notebookID: package.notebook.id, package: url, title: "Lecture")
    #expect(controller.failure == nil)
    var written: [UUID] = []
    for index in 0..<3 {
      let s = stroke(Double(index) * 50)
      written.append(s.id)
      package.notebook.pages[0].strokes.append(s)
      controller.noteStrokes([s.id])
      try await Task.sleep(for: .milliseconds(250))
    }
    await controller.stop()
    let recording = try #require(finished)

    // The app puts the recording into the notebook it was made in, then autosaves with the revision check.
    let revision = try await store.read(from: url).notebook.revision
    package.notebook.recordings = [recording]
    package.notebook.revision = revision + 1
    try await store.save(package, to: url, expectedRevision: revision)

    // Reopened: the recording, its marks and its audio are there; every stroke is marked once.
    let reopened = try await store.read(from: url)
    let saved = try #require(reopened.notebook.recordings?.first)
    #expect(saved.id == recording.id)
    #expect(saved.duration > 0.5)
    #expect(Set(saved.marks.map(\.stroke)) == Set(written))
    #expect(reopened.notebook.pages[0].strokes.map(\.id) == written, "no stroke is lost")
    #expect(RecordingFiles.exists(saved.fileName, in: url))

    // A later autosave with a new stroke does not conflict and keeps the audio.
    var next = reopened
    let revisionNext = next.notebook.revision
    next.notebook.pages[0].strokes.append(stroke(200))
    next.notebook.revision += 1
    try await store.save(next, to: url, expectedRevision: revisionNext)
    #expect(RecordingFiles.exists(saved.fileName, in: url))

    // "Save a copy": a fresh package, then the audio of the recordings it lists.
    let copy = root.appendingPathComponent("Lecture copy.notescraft", isDirectory: true)
    try await store.save(try await store.read(from: url), to: copy, createOnly: true)
    try RecordingFiles.copyAll(from: url, to: copy)
    #expect(RecordingFiles.exists(saved.fileName, in: copy))

    // Duplicate: the folder is copied as a whole, then given a new identity.
    let duplicate = root.appendingPathComponent("Lecture dup.notescraft", isDirectory: true)
    try FileManager.default.copyItem(at: url, to: duplicate)
    #expect(RecordingFiles.exists(saved.fileName, in: duplicate))
  }
}
