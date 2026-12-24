import Foundation
import Testing

@testable import NoteCraftCore

private func recording(_ marks: [(UUID, Double)]) -> Recording {
  var recording = Recording(title: "t", fileName: "a.aac", startedAt: Date(), duration: 100)
  for (stroke, seconds) in marks { recording.append(stroke: stroke, at: seconds) }
  return recording
}

@Test func playbackCrossingsAreTheStrokesBetweenTheTwoPlayheads() {
  let a = UUID(), b = UUID(), c = UUID()
  let index = PlaybackIndex(recording: recording([(a, 10), (b, 20), (c, 30)]))
  #expect(index.crossing(from: 5, to: 25).revealed == [a, b])
  #expect(index.crossing(from: 5, to: 25).hidden.isEmpty)
  #expect(index.crossing(from: 25, to: 5).hidden == [a, b])
  #expect(index.crossing(from: 25, to: 26).revealed.isEmpty)
  #expect(index.written(after: 15) == [b, c])
  #expect(index.written(after: 30) == [])
  #expect(index.lastWritten(upTo: 25) == b)
  #expect(index.lastWritten(upTo: 1) == nil)
}

@Test func appendKeepsMarksSortedWhenTheyArriveOutOfOrder() {
  let a = UUID(), b = UUID(), c = UUID()
  let sorted = recording([(a, 5), (b, 9), (c, 2)])
  #expect(sorted.marks.map(\.seconds) == [2, 5, 9])
  #expect(sorted.marks.map(\.stroke) == [c, a, b])
}

@Test func piecesOfAnErasedStrokeTakeTheMomentOfTheOriginal() {
  let original = Stroke(samples: (0..<10).map { Sample(point: Point(Double($0), 0)) }, width: 1)
  let left = Stroke(samples: Array(original.samples[0..<5]), width: 1)
  let right = Stroke(samples: Array(original.samples[5..<10]), width: 1)
  var notebook = Notebook(title: "t")
  notebook.pages[0].strokes = [original]
  notebook.recordings = [recording([(original.id, 42)])]
  notebook.carryMarks(from: [original], to: [left, right])
  let marks = notebook.recordings?.first?.marks ?? []
  #expect(marks.count == 3)
  #expect(marks.filter { $0.seconds == 42 }.map(\.stroke).sorted { $0.uuidString < $1.uuidString }.count == 3)
  #expect(Set(marks.map(\.stroke)).contains(left.id) && Set(marks.map(\.stroke)).contains(right.id))
}

// With the pieces the eraser really makes: they begin where it cut, not at a sample of the stroke.
@Test func piecesTheEraserLeavesKeepTheirMoment() {
  let written = Stroke(
    samples: (0...20).map { Sample(point: Point(Double($0) * 10, 50)) }, width: 2)
  let line = Stroke(samples: [Sample(point: Point(0, 100)), Sample(point: Point(200, 100))], width: 2)
  let before = Stroke(samples: [Sample(point: Point(0, 150)), Sample(point: Point(200, 150))], width: 2)
  var notebook = Notebook(title: "t")
  let old = [written, line, before]
  notebook.recordings = [recording([(written.id, 30), (line.id, 60)])]
  let new = Editing.erase(
    strokes: old, along: [Point(63, 40), Point(63, 160)], radius: 8, mode: .precision, highlighterOnly: false)
  // Once more through the piece in the middle of the long line, which has no sample of its stroke at all.
  let again = Editing.erase(strokes: new, along: [Point(133, 90), Point(133, 110)], radius: 8, mode: .precision, highlighterOnly: false)
  #expect(new.count == 6)
  #expect(again.count == 7)
  notebook.carryMarks(from: old, to: new)
  notebook.carryMarks(from: new, to: again)
  let times = notebook.recordings?.first?.markTable ?? [:]
  for piece in again {
    switch piece.samples[0].point.y {
    case 50: #expect(times[piece.id] == 30)
    case 100: #expect(times[piece.id] == 60)
    default: #expect(times[piece.id] == nil, "ink from before the recording is there from the start")
    }
  }
  let marks = notebook.recordings?.first?.marks.map(\.seconds) ?? []
  #expect(marks == marks.sorted())
}

@Test func carryMarksDoesNothingWithoutRecordingsOrWhenNothingIsCut() {
  let stroke = Stroke(samples: [Sample(point: Point(0, 0)), Sample(point: Point(1, 0))], width: 1)
  var notebook = Notebook(title: "t")
  notebook.carryMarks(from: [stroke], to: [stroke])
  #expect(notebook.recordings == nil)
  notebook.recordings = [recording([(stroke.id, 1)])]
  notebook.carryMarks(from: [stroke], to: [stroke])
  #expect(notebook.recordings?.first?.marks.count == 1)
}

// The recorder marks thousands of strokes while it writes. Each mark is an append, so this stays far
// below what a quadratic search would cost.
@Test func markingFiveThousandStrokesIsCheap() {
  var recording = Recording(title: "t", fileName: "a.aac", startedAt: Date(), duration: 1)
  let started = Date()
  for index in 0..<5_000 { recording.append(stroke: UUID(), at: Double(index) * 0.1) }
  #expect(recording.marks.count == 5_000)
  #expect(Date().timeIntervalSince(started) < 1.0)
}
