import Foundation
import NoteCraftCore
import Testing

@testable import NoteCraft

// The playback over the page: which ink is faded, and where a tap on a stroke jumps.
@MainActor @Test func playbackFadesLaterInkAndKnowsTheMomentOfEachStroke() {
  let a = UUID(), b = UUID()
  var recording = Recording(title: "t", fileName: "x.aac", startedAt: Date(), duration: 30)
  recording.append(stroke: a, at: 5)
  recording.append(stroke: b, at: 20)
  let tracker = PlaybackTracker()
  let faded = tracker.begin(recording)
  #expect(faded == [a, b], "everything is faded before the playhead has moved")
  #expect(tracker.moment(of: b) == 20)
  #expect(tracker.moment(of: UUID()) == nil)

  // Playing past the first stroke reveals it; a jump back fades it again.
  let forward = tracker.advance(to: 10)
  #expect(forward.revealed == [a])
  let back = tracker.advance(to: 2)
  #expect(back.hidden == [a])
  tracker.end()
  #expect(tracker.moment(of: a) == nil)
}
