import Foundation
import Testing

@testable import NoteCraftCore

@Test func aPencilStrokeThatEndsIsFinishedOnce() {
  var capture = StrokeCapture<Int>()
  let step1 = capture.begin(1, pencil: true)
  #expect(step1 == nil)
  #expect(capture.pencilIsWriting)
  let step2 = capture.end(1)
  #expect(step2)
  let step3 = capture.end(1)
  #expect(!step3)
  #expect(!capture.isWriting)
}

@Test func inkIsKeptWhenTheSystemTakesThePencilTouchAway() {
  var capture = StrokeCapture<Int>()
  _ = capture.begin(1, pencil: true)
  let step4 = capture.cancel(1)
  #expect(step4 == .keep)
  #expect(!capture.isWriting)
  // The end that may still follow has nothing left to finish.
  let step5 = capture.end(1)
  #expect(!step5)
}

@Test func aStrokeWhoseEndComesLateIsKeptWhenTheNextOneBegins() {
  var capture = StrokeCapture<Int>()
  _ = capture.begin(1, pencil: true)
  let step6 = capture.begin(2, pencil: true)
  #expect(step6 == .keep)
  // The late end belongs to the first stroke and must not cut the second one short.
  let step7 = capture.end(1)
  #expect(!step7)
  let step8 = capture.cancel(1)
  #expect(step8 == nil)
  #expect(capture.pencilIsWriting)
  let step9 = capture.end(2)
  #expect(step9)
}

@Test func aFingerThatWasTheHandLeavesNoInk() {
  var capture = StrokeCapture<Int>()
  _ = capture.begin(1, pencil: false)
  let step10 = capture.begin(2, pencil: true)
  #expect(step10 == .discard)
  let step11 = capture.end(2)
  #expect(step11)
  _ = capture.begin(3, pencil: false)
  let step12 = capture.cancel(3)
  #expect(step12 == .discard)
}

@Test func aSwipeOutOfTheCornerIsTheSystemsAndLeavesNoInk() {
  var capture = StrokeCapture<Int>()
  _ = capture.begin(1, pencil: true, fromCorner: true)
  let step13 = capture.cancel(1)
  #expect(step13 == .discard)
  // Writing that merely starts in the corner and lifts there is ink like any other.
  _ = capture.begin(2, pencil: true, fromCorner: true)
  let step14 = capture.end(2)
  #expect(step14)
  // So is writing that goes on for longer than a swipe takes, however it ends.
  _ = capture.begin(4, pencil: true, fromCorner: true, at: 10)
  let quick = capture.cancel(4, at: 10.3)
  #expect(quick == .discard)
  _ = capture.begin(5, pencil: true, fromCorner: true, at: 20)
  let long = capture.cancel(5, at: 21.5)
  #expect(long == .keep)
  // The corner is not remembered for the next stroke.
  _ = capture.begin(3, pencil: true)
  let step15 = capture.cancel(3)
  #expect(step15 == .keep)
}

@Test func onlyTheBottomCornersBelongToTheSystem() {
  let screen = Point(1000, 700)
  #expect(StrokeCapture<Int>.isSystemCorner(Point(5, 695), screen: screen))
  #expect(StrokeCapture<Int>.isSystemCorner(Point(990, 690), screen: screen))
  #expect(!StrokeCapture<Int>.isSystemCorner(Point(500, 695), screen: screen))
  #expect(!StrokeCapture<Int>.isSystemCorner(Point(5, 5), screen: screen))
}

private func stroke(_ x: Double) -> Stroke {
  Stroke(samples: [Sample(point: Point(x, 0)), Sample(point: Point(x + 5, 5))])
}

@Test func aPictureThatArrivesLateIsFinishedWithWhatWasWrittenMeanwhile() {
  var journal = InkJournal()
  let first = stroke(0)
  let second = stroke(10)
  let third = stroke(20)
  // The page is asked for at generation 4, and three strokes are written before it arrives.
  journal.add(first, generation: 5)
  journal.add(second, generation: 6)
  journal.add(third, generation: 7)
  #expect(journal.missing(since: 4)?.map(\.id) == [first.id, second.id, third.id])
  #expect(journal.missing(since: 6)?.map(\.id) == [third.id])
  #expect(journal.missing(since: 7)?.isEmpty == true)
}

@Test func aPictureFromBeforeAnEraseOrAnUndoIsOfNoUse() {
  var journal = InkJournal()
  journal.add(stroke(0), generation: 1)
  journal.rewrite(generation: 2)
  let later = stroke(10)
  journal.add(later, generation: 3)
  #expect(journal.missing(since: 1) == nil)
  #expect(journal.missing(since: 2)?.map(\.id) == [later.id])
  journal.settle()
  #expect(journal.isEmpty)
  #expect(journal.missing(since: 1) == nil, "what was rewritten stays rewritten")
}

@Test func theTallyTellsALostTouchFromOneThatWasKept() {
  var tally = InkTally()
  tally.touches = 10
  tally.finished = 6
  tally.keptAfterCancel = 1
  tally.keptAfterOverlap = 1
  tally.onControls = 1
  #expect(tally.unexplained == 1)
  #expect(tally.rescued == 2)
  tally.finished = 7
  #expect(tally.unexplained == 0)
}
