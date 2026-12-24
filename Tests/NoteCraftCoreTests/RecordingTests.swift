import Foundation
import Testing

@testable import NoteCraftCore

private func scratchDirectory() throws -> URL {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  return root
}

@Suite struct RecordingTests {
  @Test func firstMarkOfAStrokeWins() {
    let a = UUID()
    let b = UUID()
    var recording = Recording(title: "Lecture", fileName: "x.caf", startedAt: Date(), duration: 60)
    recording.mark([a], at: 12)
    recording.mark([a, b], at: 30)
    #expect(recording.second(of: a) == 12)
    #expect(recording.second(of: b) == 30)
    #expect(recording.marks.map(\.seconds) == [12, 30])
  }

  @Test func marksAreSortedAndIgnoreNonsense() {
    let a = UUID()
    var recording = Recording(title: "t", fileName: "x.caf", startedAt: Date(), duration: 1)
    recording.mark([a], at: .nan)
    recording.mark([a], at: -1)
    #expect(recording.marks.isEmpty)
    recording.mark([UUID()], at: 9)
    recording.mark([UUID()], at: 3)
    #expect(recording.marks.map(\.seconds) == [3, 9])
  }

  @Test func playbackShowsWhatWasWrittenBeforeThePlayhead() {
    let early = UUID()
    let late = UUID()
    let unmarked = UUID()
    var recording = Recording(title: "t", fileName: "x.caf", startedAt: Date(), duration: 100)
    recording.mark([early], at: 10)
    recording.mark([late], at: 50)
    #expect(recording.written(by: 5, among: [early, late, unmarked]) == [unmarked])
    #expect(recording.written(by: 10, among: [early, late, unmarked]) == [early, unmarked])
    #expect(recording.written(by: 100, among: [early, late, unmarked]) == [early, late, unmarked])
  }

  @Test func erasedStrokesKeepTheirMarkAndDoNotBreakLookups() {
    let gone = UUID()
    var recording = Recording(title: "t", fileName: "x.caf", startedAt: Date(), duration: 100)
    recording.mark([gone], at: 40)
    // The stroke is not on the page any more: asking for the page is still correct.
    #expect(recording.written(by: 60, among: []).isEmpty)
    #expect(recording.second(of: gone) == 40)
  }

  @Test func sanitizingDropsDamagedEntries() {
    var recording = Recording(title: "t", fileName: "../escape.caf", startedAt: Date(), duration: 4)
    #expect(recording.sanitized == nil)
    recording.fileName = "ok.caf"
    recording.duration = .infinity
    #expect(recording.sanitized == nil)
    recording.duration = 4
    recording.marks = [StrokeMark(stroke: UUID(), seconds: -2), StrokeMark(stroke: UUID(), seconds: 1)]
    #expect(recording.sanitized?.marks.count == 1)
  }

  @Test func notebookWithoutRecordingsWritesNoNewKey() throws {
    let plain = try JSONEncoder().encode(Notebook(title: "Plain"))
    #expect(!String(decoding: plain, as: UTF8.self).contains("recordings"))
    // An older build reads the manifest of a notebook with recordings: the key is simply not one it knows.
    var notebook = Notebook(title: "Talk")
    notebook.recordings = [Recording(title: "t", fileName: "a.aac", startedAt: Date(), duration: 1)]
    let withKey = try JSONEncoder().encode(notebook)
    #expect(try JSONDecoder().decode(Notebook.self, from: withKey).recordings?.count == 1)
  }

  @Test func recordingsRoundTripThroughThePackage() throws {
    var notebook = Notebook(title: "Talk")
    let stroke = UUID()
    notebook.pages[0].strokes.append(
      Stroke(id: stroke, samples: [Sample(point: Point(1, 1))], width: 1, style: .ballpoint))
    var recording = Recording(title: "Talk audio", fileName: "a.aac", startedAt: Date(timeIntervalSince1970: 1_000), duration: 30)
    recording.mark([stroke], at: 7)
    notebook.recordings = [recording]
    let package = NotebookPackage(notebook: notebook)
    let back = try NotebookPackage(fileWrapper: package.fileWrapper())
    #expect(back.notebook.recordings == [recording])
    #expect(back.notebook.recordings?.first?.second(of: stroke) == 7)
  }

  @Test func attachDeleteAndUnlistedFiles() throws {
    let root = try scratchDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let package = root.appendingPathComponent("Talk.notecraft", isDirectory: true)
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    let source = root.appendingPathComponent("made.caf")
    try Data([1, 2, 3]).write(to: source)

    try RecordingFiles.attach(source, named: "a.aac", to: package)
    #expect(!FileManager.default.fileExists(atPath: source.path))
    #expect(RecordingFiles.exists("a.aac", in: package))

    let known = [Recording(title: "t", fileName: "a.aac", startedAt: Date(), duration: 1)]
    #expect(RecordingFiles.unlisted(in: package, known: known).isEmpty)
    #expect(RecordingFiles.unlisted(in: package, known: []) == ["a.aac"])

    let copy = root.appendingPathComponent("Copy.notecraft", isDirectory: true)
    try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
    try RecordingFiles.copyAll(from: package, to: copy)
    #expect(RecordingFiles.exists("a.aac", in: copy))

    try RecordingFiles.delete("a.aac", in: package)
    try RecordingFiles.delete("a.aac", in: package)  // already gone is fine
    #expect(!RecordingFiles.exists("a.aac", in: package))
    #expect(RecordingFiles.exists("a.aac", in: copy))
  }

  @Test func attachRefusesAPathInTheName() throws {
    let root = try scratchDirectory()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("made.caf")
    try Data([1]).write(to: source)
    #expect(throws: (any Error).self) {
      try RecordingFiles.attach(source, named: "../x.caf", to: root)
    }
  }

  @Test func journalSurvivesAndIsRemovedOnlyWhenAsked() throws {
    let directory = try scratchDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let notebookID = UUID()
    let recording = Recording(title: "Crash", fileName: "b.caf", startedAt: Date(timeIntervalSince1970: 500), duration: 12, marks: [StrokeMark(stroke: UUID(), seconds: 3)])
    let journal = RecordingJournal(notebookID: notebookID, recording: recording)
    try journal.write(in: directory)
    try Data([9]).write(to: RecordingJournal.audioURL(for: recording.id, in: directory))
    #expect(RecordingFiles.fileName(for: recording.id).hasSuffix(".aac"))
    try Data("broken".utf8).write(to: directory.appendingPathComponent("junk.journal.json"))

    let pending = RecordingJournal.pending(in: directory)
    #expect(pending == [journal])
    pending.first?.remove(in: directory)
    #expect(RecordingJournal.pending(in: directory).isEmpty)
  }
}
